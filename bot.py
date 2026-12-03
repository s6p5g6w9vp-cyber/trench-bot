"""Trench Brain – Meme-Coin-Bot für pump.fun.

Jeder Coin wird live analysiert (jeder Kauf/Verkauf, Holder, Dev, Bundles, Socials, Gewinner-Wallets);
das Brain lernt aus den Ergebnissen, welche Merkmale wirklich zu Gewinnen führen.


Ablauf:
  1. Jeder neue Launch wird bis zu 15 Min. verfolgt (Bonding Curve direkt von der Blockchain).
  2. Das Labor testet regelmäßig 240 Strategien an diesen Aufzeichnungen (Walk-Forward).
  3. Smart Money: Wallets, die immer wieder früh in Gewinnern sind, werden live kopiert.
  4. Jede Quelle handelt auf Papier, bis sie ihren eigenen Test besteht – erst dann live.
"""
import asyncio
import base64
import gzip
import json
import logging
import os
import signal
import time
from collections import deque
from dataclasses import asdict, dataclass, field
from datetime import datetime, timedelta, timezone

import aiohttp
from aiohttp import web

import brain
import lab
import smart
import sniper
from chain import Helius, fetch_meta, pp_trade, sol_usd
from config import META, load_settings
from store import Telegram
from stream import TradeStream

try:
    from zoneinfo import ZoneInfo
    TZ = ZoneInfo("Europe/Vienna")
except Exception:  # noqa: BLE001
    TZ = timezone(timedelta(hours=1))

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("trench")
HERE = os.path.dirname(os.path.abspath(__file__))
FEED_URL = "wss://pumpportal.fun/api/data"
SOURCES = {"brain": "🧠 Brain", "lab": "🧪 Muster", "smart": "👛 Smart Money", "manual": "✋ Manuell", "copy": "📋 Copy", "snipe": "🎯 Sniper"}
AUTO = ("brain", "lab", "smart")              # müssen sich per Papier-Test beweisen
VERSION = 4
ICON_B64 = open(os.path.join(HERE, "icon.b64")).read().strip() if os.path.exists(os.path.join(HERE, "icon.b64")) else ""


def today():
    return datetime.now(TZ).strftime("%Y-%m-%d")


# ====================================================================== Daten
class Coin:
    __slots__ = ("mint", "symbol", "name", "dev", "curve", "dev_sol", "created", "samples", "peak",
                 "last_poll", "bought", "missing_since", "uri", "meta", "external",
                 "flow", "snaps", "last_stream", "score", "why", "pct", "dev_prev")

    def __init__(self, m, now):
        self.mint = m.get("mint")
        self.symbol = (m.get("symbol") or "?")[:14]
        self.name = (m.get("name") or "")[:30]
        self.dev = m.get("traderPublicKey")
        self.curve = m.get("bondingCurveKey")
        self.dev_sol = float(m.get("solAmount") or 0)
        self.created = now
        self.samples = []          # (t_abs, mc_sol, sol_in_curve)
        self.peak = 0.0
        self.last_poll = 0.0
        self.bought = False
        self.missing_since = 0.0
        self.uri = m.get("uri") or ""
        self.meta = None
        self.external = False          # per CA hinzugefügt (Alter unbekannt)
        self.flow = brain.Flow()       # jeder Kauf/Verkauf live
        try:                           # Dev-Kauf aus der Launch-Transaktion zählt als Dev-Bestand
            self.flow.hold[self.dev] = float(m.get("initialBuy") or 0)
        except (TypeError, ValueError):
            pass
        self.snaps = {}                # Alter -> Merkmale (zum Lernen)
        self.last_stream = 0.0
        self.score, self.why, self.pct = None, [], None
        self.dev_prev = {}

    def age(self, now=None):
        return (now or time.time()) - self.created

    @property
    def mc(self):
        return self.samples[-1][1] if self.samples else 0.0

    def add(self, t, mc, real):
        self.samples.append((t, mc, real))
        self.peak = max(self.peak, mc)
        if len(self.samples) > 400:
            self.samples = self.samples[-400:]

    def chg(self, seconds):
        """Kursänderung in % über die letzten `seconds` (oder seit Beginn)."""
        if len(self.samples) < 2:
            return 0.0
        t1, m1, _ = self.samples[-1]
        old = next((s for s in reversed(self.samples) if t1 - s[0] >= seconds), self.samples[0])
        return (m1 / old[1] - 1) * 100 if old[1] else 0.0

    def inflow(self, seconds=20):
        if len(self.samples) < 2:
            return 0.0
        t1, _, r1 = self.samples[-1]
        old = next((s for s in reversed(self.samples) if t1 - s[0] >= seconds), self.samples[0])
        return r1 - old[2]

    def spark(self, n=24):
        mcs = [s[1] for s in self.samples]
        if len(mcs) > n:
            step = len(mcs) / n
            mcs = [mcs[int(i * step)] for i in range(n - 1)] + [mcs[-1]]
        return [round(x, 2) for x in mcs]

    def rel(self):
        return [(round(t - self.created, 1), round(mc, 3), round(r, 4)) for t, mc, r in self.samples]


class Stats:
    def __init__(self, d=None):
        d = d or {}
        self.trades, self.wins = d.get("trades", 0), d.get("wins", 0)
        self.gw, self.gl = d.get("gw", 0.0), d.get("gl", 0.0)
        self.hist = d.get("hist", [])

    def add(self, pnl):
        self.trades += 1
        if pnl > 0:
            self.wins += 1
            self.gw += pnl
        else:
            self.gl += -pnl
        self.hist = (self.hist + [round(pnl, 5)])[-15:]

    @property
    def net(self):
        return self.gw - self.gl

    @property
    def pf(self):
        return self.gw / self.gl if self.gl > 0 else (99.0 if self.gw > 0 else 0.0)

    def passed(self, cfg):
        return self.trades >= cfg.GATE_MIN_TRADES and self.net > 0 and self.pf >= cfg.GATE_MIN_PF

    def to_dict(self):
        return {"trades": self.trades, "wins": self.wins, "gw": round(self.gw, 6), "gl": round(self.gl, 6),
                "hist": self.hist}

    def view(self):
        return {"trades": self.trades, "net": round(self.net, 5), "pf": round(min(self.pf, 99), 2),
                "win": round(100 * self.wins / self.trades) if self.trades else 0, "hist": self.hist}


@dataclass
class Trade:
    mint: str
    symbol: str
    source: str
    mode: str
    opened: float
    sol_in: float
    ex: str
    curve: str = ""
    why: str = ""
    pending: bool = True
    fill_t: float = 0.0
    exit: dict = field(default_factory=dict)
    remaining: float = 1.0
    got: float = 0.0               # geschätzte SOL zurück (nach Kosten)
    last_mc: float = 0.0
    log: list = field(default_factory=list)
    retry: list = field(default_factory=list)   # live: fehlgeschlagener Verkauf [anteil, grund]
    params: dict = None            # eigene TP/SL-Werte
    copy_from: str = ""            # Copy-Trade: Wallet, deren Verkauf wir mitmachen

    def pnl_pct(self):
        e = self.exit.get("entry") if self.exit else 0
        return (self.last_mc / e - 1) * 100 if e and self.last_mc else 0.0


# ====================================================================== Bot
class Bot:
    def __init__(self):
        self.cfg = load_settings()
        self.session = self.hel = self.tg = None
        self.coins, self.trades = {}, {}
        self.recs = deque(maxlen=6000)
        self.stats = {}                    # "quelle|modus" -> Stats
        self.closed, self.events = [], []
        self.lab_res, self.lab_best, self.lab_explore = None, None, None
        self.book, self.smart, self.done = {}, [], set()
        self.smart_info = {"t": 0, "ws": False, "seen": 0, "copies": 0}
        self.last_sig, self.busy = {}, set()
        self.paused = self.stopping = False
        self.feed_ok = False
        self.sol_usd = None
        self.balance = None
        self.day = today()
        self.day_seen = self.day_tracked = 0
        self.day_loss_live = 0.0
        self.skips = {}
        self.blob_file = self.blob_msg = None
        self._blob_n = -1
        self._last_state = ""
        self._ws_reconnect = False
        self.started = time.time()
        self.paper_bal = self.cfg.PAPER_START_SOL
        self.my_wallets = []           # [{"w","label","sol","ex","on"}]
        self.snipe = {"on": True, "sol": 0.02, "max_hour": 30}
        self.snipe_times = []
        self.snipe_rule = sniper.DEFAULT
        self.snipe_rep = None
        self.brain_rep = None          # Lernbericht
        self.dev_rep = {}              # Dev-Wallet -> {"n": Launches, "best": bestes Vielfaches}
        self.feed_ws = None
        self.meta_sem = asyncio.Semaphore(4)

    # ------------------------------------------------------------------ Hilfen
    def st(self, source, mode):
        return self.stats.setdefault(f"{source}|{mode}", Stats())

    def skip(self, why):
        self.skips[why] = self.skips.get(why, 0) + 1

    async def event(self, kind, text, push=True):
        self.events = (self.events + [{"t": int(time.time()), "k": kind, "text": text}])[-60:]
        log.info("[%s] %s", kind, text.replace("\n", " | "))
        if push and self.tg.enabled:
            await self.tg.send(text)

    def cost(self):
        return lab.cost_for(self.cfg.BUY_SOL, self.cfg.PRIORITY_FEE_SOL)

    # ------------------------------------------------------------------ Start
    async def run(self):
        self.session = aiohttp.ClientSession(headers={"User-Agent": "trench/3.0"})
        self.hel = Helius(self.session, self.cfg)
        self.stream = TradeStream(self.session, os.getenv("STREAM_WSS") or None)
        self.tg = Telegram(self.session, self.cfg)
        await self.restore()
        await self.load_blob()
        await self.start_web()
        try:
            asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, self.on_sigterm)
        except (NotImplementedError, RuntimeError):
            pass
        await self.event("info", f"🚀 Trench Sniper gestartet – {len(self.recs)} Coins und "
                                 f"{len(self.book)} Wallets aus dem Speicher geladen")
        await asyncio.sleep(20)            # alte Instanz beim Deploy ausklingen lassen
        asyncio.get_running_loop().create_task(self.reload_blob_later())
        await asyncio.gather(self.feed_loop(), self.stream.run(self.stream_wanted, self.on_trade),
                             self.curve_loop(), self.brain_loop(), self.lab_loop(), self.smart_loop(),
                             self.wallet_loop(), self.housekeeping(), self.telegram_loop())

    def on_sigterm(self):
        self.stopping = True
        log.info("SIGTERM – speichere und beende")

        async def fin():
            try:
                await self.save_blob(force=True)
                await self.save()
            finally:
                os._exit(0)
        asyncio.get_running_loop().create_task(fin())

    # ------------------------------------------------------------------ Speicher
    def state(self):
        return {"v": VERSION, "mode": self.cfg.MODE, "paused": self.paused,
                "stats": {k: s.to_dict() for k, s in self.stats.items()},
                "closed": self.closed[-8:], "cfg": self.cfg.overrides(),
                "lab": self.lab_best, "lx": {k: v for k, v in (self.lab_explore or {}).items() if k in ("variant", "label", "worst")} or None, "auto": 4, "sr": asdict(self.snipe_rule), "rf": self.blob_file, "rm": self.blob_msg,
                "day": self.day, "dl": round(self.day_loss_live, 5),
                "trades": [asdict(t) for t in self.trades.values()],
                "pb": round(self.paper_bal, 6), "mw": self.my_wallets, "sn": self.snipe}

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
        self.blob_file, self.blob_msg = st.get("rf"), st.get("rm")
        if st.get("v") != VERSION:
            log.info("Zustand aus älterer Version: nur Speicher-Datei übernommen")
            return
        for k, v in (st.get("cfg") or {}).items():
            try:
                self.cfg.set_value(k, str(v))
            except (KeyError, ValueError):
                pass
        if self.cfg.MODE != "live":
            self.cfg.MODE = st.get("mode", "paper")
        self.paused = st.get("paused", False)
        self.stats = {k: Stats(v) for k, v in (st.get("stats") or {}).items()}
        self.closed = st.get("closed") or []
        self.lab_best = st.get("lab")
        self.lab_explore = st.get("lx")
        if st.get("day") == today():
            self.day_loss_live = st.get("dl", 0.0)
        self.paper_bal = st.get("pb", self.cfg.PAPER_START_SOL)
        self.my_wallets = st.get("mw") or []
        self.snipe.update(st.get("sn") or {})
        try:
            self.snipe_rule = sniper.rule_from(st.get("sr"))
        except TypeError:
            pass
        if (st.get("auto") or 0) < 4:          # Umbau: nur noch der Sniper, alles zurückgesetzt
            for k in ("SRC_BRAIN", "SRC_LAB", "SRC_SMART"):
                self.cfg.set_value(k, "false")
            self.stats, self.closed, self.my_wallets = {}, [], []
            self.paper_bal = self.cfg.PAPER_START_SOL
            self.snipe = {"on": True, "sol": 0.02, "max_hour": 30}
            st = dict(st, trades=[])
        for d in st.get("trades") or []:        # offene Trades nach Neustart weiterführen
            try:
                t = Trade(**d)
                self.trades[t.mint] = t
                c = Coin({"mint": t.mint, "symbol": t.symbol, "bondingCurveKey": t.curve}, t.opened)
                c.bought = True
                self.coins[t.mint] = c
            except TypeError:
                pass

    async def load_blob(self, file_id=None):
        fid = file_id or self.blob_file
        if not fid or not self.tg.enabled:
            return
        try:
            raw = await self.tg.load_blob(fid)
            if not raw:
                return
            blob = json.loads(gzip.decompress(raw))
            recs = blob.get("recs", []) if isinstance(blob, dict) else blob
            have = {r["t0"] for r in self.recs}
            merged = list(self.recs) + [r for r in recs if r.get("t0") not in have]
            self.recs = deque(sorted(merged, key=lambda r: r["t0"]), maxlen=6000)
            if isinstance(blob, dict):
                for w, e in (blob.get("book") or {}).items():
                    self.book.setdefault(w, e)
                self.done |= set(blob.get("done") or [])
                self.rank_wallets()
            self._blob_n = len(self.recs)
            log.info("Speicher geladen: %d Coins, %d Wallets", len(self.recs), len(self.book))
        except Exception as e:  # noqa: BLE001
            log.warning("Speicher-Datei nicht geladen: %s", e)

    async def reload_blob_later(self):
        """Beim Deploy speichert die alte Instanz erst beim Beenden -> neue Datei nachladen."""
        await asyncio.sleep(60)
        st = await self.tg.load_state() if self.tg.enabled else None
        if st and st.get("rf") and st["rf"] != self.blob_file:
            self.blob_file, self.blob_msg = st["rf"], st.get("rm")
            await self.load_blob()

    async def save_blob(self, force=False):
        if not self.tg.enabled or (not force and len(self.recs) == self._blob_n):
            return
        book = dict(sorted(self.book.items(), key=lambda kv: -(kv[1]["w"] * 3 + kv[1]["l"]))[:5000])
        blob = {"recs": [{k: v for k, v in r.items() if k != "_p"} for r in self.recs],
                "book": book, "done": list(self.done)[-5000:]}
        data = gzip.compress(json.dumps(blob, separators=(",", ":")).encode())
        fid, mid = await self.tg.save_blob(data, "trench_daten.json.gz", self.blob_msg)
        if fid:
            self.blob_file, self.blob_msg, self._blob_n = fid, mid, len(self.recs)
            await self.save()

    # ------------------------------------------------------------------ Neue Coins
    async def feed_loop(self):
        backoff = 2
        while True:
            try:
                async with self.session.ws_connect(FEED_URL, heartbeat=30, max_msg_size=0) as ws:
                    await ws.send_str(json.dumps({"method": "subscribeNewToken"}))
                    self.feed_ws = ws
                    self.feed_ok, backoff = True, 2
                    async for msg in ws:
                        if msg.type != aiohttp.WSMsgType.TEXT:
                            break
                        try:
                            m = json.loads(msg.data)
                        except ValueError:
                            continue
                        tx = m.get("txType")
                        if tx == "create":
                            self.on_launch(m)
                        elif tx in ("buy", "sell"):
                            await self.on_trade(m)
            except Exception as e:  # noqa: BLE001
                log.warning("Feed: %s", type(e).__name__)
            self.feed_ok, self.feed_ws = False, None
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, 60)

    def on_launch(self, m):
        self.day_seen += 1
        if not m.get("mint") or not m.get("bondingCurveKey") or m["mint"] in self.coins:
            return
        if float(m.get("solAmount") or 0) > self.cfg.DEV_MAX_SOL:
            self.skip("Dev-Kauf zu groß")
            return
        if sum(1 for c in self.coins.values() if c.mint not in self.trades) >= self.cfg.REC_MAX_COINS:
            self.skip("Zu viele Coins gleichzeitig")
            return
        c = Coin(m, time.time())
        self.coins[m["mint"]] = c
        self.day_tracked += 1
        if c.dev:
            rep = self.dev_rep.setdefault(c.dev, {"n": 0, "best": 0.0})
            c.dev_prev = dict(rep)
            rep["n"] += 1
        if c.uri:
            asyncio.get_running_loop().create_task(self.load_meta(c))

    def ws_send(self, msg):
        ws = self.feed_ws
        if ws is not None and not ws.closed:
            asyncio.get_running_loop().create_task(ws.send_str(json.dumps(msg)))

    async def load_meta(self, c):
        async with self.meta_sem:
            try:
                c.meta = await fetch_meta(self.session, c.uri) or {}
            except Exception:  # noqa: BLE001
                c.meta = {}

    def snipe_armed(self):
        """Geschossen wird nur mit einer Regel, die im Training UND an neuen Coins im Plus war."""
        return bool((self.snipe_rep or {}).get("positive"))

    async def maybe_snipe(self, c, a, f, now):
        sn, rule = self.snipe, self.snipe_rule
        if not sn["on"] or a != rule.age or c.bought or c.mint in self.trades or self.paused or self.stopping:
            return
        if not c.flow.buys and not c.samples:
            return
        if not self.snipe_armed():
            self.skip("Sniper: noch keine Gewinnregel")
            return
        if f["mc"] < 24:                  # kein normaler pump.fun-Kurs (andere Curve) → nicht anfassen
            self.skip("Sniper: unbekannte Curve")
            return
        if not sniper.passes(rule, f):
            return
        self.snipe_times = [t for t in self.snipe_times if now - t < 3600]
        if len(self.snipe_times) >= sn["max_hour"]:
            self.skip("Sniper: Stundenlimit")
            return
        self.snipe_times.append(now)
        why = (f"{f['buyers']} Käufer · Kaufdruck {round(f['bp'] * 100)} % · Kurs {f['chg']:+.0f} % · "
               f"MC {f['mc']:.0f} SOL")
        await self.open_trade(c, "snipe", "sicher", why, sol=sn["sol"], params=sniper.exit_params(rule.trail))

    def stream_wanted(self):
        """Offene Trades zuerst, dann die jüngsten Coins (dort zählt die Analyse)."""
        own = [m for m in self.trades if m in self.coins]
        young = sorted((c for c in self.coins.values() if not c.external and c.mint not in self.trades),
                       key=lambda c: -c.created)
        return own + [c.mint for c in young]

    async def on_trade(self, m):
        c = self.coins.get(m.get("mint"))
        if not c or (m.get("pool") or "pump") != "pump":
            return
        now = time.time()
        c.flow.add(m, now, c.created, c.dev, self.book)
        try:
            mc, vsol = float(m.get("marketCapSol") or 0), float(m.get("vSolInBondingCurve") or 0)
        except (TypeError, ValueError):
            return
        gap = 0.0 if c.mint in self.trades else 1.0     # offene Trades: jeder einzelne Trade zählt
        if 5 <= mc <= 2000 and now - c.last_stream >= gap:
            c.last_stream = now
            c.missing_since = 0.0
            c.add(now, mc, max(0.0, vsol - 30))
            await self.on_sample(c, now)

    # ------------------------------------------------------------------ Kurse (Herzstück)
    async def curve_loop(self):
        while True:
            await asyncio.sleep(2)
            try:
                if not self.cfg.HELIUS_API_KEY:
                    continue
                if not self.sol_usd:
                    self.sol_usd = await sol_usd(self.session)
                now = time.time()
                tight = self.hel.tight()
                young_gap, old_gap, trade_gap = (12, 60, 4) if tight else (6, 30, 2)
                keys = {}
                for mint, c in self.coins.items():
                    gap = trade_gap if mint in self.trades else (young_gap if c.age(now) < 120 else old_gap)
                    if now - c.last_stream < max(gap, 8):      # Live-Stream liefert schon Kurse
                        continue
                    if now - c.last_poll >= gap:
                        keys[mint] = c.curve
                for c in list(self.coins.values()):
                    self.maybe_finish(c, now)
                if not keys:
                    continue
                res = await self.hel.curves(keys)
                if res is None:
                    continue
                for mint in keys:
                    c = self.coins.get(mint)
                    if not c:
                        continue
                    c.last_poll = now
                    if mint in res:
                        c.missing_since = 0.0
                        mc, real = res[mint]
                        c.add(now, mc, real)
                        await self.on_sample(c, now)
                    elif c.age(now) > 30:
                        c.missing_since = c.missing_since or now
            except Exception as e:  # noqa: BLE001
                log.exception("Kurs-Loop: %s", e)

    def maybe_finish(self, c, now):
        age = c.age(now)
        dead = age > 180 and c.peak < 32
        gone = c.missing_since and now - c.missing_since > 20
        if age > self.cfg.REC_MAX_S or dead or gone:
            if len(c.samples) >= 4 and c.mint not in {r.get("m") for r in list(self.recs)[-50:]}:
                rec = {"t0": c.created, "m": c.mint, "c": c.curve, "s": c.rel(), "d": c.dev}
                if c.snaps:
                    rec["f"] = {str(a): f for a, f in c.snaps.items()}
                self.recs.append(rec)
                if c.samples and c.dev:
                    rep = self.dev_rep.setdefault(c.dev, {"n": 1, "best": 0.0})
                    rep["best"] = round(max(rep["best"], c.peak / (c.samples[0][1] or 28)), 2)
            if c.mint in self.trades:
                if gone:       # migriert/verschwunden: Trade zum letzten Kurs schließen
                    t = self.trades[c.mint]
                    asyncio.get_running_loop().create_task(self.sell(t, 1.0, "Coin verlässt Curve", c.mc, now))
                return
            self.coins.pop(c.mint, None)

    async def on_sample(self, c, now):
        t = self.trades.get(c.mint)
        if t:
            await self.trade_tick(t, c, now)
            return
        if c.external:
            return
        age = c.age(now)
        for a in brain.AGES:
            if a not in c.snaps and a <= age < a + max(3, a * 0.5):
                f = brain.features(c, now, {c.dev: c.dev_prev})
                c.snaps[a] = f
                await self.maybe_snipe(c, a, f, now)
                w = (self.brain_rep or {}).get("weights")
                thr = (self.brain_rep or {}).get("thr") or brain.PRIOR_THR
                c.score, c.why = brain.analyse(f, w)
                c.pct = brain.to_pct(c.score, thr)
                if self.cfg.SRC_BRAIN and not c.bought and not self.stopping and not self.paused \
                        and c.score >= thr:
                    risk = brain.rug_risk(f)
                    if risk:
                        self.skip("Brain: " + risk)
                        continue
                    good = [x[2:] for x in c.why if x.startswith("✅")][:3]
                    await self.open_trade(c, "brain", "sicher", f"Brain {c.pct}/100 · " + ", ".join(good))
        if c.bought or self.stopping or self.paused:
            return
        # Quelle 1: Muster aus dem Labor
        # ohne bewiesene Strategie testet das Labor seine beste Kandidatin auf Papier weiter
        pick = self.lab_best             # nur eine bewiesene Strategie kauft
        if self.cfg.SRC_LAB and pick:
            v = lab.variant_from(pick["variant"])
            s = c.rel()
            i = len(s) - 1
            if v.amin <= s[i][0] <= v.amax and lab.entry_ok(v, s, i, lab.prepare({"s": s})):
                await self.open_trade(c, "lab", v.ex, v.label())

    # ------------------------------------------------------------------ Handel
    def live_allowed(self, source):
        base = (self.cfg.MODE == "live" and self.cfg.PUMPPORTAL_API_KEY
                and self.day_loss_live < self.cfg.MAX_DAILY_LOSS_SOL)
        if source in AUTO or source == "snipe":   # Automatik erst nach bestandenem Papier-Test
            return base and self.st(source, "paper").passed(self.cfg)
        return base                           # deine eigenen Käufe/Regeln: du entscheidest

    async def open_trade(self, c, source, ex, why, sol=None, params=None, copy_from=""):
        sol = float(sol or self.cfg.BUY_SOL)
        if c.mint in self.trades or self.paused or self.stopping:
            return "Schon offen oder pausiert"
        if source in AUTO and sum(1 for t in self.trades.values() if t.source in AUTO) >= self.cfg.MAX_OPEN:
            self.skip("Max. offene Trades")
            return "Max. offene Trades erreicht"
        mode = "live" if self.live_allowed(source) else "paper"
        if mode == "paper" and self.paper_bal < sol:
            self.skip("Papier-Konto leer")
            return "Papier-Konto hat zu wenig SOL"
        c.bought = True
        if mode == "live":
            sig, err = await pp_trade(self.session, self.cfg, "buy", c.mint, sol, True)
            if not sig:
                await self.event("err", f"❌ Kauf {c.symbol} fehlgeschlagen: {err}")
                return f"Kauf fehlgeschlagen: {err}"
        else:
            self.paper_bal -= sol
        self.trades[c.mint] = Trade(mint=c.mint, symbol=c.symbol, source=source, mode=mode,
                                    opened=time.time(), sol_in=sol, ex=ex, why=why, curve=c.curve,
                                    params=params, copy_from=copy_from)
        tag = "🟢 KAUF" if mode == "live" else "📝 Papier-Kauf"
        usd = f" (${c.mc * self.sol_usd:,.0f})" if self.sol_usd and c.mc else ""
        await self.event("buy", f"{tag} {c.symbol} · {sol:g} SOL · {SOURCES[source]}\n{why}\n"
                                f"MC {c.mc:.0f} SOL{usd}\nhttps://axiom.trade/meme/{c.mint}",
                         push=source != "manual")
        return f"{'🟢 Gekauft' if mode == 'live' else '📝 Papier-Kauf'}: {c.symbol} für {sol:g} SOL"

    async def trade_tick(self, t, c, now):
        mc = c.mc
        t.last_mc = mc
        if t.pending:                                    # Füllung = erster Kurs NACH der Entscheidung
            if now - t.opened > 30:
                self.trades.pop(t.mint, None)
                await self.event("info", f"⚪ {t.symbol}: keine Füllung – verworfen", push=False)
                return
            t.pending, t.fill_t = False, now
            t.exit = lab.ExitState(t.ex, mc, now, t.params).to_dict()
            return
        if t.retry:
            frac, why = t.retry
            t.retry = []
            await self.sell(t, frac, why, mc, now)
            return
        es = lab.ExitState.from_dict(t.exit)
        frac, why = es.step(now, mc)
        t.exit = es.to_dict()
        if frac:
            await self.sell(t, frac, why, mc, now)

    async def sell(self, t, frac, why, mc, now):
        if t.mint not in self.trades:
            return
        part = t.remaining * frac
        if t.mode == "live":
            pct = "100%" if frac >= 0.999 else f"{round(frac * 100)}%"
            sig, err = await pp_trade(self.session, self.cfg, "sell", t.mint, pct, False)
            if not sig:
                t.retry = [frac, why]
                await self.event("err", f"⚠️ Verkauf {t.symbol} fehlgeschlagen, neuer Versuch: {err}")
                return
        entry = t.exit.get("entry") or mc
        proceeds = t.sol_in * part * (mc / entry if entry else 0) * (1 - lab.cost_for(t.sol_in, self.cfg.PRIORITY_FEE_SOL)) ** 2
        t.got += proceeds
        if t.mode == "paper":
            self.paper_bal += proceeds
        t.remaining -= part
        t.log.append(why)
        if t.remaining <= 1e-6 or frac >= 0.999:
            await self.finalize(t, why)
        else:
            await self.event("sell", f"{'🔴' if t.mode == 'live' else '📝'} Teilverkauf {round(frac * 100)}% "
                                     f"{t.symbol} – {why}", push=False)

    async def finalize(self, t, why):
        self.trades.pop(t.mint, None)
        c = self.coins.get(t.mint)
        if c and (c.age() > self.cfg.REC_MAX_S or c.missing_since):
            self.coins.pop(t.mint, None)
        pnl = t.got - t.sol_in
        self.st(t.source, t.mode).add(pnl)
        if t.mode == "live" and pnl < 0:
            self.day_loss_live += -pnl
        self.closed = (self.closed + [{"s": t.symbol, "m": t.mint, "src": t.source, "mode": t.mode,
                                       "pnl": round(pnl, 5), "pct": round(pnl / t.sol_in * 100),
                                       "why": why, "t": int(time.time()), "held": int(time.time() - t.opened)}])[-40:]
        st = self.st(t.source, t.mode)
        await self.event("close", f"{'✅' if pnl > 0 else '❌'} {t.symbol} ({SOURCES[t.source]}, "
                                  f"{'live' if t.mode == 'live' else 'Papier'}) {pnl / t.sol_in * 100:+.0f}% – {why}\n"
                                  f"Quelle: {st.trades} Trades, PF {st.pf:.2f}, netto {st.net:+.4f} SOL")
        ps = self.st(t.source, "paper")
        if t.mode == "paper" and ps.trades == self.cfg.GATE_MIN_TRADES and ps.passed(self.cfg):
            await self.event("info", f"🏁 {SOURCES[t.source]} hat den Papier-Test bestanden! "
                                     f"Mit Modus LIVE handelt diese Quelle ab jetzt echt.")
        await self.save()

    # ------------------------------------------------------------------ Labor
    async def lab_loop(self):
        await asyncio.sleep(120)
        last = 0.0
        while True:
            try:
                if self.cfg.SRC_LAB and time.time() - last >= self.cfg.LAB_EVERY_MIN * 60 \
                        and len(self.recs) >= self.cfg.LAB_MIN_RECS:
                    last = time.time()
                    recs = list(self.recs)
                    res = await asyncio.to_thread(lab.optimize, recs, self.cost())
                    self.lab_res = res
                    old = (self.lab_best or {}).get("label")
                    self.lab_best = res["best"]
                    self.lab_explore = res["top"][0] if res["top"] else None
                    log.info("LABOR %d Coins, %d Strategien, %d profitabel | Familien %s | Top %s",
                             res["recs"], res["tested"], res["profitable"], res["families"],
                             [(x["label"][:60], x["worst"]) for x in res["top"][:3]])
                    if self.lab_best and self.lab_best["label"] != old:
                        await self.event("info", f"🧠 Neue Strategie (in allen 3 Zeitabschnitten im Plus):\n"
                                                 f"{self.lab_best['label']}\nSchwächster Abschnitt Ø "
                                                 f"{self.lab_best['worst']:+.1f}% pro Trade")
                    elif old and not self.lab_best:
                        await self.event("info", "🧠 Strategie ist nicht mehr profitabel – Muster-Käufe pausiert.")
                    await self.save()
            except Exception as e:  # noqa: BLE001
                log.exception("Labor: %s", e)
            await asyncio.sleep(60)

    # ------------------------------------------------------------------ Brain
    async def brain_loop(self):
        await asyncio.sleep(90)
        if not any(v["n"] > 1 for v in self.dev_rep.values()):
            for r in list(self.recs):               # Dev-Ruf aus dem Gedächtnis aufbauen
                d = r.get("d")
                if d and r.get("s"):
                    rep = self.dev_rep.setdefault(d, {"n": 0, "best": 0.0})
                    rep["n"] += 1
                    first = r["s"][0][1] or 28
                    rep["best"] = round(max(rep["best"], max(x[1] for x in r["s"]) / first), 2)
        last_active = None
        while True:
            try:
                srep = await asyncio.to_thread(sniper.optimize, list(self.recs), self.cost())
                self.snipe_rep = srep
                if srep.get("rule"):
                    new = sniper.rule_from(srep["rule"])
                    if new != self.snipe_rule:
                        self.snipe_rule = new
                        await self.event("info", f"🎯 Neue Sniper-Regel (aus {srep['rows']} Analysen, "
                                                 f"{srep['tested']} Regeln getestet):\n{new.text()}\n"
                                                 f"Training Ø {srep['train']['avg']:+.1f}% · "
                                                 f"Prüfung Ø {srep['test']['avg']:+.1f}% ({srep['test']['n']} Trades)")
                        await self.save()
                log.info("SNIPER-OPT %d Analysen | Regel %s | Training %s | Prüfung %s | Basis %s",
                         srep["rows"], srep.get("text"), srep.get("train"), srep.get("test"), srep.get("base"))
            except Exception as e:  # noqa: BLE001
                log.exception("Sniper-Optimierer: %s", e)
            try:
                rep = await asyncio.to_thread(brain.learn, list(self.recs), self.cost()) if self.cfg.SRC_BRAIN \
                    else (self.brain_rep or {"rows": 0, "active": False, "insights": []})
                self.brain_rep = rep
                if rep.get("test"):
                    log.info("BRAIN %d Aufnahmen | Schwelle %.2f | Test %s | %s", rep["rows"], rep["thr"],
                             rep["test"], [(i["text"], i["vs"]) for i in rep["insights"][:4]])
                if last_active is not None and rep["active"] != last_active:
                    await self.event("info", "🧠 Brain: " + (
                        f"Auswahl war im Prüf-Zeitraum im Plus (Ø {rep['test']['avg']:+.1f}% pro Trade)."
                        if rep["active"] else "Auswahl im Prüf-Zeitraum nicht mehr im Plus – lernt weiter."))
                last_active = rep["active"]
                for k in [k for k, v in self.dev_rep.items() if v["n"] <= 1 and v["best"] < 2][:-20000]:
                    self.dev_rep.pop(k, None)
            except Exception as e:  # noqa: BLE001
                log.exception("Brain: %s", e)
            await asyncio.sleep(10 * 60)

    # ------------------------------------------------------------------ Smart Money
    def rank_wallets(self):
        self.smart = smart.rank(self.book, min_wins=self.cfg.SMART_MIN_WINS, min_ratio=self.cfg.SMART_MIN_SCORE)

    async def smart_loop(self):
        await asyncio.sleep(180)
        last = 0.0
        while True:
            try:
                if (self.cfg.SRC_SMART and self.cfg.HELIUS_API_KEY and not self.hel.tight(0.7)
                        and time.time() - last >= self.cfg.SMART_EVERY_MIN * 60):
                    last = time.time()
                    win, lose = smart.pick_coins(self.recs, self.done, self.cfg.SMART_COINS)
                    if len(win) < 2:
                        last = time.time() - (self.cfg.SMART_EVERY_MIN - 10) * 60
                    u0 = self.hel.used
                    for r, is_win in [(x, True) for x in win] + [(x, False) for x in lose[:max(len(win), 3)]]:
                        txs = await self.hel.oldest_txs(r["c"])
                        self.done.add(r["m"])
                        if len(txs) >= 3:
                            smart.update_scores(self.book, smart.early_buyers(txs, txs[0][1]), is_win)
                    old = {x["wallet"] for x in self.smart}
                    self.rank_wallets()
                    self.smart_info["t"] = int(time.time())
                    log.info("SMART %d Gewinner/%d Verlierer geprüft (%d Abfragen) | Buch %d | Smart %d",
                             len(win), len(lose), self.hel.used - u0, len(self.book), len(self.smart))
                    if {x["wallet"] for x in self.smart} != old:
                        self._ws_reconnect = True
                        if self.smart:
                            await self.event("info", f"👛 Verfolge jetzt {len(self.smart)} Smart Wallets", push=False)
            except Exception as e:  # noqa: BLE001
                log.exception("Smart: %s", e)
            await asyncio.sleep(60)

    async def wallet_loop(self):
        while True:
            await asyncio.sleep(5)
            wallets = self.watched_wallets()
            if not (self.cfg.HELIUS_API_KEY and wallets):
                continue
            try:
                url = f"wss://mainnet.helius-rpc.com/?api-key={self.cfg.HELIUS_API_KEY}"
                async with self.session.ws_connect(url, heartbeat=30, max_msg_size=0) as ws:
                    pend, subs = {}, {}
                    for i, w in enumerate(wallets, 1):
                        pend[i] = w
                        await ws.send_str(json.dumps({"jsonrpc": "2.0", "id": i, "method": "accountSubscribe",
                                                      "params": [w, {"encoding": "base64", "commitment": "confirmed"}]}))
                    self.smart_info["ws"], self._ws_reconnect = True, False
                    async for msg in ws:
                        if self._ws_reconnect or msg.type != aiohttp.WSMsgType.TEXT:
                            break
                        d = json.loads(msg.data)
                        if d.get("id") in pend and "result" in d:
                            subs[d["result"]] = pend.pop(d["id"])
                        elif d.get("method") == "accountNotification":
                            w = subs.get(d["params"]["subscription"])
                            if w and w not in self.busy:
                                asyncio.create_task(self.on_wallet(w))
            except Exception as e:  # noqa: BLE001
                log.warning("Wallet-WebSocket: %s", type(e).__name__)
            self.smart_info["ws"] = False

    def watched_wallets(self):
        ws = [x["w"] for x in self.my_wallets if x.get("on", True)]
        if self.cfg.SRC_SMART:
            ws += [x["wallet"] for x in self.smart if x["wallet"] not in ws]
        return ws

    async def coin_for(self, mint):
        """Coin aus der Verfolgung – oder per Blockchain-Suche neu aufnehmen (CA einfügen / Copy)."""
        c = self.coins.get(mint)
        if c:
            return c
        curve = await self.hel.find_curve(mint)
        if not curve:
            return None
        info = await self.hel.asset(mint)
        c = Coin({"mint": mint, "symbol": info.get("symbol") or mint[:5], "name": info.get("name", ""),
                  "bondingCurveKey": curve, "uri": info.get("uri", "")}, time.time())
        c.external = True
        st = await self.hel.curves({mint: curve})
        if st and mint in st:
            c.add(time.time(), *st[mint])
        self.coins[mint] = c
        return c

    async def on_wallet(self, wallet):
        self.busy.add(wallet)
        try:
            await asyncio.sleep(1)
            sig, tx = await self.hel.latest_tx(wallet)
            if not sig or self.last_sig.get(wallet) == sig:
                return
            self.last_sig[wallet] = sig
            if not tx:
                return
            mine = next((x for x in self.my_wallets if x["w"] == wallet and x.get("on", True)), None)
            sold = smart.parse_sell(tx, wallet)
            if sold:      # Copy: verkauft die kopierte Wallet, verkaufen wir mit
                t = self.trades.get(sold)
                if t and t.copy_from == wallet:
                    await self.sell(t, 1.0, "Kopierte Wallet verkauft", t.last_mc, time.time())
                return
            mint = smart.parse_buy(tx, wallet)
            if not mint:
                return
            self.smart_info["seen"] += 1
            if mine:
                c = await self.coin_for(mint)
                if not c or not c.samples:
                    self.skip("Copy: Coin nicht auf pump.fun-Curve")
                    return
                await self.open_trade(c, "copy", mine.get("ex", "sicher"),
                                      f"Copy {mine.get('label') or wallet[:4] + '…' + wallet[-4:]}",
                                      sol=mine.get("sol", 0.02), copy_from=wallet)
                return
            c = self.coins.get(mint)
            if not c or not c.samples:
                self.skip("Copy: Coin wird nicht verfolgt")
                return
            if c.age() > self.cfg.SMART_MAX_AGE_S:
                self.skip("Copy: Coin zu alt")
                return
            if c.peak and c.mc < c.peak * (1 - self.cfg.SMART_MAX_DROP):
                self.skip("Copy: Coin fällt schon")
                return
            info = next((x for x in self.smart if x["wallet"] == wallet), {})
            self.smart_info["copies"] += 1
            await self.open_trade(c, "smart", "sicher",
                                  f"Kopiert {wallet[:4]}…{wallet[-4:]} ({info.get('w', '?')} Gewinner / "
                                  f"{info.get('l', '?')} Verlierer)")
        except Exception as e:  # noqa: BLE001
            log.warning("Copy: %s", e)
        finally:
            self.busy.discard(wallet)

    # ------------------------------------------------------------------ Hintergrund
    async def housekeeping(self):
        last = {"save": 0, "blob": time.time(), "bal": 0, "sol": time.time(), "ping": 0, "rep": time.time()}
        while True:
            await asyncio.sleep(5)
            now = time.time()
            try:
                if today() != self.day:
                    self.day, self.day_seen, self.day_tracked, self.day_loss_live = today(), 0, 0, 0.0
                    self.skips = {}
                if now - last["sol"] > 600:
                    last["sol"] = now
                    self.sol_usd = await sol_usd(self.session) or self.sol_usd
                if self.cfg.WALLET_PUBLIC_KEY and now - last["bal"] > 300 and not self.hel.tight():
                    last["bal"] = now
                    self.balance = await self.hel.balance(self.cfg.WALLET_PUBLIC_KEY)
                if now - last["save"] > 60:
                    last["save"] = now
                    await self.save()
                if now - last["blob"] > 900:
                    last["blob"] = now
                    await self.save_blob()
                if now - last["rep"] > 300:
                    last["rep"] = now
                    sc = [x.pct for x in self.coins.values() if x.pct is not None]
                    log.info("BRAIN-STATUS Stream %s Abos %d Events %d Fehler %d | Stream-Coins %d | Tx %d | Analysen %d | Score max %s | Lernzeilen %s",
                             self.stream.ok, len(self.stream.subs), self.stream.events, self.stream.errors,
                             sum(1 for x in self.coins.values() if x.flow.buys), sum(x.flow.buys + x.flow.sells for x in self.coins.values()),
                             len(sc), max(sc) if sc else "-", (self.brain_rep or {}).get("rows"))
                    log.info("STATUS verfolgt %d | Aufzeichnungen %d | Helius %d/%d | offen %d | Smart %d | Skips %s",
                             len(self.coins), len(self.recs), self.hel.used, self.cfg.HELIUS_DAY_BUDGET,
                             len(self.trades), len(self.smart), sorted(self.skips.items(), key=lambda x: -x[1])[:3])
                ext = os.getenv("RENDER_EXTERNAL_URL")
                if ext and now - last["ping"] > 600:
                    last["ping"] = now
                    try:
                        async with self.session.get(ext.rstrip("/") + "/health",
                                                    timeout=aiohttp.ClientTimeout(total=10)):
                            pass
                    except Exception:  # noqa: BLE001
                        pass
            except Exception as e:  # noqa: BLE001
                log.exception("Hintergrund: %s", e)

    async def telegram_loop(self):
        if not self.cfg.TELEGRAM_TOKEN:
            return
        while True:
            try:
                for text in await self.tg.updates():
                    p = text.split()
                    cmd = {"/pause": "pause", "/resume": "resume", "/sell": "sell"}.get(p[0].lower())
                    if cmd:
                        await self.tg.send(await self.command(cmd, p[1] if len(p) > 1 else "all"))
                    else:
                        v = self.view()
                        await self.tg.send(f"⚡ Trench · {v['mode'].upper()} · {len(self.trades)} offen\n"
                                           f"Heute Papier {v['today']['paper']:+.4f} SOL · Live {v['today']['live']:+.4f} SOL\n"
                                           f"/pause /resume /sell all – alles Weitere in der App")
            except Exception as e:  # noqa: BLE001
                log.warning("Telegram: %s", e)
                await asyncio.sleep(5)

    # ------------------------------------------------------------------ App / API
    def sniper_view(self):
        now = time.time()
        r, rep = self.snipe_rule, self.snipe_rep or {}
        return {"rule": asdict(r), "text": r.text(), "learned": bool(rep.get("rule")),
                "rows": rep.get("rows", 0), "need": rep.get("need", 200), "tested": rep.get("tested", len(sniper.GRID)),
                "train": rep.get("train"), "test": rep.get("test"), "base": rep.get("base"),
                "positive": rep.get("positive", False), "armed": self.snipe_armed(), "top": rep.get("top", []), "t": rep.get("t"),
                "hour": len([t for t in self.snipe_times if now - t < 3600]),
                "paper": self.st("snipe", "paper").view(), "live": self.st("snipe", "live").view(),
                "passed": self.st("snipe", "paper").passed(self.cfg),
                "watch": sum(1 for x in self.coins.values() if x.flow.buys and x.age(now) < 60)}

    def view(self):
        c, now = self.cfg, time.time()
        td = today()
        tday = {"paper": 0.0, "live": 0.0}
        for x in self.closed:
            if datetime.fromtimestamp(x["t"], TZ).strftime("%Y-%m-%d") == td:
                tday[x["mode"]] += x["pnl"]
        sources = []
        for sid in AUTO:
            name = SOURCES[sid]
            ps, ls = self.st(sid, "paper"), self.st(sid, "live")
            src = {"id": sid, "name": name, "on": getattr(c, {"brain": "SRC_BRAIN", "lab": "SRC_LAB"}.get(sid, "SRC_SMART")),
                   "paper": ps.view(), "live": ls.view(), "passed": ps.passed(c),
                   "need": c.GATE_MIN_TRADES, "pf": c.GATE_MIN_PF}
            if sid == "brain":
                r = self.brain_rep or {}
                src["brain"] = {"rows": r.get("rows", 0), "need": r.get("need", 150), "test": r.get("test"),
                                "train": r.get("train"), "insights": r.get("insights", []), "base": r.get("base"),
                                "active": r.get("active", False), "t": r.get("t"),
                                "live": sum(1 for x in self.coins.values() if x.flow.buys)}
            elif sid == "lab":
                r = self.lab_res or {}
                src["lab"] = {"best": self.lab_best, "recs": len(self.recs), "need": c.LAB_MIN_RECS,
                              "tested": len(lab.GRID), "profitable": r.get("profitable"),
                              "families": r.get("families"), "top": r.get("top", []), "t": r.get("t"),
                              "cost": round(self.cost() * 100, 1)}
            else:
                src["smart"] = {"wallets": len(self.smart), "book": len(self.book), "checked": len(self.done),
                                "ws": self.smart_info["ws"], "seen": self.smart_info["seen"],
                                "copies": self.smart_info["copies"], "need": c.SMART_MIN_WINS,
                                "top": [{"w": x["wallet"][:4] + "…" + x["wallet"][-4:], "win": x["w"],
                                         "lose": x["l"], "dt": x["dt"]} for x in self.smart[:6]],
                                "best_book": sorted(({"win": e["w"], "lose": e["l"]} for e in self.book.values()),
                                                    key=lambda e: (-e["win"], e["lose"]))[:1]}
            sources.append(src)
        def item(x):
            return {"m": x.mint, "s": x.symbol, "n": x.name, "age": int(x.age(now)), "mc": round(x.mc, 1),
                    "chg": round(x.chg(10 ** 9), 1), "d1": round(x.chg(60), 1), "fl": round(x.inflow(20), 2),
                    "dev": round(x.dev_sol, 2), "sp": x.spark(), "own": x.mint in self.trades, "ext": x.external,
                    "sc": x.pct, "b": len(x.flow.buyers), "ds": x.flow.dev_sold}
        live_coins = [x for x in self.coins.values() if x.samples]
        feed = {"new": [item(x) for x in sorted(live_coins, key=lambda x: -x.created)[:40]],
                "hot": [item(x) for x in sorted((x for x in live_coins if x.mc >= 32),
                                                key=lambda x: -(x.chg(60) + x.inflow(20) * 5))[:25]]}
        user = {sid: {"paper": self.st(sid, "paper").view(), "live": self.st(sid, "live").view()}
                for sid in ("manual", "copy", "snipe")}
        trades = []
        for t in self.trades.values():
            trades.append({"m": t.mint, "s": t.symbol, "src": t.source, "mode": t.mode, "pending": t.pending,
                           "pnl": round(t.pnl_pct(), 1), "mc": round(t.last_mc, 1),
                           "entry": round(t.exit.get("entry", 0), 1) if t.exit else 0,
                           "rest": round(t.remaining * 100), "held": int(now - t.opened),
                           "tp1": t.exit.get("tp1") if t.exit else False, "why": t.why,
                           "sl": (t.params or lab.EXITS[t.ex])["sl"], "tp": (t.params or lab.EXITS[t.ex])["tp1"],
                           "ex": (t.params or lab.EXITS[t.ex])["name"], "sol": t.sol_in,
                           "value": round(t.sol_in * t.remaining * (t.last_mc / t.exit["entry"]) if t.exit and t.exit.get("entry") else t.sol_in * t.remaining, 5)})
        quick = []
        for q in str(c.QUICK_BUYS).split(","):
            try:
                quick.append(float(q))
            except ValueError:
                pass
        return {"feed": feed, "user": user, "paper_bal": round(self.paper_bal, 5), "quick": quick or [0.02],
                "my_wallets": [dict(x, short=x["w"][:4] + "…" + x["w"][-4:]) for x in self.my_wallets],
                "snipe": self.snipe, "sniper": self.sniper_view(), "exits": {k: v["name"] for k, v in lab.EXITS.items()},
                "default_exit": c.DEFAULT_EXIT,
                "mode": c.MODE, "paused": self.paused, "online": self.feed_ok, "sol_usd": self.sol_usd,
                "balance": self.balance, "today": {k: round(v, 5) for k, v in tday.items()},
                "sources": sources, "trades": trades, "closed": list(reversed(self.closed)),
                "rec": {"tracking": len(self.coins), "recs": len(self.recs), "seen": self.day_seen,
                        "tracked": self.day_tracked, "helius": self.hel.used if self.hel else 0,
                        "budget": c.HELIUS_DAY_BUDGET, "skips": sorted(self.skips.items(), key=lambda x: -x[1])[:6]},
                "events": list(reversed(self.events[-50:])), "live_ready": bool(c.PUMPPORTAL_API_KEY),
                "config": c.editable(), "meta": {k: list(v) for k, v in META.items()},
                "uptime": int(now - self.started)}

    async def command(self, cmd, arg=None, value=None):
        c = self.cfg
        if cmd == "pause":
            self.paused, msg = True, "⏸ Pausiert – keine neuen Käufe"
        elif cmd == "resume":
            self.paused, msg = False, "▶️ Läuft"
        elif cmd == "live":
            if not c.PUMPPORTAL_API_KEY:
                msg = "❌ Für Live fehlt der PumpPortal-Key in Render"
            else:
                c.MODE = "live"
                ok = [SOURCES[s] for s in SOURCES if self.st(s, "paper").passed(c)]
                msg = ("🟢 LIVE: " + (", ".join(ok) + " handeln jetzt echt." if ok
                                      else "noch keine Quelle hat den Papier-Test bestanden – alles bleibt Papier."))
        elif cmd == "paper":
            c.MODE, msg = "paper", "📝 Nur Papier"
        elif cmd == "sell":
            frac = max(0.01, min(1.0, float(value or 100) / 100))
            hit = [t for t in self.trades.values() if arg in (None, "all") or t.mint == arg]
            for t in hit:
                if t.pending:
                    self.trades.pop(t.mint, None)
                    if t.mode == "paper":
                        self.paper_bal += t.sol_in
                else:
                    await self.sell(t, frac, f"manuell {round(frac * 100)}%", t.last_mc, time.time())
            msg = (f"Verkauft {round(frac * 100)}% ({len(hit)})" if hit else "Keine offene Position")
        elif cmd == "buy":
            d = value if isinstance(value, dict) else {}
            co = await self.coin_for(str(arg)) if arg else None
            if not co:
                msg = "❌ Coin nicht gefunden (nur pump.fun-Coins auf der Bonding Curve)"
            else:
                ex = d.get("ex") or c.DEFAULT_EXIT
                params = None
                if ex == "eigen":
                    params = lab.custom_exit(float(d.get("tp", 100)), float(d.get("sl", 30)), float(d.get("tpf", 0.5)))
                elif ex not in lab.EXITS:
                    ex = "schnell"
                msg = await self.open_trade(co, "manual", ex if ex in lab.EXITS else "manuell",
                                            "Manueller Kauf · " + (params["name"] if params else lab.EXITS[ex]["name"]),
                                            sol=float(d.get("sol") or c.BUY_SOL), params=params)
        elif cmd == "track":
            co = await self.coin_for(str(arg).strip())
            msg = f"✔️ {co.symbol} wird verfolgt" if co else "❌ Kein pump.fun-Coin auf der Curve gefunden"
        elif cmd == "wallet_add":
            d = value if isinstance(value, dict) else {}
            w = str(arg).strip()
            if not (32 <= len(w) <= 44):
                msg = "❌ Ungültige Wallet-Adresse"
            else:
                self.my_wallets = [x for x in self.my_wallets if x["w"] != w] + [
                    {"w": w, "label": (d.get("label") or "")[:20], "sol": float(d.get("sol") or 0.02),
                     "ex": d.get("ex") if d.get("ex") in lab.EXITS else "sicher", "on": True}]
                self._ws_reconnect = True
                msg = f"✔️ Wallet {w[:4]}…{w[-4:]} wird kopiert"
        elif cmd == "wallet_del":
            self.my_wallets = [x for x in self.my_wallets if x["w"] != arg]
            self._ws_reconnect, msg = True, "Wallet entfernt"
        elif cmd == "wallet_toggle":
            for x in self.my_wallets:
                if x["w"] == arg:
                    x["on"] = not x.get("on", True)
            self._ws_reconnect, msg = True, "Gespeichert"
        elif cmd == "snipe_set":
            d = value if isinstance(value, dict) else {}
            if "sol" in d:
                self.snipe["sol"] = max(0.001, float(d["sol"]))
            if "max_hour" in d:
                self.snipe["max_hour"] = max(1, int(float(d["max_hour"])))
            if "on" in d:
                self.snipe["on"] = bool(d["on"])
            msg = "🎯 Sniper " + ("AN" if self.snipe["on"] else "aus")
        elif cmd == "reset_paper":
            self.paper_bal = c.PAPER_START_SOL
            msg = f"Papier-Konto auf {c.PAPER_START_SOL:g} SOL zurückgesetzt"
        elif cmd == "set":
            try:
                val = c.set_value(str(arg), str(value))
                msg = f"✔️ {META.get(str(arg).upper(), ('', str(arg)))[1]} = {val}"
                if str(arg).upper().startswith("SMART_MIN"):
                    self.rank_wallets()
                    self._ws_reconnect = True
            except (KeyError, ValueError) as e:
                msg = f"❌ {e}"
        elif cmd == "reset_stats":
            self.stats, self.closed, msg = {}, [], "Statistik zurückgesetzt"
        else:
            msg = "Unbekannter Befehl"
        await self.event("cmd", msg, push=False)
        await self.save()
        return msg

    async def start_web(self):
        def ok(r):
            return bool(self.cfg.APP_PASSWORD) and r.headers.get("X-Pass") == self.cfg.APP_PASSWORD

        async def page(_r):
            return web.FileResponse(os.path.join(HERE, "app.html"), headers={"Cache-Control": "no-cache"})

        async def health(_r):
            return web.json_response({"ok": True})

        async def state(r):
            return web.json_response(self.view()) if ok(r) else web.json_response({"error": "auth"}, status=401)

        async def cmd(r):
            if not ok(r):
                return web.json_response({"error": "auth"}, status=401)
            b = await r.json()
            msg = await self.command(b.get("cmd", ""), b.get("arg"), b.get("value"))
            return web.json_response({"msg": msg, "state": self.view()})

        async def coin(r):
            if not ok(r):
                return web.json_response({"error": "auth"}, status=401)
            co = self.coins.get(r.query.get("m", ""))
            if not co:
                return web.json_response({"error": "nicht verfolgt"}, status=404)
            if co.meta is None and co.uri:
                co.meta = {}
                async def load_meta(x=co):
                    x.meta = await fetch_meta(self.session, x.uri) or {}
                asyncio.get_running_loop().create_task(load_meta())
            t = self.trades.get(co.mint)
            an = None
            if not co.external and co.flow.buys:
                f = brain.features(co, time.time(), {co.dev: co.dev_prev})
                w = (self.brain_rep or {}).get("weights")
                thr = (self.brain_rep or {}).get("thr") or brain.PRIOR_THR
                sc, why = brain.analyse(f, w)
                an = {"pct": brain.to_pct(sc, thr), "why": why, "f": f, "learned": bool(w),
                      "at_buy": co.pct}
            return web.json_response({"an": an, "m": co.mint, "s": co.symbol, "n": co.name, "age": int(co.age()),
                                      "ext": co.external, "mc": round(co.mc, 2), "peak": round(co.peak, 2),
                                      "dev": co.dev_sol, "fl": round(co.inflow(20), 2), "d1": round(co.chg(60), 1),
                                      "chg": round(co.chg(10 ** 9), 1), "pts": co.rel()[-240:],
                                      "meta": co.meta or {}, "sol_usd": self.sol_usd,
                                      "pos": {"pnl": round(t.pnl_pct(), 1), "sol": t.sol_in, "rest": round(t.remaining * 100),
                                              "pending": t.pending, "mode": t.mode} if t else None})

        async def manifest(_r):
            return web.json_response({"name": "Trench", "short_name": "Trench", "start_url": "/",
                                      "display": "standalone", "background_color": "#0a0b0d",
                                      "theme_color": "#0a0b0d",
                                      "icons": [{"src": "/icon.png", "sizes": "180x180", "type": "image/png"}]})

        async def icon(_r):
            return web.Response(body=base64.b64decode(ICON_B64), content_type="image/png")

        app = web.Application()
        app.router.add_get("/", page)
        app.router.add_get("/health", health)
        app.router.add_get("/api/state", state)
        app.router.add_post("/api/cmd", cmd)
        app.router.add_get("/api/coin", coin)
        app.router.add_get("/manifest.json", manifest)
        app.router.add_get("/icon.png", icon)
        runner = web.AppRunner(app)
        await runner.setup()
        await web.TCPSite(runner, "0.0.0.0", int(os.getenv("PORT", "10000"))).start()


if __name__ == "__main__":
    asyncio.run(Bot().run())
