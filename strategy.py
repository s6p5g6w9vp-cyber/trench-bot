"""Die Handelsregeln – reine Funktionen, damit sie sich leicht testen und simulieren lassen."""
from dataclasses import asdict, dataclass


@dataclass(frozen=True)
class Rule:
    age: int            # Einstieg x Sekunden nach dem Launch (0 = sofort)
    min_rise: float     # Market Cap seit Launch mind. +x %
    max_rise: float     # … aber höchstens +x % (keine Spitzen kaufen)
    max_mc: float       # Market Cap höchstens x SOL
    dev: bool           # nur wenn der Dev noch hält
    trend: bool         # Kurs jetzt höher als bei halber Beobachtungszeit (steigt noch)
    sl: float           # Stop-Loss −x %
    tp: float           # Take-Profit +x %
    trail: float        # Trailing-Stop: x % unter dem Hoch (0 = aus) …
    trail_start: float  # … aktiv ab +x % Gewinn
    hold: int           # spätestens nach x Sekunden verkaufen

    def text(self):
        p = [f"Einstieg {self.age} s nach Launch", f"Kurs +{self.min_rise:g} % bis +{self.max_rise:g} %",
             f"MC ≤ {self.max_mc:g} SOL"]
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


def manual_rule(cfg):
    """Regel aus den Einstellungen (wenn AUTO_TUNE aus ist)."""
    return Rule(cfg.WATCH_SECONDS, cfg.MIN_RISE_PCT, cfg.MAX_RISE_PCT, cfg.MAX_MC_SOL, cfg.CHECK_DEV_HOLDS,
                False, cfg.STOP_LOSS_PCT, cfg.TAKE_PROFIT_PCT, cfg.TRAIL_PCT, cfg.TRAIL_START_PCT,
                cfg.MAX_HOLD_SECONDS)


def prefilter(cfg, launch):
    """Sofort beim Launch: Grund zum Ignorieren (str) oder None, wenn der Coin interessant ist."""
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


def entry(rule, start_mc, mc, complete=False, dev_holds=True, mid_mc=None):
    """Grund gegen einen Kauf (str) oder None = kaufen. Wird live UND in der Simulation benutzt."""
    if mc is None:
        return "Curve nicht lesbar"
    if complete:
        return "Curve schon abgeschlossen"
    if mc > rule.max_mc:
        return f"Market Cap {mc:.0f} SOL > {rule.max_mc:g}"
    rise = (mc / start_mc - 1) * 100 if start_mc else 0.0
    if rule.age > 0 and rise < rule.min_rise:
        return f"nur {rise:+.0f} % gestiegen (< {rule.min_rise:g} %)"
    if rise > rule.max_rise:
        return f"schon {rise:+.0f} % gestiegen (Spitze, > {rule.max_rise:g} %)"
    if rule.trend and mid_mc and mc <= mid_mc:
        return "Kurs steigt nicht mehr"
    if rule.dev and not dev_holds:
        return "Dev hat verkauft"
    return None


class Exit:
    """Merkt sich das Hoch eines Trades und entscheidet, wann verkauft wird."""

    def __init__(self, rule):
        self.r = rule
        self.peak = 0.0

    def check(self, pnl_pct, held_s):
        """pnl_pct: aktueller Gewinn in % (nach Gebühren). → Verkaufsgrund oder None."""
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
