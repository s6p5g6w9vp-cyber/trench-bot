"""Handelsregeln und Coin-Merkmale – reine Funktionen, damit sie sich testen und simulieren lassen."""
import json
from dataclasses import asdict, dataclass, fields

SUPPLY = 1_000_000_000
EARLY_S = 2.0          # Käufe in den ersten 2 s = Sniper/Bundles
CLEAN_EARLY = 3        # „sauber“: höchstens so viele Früh-Käufer …
LATE_AGE = 300          # ab hier: „später Einstieg“ – nur Coins, die so lange überlebt haben
LATE_MIN_MC = 60.0     # …und dann mind. diese Market Cap (SOL) haben (sonst nicht weiter aufgezeichnet)
PATH_MAX = 600         # so viele Trades je Coin für die Simulation merken
CLEAN_TOP = 10.0       # … und kein Halter (außer Dev) mit mehr als 10 % der Tokens


class Flow:
    """Live-Handelsdaten eines Coins (aus dem Handelsstrom)."""
    __slots__ = ("buys", "sells", "vb", "vs", "buyers", "got", "first", "path", "hold", "early", "dev_sold", "last_mc", "last_t",
                 "last_vs", "last_vt")

    def __init__(self):
        self.buys = self.sells = 0
        self.vb = self.vs = 0.0
        self.buyers = {}          # Wallet -> ausgegebene SOL (ohne Dev)
        self.got = {}             # Wallet -> durch Verkäufe erhaltene SOL (ohne Dev)
        self.first = {}           # Wallet -> Sekunden nach Launch beim ersten Kauf (ohne Dev)
        self.path = []            # [Sekunden nach Launch, Market Cap] jedes Trades (für trade-genaue Simulation)
        self.hold = {}
        self.early = set()
        self.dev_sold = False
        self.last_mc = 0.0
        self.last_t = 0.0
        self.last_vs = self.last_vt = 0.0      # Bonding-Curve nach dem letzten Trade (spart eine RPC-Abfrage)

    def add(self, ev, t0, dev):
        u = ev["user"]
        if ev["buy"]:
            self.buys += 1
            self.vb += ev["sol"]
            self.hold[u] = self.hold.get(u, 0.0) + ev["tokens"]
            if u != dev:
                self.buyers[u] = self.buyers.get(u, 0.0) + ev["sol"]
                self.first.setdefault(u, ev["t"] - t0)
                if ev["t"] - t0 <= EARLY_S:
                    self.early.add(u)
        else:
            self.sells += 1
            self.vs += ev["sol"]
            self.hold[u] = max(0.0, self.hold.get(u, 0.0) - ev["tokens"])
            if u == dev:
                self.dev_sold = True
            else:
                self.got[u] = self.got.get(u, 0.0) + ev["sol"]
        self.last_mc, self.last_t = ev["mc"], ev["t"]
        if ev.get("v_sol") and ev.get("v_tok"):
            self.last_vs, self.last_vt = ev["v_sol"], ev["v_tok"]
        pt = (round(ev["t"] - t0, 2), round(ev["mc"], 3))
        if self.path and pt[0] - self.path[-1][0] < (0.25 if pt[0] < LATE_AGE else 2.0):
            self.path[-1] = pt                      # mehrere Trades im selben Moment → letzter Kurs zählt
        elif len(self.path) < PATH_MAX:
            self.path.append(pt)

    def snapshot(self, dev, is_smart=None):
        top = max((v for w, v in self.hold.items() if w != dev), default=0.0) / SUPPLY * 100
        vol = self.vb + self.vs
        smart = sum(1 for w in self.buyers if is_smart(w)) if is_smart else 0
        return {"flow": 1, "buyers": len(self.buyers), "bp": round(self.vb / vol, 3) if vol else 0.0,
                "early": len(self.early), "top": round(top, 2), "sells": self.sells, "dev_sold": self.dev_sold,
                "smart": smart}


NO_FLOW = {"flow": 0, "buyers": 0, "bp": 0.0, "early": 0, "top": 0.0, "sells": 0, "dev_sold": False, "smart": 0}


@dataclass(frozen=True)
class Rule:
    age: int            # Einstieg x Sekunden nach dem Launch (0 = sofort)
    min_rise: float     # Market Cap seit Launch mind. +x % …
    max_rise: float     # … aber höchstens +x % (keine Spitzen kaufen)
    max_mc: float       # Market Cap höchstens x SOL
    dev: bool           # nur wenn der Dev noch hält
    trend: bool         # Kurs jetzt höher als bei halber Beobachtungszeit
    min_buyers: int     # mind. x verschiedene Käufer (ohne Dev)
    min_bp: float       # Kaufdruck: Anteil Kauf-Volumen mind. x
    clean: bool         # keine Bundles/Sniper-Häufung, kein Großhalter
    sl: float           # Stop-Loss −x %
    tp: float           # Take-Profit +x %
    trail: float        # Trailing-Stop x % unter dem Hoch (0 = aus) …
    trail_start: float  # … aktiv ab +x % Gewinn
    hold: int           # spätestens nach x Sekunden verkaufen
    min_smart: int = 0  # mind. x „Smart-Money“-Wallets (früher oft im Gewinn) haben gekauft

    def text(self):
        p = [f"{self.age} s nach Launch" if self.age < 120 else f"{self.age // 60} Min nach Launch", f"Kurs +{self.min_rise:g} … +{self.max_rise:g} %", f"MC ≤ {self.max_mc:g} SOL"]
        if self.min_buyers:
            p.append(f"≥ {self.min_buyers} Käufer")
        if self.min_bp:
            p.append(f"Kaufdruck ≥ {round(self.min_bp * 100)} %")
        if self.min_smart:
            p.append(f"≥ {self.min_smart} Smart-Money")
        if self.clean:
            p.append("keine Bundles/Großhalter")
        if self.trend:
            p.append("Kurs steigt noch")
        if self.dev:
            p.append("Dev hält")
        p.append(f"SL −{self.sl:g} %")
        p.append(f"TP +{self.tp:g} %")
        if self.trail:
            p.append(f"Trailing −{self.trail:g} % ab +{self.trail_start:g} %")
        p.append(f"max. {self.hold} s")
        return " · ".join(p)

    def to_dict(self):
        return asdict(self)

    def key(self):
        return json.dumps(asdict(self), sort_keys=True)

    def entry_key(self):
        """Nur der Einstiegs-Teil – gesperrt wird immer der ganze Einstieg, nicht nur eine Ausstiegs-Variante."""
        d = asdict(self)
        for k in ("sl", "tp", "trail", "trail_start", "hold"):
            d.pop(k)
        return json.dumps(d, sort_keys=True)

    @classmethod
    def from_dict(cls, d):
        names = {f.name for f in fields(cls)}
        base = asdict(manual_rule(None))
        base.update({k: v for k, v in (d or {}).items() if k in names})
        return cls(**base)


def manual_rule(cfg):
    """Regel aus den Einstellungen (wenn AUTO_TUNE aus ist)."""
    if cfg is None:
        return Rule(10, 10, 150, 60, True, False, 0, 0.0, False, 20, 60, 15, 25, 300, 0)
    return Rule(cfg.WATCH_SECONDS, cfg.MIN_RISE_PCT, cfg.MAX_RISE_PCT, cfg.MAX_MC_SOL, cfg.CHECK_DEV_HOLDS,
                False, cfg.MIN_BUYERS, cfg.MIN_BUY_PRESSURE, cfg.CLEAN_ONLY, cfg.STOP_LOSS_PCT,
                cfg.TAKE_PROFIT_PCT, cfg.TRAIL_PCT, cfg.TRAIL_START_PCT, cfg.MAX_HOLD_SECONDS, cfg.MIN_SMART)


def snipe_rule(cfg):
    """Sofort-Sniper: sofort beim Launch kaufen, kein Filter auf Kurs/Käufer, schneller Ausstieg."""
    return Rule(age=0, min_rise=-100, max_rise=1e9, max_mc=1e9, dev=False, trend=False, min_buyers=0,
                min_bp=0.0, clean=False, sl=cfg.SNIPE_SL, tp=cfg.SNIPE_TP, trail=cfg.SNIPE_TRAIL,
                trail_start=cfg.SNIPE_TRAIL_START,
                hold=int(cfg.SNIPE_HOLD))


def prefilter(cfg, launch):
    """Sofort beim Launch: Grund zum Ignorieren (str) oder None."""
    text = f"{launch['name']} {launch['symbol']}".lower()
    for w in cfg.blacklist:
        if w in text:
            return f"Blacklist-Wort „{w}“"
    if launch["dev_sol"] < cfg.DEV_BUY_MIN_SOL:
        return f"Dev-Kauf {launch['dev_sol']:.2f} SOL zu klein"
    if launch["dev_sol"] > cfg.DEV_BUY_MAX_SOL:
        return f"Dev-Kauf {launch['dev_sol']:.2f} SOL zu groß"
    if launch["start"] is None:
        return "keine Curve-Daten"
    return None


def entry(rule, start_mc, mc, complete=False, dev_ok=True, mid_mc=None, f=None):
    """Grund gegen einen Kauf (str) oder None = kaufen. Live UND in der Simulation (siehe learn.entry_mask)."""
    f = f or NO_FLOW
    if mc is None:
        return "Curve nicht lesbar"
    if complete:
        return "Curve schon abgeschlossen"
    if mc > rule.max_mc:
        return f"Market Cap {mc:.0f} SOL > {rule.max_mc:g}"
    if rule.age >= LATE_AGE and mc < LATE_MIN_MC:
        return f"Market Cap {mc:.0f} SOL zu klein für späten Einstieg"
    rise = (mc / start_mc - 1) * 100 if start_mc else 0.0
    if rule.age > 0 and rise < rule.min_rise:
        return f"nur {rise:+.0f} % gestiegen"
    if rise > rule.max_rise:
        return f"schon {rise:+.0f} % gestiegen (Spitze)"
    if rule.trend and mid_mc and mc <= mid_mc:
        return "Kurs steigt nicht mehr"
    if rule.dev and not dev_ok:
        return "Dev hat verkauft"
    if (rule.min_buyers or rule.min_bp or rule.clean or rule.min_smart) and not f["flow"]:
        return "keine Handelsdaten"
    if f["buyers"] < rule.min_buyers:
        return f"nur {f['buyers']} Käufer"
    if f["bp"] < rule.min_bp:
        return f"Kaufdruck nur {round(f['bp'] * 100)} %"
    if f.get("smart", 0) < rule.min_smart:
        return f"nur {f.get('smart', 0)} Smart-Money-Käufer"
    if rule.clean and (f["early"] > CLEAN_EARLY or f["top"] > CLEAN_TOP):
        return f"Bundle/Großhalter ({f['early']} Früh-Käufer, Top-Halter {f['top']:.0f} %)"
    return None


class Exit:
    """Merkt sich das Hoch eines Trades und entscheidet, wann verkauft wird."""

    def __init__(self, rule):
        self.r = rule
        self.peak = 0.0

    def check(self, pnl_pct, held_s):
        r = self.r
        self.peak = max(self.peak, pnl_pct)
        if pnl_pct >= r.tp:
            return f"Take-Profit {pnl_pct:+.0f} %"
        if pnl_pct <= -r.sl:
            return f"Stop-Loss {pnl_pct:+.0f} %"
        if r.trail and self.peak >= r.trail_start:
            drop = (1 - (1 + pnl_pct / 100) / (1 + self.peak / 100)) * 100
            if drop >= r.trail:
                return f"Trailing-Stop {pnl_pct:+.0f} % (Hoch {self.peak:+.0f} %)"
        if held_s >= r.hold:
            return f"Zeitlimit {pnl_pct:+.0f} %"
        return None
