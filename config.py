"""Alle Einstellungen. Startwerte aus Render-Environment, danach in der App unter
"Einstellungen" änderbar (werden gespeichert)."""
import os
from dataclasses import dataclass, fields, asdict

SECRETS = {"PUMPPORTAL_API_KEY", "WALLET_PUBLIC_KEY", "TELEGRAM_TOKEN", "TELEGRAM_CHAT_ID",
           "HELIUS_API_KEY", "APP_PASSWORD", "MODE"}


def _conv(raw, cur):
    if isinstance(cur, bool):
        return str(raw).strip().lower() in ("1", "true", "yes", "ja", "on")
    if isinstance(cur, int):
        return int(float(raw))
    if isinstance(cur, float):
        return float(raw)
    return str(raw)


@dataclass
class Settings:
    # ---- Zugänge (nur in Render setzen) ----
    APP_PASSWORD: str = ""
    PUMPPORTAL_API_KEY: str = ""      # nur für echte Trades nötig (kostenlos erstellbar)
    WALLET_PUBLIC_KEY: str = ""       # Wallet des PumpPortal-Keys (für Kontostand)
    HELIUS_API_KEY: str = ""          # optional, kostenlos: Holder-Zahlen
    TELEGRAM_TOKEN: str = ""          # optional: Push + Speicher
    TELEGRAM_CHAT_ID: str = ""

    MODE: str = "paper"               # paper | live
    AUTO_LIVE: bool = False

    # ---- Einsatz & Risiko ----
    BUY_SOL: float = 0.02
    MAX_OPEN_POSITIONS: int = 3
    MAX_LOSSES_PER_DAY: int = 2
    PAPER_USES_DAY_LIMIT: bool = False
    MAX_DAILY_LOSS_SOL: float = 0.06
    SLIPPAGE_PCT: int = 20
    PRIORITY_FEE_SOL: float = 0.0005

    # ---- Vorfilter beim Launch ----
    DEV_BUY_MAX_SOL: float = 3.0
    REQUIRE_TWITTER: bool = True
    REQUIRE_SOCIALS: bool = True

    # ---- Einstiegs-Art ----
    ENTRY_MODE: str = "auto"          # auto = Lern-Modus | snipe | early | dex

    # ---- Smart Money (Copy-Trading, nur im Auto-Modus) ----
    SMART_ENABLED: bool = True
    SMART_EVERY_MIN: int = 60         # so oft neue Gewinner-Wallets suchen
    SMART_COINS_PER_RUN: int = 8      # je so viele Gewinner + Verlierer untersuchen
    SMART_MAX_AGE_S: int = 240        # nur Coins kopieren, die höchstens so alt sind
    SMART_MAX_MC_SOL: float = 150.0   # ... und höchstens diese Market Cap haben
    SMART_MIN_SCORE: float = 0.6      # Wallet-Trefferquote (geglättet)
    SMART_MIN_WINS: int = 3           # Wallet muss mind. so oft früh in Gewinnern gewesen sein
    SMART_MAX_DROP: float = 0.20      # kein Kauf, wenn der Coin beim Signal schon so weit unter seinem Hoch ist

    # ---- Lern-Modus ----
    LAB_REC_S: int = 300              # jeden Launch so lange aufzeichnen
    LAB_MIN_RECS: int = 300           # erst ab so vielen Aufzeichnungen Strategien testen
    LAB_EVERY_MIN: int = 30           # so oft neu testen

    # ---- Sniper (Kauf in den ersten Sekunden nach dem Launch) ----
    SNIPE_DEV_MIN_SOL: float = 0.0    # Dev-Kauf egal (86 % der Devs kaufen <0,5 SOL) ...
    SNIPE_DEV_MAX_SOL: float = 4.0    # ... nur nicht riesig (Dump-Gefahr)
    SNIPE_MAX_DEV_LAUNCHES: int = 1   # Dev hat in 24 h schon so viele Coins gestartet -> Spam, überspringen
    SNIPE_REQUIRE_X: bool = False     # X-Link Pflicht? (aus: mehr Trades, Bestätigung filtert Müll)
    SNIPE_REQUIRE_TELEGRAM_OR_WEB: bool = False  # X-Link reicht
    SNIPE_MAX_DELAY_S: float = 4.0    # Socials-Check dauert länger -> zu spät, nicht kaufen
    SNIPE_CONFIRM_S: int = 10         # erst so lange beobachten: Dev darf nicht verkaufen ...
    SNIPE_CONFIRM_MAX_S: int = 40     # ... spätestens bis hier kaufen, sonst verwerfen
    SNIPE_MIN_OTHERS_SOL: float = 0.7 # andere Käufer (ohne Dev) haben mind. so viel SOL reingesteckt
    SNIPE_MAX_DROP: float = 0.15      # max. Rückgang vom Hoch während der Bestätigung
    SNIPE_FAIL_AFTER_S: int = 45      # nach 45 s ...
    SNIPE_FAIL_MIN_PNL_PCT: float = 10.0  # ... nicht über +10 % -> raus (Snipes entscheiden sich schnell)
    POSITION_POLL_S: float = 2.0      # Curves (Kandidaten + offene Trades) so oft prüfen

    # ---- Früheinstieg (Bonding Curve, alle 4 s direkt von der Blockchain) ----
    CURVE_POLL_S: float = 5.0         # Aufzeichnung/Beobachtung: alle 5 s
    EARLY_MIN_AGE_S: int = 8
    EARLY_MAX_AGE_S: int = 90
    EARLY_MIN_MC_SOL: float = 32.0    # Start = ca. 28 SOL -> schon etwas gelaufen ...
    EARLY_MAX_MC_SOL: float = 55.0    # ... aber noch nicht explodiert
    EARLY_MIN_INFLOW_SOL: float = 3.0 # SOL, die Käufer (ohne Dev) reingesteckt haben
    EARLY_INFLOW_15S_SOL: float = 1.0 # davon in den letzten ~15 s (Beschleunigung)
    EARLY_MAX_DROP: float = 0.12      # max. Rückgang vom bisherigen Hoch
    EARLY_MIN_HOLDERS: int = 12
    EARLY_MAX_TOP_PCT: float = 12.0   # größter Holder (ohne Curve) max. % der Supply

    # ---- Beobachtung ----
    MIN_AGE_S: int = 20
    MAX_AGE_S: int = 300
    MAX_WATCHING: int = 90            # max. 100 Curves pro Abfrage (inkl. offene Trades)

    # ---- Einstiegssignal (Werte aus DexScreener, 5-Min-Fenster) ----
    MIN_MCAP_USD: float = 6000
    MAX_MCAP_USD: float = 12000       # Auswertung: Käufe über 15k $ sofort gedumpt
    MIN_BUYS_5M: int = 25
    MIN_BUY_SELL_RATIO: float = 1.8   # Auswertung: unter 1,8 fast nur Verlierer
    MIN_VOL_5M_USD: float = 3000
    MIN_CHANGE_5M_PCT: float = 10
    MAX_CHANGE_5M_PCT: float = 300    # nicht in überhitzte Pumps (+600 %/+1000 % = sofort Dump)
    MAX_DRAWDOWN_FROM_PEAK: float = 0.20
    MIN_HOLDERS: int = 50             # Auswertung: Gewinner hatten 80+ Holder
    MAX_TOP_HOLDER_PCT: float = 15.0  # nur mit Helius-Key

    # ---- Ausstieg (deine Regeln) ----
    TP1_PCT: float = 70.0             # bei +70 % ...
    TP1_SELL_FRACTION: float = 0.5    # ... Hälfte raus (Einsatz fast zurück)
    TP2_PCT: float = 250.0            # bei +250 % ...
    TP2_SELL_FRACTION: float = 0.5    # ... die Hälfte vom Rest
    BREAKEVEN_AFTER_TP1: bool = True  # nach TP1 fällt der Rest nie unter den Einstieg
    STOP_LOSS_PCT: float = 25.0
    RUG_DEV_SHARE: float = 0.8        # Abfluss in 1 Messung >= 80 % des Dev-Kaufs -> Dev-Dump, raus
    RUG_PRICE_DROP_PCT: float = 20.0  # oder Kurs fällt in 1 Messung (1,5 s) um so viel %
    HOLDER_DROP_PCT: float = 10.0
    HOLDER_DROP_MIN: int = 3
    HOLDER_CONFIRM_READS: int = 2     # Holder-Einbruch muss 2x hintereinander gemessen werden
    TRAIL_AFTER_TP1_PCT: float = 30.0
    MAX_HOLD_S: int = 480
    MAX_HOLD_MIN_PNL_PCT: float = 20.0
    DEAD_MIN_TRADES_5M: int = 3

    # ---- Papier-Kosten ----
    PAPER_FEE_PCT_PER_SIDE: float = 2.0
    PAPER_SLIPPAGE_PCT_PER_SIDE: float = 3.0

    # ---- Papier-Test ----
    GATE_MIN_TRADES: int = 30
    GATE_MIN_PROFIT_FACTOR: float = 1.3

    def runtime_editable(self):
        return [f.name for f in fields(self) if f.name not in SECRETS]

    def set_value(self, name, raw):
        name = name.upper()
        if name not in self.runtime_editable():
            raise KeyError(f"{name} ist nicht änderbar")
        val = _conv(raw, getattr(self, name))
        setattr(self, name, val)
        return val

    def editable_dict(self):
        return {k: getattr(self, k) for k in self.runtime_editable()}

    def overrides(self):
        base = Settings()
        return {k: v for k, v in asdict(self).items()
                if k in self.runtime_editable() and getattr(base, k) != v}


def load_settings():
    s = Settings()
    for f in fields(s):
        raw = os.getenv(f.name)
        if raw not in (None, ""):
            setattr(s, f.name, _conv(raw, getattr(s, f.name)))
    s.MODE = "live" if str(s.MODE).lower() == "live" else "paper"
    return s
