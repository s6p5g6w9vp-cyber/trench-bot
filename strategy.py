"""Reine Logik ohne Netzwerk: Coin-Zustand, Einstieg, Ausstieg, Statistik."""
import time
from dataclasses import dataclass, field


class TokenWatch:
    def __init__(self, create_msg, now=None):
        m = create_msg
        self.mint = m.get("mint")
        self.name = m.get("name", "?")
        self.symbol = m.get("symbol", "?")
        self.dev = m.get("traderPublicKey")
        self.curve = m.get("bondingCurveKey")
        self.dev_buy_sol = float(m.get("solAmount") or 0)
        self.created = now if now is not None else time.time()
        self.socials = {}
        # Marktdaten (DexScreener)
        self.has_data = False
        self.mcap = 0.0
        self.peak_mcap = 0.0
        self.buys5 = self.sells5 = 0
        self.vol5 = 0.0
        self.chg5 = 0.0
        self.last_data = 0.0
        self.dex_ok = False            # Kauf/Verkauf-Zahlen von DexScreener vorhanden
        # Bonding Curve (Früheinstieg)
        self.mc_sol = 0.0
        self.peak_mc_sol = 0.0
        self.real_sol = 0.0
        self.samples = []              # (zeit, mc_sol, real_sol)
        self.curve_t = 0.0
        # Holder (Helius, optional)
        self.holders = None
        self.top_pct = None
        self.holders_at = 0.0
        self.holder_hist = []          # letzte Messungen (gegen Datenfehler)
        self.x_mentions = None

    def update_market(self, pair, now=None):
        now = now if now is not None else time.time()
        mc = float(pair.get("marketCap") or pair.get("fdv") or 0)
        if mc <= 0:
            return
        self.has_data = True
        self.dex_ok = True
        if not self.curve_t or now - self.curve_t > 8:   # Curve-Preis ist aktueller
            self.mcap = mc
            self.peak_mcap = max(self.peak_mcap, mc)
        t5 = (pair.get("txns") or {}).get("m5") or {}
        self.buys5 = int(t5.get("buys") or 0)
        self.sells5 = int(t5.get("sells") or 0)
        self.vol5 = float((pair.get("volume") or {}).get("m5") or 0)
        self.chg5 = float((pair.get("priceChange") or {}).get("m5") or 0)
        self.last_data = now

    def update_curve(self, mc_sol, real_sol, sol_usd, now=None):
        now = now if now is not None else time.time()
        self.mc_sol = mc_sol
        self.peak_mc_sol = max(self.peak_mc_sol, mc_sol)
        self.real_sol = real_sol
        self.samples = (self.samples + [(now, mc_sol, real_sol)])[-40:]
        self.curve_t = now
        if sol_usd:
            self.mcap = mc_sol * sol_usd
            self.peak_mcap = max(self.peak_mcap, self.mcap)
            self.has_data = True
            self.last_data = now

    def inflow_since(self, seconds, now=None):
        """SOL, die in den letzten `seconds` netto in die Curve geflossen sind."""
        now = now if now is not None else time.time()
        old = [s for s in self.samples if now - s[0] >= seconds]
        if not old or not self.samples:
            return None
        return self.samples[-1][2] - old[-1][2]

    def set_holders(self, count, top_pct, now=None):
        self.holder_hist = (self.holder_hist + [count])[-3:]
        self.holders = count
        self.top_pct = top_pct
        self.holders_at = now if now is not None else time.time()

    def age(self, now=None):
        return (now if now is not None else time.time()) - self.created

    def card(self):
        return {"mint": self.mint, "symbol": self.symbol, "name": self.name,
                "age": int(self.age()), "mcap": round(self.mcap), "buys5": self.buys5,
                "sells5": self.sells5, "vol5": round(self.vol5), "chg5": round(self.chg5, 1),
                "holders": self.holders, "mc_sol": round(self.mc_sol, 1),
                "inflow": round(max(self.real_sol - self.dev_buy_sol, 0), 2), "top": None if self.top_pct is None else round(self.top_pct, 1),
                "x": bool(self.socials.get("twitter"))}


def prefilter(create_msg, socials, cfg):
    if float(create_msg.get("solAmount") or 0) > cfg.DEV_BUY_MAX_SOL:
        return False, "Dev-Kauf zu groß"
    if cfg.REQUIRE_SOCIALS and not socials:
        return False, "keine Socials"
    if cfg.REQUIRE_TWITTER and not socials.get("twitter"):
        return False, "kein X-Link"
    return True, "ok"


def entry_check(w, cfg, now=None):
    fails = []
    if not w.has_data:
        return False, ["noch keine Daten"]
    if w.age(now) < cfg.MIN_AGE_S:
        fails.append("zu jung")
    if not (cfg.MIN_MCAP_USD <= w.mcap <= cfg.MAX_MCAP_USD):
        fails.append(f"MC ${w.mcap:,.0f}")
    if w.buys5 < cfg.MIN_BUYS_5M:
        fails.append(f"Käufe {w.buys5}")
    if w.buys5 / max(w.sells5, 1) < cfg.MIN_BUY_SELL_RATIO:
        fails.append("Käufe/Verkäufe")
    if w.vol5 < cfg.MIN_VOL_5M_USD:
        fails.append(f"Volumen ${w.vol5:,.0f}")
    if w.chg5 < cfg.MIN_CHANGE_5M_PCT:
        fails.append(f"5m {w.chg5:+.0f}%")
    if w.chg5 > cfg.MAX_CHANGE_5M_PCT:
        fails.append(f"überhitzt {w.chg5:+.0f}%")
    if w.peak_mcap and w.mcap < w.peak_mcap * (1 - cfg.MAX_DRAWDOWN_FROM_PEAK):
        fails.append("fällt vom Hoch")
    if w.holders is not None and w.holders < cfg.MIN_HOLDERS:
        fails.append(f"Holder {w.holders}")
    if w.top_pct is not None and w.top_pct > cfg.MAX_TOP_HOLDER_PCT:
        fails.append(f"Top-Holder {w.top_pct:.0f}%")
    return not fails, fails


def snipe_check(m, socials, dev_launches, cfg):
    """Entscheidung direkt beim Launch, nur mit den Launch-Daten. Rückgabe (kaufen?, gründe)."""
    fails = []
    dev_sol = float(m.get("solAmount") or 0)
    if not (cfg.SNIPE_DEV_MIN_SOL <= dev_sol <= cfg.SNIPE_DEV_MAX_SOL):
        fails.append(f"Dev-Kauf {dev_sol:.2f}")
    if dev_launches > cfg.SNIPE_MAX_DEV_LAUNCHES:
        fails.append(f"Serien-Dev ({dev_launches} Coins)")
    if cfg.SNIPE_REQUIRE_X and not socials.get("twitter"):
        fails.append("kein X-Link")
    if cfg.SNIPE_REQUIRE_TELEGRAM_OR_WEB and not (socials.get("telegram") or socials.get("website")):
        fails.append("nur X")
    name = (m.get("name") or "") + (m.get("symbol") or "")
    if not name.strip() or len(m.get("symbol") or "") > 12:
        fails.append("Name")
    return not fails, fails


def snipe_confirm_check(w, cfg, now=None):
    """Bestätigung nach dem Launch: Dev hat nicht verkauft, andere kaufen nach, kein Absturz.
    Rückgabe (kaufen?, verwerfen?, gründe)."""
    now = now if now is not None else time.time()
    age = w.age(now)
    # Dev-Dump während der Beobachtung -> sofort verwerfen
    for (_, _, a), (_, _, b) in zip(w.samples, w.samples[1:]):
        if w.dev_buy_sol > 0 and a - b >= max(0.5, cfg.RUG_DEV_SHARE * w.dev_buy_sol):
            return False, True, ["Dev-Dump"]
    if age > cfg.SNIPE_CONFIRM_MAX_S:
        return False, True, ["Bestätigung zu spät"]
    fails = []
    if age < cfg.SNIPE_CONFIRM_S:
        fails.append("warte")
    if not w.samples:
        fails.append("keine Daten")
        return False, False, fails
    others = w.real_sol - w.dev_buy_sol
    if others < cfg.SNIPE_MIN_OTHERS_SOL:
        fails.append(f"Nachkäufer {others:.1f} SOL")
    if w.peak_mc_sol and w.mc_sol < w.peak_mc_sol * (1 - cfg.SNIPE_MAX_DROP):
        fails.append("fällt")
    return not fails, False, fails


def entry_check_early(w, cfg, now=None):
    """Früheinstieg: Geld fließt schnell rein, Market Cap ist aber erst wenig gestiegen."""
    now = now if now is not None else time.time()
    fails = []
    if not w.samples:
        return False, ["noch keine Curve-Daten"]
    age = w.age(now)
    if age < cfg.EARLY_MIN_AGE_S:
        fails.append("zu jung")
    if age > cfg.EARLY_MAX_AGE_S:
        fails.append("zu alt")
    if not (cfg.EARLY_MIN_MC_SOL <= w.mc_sol <= cfg.EARLY_MAX_MC_SOL):
        fails.append(f"MC {w.mc_sol:.0f} SOL")
    community = w.real_sol - w.dev_buy_sol
    if community < cfg.EARLY_MIN_INFLOW_SOL:
        fails.append(f"Zufluss {community:.1f} SOL")
    recent = w.inflow_since(12, now)
    if recent is None or recent < cfg.EARLY_INFLOW_15S_SOL:
        fails.append("kein frischer Zufluss")
    if w.peak_mc_sol and w.mc_sol < w.peak_mc_sol * (1 - cfg.EARLY_MAX_DROP):
        fails.append("fällt vom Hoch")
    last = [s[1] for s in w.samples[-4:]]
    if len(last) >= 3 and sum(1 for a, b in zip(last, last[1:]) if b < a * 0.99) > 1:
        fails.append("unruhig")
    if w.holders is not None and w.holders < cfg.EARLY_MIN_HOLDERS:
        fails.append(f"Holder {w.holders}")
    if w.top_pct is not None and w.top_pct > cfg.EARLY_MAX_TOP_PCT:
        fails.append(f"Top-Holder {w.top_pct:.0f}%")
    return not fails, fails


@dataclass
class Position:
    mint: str
    symbol: str
    mode: str
    opened: float
    entry_mcap: float
    sol_in: float
    remaining: float = 1.0
    peak_mcap: float = 0.0
    peak_holders: int = 0
    last_mcap: float = 0.0
    tp1_done: bool = False
    tp2_done: bool = False
    closing: bool = False
    closed_at: float = 0.0
    sell_fails: int = 0
    curve: str = ""                 # Bonding-Curve-Adresse (Preis direkt von der Blockchain)
    pending: bool = False           # Sniper: Einstiegskurs = erster echter Kurs NACH dem Kauf
    fill_t: float = 0.0             # Zeitpunkt der Füllung (Regeln werten nur Kurse danach)
    kind: str = ""                  # snipe | early | dex | auto
    ex: str = ""                    # Ausstiegs-Set (Lern-Modus)
    sells: list = field(default_factory=list)
    log: list = field(default_factory=list)

    def pnl_pct(self, mcap=None):
        mc = mcap if mcap is not None else self.last_mcap
        return (mc / self.entry_mcap - 1) * 100 if self.entry_mcap and mc else 0.0

    def realized(self):
        return sum(s["est"] for s in self.sells)

    def to_dict(self):
        d = dict(self.__dict__)
        d["log"] = self.log[-5:]
        return d

    @classmethod
    def from_dict(cls, d):
        return cls(**{k: v for k, v in d.items() if k in cls.__dataclass_fields__})


def exit_check(p, w, cfg, now=None):
    """(anteil_der_restposition 0..1, grund). Reihenfolge = Priorität."""
    now = now if now is not None else time.time()
    mc = w.mcap if w and w.has_data else p.last_mcap
    if not mc:
        return 0.0, None
    p.last_mcap = mc
    p.peak_mcap = max(p.peak_mcap or mc, mc)
    pnl = p.pnl_pct(mc)
    held = now - p.opened

    # 1) Rug-/Dev-Dump-Erkennung (Werte von 2 aufeinanderfolgenden Curve-Messungen)
    if w and len(w.samples) >= 2 and w.samples[-2][0] >= (p.fill_t or p.opened):
        (_, mc0, r0), (_, mc1, r1) = w.samples[-2], w.samples[-1]
        out = r0 - r1
        # Abfluss in Höhe des Dev-Kaufs = Dev verkauft (nur, wenn es für die Curve auch groß ist)
        dev_dump = (w.dev_buy_sol > 0 and out >= max(0.5, cfg.RUG_DEV_SHARE * w.dev_buy_sol)
                    and r0 > 0 and out / r0 >= 0.15)
        crash = mc0 > 0 and (mc0 - mc1) / mc0 * 100 >= cfg.RUG_PRICE_DROP_PCT
        if dev_dump or crash:
            drop = (mc0 - mc1) / mc0 * 100 if mc0 else 0
            why = f"Großverkauf −{out:.1f} SOL" if dev_dump else f"Crash −{drop:.0f}% in 1 Messung"
            return 1.0, f"{why} ({pnl:+.0f}%)"
    # 2) Harter Stop
    if pnl <= -cfg.STOP_LOSS_PCT:
        return 1.0, f"Stop-Loss {pnl:.0f}%"
    # 3) Nach TP1: Rest nie wieder ins Minus
    if p.tp1_done and cfg.BREAKEVEN_AFTER_TP1 and pnl <= 0:
        return 1.0, "Break-even nach TP1"
    # 4) Holder-Einbruch (nicht bei Snipes: dort zu früh/zu ungenau)
    if w and w.holders is not None and p.kind != "snipe":
        recent = w.holder_hist[-cfg.HOLDER_CONFIRM_READS:]
        limit = p.peak_holders * (1 - cfg.HOLDER_DROP_PCT / 100)
        if (p.peak_holders and len(recent) >= cfg.HOLDER_CONFIRM_READS
                and all(h < limit and p.peak_holders - h >= cfg.HOLDER_DROP_MIN for h in recent)):
            return 1.0, f"Holder fallen {p.peak_holders}→{w.holders}"
        if len(recent) >= 2:
            p.peak_holders = max(p.peak_holders, min(recent))
    # 5) Gewinne staffeln
    if not p.tp1_done and pnl >= cfg.TP1_PCT:
        return cfg.TP1_SELL_FRACTION, f"TP1 +{pnl:.0f}%"
    if p.tp1_done and not p.tp2_done and pnl >= cfg.TP2_PCT:
        return cfg.TP2_SELL_FRACTION, f"TP2 +{pnl:.0f}%"
    if p.tp1_done and mc < p.peak_mcap * (1 - cfg.TRAIL_AFTER_TP1_PCT / 100):
        return 1.0, f"Trailing ({pnl:+.0f}%)"
    # 6) Zeit
    if p.kind in ("snipe", "auto", "copy") and not p.tp1_done and held >= cfg.SNIPE_FAIL_AFTER_S \
            and pnl < cfg.SNIPE_FAIL_MIN_PNL_PCT:
        return 1.0, f"Snipe läuft nicht ({pnl:+.0f}%)"
    if held >= cfg.MAX_HOLD_S and pnl < cfg.MAX_HOLD_MIN_PNL_PCT:
        return 1.0, f"Zeit um ({pnl:+.0f}%)"
    if w and w.dex_ok and held > 180 and w.buys5 + w.sells5 < cfg.DEAD_MIN_TRADES_5M:
        return 1.0, f"Kein Handel mehr ({pnl:+.0f}%)"
    return 0.0, None


def sell_value(p, part, mc, cfg):
    """Geschätzter SOL-Erlös für einen Anteil der Ursprungsposition, nach Kosten."""
    gross = p.sol_in * part * (mc / p.entry_mcap if p.entry_mcap else 0)
    c = (cfg.PAPER_FEE_PCT_PER_SIDE + cfg.PAPER_SLIPPAGE_PCT_PER_SIDE) / 100
    return max(gross * (1 - c) * (1 - c) - cfg.PRIORITY_FEE_SOL, 0.0)


class Stats:
    def __init__(self, d=None):
        d = d or {}
        self.trades = d.get("trades", 0)
        self.wins = d.get("wins", 0)
        self.gross_win = d.get("gross_win", 0.0)
        self.gross_loss = d.get("gross_loss", 0.0)
        self.history = d.get("history", [])

    def add(self, pnl_sol):
        self.trades += 1
        if pnl_sol > 0:
            self.wins += 1
            self.gross_win += pnl_sol
        else:
            self.gross_loss += -pnl_sol
        self.history = (self.history + [round(pnl_sol, 5)])[-30:]

    @property
    def net(self):
        return self.gross_win - self.gross_loss

    @property
    def profit_factor(self):
        if self.gross_loss > 0:
            return self.gross_win / self.gross_loss
        return 99.0 if self.gross_win > 0 else 0.0

    @property
    def winrate(self):
        return 100.0 * self.wins / self.trades if self.trades else 0.0

    def passed(self, cfg):
        return (self.trades >= cfg.GATE_MIN_TRADES and self.net > 0
                and self.profit_factor >= cfg.GATE_MIN_PROFIT_FACTOR)

    def to_dict(self):
        return {"trades": self.trades, "wins": self.wins, "gross_win": round(self.gross_win, 6),
                "gross_loss": round(self.gross_loss, 6), "history": self.history}

    def view(self):
        return dict(self.to_dict(), net=round(self.net, 5), pf=round(min(self.profit_factor, 99), 2),
                    winrate=round(self.winrate))

    def summary(self):
        return (f"{self.trades} Trades | Winrate {self.winrate:.0f}% | "
                f"PF {self.profit_factor:.2f} | Netto {self.net:+.4f} SOL")
