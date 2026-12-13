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


# ---------------------------------------------------------------- Neue Coins direkt aus der Blockchain
PUMP_PROGRAM = "6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P"
PUMP_MINT_AUTH = "TSLvdd1pWpHVjahSpsvCXUbgwsL3JAcvokwaKt1eokM"   # kommt NUR in pump.fun-„create“ vor
CREATE_DISC = hashlib.sha256(b"event:CreateEvent").digest()[:8]


def _curve_pda(mint):
    """Bonding-Curve-Adresse eines Mints – zur Kontrolle, dass richtig dekodiert wurde."""
    try:
        from solders.pubkey import Pubkey
        prog = Pubkey.from_string(PUMP_PROGRAM)
        return str(Pubkey.find_program_address([b"bonding-curve", bytes(Pubkey.from_string(mint))], prog)[0])
    except Exception:  # noqa: BLE001
        return None


def decode_create(raw: bytes):
    """pump.fun CreateEvent → dict oder None (name, symbol, uri, mint, bonding_curve, user, creator, ts …)."""
    if raw[:8] != CREATE_DISC:
        return None
    o, out = 8, {}
    for k in ("name", "symbol", "uri"):
        (n,) = struct.unpack_from("<I", raw, o)
        if n > 400:
            return None
        out[k] = raw[o + 4:o + 4 + n].decode("utf-8", "replace")
        o += 4 + n
    for k in ("mint", "curve", "user", "creator"):
        out[k] = b58(raw[o:o + 32])
        o += 32
    (out["ts"],) = struct.unpack_from("<q", raw, o)
    o += 8
    if len(raw) >= o + 16:
        vt, vs = struct.unpack_from("<QQ", raw, o)
        out["v_tok"], out["v_sol"] = vt / 1e6, vs / 1e9
    return out


def launch_from_logs(logs):
    """Logs einer pump.fun-„create“-Transaktion → Launch im Format von pump.launch_from_msg (oder None).
    Streng geprüft: die Bonding-Curve-Adresse muss zur Mint passen, sonst lieber nichts melden."""
    from pump import Curve
    cr, trades = None, []
    for line in logs or ():
        if not line.startswith("Program data: "):
            continue
        try:
            raw = base64.b64decode(line[14:])
        except ValueError:
            continue
        try:
            if raw[:8] == CREATE_DISC and cr is None:
                cr = decode_create(raw)
            else:
                ev = decode_trade(raw)
                if ev:
                    trades.append(ev)
        except (struct.error, IndexError):
            continue
    if not cr or _curve_pda(cr["mint"]) != cr["curve"]:
        return None
    dev = cr["creator"] or cr["user"]
    buy = next((t for t in trades if t["mint"] == cr["mint"] and t["buy"]), None)
    if buy:
        start = Curve(buy["v_sol"], buy["v_tok"])
        dev_sol, dev_tok = buy["sol"], buy["tokens"]
    elif cr.get("v_sol") and cr.get("v_tok"):
        start = Curve(cr["v_sol"], cr["v_tok"])
        dev_sol, dev_tok = 0.0, 0.0
    else:
        return None
    if not (20 <= start.v_sol <= 300 and 1e8 <= start.v_tok <= 1.1e9):   # unplausibel → PumpPortal abwarten
        return None
    return {"mint": cr["mint"], "curve": cr["curve"], "dev": dev, "name": cr["name"][:40],
            "symbol": (cr["symbol"] or "?")[:16], "uri": cr["uri"], "dev_sol": dev_sol, "dev_tokens": dev_tok,
            "start": start, "ts": cr["ts"]}


class LaunchStream:
    """Meldet neue pump.fun-Coins direkt per Solana-WebSocket („processed“) – parallel zu PumpPortal.
    Es zählt, wer zuerst meldet; doppelte Meldungen filtert der Bot."""

    def __init__(self, session, url):
        self.s, self.url = session, url
        self.ok = False
        self.events = 0

    async def run(self, on_launch, stop: asyncio.Event):
        backoff = 3
        while not stop.is_set():
            try:
                async with self.s.ws_connect(self.url, heartbeat=25, max_msg_size=0) as ws:
                    await ws.send_str(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "logsSubscribe",
                                                  "params": [{"mentions": [PUMP_MINT_AUTH]},
                                                             {"commitment": "processed"}]}))
                    self.ok, backoff = True, 3
                    log.info("Start-Erkenner (Blockchain) verbunden")
                    async for msg in ws:
                        if stop.is_set() or msg.type != aiohttp.WSMsgType.TEXT:
                            break
                        d = json.loads(msg.data)
                        if d.get("method") != "logsNotification":
                            continue
                        v = d["params"]["result"]["value"]
                        if v.get("err"):
                            continue
                        la = launch_from_logs(v.get("logs"))
                        if la:
                            self.events += 1
                            la["src"] = "chain"
                            await on_launch(la)
            except Exception as e:  # noqa: BLE001
                log.warning("Start-Erkenner: %s %s", type(e).__name__, str(e)[:100])
            self.ok = False
            if not stop.is_set():
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, 120)
