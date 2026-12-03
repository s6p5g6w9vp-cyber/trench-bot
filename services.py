"""Netzwerk: PumpPortal (Handel), Coin-Metadaten, DexScreener, Helius, Telegram (Push + Speicher)."""
import asyncio
import base64
import json
import struct
import logging
import re
import time

import aiohttp

log = logging.getLogger("memebot")
TRADE_URL = "https://pumpportal.fun/api/trade"


# ---------------------------------------------------------------- PumpPortal
async def pp_trade(session, cfg, action, mint, amount, in_sol):
    """Lightning-API: PumpPortal signiert & sendet mit der Wallet des API-Keys.
    Rückgabe (signatur | None, fehlertext | None)."""
    payload = {
        "action": action,
        "mint": mint,
        "amount": amount,
        "denominatedInSol": "true" if in_sol else "false",
        "slippage": cfg.SLIPPAGE_PCT,
        "priorityFee": cfg.PRIORITY_FEE_SOL,
        "pool": "auto",
    }
    try:
        async with session.post(TRADE_URL, params={"api-key": cfg.PUMPPORTAL_API_KEY},
                                json=payload, timeout=aiohttp.ClientTimeout(total=20)) as r:
            text = await r.text()
            try:
                data = json.loads(text)
            except ValueError:
                return None, f"HTTP {r.status}: {text[:200]}"
            if data.get("signature"):
                return data["signature"], None
            return None, str(data.get("errors") or data)[:300]
    except Exception as e:  # noqa: BLE001
        return None, f"{type(e).__name__}: {e}"


# ---------------------------------------------------------------- Metadaten
_SOCIAL_KEYS = {"twitter": "twitter", "telegram": "telegram", "website": "website"}
_X_RE = re.compile(r"https?://(www\.)?(x|twitter)\.com/[^\s]+", re.I)


def _ipfs_urls(uri):
    if not uri:
        return []
    m = re.search(r"/ipfs/([A-Za-z0-9]+)", uri)
    if m:
        cid = m.group(1)
        return [uri, f"https://ipfs.io/ipfs/{cid}", f"https://dweb.link/ipfs/{cid}"]
    return [uri]


async def fetch_socials(session, uri):
    """Liest die Coin-Metadaten (Name, Beschreibung, Links). Leeres dict = keine Socials."""
    for url in _ipfs_urls(uri):
        try:
            async with session.get(url, timeout=aiohttp.ClientTimeout(total=4)) as r:
                if r.status != 200:
                    continue
                meta = await r.json(content_type=None)
                out = {}
                for k, name in _SOCIAL_KEYS.items():
                    v = (meta.get(k) or "").strip()
                    if v:
                        out[name] = v
                if out.get("twitter") and not _X_RE.match(out["twitter"]):
                    out.pop("twitter")   # kein echter X-Link
                return out
        except Exception:  # noqa: BLE001
            continue
    return {}


# ---------------------------------------------------------------- DexScreener (kostenlos)
class _Limiter:
    """Gratis-Limit von DexScreener: zählt abgefragte Adressen (nicht nur Anfragen).
    Token-Bucket mit `per_min` Adressen pro Minute + Pause nach Sperre (HTTP 429)."""
    def __init__(self, per_min):
        self.rate = per_min / 60.0
        self.cap = float(per_min) / 4
        self.tokens = self.cap
        self.t = time.monotonic()
        self.block_until = 0.0
        self.backoff = 0.0
        self.lock = asyncio.Lock()

    @property
    def blocked(self):
        return time.monotonic() < self.block_until

    async def wait(self, n=1):
        async with self.lock:
            while True:
                now = time.monotonic()
                self.tokens = min(self.cap, self.tokens + (now - self.t) * self.rate)
                self.t = now
                if self.tokens >= n:
                    self.tokens -= n
                    return
                await asyncio.sleep((n - self.tokens) / self.rate)

    def hit_limit(self):
        self.backoff = min(max(self.backoff * 2, 15.0), 120.0)
        self.block_until = time.monotonic() + self.backoff
        self.tokens = 0
        log.warning("DexScreener Limit – Pause %.0f s", self.backoff)

    def ok(self):
        self.backoff = 0.0


DEX = _Limiter(per_min=150)


async def dex_pairs(session, mints):
    """Marktdaten für bis zu 30 Coins pro Abfrage. Rückgabe {mint: bestes_pair}."""
    out = {}
    for i in range(0, len(mints), 30):
        if DEX.blocked:
            return out
        chunk = mints[i:i + 30]
        await DEX.wait(len(chunk))
        url = "https://api.dexscreener.com/tokens/v1/solana/" + ",".join(chunk)
        try:
            async with session.get(url, timeout=aiohttp.ClientTimeout(total=8)) as r:
                if r.status == 429:
                    DEX.hit_limit()
                    return out
                data = await r.json(content_type=None)
                DEX.ok()
        except Exception as e:  # noqa: BLE001
            log.warning("DexScreener Fehler: %s", type(e).__name__)
            continue
        for pair in data if isinstance(data, list) else []:
            mint = ((pair.get("baseToken") or {}).get("address"))
            if not mint:
                continue
            liq = float((pair.get("liquidity") or {}).get("usd") or 0)
            best = out.get(mint)
            if best is None or liq > float((best.get("liquidity") or {}).get("usd") or 0):
                out[mint] = pair
    return out


# ---------------------------------------------------------------- Jupiter (kostenlos, Ersatz-Preis)
_JUP_NEXT = 0.0


async def jup_mcaps(session, mints):
    """Market Cap in $ aus dem Jupiter-Preis (pump.fun: 1 Mrd. Tokens). Für offene Trades,
    falls DexScreener gerade sperrt."""
    global _JUP_NEXT
    if not mints or time.monotonic() < _JUP_NEXT:
        return {}
    _JUP_NEXT = time.monotonic() + 3.0      # ohne Key max. 0,5 Abfragen/s
    try:
        async with session.get("https://api.jup.ag/price/v3", params={"ids": ",".join(mints[:50])},
                               timeout=aiohttp.ClientTimeout(total=6)) as r:
            if r.status != 200:
                return {}
            data = await r.json(content_type=None)
    except Exception:  # noqa: BLE001
        return {}
    out = {}
    for m, v in (data or {}).items():
        try:
            out[m] = float(v.get("usdPrice")) * 1_000_000_000
        except (TypeError, ValueError, AttributeError):
            pass
    return out


# ---------------------------------------------------------------- Helius (kostenlos, optional)
RAW_SUPPLY = 1_000_000_000 * 10 ** 6   # pump.fun: 1 Mrd. Tokens, 6 Dezimalstellen


async def holders(session, cfg, mint, curve_owner=None):
    """(anzahl_holder, top_holder_prozent) ohne Bonding-Curve. None bei Fehler."""
    if not cfg.HELIUS_API_KEY:
        return None
    body = {"jsonrpc": "2.0", "id": "h", "method": "getTokenAccounts",
            "params": {"mint": mint, "limit": 1000, "page": 1}}
    try:
        async with session.post(f"https://mainnet.helius-rpc.com/?api-key={cfg.HELIUS_API_KEY}",
                                json=body, timeout=aiohttp.ClientTimeout(total=8)) as r:
            data = await r.json(content_type=None)
        accs = (data.get("result") or {}).get("token_accounts") or []
    except Exception as e:  # noqa: BLE001
        log.warning("Helius Fehler: %s", e)
        return None
    amounts = []
    for a in accs:
        amt = float(a.get("amount") or 0)
        if amt <= 0:
            continue
        if curve_owner and a.get("owner") == curve_owner:
            continue
        amounts.append(amt)
    if not accs:
        return None
    top = max(amounts) / RAW_SUPPLY * 100 if amounts else 0.0
    return len(amounts), top


async def sol_balance(session, cfg):
    if not cfg.WALLET_PUBLIC_KEY:
        return None
    url = (f"https://mainnet.helius-rpc.com/?api-key={cfg.HELIUS_API_KEY}" if cfg.HELIUS_API_KEY
           else "https://api.mainnet-beta.solana.com")
    body = {"jsonrpc": "2.0", "id": 1, "method": "getBalance", "params": [cfg.WALLET_PUBLIC_KEY]}
    try:
        async with session.post(url, json=body, timeout=aiohttp.ClientTimeout(total=8)) as r:
            data = await r.json(content_type=None)
        return data["result"]["value"] / 1e9
    except Exception:  # noqa: BLE001
        return None


# ---------------------------------------------------------------- Bonding Curve direkt (Helius, eigener Key)
CURVE_STATS = {"ok": 0, "leer": 0}


async def curve_states(session, cfg, curves):
    """{mint: curve_adresse} -> {mint: (market_cap_SOL, SOL_in_der_Curve)}. Liest die pump.fun-
    Bonding-Curve direkt von der Blockchain (1 Helius-Credit für bis zu 100 Coins).
    Fertig migrierte Coins fehlen im Ergebnis."""
    if not cfg.HELIUS_API_KEY or not curves:
        return {}
    mints = [m for m, c in curves.items() if c][:100]
    if not mints:
        return {}
    body = {"jsonrpc": "2.0", "id": 1, "method": "getMultipleAccounts",
            "params": [[curves[m] for m in mints], {"encoding": "base64", "commitment": "confirmed"}]}
    try:
        async with session.post(f"https://mainnet.helius-rpc.com/?api-key={cfg.HELIUS_API_KEY}",
                                json=body, timeout=aiohttp.ClientTimeout(total=5)) as r:
            data = await r.json(content_type=None)
        vals = (data.get("result") or {}).get("value") or []
    except Exception as e:  # noqa: BLE001
        log.warning("Curve-Abfrage Fehler: %s", type(e).__name__)
        return None                      # None = Abfrage fehlgeschlagen (nicht: "alle migriert")
    if not vals:
        return None
    out = {}
    for mint, acc in zip(mints, vals):
        if not acc:
            CURVE_STATS["leer"] += 1
            continue
        try:
            raw = base64.b64decode(acc["data"][0])
            v_tok, v_sol, _rt, real_sol, _sup, complete = struct.unpack_from("<QQQQQ?", raw, 8)
            CURVE_STATS["ok"] += 1
            if complete or not v_tok:
                continue
            price_sol = (v_sol / 1e9) / (v_tok / 1e6)
            out[mint] = (price_sol * 1_000_000_000, real_sol / 1e9)
        except Exception:  # noqa: BLE001
            continue
    return out


async def sol_usd(session):
    try:
        async with session.get("https://api.jup.ag/price/v3",
                               params={"ids": "So11111111111111111111111111111111111111112"},
                               timeout=aiohttp.ClientTimeout(total=6)) as r:
            data = await r.json(content_type=None)
        return float(data["So11111111111111111111111111111111111111112"]["usdPrice"])
    except Exception:  # noqa: BLE001
        return None


# ---------------------------------------------------------------- Helius RPC (Smart Money)
HELIUS_CALLS = {"n": 0}


_HEL_LOCK = asyncio.Lock()
_HEL_NEXT = [0.0]


async def helius_rpc(session, cfg, method, params, timeout=10):
    """Gedrosselt (max. ~4 Anfragen/s, Gratis-Limit ist 10/s inkl. Curve-Abfragen), 2 Versuche."""
    if not cfg.HELIUS_API_KEY:
        return None
    for attempt in range(3):
        async with _HEL_LOCK:
            wait = _HEL_NEXT[0] - time.monotonic()
            if wait > 0:
                await asyncio.sleep(wait)
            _HEL_NEXT[0] = time.monotonic() + 0.25
        HELIUS_CALLS["n"] += 1
        try:
            async with session.post(f"https://mainnet.helius-rpc.com/?api-key={cfg.HELIUS_API_KEY}",
                                    json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params},
                                    timeout=aiohttp.ClientTimeout(total=timeout)) as r:
                if r.status == 429:
                    await asyncio.sleep(1.5 * (attempt + 1))
                    continue
                data = await r.json(content_type=None)
            return data.get("result")
        except Exception as e:  # noqa: BLE001
            if attempt == 2:
                log.warning("Helius %s: %s", method, type(e).__name__)
            await asyncio.sleep(1.0 * (attempt + 1))
    return None


async def oldest_txs(session, cfg, address, n=16, max_pages=3):
    """Die ältesten n Transaktionen einer Adresse (z. B. Bonding Curve) als [(signer, blockTime, ok)]."""
    sigs, before = [], None
    for _ in range(max_pages):
        opts = {"limit": 1000, "commitment": "confirmed"}
        if before:
            opts["before"] = before
        page = await helius_rpc(session, cfg, "getSignaturesForAddress", [address, opts])
        if not page:
            break
        sigs += page
        if len(page) < 1000:
            break
        before = page[-1]["signature"]
    oldest = list(reversed(sigs))[:n]
    out = []
    for sg in oldest:
        tx = await helius_rpc(session, cfg, "getTransaction",
                              [sg["signature"], {"encoding": "jsonParsed", "maxSupportedTransactionVersion": 0,
                                                 "commitment": "confirmed"}])
        if not tx:
            continue
        try:
            k0 = tx["transaction"]["message"]["accountKeys"][0]
            signer = k0["pubkey"] if isinstance(k0, dict) else k0
        except (KeyError, IndexError, TypeError):
            continue
        out.append((signer, tx.get("blockTime") or sg.get("blockTime"), not (tx.get("meta") or {}).get("err")))
    return out


async def latest_tx(session, cfg, wallet):
    sigs = await helius_rpc(session, cfg, "getSignaturesForAddress", [wallet, {"limit": 1, "commitment": "confirmed"}])
    if not sigs:
        return None, None
    sig = sigs[0]["signature"]
    tx = await helius_rpc(session, cfg, "getTransaction",
                          [sig, {"encoding": "jsonParsed", "maxSupportedTransactionVersion": 0, "commitment": "confirmed"}])
    return sig, tx


# ---------------------------------------------------------------- Telegram
class Telegram:
    STATE_TAG = "#BOTSTATE"

    def __init__(self, session, cfg):
        self.s = session
        self.cfg = cfg
        self.base = f"https://api.telegram.org/bot{cfg.TELEGRAM_TOKEN}"
        self.offset = 0
        self.state_msg_id = None

    @property
    def enabled(self):
        return bool(self.cfg.TELEGRAM_TOKEN and self.cfg.TELEGRAM_CHAT_ID)

    async def _call(self, method, **params):
        if not self.cfg.TELEGRAM_TOKEN:
            return None
        try:
            async with self.s.post(f"{self.base}/{method}", json=params,
                                   timeout=aiohttp.ClientTimeout(total=35)) as r:
                data = await r.json(content_type=None)
                if not data.get("ok"):
                    log.warning("Telegram %s: %s", method, data.get("description"))
                return data.get("result") if data.get("ok") else None
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram %s Fehler: %s", method, e)
            return None

    async def send(self, text):
        if not self.enabled:
            return None
        log.info("TG: %s", text.replace("\n", " | "))
        return await self._call("sendMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID, text=text[:4000],
                                disable_web_page_preview=True)

    async def updates(self):
        res = await self._call("getUpdates", offset=self.offset, timeout=25,
                               allowed_updates=["message"])
        out = []
        for u in res or []:
            self.offset = u["update_id"] + 1
            msg = u.get("message") or {}
            if not self.cfg.TELEGRAM_CHAT_ID and (msg.get("chat") or {}).get("type") == "private":
                self.cfg.TELEGRAM_CHAT_ID = str(msg["chat"]["id"])   # erste Nachricht = dein Chat
                log.info("TELEGRAM_CHAT_ID erkannt: %s", self.cfg.TELEGRAM_CHAT_ID)
                out.append("/start")
                continue
            if str((msg.get("chat") or {}).get("id")) != str(self.cfg.TELEGRAM_CHAT_ID):
                continue   # nur dein Chat darf steuern
            if msg.get("text"):
                out.append(msg["text"].strip())
        return out

    # ---- Zustand im angepinnten Telegram-Message speichern (übersteht Render-Neustarts)
    async def load_state(self):
        chat = await self._call("getChat", chat_id=self.cfg.TELEGRAM_CHAT_ID)
        pin = (chat or {}).get("pinned_message") or {}
        text = pin.get("text") or ""
        if text.startswith(self.STATE_TAG):
            self.state_msg_id = pin.get("message_id")
            try:
                return json.loads(text[len(self.STATE_TAG):].strip())
            except ValueError:
                return None
        return None

    async def save_blob(self, data: bytes, name: str, old_msg_id=None):
        """Datei (z. B. gzip-Aufzeichnungen) still in den Chat legen. Rückgabe (file_id, msg_id)."""
        if not self.enabled:
            return None, None
        form = aiohttp.FormData()
        form.add_field("chat_id", str(self.cfg.TELEGRAM_CHAT_ID))
        form.add_field("disable_notification", "true")
        form.add_field("document", data, filename=name, content_type="application/gzip")
        try:
            async with self.s.post(f"{self.base}/sendDocument", data=form,
                                   timeout=aiohttp.ClientTimeout(total=60)) as r:
                res = await r.json(content_type=None)
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram sendDocument: %s", e)
            return None, None
        if not res.get("ok"):
            log.warning("Telegram sendDocument: %s", res.get("description"))
            return None, None
        msg = res["result"]
        if old_msg_id:
            await self._call("deleteMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID, message_id=old_msg_id)
        return msg["document"]["file_id"], msg["message_id"]

    async def load_blob(self, file_id):
        info = await self._call("getFile", file_id=file_id)
        if not info or not info.get("file_path"):
            return None
        try:
            url = f"https://api.telegram.org/file/bot{self.cfg.TELEGRAM_TOKEN}/{info['file_path']}"
            async with self.s.get(url, timeout=aiohttp.ClientTimeout(total=60)) as r:
                return await r.read() if r.status == 200 else None
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram Datei laden: %s", e)
            return None

    async def save_state(self, state):
        text = f"{self.STATE_TAG} " + json.dumps(state, separators=(",", ":"))
        if len(text) > 4000:
            state = dict(state)
            for k in ("paper", "live"):
                if k in state:
                    state[k] = dict(state[k], history=[])
            text = f"{self.STATE_TAG} " + json.dumps(state, separators=(",", ":"))
        if self.state_msg_id:
            res = await self._call("editMessageText", chat_id=self.cfg.TELEGRAM_CHAT_ID,
                                   message_id=self.state_msg_id, text=text)
            if res:
                return
        res = await self._call("sendMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID, text=text,
                               disable_notification=True)
        if res:
            self.state_msg_id = res["message_id"]
            await self._call("pinChatMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID,
                             message_id=self.state_msg_id, disable_notification=True)
