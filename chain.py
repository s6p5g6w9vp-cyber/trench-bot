"""Alles, was mit der Blockchain spricht: Helius (gedrosselt + Tagesbudget), PumpPortal-Handel,
Coin-Metadaten, SOL-Kurs."""
import asyncio
import base64
import json
import logging
import struct
import time

import aiohttp

log = logging.getLogger("trench")
PUMP_START_MC_SOL = 28.0


class Helius:
    """Ein Zugang für alle Helius-Abfragen: max. ~4/s, Tageszähler, Wiederholung bei 429."""

    def __init__(self, session, cfg):
        self.s, self.cfg = session, cfg
        self.lock = asyncio.Lock()
        self.next_ok = 0.0
        self.day = ""
        self.used = 0
        self.fails = 0

    @property
    def url(self):
        return f"https://mainnet.helius-rpc.com/?api-key={self.cfg.HELIUS_API_KEY}"

    def _count(self):
        d = time.strftime("%Y-%m-%d")
        if d != self.day:
            self.day, self.used = d, 0
        self.used += 1

    def budget_left(self):
        return self.cfg.HELIUS_DAY_BUDGET - self.used if self.day == time.strftime("%Y-%m-%d") \
            else self.cfg.HELIUS_DAY_BUDGET

    def tight(self, share=0.85):
        """True, wenn das Tagesbudget zu mehr als `share` verbraucht ist."""
        return self.budget_left() < self.cfg.HELIUS_DAY_BUDGET * (1 - share)

    async def rpc(self, method, params, timeout=10):
        if not self.cfg.HELIUS_API_KEY or self.budget_left() <= 0:
            return None
        for attempt in range(3):
            async with self.lock:
                wait = self.next_ok - time.monotonic()
                if wait > 0:
                    await asyncio.sleep(wait)
                self.next_ok = time.monotonic() + 0.25
            self._count()
            try:
                async with self.s.post(self.url, json={"jsonrpc": "2.0", "id": 1, "method": method,
                                                       "params": params},
                                       timeout=aiohttp.ClientTimeout(total=timeout)) as r:
                    if r.status == 429:
                        await asyncio.sleep(1.5 * (attempt + 1))
                        continue
                    data = await r.json(content_type=None)
                return data.get("result")
            except Exception as e:  # noqa: BLE001
                if attempt == 2:
                    self.fails += 1
                    log.warning("Helius %s: %s", method, type(e).__name__)
                await asyncio.sleep(attempt + 1)
        return None

    async def curves(self, curve_by_mint):
        """{mint: curve} -> {mint: (mc_sol, sol_in_curve)} | None bei Fehler.
        1 Abfrage je 100 Coins. Fertig migrierte/unbekannte Coins fehlen im Ergebnis."""
        items = [(m, c) for m, c in curve_by_mint.items() if c]
        out = {}
        for i in range(0, len(items), 100):
            chunk = items[i:i + 100]
            res = await self.rpc("getMultipleAccounts",
                                 [[c for _, c in chunk], {"encoding": "base64", "commitment": "confirmed"}])
            vals = (res or {}).get("value") if isinstance(res, dict) else None
            if vals is None:
                return None
            for (mint, _), acc in zip(chunk, vals):
                st = decode_curve(acc)
                if st:
                    out[mint] = st
        return out

    async def oldest_txs(self, address, n=16, max_pages=3):
        """Älteste n Transaktionen einer Adresse als [(signer, blockTime, ok)]."""
        sigs, before = [], None
        for _ in range(max_pages):
            opts = {"limit": 1000, "commitment": "confirmed"}
            if before:
                opts["before"] = before
            page = await self.rpc("getSignaturesForAddress", [address, opts])
            if not page:
                break
            sigs += page
            if len(page) < 1000:
                break
            before = page[-1]["signature"]
        out = []
        for sg in list(reversed(sigs))[:n]:
            tx = await self.tx(sg["signature"])
            if not tx:
                continue
            try:
                k0 = tx["transaction"]["message"]["accountKeys"][0]
                signer = k0["pubkey"] if isinstance(k0, dict) else k0
            except (KeyError, IndexError, TypeError):
                continue
            out.append((signer, tx.get("blockTime") or sg.get("blockTime"),
                        not (tx.get("meta") or {}).get("err")))
        return out

    async def tx(self, sig):
        return await self.rpc("getTransaction", [sig, {"encoding": "jsonParsed", "commitment": "confirmed",
                                                       "maxSupportedTransactionVersion": 0}])

    async def latest_tx(self, wallet):
        sigs = await self.rpc("getSignaturesForAddress", [wallet, {"limit": 1, "commitment": "confirmed"}])
        if not sigs:
            return None, None
        return sigs[0]["signature"], await self.tx(sigs[0]["signature"])

    async def balance(self, wallet):
        res = await self.rpc("getBalance", [wallet])
        try:
            return res["value"] / 1e9
        except (TypeError, KeyError):
            return None


def decode_curve(acc):
    """pump.fun-Bonding-Curve -> (mc_sol, sol_in_curve) oder None (fehlt, migriert, Datenfehler)."""
    if not acc:
        return None
    try:
        raw = base64.b64decode(acc["data"][0])
        v_tok, v_sol, _rt, real_sol, _sup, complete = struct.unpack_from("<QQQQQ?", raw, 8)
    except Exception:  # noqa: BLE001
        return None
    if complete or not v_tok:
        return None
    mc = (v_sol / 1e9) / (v_tok / 1e6) * 1e9
    real = real_sol / 1e9
    if not (5 <= mc <= 2000) or real > 500:          # unplausibel -> ignorieren
        return None
    return mc, real


async def sol_usd(session):
    try:
        async with session.get("https://api.jup.ag/price/v3",
                               params={"ids": "So11111111111111111111111111111111111111112"},
                               timeout=aiohttp.ClientTimeout(total=6)) as r:
            data = await r.json(content_type=None)
        return float(data["So11111111111111111111111111111111111111112"]["usdPrice"])
    except Exception:  # noqa: BLE001
        return None


async def pp_trade(session, cfg, action, mint, amount, in_sol):
    """Echter Handel über PumpPortal (Lightning-API). Rückgabe (signatur | None, fehler | None)."""
    payload = {"action": action, "mint": mint, "amount": amount,
               "denominatedInSol": "true" if in_sol else "false", "slippage": cfg.SLIPPAGE_PCT,
               "priorityFee": cfg.PRIORITY_FEE_SOL, "pool": "auto"}
    try:
        async with session.post("https://pumpportal.fun/api/trade", params={"api-key": cfg.PUMPPORTAL_API_KEY},
                                json=payload, timeout=aiohttp.ClientTimeout(total=20)) as r:
            text = await r.text()
        data = json.loads(text)
        if data.get("signature"):
            return data["signature"], None
        return None, str(data.get("errors") or data)[:300]
    except Exception as e:  # noqa: BLE001
        return None, f"{type(e).__name__}: {e}"
