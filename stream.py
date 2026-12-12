"""Kostenloser Live-Handelsstrom: jeder Kauf/Verkauf der verfolgten Coins.

Abonniert per Solana-RPC-WebSocket (logsSubscribe) die Logs jedes verfolgten Coins und
dekodiert das TradeEvent von pump.fun direkt daraus. Funktioniert mit dem öffentlichen RPC
(kein Key) und mit Helius (stabiler).
"""
import asyncio
import base64
import hashlib
import json
import logging
import struct
import time

import aiohttp

log = logging.getLogger("stream")
TRADE_DISC = hashlib.sha256(b"event:TradeEvent").digest()[:8]
B58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
SUPPLY = 1_000_000_000


def b58(b: bytes) -> str:
    n = int.from_bytes(b, "big")
    out = ""
    while n:
        n, r = divmod(n, 58)
        out = B58[r] + out
    return "1" * (len(b) - len(b.lstrip(b"\0"))) + out


def decode_trade(raw: bytes):
    """pump.fun TradeEvent → dict oder None."""
    if len(raw) < 129 or raw[:8] != TRADE_DISC:
        return None
    mint = b58(raw[8:40])
    sol, tok = struct.unpack_from("<QQ", raw, 40)
    is_buy = raw[56] == 1
    user = b58(raw[57:89])
    ts, vsol, vtok = struct.unpack_from("<qQQ", raw, 89)
    if not vtok:
        return None
    return {"mint": mint, "buy": is_buy, "sol": sol / 1e9, "tokens": tok / 1e6, "user": user,
            "mc": (vsol / 1e9) / (vtok / 1e6) * SUPPLY, "v_sol": vsol / 1e9, "v_tok": vtok / 1e6,
            "ts": ts}


def trades_from_logs(logs):
    for line in logs or ():
        if line.startswith("Program data: "):
            try:
                ev = decode_trade(base64.b64decode(line[14:]))
            except (ValueError, struct.error):
                ev = None
            if ev:
                yield ev


class TradeStream:
    """Hält für jeden gewünschten Mint ein logsSubscribe-Abo und meldet jeden Trade."""

    def __init__(self, session, url, max_subs=90):
        self.s, self.url, self.max_subs = session, url, max_subs
        self.ok = False
        self.events = 0
        self.errors = 0
        self.by_mint = {}
        self.sub_t = {}           # Mint -> Zeitpunkt des (letzten) Abos

    def covered_since(self, mint):
        """Seit wann kommen die Trades dieses Mints lückenlos an (oder None)."""
        return self.sub_t.get(mint) if self.ok and mint in self.by_mint else None

    async def run(self, wanted, on_trade, stop: asyncio.Event):
        backoff = 3
        while not stop.is_set():
            try:
                async with self.s.ws_connect(self.url, heartbeat=25, max_msg_size=0) as ws:
                    subs, pend, nid, seen = {}, {}, 0, {}
                    self.by_mint, self.sub_t = {}, {}
                    self.ok, backoff = True, 3
                    log.info("Handelsstrom verbunden")

                    async def sync():
                        nonlocal nid
                        while True:
                            want = list(wanted())[: self.max_subs]
                            want_set = set(want)
                            for m in want:
                                if m not in self.by_mint and m not in pend.values():
                                    nid += 1
                                    pend[nid] = m
                                    await ws.send_str(json.dumps({
                                        "jsonrpc": "2.0", "id": nid, "method": "logsSubscribe",
                                        "params": [{"mentions": [m]}, {"commitment": "processed"}]}))
                                    await asyncio.sleep(0.01)
                            for m, sid in list(self.by_mint.items()):
                                if m not in want_set:
                                    nid += 1
                                    self.by_mint.pop(m, None)
                                    self.sub_t.pop(m, None)
                                    subs.pop(sid, None)
                                    await ws.send_str(json.dumps({"jsonrpc": "2.0", "id": nid,
                                                                  "method": "logsUnsubscribe", "params": [sid]}))
                            await asyncio.sleep(0.15)   # neue Coins schnell abonnieren → Trades ab der 1. Sekunde

                    task = asyncio.create_task(sync())
                    try:
                        async for msg in ws:
                            if stop.is_set() or msg.type != aiohttp.WSMsgType.TEXT:
                                break
                            d = json.loads(msg.data)
                            if "id" in d and d["id"] in pend:
                                m = pend.pop(d["id"])
                                if "result" in d:
                                    subs[d["result"]] = m
                                    self.by_mint[m] = d["result"]
                                    self.sub_t[m] = time.time()
                                else:
                                    self.errors += 1
                                continue
                            if d.get("method") != "logsNotification":
                                continue
                            v = d["params"]["result"]["value"]
                            sig = v.get("signature")
                            if v.get("err") or sig in seen:
                                continue
                            seen[sig] = 1
                            if len(seen) > 2000:
                                seen = dict(list(seen.items())[-1000:])
                            now = time.time()
                            for ev in trades_from_logs(v.get("logs")):
                                self.events += 1
                                ev["t"] = now
                                ev["sig"] = sig
                                await on_trade(ev)
                    finally:
                        task.cancel()
                    log.info("Handelsstrom: Verbindung beendet – verbinde neu")
            except Exception as e:  # noqa: BLE001
                log.warning("Handelsstrom: %s %s", type(e).__name__, str(e)[:100])
            self.ok = False
            if not stop.is_set():
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, 120)


class MultiStream:
    """Mehrere Handelsquellen zusammen (z. B. PumpPortal + Solana-RPC). Doppelte Trades filtert der Bot."""

    def __init__(self, *streams):
        self.streams = streams

    @property
    def ok(self):
        return any(s.ok for s in self.streams)

    @property
    def events(self):
        return sum(s.events for s in self.streams)

    @property
    def by_mint(self):
        out = {}
        for s in self.streams:
            out.update(s.by_mint)
        return out

    def covered_since(self, mint):
        ts = [t for t in (s.covered_since(mint) for s in self.streams) if t is not None]
        return min(ts) if ts else None

    def sources(self):
        return [(type(s).__name__, s.ok, s.events) for s in self.streams]
