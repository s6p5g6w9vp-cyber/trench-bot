"""Meme-Coin-Bot für pump.fun (Solana) – komplett kostenlose Datenquellen + eigene App.
Ablauf: neue Coins (PumpPortal, gratis) -> Vorfilter (Dev-Kauf, X-Link) -> Marktdaten
(DexScreener, gratis) + Holder (Helius-Free, optional) -> Kauf -> Ausstieg nach Regeln.
"""
import asyncio
import base64
import gzip
import json
import logging
import os
import re
import signal
import time
from datetime import datetime, timedelta, timezone

import aiohttp
import types as _types
from collections import deque
from aiohttp import web

import lab
import smart
from config import load_settings
from services import (CURVE_STATS, HELIUS_CALLS, Telegram, curve_states, latest_tx, oldest_txs, dex_pairs, fetch_socials, holders, jup_mcaps,
                      pp_trade, sol_balance, sol_usd)
from strategy import (Position, Stats, TokenWatch, entry_check, entry_check_early, exit_check, snipe_check,
                      snipe_confirm_check,
                      prefilter, sell_value)

try:
    from zoneinfo import ZoneInfo
    TZ = ZoneInfo("Europe/Vienna")
except Exception:  # noqa: BLE001
    TZ = timezone(timedelta(hours=1))

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("memebot")
HERE = os.path.dirname(os.path.abspath(__file__))
WS_URL = "wss://pumpportal.fun/api/data"
ICON_B64 = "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"
HELIUS_DAILY_CALLS = 1000
STRATEGY_VERSION = 8          # bei Strategie-Änderung erhöhen -> Papier-Test startet neu      # 10 Credits/Abfrage -> bleibt unter 1 Mio. Gratis-Credits/Monat


def today():
    return datetime.now(TZ).strftime("%Y-%m-%d")


class Bot:
    def __init__(self):
        self.cfg = load_settings()
        self.session = None
        self.tg = None
        self.watches = {}
        self.positions = {}
        self.buying = set()
        self.stats = {"paper": Stats(), "live": Stats()}
        self.paused = False
        self.gate_notified = False
        self.events = []
        self.balance = None
        self.day = today()
        self.day_losses = 0
        self.day_loss_sol = 0.0
        self.day_seen = self.day_watched = self.day_helius = 0
        self.ws_ok = False
        self.socials_sem = asyncio.Semaphore(8)
        self._last_state = ""
        self.started = time.time()
        self._reset_notice = None
        self.sol_usd = None
        self.near = {}             # Gründe, warum Coins knapp nicht gekauft wurden
        self.dev_seen = {}         # dev -> [zeitpunkte seiner Launches] (Serien-Deployer erkennen)
        self.closed = []           # letzte abgeschlossene Trades (für die App)
        self.day_snipes = 0
        self.day_curve = 0
        self.recs = deque(maxlen=4000)   # Aufzeichnungen fertiger Coins (Lern-Labor)
        self.lab = None                  # beste gefundene Variante (oder None)
        self.lab_info = {"state": "sammelt", "t": 0}
        self.lab_analysis = []
        self.smart_book = {}             # wallet -> {"w","l","dt"}
        self.smart = []                  # beste Wallets (sortiert)
        self.smart_done = set()          # bereits untersuchte Coins
        self.smart_info = {"t": 0, "ws": False, "copies": 0, "seen_buys": 0}
        self.smart_last_sig = {}
        self.smart_busy = set()
        self.kstats = {}                 # Statistik je Einstiegs-Art (auto, copy, ...)
        self.recs_file = None            # Telegram-file_id der gespeicherten Aufzeichnungen
        self.recs_msg = None
        self._recs_saved = 0
        self._book_dirty = False
        self.day_skips = {}
        self.stopping = False      # Render beendet diese Instanz (Neustart/Deploy)

    # ------------------------------------------------------------ Meldungen
    async def event(self, kind, text, push=True):
        self.events.append({"t": int(time.time()), "k": kind, "text": text})
        self.events = self.events[-80:]
        log.info("[%s] %s", kind, text.replace("\n", " | "))
        if push and self.tg.enabled:
            await self.tg.send(text)

    # ------------------------------------------------------------ Start
    async def run(self):
        self.session = aiohttp.ClientSession(headers={"User-Agent": "memebot/2.0"})
        self.tg = Telegram(self.session, self.cfg)
        await self.restore()
        await self.load_recs()
        asyncio.get_running_loop().create_task(self._reload_recs_after_deploy())
        await self.start_web()
        try:
            asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, self.on_sigterm)
        except (NotImplementedError, RuntimeError):
            pass
        await self.event("info", f"🚀 Bot gestartet – Modus {self.cfg.MODE.upper()}", push=True)
        if self._reset_notice:
            await self.event("info", self._reset_notice)
            await self.save()
        # Beim Deploy läuft die alte Instanz kurz parallel -> erst nach 25 s handeln (sonst doppelte Trades)
        await asyncio.sleep(25)
        await asyncio.gather(self.ws_loop(), self.market_loop(), self.curve_loop(), self.position_loop(),
                             self.lab_loop(), self.smart_loop(), self.wallet_ws_loop(),
                             self.housekeeping_loop(), self.telegram_loop())

    def on_sigterm(self):
        self.stopping = True
        log.info("SIGTERM – höre auf zu handeln, speichere Zustand")
        asyncio.get_running_loop().create_task(self._final_save())

    async def _final_save(self):
        try:
            await self.save_recs()
            await self.save()
        finally:
            await asyncio.sleep(1)
            os._exit(0)

    # ------------------------------------------------------------ App / Web
    def authed(self, req):
        pw = self.cfg.APP_PASSWORD
        return bool(pw) and req.headers.get("X-Pass") == pw

    def view(self):
        c = self.cfg
        ps = self.stats["paper"]
        pos = []
        for p in self.positions.values():
            pos.append({"mint": p.mint, "symbol": p.symbol, "mode": p.mode,
                        "pnl": round(p.pnl_pct(), 1), "mcap": round(p.last_mcap),
                        "entry": round(p.entry_mcap), "rest": round(p.remaining * 100),
                        "tp1": p.tp1_done, "held": int(time.time() - p.opened),
                        "closing": bool(p.closed_at), "kind": p.kind, "pending": p.pending,
                        "tp2": p.tp2_done})
        cands = sorted((w for m, w in self.watches.items() if m not in self.positions and w.has_data),
                       key=lambda w: -w.mcap)[:15]
        return {
            "mode": c.MODE, "paused": self.paused, "balance": self.balance, "ws": self.ws_ok,
            "uptime": int(time.time() - self.started),
            "paper": ps.view(), "live": self.stats["live"].view(),
            "gate": {"need": c.GATE_MIN_TRADES, "pf": c.GATE_MIN_PROFIT_FACTOR, "passed": ps.passed(c)},
            "positions": pos, "watch": [w.card() for w in cands],
            "watching": len(self.watches) - len(self.positions),
            "events": list(reversed(self.events[-60:])),
            "day": {"seen": self.day_seen, "watched": self.day_watched, "losses": self.day_losses,
                    "max_losses": c.MAX_LOSSES_PER_DAY, "blocked": self.day_blocked(),
                    "helius": self.day_helius},
            "entry_mode": c.ENTRY_MODE,
            "smart": {"wallets": len(self.smart), "book": len(self.smart_book), "analysed": len(self.smart_done),
                      "ws": self.smart_info.get("ws"), "seen_buys": self.smart_info.get("seen_buys", 0),
                      "copies": self.smart_info.get("copies", 0), "t": self.smart_info.get("t", 0),
                      "top": [{"w": x["wallet"][:4] + "…" + x["wallet"][-4:], "win": x["w"], "lose": x["l"],
                               "score": x["score"], "dt": x["dt"]} for x in self.smart[:5]]},
            "kinds": {k: s.view() for k, s in self.kstats.items()},
            "lab": {"info": self.lab_info, "best": self.lab, "recs": len(self.recs),
                    "recording": sum(1 for w in self.watches.values() if getattr(w, "rec", False)),
                    "need": c.LAB_MIN_RECS, "tested": len(lab.GRID), "analysis": self.lab_analysis},
            "closed": list(reversed(self.closed[-30:])),
            "snipes": self.day_snipes,
            "skips": sorted(self.day_skips.items(), key=lambda x: -x[1])[:6],
            "today_pnl": round(sum(t["pnl_sol"] for t in self.closed
                                   if datetime.fromtimestamp(t["t"], TZ).strftime("%Y-%m-%d") == self.day
                                   and t["mode"] == c.MODE), 5),
            "has": {"helius": bool(c.HELIUS_API_KEY), "telegram": self.tg.enabled,
                    "live_ready": bool(c.PUMPPORTAL_API_KEY)},
            "config": c.editable_dict(),
        }

    async def start_web(self):
        async def page(_r):
            return web.FileResponse(os.path.join(HERE, "app.html"))

        async def manifest(_r):
            return web.json_response({"name": "Trench", "short_name": "Trench", "start_url": "/",
                                      "display": "standalone", "background_color": "#07090c",
                                      "theme_color": "#07090c",
                                      "icons": [{"src": "/icon.png", "sizes": "180x180", "type": "image/png"}]})

        async def icon(_r):
            return web.Response(body=base64.b64decode(ICON_B64), content_type="image/png")

        async def health(_r):
            return web.json_response({"ok": True})

        async def state(r):
            if not self.authed(r):
                return web.json_response({"error": "auth"}, status=401)
            return web.json_response(self.view())

        async def cmd(r):
            if not self.authed(r):
                return web.json_response({"error": "auth"}, status=401)
            body = await r.json()
            msg = await self.command(body.get("cmd", ""), body.get("arg"), body.get("value"))
            return web.json_response({"msg": msg, "state": self.view()})

        app = web.Application()
        app.router.add_get("/", page)
        app.router.add_get("/health", health)
        app.router.add_get("/api/state", state)
        app.router.add_post("/api/cmd", cmd)
        app.router.add_get("/manifest.json", manifest)
        app.router.add_get("/icon.png", icon)
        runner = web.AppRunner(app)
        await runner.setup()
        await web.TCPSite(runner, "0.0.0.0", int(os.getenv("PORT", "10000"))).start()

    async def command(self, cmd, arg=None, value=None):
        c = self.cfg
        if cmd == "pause":
            self.paused = True
            msg = "⏸ Pausiert – keine neuen Käufe"
        elif cmd == "resume":
            self.paused = False
            msg = "▶️ Läuft"
        elif cmd == "live":
            if not c.PUMPPORTAL_API_KEY:
                msg = "❌ PUMPPORTAL_API_KEY fehlt in Render"
            elif not self.stats["paper"].passed(c) and arg != "force":
                msg = f"❌ Papier-Test noch nicht bestanden ({self.stats['paper'].trades}/{c.GATE_MIN_TRADES})"
            else:
                c.MODE = "live"
                msg = f"🟢 LIVE – echte Käufe mit {c.BUY_SOL} SOL"
        elif cmd == "paper":
            c.MODE = "paper"
            msg = "📝 Papier-Modus"
        elif cmd == "sell":
            hit = [p for p in self.positions.values()
                   if not p.closed_at and (arg in (None, "all") or p.mint == arg)]
            for p in hit:
                await self.sell(p, 1.0, "manuell")
            msg = f"Verkauf ausgelöst ({len(hit)})" if hit else "Keine offene Position"
        elif cmd == "set":
            try:
                val = c.set_value(str(arg), str(value))
                msg = f"✔️ {str(arg).upper()} = {val}"
            except (KeyError, ValueError) as e:
                msg = f"❌ {e}"
        elif cmd == "reset_paper":
            self.stats["paper"] = Stats()
            self.gate_notified = False
            msg = "Papier-Statistik zurückgesetzt"
        else:
            msg = "Unbekannter Befehl"
        await self.event("cmd", msg, push=False)
        await self.save()
        return msg

    # ------------------------------------------------------------ Speicher (Telegram, optional)
    def state(self):
        return {"v": 2, "sv": STRATEGY_VERSION, "mode": self.cfg.MODE, "paused": self.paused, "gate": self.gate_notified,
                "day": self.day, "dl": self.day_losses, "dls": round(self.day_loss_sol, 5),
                "paper": self.stats["paper"].to_dict(), "live": self.stats["live"].to_dict(),
                "pos": [p.to_dict() for p in self.positions.values()], "cfg": self.cfg.overrides(),
                "closed": self.closed[-12:], "lab": self.lab,
                "rf": self.recs_file, "rm": self.recs_msg,
                "ks": {k: {kk: vv for kk, vv in s.to_dict().items() if kk != "history"} for k, s in self.kstats.items()}}

    async def save(self):
        if not self.tg.enabled:
            return
        st = self.state()
        txt = json.dumps(st, sort_keys=True)
        if txt != self._last_state:
            await self.tg.save_state(st)
            self._last_state = txt

    async def restore(self):
        st = await self.tg.load_state() if self.tg.enabled else None
        if not st:
            return
        if st.get("sv") != STRATEGY_VERSION:
            # neue Strategie -> alte Papier-Ergebnisse zählen nicht mehr
            self._reset_notice = (f"🔧 Strategie v{STRATEGY_VERSION} aktiv – Papier-Test startet neu "
                                  f"(alt: {Stats(st.get('paper')).summary()})")
            st = {k: v for k, v in st.items() if k in ("live", "pos", "mode", "paused")}
        try:
            for k, v in (st.get("cfg") or {}).items():
                try:
                    self.cfg.set_value(k, str(v))
                except (KeyError, ValueError):
                    pass
            if self.cfg.MODE != "live":
                self.cfg.MODE = st.get("mode", "paper")
            self.paused = st.get("paused", False)
            self.gate_notified = st.get("gate", False)
            self.stats = {"paper": Stats(st.get("paper")), "live": Stats(st.get("live"))}
            self.closed = st.get("closed") or []
            self.lab = st.get("lab")
            self.recs_file, self.recs_msg = st.get("rf"), st.get("rm")
            self.kstats = {k: Stats(v) for k, v in (st.get("ks") or {}).items()}
            if self.lab:
                self.lab_info = {"state": "aktiv", "t": 0, "recs": self.lab.get("recs", 0)}
            if st.get("day") == today():
                self.day_losses = st.get("dl", 0)
                self.day_loss_sol = st.get("dls", 0.0)
            for d in st.get("pos", []):
                p = Position.from_dict(d)
                p.closing = False
                p.peak_holders = 0
                self.positions[p.mint] = p
                w = TokenWatch({"mint": p.mint, "symbol": p.symbol})
                w.created = p.opened
                self.watches[p.mint] = w
        except Exception as e:  # noqa: BLE001
            log.warning("Zustand nicht geladen: %s", e)

    # ------------------------------------------------------------ Neue Coins (kostenlos)
    async def ws_loop(self):
        backoff = 2
        while True:
            try:
                async with self.session.ws_connect(WS_URL, heartbeat=30, max_msg_size=0) as ws:
                    await ws.send_str(json.dumps({"method": "subscribeNewToken"}))
                    self.ws_ok = True
                    backoff = 2
                    async for msg in ws:
                        if msg.type != aiohttp.WSMsgType.TEXT:
                            break
                        try:
                            data = json.loads(msg.data)
                        except ValueError:
                            continue
                        if data.get("txType") == "create":
                            self.day_seen += 1
                            asyncio.create_task(self.on_create(data))
            except Exception as e:  # noqa: BLE001
                log.warning("WebSocket: %s", e)
            self.ws_ok = False
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, 60)

    def can_watch(self):
        return (not self.paused and not self.day_blocked()
                and len(self.watches) - len(self.positions) < self.cfg.MAX_WATCHING)

    async def on_create(self, m):
        dev = m.get("traderPublicKey")
        t0 = time.time()
        if dev:
            hist = [t for t in self.dev_seen.get(dev, []) if t0 - t < 86400] + [t0]
            self.dev_seen[dev] = hist[-20:]
        if self.cfg.ENTRY_MODE == "snipe":
            await self.on_create_snipe(m, t0)
            return
        if self.cfg.ENTRY_MODE == "auto":
            self.on_create_record(m, t0)
            return
        if not self.can_watch():
            return
        if float(m.get("solAmount") or 0) > self.cfg.DEV_BUY_MAX_SOL:
            return
        socials = {}
        if self.cfg.REQUIRE_SOCIALS or self.cfg.REQUIRE_TWITTER:
            async with self.socials_sem:
                try:
                    socials = await asyncio.wait_for(fetch_socials(self.session, m.get("uri")), 6)
                except asyncio.TimeoutError:
                    socials = {}
        ok, _ = prefilter(m, socials, self.cfg)
        mint = m.get("mint")
        if ok and mint and mint not in self.watches and self.can_watch():
            w = TokenWatch(m)
            w.socials = socials
            self.watches[mint] = w
            self.day_watched += 1

    def skip(self, reason):
        key = re.sub(r"\s*[\d(].*$", "", reason).strip() or reason
        self.day_skips[key] = self.day_skips.get(key, 0) + 1

    async def on_create_snipe(self, m, t0):
        """Sniper: Entscheidung in den ersten Sekunden, nur mit Launch-Daten."""
        if self.paused or self.stopping or not self.can_open():
            return
        mint = m.get("mint")
        dev = m.get("traderPublicKey")
        launches = len(self.dev_seen.get(dev, [])) if dev else 99
        # schnelle Checks zuerst (ohne Netzwerk)
        ok, fails = snipe_check(m, {"twitter": "x", "telegram": "x"}, launches, self.cfg)
        if not ok:
            self.skip(fails[0])
            return
        socials = {}
        if self.cfg.SNIPE_REQUIRE_X or self.cfg.SNIPE_REQUIRE_TELEGRAM_OR_WEB:
            async with self.socials_sem:
                try:
                    socials = await asyncio.wait_for(fetch_socials(self.session, m.get("uri")),
                                                     self.cfg.SNIPE_MAX_DELAY_S)
                except asyncio.TimeoutError:
                    self.skip("Socials zu langsam")
                    return
        else:   # Socials nur zur Info nachladen, blockiert den Snipe nicht
            asyncio.create_task(self._load_socials_later(m))
        ok, fails = snipe_check(m, socials, launches, self.cfg)
        if not ok:
            self.skip(fails[0])
            return
        if time.time() - t0 > self.cfg.SNIPE_MAX_DELAY_S:
            self.skip("zu spät")
            return
        if not mint or mint in self.positions or mint in self.watches:
            return
        w = TokenWatch(m)
        w.socials = socials
        w.created = t0
        w.snipe = True               # Kandidat: wird 15 s bestätigt, dann gekauft
        self.watches[mint] = w
        self.day_watched += 1

    def on_create_record(self, m, t0):
        """Lern-Modus: jeden Launch 5 Min. aufzeichnen (und ggf. nach bester Variante kaufen)."""
        mint, dev = m.get("mint"), m.get("traderPublicKey")
        if not mint or not m.get("bondingCurveKey") or mint in self.watches:
            return
        if float(m.get("solAmount") or 0) > self.cfg.SNIPE_DEV_MAX_SOL:
            self.skip("Dev-Kauf zu groß")
            return
        launches = len(self.dev_seen.get(dev, [])) if dev else 99
        rec_count = sum(1 for w in self.watches.values() if getattr(w, "rec", False))
        if rec_count >= 90:
            self.skip("Radar voll")
            return
        w = TokenWatch(m)
        w.created = t0
        w.rec = True
        w.serial = launches > self.cfg.SNIPE_MAX_DEV_LAUNCHES
        self.watches[mint] = w
        self.day_watched += 1

    def finish_record(self, w):
        if len(w.samples) >= 6:
            self.recs.append({"t0": w.created, "serial": getattr(w, "serial", False), "m": w.mint, "c": w.curve,
                              "s": [(round(t - w.created, 1), round(mc, 3), round(r, 4)) for t, mc, r in w.samples]})

    async def lab_loop(self):
        """Alle 30 Min.: alle Varianten an den Aufzeichnungen testen, beste übernehmen."""
        while True:
            await asyncio.sleep(60)
            try:
                if self.cfg.ENTRY_MODE != "auto":
                    continue
                if time.time() - self.lab_info.get("t", 0) < self.cfg.LAB_EVERY_MIN * 60 \
                        and not (self.lab_info.get("t", 0) == 0 and time.time() - self.started > 120):
                    continue
                recs = list(self.recs)
                if len(recs) < self.cfg.LAB_MIN_RECS:
                    self.lab_info = {"state": "sammelt", "recs": len(recs), "need": self.cfg.LAB_MIN_RECS,
                                     "t": self.lab_info.get("t", 0)}
                    continue
                log.info("LAB startet Test: %d Coins, %d Varianten", len(recs), len(lab.GRID))
                cost = lab.cost_for(self.cfg.BUY_SOL, self.cfg.PRIORITY_FEE_SOL)
                res = await asyncio.to_thread(lab.optimize, recs, 15, 8, cost)
                ana = await asyncio.to_thread(lab.analyze, recs)
                self.lab_analysis = ana
                for size, c in (("0,1 SOL", lab.cost_for(0.1)), ("0,5 SOL", lab.cost_for(0.5))):
                    b0 = await asyncio.to_thread(lab.block0, recs, c + 0.01)   # +1 % für Jito-Tip
                    log.info("LAB-BLOCK0 %s: %s", size, b0)
                for a in ana:
                    log.info("LAB-ANALYSE %s (Kosten %.1f%%/Seite): beste Variante Ø %+.1f%% (schlechtere Hälfte) | "
                             "alt %s | neu %s | %s", a["size"], a["cost"], a["worst_avg"], a["train"], a["test"], a["label"])
                old = self.lab["label"] if self.lab else None
                if res:
                    self.lab = res
                    self.lab_info = {"state": "aktiv", "t": int(time.time()), "recs": len(recs)}
                    if res["label"] != old:
                        await self.event("info", f"🧠 Neue beste Strategie (aus {len(recs)} Coins, "
                                                 f"{res['tested']} Varianten getestet):\n{res['label']}\n"
                                                 f"Backtest: alt Ø {res['train']['avg'] * 100:+.0f}% "
                                                 f"({res['train']['n']} Trades), neu Ø {res['test']['avg'] * 100:+.0f}% "
                                                 f"({res['test']['n']} Trades)")
                else:
                    self.lab = None
                    self.lab_info = {"state": "nichts", "t": int(time.time()), "recs": len(recs)}
                    if old:
                        await self.event("info", "🧠 Keine Variante ist mehr profitabel – Bot pausiert Käufe.")
                log.info("LAB %s", self.lab_info | ({"best": self.lab["label"]} if self.lab else {}))
                await self.save()
            except Exception as e:  # noqa: BLE001
                log.exception("Lab: %s", e)

    async def load_recs(self):
        if not self.recs_file:
            return
        try:
            raw = await self.tg.load_blob(self.recs_file)
            if raw:
                have = {r["t0"] for r in self.recs}
                blob = json.loads(gzip.decompress(raw))
                if isinstance(blob, dict):
                    for wallet, e in (blob.get("book") or {}).items():
                        self.smart_book.setdefault(wallet, e)
                    self.smart_done |= set(blob.get("done") or [])
                    self.smart = smart.rank(self.smart_book, min_wins=self.cfg.SMART_MIN_WINS, min_ratio=self.cfg.SMART_MIN_SCORE)
                    blob = blob.get("recs") or []
                for r in blob:
                    if r.get("t0") not in have:
                        self.recs.append(r)
                self.recs = deque(sorted(self.recs, key=lambda r: r["t0"]), maxlen=4000)
                self._recs_saved = len(self.recs)
                log.info("Aufzeichnungen geladen: %d Coins", len(self.recs))
        except Exception as e:  # noqa: BLE001
            log.warning("Aufzeichnungen nicht geladen: %s", e)

    async def _reload_recs_after_deploy(self):
        """Beim Deploy speichert die alte Instanz ihre Aufzeichnungen erst beim Beenden -> nachladen."""
        await asyncio.sleep(90)
        st = await self.tg.load_state() if self.tg.enabled else None
        if st and st.get("rf") and st.get("rf") != self.recs_file:
            self.recs_file, self.recs_msg = st["rf"], st.get("rm")
            await self.load_recs()

    async def save_recs(self):
        if not self.tg.enabled or (len(self.recs) == self._recs_saved and not self._book_dirty):
            return
        self._book_dirty = False
        book = dict(sorted(self.smart_book.items(), key=lambda kv: -(kv[1]["w"] * 3 + kv[1]["l"]))[:4000])
        blob = {"recs": [{k: v for k, v in r.items() if k != "_p"} for r in self.recs],
                "book": book, "done": list(self.smart_done)[-3000:]}
        data = gzip.compress(json.dumps(blob, separators=(",", ":")).encode())
        fid, mid = await self.tg.save_blob(data, "trench_lernen.json.gz", self.recs_msg)
        if fid:
            self.recs_file, self.recs_msg, self._recs_saved = fid, mid, len(self.recs)
            await self.save()

    # ------------------------------------------------------------ Smart Money
    async def smart_loop(self):
        """Alle SMART_EVERY_MIN: frühe Käufer von Gewinnern/Verlierern untersuchen, Wallets bewerten."""
        await asyncio.sleep(240)
        last = 0.0
        while True:
            try:
                if (self.cfg.SMART_ENABLED and self.cfg.ENTRY_MODE == "auto" and self.cfg.HELIUS_API_KEY
                        and time.time() - last >= self.cfg.SMART_EVERY_MIN * 60):
                    last = time.time()
                    win, lose = smart.pick_coins(self.recs, self.smart_done, self.cfg.SMART_COINS_PER_RUN)
                    if len(win) < 2 or len(lose) < 2:      # noch zu wenig passende Coins -> in 10 Min. nochmal
                        last = time.time() - (self.cfg.SMART_EVERY_MIN - 10) * 60
                    calls0 = HELIUS_CALLS["n"]
                    for r, is_win in [(x, True) for x in win] + [(x, False) for x in lose]:
                        txs = await oldest_txs(self.session, self.cfg, r["c"])
                        self.smart_done.add(r["m"])
                        if len(txs) < 3:
                            continue
                        smart.update_scores(self.smart_book, smart.early_buyers(txs, txs[0][1]), is_win)
                        await asyncio.sleep(0.3)
                    old = {x["wallet"] for x in self.smart}
                    self.smart = smart.rank(self.smart_book, min_wins=self.cfg.SMART_MIN_WINS, min_ratio=self.cfg.SMART_MIN_SCORE)
                    self._book_dirty = True
                    self.smart_info["t"] = int(time.time())
                    log.info("SMART %d Gewinner + %d Verlierer untersucht (%d Helius-Calls) | %d Wallets im Buch | "
                             "%d Smart Wallets | Top: %s", len(win), len(lose), HELIUS_CALLS["n"] - calls0,
                             len(self.smart_book), len(self.smart), self.smart[:3])
                    new = {x["wallet"] for x in self.smart} - old
                    if new and self.smart:
                        await self.event("info", f"👛 {len(self.smart)} Smart Wallets werden verfolgt "
                                                 f"({len(new)} neu). Beste: {self.smart[0]['w']} Gewinner / "
                                                 f"{self.smart[0]['l']} Verlierer.", push=False)
                        self._ws_reconnect = True
            except Exception as e:  # noqa: BLE001
                log.exception("Smart: %s", e)
            await asyncio.sleep(60)

    async def wallet_ws_loop(self):
        """Echtzeit: Helius-WebSocket meldet jede Aktivität der Smart Wallets."""
        self._ws_reconnect = False
        while True:
            await asyncio.sleep(5)
            wallets = [x["wallet"] for x in self.smart]
            if not (self.cfg.SMART_ENABLED and self.cfg.HELIUS_API_KEY and wallets
                    and self.cfg.ENTRY_MODE == "auto"):
                continue
            url = f"wss://mainnet.helius-rpc.com/?api-key={self.cfg.HELIUS_API_KEY}"
            try:
                async with self.session.ws_connect(url, heartbeat=30, max_msg_size=0) as ws:
                    subs, pending = {}, {}
                    for i, wallet in enumerate(wallets, start=1):
                        pending[i] = wallet
                        await ws.send_str(json.dumps({"jsonrpc": "2.0", "id": i, "method": "accountSubscribe",
                                                      "params": [wallet, {"encoding": "base64",
                                                                          "commitment": "confirmed"}]}))
                    self.smart_info["ws"] = True
                    self._ws_reconnect = False
                    async for msg in ws:
                        if self._ws_reconnect:
                            break
                        if msg.type != aiohttp.WSMsgType.TEXT:
                            break
                        data = json.loads(msg.data)
                        if "id" in data and data["id"] in pending and "result" in data:
                            subs[data["result"]] = pending.pop(data["id"])
                        elif data.get("method") == "accountNotification":
                            wallet = subs.get(data["params"]["subscription"])
                            if wallet and wallet not in self.smart_busy:
                                asyncio.create_task(self.on_wallet_activity(wallet))
            except Exception as e:  # noqa: BLE001
                log.warning("Wallet-WebSocket: %s", type(e).__name__)
            self.smart_info["ws"] = False

    async def on_wallet_activity(self, wallet):
        self.smart_busy.add(wallet)
        try:
            await asyncio.sleep(1.0)        # Transaktion bestätigen lassen
            sig, tx = await latest_tx(self.session, self.cfg, wallet)
            if not sig or self.smart_last_sig.get(wallet) == sig:
                return
            self.smart_last_sig[wallet] = sig
            mint = smart.parse_buy(tx, wallet) if tx else None
            if not mint:
                return
            self.smart_info["seen_buys"] += 1
            w = self.watches.get(mint)
            info = next((x for x in self.smart if x["wallet"] == wallet), {})
            if not w or not w.curve or not w.samples:
                self.skip("Copy: Coin nicht frisch")
                return
            if w.age() > self.cfg.SMART_MAX_AGE_S or w.mc_sol > self.cfg.SMART_MAX_MC_SOL:
                self.skip("Copy: zu alt/teuer")
                return
            if w.peak_mc_sol and w.mc_sol < w.peak_mc_sol * (1 - self.cfg.SMART_MAX_DROP):
                self.skip("Copy: Coin fällt schon")
                return
            if mint in self.positions or getattr(w, "bought", False) or not self.can_open() or self.stopping:
                return
            w.bought = True
            w.copied_from = f"{wallet[:4]}…{wallet[-4:]} ({info.get('w', '?')}G/{info.get('l', '?')}V)"
            self.smart_info["copies"] += 1
            await self.buy(w, kind="copy", ex="schnell")
        except Exception as e:  # noqa: BLE001
            log.warning("Copy: %s", e)
        finally:
            self.smart_busy.discard(wallet)

    def exit_cfg(self, p):
        """Ausstiegsregeln: im Auto-Modus die vom Labor getesteten, sonst die normalen."""
        if p.kind not in ("auto", "copy") or p.ex not in lab.EXITS:
            return self.cfg
        e = lab.EXITS[p.ex]
        c = _types.SimpleNamespace(**self.cfg.__dict__)
        c.STOP_LOSS_PCT, c.TP1_PCT, c.TP1_SELL_FRACTION = e["sl"], e["tp1"], e["tp1f"]
        c.TP2_PCT, c.TP2_SELL_FRACTION, c.TRAIL_AFTER_TP1_PCT = e["tp2"], e["tp2f"], e["trail"]
        c.SNIPE_FAIL_AFTER_S, c.SNIPE_FAIL_MIN_PNL_PCT = e["fail_s"], e["fail_pnl"]
        c.RUG_PRICE_DROP_PCT, c.MAX_HOLD_S, c.MAX_HOLD_MIN_PNL_PCT = e["crash"], e["max_s"], 1e9
        c.RUG_DEV_SHARE, c.BREAKEVEN_AFTER_TP1 = 1e9, True    # wie im Backtest
        return c

    async def _load_socials_later(self, m):
        try:
            async with self.socials_sem:
                soc = await asyncio.wait_for(fetch_socials(self.session, m.get("uri")), 6)
            w = self.watches.get(m.get("mint"))
            if w:
                w.socials = soc
        except Exception:  # noqa: BLE001
            pass

    # ------------------------------------------------------------ Marktdaten + Entscheidungen
    async def market_loop(self):
        while True:
            await asyncio.sleep(8)
            if self.cfg.ENTRY_MODE == "early":
                continue
            try:
                mints = [m for m in self.watches if m not in self.positions]
                if not mints:
                    continue
                # Budget: max. 12 Coins pro Runde, reihum (Positionen haben Vorrang im eigenen Loop)
                if len(mints) > 12:
                    self._rr = (getattr(self, "_rr", 0) + 12) % len(mints)
                    mints = (mints[self._rr:] + mints[:self._rr])[:12]
                pairs = await dex_pairs(self.session, mints)
                for mint, pair in pairs.items():
                    w = self.watches.get(mint)
                    if w:
                        w.update_market(pair)
                    try:   # SOL-Kurs nebenbei aus DexScreener ablesen
                        pu, pn = float(pair["priceUsd"]), float(pair["priceNative"])
                        if pn > 0 and pair.get("quoteToken", {}).get("symbol") == "SOL":
                            self.sol_usd = pu / pn
                    except (KeyError, TypeError, ValueError):
                        pass
                for mint in mints:
                    await self.evaluate(mint)
            except Exception as e:  # noqa: BLE001
                log.exception("Markt-Loop: %s", e)

    async def position_loop(self):
        """Offene Positionen alle 2 s prüfen -> Stop-Loss greift früher."""
        while True:
            await asyncio.sleep(2)
            try:
                now = time.time()
                mints = list(self.positions.keys())
                if not mints:
                    continue
                # Coins mit frischem Curve-Preis versorgt der curve_loop; hier nur migrierte/fehlende
                got = {m for m in mints if self.watches.get(m) and now - self.watches[m].curve_t < 8}
                # 2) Kauf/Verkauf-Zahlen + migrierte Coins von DexScreener (wenn nicht gesperrt)
                pairs = {}
                if not self._pos_dex_skip(mints, got):
                    pairs = await dex_pairs(self.session, mints)
                for mint, pair in pairs.items():
                    w = self.watches.get(mint)
                    if w:
                        mc_curve = w.mcap if mint in got else None
                        w.update_market(pair)
                        if mc_curve:                 # Curve-Preis ist aktueller
                            w.mcap = mc_curve
                got |= set(pairs)
                missing = [m for m in mints if m not in got]
                if missing:   # DexScreener sperrt/fehlt -> Preis von Jupiter
                    for mint, mc in (await jup_mcaps(self.session, missing)).items():
                        w = self.watches.get(mint)
                        if w and mc > 0:
                            w.mcap = mc
                            w.peak_mcap = max(w.peak_mcap, mc)
                            w.has_data = True
                for mint in mints:
                    await self.evaluate(mint)
            except Exception as e:  # noqa: BLE001
                log.exception("Positions-Loop: %s", e)

    async def curve_loop(self):
        """Liest alle CURVE_POLL_S Sekunden die Bonding Curves aller frischen Coins + offenen Trades
        in EINER Helius-Abfrage (1 Credit)."""
        last_watch = 0.0
        while True:
            await asyncio.sleep(self.cfg.POSITION_POLL_S)
            try:
                if not self.cfg.HELIUS_API_KEY:
                    continue
                poll_watches = time.time() - last_watch >= self.cfg.CURVE_POLL_S
                cands = [w for m, w in self.watches.items()
                         if getattr(w, "snipe", False) and m not in self.positions]
                recw = [w for m, w in self.watches.items()
                        if getattr(w, "rec", False) and m not in self.positions]
                if (not self.positions and not cands
                        and not (poll_watches and self.cfg.ENTRY_MODE in ("early", "auto"))):
                    continue
                if not self.sol_usd:
                    self.sol_usd = await sol_usd(self.session)
                    if not self.sol_usd:
                        continue
                now = time.time()
                keys = {}
                for m, p in self.positions.items():
                    if p.curve:
                        keys[m] = p.curve
                for w in cands[:100 - len(keys)]:
                    if w.curve:
                        keys[w.mint] = w.curve
                if self.cfg.ENTRY_MODE == "auto" and poll_watches:
                    last_watch = now
                    for w in sorted(recw, key=lambda w: w.created, reverse=True)[:100 - len(keys)]:
                        keys[w.mint] = w.curve
                if self.cfg.ENTRY_MODE == "early" and poll_watches:
                    last_watch = now
                    fresh = sorted((w for m, w in self.watches.items()
                                    if m not in self.positions and w.curve
                                    and w.age(now) <= self.cfg.EARLY_MAX_AGE_S + 5),
                                   key=lambda w: w.created, reverse=True)
                    for w in fresh[:100 - len(keys)]:
                        keys[w.mint] = w.curve
                if not keys:
                    continue
                self.day_curve += 1
                if self.day_curve > 30000 and self.day_curve % 3:   # Helius-Gratis-Budget (1 Mio./Monat) schützen
                    continue
                states = await curve_states(self.session, self.cfg, keys)
                if states is None:               # Abfrage fehlgeschlagen -> nächste Runde
                    continue
                # Aufzeichnung beenden: 5 Min. vorbei oder Coin migriert (nicht mehr auf der Curve)
                for w in recw:
                    gone = w.mint not in states and (w.samples or w.age(now) > 30)   # neu = evtl. noch nicht sichtbar
                    if w.mint in keys and (w.age(now) > self.cfg.LAB_REC_S or gone):
                        self.finish_record(w)
                        if w.mint not in self.positions:
                            self.watches.pop(w.mint, None)
                        w.rec = False
                for mint, (mc_sol, real_sol) in states.items():
                    w = self.watches.get(mint)
                    if w:
                        w.update_curve(mc_sol, real_sol, self.sol_usd, now)
                    p = self.positions.get(mint)
                    if p and p.pending and w and w.mcap > 0:
                        # Sniper-Einstieg: erster echter Kurs nach der Kaufentscheidung
                        p.pending = False
                        p.fill_t = now
                        p.entry_mcap = p.last_mcap = p.peak_mcap = w.mcap
                        w.peak_mcap = w.mcap
                for mint in keys:
                    await self.evaluate(mint)
            except Exception as e:  # noqa: BLE001
                log.exception("Curve-Loop: %s", e)

    def _pos_dex_skip(self, mints, got):
        """DexScreener für Positionen nur alle 10 s, wenn der Curve-Preis schon da ist."""
        now = time.time()
        if len(got) == len(mints) and now - getattr(self, "_pos_dex_t", 0) < 10:
            return True
        self._pos_dex_t = now
        return False

    async def refresh_holders(self, w, max_age):
        if not self.cfg.HELIUS_API_KEY or self.day_helius >= HELIUS_DAILY_CALLS:
            return
        if w.holders is not None and time.time() - w.holders_at < max_age:
            return
        self.day_helius += 1
        res = await holders(self.session, self.cfg, w.mint, w.curve)
        if res:
            w.set_holders(*res)

    async def evaluate(self, mint):
        w = self.watches.get(mint)
        if w is None:
            return
        p = self.positions.get(mint)
        if p:
            if p.closing or p.closed_at or self.stopping or p.pending:
                return
            await self.refresh_holders(w, 20)
            frac, why = exit_check(p, w, self.exit_cfg(p))
            if frac > 0:
                await self.sell(p, frac, why)
            return
        if mint in self.buying or self.stopping:
            return
        if getattr(w, "snipe", False):
            ok, drop, fails = snipe_confirm_check(w, self.cfg)
            if drop:
                self.watches.pop(mint, None)
                self.skip("Bestätigung: " + fails[0])
                return
            if ok and self.can_open():
                w.snipe = False
                self.day_snipes += 1
                await self.buy(w, kind="snipe")
            return
        if self.cfg.ENTRY_MODE == "auto":
            if (self.lab and getattr(w, "rec", False) and not getattr(w, "bought", False)
                    and len(w.samples) >= 2 and self.can_open()):
                v = lab.variant_from(self.lab["variant"])
                s = [(t - w.created, mc, r) for t, mc, r in w.samples]
                tmp = {"s": s}
                if v.amin <= s[-1][0] <= v.amax and lab.entry_ok(v, s, len(s) - 1, lab.prepare(tmp)):
                    w.bought = True
                    await self.buy(w, kind="auto", ex=v.ex)
            return
        if not self.can_open():
            return
        check = entry_check_early if self.cfg.ENTRY_MODE == "early" else entry_check
        ok, fails = check(w, self.cfg)
        if fails and len(fails) <= 2:   # knapp verpasst -> für den Statusbericht zählen
            for f in fails:
                key = f.split(" ")[0]
                self.near[key] = self.near.get(key, 0) + 1
        if ok and self.cfg.HELIUS_API_KEY:
            await self.refresh_holders(w, 20)
            ok, _ = check(w, self.cfg)
        if ok:
            await self.buy(w)

    def day_blocked(self):
        if self.cfg.MODE == "paper" and not self.cfg.PAPER_USES_DAY_LIMIT:
            return False
        return (self.day_losses >= self.cfg.MAX_LOSSES_PER_DAY
                or self.day_loss_sol >= self.cfg.MAX_DAILY_LOSS_SOL)

    def can_open(self):
        open_now = sum(1 for p in self.positions.values() if not p.closed_at)
        return (not self.paused and not self.day_blocked()
                and open_now + len(self.buying) < self.cfg.MAX_OPEN_POSITIONS)

    # ------------------------------------------------------------ Handel
    async def buy(self, w, kind=None, ex=""):
        kind = kind or self.cfg.ENTRY_MODE
        mode = self.cfg.MODE
        self.buying.add(w.mint)
        try:
            if mode == "live":
                sig, err = await pp_trade(self.session, self.cfg, "buy", w.mint, self.cfg.BUY_SOL, True)
                if not sig:
                    await self.event("err", f"❌ Kauf fehlgeschlagen {w.symbol}: {err}")
                    self.watches.pop(w.mint, None)
                    return
            p = Position(mint=w.mint, symbol=w.symbol, mode=mode, opened=time.time(),
                         entry_mcap=w.mcap, sol_in=self.cfg.BUY_SOL, peak_mcap=w.mcap,
                         last_mcap=w.mcap, peak_holders=w.holders or 0, curve=w.curve or "",
                         kind=kind, pending=(kind in ("auto", "copy") or (kind == "snipe" and not w.samples)), ex=ex)
            self.positions[w.mint] = p
            tag = "📝 PAPIER-KAUF" if mode == "paper" else "🟢 KAUF"
            hold = f" | Holder {w.holders}" if w.holders is not None else ""
            if kind == "copy":
                info = (f"👛 Kopiert Smart Wallet {getattr(w, 'copied_from', '')} | {w.age():.0f}s nach Launch | "
                        f"MC ${w.mcap:,.0f} ({w.mc_sol:.0f} SOL)")
            elif kind == "auto":
                info = (f"🧠 Lern-Strategie | {w.age():.0f}s nach Launch | MC ${w.mcap:,.0f} ({w.mc_sol:.0f} SOL)\n"
                        f"{self.lab['label'] if self.lab else ''}")
            elif kind == "snipe":
                soc = " ".join(k for k in ("twitter", "telegram", "website") if w.socials.get(k))
                info = (f"🎯 Snipe {time.time() - w.created:.0f}s nach Launch (Dev hält) | MC ${w.mcap:,.0f} | "
                        f"Dev {w.dev_buy_sol:.2f} SOL, Nachkäufer {w.real_sol - w.dev_buy_sol:.1f} SOL | {soc}")
            elif w.samples:
                info = (f"MC ${w.mcap:,.0f} ({w.mc_sol:.0f} SOL) | Alter {w.age():.0f}s | "
                        f"Zufluss {w.real_sol - w.dev_buy_sol:.1f} SOL{hold}")
            else:
                info = f"MC ${w.mcap:,.0f} | 5m: {w.buys5} Käufe / {w.sells5} Verk. | {w.chg5:+.0f}%{hold}"
            await self.event("buy", f"{tag} {w.symbol}\n{info}\n"
                                    f"https://axiom.trade/meme/{w.mint}")
        finally:
            self.buying.discard(w.mint)

    async def sell(self, p, frac, why):
        mc = p.last_mcap or p.entry_mcap
        p.closing = True
        try:
            part = frac * p.remaining
            if p.mode == "live":
                pct = "100%" if frac >= 0.999 else f"{round(frac * 100)}%"
                sig, err = await pp_trade(self.session, self.cfg, "sell", p.mint, pct, False)
                if not sig:
                    p.sell_fails += 1
                    if p.sell_fails in (1, 3, 10):
                        await self.event("err", f"⚠️ Verkauf {p.symbol} fehlgeschlagen ({p.sell_fails}x): {err}")
                    return
                p.sell_fails = 0
            p.sells.append({"est": sell_value(p, part, mc, self.cfg)})
            p.remaining = max(0.0, p.remaining - part)
            if why.startswith("TP1"):
                p.tp1_done = True
            elif why.startswith("TP2"):
                p.tp2_done = True
            p.log.append(why)
            tag = "📝" if p.mode == "paper" else "🔴"
            await self.event("sell", f"{tag} VERKAUF {round(frac * 100)}% {p.symbol} – {why}\n"
                                     f"MC ${mc:,.0f} ({p.pnl_pct(mc):+.0f}%)")
            if p.remaining <= 0.001:
                p.closed_at = time.time()
                await self.finalize(p)
        finally:
            p.closing = False

    async def finalize(self, p):
        pnl = p.realized() - p.sol_in
        st = self.stats[p.mode]
        st.add(pnl)
        self.kstats.setdefault(p.kind or "?", Stats()).add(pnl)
        if pnl < 0 and (p.mode == "live" or self.cfg.PAPER_USES_DAY_LIMIT):
            self.day_losses += 1
            self.day_loss_sol += -pnl
        self.positions.pop(p.mint, None)
        self.watches.pop(p.mint, None)
        self.closed = (self.closed + [{"symbol": p.symbol, "mint": p.mint, "mode": p.mode, "kind": p.kind,
                                       "pnl_sol": round(pnl, 5), "pnl_pct": round(pnl / p.sol_in * 100),
                                       "why": (p.log or [""])[-1], "t": int(time.time()),
                                       "held": int(time.time() - p.opened)}])[-30:]
        icon = "✅" if pnl > 0 else "❌"
        await self.event("close", f"{icon} {p.symbol} zu ({p.mode}) {pnl:+.4f} SOL "
                                  f"({pnl / p.sol_in * 100:+.0f}%) · {st.summary()}")
        if pnl < 0 and self.day_blocked():
            await self.event("info", "🛑 Tageslimit erreicht – heute keine Käufe mehr")
        ps = self.stats["paper"]
        if self.cfg.MODE == "paper" and ps.passed(self.cfg) and not self.gate_notified:
            self.gate_notified = True
            if self.cfg.AUTO_LIVE and self.cfg.PUMPPORTAL_API_KEY:
                self.cfg.MODE = "live"
                await self.event("info", "🏁 Papier-Test bestanden → AUTO_LIVE: echte Trades aktiv")
            else:
                await self.event("info", "🏁 Papier-Test bestanden! In der App auf LIVE schalten.")
        await self.save()

    # ------------------------------------------------------------ Hintergrund
    async def housekeeping_loop(self):
        last_save = last_ping = last_bal = 0
        last_recs = time.time()
        last_report = time.time()
        while True:
            await asyncio.sleep(5)
            now = time.time()
            try:
                if today() != self.day:
                    await self.event("info", f"📅 {self.day}: {self.day_seen} Coins, {self.day_watched} "
                                             f"beobachtet · Papier: {self.stats['paper'].summary()}")
                    self.day = today()
                    self.day_losses = 0
                    self.day_loss_sol = 0.0
                    self.day_seen = self.day_watched = self.day_helius = self.day_snipes = self.day_curve = 0
                    self.day_skips = {}
                for mint, w in list(self.watches.items()):
                    max_age = (self.cfg.EARLY_MAX_AGE_S + 10 if self.cfg.ENTRY_MODE == "early"
                               else self.cfg.SNIPE_CONFIRM_MAX_S + 10 if self.cfg.ENTRY_MODE == "snipe"
                               else self.cfg.MAX_AGE_S)
                    if mint not in self.positions and w.age(now) > max_age:
                        self.watches.pop(mint, None)
                if now - last_bal > 60:
                    last_bal = now
                    self.balance = await sol_balance(self.session, self.cfg)
                    if not self.sol_usd or int(now) % 600 < 60:
                        self.sol_usd = await sol_usd(self.session) or self.sol_usd
                # Sniper: kein Kurs innerhalb 15 s -> Kauf gilt als nicht ausgeführt
                for p in list(self.positions.values()):
                    if p.pending and now - p.opened > 15:
                        self.positions.pop(p.mint, None)
                        self.watches.pop(p.mint, None)
                        await self.event("info", f"⚪ {p.symbol}: kein Kurs nach dem Snipe – verworfen", push=False)
                if now - last_report > 300:
                    # alte Dev-Einträge aufräumen
                    self.dev_seen = {d: ts for d, ts in self.dev_seen.items() if now - ts[-1] < 86400}
                    last_report = now
                    ws = list(self.watches.values())
                    with_curve = [w for w in ws if w.samples]
                    best = max((w.real_sol - w.dev_buy_sol for w in with_curve), default=0)
                    top = sorted(self.near.items(), key=lambda x: -x[1])[:4]
                    log.info("STATUS Radar %d | mit Curve %d | SOL $%s | bester Zufluss %.1f SOL | "
                             "knapp verpasst: %s | Helius-DAS heute %d | Curve ok/leer %s | Snipes %d | Skips %s | Curve-Calls %d",
                             len(ws), len(with_curve),
                             f"{self.sol_usd:.0f}" if self.sol_usd else "?", best, top, self.day_helius,
                             dict(CURVE_STATS), self.day_snipes,
                             sorted(self.day_skips.items(), key=lambda x: -x[1])[:4], self.day_curve)
                    CURVE_STATS.update(ok=0, leer=0)
                    self.near = {}
                if now - last_recs > 900:
                    last_recs = now
                    await self.save_recs()
                if now - last_save > 60:
                    last_save = now
                    await self.save()
                ext = os.getenv("RENDER_EXTERNAL_URL")
                if ext and now - last_ping > 600:      # hält Render-Free wach
                    last_ping = now
                    try:
                        async with self.session.get(ext.rstrip("/") + "/health",
                                                    timeout=aiohttp.ClientTimeout(total=10)):
                            pass
                    except Exception:  # noqa: BLE001
                        pass
            except Exception as e:  # noqa: BLE001
                log.exception("Housekeeping: %s", e)

    async def telegram_loop(self):
        """Optional: Kurzbefehle auch per Telegram (/pause /resume /sell)."""
        if not self.cfg.TELEGRAM_TOKEN:
            return
        if not self.tg.enabled:
            log.info("Telegram: warte auf eine Nachricht an den Bot, um die Chat-ID zu erkennen")
        mapping = {"/pause": "pause", "/resume": "resume", "/live": "live", "/paper": "paper"}
        while True:
            try:
                for text in await self.tg.updates():
                    parts = text.split()
                    cmd = parts[0].lower()
                    if cmd == "/start":
                        if not self._last_state:
                            await self.restore()
                        await self.tg.send("⚡ Trench verbunden! Hier kommen alle Käufe/Verkäufe. "
                                           "Befehle: /pause /resume /sell all · alles Weitere in der App.")
                        await self.save()
                    elif cmd in mapping:
                        await self.tg.send(await self.command(mapping[cmd]))
                    elif cmd == "/sell":
                        await self.tg.send(await self.command("sell", parts[1] if len(parts) > 1 else "all"))
                    else:
                        v = self.view()
                        await self.tg.send(f"Modus {v['mode']} · offen {len(v['positions'])} · "
                                           f"Papier: {self.stats['paper'].summary()}\nAlles Weitere in der App.")
            except Exception as e:  # noqa: BLE001
                log.warning("Telegram: %s", e)
                await asyncio.sleep(5)


if __name__ == "__main__":
    asyncio.run(Bot().run())
