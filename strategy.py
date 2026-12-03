"""Die Handelsregeln – reine Funktionen, damit sie sich leicht testen lassen."""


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


def entry(cfg, start, now, dev_holds=True, socials=None):
    """Nach der Beobachtungszeit: Grund gegen einen Kauf (str) oder None = kaufen.

    start/now: Curve beim Launch und jetzt.
    """
    if now is None:
        return "Curve nicht lesbar"
    if now.complete:
        return "Curve schon abgeschlossen"
    if now.mc > cfg.MAX_MC_SOL:
        return f"Market Cap {now.mc:.0f} SOL > {cfg.MAX_MC_SOL:g}"
    rise = (now.mc / start.mc - 1) * 100 if start and start.mc else 0.0
    if cfg.WATCH_SECONDS > 0 and rise < cfg.MIN_RISE_PCT:
        return f"nur {rise:+.0f} % gestiegen (< {cfg.MIN_RISE_PCT:g} %)"
    if cfg.CHECK_DEV_HOLDS and not dev_holds:
        return "Dev hat verkauft"
    if cfg.REQUIRE_SOCIALS and not socials:
        return "keine Socials"
    return None


class Exit:
    """Merkt sich das Hoch eines Trades und entscheidet, wann verkauft wird."""

    def __init__(self, cfg):
        self.cfg = cfg
        self.peak = 0.0

    def check(self, pnl_pct, held_s):
        """pnl_pct: aktueller Gewinn in % (nach Gebühren). → Verkaufsgrund oder None."""
        c = self.cfg
        self.peak = max(self.peak, pnl_pct)
        if pnl_pct >= c.TAKE_PROFIT_PCT:
            return f"Take-Profit {pnl_pct:+.0f} %"
        if pnl_pct <= -c.STOP_LOSS_PCT:
            return f"Stop-Loss {pnl_pct:+.0f} %"
        if self.peak >= c.TRAIL_START_PCT:
            # Abstand zum Hoch in Kurs-Prozent
            drop = (1 - (1 + pnl_pct / 100) / (1 + self.peak / 100)) * 100
            if drop >= c.TRAIL_PCT:
                return f"Trailing-Stop {pnl_pct:+.0f} % (Hoch {self.peak:+.0f} %)"
        if held_s >= c.MAX_HOLD_SECONDS:
            return f"Zeitlimit {pnl_pct:+.0f} %"
        return None
