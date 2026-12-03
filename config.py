"""Trench 2.0 – Einstellungen. Startwerte aus der Render-Umgebung, danach in der App änderbar."""
import os
from dataclasses import dataclass, fields, asdict

SECRETS = {"APP_PASSWORD", "PUMPPORTAL_API_KEY", "WALLET_PUBLIC_KEY", "HELIUS_API_KEY",
           "TELEGRAM_TOKEN", "TELEGRAM_CHAT_ID", "MODE"}

# Gruppe, Beschriftung, Erklärung – für die App
META = {
    "BUY_SOL": ("Handel", "Einsatz Auto-Quellen (SOL)", "Muster und Smart Money"),
    "QUICK_BUYS": ("Handel", "Schnellkauf-Beträge (SOL)", "mit Komma getrennt, z. B. 0.02,0.05,0.1"),
    "DEFAULT_EXIT": ("Handel", "Standard-Ausstieg", "schnell, geduld, lauf oder manuell"),
    "PAPER_START_SOL": ("Handel", "Papier-Konto Startguthaben (SOL)", "gilt beim Zurücksetzen"),
    "MAX_OPEN": ("Handel", "Max. offene Trades", ""),
    "MAX_DAILY_LOSS_SOL": ("Handel", "Max. Tagesverlust live (SOL)", "Danach keine echten Käufe mehr bis morgen"),
    "SRC_LAB": ("Quellen", "🧠 Muster aus dem Labor handeln", ""),
    "SRC_BRAIN": ("Quellen", "🧠 Brain kauft automatisch", "analysiert jeden Coin live und lernt"),
    "SRC_SMART": ("Quellen", "👛 Smart Wallets kopieren", ""),
    "GATE_MIN_TRADES": ("Quellen", "Test: min. Trades je Quelle", "Erst danach darf eine Quelle live handeln"),
    "GATE_MIN_PF": ("Quellen", "Test: min. Profit-Faktor", ""),
    "SLIPPAGE_PCT": ("Erweitert", "Slippage live (%)", ""),
    "PRIORITY_FEE_SOL": ("Erweitert", "Priority-Fee (SOL)", ""),
    "DEV_MAX_SOL": ("Erweitert", "Coins mit Dev-Kauf über … SOL ignorieren", ""),
    "REC_MAX_S": ("Erweitert", "Coin verfolgen bis (Sek.)", ""),
    "REC_MAX_COINS": ("Erweitert", "Max. Coins gleichzeitig verfolgen", ""),
    "LAB_MIN_RECS": ("Erweitert", "Labor: erst ab … Coins testen", ""),
    "LAB_EVERY_MIN": ("Erweitert", "Labor: testen alle (Min.)", ""),
    "SMART_EVERY_MIN": ("Erweitert", "Smart Money: suchen alle (Min.)", ""),
    "SMART_COINS": ("Erweitert", "Smart Money: Coins je Suche", ""),
    "SMART_MIN_WINS": ("Erweitert", "Smart Money: Wallet braucht min. Gewinner", ""),
    "SMART_MIN_SCORE": ("Erweitert", "Smart Money: min. Trefferquote", ""),
    "SMART_MAX_AGE_S": ("Erweitert", "Smart Money: nur Coins bis Alter (Sek.)", ""),
    "SMART_MAX_DROP": ("Erweitert", "Smart Money: nicht kaufen wenn schon −x vom Hoch", "0.2 = 20 %"),
    "HELIUS_DAY_BUDGET": ("Erweitert", "Helius-Abfragen pro Tag max.", "Gratis-Plan: ca. 33.000/Tag"),
}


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
    APP_PASSWORD: str = ""
    PUMPPORTAL_API_KEY: str = ""
    WALLET_PUBLIC_KEY: str = ""
    HELIUS_API_KEY: str = ""
    TELEGRAM_TOKEN: str = ""
    TELEGRAM_CHAT_ID: str = ""
    MODE: str = "paper"

    BUY_SOL: float = 0.02             # Einsatz der Auto-Quellen (Muster, Smart Money)
    QUICK_BUYS: str = "0.02,0.05,0.1" # Schnellkauf-Knöpfe in der App
    DEFAULT_EXIT: str = "sicher"     # Standard-Ausstieg für manuelle Käufe
    PAPER_START_SOL: float = 1.0      # Spielgeld im Papier-Konto
    MAX_OPEN: int = 5
    MAX_DAILY_LOSS_SOL: float = 0.1
    SLIPPAGE_PCT: int = 25
    PRIORITY_FEE_SOL: float = 0.0005

    SRC_LAB: bool = False
    SRC_BRAIN: bool = False
    SRC_SMART: bool = False
    GATE_MIN_TRADES: int = 30
    GATE_MIN_PF: float = 1.3

    DEV_MAX_SOL: float = 4.0
    REC_MAX_S: int = 900
    REC_MAX_COINS: int = 250
    LAB_MIN_RECS: int = 300
    LAB_EVERY_MIN: int = 30

    SMART_EVERY_MIN: int = 30
    SMART_COINS: int = 10
    SMART_MIN_WINS: int = 2
    SMART_MIN_SCORE: float = 0.6
    SMART_MAX_AGE_S: int = 600
    SMART_MAX_DROP: float = 0.2

    HELIUS_DAY_BUDGET: int = 31000

    def editable(self):
        return {f.name: getattr(self, f.name) for f in fields(self) if f.name not in SECRETS}

    def set_value(self, name, raw):
        name = name.upper()
        if name in SECRETS or not hasattr(self, name):
            raise KeyError(f"{name} ist nicht änderbar")
        val = _conv(raw, getattr(self, name))
        setattr(self, name, val)
        return val

    def overrides(self):
        base = Settings()
        return {k: v for k, v in asdict(self).items() if k not in SECRETS and getattr(base, k) != v}


def load_settings():
    s = Settings()
    for f in fields(s):
        raw = os.getenv(f.name)
        if raw not in (None, ""):
            setattr(s, f.name, _conv(raw, getattr(s, f.name)))
    s.MODE = "live" if str(s.MODE).lower() == "live" else "paper"
    return s
