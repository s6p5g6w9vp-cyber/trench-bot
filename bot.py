"""Meme-Coin-Sniper für pump.fun (Solana) – kostenlos, Papier-Modus als Standard.

Ablauf:
  1. Jeder neue pump.fun-Launch kommt über den kostenlosen PumpPortal-Stream.
  2. Vorfilter: Blacklist, Dev-Kauf zu klein/groß.
  3. Jeder Coin wird 5 Min. aufgezeichnet – Kurs (Solana-RPC) und jeder Kauf/Verkauf
     (Handelsstrom): Käufer, Kaufdruck, Bundles, Großhalter, Dev, Smart-Money-Wallets.
  4. Der Lern-Modus testet daran ~750.000 Regeln. Eine Regel, die auch an neuen, ungesehenen Coins
     sicher im Plus war, muss danach noch eine PROBEZEIT mit virtuellen Trades bestehen – erst dann
     kauft der Bot damit. Verliert sie später → Notbremse, der ganze Einstieg wird gesperrt.
  5. Offene Trades werden bei JEDEM Trade geprüft: Take-Profit, Stop-Loss, Trailing-Stop, Zeitlimit.
  6. Alles (Aufzeichnungen, Gelerntes, Einstellungen, Telegram) liegt im dauerhaften Speicher.
Start:  python bot.py      App:  http://localhost:8080
"""
import contextlib
import asyncio
import base64
import gzip
import hashlib
import hmac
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
from config import EDITABLE, load_config, set_value
from pump import Curve, PortalFeed, Rpc, fetch_socials
from speed import Speed, Timer
from store import FileStore, open_store
from stream import LaunchStream, MultiStream, TradeStream
from trader import LiveTrader, PaperTrader
from wallets import Wallets

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("sniper")
HERE = os.path.dirname(os.path.abspath(__file__))
FLOW_MAX_DELAY = 6.0          # Handelsdaten zählen nur, wenn das Abo spätestens 6 s nach Launch stand
STREAM_CURVE_MAX_MC = 250.0   # darüber den Kurs per RPC lesen (Curve könnte kurz vor dem Abschluss stehen)
SPEED_EVERY = 20              # so oft Antwortzeiten messen (hält zugleich die Verbindungen warm)
PP_PING_URL = "https://pumpportal.fun/api/trade-local"
REC_KEYS = ("t0", "start", "s", "tp", "dev", "f", "sym")
TG_COMMANDS = [("status", "Aktueller Stand"), ("trades", "Letzte Trades"), ("regel", "Was der Bot gelernt hat"),
               ("pause", "Keine neuen Käufe"), ("weiter", "Wieder kaufen"), ("hilfe", "Alle Befehle")]


def local_day():
    """Heutiger Tag in deiner Zeitzone (TZ_NAME, Standard Europe/Vienna) – „heute“ beginnt um Mitternacht bei dir."""
    try:
        from zoneinfo import ZoneInfo
        tz = ZoneInfo(os.getenv("TZ_NAME") or "Europe/Vienna")
    except Exception:  # noqa: BLE001
        tz = timezone.utc
    return datetime.now(tz).strftime("%Y-%m-%d")


def norm(x):
    return "".join(ch for ch in str(x).lower() if ch.isalnum())


def dur_s(sec):
    return f"{sec} s" if sec < 120 else f"{sec // 60} Min"


def _pack_recs(recs):
    slim = [{k: r.get(k) for k in REC_KEYS} for r in recs]
    return gzip.compress(json.dumps(slim, separators=(",", ":")).encode(), 6)


def _pack(obj):
    return gzip.compress(json.dumps(obj, separators=(",", ":")).encode(), 6)


def _unpack(raw):
    return json.loads(gzip.decompress(raw)) if raw else None


class Position:
    def __init__(self, launch, tokens, cost, sig, rule, mc, virtual=False):
        self.mint, self.symbol, self.curve_key = launch["mint"], launch["symbol"], launch["curve"]
        self.tokens, self.cost, self.sig = tokens, cost, sig
        self.opened = time.time()
        self.rule_key = rule.key()
        self.entry_key = rule.entry_key()
        self.exit = strategy.Exit(rule)
        self.entry_mc = mc
        self.mc = mc
        self.value = cost
        self.pnl = 0.0
        self.sell_fails = 0
        self.selling = False
        self.virtual = virtual
        self.dev = launch.get("dev", "")
        self.snipe = rule.age == 0 and rule.max_mc >= 1e9          # Sofort-Sniper-Trade

    def view(self):
        return {"mint": self.mint, "symbol": self.symbol, "cost": round(self.cost, 4),
                "value": round(self.value, 4), "pnl": round(self.pnl, 1), "peak": round(self.exit.peak, 1),
                "age": int(time.time() - self.opened), "mc": round(self.mc, 1), "entry_mc": round(self.entry_mc, 1),
                "sl": self.exit.r.sl, "tp": self.exit.r.tp, "hold": self.exit.r.hold, "virtual": self.virtual}


class Sniper:
    def __init__(self, cfg, session, rpc, trader, stream=None, portal=None, rpc_stream=None, store=None):
        self.cfg, self.s, self.rpc, self.trader, self.stream = cfg, session, rpc, trader, stream
        self.portal, self.rpc_stream = portal, rpc_stream
        self.launch_stream = None             # neue Coins direkt aus der Blockchain (parallel zu PumpPortal)
        self.launch_seen = {}                 # Mint -> Zeit: jede Meldung nur einmal verarbeiten
        self.first = {"chain": 0, "portal": 0}   # wer hat den Coin zuerst gemeldet?
        self.store = store or FileStore(HERE)
        self.virtual = PaperTrader(cfg, 1e12)     # Probe-Trades: gleiche Rechnung wie Papier, ohne Guthaben
        self.speed = Speed()                      # misst, wie schnell der Bot wirklich ist
        if getattr(trader, "live", False):
            trader.speed = self.speed
        self.seen_sigs = {}                       # Trades können aus zwei Quellen kommen
        self.watching = {}
        self.positions = {}
        self.traded = set()                       # jeden Coin nur einmal kaufen
        self.bought_names = {}                    # Name/Symbol -> Zeit (Nachahmer-Sperre)
        self.tracks = {}                          # Coins, die gerade aufgezeichnet werden
        self.recordings = deque(maxlen=cfg.MAX_RECORDINGS)
        self.wallets = Wallets()
        self.wallet_info = {"smart": 0, "known": 0, "top": []}
        self.report = None                        # letztes Lern-Ergebnis
        self.banned = {}                          # Einstieg (Rule.entry_key) -> gesperrt bis
        self.rule_results = {}                    # Regel -> Ergebnisse (Anteil) im Papier-/Livehandel
        self.probe_results = {}                   # Regel -> Ergebnisse der Probe-Trades
        self.confirmed = {}                       # Regel -> Zeit, seit der sie die Probezeit bestanden hat
        self.probe_stats = {"trades": 0, "wins": 0, "pct": 0.0}
        self.history = deque(maxlen=300)
        self.probe_history = deque(maxlen=100)
        self.events = deque(maxlen=150)
        self.coins = deque(maxlen=60)             # letzte Launches für die App
        self.coin_ix = {}
        self.buy_times = deque()
        self.probe_times = deque()
        self.stats = {"seen": 0, "filtered": 0, "watched": 0, "rejected": 0, "trades": 0, "wins": 0, "pnl": 0.0}
        self.day, self.day_pnl = local_day(), 0.0
        self.day_n = {"trades": 0, "wins": 0}
        self.settings = {}                        # in der App geänderte Werte
        self.tg_chat = cfg.TELEGRAM_CHAT_ID       # wird sonst beim ersten /start automatisch erkannt
        self.tg_ok = None
        self.tg_conflict = False
        self.paused = False
        self.stop = asyncio.Event()
        self.lock = asyncio.Lock()
        self.started = time.time()
        self.feed_ok = False
        self.tuning = False
        self.last_save = 0.0
        self.restored = 0
        self._saving = False
        self._dirty = False
        self._want_full = False

    # ------------------------------------------------------------ Hilfen
    def event(self, text, notify=False):
        log.info(text)
        self.events.appendleft({"t": time.time(), "text": text})
        if notify:
            self._spawn(self.telegram(text))

    def loud(self):
        """Sofort-Sniper mit Spielgeld handelt hunderte Coins pro Stunde – das nicht alles nach Telegram schicken."""
        return not (self.cfg.SNIPE_ALL and not self.trader.live)

    @staticmethod
    def _spawn(coro):
        try:
            return asyncio.get_running_loop().create_task(coro)
        except RuntimeError:
            coro.close()
            return None

    async def tg_api(self, method, payload, timeout=10):
        async with self.s.post(f"https://api.telegram.org/bot{self.cfg.TELEGRAM_TOKEN}/{method}", json=payload,
                               timeout=aiohttp.ClientTimeout(total=timeout)) as r:
            return await r.json(content_type=None)

    async def telegram(self, text, chat=None):
        chat = chat or self.tg_chat
        if not (self.cfg.TELEGRAM_TOKEN and chat):
            return
        try:
            await self.tg_api("sendMessage", {"chat_id": chat, "text": text, "disable_web_page_preview": True})
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram: %s", e)

    def coin_status(self, launch, status, kind="info"):
        c = self.coin_ix.get(launch["mint"])
        if c is None:
            c = {"t": launch.get("t0", time.time()), "mint": launch["mint"], "symbol": launch["symbol"],
                 "name": launch["name"], "mc": round(launch["start"].mc, 1) if launch.get("start") else 0,
                 "rise": 0.0, "buyers": 0, "smart": 0}
            if len(self.coins) == self.coins.maxlen:
                self.coin_ix.pop(self.coins[-1]["mint"], None)
            self.coins.appendleft(c)
            self.coin_ix[launch["mint"]] = c
        c["status"], c["kind"] = status, kind

    # ------------------------------------------------------------ Speichern
    def state_dict(self):
        data = {"v": 2, "stats": self.stats, "history": list(self.history), "probe_history": list(self.probe_history),
                "day": self.day, "day_pnl": self.day_pnl, "day_n": self.day_n, "traded": list(self.traded)[-3000:],
                "report": self.report, "banned": self.banned, "rule_results": self.rule_results,
                "probe_results": self.probe_results, "confirmed": self.confirmed, "probe_stats": self.probe_stats,
                "settings": self.settings, "bought_names": self.bought_names, "tg_chat": self.tg_chat,
                "paused": self.paused}
        if not self.trader.live:
            # offene Papier-Trades gehen beim Neustart verloren → Einsatz zurückbuchen
            data["paper_balance"] = self.trader.balance + sum(p.cost for p in self.positions.values()
                                                              if not p.virtual)
        return data

    def save(self, full=False):
        """Speichern im Hintergrund anstoßen (mehrere Aufrufe werden zusammengefasst)."""
        self._want_full = self._want_full or full
        if self._saving:
            self._dirty = True
            return
        self._saving = True
        if self._spawn(self.persist()) is None:
            self._saving = False

    async def persist(self):
        self._saving = True
        try:
            while True:
                self._dirty = False
                full, self._want_full = self._want_full, False
                await self.store.set("state", json.dumps(self.state_dict()).encode())
                if full:
                    recs, w = list(self.recordings), self.wallets.dump()
                    await self.store.set("recordings", await asyncio.to_thread(_pack_recs, recs))
                    await self.store.set("wallets", await asyncio.to_thread(_pack, w))
                self.last_save = time.time()
                if not (self._dirty or self._want_full):
                    break
        except Exception as e:  # noqa: BLE001
            log.warning("Speichern fehlgeschlagen: %s", e)
        finally:
            self._saving = False

    async def flush(self):
        """Alles sofort speichern (beim Beenden)."""
        while self._saving:
            await asyncio.sleep(0.05)
        self._want_full = True
        await self.persist()

    async def restore(self):
        try:
            raw = await self.store.get("state")
            d = json.loads(raw) if raw else {}
        except Exception as e:  # noqa: BLE001
            log.warning("Laden: %s", e)
            d = {}
        self.stats.update(d.get("stats", {}))
        self.history.extend(d.get("history", []))
        self.probe_history.extend(d.get("probe_history", []))
        self.traded.update(d.get("traded", []))
        self.report = d.get("report")
        now = time.time()
        self.banned = {k: v for k, v in d.get("banned", {}).items() if v > now}
        self.rule_results = d.get("rule_results", {})
        self.probe_results = d.get("probe_results", {})
        self.confirmed = d.get("confirmed", {})
        self.probe_stats.update(d.get("probe_stats", {}))
        self.bought_names = d.get("bought_names", {})
        self.tg_chat = self.tg_chat or d.get("tg_chat", "")
        self.paused = bool(d.get("paused", False))
        for k, v in d.get("settings", {}).items():
            try:
                set_value(self.cfg, k, v)
                self.settings[k] = v
            except (KeyError, ValueError):
                pass
        if d.get("day") == local_day():
            self.day_pnl = d.get("day_pnl", 0.0)
            self.day_n.update(d.get("day_n") or {})
        if not self.trader.live and "paper_balance" in d:
            self.trader.balance = d["paper_balance"]
        try:
            recs = _unpack(await self.store.get("recordings")) or []
            self.recordings.extend(r for r in recs if r and r.get("s"))
            self.wallets.load(_unpack(await self.store.get("wallets")))
        except Exception as e:  # noqa: BLE001
            log.warning("Laden der Aufzeichnungen: %s", e)
        self.restored = len(self.recordings)
        self.refresh_wallet_info()
        if d:
            log.info("Speicher geladen: %s Aufzeichnungen, %s Wallets, %s Trades", len(self.recordings),
                     len(self.wallets), self.stats["trades"])

    # ------------------------------------------------------------ Regel & Sperren
    def rule(self):
        """Die Regel, mit der gerade (probe-)gekauft wird – oder None."""
        if not self.cfg.AUTO_TUNE:
            return strategy.manual_rule(self.cfg)
        if self.report and self.report.get("proven"):
            r = strategy.Rule.from_dict(self.report["rule"])
            now = time.time()
            if self.banned.get(r.entry_key(), 0) < now and self.banned.get(r.key(), 0) < now:
                return r
        return None

    def hunt_rule(self):
        """Papier-Jagd: im Papier-Modus mit der besten, noch NICHT bewiesenen Regel Spielgeld-Trades machen,
        damit man sieht, was passiert. Mit echtem Geld nie."""
        c, rep = self.cfg, self.report or {}
        src = (rep.get("hunt") or {}).get("rule") or rep.get("rule")
        if not (c.PAPER_HUNT and c.AUTO_TUNE) or self.trader.live or not src:
            return None
        r = strategy.Rule.from_dict(src)
        now = time.time()
        if self.banned.get(r.entry_key(), 0) >= now or self.banned.get(r.key(), 0) >= now:
            return None
        return r

    def rule_state(self):
        """(Regel, 'live' | 'probe' | 'hunt' | 'snipe') oder (None, None). 'hunt' = Papier-Jagd mit unbewiesener
        Regel, 'snipe' = Sofort-Sniper (jeder Coin)."""
        if self.cfg.SNIPE_ALL:
            return strategy.snipe_rule(self.cfg), "snipe"
        r = self.rule()
        if r is None:
            h = self.hunt_rule()
            return (h, "hunt") if h else (None, None)
        if not self.cfg.AUTO_TUNE or self.cfg.PROBE_TRADES <= 0 or r.key() in self.confirmed:
            return r, "live"
        return r, "probe"

    def why_not_buy(self):
        c = self.cfg
        if self.paused:
            return "pausiert"
        rule, mode = self.rule_state()
        if rule is None:
            n = len(self.recordings)
            if n < c.MIN_RECORDINGS:
                return f"Lern-Modus: sammle Daten ({n}/{c.MIN_RECORDINGS} Coins)"
            why = (self.report or {}).get("why") or "noch keine Auswertung"
            return f"Lern-Modus: keine bewährte Regel – {why}"
        probe = mode == "probe"
        free = mode == "snipe" and not self.trader.live      # Sofort-Sniper mit Spielgeld: ohne Mengen-Limits
        if not probe:
            self.roll_day()
            if self.day_pnl <= -c.DAILY_LOSS_LIMIT_SOL:
                return "Tagesverlust-Limit erreicht"
        if not free and sum(1 for p in self.positions.values() if p.virtual == probe) >= c.MAX_OPEN:
            return "max. offene Trades"
        times = self.probe_times if probe else self.buy_times
        now = time.time()
        while times and now - times[0] > 3600:
            times.popleft()
        if not free and len(times) >= c.MAX_BUYS_PER_HOUR:
            return "max. Käufe pro Stunde"
        if not probe and self.trader.balance < c.BUY_SOL + c.PRIORITY_FEE_SOL:
            return "Guthaben zu klein"
        return None

    def roll_day(self):
        """Um Mitternacht „heute“ neu beginnen – egal, ob gerade gekauft wird oder nicht."""
        if self.day != local_day():
            self.day, self.day_pnl, self.day_n = local_day(), 0.0, {"trades": 0, "wins": 0}

    def lat(self):
        """Verzögerung Entscheidung → Kurs, zu dem wirklich gekauft/verkauft wird (gemessen, sonst eingestellt)."""
        c = self.cfg
        return self.speed.latency(c.LATENCY_S) if c.LATENCY_AUTO else c.LATENCY_S

    def cost(self):
        """Kosten je Seite (Kauf oder Verkauf) als Anteil – für die Simulation."""
        return self.cfg.FEE_PCT / 100 + self.cfg.PRIORITY_FEE_SOL / max(self.cfg.BUY_SOL, 1e-9)

    def copycat(self, launch):
        lim = time.time() - self.cfg.COPYCAT_HOURS * 3600
        self.bought_names = {k: v for k, v in self.bought_names.items() if v > lim}
        return any(k and k in self.bought_names for k in (norm(launch["symbol"]), norm(launch["name"])))

    # ------------------------------------------------------------ Handelsdaten
    def flow_of(self, mint):
        """Handelsdaten eines Coins – nur wenn lückenlos seit kurz nach dem Launch, sonst None."""
        tr = self.tracks.get(mint)
        if not tr or self.stream is None:
            return None
        since = self.stream.covered_since(mint)
        if since is None or since - tr["launch"]["t0"] > FLOW_MAX_DELAY:
            return None
        return tr["flow"].snapshot(tr["launch"]["dev"], self.wallets.is_smart)

    def stream_wanted(self):
        pos = list(self.positions)
        newest = sorted(self.tracks, key=lambda m: -self.tracks[m]["launch"]["t0"])
        return pos + [m for m in newest if m not in self.positions]

    async def on_trade(self, ev):
        if ev.get("ts"):
            self.speed.add_detect(ev.get("t") or time.time(), ev["ts"])
        sig = ev.get("sig")
        if sig:
            if sig in self.seen_sigs:
                return
            self.seen_sigs[sig] = 1
            if len(self.seen_sigs) > 6000:
                self.seen_sigs = dict(list(self.seen_sigs.items())[-3000:])
        ev.setdefault("t", time.time())
        tr = self.tracks.get(ev["mint"])
        if tr:
            tr["flow"].add(ev, tr["launch"]["t0"], tr["launch"]["dev"])
        p = self.positions.get(ev["mint"])
        if p and not p.selling:
            cv = Curve(ev["v_sol"], ev["v_tok"])
            if p.snipe and not ev["buy"] and ev["t"] >= p.opened:
                dump = self.cfg.SNIPE_DUMP_SOL
                why = ("Dev verkauft" if p.dev and ev.get("user") == p.dev
                       else f"Großverkauf {ev['sol']:.1f} SOL" if dump and ev["sol"] >= dump else None)
                if why:                                  # wie ein echter Sniper: nicht abwarten, sofort raus
                    self.check_position(p, cv)           # Kurs/Wert aktualisieren
                    if not p.selling:
                        p.selling = True
                        self._spawn(self.sell(p, cv, f"{why} {p.pnl:+.0f} %"))
                    return
            self.check_position(p, cv)

    # ------------------------------------------------------------ Einstieg
    async def on_launch(self, launch):
        self.stats["seen"] += 1
        launch["t0"] = time.time()
        why = strategy.prefilter(self.cfg, launch)
        if why:
            self.stats["filtered"] += 1
            self.coin_status(launch, why, "skip")
            return
        # Sofort-Sniper: nichts aufzeichnen (spart RPC, Speicher und Rechenzeit – der Kauf hat Vorrang)
        if not self.cfg.SNIPE_ALL and len(self.tracks) < self.cfg.MAX_TRACK:
            self.tracks[launch["mint"]] = {"launch": launch, "s": [], "dev": {}, "dev_next": 0,
                                           "flow": strategy.Flow(), "f": {}}
            self._spawn(self.snapshots(launch["mint"]))
        rule, mode = self.rule_state()
        block = self.why_not_buy()
        if block is None and launch["mint"] in self.traded:
            block = "schon gehandelt"
        if block is None and self.copycat(launch):
            block = "Nachahmer eines schon gekauften Coins"
        if block is None and len(self.watching) >= self.cfg.MAX_WATCH:
            block = "zu viele Prüfungen gleichzeitig"
        if block or rule is None:
            self.coin_status(launch, "wird aufgezeichnet", "rec")
            return
        self.stats["watched"] += 1
        self.watching[launch["mint"]] = launch
        self.coin_status(launch, f"{'Probe-' if mode == 'probe' else ''}Prüfung ({dur_s(rule.age)})", "watch")
        self._spawn(self.watch(launch, rule, mode == "probe"))

    async def snapshots(self, mint):
        """Handelsdaten GENAU zu jedem Einstiegszeitpunkt (2, 5, 10 … s) einfrieren – so wie der Bot sie
        in dem Moment sieht. Damit lernt er mit denselben Zahlen, mit denen er später entscheidet."""
        tr = self.tracks.get(mint)
        if tr is None:
            return
        t0 = tr["launch"]["t0"]
        for age in learn.AGES:
            wait = t0 + age - time.time()
            if wait > 0:
                await asyncio.sleep(wait)
            if self.tracks.get(mint) is not tr:
                return
            f_now = self.flow_of(mint)
            if f_now:
                tr["f"][str(age)] = f_now

    def paper_delay(self, virtual):
        """Papier/Probe: so lange warten, wie ein echter Kauf/Verkauf braucht (sonst wäre Papier zu schön)."""
        return self.lat() if (virtual or not self.trader.live) else 0.0

    def stream_curve(self, launch):
        """Aktuelle Bonding Curve aus dem Handelsstrom – nur wenn er den Coin lückenlos verfolgt, sonst None."""
        tr = self.tracks.get(launch["mint"])
        if not tr or self.stream is None:
            return None
        since = self.stream.covered_since(launch["mint"])
        fl = tr["flow"]
        if since is None or since - launch["t0"] > FLOW_MAX_DELAY or not fl.last_vt:
            return None
        cv = Curve(fl.last_vs, fl.last_vt)
        return cv if cv.mc <= STREAM_CURVE_MAX_MC else None

    async def fresh_curve(self, launch_or_key):
        key = launch_or_key if isinstance(launch_or_key, str) else launch_or_key["curve"]
        return (await self.rpc.curves([key])).get(key)

    async def watch(self, launch, rule, virtual=False):
        try:
            wait = launch["t0"] + rule.age - time.time()
            if wait > 0:
                await asyncio.sleep(wait)
            await self.decide(launch, rule, virtual)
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

    def _still_ok(self, launch, rule, virtual):
        cur, mode = self.rule_state()
        return (cur is not None and cur.key() == rule.key() and (mode == "probe") == virtual
                and not self.why_not_buy() and launch["mint"] not in self.positions
                and launch["mint"] not in self.traded)

    async def decide(self, launch, rule, virtual=False):
        c = self.cfg
        if not self._still_ok(launch, rule, virtual):
            return
        start = launch["start"]
        if rule.age >= strategy.LATE_AGE and launch["mint"] not in self.tracks:
            self.coin_status(launch, "nicht lange genug überlebt", "skip")
            return
        # Schnell: Kurs aus dem Handelsstrom (kein RPC-Umweg); Kurs- und Dev-Abfrage, falls nötig, GLEICHZEITIG
        now = start if rule.age == 0 else self.stream_curve(launch)
        f = self.flow_of(launch["mint"])
        need_dev = (not (f and f["dev_sold"]) and rule.dev and rule.age > 0 and launch["dev_tokens"] > 0
                    and bool(launch["dev"]))
        jobs = []
        if now is None:
            jobs.append(self.rpc.curves([launch["curve"]]))
        if need_dev:
            jobs.append(self.rpc.token_balance(launch["dev"], launch["mint"]))
        res = await asyncio.gather(*jobs) if jobs else []
        if now is None:
            now = res.pop(0).get(launch["curve"])
        f = self.flow_of(launch["mint"])
        dev_ok = not (f and f["dev_sold"])
        if dev_ok and need_dev:
            dev_ok = res.pop(0) >= launch["dev_tokens"] * 0.5
        why = strategy.entry(rule, start.mc, now.mc if now else None, now.complete if now else False,
                             dev_ok, self.mid_mc(launch["mint"], rule.age / 2) if rule.trend else None, f)
        if why is None and c.REQUIRE_SOCIALS and not await fetch_socials(self.s, launch["uri"]):
            why = "keine Socials"
        if why:
            self.stats["rejected"] += 1
            self.coin_status(launch, why, "skip")
            log.info("✗ %s: %s", launch["symbol"], why)
            return
        await self.buy(launch, now, rule, virtual)

    async def buy(self, launch, curve, rule, virtual=False):
        delay = self.paper_delay(virtual)
        if delay > 0:
            await asyncio.sleep(delay)
            cv = await self.fresh_curve(launch)
            if cv is None or cv.complete:
                self.coin_status(launch, "Kurs nach Verzögerung nicht lesbar", "skip")
                return
            curve = cv
        async with self.lock:                      # verhindert, dass parallel MAX_OPEN überschritten wird
            if not self._still_ok(launch, rule, virtual):
                return
            self.traded.add(launch["mint"])
            for k in (norm(launch["symbol"]), norm(launch["name"])):
                if k:
                    self.bought_names[k] = time.time()
            (self.probe_times if virtual else self.buy_times).append(time.time())
            trader = self.virtual if virtual else self.trader
            try:
                tokens, cost, sig = await trader.buy(launch["mint"], self.cfg.BUY_SOL, curve)
            except Exception as e:  # noqa: BLE001
                self.event(f"⚠️ Kauf {launch['symbol']} fehlgeschlagen: {e}", notify=True)
                self.coin_status(launch, "Kauf fehlgeschlagen", "skip")
                return
            self.positions[launch["mint"]] = Position(launch, tokens, cost, sig, rule, curve.mc, virtual)
        if virtual:
            self.coin_status(launch, "Probe-Kauf", "probe")
            self.event(f"🧪 Probe-Kauf {launch['symbol']} (virtuell) · MC {curve.mc:.0f} SOL")
            return
        self.coin_status(launch, "gekauft", "buy")
        tag = "📄" if not self.trader.live else "💰"
        if self.cfg.SNIPE_ALL:
            tag += " ⚡ Sofort ·"
        elif self.rule() is None:
            tag = "📄 Papier-Jagd ·"
        self.event(f"{tag} KAUF {launch['symbol']} für {cost:.4f} SOL · MC {curve.mc:.0f} SOL\n"
                   f"https://pump.fun/coin/{launch['mint']}", notify=self.loud())
        self.save()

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
        c_ = self.cfg
        items = [(m, tr) for m, tr in self.tracks.items()
                 if not tr.get("late") or now - tr.get("ls", 0) >= c_.LATE_EVERY]
        if not items:
            return
        curves = await self.rpc.curves([tr["launch"]["curve"] for _m, tr in items])
        dev_jobs = []
        for mint, tr in items:
            la = tr["launch"]
            t = now - la["t0"]
            cv = curves.get(la["curve"])
            if cv is not None:
                tr["s"].append((round(t, 1), round(cv.mc, 3), cv.complete))
                tr["ls"] = now
            f_now = self.flow_of(mint)
            c = self.coin_ix.get(mint)
            if c is not None and cv is not None:
                c["mc"] = round(cv.mc, 1)
                c["rise"] = round((cv.mc / la["start"].mc - 1) * 100, 1) if la["start"].mc else 0.0
                if f_now:
                    c["buyers"], c["smart"] = f_now["buyers"], f_now["smart"]
            # Dev-Bestand per RPC nur prüfen, wenn der Handelsstrom den Coin nicht abdeckt
            # (sonst sieht der Bot einen Dev-Verkauf direkt im Strom – spart viele RPC-Aufrufe)
            while tr["dev_next"] < len(learn.AGES) and learn.AGES[tr["dev_next"]] <= t:
                age = learn.AGES[tr["dev_next"]]
                tr["dev_next"] += 1
                if not f_now and la["dev_tokens"] > 0 and la["dev"] and not any(tr["dev"].values()):
                    dev_jobs.append((tr, age))
            done = cv is not None and cv.complete
            if t >= c_.TRACK_SECONDS and not done and not tr.get("late") and t < c_.LATE_SECONDS \
                    and cv is not None and cv.mc >= strategy.LATE_MIN_MC:
                tr["late"] = True                  # überlebt → weiter aufzeichnen für späte Einstiege
                if c and c.get("kind") == "rec":
                    c["status"] = "überlebt – weiter beobachtet"
            if (t >= c_.TRACK_SECONDS and not tr.get("late")) or t >= c_.LATE_SECONDS or done:
                if f_now and tr["s"]:
                    self.wallets.learn(tr["flow"], tr["s"][-1][1], now)
                self.tracks.pop(mint, None)
                if len(tr["s"]) >= 5:
                    rec = {"t0": la["t0"], "start": la["start"].mc, "s": tr["s"],
                           "dev": tr["dev"], "f": tr["f"], "sym": la["symbol"]}
                    if tr["flow"].path:
                        rec["tp"] = learn.pack_path(tr["flow"].path)
                    self.recordings.append(rec)
                if c and c.get("kind") == "rec":
                    c["status"], c["kind"] = "aufgezeichnet", "done"

        async def dev_check(tr, age):
            la = tr["launch"]
            try:
                held = await self.rpc.token_balance(la["dev"], la["mint"])
                tr["dev"][str(age)] = held < la["dev_tokens"] * 0.5
            except Exception:  # noqa: BLE001
                pass
        if dev_jobs:
            await asyncio.gather(*(dev_check(tr, a) for tr, a in dev_jobs))

    def refresh_wallet_info(self):
        self.wallet_info = {"smart": self.wallets.smart_count(), "known": len(self.wallets),
                            "coins": self.wallets.coins, "top": self.wallets.top(8)}

    async def learn_now(self):
        c = self.cfg
        before = self.rule_state()
        self.tuning = True
        try:
            now = time.time()
            banned = [k for k, v in self.banned.items() if v > now]
            rep = await asyncio.to_thread(learn.optimize, list(self.recordings), self.cost(), c.MIN_RECORDINGS, banned,
                                          lat=self.lat())
        finally:
            self.tuning = False
        self.report = rep
        rule, mode = self.rule_state()
        changed = (rule.key() if rule else None) != (before[0].key() if before[0] else None)
        if rep.get("proven"):
            extra = ("\n🧪 Jetzt Probezeit: " f"{c.PROBE_TRADES} virtuelle Trades, erst dann wird gekauft."
                     if mode == "probe" else "")
            self.event(f"🧠 Bewährte Regel ({rep['recs']} Coins, {rep['tested']:,} Regeln getestet):\n{rep['text']}\n"
                       f"Test an neuen Coins: Ø {rep['test']['avg']:+.1f} % pro Trade ± {rep['test']['se']:.1f}, "
                       f"{rep['test']['win']} % Gewinner ({rep['test']['n']} Trades)".replace(",", ".") + extra,
                       notify=changed)
        elif rep["recs"] >= c.MIN_RECORDINGS:
            self.event(f"🧠 Gelernt an {rep['recs']} Coins – keine bewährte Regel ({rep.get('why')}). "
                       f"Kein Kauf = kein Verlust.", notify=changed and before[0] is not None)
        self.save()
        return rep

    async def tuner(self):
        last = 0.0
        while not self.stop.is_set():
            await asyncio.sleep(20)
            c = self.cfg
            if not c.AUTO_TUNE or c.SNIPE_ALL or len(self.recordings) < c.MIN_RECORDINGS \
                    or time.time() - last < c.TUNE_EVERY_MIN * 60:
                continue
            last = time.time()
            try:
                await self.learn_now()
            except Exception as e:  # noqa: BLE001
                log.exception("Lernen fehlgeschlagen: %s", e)

    def ban(self, entry_key, rule_key, why):
        self.banned[entry_key] = time.time() + self.cfg.BAN_HOURS * 3600
        self.confirmed.pop(rule_key, None)
        self.probe_results.pop(rule_key, None)
        self.event(f"🛑 {why} – dieser Einstieg ist für {self.cfg.BAN_HOURS:g} Std. gesperrt. "
                   f"Der Bot sucht eine andere Regel.", notify=True)

    def guard(self, key, ekey, pnl_frac):
        """Notbremse: Regel verliert im echten (Papier-)Handel → ganzen Einstieg sperren (nur einmal)."""
        res = self.rule_results.setdefault(key, [])
        res.append(round(pnl_frac, 4))
        del res[:-30]
        if self.banned.get(ekey, 0) > time.time():
            return
        n = self.cfg.GUARD_TRADES
        if len(res) >= n and sum(res[-n:]) < 0:
            self.ban(ekey, key, f"Notbremse: {sum(res[-n:]) / n * 100:+.1f} % pro Trade in den letzten {n} Trades")

    def probe_done(self, key, ekey, pnl_frac):
        """Probezeit auswerten: bestanden → ab jetzt echt kaufen; durchgefallen → sperren."""
        if key in self.confirmed or self.banned.get(ekey, 0) > time.time():
            return
        res = self.probe_results.setdefault(key, [])
        res.append(round(pnl_frac, 4))
        need = max(self.cfg.PROBE_TRADES, 1)
        if len(res) < need:
            return
        avg = sum(res[-need:]) / need * 100
        wins = sum(1 for x in res[-need:] if x > 0)
        if avg > 0:
            self.confirmed[key] = time.time()
            self.probe_results.pop(key, None)
            self.event(f"✅ Probezeit bestanden: Ø {avg:+.1f} % pro Trade, {wins}/{need} Gewinner. "
                       f"Der Bot kauft ab jetzt mit dieser Regel ({'ECHTES Geld' if self.trader.live else 'Papier'}).",
                       notify=True)
        else:
            self.ban(ekey, key, f"Probezeit nicht bestanden: Ø {avg:+.1f} % pro Trade, {wins}/{need} Gewinner")

    # ------------------------------------------------------------ Ausstieg
    def check_position(self, p, cv):
        if cv.complete:
            why = "Coin auf PumpSwap migriert"
        else:
            p.mc = cv.mc
            p.value = max(cv.sol_for(p.tokens) * (1 - self.cfg.FEE_PCT / 100) - self.cfg.PRIORITY_FEE_SOL, 0)
            p.pnl = (p.value / p.cost - 1) * 100 if p.cost else 0
            why = p.exit.check(p.pnl, time.time() - p.opened)
        if why:
            p.selling = True                       # sofort markieren, damit kein zweiter Verkauf startet
            self._spawn(self.sell(p, cv, why))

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
            if cv is not None and not p.selling:
                self.check_position(p, cv)

    async def sell(self, p, curve, why):
        p.selling = True
        trader = self.virtual if p.virtual else self.trader
        try:
            delay = self.paper_delay(p.virtual)
            if delay > 0 and why != "manuell":
                await asyncio.sleep(delay)
                curve = await self.fresh_curve(p.curve_key) or curve
            if curve is None and p.virtual:
                raise RuntimeError("Kurs nicht lesbar")
            sol, _sig = await trader.sell(p.mint, p.tokens, curve)
        except Exception as e:  # noqa: BLE001
            p.sell_fails += 1
            p.selling = False
            self.event(f"⚠️ Verkauf {p.symbol} fehlgeschlagen ({p.sell_fails}×): {e}",
                       notify=p.sell_fails == 1 and not p.virtual)
            return
        self.positions.pop(p.mint, None)
        pnl = sol - p.cost
        pct = pnl / p.cost * 100 if p.cost else 0.0
        entry = {"t": time.time(), "symbol": p.symbol, "mint": p.mint, "cost": round(p.cost, 4),
                 "out": round(sol, 4), "pnl": round(pnl, 4), "pct": round(pct, 1), "why": why,
                 "held": int(time.time() - p.opened)}
        if p.virtual:
            self.probe_history.appendleft(entry)
            self.probe_stats["trades"] += 1
            self.probe_stats["wins"] += pnl > 0
            self.probe_stats["pct"] = round(self.probe_stats["pct"] + pct, 2)
            n = len(self.probe_results.get(p.rule_key, [])) + 1
            self.event(f"🧪 Probe {p.symbol}: {why} · {pct:+.1f} % "
                       f"(Probe-Trade {min(n, self.cfg.PROBE_TRADES)}/{self.cfg.PROBE_TRADES})", notify=True)
            self.probe_done(p.rule_key, p.entry_key, pnl / p.cost if p.cost else 0)
            self.save()
            return
        self.stats["trades"] += 1
        self.stats["wins"] += pnl > 0
        self.stats["pnl"] = round(self.stats["pnl"] + pnl, 6)
        self.roll_day()
        self.day_pnl += pnl
        self.day_n["trades"] += 1
        self.day_n["wins"] += pnl > 0
        self.history.appendleft(entry)
        self.event(f"{'✅' if pnl > 0 else '❌'} VERKAUF {p.symbol}: {why} · "
                   f"{pnl:+.4f} SOL ({pct:+.1f} %)", notify=self.loud())
        if self.cfg.AUTO_TUNE and not self.cfg.SNIPE_ALL:
            self.guard(p.rule_key, p.entry_key, pnl / p.cost if p.cost else 0)
        self.save()

    async def sell_now(self, mint):
        p = self.positions.get(mint)
        if not p or p.selling:
            return False
        cv = (await self.rpc.curves([p.curve_key])).get(p.curve_key)
        if cv is None and (p.virtual or not self.trader.live):
            return False
        await self.sell(p, cv, "manuell")
        return True

    def change_setting(self, name, value):
        val = set_value(self.cfg, name, value)
        self.settings[name] = val
        self.event(f"⚙️ {EDITABLE[name][1]} = {val}")
        self.save()
        return val

    def set_paused(self, on):
        self.paused = bool(on)
        self.event("⏸ pausiert – keine neuen Käufe" if on else "▶️ läuft wieder")
        self.save()

    def reset_paper(self):
        if self.trader.live:
            raise RuntimeError("nur im Papier-Modus")
        self.trader.balance = self.cfg.PAPER_START_SOL
        self.stats.update(trades=0, wins=0, pnl=0.0)
        self.history.clear()
        self.day_pnl, self.day_n = 0.0, {"trades": 0, "wins": 0}
        self.rule_results.clear()
        self.event(f"Papier-Konto auf {self.cfg.PAPER_START_SOL:g} SOL zurückgesetzt")
        self.save()

    # ------------------------------------------------------------ Telegram
    def status_text(self):
        v = self.view()
        L = v["learn"]
        st = v["stats"]
        lines = [f"🎯 Meme Sniper ({'LIVE' if v['mode'] == 'live' else 'Papier'})",
                 f"Guthaben: {v['balance']:.4f} SOL · Gewinn gesamt: {st['pnl']:+.4f} SOL",
                 f"Trades: {st['trades']} · Trefferquote: {v['winrate']} % · heute {v['day_pnl']:+.4f} SOL",
                 f"Coins: {st['seen']} gesehen, {L['recs']} aufgezeichnet · Smart-Money: {L['smart']}",
                 f"Offen: {sum(1 for p in v['positions'] if not p['virtual'])}"]
        sp = v["speed"]
        if sp["ready"]:
            lines.append(f"⚡ Tempo: Erkennung {sp['detect']:.1f} s + Ausführung {sp['exec']:.1f} s "
                         f"→ rechnet mit {sp['used']:.1f} s")
        if v["blocked"] is not None:
            lines.append(f"⏸ Kauft nicht: {v['blocked']}")
        elif L["mode"] == "probe":
            pr = L["probe"]
            lines.append(f"🧪 Probezeit: {pr['n']}/{pr['need']} virtuelle Trades (Ø {pr['avg']:+.1f} %)")
        elif L["mode"] == "hunt":
            lines.append(f"📄 Papier-Jagd (Regel noch unbewiesen, nur Spielgeld): {L['rule']}")
        else:
            lines.append(f"✅ Aktive Regel: {L['rule']}")
        return "\n".join(lines)

    def trades_text(self):
        rows = list(self.history)[:6]
        if not rows:
            pr = list(self.probe_history)[:6]
            if not pr:
                return "Noch keine Trades. Der Bot kauft erst, wenn eine Regel sich bewährt hat."
            return "🧪 Letzte Probe-Trades (virtuell):\n" + "\n".join(
                f"{'✅' if h['pnl'] > 0 else '❌'} {h['symbol']}: {h['pct']:+.1f} % · {h['why']}" for h in pr)
        return "Letzte Trades:\n" + "\n".join(
            f"{'✅' if h['pnl'] > 0 else '❌'} {h['symbol']}: {h['pnl']:+.4f} SOL ({h['pct']:+.1f} %) · {h['why']}"
            for h in rows)

    def rule_text(self):
        rep = self.report or {}
        rule, mode = self.rule_state()
        if rule is not None:
            head = {"probe": "🧪 Probezeit läuft", "hunt": "📄 Papier-Jagd (noch unbewiesen, nur Spielgeld)"}.get(
                mode, "✅ Aktive Regel")
            return f"{head}:\n{rule.text()}"
        n = len(self.recordings)
        if n < self.cfg.MIN_RECORDINGS:
            return f"🧠 Sammle noch Daten: {n}/{self.cfg.MIN_RECORDINGS} Coins."
        return f"🧠 {n} Coins gelernt – noch keine sichere Regel ({rep.get('why') or 'noch keine Auswertung'})."

    async def handle_command(self, text):
        cmd = text.split()[0].split("@")[0].lstrip("/").lower() if text else ""
        if cmd in ("start", "status"):
            return self.status_text()
        if cmd == "trades":
            return self.trades_text()
        if cmd in ("regel", "lernen"):
            return self.rule_text()
        if cmd == "pause":
            self.set_paused(True)
            return "⏸ Pausiert – der Bot kauft nichts Neues. Offene Trades werden normal verkauft. /weiter startet wieder."
        if cmd in ("weiter", "resume", "start_bot"):
            self.set_paused(False)
            return "▶️ Läuft wieder."
        return "Befehle:\n" + "\n".join(f"/{c} – {d}" for c, d in TG_COMMANDS)

    async def telegram_loop(self):
        """Erkennt den Chat beim ersten /start automatisch und beantwortet Befehle."""
        token = self.cfg.TELEGRAM_TOKEN
        if not token:
            return
        try:
            await self.tg_api("setMyCommands", {"commands": [{"command": c, "description": d}
                                                              for c, d in TG_COMMANDS]})
        except Exception:  # noqa: BLE001
            pass
        if self.tg_chat:
            await self.telegram(f"🔄 Bot gestartet · {self.restored} Coins aus dem Speicher geladen. /status")
        url, offset = f"https://api.telegram.org/bot{token}/getUpdates", 0
        while not self.stop.is_set():
            try:
                async with self.s.get(url, params={"timeout": 25, "offset": offset},
                                      timeout=aiohttp.ClientTimeout(total=35)) as r:
                    d = await r.json(content_type=None)
                if not d.get("ok", True):
                    self.tg_ok = False
                    if d.get("error_code") == 409:
                        # Zweiter Bot mit demselben Token (z. B. alter Server) oder ein Webhook ist aktiv
                        if not self.tg_conflict:
                            log.warning("Telegram: ein ANDERER Bot nutzt denselben Token – alten Server stoppen")
                            self.event("⚠️ Telegram: ein zweiter Bot nutzt denselben Token. Alten Server stoppen.")
                        self.tg_conflict = True
                        if "webhook" in str(d.get("description", "")).lower():
                            with contextlib.suppress(Exception):
                                await self.tg_api("deleteWebhook", {})
                        await asyncio.sleep(30)
                        continue
                    log.warning("Telegram: %s", str(d)[:150])
                    await asyncio.sleep(60)
                    continue
                if self.tg_conflict:
                    log.info("Telegram: Konflikt gelöst")
                self.tg_ok, self.tg_conflict = True, False
                for u in d.get("result") or []:
                    offset = u["update_id"] + 1
                    m = u.get("message") or {}
                    chat, text = str((m.get("chat") or {}).get("id", "")), (m.get("text") or "").strip()
                    if not chat:
                        continue
                    if not self.tg_chat:
                        self.tg_chat = chat
                        log.info("Telegram verbunden (Chat %s)", chat)
                        self.save()
                        await self.telegram("✅ Verbunden! Du bekommst ab jetzt jeden Kauf, Verkauf und neue Regeln "
                                            "hierher.\n\n" + await self.handle_command("/hilfe"))
                        continue
                    if chat != self.tg_chat or not text.startswith("/"):
                        continue
                    await self.telegram(await self.handle_command(text))
            except Exception as e:  # noqa: BLE001
                log.warning("Telegram: %s", e)
                await asyncio.sleep(10)

    # ------------------------------------------------------------ Laufzeit
    async def new_launch(self, launch):
        """Neuer Coin von PumpPortal ODER direkt aus der Blockchain – der schnellere gewinnt, der zweite wird
        ignoriert."""
        mint = launch["mint"]
        if mint in self.launch_seen:
            return
        now = time.time()
        self.launch_seen[mint] = now
        if len(self.launch_seen) > 4000:
            self.launch_seen = {m: t for m, t in self.launch_seen.items() if now - t < 600}
        src = launch.pop("src", "portal")
        self.first[src] = self.first.get(src, 0) + 1
        ts = launch.pop("ts", None)
        if ts:
            self.speed.add_detect(now, ts)
        self.feed_ok = True
        await self.on_launch(launch)

    async def feed(self):
        if self.portal:
            await self.portal.run(self.new_launch, self.stream_wanted, self.on_trade, self.stop)

    async def launch_feed(self):
        if self.launch_stream:
            await self.launch_stream.run(self.new_launch, self.stop)

    async def trade_stream(self):
        if self.rpc_stream:
            await self.rpc_stream.run(self.stream_wanted, self.on_trade, self.stop)

    async def speed_loop(self):
        """Antwortzeiten messen – und dabei die Verbindungen zu RPC und PumpPortal warm halten,
        damit ein Kauf keinen neuen Verbindungsaufbau (TLS) abwarten muss."""
        while not self.stop.is_set():
            try:
                t = Timer()
                await self.rpc.call("getSlot", [{"commitment": "processed"}], retries=0)
                self.speed.add_rpc(t())
            except Exception:  # noqa: BLE001
                pass
            try:
                t = Timer()
                async with self.s.head(PP_PING_URL, timeout=aiohttp.ClientTimeout(total=5)) as r:
                    await r.read()
                self.speed.add_pp(t())
            except Exception:  # noqa: BLE001
                pass
            await asyncio.sleep(SPEED_EVERY)

    async def housekeeping(self):
        last_ping = last_full = time.time()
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
            self.refresh_wallet_info()
            if time.time() - last_full > 600 and not self.cfg.SNIPE_ALL:   # Sofort-Sniper lernt nichts Neues
                last_full = time.time()
                self.save(full=True)
            src = ", ".join(f"{n} {'an' if ok else 'aus'} {ev}" for n, ok, ev in self.stream.sources()) \
                if hasattr(self.stream, "sources") else "-"
            log.info("Status: %s Coins gesehen, %s in Aufzeichnung (%s mit Handelsdaten), %s aufgezeichnet, "
                     "%s offen, %s Trades, PnL %+.4f SOL, Smart-Money %s/%s, RPC %s, Handelsstrom: %s",
                     self.stats["seen"], len(self.tracks), sum(1 for m in self.tracks if self.flow_of(m)),
                     len(self.recordings), len(self.positions), self.stats["trades"], self.stats["pnl"],
                     self.wallet_info["smart"], self.wallet_info["known"], self.rpc.calls, src)

    def view(self):
        self.roll_day()
        st = self.stats
        rule, mode = self.rule_state()
        rep = self.report or {}
        src = rep.get("hunt") if mode == "hunt" and rep.get("hunt") else rep       # Zahlen der Regel, die gerade handelt
        hist = list(self.history)
        base = st["pnl"] - sum(h["pnl"] for h in hist)
        equity, run = [], base
        if hist:
            equity.append([hist[-1]["t"] - 60, round(base, 5), "", 0])
        for h in reversed(hist):
            run += h["pnl"]
            equity.append([h["t"], round(run, 5), h["symbol"], h["pnl"]])
        now = time.time()
        key = rule.key() if rule else None
        live_res = self.rule_results.get(key, []) if key else []
        probe_res = self.probe_results.get(key, []) if key else []
        stream = self.stream
        flowing = sum(1 for m in self.tracks if self.flow_of(m)) if stream else 0
        ps = self.probe_stats
        return {"mode": "live" if self.trader.live else "paper", "paused": self.paused, "feed": self.feed_ok,
                "stream": bool(stream and stream.ok), "stream_trades": stream.events if stream else 0,
                "balance": round(self.trader.balance, 4), "start": self.cfg.PAPER_START_SOL,
                "buy_sol": self.cfg.BUY_SOL, "uptime": int(now - self.started), "stats": st,
                "winrate": round(st["wins"] / st["trades"] * 100) if st["trades"] else 0,
                "day_pnl": round(self.day_pnl, 4), "today": dict(self.day_n), "blocked": self.why_not_buy(), "equity": equity,
                "learn": {"auto": self.cfg.AUTO_TUNE, "recs": len(self.recordings), "need": self.cfg.MIN_RECORDINGS,
                          "max": self.cfg.MAX_RECORDINGS, "tracking": len(self.tracks), "flowing": flowing,
                          "tuning": self.tuning, "mode": mode,
                          "rule": rule.text() if rule else None, "last": rep.get("t"),
                          "proven": mode in ("live", "probe") and self.cfg.AUTO_TUNE, "text": rep.get("text"),
                          "why": rep.get("why"), "train": src.get("train"), "test": src.get("test"),
                          "top": rep.get("top", []), "tested": learn.N_RULES, "secs": rep.get("secs"),
                          "candidates": rep.get("candidates", 0),
                          "live": {"n": len(live_res), "avg": round(sum(live_res) / len(live_res) * 100, 1)
                                   if live_res else 0.0},
                          "probe": {"n": len(probe_res), "need": self.cfg.PROBE_TRADES,
                                    "avg": round(sum(probe_res) / len(probe_res) * 100, 1) if probe_res else 0.0,
                                    "wins": sum(1 for x in probe_res if x > 0)},
                          "banned": sum(1 for v in self.banned.values() if v > now),
                          "smart": self.wallet_info["smart"], "wallets": self.wallet_info["known"],
                          "top_wallets": self.wallet_info["top"]},
                "probe_stats": {"trades": ps["trades"], "wins": ps["wins"],
                                "avg": round(ps["pct"] / ps["trades"], 1) if ps["trades"] else 0.0},
                "positions": [p.view() for p in self.positions.values()], "history": hist[:100],
                "probe_history": list(self.probe_history)[:50],
                "coins": list(self.coins)[:40], "events": list(self.events)[:60],
                "store": {"name": self.store.name, "durable": self.store.durable,
                          "last": self.last_save or None},
                "telegram": {"token": bool(self.cfg.TELEGRAM_TOKEN), "chat": bool(self.tg_chat), "ok": self.tg_ok,
                             "conflict": self.tg_conflict},
                "launch_src": {"on": bool(self.launch_stream and self.launch_stream.ok), **self.first},
                "snipe": {"on": self.cfg.SNIPE_ALL, "tp": self.cfg.SNIPE_TP, "sl": self.cfg.SNIPE_SL,
                          "hold": self.cfg.SNIPE_HOLD, "trail": self.cfg.SNIPE_TRAIL},
                "rpc_calls": self.rpc.calls, "speed": self.speed.view(self.cfg.LATENCY_S, self.cfg.LATENCY_AUTO)}

    def settings_view(self):
        return [{"name": k, "group": g, "label": lab, "help": h, "value": getattr(self.cfg, k),
                 "type": type(getattr(self.cfg, k)).__name__} for k, (g, lab, h) in EDITABLE.items()]


# ================================================================ App
STATIC = {"/manifest.webmanifest": ("manifest.webmanifest", "application/manifest+json"),
          "/icon.svg": ("static/icon.svg", "image/svg+xml"),
          "/icon-192.png": ("static/icon-192.png", "image/png"),
          "/icon-512.png": ("static/icon-512.png", "image/png"),
          "/apple-touch-icon.png": ("static/icon-192.png", "image/png")}
COOKIE = "sniper_login"
COOKIE_AGE = 400 * 24 * 3600          # Browser erlauben höchstens 400 Tage


def login_token(pw):
    return hmac.new(pw.encode(), b"meme-sniper-login-v1", hashlib.sha256).hexdigest()[:40]


def make_app(bot: Sniper):
    pw = bot.cfg.APP_PASSWORD
    token = login_token(pw) if pw else ""
    public = {"/", "/health", "/api/login", *STATIC}
    fails = {}                            # IP -> [Fehlversuche, seit]

    def authed(request):
        if not pw:
            return True
        if hmac.compare_digest(request.cookies.get(COOKIE, ""), token):
            return True
        if hmac.compare_digest(request.headers.get("X-Token", ""), token):
            return True
        h = request.headers.get("Authorization", "")
        if h.startswith("Basic "):
            try:
                return hmac.compare_digest(base64.b64decode(h[6:]).decode().split(":", 1)[1], pw)
            except Exception:  # noqa: BLE001
                return False
        return False

    @web.middleware
    async def auth(request, handler):
        if request.path not in public and not authed(request):
            return web.json_response({"ok": False, "error": "login"}, status=401)
        return await handler(request)

    def set_cookie(request, resp, value, age):
        secure = request.secure or request.headers.get("X-Forwarded-Proto", "") == "https"
        resp.set_cookie(COOKIE, value, max_age=age, httponly=True, samesite="Lax", secure=secure, path="/")

    async def login(r):
        ip = r.headers.get("X-Forwarded-For", r.remote or "").split(",")[0].strip()
        f = fails.get(ip)
        if f and time.time() - f[1] > 600:
            fails.pop(ip, None)
            f = None
        if f and f[0] >= 10:
            return web.json_response({"ok": False, "error": "Zu viele Versuche – warte 10 Minuten"}, status=429)
        try:
            d = await r.json()
        except ValueError:
            d = {}
        if not pw:
            return web.json_response({"ok": True, "token": ""})
        if not hmac.compare_digest(str(d.get("password", "")), pw):
            fails.setdefault(ip, [0, time.time()])[0] += 1
            await asyncio.sleep(1)
            return web.json_response({"ok": False, "error": "Falsches Passwort"}, status=403)
        fails.pop(ip, None)
        resp = web.json_response({"ok": True, "token": token})
        set_cookie(r, resp, token, COOKIE_AGE)
        return resp

    async def logout(r):
        resp = web.json_response({"ok": True})
        set_cookie(r, resp, "", 0)
        return resp

    async def page(_r):
        return web.FileResponse(os.path.join(HERE, "app.html"), headers={"Cache-Control": "no-cache"})

    def static(path, ctype):
        async def h(_r):
            return web.FileResponse(os.path.join(HERE, path), headers={"Content-Type": ctype,
                                                                       "Cache-Control": "max-age=86400"})
        return h

    async def health(_r):
        return web.json_response({"ok": True})

    async def state(_r):
        return web.json_response(bot.view())

    async def pause(_r):
        bot.set_paused(True)
        return web.json_response({"ok": True})

    async def resume(_r):
        bot.set_paused(False)
        return web.json_response({"ok": True})

    async def sell(r):
        return web.json_response({"ok": await bot.sell_now(r.match_info["mint"])})

    async def get_settings(_r):
        return web.json_response(bot.settings_view())

    async def post_settings(r):
        try:
            d = await r.json()
            val = bot.change_setting(str(d.get("name", "")), d.get("value"))
        except (KeyError, ValueError, TypeError) as e:
            return web.json_response({"ok": False, "error": str(e).strip("'\"")}, status=400)
        return web.json_response({"ok": True, "value": val})

    async def reset(_r):
        try:
            bot.reset_paper()
        except RuntimeError as e:
            return web.json_response({"ok": False, "error": str(e)}, status=400)
        return web.json_response({"ok": True})

    async def learn_now(_r):
        if bot.tuning:
            return web.json_response({"ok": False, "error": "lernt gerade"}, status=409)
        if len(bot.recordings) < bot.cfg.MIN_RECORDINGS:
            return web.json_response({"ok": False, "error": "noch zu wenige Coins"}, status=400)
        bot._spawn(bot.learn_now())
        return web.json_response({"ok": True})

    async def export(_r):
        """Umzug auf einen anderen Server: alles Gelernte als Paket (nur angemeldet)."""
        await bot.flush()
        out = {}
        for k in STORE_KEYS:
            raw = await bot.store.get(k)
            if raw:
                out[k] = base64.b64encode(raw).decode()
        return web.json_response(out)

    async def tg_test(_r):
        if not (bot.cfg.TELEGRAM_TOKEN and bot.tg_chat):
            return web.json_response({"ok": False, "error": "Telegram noch nicht verbunden – schick deinem Bot /start"},
                                     status=400)
        await bot.telegram("🔔 Test aus der App – Telegram funktioniert.")
        return web.json_response({"ok": True})

    app = web.Application(middlewares=[auth])
    app.add_routes([web.get("/", page), web.get("/health", health), web.get("/api/state", state),
                    web.post("/api/login", login), web.post("/api/logout", logout),
                    web.post("/api/pause", pause), web.post("/api/resume", resume),
                    web.post("/api/sell/{mint}", sell), web.get("/api/settings", get_settings),
                    web.post("/api/settings", post_settings), web.post("/api/reset", reset),
                    web.post("/api/learn", learn_now), web.post("/api/telegram/test", tg_test),
                    web.get("/api/export", export)]
                   + [web.get(k, static(*v)) for k, v in STATIC.items()])
    return app


STORE_KEYS = ("state", "recordings", "wallets")


async def migrate(session, cfg, store):
    """Neuer Server: Aufzeichnungen, Wallets, Einstellungen und Telegram-Chat vom alten Bot übernehmen."""
    url = cfg.MIGRATE_FROM.rstrip("/") + "/api/export"
    headers = {"X-Token": login_token(cfg.APP_PASSWORD)} if cfg.APP_PASSWORD else {}
    for attempt in range(5):
        try:
            async with session.get(url, headers=headers, timeout=aiohttp.ClientTimeout(total=180)) as r:
                if r.status == 401:
                    log.warning("Umzug: altes Passwort passt nicht – starte ohne alte Daten")
                    return
                r.raise_for_status()
                data = await r.json()
            for k in STORE_KEYS:
                if data.get(k):
                    await store.set(k, base64.b64decode(data[k]))
            log.info("Umzug: alle Daten von %s übernommen", cfg.MIGRATE_FROM)
            return
        except Exception as e:  # noqa: BLE001
            log.warning("Umzug: Versuch %d fehlgeschlagen (%s)", attempt + 1, e)
            await asyncio.sleep(20)       # Render-Gratis schläft evtl. → aufwecken lassen


async def main():
    cfg = load_config()
    connector = aiohttp.TCPConnector(keepalive_timeout=75, ttl_dns_cache=600, limit=100)
    async with aiohttp.ClientSession(connector=connector) as session:
        rpc = Rpc(session, cfg.rpc)
        if cfg.live:
            trader = LiveTrader(cfg, session, rpc)
            await trader.refresh_balance()
            log.warning("LIVE-MODUS – Wallet %s, Guthaben %.4f SOL", trader.pubkey, trader.balance)
        else:
            trader = PaperTrader(cfg, cfg.PAPER_START_SOL)
            log.info("Papier-Modus (Spielgeld) – Startguthaben %.2f SOL", cfg.PAPER_START_SOL)
        store = await open_store(cfg.REDIS_URL or os.getenv("REDIS_URL", ""), HERE)
        portal, rpc_stream = PortalFeed(session), TradeStream(session, cfg.wss)
        bot = Sniper(cfg, session, rpc, trader, MultiStream(portal, rpc_stream), portal, rpc_stream, store)
        bot.launch_stream = LaunchStream(session, cfg.wss)
        bot.speed.lightning = bool(cfg.PUMPPORTAL_API_KEY.strip())
        if cfg.MIGRATE_FROM and not await store.get("state"):
            await migrate(session, cfg, store)
        await bot.restore()

        runner = web.AppRunner(make_app(bot))
        await runner.setup()
        port = int(os.getenv("PORT", cfg.PORT))
        await web.TCPSite(runner, "0.0.0.0", port).start()
        log.info("App: http://localhost:%s", port)

        loop = asyncio.get_running_loop()
        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                loop.add_signal_handler(sig, bot.stop.set)
            except NotImplementedError:   # Windows
                pass
        tasks = [asyncio.ensure_future(x) for x in (bot.feed(), bot.trade_stream(), bot.monitor(), bot.recorder(),
                                                     bot.tuner(), bot.housekeeping(), bot.telegram_loop(),
                                                     bot.speed_loop(), bot.launch_feed())]
        await bot.stop.wait()
        log.info("Beende … speichere alles (offene Trades bleiben in der Wallet, falls live)")
        try:
            await asyncio.wait_for(bot.flush(), 25)
        except Exception as e:  # noqa: BLE001
            log.warning("Speichern beim Beenden: %s", e)
        for t in tasks:
            t.cancel()
        await runner.cleanup()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
