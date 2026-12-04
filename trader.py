"""Kaufen/Verkaufen: Papier (Spielgeld) oder live über die PumpPortal Local-API (Wallet bleibt bei dir)."""
import asyncio
import base64
import logging

import aiohttp

log = logging.getLogger("trader")
TRADE_URL = "https://pumpportal.fun/api/trade-local"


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
    """Echte Trades. Die Transaktion baut PumpPortal, signiert wird LOKAL mit deinem Key."""
    live = True

    def __init__(self, cfg, session: aiohttp.ClientSession, rpc):
        from solders.keypair import Keypair  # nur für live nötig
        self.cfg, self.s, self.rpc = cfg, session, rpc
        self.kp = Keypair.from_base58_string(cfg.PRIVATE_KEY.strip())
        self.pubkey = str(self.kp.pubkey())
        self.balance = 0.0

    async def _trade(self, action, mint, amount, in_sol, pool):
        from solders.transaction import VersionedTransaction
        body = {"publicKey": self.pubkey, "action": action, "mint": mint, "amount": amount,
                "denominatedInSol": "true" if in_sol else "false", "slippage": self.cfg.SLIPPAGE_PCT,
                "priorityFee": self.cfg.PRIORITY_FEE_SOL, "pool": pool}
        async with self.s.post(TRADE_URL, json=body, timeout=aiohttp.ClientTimeout(total=15)) as r:
            raw = await r.read()
            if r.status != 200:
                raise RuntimeError(f"PumpPortal {r.status}: {raw[:200]!r}")
        unsigned = VersionedTransaction.from_bytes(raw)
        signed = VersionedTransaction(unsigned.message, [self.kp])
        sig = await self.rpc.send(base64.b64encode(bytes(signed)).decode())
        if not await self.rpc.confirmed(sig):
            raise RuntimeError(f"Transaktion nicht bestätigt: {sig}")
        return sig

    async def buy(self, mint, sol, curve):
        before = await self.rpc.sol_balance(self.pubkey)
        sig = await self._trade("buy", mint, sol, True, "pump")
        tokens = 0.0
        for _ in range(10):                       # Bestand kann kurz verzögert sichtbar sein
            tokens = await self.rpc.token_balance(self.pubkey, mint)
            if tokens > 0:
                break
            await asyncio.sleep(1)
        after = await self.rpc.sol_balance(self.pubkey)
        self.balance = after
        if tokens <= 0:
            raise RuntimeError(f"Kauf bestätigt, aber keine Tokens gefunden ({sig})")
        return tokens, max(before - after, sol), sig

    async def sell(self, mint, tokens, curve):
        before = await self.rpc.sol_balance(self.pubkey)
        # "auto" verkauft auch, wenn der Coin schon von der Curve auf PumpSwap gewechselt ist
        sig = await self._trade("sell", mint, "100%", False, "auto")
        after = await self.rpc.sol_balance(self.pubkey)
        self.balance = after
        return max(after - before, 0.0), sig

    async def refresh_balance(self):
        self.balance = await self.rpc.sol_balance(self.pubkey)
        return self.balance
