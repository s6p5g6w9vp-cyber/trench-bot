"""Kostenloser Live-Handelsstrom: jede Kauf/Verkauf-Transaktion der verfolgten Coins.

Nutzt den öffentlichen Solana-RPC-WebSocket (logsSubscribe je Coin) und dekodiert das
TradeEvent von pump.fun direkt aus den Programm-Logs. Kein API-Key, keine Kosten.
"""
import asyncio
import base64
import json
import logging
import struct
import time

import aiohttp

log = logging.getLogger("trench")
PUBLIC_WSS = "wss://api.mainnet-beta.solana.com"
TRADE_DISC = bytes.fromhex("bddb7fd34ee661ee")         # sha256("event:TradeEvent")[:8]
B58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"


def b58(b: bytes) -> str:
    n = int.from_bytes(b, "big")
    out = ""
    while n:
        n, r = divmod(n, 58)
        out = B58[r] + out
    pad = len(b) - len(b.lstrip(b"\0"))
    return "1" * pad + out


def decode_trade(raw: bytes):
    """pump.fun TradeEvent → dict im selben Format wie der PumpPortal-Stream."""
    if len(raw) < 8 + 32 + 8 + 8 + 1 + 32 + 8 + 8 + 8 or raw[:8] != TRADE_DISC:
        return None
    o = 8
    mint = b58(raw[o:o + 32]); o += 32
    sol, tok = struct.unpack_from("<QQ", raw, o); o += 16
    is_buy = raw[o] == 1; o += 1
    user = b58(raw[o:o + 32]); o += 32
    _ts, vsol, vtok = struct.unpack_from("<qQQ", raw, o)
    if not vtok:
        return None
    return {"mint": mint, "txType": "buy" if is_buy else "sell", "solAmount": sol / 1e9,
            "tokenAmount": tok / 1e6, "traderPublicKey": user,
            "vSolInBondingCurve": vsol / 1e9, "marketCapSol": (vsol / 1e9) / (vtok / 1e6) * 1e9, "pool": "pump"}


class TradeStream:
    def __init__(self, session, url=None, max_subs=90):
        self.s = session
        self.url = url or PUBLIC_WSS
        self.max_subs = max_subs
        self.ok = False
        self.events = 0
        self.errors = 0
        self.subs = {}            # Abo-ID -> Mint
        self.by_mint = {}         # Mint -> Abo-ID

    async def run(self, wanted, on_trade):
        """wanted(): aktuelle Liste der Mints; on_trade(dict): Rückruf je Trade."""
        backoff = 3
        while True:
            try:
                async with self.s.ws_connect(self.url, heartbeat=25, max_msg_size=0) as ws:
                    self.subs, self.by_mint, pend, nid = {}, {}, {}, 0
                    self.ok, backoff = True, 3
                    seen = []

                    async def sync():
                        nonlocal nid
                        while True:
                            want = list(wanted())[: self.max_subs]
                            ws_set = set(want)
                            for m in want:
                                if m not in self.by_mint and m not in pend.values():
                                    nid += 1
                                    pend[nid] = m
                                    await ws.send_str(json.dumps({"jsonrpc": "2.0", "id": nid, "method": "logsSubscribe",
                                                                  "params": [{"mentions": [m]}, {"commitment": "processed"}]}))
                                    await asyncio.sleep(0.05)
                            for m, sid in list(self.by_mint.items()):
                                if m not in ws_set:
                                    nid += 1
                                    self.by_mint.pop(m, None)
                                    self.subs.pop(sid, None)
                                    await ws.send_str(json.dumps({"jsonrpc": "2.0", "id": nid, "method": "logsUnsubscribe",
                                                                  "params": [sid]}))
                            await asyncio.sleep(1)

                    task = asyncio.create_task(sync())
                    try:
                        async for msg in ws:
                            if msg.type != aiohttp.WSMsgType.TEXT:
                                break
                            d = json.loads(msg.data)
                            if "id" in d and d["id"] in pend:
                                m = pend.pop(d["id"])
                                if "result" in d:
                                    self.subs[d["result"]] = m
                                    self.by_mint[m] = d["result"]
                                else:
                                    self.errors += 1
                                continue
                            if d.get("method") != "logsNotification":
                                continue
                            v = d["params"]["result"]["value"]
                            if v.get("err"):
                                continue
                            sig = v.get("signature")
                            if sig in seen:
                                continue
                            seen.append(sig)
                            if len(seen) > 500:
                                del seen[:250]
                            for line in v.get("logs") or ():
                                if line.startswith("Program data: "):
                                    try:
                                        ev = decode_trade(base64.b64decode(line[14:]))
                                    except (ValueError, struct.error):
                                        ev = None
                                    if ev:
                                        self.events += 1
                                        ev["t"] = time.time()
                                        await on_trade(ev)
                    finally:
                        task.cancel()
                    log.info("Trade-Stream: Verbindung vom Server beendet – verbinde neu")
            except Exception as e:  # noqa: BLE001
                log.warning("Trade-Stream: %s %s", type(e).__name__, str(e)[:80])
            self.ok = False
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, 120)
