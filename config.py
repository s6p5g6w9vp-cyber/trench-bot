"""Einstellungen – alles über Umgebungsvariablen oder eine .env-Datei."""
import os
from dataclasses import dataclass, fields


def load_dotenv(path=".env"):
    """Liest eine einfache .env-Datei (KEY=VALUE) ohne Zusatz-Paket."""
    if not os.path.exists(path):
        return
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


def _conv(raw, cur):
    if isinstance(cur, bool):
        return str(raw).strip().lower() in ("1", "true", "yes", "ja", "on")
    if isinstance(cur, int):
        return int(float(raw))
    if isinstance(cur, float):
        return float(raw)
    return str(raw)


@dataclass
class Config:
    # --- Grundlegendes ---
    MODE: str = "paper"                # paper = Spielgeld, live = echtes Geld
    PUMPPORTAL_API_KEY: str = ""       # optional: Lightning-API (schnellster Kauf); PRIVATE_KEY = Key DIESER Wallet
    PRIVATE_KEY: str = ""              # nur für live: Base58-Private-Key einer EIGENEN Bot-Wallet
    RPC_URL: str = ""                  # leer = Helius (wenn Key) sonst öffentlicher Solana-RPC
    SEND_URLS: str = ""                # live: Transaktion ZUSÄTZLICH an diese RPCs schicken (Komma) – landet schneller
    WSS_URL: str = ""                  # WebSocket für den Handelsstrom (leer = passend zu RPC)
    HELIUS_API_KEY: str = ""           # kostenlos auf helius.dev – deutlich stabiler als der öffentliche RPC
    APP_PASSWORD: str = ""             # Passwort fürs Dashboard (Benutzername egal)
    PORT: int = 8080
    TELEGRAM_TOKEN: str = ""
    TELEGRAM_CHAT_ID: str = ""
    REDIS_URL: str = ""                # dauerhafter Speicher (Render Key Value) – sonst Datei
    MIGRATE_FROM: str = ""             # Umzug: beim ersten Start alles Gelernte von diesem alten Bot holen (gleiches Passwort)

    # --- Einsatz & Risiko ---
    BUY_SOL: float = 0.05              # Einsatz pro Trade (kleiner = Gebühren fressen mehr)
    PAPER_START_SOL: float = 1.0       # Startguthaben im Papier-Modus
    MAX_OPEN: int = 3                  # max. gleichzeitig offene Trades
    MAX_BUYS_PER_HOUR: int = 10
    DAILY_LOSS_LIMIT_SOL: float = 0.1  # danach keine Käufe mehr bis Mitternacht (Europe/Vienna)
    SLIPPAGE_PCT: int = 15
    PRIORITY_FEE_SOL: float = 0.0001
    FEE_PCT: float = 1.75              # Gebühren je Kauf/Verkauf (pump.fun + PumpPortal) für Papier-Rechnung

    # --- Lern-Modus (empfohlen) ---
    AUTO_TUNE: bool = True             # Bot sucht die beste Regel selbst und kauft NUR, wenn sie sich bewährt hat
    MIN_RECORDINGS: int = 300          # erst ab so vielen aufgezeichneten Coins lernen
    TUNE_EVERY_MIN: int = 15           # so oft neu lernen
    TRACK_SECONDS: int = 300           # jeden Coin so lange aufzeichnen
    TRACK_EVERY: float = 3.0           # Abstand der Aufzeichnungen (Sekunden)
    LATE_SECONDS: int = 1200           # Coins, die 5 Min. überleben (MC ≥ 60 SOL), so lange weiter aufzeichnen
    LATE_EVERY: float = 10.0           # …dann nur noch alle 10 s per RPC (Trades kommen weiter aus dem Strom)
    PAPER_HUNT: bool = True            # Papier-Modus: mit der besten (noch unbewiesenen) Regel Spielgeld-Trades machen
    MAX_TRACK: int = 400               # max. Coins gleichzeitig aufzeichnen
    MAX_RECORDINGS: int = 6000         # so viele fertige Aufzeichnungen behalten
    LATENCY_S: float = 2.0             # Kauf/Verkauf landen so viele Sekunden nach der Entscheidung
                                       # (Simulation + Papier/Probe – so langsam ist ein Gratis-Bot wirklich)
    LATENCY_AUTO: bool = True          # Verzögerung selbst MESSEN (Erkennung + Netz + Block) statt LATENCY_S
    PROBE_TRADES: int = 8              # neue Regel muss erst so viele virtuelle Probe-Trades bestehen

    # --- Sofort-Sniper: JEDEN Coin direkt beim Launch kaufen und schnell wieder verkaufen ---
    SNIPE_ALL: bool = True             # an = keine Regel, jeder Coin (nach Filtern) wird sofort gekauft
    SNIPE_TP: float = 15.0             # Take-Profit +x % (kleine Gewinne sofort mitnehmen)
    SNIPE_SL: float = 8.0              # Stop-Loss −x % (früh raus, kein −40 %)
    SNIPE_TRAIL: float = 4.0           # ab +SNIPE_TRAIL_START %: raus, sobald x % unter dem Hoch
    SNIPE_TRAIL_START: float = 5.0
    SNIPE_HOLD: int = 15               # spätestens nach x Sekunden verkaufen
    SNIPE_DUMP_SOL: float = 1.5        # sofort raus, wenn jemand auf einen Schlag so viel SOL verkauft (0 = aus)

    GUARD_TRADES: int = 6              # Notbremse: nach so vielen Papier-/Live-Trades mit einer Regel …
    BAN_HOURS: float = 6.0             # … und Verlust wird die Regel so lange gesperrt
    COPYCAT_HOURS: float = 3.0         # Coin mit gleichem Namen/Symbol so lange nicht nochmal kaufen

    # --- Einstieg (nur wenn AUTO_TUNE aus ist) ---
    WATCH_SECONDS: int = 10            # so lange nach dem Launch beobachten (0 = sofort kaufen)
    MIN_RISE_PCT: float = 10.0         # Market Cap muss in dieser Zeit mind. so stark steigen
    MAX_RISE_PCT: float = 150.0        # … aber nicht mehr als x % (sonst kauft man die Spitze)
    MAX_MC_SOL: float = 60.0           # nicht kaufen, wenn Market Cap schon höher ist (SOL)
    MIN_BUYERS: int = 0                # mind. x verschiedene Käufer
    MIN_BUY_PRESSURE: float = 0.0      # Anteil Kauf-Volumen mind. (0.6 = 60 %)
    CLEAN_ONLY: bool = False           # keine Bundles/Sniper-Häufung, kein Großhalter
    MIN_SMART: int = 0                 # mind. x Smart-Money-Wallets unter den Käufern
    DEV_BUY_MIN_SOL: float = 0.0       # Dev-Kauf beim Launch mind. …
    DEV_BUY_MAX_SOL: float = 3.0       # … und höchstens (große Dev-Käufe = oft Rug)
    CHECK_DEV_HOLDS: bool = True       # nicht kaufen, wenn der Dev schon verkauft hat
    REQUIRE_SOCIALS: bool = False      # nur Coins mit Twitter/Telegram/Website
    BLACKLIST: str = "test,rug,scam"   # Wörter im Namen/Symbol, die ignoriert werden
    MAX_WATCH: int = 300                # max. Kauf-Prüfungen gleichzeitig

    # --- Ausstieg (nur wenn AUTO_TUNE aus ist) ---
    TAKE_PROFIT_PCT: float = 60.0      # Verkauf bei +x %
    STOP_LOSS_PCT: float = 20.0        # Verkauf bei −x %
    TRAIL_START_PCT: float = 25.0      # Trailing-Stop aktiv ab +x % …
    TRAIL_PCT: float = 15.0            # … verkauft dann x % unter dem Hoch
    MAX_HOLD_SECONDS: int = 300        # spätestens nach x Sekunden verkaufen
    POLL_SECONDS: float = 2.0          # Kurs offener Trades alle x Sekunden prüfen

    @property
    def live(self):
        return self.MODE == "live"

    @property
    def rpc(self):
        if self.RPC_URL:
            return self.RPC_URL
        if self.HELIUS_API_KEY:
            return f"https://mainnet.helius-rpc.com/?api-key={self.HELIUS_API_KEY}"
        return "https://api.mainnet-beta.solana.com"

    @property
    def send_urls(self):
        """Alle RPCs, an die eine Live-Transaktion gleichzeitig geht (der schnellste gewinnt)."""
        urls = [self.rpc] + [u.strip() for u in self.SEND_URLS.split(",") if u.strip()]
        if "api.mainnet-beta.solana.com" not in "".join(urls):
            urls.append("https://api.mainnet-beta.solana.com")
        return list(dict.fromkeys(urls))

    @property
    def wss(self):
        if self.WSS_URL:
            return self.WSS_URL
        if self.RPC_URL.startswith("http"):
            return "ws" + self.RPC_URL[4:]
        if self.HELIUS_API_KEY:
            return f"wss://mainnet.helius-rpc.com/?api-key={self.HELIUS_API_KEY}"
        return "wss://api.mainnet-beta.solana.com"

    @property
    def blacklist(self):
        return [w.strip().lower() for w in self.BLACKLIST.split(",") if w.strip()]

    def public(self):
        """Einstellungen ohne Geheimnisse – fürs Dashboard."""
        hidden = {"PRIVATE_KEY", "PUMPPORTAL_API_KEY", "HELIUS_API_KEY", "APP_PASSWORD", "TELEGRAM_TOKEN", "TELEGRAM_CHAT_ID", "RPC_URL",
                  "WSS_URL", "REDIS_URL", "MIGRATE_FROM", "SEND_URLS"}
        return {f.name: getattr(self, f.name) for f in fields(self) if f.name not in hidden}


# In der App änderbar (ohne Neustart). Gruppe, Beschriftung, Erklärung
EDITABLE = {
    "SNIPE_ALL": ("Sofort-Sniper", "Jeden Coin sofort kaufen", "ohne Regel: kauft jeden neuen Coin direkt beim Launch und verkauft schnell wieder. Mit Spielgeld unbegrenzt, mit echtem Geld gelten die Risiko-Limits"),
    "SNIPE_TP": ("Sofort-Sniper", "Take-Profit (%)", "verkaufen ab diesem Gewinn"),
    "SNIPE_SL": ("Sofort-Sniper", "Stop-Loss (%)", "verkaufen ab diesem Verlust"),
    "SNIPE_TRAIL": ("Sofort-Sniper", "Gewinn sichern (%)", "ab dem Start-Wert verkaufen, sobald der Kurs so viel unter sein Hoch fällt"),
    "SNIPE_TRAIL_START": ("Sofort-Sniper", "Gewinn sichern ab (%)", ""),
    "SNIPE_HOLD": ("Sofort-Sniper", "Max. Haltedauer (s)", "spätestens dann verkaufen"),
    "SNIPE_DUMP_SOL": ("Sofort-Sniper", "Raus bei Großverkauf (SOL)", "Dev verkauft oder jemand verkauft so viel auf einmal → sofort raus (0 = aus)"),
    "AUTO_TUNE": ("Strategie", "Lern-Modus", "Bot sucht die Regel selbst und kauft nur, wenn sie sich bewährt hat"),
    "PAPER_HUNT": ("Strategie", "Papier-Jagd", "im Papier-Modus mit der besten Regel handeln, auch wenn sie noch nicht bewiesen ist (nur Spielgeld)"),
    "LATENCY_AUTO": ("Strategie", "Verzögerung selbst messen", "rechnet mit dem gemessenen Tempo dieses Servers statt mit dem festen Wert"),
    "LATENCY_S": ("Strategie", "Verzögerung Kauf/Verkauf (s)", "fester Wert, solange noch nicht gemessen ist oder Messen aus ist"),
    "PROBE_TRADES": ("Strategie", "Probe-Trades je neuer Regel", "erst virtuell testen, dann echt kaufen (0 = aus)"),
    "BUY_SOL": ("Risiko", "Einsatz pro Trade (SOL)", ""),
    "MAX_OPEN": ("Risiko", "Max. offene Trades", ""),
    "MAX_BUYS_PER_HOUR": ("Risiko", "Max. Käufe pro Stunde", ""),
    "DAILY_LOSS_LIMIT_SOL": ("Risiko", "Max. Tagesverlust (SOL)", "danach keine Käufe bis Mitternacht (österr. Zeit)"),
    "PRIORITY_FEE_SOL": ("Risiko", "Priority-Fee (SOL)", ""),
    "SLIPPAGE_PCT": ("Risiko", "Slippage live (%)", ""),
    "DEV_BUY_MAX_SOL": ("Filter", "Dev-Kauf max. (SOL)", "größere Dev-Käufe = oft Rug"),
    "BLACKLIST": ("Filter", "Blacklist-Wörter", "mit Komma getrennt"),
    "COPYCAT_HOURS": ("Filter", "Nachahmer-Sperre (Std.)", "gleicher Name/Symbol nicht nochmal kaufen"),
    "WATCH_SECONDS": ("Feste Regel", "Einstieg nach (s)", "gilt nur ohne Lern-Modus"),
    "MIN_RISE_PCT": ("Feste Regel", "Kurs mind. gestiegen (%)", ""),
    "MAX_RISE_PCT": ("Feste Regel", "Kurs max. gestiegen (%)", ""),
    "MAX_MC_SOL": ("Feste Regel", "Max. Market Cap (SOL)", ""),
    "MIN_BUYERS": ("Feste Regel", "Mind. Käufer", ""),
    "MIN_BUY_PRESSURE": ("Feste Regel", "Mind. Kaufdruck (0–1)", ""),
    "CLEAN_ONLY": ("Feste Regel", "Keine Bundles/Großhalter", ""),
    "MIN_SMART": ("Feste Regel", "Mind. Smart-Money-Käufer", ""),
    "CHECK_DEV_HOLDS": ("Feste Regel", "Dev muss noch halten", ""),
    "STOP_LOSS_PCT": ("Feste Regel", "Stop-Loss (%)", ""),
    "TAKE_PROFIT_PCT": ("Feste Regel", "Take-Profit (%)", ""),
    "TRAIL_START_PCT": ("Feste Regel", "Trailing ab Gewinn (%)", ""),
    "TRAIL_PCT": ("Feste Regel", "Trailing-Abstand (%)", "0 = aus"),
    "MAX_HOLD_SECONDS": ("Feste Regel", "Max. Haltedauer (s)", ""),
}


def set_value(cfg, name, raw):
    if name not in EDITABLE:
        raise KeyError(f"{name} ist nicht änderbar")
    val = _conv(raw, getattr(cfg, name))
    if isinstance(val, (int, float)) and not isinstance(val, bool) and val < 0:
        raise ValueError("darf nicht negativ sein")
    setattr(cfg, name, val)
    return val


def load_config():
    load_dotenv()
    c = Config()
    for f in fields(c):
        raw = os.getenv(f.name)
        if raw not in (None, ""):
            setattr(c, f.name, _conv(raw, getattr(c, f.name)))
    c.MODE = "live" if c.MODE.strip().lower() == "live" else "paper"
    if c.live and not c.PRIVATE_KEY:
        raise SystemExit("MODE=live braucht PRIVATE_KEY (Private Key einer eigenen Bot-Wallet).")
    return c
