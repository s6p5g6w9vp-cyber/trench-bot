"""Meme-Coin-Sniper für pump.fun (Solana) – kostenlos, Papier-Modus als Standard.

Ablauf:
  1. Jeder neue pump.fun-Launch kommt über den kostenlosen PumpPortal-Stream.
  2. Vorfilter: Blacklist, Dev-Kauf zu klein/groß.
  3. Jeder Coin wird 5 Min. aufgezeichnet. Der Lern-Modus testet daran tausende Regeln und
     kauft NUR mit einer Regel, die auch an neuen, ungesehenen Coins Gewinn gemacht hätte.
  4. Kaufen – auf Papier oder live.
  5. Offene Trades alle POLL_SECONDS prüfen: Take-Profit, Stop-Loss, Trailing-Stop, Zeitlimit.
Start:  python bot.py      Dashboard:  http://localhost:8080
"""
import asyncio
import gzip
import json
import logging
import os
import signal
import time
from collections import deque
from datetime import datetime, timezone

import aiohttp
from aiohttp import web

import learn
import strategy
from config import load_config
from pump import Rpc, fetch_socials, launch_feed
from trader import LiveTrader, PaperTrader

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("sniper")
HERE = os.path.dirname(os.path.abspath(__file__))
STATE_FILE = os.path.join(HERE, "state.json")
REC_FILE = os.path.join(HERE, "recordings.json.gz")


def utc_day():
    return datetime.now(timezone.utc).strftime("%Y-%m-%d")


class Position:
    def __init__(self, launch, tokens, cost, sig, rule):
        self.mint, self.symbol, self.curve_key = launch["mint"], launch["symbol"], launch["curve"]
        self.tokens, self.cost, self.sig = tokens, cost, sig
        self.opened = time.time()
        self.exit = strategy.Exit(rule)
        self.value = cost
        self.pnl = 0.0
        self.sell_fails = 0
        self.selling = False

    def view(self):
        return {"mint": self.mint, "symbol": self.symbol, "cost": round(self.cost, 4),
                "value": round(self.value, 4), "pnl": round(self.pnl, 1), "peak": round(self.exit.peak, 1),
                "age": int(time.time() - self.opened)}


class Sniper:
    def __init__(self, cfg, session, rpc, trader):
        self.cfg, self.s, self.rpc, self.trader = cfg, session, rpc, trader
        self.watching = {}
        self.positions = {}
        self.traded = set()                       # jeden Coin nur einmal kaufen
        self.tracks = {}                          # Coins, die gerade aufgezeichnet werden
        self.recordings = deque(maxlen=cfg.MAX_RECORDINGS)
        self.report = None                        # letztes Lern-Ergebnis
        self.history = deque(maxlen=200)
        self.events = deque(maxlen=150)
        self.buy_times = deque()
        self.stats = {"seen": 0, "filtered": 0, "watched": 0, "rejected": 0, "trades": 0, "wins": 0, "pnl": 0.0}
        self.day, self.day_pnl = utc_day(), 0.0
        self.paused = False
        self.stop = asyncio.Event()
        self.lock = asyncio.Lock()
        self.started = time.time()
        self.feed_ok = False

    # ------------------------------------------------------------ Hilfen
    def event(self, text, notify=False):
        log.info(text)
        self.events.appendleft({"t": time.time(), "text": text})
        if notify:
            asyncio.ensure_future(self.telegram(text))

    async def telegram(self, text):
        if not (self.cfg.TELEGRAM_TOKEN and self.cfg.TELEGRAM_CHAT_ID):
            return
        try:
            await self.s.post(f"https://api.telegram.org/bot{self.cfg.TELEGRAM_TOKEN}/sendMessage",
                              json={"chat_id": self.cfg.TELEGRAM_CHAT_ID, "text": text,
                                    "disable_web_page_preview": True}, timeout=aiohttp.ClientTimeout(total=10))
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram: %s", e)

    def save(self):
        data = {"stats": self.stats, "history": list(self.history), "day": self.day, "day_pnl": self.day_pnl,
                "traded": list(self.traded)[-3000:], "report": self.report}
        if not self.trader.live:
            # offene Papier-Trades gehen beim Neustart verloren → Einsatz zurückbuchen
            data["paper_balance"] = self.trader.balance + sum(p.cost for p in self.positions.values())
        _write(STATE_FILE, json.dumps(data).encode())
        _write(REC_FILE, gzip.compress(json.dumps(list(self.recordings)).encode()))

    def restore(self):
        try:
            with open(STATE_FILE, encoding="utf-8") as fh:
                d = json.load(fh)
        except (OSError, ValueError):
            d = {}
        self.stats.update(d.get("stats", {}))
        self.history.extend(d.get("history", []))
        self.traded.update(d.get("traded", []))
        self.report = d.get("report")
        if d.get("day") == utc_day():
            self.day_pnl = d.get("day_pnl", 0.0)
        if not self.trader.live and "paper_balance" in d:
            self.trader.balance = d["paper_balance"]
        try:
            with open(REC_FILE, "rb") as fh:
                self.recordings.extend(json.loads(gzip.decompress(fh.read())))
        except (OSError, ValueError):
            pass

    def rule(self):
        """Die Regel, mit der gerade gekauft wird – oder None (Lern-Modus ohne bewährte Regel)."""
        if not self.cfg.AUTO_TUNE:
            return strategy.manual_rule(self.cfg)
        if self.report and self.report.get("proven"):
            return strategy.Rule(**self.report["rule"])
        return None

    def why_not_buy(self):
        c = self.cfg
        if self.paused:
            return "pausiert"
        if self.rule() is None:
            n = len(self.recordings)
            if n < c.MIN_RECORDINGS:
                return f"Lern-Modus: sammle Daten ({n}/{c.MIN_RECORDINGS} Coins aufgezeichnet)"
            return "Lern-Modus: noch keine Regel gefunden, die auch an neuen Coins Gewinn macht"
        if self.day != utc_day():
            self.day, self.day_pnl = utc_day(), 0.0
        if self.day_pnl <= -c.DAILY_LOSS_LIMIT_SOL:
            return "Tagesverlust-Limit erreicht"
        if len(self.positions) >= c.MAX_OPEN:
            return "max. offene Trades"
        now = time.time()
        while self.buy_times and now - self.buy_times[0] > 3600:
            self.buy_times.popleft()
        if len(self.buy_times) >= c.MAX_BUYS_PER_HOUR:
            return "max. Käufe pro Stunde"
        if self.trader.balance < c.BUY_SOL + c.PRIORITY_FEE_SOL:
            return "Guthaben zu klein"
        return None

    def cost_pct(self):
        """Kosten je Seite (Kauf oder Verkauf) als Anteil – für die Simulation."""
        return self.cfg.FEE_PCT / 100 + self.cfg.PRIORITY_FEE_SOL / max(self.cfg.BUY_SOL, 1e-9)

    # ------------------------------------------------------------ Einstieg
    async def on_launch(self, launch):
        self.stats["seen"] += 1
        launch["t0"] = time.time()
        if strategy.prefilter(self.cfg, launch):
            self.stats["filtered"] += 1
            return
        if len(self.tracks) < self.cfg.MAX_TRACK:
            self.tracks[launch["mint"]] = {"launch": launch, "s": [], "dev": {}, "dev_next": 0}
        rule = self.rule()
        if rule is None or self.why_not_buy() or len(self.watching) >= self.cfg.MAX_WATCH \
                or launch["mint"] in self.traded:
            return
        self.stats["watched"] += 1
        self.watching[launch["mint"]] = launch
        asyncio.ensure_future(self.watch(launch, rule))

    async def watch(self, launch, rule):
        try:
            wait = launch["t0"] + rule.age - time.time()
            if wait > 0:
                await asyncio.sleep(wait)
            await self.decide(launch, rule)
        except Exception as e:  # noqa: BLE001
            log.warning("%s: Prüfung fehlgeschlagen: %s", launch["symbol"], e)
        finally:
            self.watching.pop(launch["mint"], None)

    def mid_mc(self, mint, t):
        tr = self.tracks.get(mint)
        if not tr:
            return None
        best = None
        for x in tr["s"]:
            if x[0] >= t:
                return x[1]
            best = x[1]
        return best

    async def decide(self, launch, rule):
        c = self.cfg
        if self.why_not_buy() or launch["mint"] in self.positions or launch["mint"] in self.traded:
            return
        start = launch["start"]
        now = (await self.rpc.curves([launch["curve"]])).get(launch["curve"]) if rule.age > 0 else start
        dev_holds = True
        if rule.dev and rule.age > 0 and launch["dev_tokens"] > 0 and launch["dev"]:
            held = await self.rpc.token_balance(launch["dev"], launch["mint"])
            dev_holds = held >= launch["dev_tokens"] * 0.5
        why = strategy.entry(rule, start.mc, now.mc if now else None, now.complete if now else False,
                             dev_holds, self.mid_mc(launch["mint"], rule.age / 2) if rule.trend else None)
        if why is None and c.REQUIRE_SOCIALS and not await fetch_socials(self.s, launch["uri"]):
            why = "keine Socials"
        if why:
            self.stats["rejected"] += 1
            log.info("✗ %s: %s", launch["symbol"], why)
            return
        await self.buy(launch, now, rule)

    async def buy(self, launch, curve, rule):
        async with self.lock:                      # verhindert, dass parallel MAX_OPEN überschritten wird
            if self.why_not_buy() or launch["mint"] in self.positions or launch["mint"] in self.traded:
                return
            self.traded.add(launch["mint"])
            self.buy_times.append(time.time())
            try:
                tokens, cost, sig = await self.trader.buy(launch["mint"], self.cfg.BUY_SOL, curve)
            except Exception as e:  # noqa: BLE001
                self.event(f"⚠️ Kauf {launch['symbol']} fehlgeschlagen: {e}", notify=True)
                return
            self.positions[launch["mint"]] = Position(launch, tokens, cost, sig, rule)
        tag = "📄" if not self.trader.live else "💰"
        self.event(f"{tag} KAUF {launch['symbol']} für {cost:.4f} SOL · MC {curve.mc:.0f} SOL\n"
                   f"https://pump.fun/coin/{launch['mint']}", notify=True)

    # ------------------------------------------------------------ Aufzeichnen & Lernen
    async def recorder(self):
        while not self.stop.is_set():
            await asyncio.sleep(self.cfg.TRACK_EVERY)
            if not self.tracks:
                continue
            try:
                await self.record_tick()
            except Exception as e:  # noqa: BLE001
                log.warning("Aufzeichnung: %s", e)

    async def record_tick(self):
        now = time.time()
        items = list(self.tracks.items())
        curves = await self.rpc.curves([tr["launch"]["curve"] for _m, tr in items])
        dev_jobs = []
        for mint, tr in items:
            la = tr["launch"]
            t = now - la["t0"]
            cv = curves.get(la["curve"])
            if cv is not None:
                tr["s"].append((round(t, 1), round(cv.mc, 3), cv.complete))
            # Dev-Bestand zu den Lern-Zeitpunkten prüfen (bis er verkauft hat)
            while tr["dev_next"] < len(learn.AGES) and learn.AGES[tr["dev_next"]] <= t:
                age = learn.AGES[tr["dev_next"]]
                tr["dev_next"] += 1
                if la["dev_tokens"] > 0 and la["dev"] and not any(tr["dev"].values()):
                    dev_jobs.append((tr, age))
            if t >= self.cfg.TRACK_SECONDS or (cv is not None and cv.complete):
                self.tracks.pop(mint, None)
                if len(tr["s"]) >= 5:
                    self.recordings.append({"t0": la["t0"], "start": la["start"].mc, "s": tr["s"],
                                            "dev": tr["dev"], "sym": la["symbol"]})

        async def dev_check(tr, age):
            la = tr["launch"]
            try:
                held = await self.rpc.token_balance(la["dev"], la["mint"])
                tr["dev"][str(age)] = held < la["dev_tokens"] * 0.5
            except Exception:  # noqa: BLE001
                pass
        if dev_jobs:
            await asyncio.gather(*(dev_check(tr, a) for tr, a in dev_jobs))

    async def tuner(self):
        last = 0.0
        while not self.stop.is_set():
            await asyncio.sleep(20)
            c = self.cfg
            n = len(self.recordings)
            due = time.time() - last >= c.TUNE_EVERY_MIN * 60
            if not c.AUTO_TUNE or n < c.MIN_RECORDINGS or not due:
                continue
            last = time.time()
            was = bool(self.report and self.report.get("proven"))
            try:
                rep = await asyncio.to_thread(learn.optimize, list(self.recordings), self.cost_pct(),
                                              c.MIN_RECORDINGS)
            except Exception as e:  # noqa: BLE001
                log.exception("Lernen fehlgeschlagen: %s", e)
                continue
            self.report = rep
            if rep.get("proven"):
                self.event(f"🧠 Bewährte Regel gefunden ({rep['recs']} Coins, {rep['tested']} Regeln getestet):\n"
                           f"{rep['text']}\nTest an neuen Coins: Ø {rep['test']['avg']:+.1f} % pro Trade, "
                           f"{rep['test']['win']} % Gewinner ({rep['test']['n']} Trades)", notify=not was)
            else:
                self.event(f"🧠 Gelernt an {rep['recs']} Coins – noch keine Regel, die an neuen Coins im Plus ist. "
                           f"Kein Kauf (= kein Verlust).", notify=was)
            self.save()

    # ------------------------------------------------------------ Ausstieg
    async def monitor(self):
        while not self.stop.is_set():
            await asyncio.sleep(self.cfg.POLL_SECONDS)
            if not self.positions:
                continue
            try:
                await self.tick()
            except Exception as e:  # noqa: BLE001
                log.warning("Kursabfrage: %s", e)

    async def tick(self):
        pos = [p for p in self.positions.values() if not p.selling]
        curves = await self.rpc.curves([p.curve_key for p in pos])
        for p in pos:
            cv = curves.get(p.curve_key)
            if cv is None:
                continue
            if cv.complete:
                why = "Coin auf PumpSwap migriert"
            else:
                p.value = max(cv.sol_for(p.tokens) * (1 - self.cfg.FEE_PCT / 100) - self.cfg.PRIORITY_FEE_SOL, 0)
                p.pnl = (p.value / p.cost - 1) * 100 if p.cost else 0
                why = p.exit.check(p.pnl, time.time() - p.opened)
            if why:
                asyncio.ensure_future(self.sell(p, cv, why))

    async def sell(self, p, curve, why):
        if p.selling:
            return
        p.selling = True
        try:
            sol, _sig = await self.trader.sell(p.mint, p.tokens, curve)
        except Exception as e:  # noqa: BLE001
            p.sell_fails += 1
            p.selling = False
            self.event(f"⚠️ Verkauf {p.symbol} fehlgeschlagen ({p.sell_fails}×): {e}", notify=p.sell_fails == 1)
            return
        self.positions.pop(p.mint, None)
        pnl = sol - p.cost
        self.stats["trades"] += 1
        self.stats["wins"] += pnl > 0
        self.stats["pnl"] = round(self.stats["pnl"] + pnl, 6)
        self.day_pnl += pnl
        self.history.appendleft({"t": time.time(), "symbol": p.symbol, "mint": p.mint, "cost": round(p.cost, 4),
                                 "out": round(sol, 4), "pnl": round(pnl, 4), "why": why,
                                 "held": int(time.time() - p.opened)})
        self.event(f"{'✅' if pnl > 0 else '❌'} VERKAUF {p.symbol}: {why} · {pnl:+.4f} SOL", notify=True)
        self.save()

    async def sell_now(self, mint):
        p = self.positions.get(mint)
        if not p:
            return False
        cv = (await self.rpc.curves([p.curve_key])).get(p.curve_key)
        if cv is None and not self.trader.live:
            return False
        await self.sell(p, cv, "manuell")
        return True

    # ------------------------------------------------------------ Laufzeit
    async def feed(self):
        async def on_launch(launch):
            self.feed_ok = True
            await self.on_launch(launch)
        await launch_feed(self.s, on_launch, self.stop)

    async def housekeeping(self):
        last_ping = last_save = time.time()
        while not self.stop.is_set():
            await asyncio.sleep(30)
            if self.trader.live:
                try:
                    await self.trader.refresh_balance()
                except Exception as e:  # noqa: BLE001
                    log.warning("Guthaben: %s", e)
            ext = os.getenv("RENDER_EXTERNAL_URL")   # Render-Gratis-Plan schläft sonst nach 15 Min ein
            if ext and time.time() - last_ping > 600:
                last_ping = time.time()
                try:
                    await self.s.get(ext.rstrip("/") + "/health", timeout=aiohttp.ClientTimeout(total=10))
                except Exception:  # noqa: BLE001
                    pass
            if time.time() - last_save > 600:
                last_save = time.time()
                self.save()
            log.info("Status: %s Coins gesehen, %s in Aufzeichnung, %s aufgezeichnet, %s offen, %s Trades, "
                     "PnL %+.4f SOL, RPC %s", self.stats["seen"], len(self.tracks), len(self.recordings),
                     len(self.positions), self.stats["trades"], self.stats["pnl"], self.rpc.calls)

    def view(self):
        st = self.stats
        rule = self.rule()
        rep = self.report or {}
        return {"mode": "live" if self.trader.live else "paper", "paused": self.paused, "feed": self.feed_ok,
                "balance": round(self.trader.balance, 4), "uptime": int(time.time() - self.started),
                "stats": st, "winrate": round(st["wins"] / st["trades"] * 100) if st["trades"] else 0,
                "day_pnl": round(self.day_pnl, 4), "blocked": self.why_not_buy(), "watching": len(self.watching),
                "learn": {"auto": self.cfg.AUTO_TUNE, "recs": len(self.recordings), "need": self.cfg.MIN_RECORDINGS,
                          "tracking": len(self.tracks), "rule": rule.text() if rule else None,
                          "last": rep.get("t"), "proven": rep.get("proven", False), "text": rep.get("text"),
                          "train": rep.get("train"), "test": rep.get("test"), "top": rep.get("top", []),
                          "tested": learn.N_RULES},
                "positions": [p.view() for p in self.positions.values()], "history": list(self.history)[:50],
                "events": list(self.events)[:50], "config": self.cfg.public(), "rpc_calls": self.rpc.calls}


def _write(path, data: bytes):
    tmp = path + ".tmp"
    with open(tmp, "wb") as fh:
        fh.write(data)
    os.replace(tmp, path)


# ================================================================ Dashboard
def make_app(bot: Sniper):
    pw = bot.cfg.APP_PASSWORD

    @web.middleware
    async def auth(request, handler):
        if pw and request.path != "/health":
            import base64
            h = request.headers.get("Authorization", "")
            ok = False
            if h.startswith("Basic "):
                try:
                    ok = base64.b64decode(h[6:]).decode().split(":", 1)[1] == pw
                except Exception:  # noqa: BLE001
                    ok = False
            if not ok:
                return web.Response(status=401, headers={"WWW-Authenticate": 'Basic realm="Sniper"'})
        return await handler(request)

    async def page(_r):
        return web.FileResponse(os.path.join(HERE, "dashboard.html"))

    async def health(_r):
        return web.json_response({"ok": True})

    async def state(_r):
        return web.json_response(bot.view())

    async def pause(_r):
        bot.paused = True
        bot.event("⏸ pausiert – keine neuen Käufe")
        return web.json_response({"ok": True})

    async def resume(_r):
        bot.paused = False
        bot.event("▶️ läuft wieder")
        return web.json_response({"ok": True})

    async def sell(r):
        return web.json_response({"ok": await bot.sell_now(r.match_info["mint"])})

    app = web.Application(middlewares=[auth])
    app.add_routes([web.get("/", page), web.get("/health", health), web.get("/api/state", state),
                    web.post("/api/pause", pause), web.post("/api/resume", resume),
                    web.post("/api/sell/{mint}", sell)])
    return app


async def main():
    cfg = load_config()
    async with aiohttp.ClientSession() as session:
        rpc = Rpc(session, cfg.rpc)
        if cfg.live:
            trader = LiveTrader(cfg, session, rpc)
            await trader.refresh_balance()
            log.warning("LIVE-MODUS – Wallet %s, Guthaben %.4f SOL", trader.pubkey, trader.balance)
        else:
            trader = PaperTrader(cfg, cfg.PAPER_START_SOL)
            log.info("Papier-Modus (Spielgeld) – Startguthaben %.2f SOL", cfg.PAPER_START_SOL)
        bot = Sniper(cfg, session, rpc, trader)
        bot.restore()

        runner = web.AppRunner(make_app(bot))
        await runner.setup()
        port = int(os.getenv("PORT", cfg.PORT))
        await web.TCPSite(runner, "0.0.0.0", port).start()
        log.info("Dashboard: http://localhost:%s", port)

        loop = asyncio.get_running_loop()
        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                loop.add_signal_handler(sig, bot.stop.set)
            except NotImplementedError:   # Windows
                pass
        tasks = [asyncio.ensure_future(x) for x in (bot.feed(), bot.monitor(), bot.recorder(), bot.tuner(), bot.housekeeping())]
        await bot.stop.wait()
        log.info("Beende … (offene Trades bleiben in der Wallet, falls live)")
        bot.save()
        for t in tasks:
            t.cancel()
        await runner.cleanup()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
