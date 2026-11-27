#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
TRENCH BOT – Plan B (Echtzeit, läuft kostenlos auf Render)

- Sieht jeden Pump.fun-Trade live (PumpPortal WebSocket)
- Erkennt Bundles/Sniper in den ersten Sekunden, Unique Buyer, Top-10-Holder, Dev-Anteil
- Testet 3 Strategien auf dem Papier (realistische Verzögerung + Gebühren)
- Schickt echte Kaufsignale per Telegram NUR von Strategien, die nachweislich im Plus sind
- Speichert die Statistik in einer angepinnten Telegram-Nachricht (überlebt Neustarts)
- Hält sich selbst wach (Render Free schläft sonst nach 15 Min ein)
- Telegram-Befehl: /bericht

Umgebungsvariablen (in Render eintragen):
  TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID
Keine Finanzberatung. Kauft NICHT selbst.
"""
import asyncio
import json
import logging
import os
import time
from collections import deque
from datetime import datetime

try:
    from zoneinfo import ZoneInfo
    TZ = ZoneInfo("Europe/Vienna")
except Exception:  # pragma: no cover
    TZ = None

SUPPLY = 1_000_000_000
PUMPPORTAL_WS = "wss://pumpportal.fun/api/data"
DEXSCREENER = "https://api.dexscreener.com/tokens/v1/solana/"

CFG = {
    "MIN_TRADES": 12,        # Test-Trades bis zur Freischaltung
    "MIN_AVG_PCT": 5,        # Ø-Ergebnis nach Gebühren mind. +5 %
    "MIN_WINRATE": 35,       # Trefferquote mind. 35 %
    "FEE_PCT": 5,            # Gebühren pro Trade (Kauf + Verkauf), geschätzt
    "ENTRY_DELAY_S": 30,     # so lange brauchst du realistisch zum Kaufen
    "REPORT_HOURS": [9, 21],
    "EARLY_WINDOW_S": 3,     # Käufe in den ersten Sekunden = Bundle/Sniper
}

STRATS = {
    "R1": dict(name="Saubere Final Stretch", prog=(55, 80), min_age=180, min_unique=60,
               top10=25, bundle=10, dev=5, ratio2m=1.3, min_buys2m=15,
               sl=30, tp=2.0, tp_pct=50, trail=35, hold=60),
    "R2": dict(name="Sauberer Frühstart", prog=(20, 45), max_age=300, min_unique=30,
               top10=25, bundle=8, dev=5, ratio2m=2.0, min_buys2m=15,
               sl=35, tp=2.0, tp_pct=50, trail=40, hold=45),
    "R3": dict(name="Kaufdruck-Welle", prog=(30, 75), min_age=60, min_unique=25,
               top10=25, bundle=10, dev=5, new_buyers60=20, inflow60=5.0,
               sl=30, tp=2.0, tp_pct=50, trail=35, hold=45),
}

log = logging.getLogger("planb")


# ============================================================ Token-Daten
class Token:
    __slots__ = ("mint", "sym", "name", "creator", "created", "bal", "buyers", "buys", "sells",
                 "vol", "early", "dev_sold", "vsol", "mcap", "last", "recent", "migrated", "entered")

    def __init__(self, mint, sym, name, creator, now):
        self.mint, self.sym, self.name, self.creator, self.created = mint, sym, name, creator, now
        self.bal, self.buyers = {}, set()
        self.buys = self.sells = 0
        self.vol = self.early = 0.0
        self.dev_sold = False
        self.vsol = self.mcap = 0.0
        self.last = now
        self.recent = deque()           # (ts, trader, is_buy, sol, first_buy)
        self.migrated = False
        self.entered = set()            # Strategien, die schon eingestiegen sind

    def progress(self):
        return max(0.0, min(100.0, (self.vsol - 30) / 85 * 100))

    def top10(self):
        vals = sorted((v for v in self.bal.values() if v > 0), reverse=True)[:10]
        return sum(vals) / SUPPLY * 100

    def dev_pct(self):
        return max(self.bal.get(self.creator, 0.0), 0.0) / SUPPLY * 100

    def bundle_pct(self):
        return self.early / SUPPLY * 100

    def window(self, now, secs):
        buys = sells = new = 0
        inflow = 0.0
        for ts, _tr, is_buy, sol, first in self.recent:
            if now - ts > secs:
                continue
            if is_buy:
                buys += 1
                inflow += sol
                new += 1 if first else 0
            else:
                sells += 1
                inflow -= sol
        return buys, sells, new, inflow


# ============================================================ Strategie-Engine
class Engine:
    def __init__(self, notify, clock=time.time):
        self.notify = notify            # async def notify(text)
        self.clock = clock
        self.tokens = {}
        self.pos = {}                   # key "R1:mint" -> dict
        self.stats = {k: {"n": 0, "r": [], "live": 0} for k in STRATS}
        self.sub, self.unsub = set(), set()
        self.dirty = False              # Statistik muss gespeichert werden

    # ---------- Events
    async def on_msg(self, m):
        tx = m.get("txType")
        if tx == "create":
            self.on_create(m)
        elif tx in ("buy", "sell"):
            await self.on_trade(m)
        elif tx == "migrate":
            t = self.tokens.get(m.get("mint"))
            if t:
                t.migrated = True

    def on_create(self, m):
        mint = m.get("mint")
        if not mint or mint in self.tokens:
            return
        now = self.clock()
        t = Token(mint, (m.get("symbol") or "?")[:20], (m.get("name") or "")[:40],
                  m.get("traderPublicKey", ""), now)
        ib = float(m.get("initialBuy") or 0)
        if ib > 0:
            t.bal[t.creator] = ib
        t.vsol = float(m.get("vSolInBondingCurve") or 0)
        t.mcap = float(m.get("marketCapSol") or 0)
        self.tokens[mint] = t
        self.sub.add(mint)

    async def on_trade(self, m):
        t = self.tokens.get(m.get("mint"))
        if not t:
            return
        now = self.clock()
        tr = m.get("traderPublicKey", "")
        amt = float(m.get("tokenAmount") or 0)
        sol = float(m.get("solAmount") or 0)
        is_buy = m["txType"] == "buy"
        t.last = now
        t.vol += sol
        if is_buy:
            first = tr not in t.buyers and tr != t.creator
            t.buys += 1
            t.buyers.add(tr)
            t.bal[tr] = t.bal.get(tr, 0.0) + amt
            if tr != t.creator and now - t.created <= CFG["EARLY_WINDOW_S"]:
                t.early += amt
        else:
            first = False
            t.sells += 1
            t.bal[tr] = max(0.0, t.bal.get(tr, 0.0) - amt)
            if tr == t.creator:
                t.dev_sold = True
        nb = m.get("newTokenBalance")
        if nb is not None:
            try:
                t.bal[tr] = float(nb)
            except (TypeError, ValueError):
                pass
        if m.get("vSolInBondingCurve") is not None:
            t.vsol = float(m["vSolInBondingCurve"])
        if m.get("marketCapSol") is not None:
            t.mcap = float(m["marketCapSol"])
        t.recent.append((now, tr, is_buy, sol, first))
        while t.recent and now - t.recent[0][0] > 180:
            t.recent.popleft()
        if not t.migrated:
            await self.check_entries(t, now)

    # ---------- Einstieg
    async def check_entries(self, t, now):
        prog, age = t.progress(), now - t.created
        for k, S in STRATS.items():
            if k in t.entered or not (S["prog"][0] <= prog <= S["prog"][1]):
                continue
            if age < S.get("min_age", 0) or age > S.get("max_age", 1e9):
                continue
            if len(t.buyers) < S["min_unique"] or t.bundle_pct() > S["bundle"] or t.dev_pct() > S["dev"]:
                continue
            if t.top10() > S["top10"]:
                continue
            if "ratio2m" in S:
                b, s, _new, _in = t.window(now, 120)
                if b < S["min_buys2m"] or b / max(1, s) < S["ratio2m"]:
                    continue
            if "new_buyers60" in S:
                _b, _s, new, inflow = t.window(now, 60)
                if new < S["new_buyers60"] or inflow < S["inflow60"]:
                    continue
            t.entered.add(k)
            await self.enter(k, t, now, prog)

    async def enter(self, k, t, now, prog):
        S = STRATS[k]
        self.pos[f"{k}:{t.mint}"] = {"s": t.sym, "sig": now, "e": 0.0, "pk": 1.0, "tp": 0, "px": 0.0, "x": 1.0}
        if not self.is_live(k):
            return
        await self.notify(
            f"🟢 <b>KAUF-SIGNAL {esc(t.sym)}</b> · {k} {S['name']}\n"
            f"Curve {prog:.0f}% · {len(t.buyers)} Käufer · Top10 {t.top10():.0f}% · Bundle {t.bundle_pct():.0f}% · Dev {t.dev_pct():.1f}%\n"
            f"Plan: TP {S['tp']:.0f}x ({S['tp_pct']}%) · SL −{S['sl']}% · max. {S['hold']} Min\n\n"
            f"CA (antippen = kopieren):\n<code>{t.mint}</code>\n\n"
            f"➡️ Axiom: Paste CA, 0.05 SOL kaufen, TP +{(S['tp'] - 1) * 100:.0f}% ({S['tp_pct']}%) und SL −{S['sl']}% setzen")

    # ---------- Positionen (Kurse kommen von DexScreener, in USD)
    def open_mints(self):
        return list({key.split(":", 1)[1] for key in self.pos})

    async def on_prices(self, prices):
        now = self.clock()
        for key in list(self.pos):
            k, mint = key.split(":", 1)
            S, o = STRATS[k], self.pos[key]
            fdv = prices.get(mint)
            if not o["e"]:                                   # Einstieg nach realistischer Verzögerung
                if now - o["sig"] >= CFG["ENTRY_DELAY_S"]:
                    if fdv:
                        o["e"] = fdv
                    elif now - o["sig"] > 300:
                        del self.pos[key]
                continue
            held = (now - o["sig"]) / 60
            if not fdv:
                if held > S["hold"] + 10:
                    await self.close(key, o["x"], "Zeitlimit (keine Kursdaten)")
                continue
            x = fdv / o["e"]
            o["x"], o["pk"] = x, max(o["pk"], x)
            if x <= 1 - S["sl"] / 100:
                await self.close(key, x, "Stop-Loss")
            elif not o["tp"] and x >= S["tp"]:
                o["tp"], o["px"] = 1, x
                if self.is_live(k):
                    await self.notify(f"🟡 <b>{esc(o['s'])}: {S['tp_pct']}% verkaufen</b> · {k}\nTake-Profit · {x:.2f}x\n<code>{mint}</code>")
            elif o["tp"] and x <= o["pk"] * (1 - S["trail"] / 100):
                await self.close(key, x, "Trailing-Stop")
            elif held > S["hold"]:
                await self.close(key, x, "Zeitlimit")

    async def close(self, key, x, why):
        k, mint = key.split(":", 1)
        S, o = STRATS[k], self.pos.pop(key)
        part = S["tp_pct"] / 100 if o["tp"] else 0
        net = part * o["px"] + (1 - part) * x - CFG["FEE_PCT"] / 100
        was_live = self.is_live(k)
        st = self.stats[k]
        st["n"] += 1
        st["r"] = (st["r"] + [round((net - 1) * 100, 1)])[-20:]
        self.dirty = True
        if was_live:
            await self.notify(f"{'✅' if net > 1 else '🔴'} <b>{esc(o['s'])}: ALLES verkaufen</b> · {k}\n{why} · {x:.2f}x\n"
                              f"Ergebnis inkl. Gebühren: {pct(net)}\n<code>{mint}</code>")
        live = self.is_live(k)
        if live and not st["live"]:
            st["live"] = 1
            await self.notify(f"🚀 <b>{k} {S['name']} ist jetzt LIVE</b>\n{summary(st)}\nAb jetzt bekommst du echte Kaufsignale. Klein starten (0.05 SOL).")
        elif not live and st["live"]:
            st["live"] = 0
            await self.notify(f"⏸ <b>{k} {S['name']} pausiert</b>\n{summary(st)}\nKeine Kaufsignale mehr, bis sie wieder profitabel ist.")

    def is_live(self, k):
        st = self.stats[k]
        r = st["r"][-CFG["MIN_TRADES"]:]
        if len(r) < CFG["MIN_TRADES"]:
            return False
        avg = sum(r) / len(r)
        wr = sum(1 for v in r if v > 0) / len(r) * 100
        if st["live"]:
            return avg > 0
        return avg >= CFG["MIN_AVG_PCT"] and wr >= CFG["MIN_WINRATE"]

    def report(self):
        lines = []
        for k, S in STRATS.items():
            st = self.stats[k]
            n_open = sum(1 for key in self.pos if key.startswith(k + ":"))
            status = "✅ LIVE" if self.is_live(k) else (f"🧪 Test ({len(st['r'])}/{CFG['MIN_TRADES']})"
                                                        if len(st["r"]) < CFG["MIN_TRADES"] else "⛔ nicht profitabel")
            lines.append(f"<b>{k} {S['name']}</b> – {status}\n{summary(st)}" + (f" · {n_open} offen" if n_open else ""))
        return ("📊 <b>Bericht Plan B (Echtzeit)</b>\n\n" + "\n\n".join(lines) +
                f"\n\nBeobachtet gerade: {len(self.tokens)} Coins.\nKaufsignale kommen nur von ✅ LIVE-Strategien.")

    # ---------- Aufräumen
    def prune(self):
        now = self.clock()
        keep = set(self.open_mints())
        for mint, t in list(self.tokens.items()):
            if mint in keep:
                continue
            age, idle, prog = now - t.created, now - t.last, t.progress()
            dead = (age > 120 and len(t.buyers) < 5) or (age > 600 and prog < 15) or idle > 180
            if t.migrated or dead or age > 3600:
                del self.tokens[mint]
                self.sub.discard(mint)
                self.unsub.add(mint)

    def state(self):
        return {"stats": self.stats}

    def load(self, data):
        for k, v in (data.get("stats") or {}).items():
            if k in self.stats and isinstance(v, dict):
                self.stats[k] = {"n": int(v.get("n", 0)), "r": list(v.get("r", []))[-20:], "live": int(v.get("live", 0))}


def summary(st):
    r = st["r"]
    if not r:
        return "noch keine Trades"
    avg = sum(r) / len(r)
    wr = round(sum(1 for v in r if v > 0) / len(r) * 100)
    return f"{st['n']} Trades · {wr}% Treffer · Ø {'+' if avg >= 0 else ''}{avg:.0f}% (letzte {len(r)}, inkl. Gebühren)"


def esc(s):
    return str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def pct(r):
    p = (r - 1) * 100
    return f"{'+' if p >= 0 else ''}{p:.0f}%"


# ============================================================ Telegram (inkl. Speicher)
class Telegram:
    MARK = "📌 Bot-Speicher – bitte nicht löschen\n"

    def __init__(self, session, token, chat):
        self.s, self.api, self.chat = session, f"https://api.telegram.org/bot{token}/", str(chat)
        self.mem_id = None
        self.offset = 0

    async def call(self, method, **data):
        try:
            async with self.s.post(self.api + method, json=data) as r:
                j = await r.json(content_type=None)
                if not j.get("ok"):
                    log.warning("Telegram %s: %s", method, str(j)[:200])
                return j
        except Exception as e:
            log.warning("Telegram %s fehlgeschlagen: %s", method, e)
            return {}

    async def send(self, text):
        return await self.call("sendMessage", chat_id=self.chat, text=text, parse_mode="HTML",
                               disable_web_page_preview=True)

    async def load_memory(self):
        j = await self.call("getChat", chat_id=self.chat)
        pm = (j.get("result") or {}).get("pinned_message") or {}
        txt = pm.get("text") or ""
        if txt.startswith(self.MARK.strip()[:10]) or "Bot-Speicher" in txt[:40]:
            self.mem_id = pm.get("message_id")
            try:
                return json.loads(txt.split("\n", 1)[1])
            except Exception:
                return {}
        return {}

    async def save_memory(self, data):
        text = self.MARK + json.dumps(data, separators=(",", ":"))
        if self.mem_id:
            j = await self.call("editMessageText", chat_id=self.chat, message_id=self.mem_id, text=text)
            if j.get("ok") or "not modified" in str(j):
                return
        j = await self.call("sendMessage", chat_id=self.chat, text=text, disable_notification=True)
        mid = (j.get("result") or {}).get("message_id")
        if mid:
            self.mem_id = mid
            await self.call("pinChatMessage", chat_id=self.chat, message_id=mid, disable_notification=True)

    async def commands(self):
        j = await self.call("getUpdates", offset=self.offset, timeout=0)
        out = []
        for u in j.get("result") or []:
            self.offset = u["update_id"] + 1
            msg = u.get("message") or {}
            if str((msg.get("chat") or {}).get("id")) == self.chat:
                out.append((msg.get("text") or "").strip().lower())
        return out


# ============================================================ Hauptprogramm
async def main():
    import aiohttp
    import websockets
    from aiohttp import web

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    token, chat = os.environ.get("TELEGRAM_BOT_TOKEN", "").strip(), os.environ.get("TELEGRAM_CHAT_ID", "").strip()
    if not token or not chat:
        raise SystemExit("TELEGRAM_BOT_TOKEN und TELEGRAM_CHAT_ID fehlen (in Render unter Environment eintragen).")

    session = aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=20))
    tg = Telegram(session, token, chat)
    engine = Engine(tg.send)
    engine.load(await tg.load_memory())
    ws_holder = {"ws": None, "msgs": 0}

    # --- kleine Webseite (für Render + Wachhalten)
    async def health(_req):
        return web.Response(text=f"Plan B läuft. Coins: {len(engine.tokens)}, offen: {len(engine.pos)}, Nachrichten: {ws_holder['msgs']}")
    app = web.Application()
    app.router.add_get("/", health)
    runner = web.AppRunner(app)
    await runner.setup()
    await web.TCPSite(runner, "0.0.0.0", int(os.environ.get("PORT", "10000"))).start()

    await tg.send("✅ <b>Plan B (Echtzeit) läuft</b>\nIch teste 3 Strategien live auf dem Papier:\n" +
                  "\n".join(f"• {k} {S['name']}" for k, S in STRATS.items()) +
                  f"\n\nEchte Kaufsignale erst nach {CFG['MIN_TRADES']} profitablen Test-Trades. Berichte um 9 und 21 Uhr, "
                  "jederzeit mit /bericht.\n\nKeine Finanzberatung.")

    async def stream():
        backoff = 1
        while True:
            try:
                async with websockets.connect(PUMPPORTAL_WS, ping_interval=20, max_size=2 ** 22) as ws:
                    log.info("PumpPortal verbunden")
                    await ws.send(json.dumps({"method": "subscribeNewToken"}))
                    await ws.send(json.dumps({"method": "subscribeMigration"}))
                    if engine.tokens:
                        await ws.send(json.dumps({"method": "subscribeTokenTrade", "keys": list(engine.tokens)}))
                    ws_holder["ws"], backoff = ws, 1
                    async for raw in ws:
                        ws_holder["msgs"] += 1
                        try:
                            await engine.on_msg(json.loads(raw))
                        except Exception as e:
                            log.warning("Event-Fehler: %s", e)
            except Exception as e:
                log.warning("Verbindung weg (%s), neu in %ss", e, backoff)
            ws_holder["ws"] = None
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, 60)

    async def subscriptions():
        while True:
            await asyncio.sleep(2)
            ws = ws_holder["ws"]
            engine.prune()
            if ws is None:
                continue
            try:
                if engine.sub:
                    await ws.send(json.dumps({"method": "subscribeTokenTrade", "keys": list(engine.sub)}))
                    engine.sub.clear()
                if engine.unsub:
                    await ws.send(json.dumps({"method": "unsubscribeTokenTrade", "keys": list(engine.unsub)}))
                    engine.unsub.clear()
            except Exception as e:
                log.warning("Abo-Fehler: %s", e)

    async def prices():
        while True:
            await asyncio.sleep(15)
            mints = engine.open_mints()
            if not mints:
                continue
            out = {}
            for i in range(0, len(mints), 30):
                try:
                    async with session.get(DEXSCREENER + ",".join(mints[i:i + 30])) as r:
                        data = await r.json(content_type=None)
                except Exception as e:
                    log.warning("DexScreener: %s", e)
                    continue
                for p in data if isinstance(data, list) else (data or {}).get("pairs") or []:
                    m = (p.get("baseToken") or {}).get("address")
                    v = float((p.get("volume") or {}).get("h24") or 0)
                    fdv = float(p.get("fdv") or p.get("marketCap") or 0)
                    if m and fdv and (m not in out or v > out[m][1]):
                        out[m] = (fdv, v)
            try:
                await engine.on_prices({m: fv[0] for m, fv in out.items()})
            except Exception as e:
                log.warning("Positions-Fehler: %s", e)

    async def housekeeping():
        last_rep, last_ping = None, 0
        url = os.environ.get("RENDER_EXTERNAL_URL", "")
        while True:
            await asyncio.sleep(20)
            now = datetime.now(TZ) if TZ else datetime.now()
            stamp = now.strftime("%Y%m%d-%H")
            if now.hour in CFG["REPORT_HOURS"] and stamp != last_rep:
                last_rep = stamp
                await tg.send(engine.report())
            for cmd in await tg.commands():
                if cmd.startswith("/bericht") or cmd.startswith("/report") or cmd.startswith("/status"):
                    await tg.send(engine.report())
            if engine.dirty:
                engine.dirty = False
                await tg.save_memory(engine.state())
            if url and time.time() - last_ping > 240:          # wach bleiben (Render Free)
                last_ping = time.time()
                try:
                    async with session.get(url) as r:
                        await r.read()
                except Exception:
                    pass

    await asyncio.gather(stream(), subscriptions(), prices(), housekeeping())


if __name__ == "__main__":
    asyncio.run(main())
