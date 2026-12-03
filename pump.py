"""pump.fun-Anbindung: Launch-Feed (PumpPortal, kostenlos), Bonding-Curve lesen (Solana-RPC)."""
import asyncio
import base64
import json
import logging
import struct

import aiohttp

log = logging.getLogger("pump")

FEED_URL = "wss://pumpportal.fun/api/data"
LAMPORTS = 1_000_000_000
TOKEN_DEC = 1_000_000           # pump.fun-Tokens haben 6 Nachkommastellen
SUPPLY = 1_000_000_000          # 1 Mrd. Tokens


class Curve:
    """Zustand einer pump.fun-Bonding-Curve (virtuelle Reserven, constant product)."""
    __slots__ = ("v_sol", "v_tok", "real_sol", "complete")

    def __init__(self, v_sol, v_tok, real_sol=0.0, complete=False):
        self.v_sol = float(v_sol)      # SOL
        self.v_tok = float(v_tok)      # Tokens
        self.real_sol = float(real_sol)
        self.complete = bool(complete)

    @classmethod
    def from_account(cls, data: bytes):
        # 8 Byte Discriminator, dann u64: virtualToken, virtualSol, realToken, realSol, supply, dann bool complete
        if len(data) < 49:
            raise ValueError("Bonding-Curve-Daten zu kurz")
        vt, vs, _rt, rs, _sup = struct.unpack_from("<5Q", data, 8)
        return cls(vs / LAMPORTS, vt / TOKEN_DEC, rs / LAMPORTS, data[48] == 1)

    @property
    def price(self):
        return self.v_sol / self.v_tok if self.v_tok else 0.0

    @property
    def mc(self):
        """Market Cap in SOL."""
        return self.price * SUPPLY

    def tokens_for(self, sol):
        """Wie viele Tokens bekommt man für `sol` (ohne Gebühren)."""
        k = self.v_sol * self.v_tok
        return self.v_tok - k / (self.v_sol + sol)

    def sol_for(self, tokens):
        """Wie viel SOL bekommt man für `tokens` (ohne Gebühren)."""
        k = self.v_sol * self.v_tok
        return self.v_sol - k / (self.v_tok + tokens)


class Rpc:
    """Minimaler Solana-JSON-RPC-Client."""

    def __init__(self, session: aiohttp.ClientSession, url: str):
        self.s, self.url, self._id = session, url, 0
        self.calls = 0

    async def call(self, method, params, retries=2):
        for attempt in range(retries + 1):
            self._id += 1
            self.calls += 1
            try:
                async with self.s.post(self.url, json={"jsonrpc": "2.0", "id": self._id, "method": method,
                                                       "params": params},
                                       timeout=aiohttp.ClientTimeout(total=15)) as r:
                    if r.status == 429:
                        raise RuntimeError("RPC-Limit erreicht (429)")
                    d = await r.json(content_type=None)
                if "error" in d:
                    raise RuntimeError(f"RPC-Fehler: {d['error']}")
                return d.get("result")
            except Exception:
                if attempt == retries:
                    raise
                await asyncio.sleep(0.5 * (attempt + 1))

    async def curves(self, keys):
        """Mehrere Bonding Curves auf einmal laden → {key: Curve oder None}."""
        out = {}
        for i in range(0, len(keys), 100):
            chunk = keys[i:i + 100]
            res = await self.call("getMultipleAccounts", [chunk, {"encoding": "base64", "commitment": "processed"}])
            for k, acc in zip(chunk, (res or {}).get("value") or []):
                try:
                    out[k] = Curve.from_account(base64.b64decode(acc["data"][0])) if acc else None
                except Exception:  # noqa: BLE001
                    out[k] = None
        return out

    async def token_balance(self, owner, mint):
        """Token-Bestand (UI-Menge) einer Wallet für einen Mint."""
        res = await self.call("getTokenAccountsByOwner", [owner, {"mint": mint},
                                                          {"encoding": "jsonParsed", "commitment": "confirmed"}])
        total = 0.0
        for acc in (res or {}).get("value") or []:
            info = acc["account"]["data"]["parsed"]["info"]["tokenAmount"]
            total += float(info.get("uiAmount") or 0)
        return total

    async def sol_balance(self, owner):
        res = await self.call("getBalance", [owner, {"commitment": "confirmed"}])
        return (res or {}).get("value", 0) / LAMPORTS

    async def send(self, tx_b64):
        return await self.call("sendTransaction", [tx_b64, {"encoding": "base64", "skipPreflight": True,
                                                            "maxRetries": 3}], retries=0)

    async def confirmed(self, sig, timeout=40):
        """Wartet auf Bestätigung. True = erfolgreich, False = fehlgeschlagen/Zeit abgelaufen."""
        end = asyncio.get_event_loop().time() + timeout
        while asyncio.get_event_loop().time() < end:
            res = await self.call("getSignatureStatuses", [[sig], {"searchTransactionHistory": False}])
            st = ((res or {}).get("value") or [None])[0]
            if st:
                if st.get("err"):
                    return False
                if st.get("confirmationStatus") in ("confirmed", "finalized"):
                    return True
            await asyncio.sleep(1.5)
        return False


def launch_from_msg(m):
    """PumpPortal-'create'-Nachricht → dict oder None."""
    if m.get("txType") != "create" or not m.get("mint") or not m.get("bondingCurveKey"):
        return None
    try:
        v_sol = float(m.get("vSolInBondingCurve") or 0)
        v_tok = float(m.get("vTokensInBondingCurve") or 0)
    except (TypeError, ValueError):
        return None
    return {
        "mint": m["mint"],
        "curve": m["bondingCurveKey"],
        "dev": m.get("traderPublicKey", ""),
        "name": str(m.get("name") or "")[:40],
        "symbol": str(m.get("symbol") or "?")[:16],
        "uri": m.get("uri") or "",
        "dev_sol": float(m.get("solAmount") or 0),
        "dev_tokens": float(m.get("initialBuy") or 0),
        "start": Curve(v_sol, v_tok) if v_sol and v_tok else None,
    }


async def launch_feed(session, on_launch, stop: asyncio.Event):
    """Kostenloser PumpPortal-Stream aller neuen pump.fun-Coins. Verbindet sich bei Abbruch neu."""
    delay = 1
    while not stop.is_set():
        try:
            async with session.ws_connect(FEED_URL, heartbeat=20, timeout=aiohttp.ClientWSTimeout(ws_close=10)) as ws:
                await ws.send_json({"method": "subscribeNewToken"})
                log.info("Launch-Feed verbunden")
                delay = 1
                async for msg in ws:
                    if stop.is_set():
                        break
                    if msg.type != aiohttp.WSMsgType.TEXT:
                        continue
                    try:
                        launch = launch_from_msg(json.loads(msg.data))
                    except ValueError:
                        continue
                    if launch:
                        await on_launch(launch)
        except Exception as e:  # noqa: BLE001
            log.warning("Launch-Feed getrennt: %s – neuer Versuch in %s s", e, delay)
        if not stop.is_set():
            await asyncio.sleep(delay)
            delay = min(delay * 2, 30)


async def fetch_socials(session, uri):
    """Liest die Metadaten (IPFS) und gibt gefundene Socials zurück."""
    if not uri:
        return {}
    try:
        async with session.get(uri, timeout=aiohttp.ClientTimeout(total=6)) as r:
            meta = await r.json(content_type=None)
    except Exception:  # noqa: BLE001
        return {}
    return {k: meta[k] for k in ("twitter", "telegram", "website") if isinstance(meta.get(k), str) and meta[k].strip()}
