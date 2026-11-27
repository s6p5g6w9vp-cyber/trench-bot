#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
TRENCH BOT – Moonshot-Labor (läuft kostenlos auf Render, nur Gratis-Daten)

Ziel: Coins finden, die 10x–1000x machen. Lotterie-Prinzip: viele kleine Einsätze,
die meisten verlieren, wenige große Gewinner sollen alles bezahlen.
  M1 Moonshot früh (25–45 % Curve) · M2 Moonshot Final Stretch · M3 Moonshot nach Migration
Ausstieg: bei 3x die Hälfte verkaufen (Einsatz gesichert), Rest bis −60 % vom Hoch oder 7 Tage.
Alles zuerst auf dem Papier. Echte Signale erst, wenn eine Strategie nach 40 Trades im Schnitt im Plus ist.
Neue Coins live über PumpPortal, Kurse alle 12 s über DexScreener, Top-Holder über Helius.

Umgebungsvariablen (Render): TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID, HELIUS_RPC
Keine Finanzberatung. Kauft NICHT selbst.
"""
import asyncio
import json
import logging
import os
import time
from datetime import datetime

try:
    from zoneinfo import ZoneInfo
    TZ = ZoneInfo("Europe/Vienna")
except Exception:  # pragma: no cover
    TZ = None

PUMPPORTAL_WS = "wss://pumpportal.fun/api/data"
DS_TOKENS = "https://api.dexscreener.com/tokens/v1/solana/"
DS_BOOSTS = "https://api.dexscreener.com/token-boosts/top/v1"
PF_LIST = "https://frontend-api-v3.pump.fun/coins?offset={o}&limit=50&sort=last_trade_timestamp&order=DESC&includeNsfw=true"
WSOL = "So11111111111111111111111111111111111111112"
STABLES = {WSOL, "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v", "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"}

CFG = {
    "MIN_TRADES": 12, "MIN_AVG_PCT": 5, "MIN_WINRATE": 35,
    "REPORT_HOURS": [9, 21],
    "FAST_S": 12, "SLOW_S": 60,
    "MAX_WATCH": 120, "MAX_RPC": 3,
}

# Moonshot-Ausstieg: bei 3x die Hälfte verkaufen (Einsatz + Gewinn gesichert),
# Rest laufen lassen bis −60 % vom Hoch oder 7 Tage. Stop-Loss bewusst weit (−50 %).
MOON = dict(sl=50, tp=3.0, tp_pct=50, trail=60, hold=7 * 24 * 60, fee=5, delay=30)
STRATS = {
    "M1": dict(MOON, name="Moonshot früh", kind="bond", prog=(25, 45), max_age=10, buys5=15, ratio5=2.0,
               avg=15, m5max=200, top10=25, dev=5),
    "M2": dict(MOON, name="Moonshot Final Stretch", kind="bond", prog=(55, 80), min_age=3, buys5=20, ratio5=1.4,
               avg=20, m5max=120, top10=25, dev=5),
    "M3": dict(MOON, name="Moonshot nach Migration", kind="mig", mig_age=(15, 120), mc=(40e3, 6e5), liq=1e4,
               ratio1=1.1, m5=(-10, 20), top10=25),
}
MIN_N = 40          # Lotterie-Strategien brauchen viele Versuche, bevor man etwas sagen kann
MIN_AVG = 10        # Ø nach Gebühren mind. +10 % pro Einsatz

log = logging.getLogger("bot")


def f(x, d=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return d


def esc(s):
    return str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def pct(r):
    p = (r - 1) * 100
    return f"{'+' if p >= 0 else ''}{p:.0f}%"


def fmt(n):
    return f"{n / 1e6:.2f}M" if n >= 1e6 else f"{n / 1e3:.1f}k" if n >= 1e3 else f"{n:.0f}"


def progress_from_pair(p):
    mc_sol = f(p.get("priceNative")) * 1e9
    if mc_sol <= 0:
        return 0.0
    return max(0.0, min(100.0, ((mc_sol * 32.19) ** 0.5 - 30) / 85 * 100))


def parse_pairs(data):
    """DexScreener-Antwort → {mint: {"bond": pair, "best": pair}}"""
    out = {}
    for p in data if isinstance(data, list) else (data or {}).get("pairs") or []:
        m = (p.get("baseToken") or {}).get("address")
        if not m:
            continue
        o = out.setdefault(m, {})
        if p.get("dexId") == "pumpfun":
            o["bond"] = p
        v = f((p.get("volume") or {}).get("h24"))
        if "best" not in o or v > f((o["best"].get("volume") or {}).get("h24")):
            o["best"] = p
    for o in out.values():
        if o.get("best") is not o.get("bond") and o.get("best") and o["best"].get("dexId") != "pumpfun":
            o.pop("bond", None)           # bereits migriert
    return out


# ============================================================ Engine
class Engine:
    def __init__(self, notify, top10_fn=None, clock=time.time):
        self.notify, self.top10_fn, self.clock = notify, top10_fn, clock
        self.watch = {}        # mint -> {"t": ts, "prog": float, "dev": float}
        self.seen = {}         # "K:mint" -> ts
        self.pos = {}          # "K:mint" -> dict
        self.stats = {k: {"n": 0, "r": [], "live": 0} for k in STRATS}
        self.dirty = False

    # ---------- Entdeckung
    def add_bond(self, mint, prog=None, dev=0.0):
        if not mint or mint in STABLES:
            return
        w = self.watch.get(mint)
        if w:
            if prog is not None:
                w["prog"] = prog
            return
        if prog is not None and prog < 25:
            return
        self.watch[mint] = {"t": self.clock(), "prog": prog or 0.0, "dev": dev}

    def on_create(self, m):
        mint = m.get("mint")
        ib = f(m.get("initialBuy"))
        self.add_bond(mint, None, ib / 1e9 * 100)

    def prune(self):
        now = self.clock()
        for m, w in list(self.watch.items()):
            if now - w["t"] > 3 * 3600 or (now - w["t"] > 900 and w["prog"] < 20):
                del self.watch[m]
        mig = [m for m in self.watch if self.watch[m]["prog"] >= 99]
        if len(mig) > 40:                                   # migrierte: nur die neuesten 40
            for m in sorted(mig, key=lambda k: self.watch[k]["t"])[:len(mig) - 40]:
                del self.watch[m]
        if len(self.watch) > CFG["MAX_WATCH"]:
            for m in sorted(self.watch, key=lambda k: self.watch[k]["prog"])[:len(self.watch) - CFG["MAX_WATCH"]]:
                del self.watch[m]
        for k, ts in list(self.seen.items()):
            if now - ts > 48 * 3600:
                del self.seen[k]

    def fast_mints(self):
        open_m = {key.split(":", 1)[1] for key in self.pos}
        bond = sorted((m for m in self.watch if self.watch[m]["prog"] < 99), key=lambda k: -self.watch[k]["prog"])[:60]
        mig = sorted((m for m in self.watch if self.watch[m]["prog"] >= 99), key=lambda k: -self.watch[k]["t"])[:30]
        return list(open_m) + [m for m in bond + mig if m not in open_m]

    # ---------- schnelle Strategien (Bonding Curve)
    async def eval_bond(self, pairs):
        now, rpc = self.clock(), 0
        for mint, w in list(self.watch.items()):
            x = pairs.get(mint)
            if not x:
                continue
            p = x.get("bond")
            if not p:                                   # migriert → Moonshot nach Migration prüfen
                rpc = await self.eval_mig(mint, w, x.get("best"), rpc)
                continue
            prog = progress_from_pair(p)
            w["prog"] = prog
            age = (now - f(p.get("pairCreatedAt")) / 1000) / 60 if p.get("pairCreatedAt") else 99
            tx = (p.get("txns") or {}).get("m5") or {}
            buys, sells = f(tx.get("buys")), f(tx.get("sells"))
            vol5 = f((p.get("volume") or {}).get("m5"))
            ch5 = f((p.get("priceChange") or {}).get("m5"))
            avg = vol5 / max(1, buys + sells)
            for k, S in STRATS.items():
                if S.get("kind") != "bond" or f"{k}:{mint}" in self.seen:
                    continue
                if not (S["prog"][0] <= prog <= S["prog"][1]):
                    continue
                if age < S.get("min_age", 0) or age > S.get("max_age", 1e9):
                    continue
                if buys < S["buys5"] or buys / max(1, sells) < S["ratio5"] or avg < S["avg"] or ch5 > S["m5max"]:
                    continue
                if w.get("dev", 0) > S["dev"]:
                    continue
                if self.top10_fn:
                    if rpc >= CFG["MAX_RPC"]:
                        continue
                    rpc += 1
                    top = await self.top10_fn(mint, prog)
                    if top is None:
                        continue
                    if top > S["top10"]:
                        self.seen[f"{k}:{mint}"] = now
                        continue
                else:
                    top = None
                info = (f"Curve {prog:.0f}% · Käufe/Verkäufe 5 Min {buys:.0f}/{sells:.0f}" +
                        (f" · Top10 {top:.0f}%" if top is not None else ""))
                await self.enter(k, mint, p, info)

    # ---------- Moonshot nach Migration
    async def eval_mig(self, mint, w, p, rpc):
        k, S, now = "M3", STRATS["M3"], self.clock()
        if not p or f"{k}:{mint}" in self.seen:
            return rpc
        age = (now - f(p.get("pairCreatedAt")) / 1000) / 60 if p.get("pairCreatedAt") else 0
        if age > S["mig_age"][1]:
            self.watch.pop(mint, None)
            return rpc
        if age < S["mig_age"][0]:
            return rpc
        mc, liq = f(p.get("fdv") or p.get("marketCap")), f((p.get("liquidity") or {}).get("usd"))
        tx1 = (p.get("txns") or {}).get("h1") or {}
        ratio1 = f(tx1.get("buys")) / max(1, f(tx1.get("sells")))
        ch5 = f((p.get("priceChange") or {}).get("m5"))
        if not (S["mc"][0] <= mc <= S["mc"][1]) or liq < S["liq"] or ratio1 < S["ratio1"] or not (S["m5"][0] <= ch5 <= S["m5"][1]):
            return rpc
        top = None
        if self.top10_fn:
            if rpc >= CFG["MAX_RPC"]:
                return rpc
            rpc += 1
            top = await self.top10_fn(mint, -1)
            if top is None:
                return rpc
            if top > S["top10"]:
                self.seen[f"{k}:{mint}"] = now
                return rpc
        await self.enter(k, mint, p, f"Migriert vor {age:.0f} Min · MC ${fmt(mc)} · Liq ${fmt(liq)}" +
                         (f" · Top10 {top:.0f}%" if top is not None else ""))
        return rpc

    # ---------- Einstieg / Positionen
    async def enter(self, k, mint, p, info):
        S = STRATS[k]
        now = self.clock()
        self.seen[f"{k}:{mint}"] = now
        sym = ((p.get("baseToken") or {}).get("symbol") or mint[:6])[:20]
        self.pos[f"{k}:{mint}"] = {"s": sym, "sig": now, "e": 0.0, "pk": 1.0, "tp": 0, "px": 0.0, "x": 1.0}
        if not self.is_live(k):
            return
        hold = f"{S['hold'] // 1440} Tage" if S["hold"] >= 2880 else f"{S['hold'] // 60} Std" if S["hold"] >= 120 else f"{S['hold']} Min"
        await self.notify(
            f"🟢 <b>KAUF-SIGNAL {esc(sym)}</b> · {k} {S['name']}\n{info}\n"
            f"Plan: bei {S['tp']:.0f}x {S['tp_pct']}% verkaufen (Einsatz gesichert), Rest laufen lassen bis −{S['trail']}% vom Hoch · SL −{S['sl']}% · max. {hold}\n\n"
            f"CA (antippen = kopieren):\n<code>{mint}</code>\n\n"
            f"➡️ Axiom: Paste CA, kleiner Einsatz (0.02–0.05 SOL), Limit-Order: {S['tp_pct']}% bei +{(S['tp'] - 1) * 100:.0f}%")

    def open_mints(self):
        return list({key.split(":", 1)[1] for key in self.pos})

    async def on_prices(self, pairs):
        now = self.clock()
        for key in list(self.pos):
            k, mint = key.split(":", 1)
            S, o = STRATS[k], self.pos[key]
            x = pairs.get(mint) or {}
            p = x.get("best") or x.get("bond")
            fdv = f(p.get("fdv") or p.get("marketCap")) if p else 0
            if not o["e"]:
                if now - o["sig"] >= S["delay"]:
                    if fdv:
                        o["e"] = fdv
                    elif now - o["sig"] > 600:
                        del self.pos[key]
                continue
            held = (now - o["sig"]) / 60
            if not fdv:
                if held > S["hold"] + 30:
                    await self.close(key, o["x"], "Zeitlimit (keine Kursdaten)")
                continue
            xv = fdv / o["e"]
            o["x"], o["pk"] = xv, max(o["pk"], xv)
            if xv <= 1 - S["sl"] / 100:
                await self.close(key, xv, "Stop-Loss")
            elif not o["tp"] and xv >= S["tp"]:
                o["tp"], o["px"] = 1, xv
                if self.is_live(k):
                    await self.notify(f"🟡 <b>{esc(o['s'])}: {S['tp_pct']}% verkaufen</b> · {k}\nTake-Profit · {xv:.2f}x\n<code>{mint}</code>")
            elif o["tp"] and xv <= o["pk"] * (1 - S["trail"] / 100):
                await self.close(key, xv, "Trailing-Stop")
            elif held > S["hold"]:
                await self.close(key, xv, "Zeitlimit")

    async def close(self, key, x, why):
        k, mint = key.split(":", 1)
        S, o = STRATS[k], self.pos.pop(key)
        part = S["tp_pct"] / 100 if o["tp"] else 0
        net = part * o["px"] + (1 - part) * x - S["fee"] / 100
        was_live = self.is_live(k)
        st = self.stats[k]
        st["n"] += 1
        st["r"] = (st["r"] + [round((net - 1) * 100, 1)])[-60:]
        pk = o["pk"]
        st["x10"] = st.get("x10", 0) + (1 if pk >= 10 else 0)
        st["x100"] = st.get("x100", 0) + (1 if pk >= 100 else 0)
        st["best"] = max(st.get("best", 0), round(pk, 1))
        self.dirty = True
        if was_live:
            await self.notify(f"{'✅' if net > 1 else '🔴'} <b>{esc(o['s'])}: ALLES verkaufen</b> · {k}\n{why} · {x:.2f}x\n"
                              f"Ergebnis inkl. Gebühren: {pct(net)}\n<code>{mint}</code>")
        live = self.is_live(k)
        if live and not st["live"]:
            st["live"] = 1
            await self.notify(f"🚀 <b>{k} {S['name']} ist jetzt LIVE</b>\n{summary(st)}\nAb jetzt echte Kaufsignale. Kleine Einsätze, viele Versuche.")
        elif not live and st["live"]:
            st["live"] = 0
            await self.notify(f"⏸ <b>{k} {S['name']} pausiert</b>\n{summary(st)}\nKeine Kaufsignale mehr, bis sie wieder profitabel ist.")

    def is_live(self, k):
        st = self.stats[k]
        r = st["r"][-MIN_N:]
        if len(r) < MIN_N:
            return False
        avg = sum(r) / len(r)                       # bei Lotterie zählt der Durchschnitt, nicht die Trefferquote
        return avg > 0 if st["live"] else avg >= MIN_AVG

    def report(self, health=""):
        lines = []
        for k, S in STRATS.items():
            st = self.stats[k]
            n_open = sum(1 for key in self.pos if key.startswith(k + ":"))
            status = "✅ LIVE" if self.is_live(k) else (f"🧪 Test ({len(st['r'])}/{MIN_N})"
                                                        if len(st["r"]) < MIN_N else "⛔ nicht profitabel")
            lines.append(f"<b>{k} {S['name']}</b> – {status}\n{summary(st)}" + (f" · {n_open} offen" if n_open else ""))
        return ("📊 <b>Bericht Moonshot-Labor</b>\n\n" + "\n\n".join(lines) +
                f"\n\nBeobachtet: {len(self.watch)} frische Coins.{health}\nKaufsignale nur von ✅ LIVE-Strategien.")

    def state(self):
        return {"stats": self.stats}

    def load(self, data):
        for k, v in (data.get("stats") or {}).items():
            if k in self.stats and isinstance(v, dict):
                self.stats[k] = {"n": int(v.get("n", 0)), "r": list(v.get("r", []))[-60:], "live": int(v.get("live", 0)),
                                 "x10": int(v.get("x10", 0)), "x100": int(v.get("x100", 0)), "best": f(v.get("best"))}


def summary(st):
    r = st["r"]
    if not r:
        return "noch keine Trades"
    avg = sum(r) / len(r)
    wr = round(sum(1 for v in r if v > 0) / len(r) * 100)
    return (f"{st['n']} Trades · {wr}% Treffer · Ø {'+' if avg >= 0 else ''}{avg:.0f}% pro Einsatz (inkl. Gebühren)\n"
            f"🎯 ≥10x erreicht: {st.get('x10', 0)} · ≥100x: {st.get('x100', 0)} · bester: {st.get('best', 0):.0f}x")


def pf_coins(data):
    """pump.fun-Liste → [(mint, prog|None, complete)]"""
    arr = data if isinstance(data, list) else (data or {}).get("coins") or (data or {}).get("data") or []
    out = []
    for c in arr if isinstance(arr, list) else []:
        m = c.get("mint") if isinstance(c, dict) else None
        if not m:
            continue
        vs = f(c.get("virtual_sol_reserves")) / 1e9
        mc = f(c.get("market_cap"))
        prog = (vs - 30) / 85 * 100 if vs > 0 else (((mc * 32.19) ** 0.5 - 30) / 85 * 100 if mc > 0 else None)
        out.append((m, prog, bool(c.get("complete"))))
    return out


def gt_mints(data):
    out = []
    for pl in (data or {}).get("data") or []:
        rid = (((pl.get("relationships") or {}).get("base_token") or {}).get("data") or {}).get("id") or ""
        if rid.startswith("solana_"):
            out.append(rid[7:])
    return out


# ============================================================ Telegram
class Telegram:
    MARK = "📌 Bot-Speicher – bitte nicht löschen\n"

    def __init__(self, session, token, chat):
        self.s, self.api, self.chat = session, f"https://api.telegram.org/bot{token}/", str(chat)
        self.mem_id, self.offset = None, 0

    async def call(self, method, **data):
        try:
            async with self.s.post(self.api + method, json=data) as r:
                j = await r.json(content_type=None)
                if not j.get("ok"):
                    log.warning("Telegram %s: %s", method, str(j)[:200])
                return j
        except Exception as e:
            log.warning("Telegram %s: %s", method, e)
            return {}

    async def send(self, text):
        return await self.call("sendMessage", chat_id=self.chat, text=text, parse_mode="HTML", disable_web_page_preview=True)

    async def load_memory(self):
        j = await self.call("getChat", chat_id=self.chat)
        pm = (j.get("result") or {}).get("pinned_message") or {}
        txt = pm.get("text") or ""
        if "Bot-Speicher" in txt[:40]:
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
    rpc_url = os.environ.get("HELIUS_RPC", "").strip()
    if not token or not chat:
        raise SystemExit("TELEGRAM_BOT_TOKEN und TELEGRAM_CHAT_ID fehlen (Render → Environment).")

    session = aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=20), headers={"accept": "application/json"})
    tg = Telegram(session, token, chat)
    H = {"creates": 0, "ds_ok": 0, "ds_err": 0, "pf_ok": 0, "gt_ok": 0, "swing_seen": 0}

    async def get_json(url, headers=None):
        try:
            async with session.get(url, headers=headers or {}) as r:
                if r.status != 200:
                    return None
                return await r.json(content_type=None)
        except Exception:
            return None

    async def top10(mint, prog):
        if not rpc_url:
            return None
        try:
            async with session.post(rpc_url, json={"jsonrpc": "2.0", "id": 1, "method": "getTokenLargestAccounts", "params": [mint]}) as r:
                v = ((await r.json(content_type=None)).get("result") or {}).get("value") or []
        except Exception:
            return None
        if not v:
            return None
        amts = sorted((f(a.get("uiAmount")) for a in v), reverse=True)
        if prog < 0:
            skip = 1                                   # migriert: größtes Konto = Pool
        else:
            curve = (1000 - 793.1 * prog / 100) * 1e6
            skip = 1 if curve > 0 and abs(amts[0] - curve) / curve < 0.25 else 0
        return sum(amts[skip:skip + 10]) / 1e9 * 100

    engine = Engine(tg.send, top10 if rpc_url else None)
    engine.load(await tg.load_memory())

    async def ds(mints):
        out = {}
        for i in range(0, len(mints), 30):
            data = await get_json(DS_TOKENS + ",".join(mints[i:i + 30]))
            if data is None:
                H["ds_err"] += 1
                continue
            H["ds_ok"] += 1
            out.update(parse_pairs(data))
        return out

    async def health(_req):
        return web.Response(text=f"Bot läuft. Frische Coins: {len(engine.watch)}, offen: {len(engine.pos)}, "
                                 f"neue Coins live: {H['creates']}, DexScreener ok/fehler: {H['ds_ok']}/{H['ds_err']}, "
                                 f"pump.fun ok: {H['pf_ok']}")
    app = web.Application()
    app.router.add_get("/", health)
    runner = web.AppRunner(app)
    await runner.setup()
    await web.TCPSite(runner, "0.0.0.0", int(os.environ.get("PORT", "10000"))).start()

    await tg.send("✅ <b>Moonshot-Labor läuft</b>\nZiel: Coins, die 10x–1000x machen. Ich teste 3 Strategien auf dem Papier:\n" +
                  "\n".join(f"• {k} {S['name']}" for k, S in STRATS.items()) +
                  f"\n\nTop-Holder-Check: {'✅ Helius' if rpc_url else '⚠️ aus (HELIUS_RPC fehlt)'}\n"
                  f"Ausstieg: bei 3x die Hälfte verkaufen, Rest laufen lassen. Echte Kaufsignale erst, wenn eine Strategie nach {MIN_N} Test-Trades im Schnitt im Plus ist. "
                  "Berichte 9 und 21 Uhr, jederzeit /bericht.\n\nKeine Finanzberatung.")

    async def creates():                       # neue Coins live (kostenlos)
        backoff = 1
        while True:
            try:
                async with websockets.connect(PUMPPORTAL_WS, ping_interval=20, max_size=2 ** 22) as ws:
                    await ws.send(json.dumps({"method": "subscribeNewToken"}))
                    backoff = 1
                    async for raw in ws:
                        try:
                            m = json.loads(raw)
                        except ValueError:
                            continue
                        if m.get("txType") == "create":
                            H["creates"] += 1
                            engine.on_create(m)
            except Exception as e:
                log.warning("PumpPortal: %s", e)
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, 60)

    async def fast():                          # alle 12 s: frische Coins + offene Positionen
        while True:
            await asyncio.sleep(CFG["FAST_S"])
            try:
                engine.prune()
                pairs = await ds(engine.fast_mints())
                await engine.on_prices(pairs)
                await engine.eval_bond(pairs)
            except Exception as e:
                log.warning("fast: %s", e)

    async def slow():                          # jede Minute: pump.fun-Listen
        hdr = {"Origin": "https://pump.fun", "Referer": "https://pump.fun/"}
        while True:
            try:
                for o in (0, 50):
                    data = await get_json(PF_LIST.format(o=o), hdr)
                    if data is not None:
                        H["pf_ok"] += 1
                    for m, prog, done in pf_coins(data):
                        engine.add_bond(m, 99.0 if done else prog)
            except Exception as e:
                log.warning("slow: %s", e)
            await asyncio.sleep(CFG["SLOW_S"])

    async def housekeeping():
        last_rep, last_ping = None, 0
        url = os.environ.get("RENDER_EXTERNAL_URL", "")
        while True:
            await asyncio.sleep(20)
            now = datetime.now(TZ) if TZ else datetime.now()
            stamp = now.strftime("%Y%m%d-%H")
            hl = (f"\nDaten: neue Coins {H['creates']} · DexScreener {H['ds_ok']}✓/{H['ds_err']}✗ · "
                  f"pump.fun {H['pf_ok']}✓")
            if now.hour in CFG["REPORT_HOURS"] and stamp != last_rep:
                last_rep = stamp
                await tg.send(engine.report(hl))
            for cmd in await tg.commands():
                if cmd.startswith(("/bericht", "/report", "/status")):
                    await tg.send(engine.report(hl))
            if engine.dirty:
                engine.dirty = False
                await tg.save_memory(engine.state())
            if url and time.time() - last_ping > 240:
                last_ping = time.time()
                await get_json(url)

    await asyncio.gather(creates(), fast(), slow(), housekeeping())


if __name__ == "__main__":
    asyncio.run(main())
