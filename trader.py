"""Kaufen/Verkaufen: Papier (Spielgeld) oder live über die PumpPortal Local-API (Wallet bleibt bei dir)."""
import asyncio
import base64
import logging
import time

import aiohttp

log = logging.getLogger("trader")
TRADE_URL = "https://pumpportal.fun/api/trade-local"
LIGHTNING_URL = "https://pumpportal.fun/api/trade"      # PumpPortal baut, signiert und sendet selbst (1 Schritt)


class PaperTrader:
    """Simuliert Käufe/Verkäufe direkt an der Bonding Curve, inkl. Gebühren."""
    live = False

    def __init__(self, cfg, balance):
        self.cfg, self.balance = cfg, balance

    async def buy(self, mint, sol, curve):
        if sol > self.balance:
            raise RuntimeError("Papier-Guthaben reicht nicht")
        cost = sol + self.cfg.PRIORITY_FEE_SOL
        tokens = curve.tokens_for(sol * (1 - self.cfg.FEE_PCT / 100))
        self.balance -= cost
        return tokens, cost, "papier"

    async def sell(self, mint, tokens, curve):
        sol = curve.sol_for(tokens) * (1 - self.cfg.FEE_PCT / 100) - self.cfg.PRIORITY_FEE_SOL
        sol = max(sol, 0.0)
        self.balance += sol
        return sol, "papier"

    async def refresh_balance(self):
        return self.balance


class LiveTrader:
    """Echte Trades. Die Transaktion baut PumpPortal, signiert wird LOKAL mit deinem Key.

    Auf Tempo gebaut: Guthaben wird GLEICHZEITIG mit dem Bauen der Transaktion gelesen (kein Extra-Umweg vorher),
    die signierte Transaktion geht gleichzeitig an mehrere RPCs (der schnellste gewinnt), Bestätigung wird alle
    0,4 s geprüft."""
    live = True

    def __init__(self, cfg, session: aiohttp.ClientSession, rpc):
        from solders.keypair import Keypair  # nur für live nötig
        from pump import Rpc
        self.cfg, self.s, self.rpc = cfg, session, rpc
        self.kp = Keypair.from_base58_string(cfg.PRIVATE_KEY.strip())
        self.pubkey = str(self.kp.pubkey())
        self.balance = 0.0
        self.speed = None                     # wird vom Bot gesetzt (misst Entscheidung → abgeschickt)
        self.senders = [rpc] + [Rpc(session, u) for u in cfg.send_urls if u != rpc.url]
        self.api_key = cfg.PUMPPORTAL_API_KEY.strip()     # gesetzt → Lightning (schnellster Weg)
        self._bg = set()

    async def _build(self, action, mint, amount, in_sol, pool):
        body = {"publicKey": self.pubkey, "action": action, "mint": mint, "amount": amount,
                "denominatedInSol": "true" if in_sol else "false", "slippage": self.cfg.SLIPPAGE_PCT,
                "priorityFee": self.cfg.PRIORITY_FEE_SOL, "pool": pool}
        async with self.s.post(TRADE_URL, json=body, timeout=aiohttp.ClientTimeout(total=15)) as r:
            raw = await r.read()
            if r.status != 200:
                raise RuntimeError(f"PumpPortal {r.status}: {raw[:200]!r}")
        return raw

    async def _balance(self):
        try:
            return await self.rpc.sol_balance(self.pubkey)
        except Exception:  # noqa: BLE001
            return self.balance

    async def _send(self, tx_b64):
        """An alle RPCs gleichzeitig schicken; fertig, sobald der erste sie angenommen hat."""
        tasks = [asyncio.create_task(r.send(tx_b64)) for r in self.senders]
        err = None
        for fut in asyncio.as_completed(tasks):
            try:
                sig = await fut
            except Exception as e:  # noqa: BLE001
                err = err or e
                continue
            if sig:
                for t in tasks:               # die anderen laufen im Hintergrund zu Ende (schadet nicht)
                    if not t.done():
                        self._bg.add(t)
                        t.add_done_callback(self._done)
                return sig
        raise RuntimeError(f"Transaktion von keinem RPC angenommen: {err}")

    def _done(self, t):
        self._bg.discard(t)
        if not t.cancelled():
            t.exception()                     # Fehler der langsameren RPCs bewusst ignorieren

    async def _lightning(self, action, mint, amount, in_sol, pool):
        """Lightning: EIN Aufruf – PumpPortal baut, signiert und schickt die Transaktion über eigene schnelle
        Leitungen. → Signatur, oder None wenn PumpPortal sicher NICHTS gesendet hat (dann lokaler Weg)."""
        body = {"action": action, "mint": mint, "amount": amount, "denominatedInSol": "true" if in_sol else "false",
                "slippage": self.cfg.SLIPPAGE_PCT, "priorityFee": self.cfg.PRIORITY_FEE_SOL, "pool": pool,
                "skipPreflight": "true"}
        async with self.s.post(LIGHTNING_URL, params={"api-key": self.api_key}, json=body,
                               timeout=aiohttp.ClientTimeout(total=15)) as r:
            raw = await r.read()
        try:
            import json
            d = json.loads(raw)
        except ValueError:
            d = {}
        d = d if isinstance(d, dict) else {}
        if d.get("signature"):
            return d["signature"]
        if not (d.get("errors") or r.status >= 400):        # unklar, ob gesendet → NICHT doppelt kaufen
            raise RuntimeError(f"Lightning: unklare Antwort {r.status}: {raw[:120]!r}")
        log.warning("Lightning abgelehnt (%s): %s – nehme lokalen Weg", r.status, raw[:200])
        return None

    async def _trade(self, action, mint, amount, in_sol, pool):
        """→ (Signatur, Guthaben direkt vor dem Trade)"""
        t0 = time.perf_counter()
        sig = None
        if getattr(self, "api_key", ""):
            sig, before = await asyncio.gather(self._lightning(action, mint, amount, in_sol, pool), self._balance())
        if sig is None:
            from solders.transaction import VersionedTransaction
            raw, before = await asyncio.gather(self._build(action, mint, amount, in_sol, pool), self._balance())
            unsigned = VersionedTransaction.from_bytes(raw)
            signed = VersionedTransaction(unsigned.message, [self.kp])
            sig = await self._send(base64.b64encode(bytes(signed)).decode())
        if self.speed is not None:
            self.speed.add_live(time.perf_counter() - t0)
        if not await self.rpc.confirmed(sig):
            raise RuntimeError(f"Transaktion nicht bestätigt: {sig}")
        return sig, before

    async def buy(self, mint, sol, curve):
        sig, before = await self._trade("buy", mint, sol, True, "pump")
        # Bestand und Guthaben GLEICHZEITIG lesen; nicht lange warten – verkauft wird ohnehin „100 %“
        tokens, after = 0.0, before
        for _ in range(4):
            tokens, after = await asyncio.gather(self.rpc.token_balance(self.pubkey, mint), self._balance())
            if tokens > 0:
                break
            await asyncio.sleep(0.3)
        if tokens <= 0:                           # RPC hinkt nach: aus der Curve schätzen
            tokens = curve.tokens_for(sol * (1 - self.cfg.FEE_PCT / 100)) if curve is not None else 1.0
        self.balance = after
        return tokens, max(before - after, sol), sig

    async def sell(self, mint, tokens, curve):
        # Erst direkt über die Bonding Curve (schnellster Weg); ist der Coin schon auf PumpSwap → "auto"
        try:
            sig, before = await self._trade("sell", mint, "100%", False, "pump")
        except Exception:  # noqa: BLE001
            sig, before = await self._trade("sell", mint, "100%", False, "auto")
        after = await self._balance()
        self.balance = after
        return max(after - before, 0.0), sig

    async def refresh_balance(self):
        self.balance = await self.rpc.sol_balance(self.pubkey)
        return self.balance
