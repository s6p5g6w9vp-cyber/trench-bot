# 🎯 Meme Sniper – kostenloser pump.fun-Sniping-Bot (Solana)

Erkennt jeden neuen Meme-Coin auf pump.fun in Echtzeit, filtert offensichtlichen Müll heraus, kauft
vielversprechende Coins früh und verkauft automatisch (Take-Profit, Stop-Loss, Trailing-Stop, Zeitlimit).

**Standard ist der Papier-Modus**: Der Bot handelt mit Spielgeld, damit du deine Einstellungen gefahrlos
testen kannst.

## Was kostet das?

| Teil | Kosten |
|---|---|
| Bot-Code | kostenlos (dieser Code) |
| Coin-Launches (PumpPortal-Datenstream) | kostenlos |
| Kurse lesen (Solana-RPC: öffentlich oder Helius-Gratis-Plan) | kostenlos |
| Hosting (Render-Gratis-Plan oder dein eigener PC) | kostenlos |
| **Nur im Live-Modus, pro Trade:** pump.fun-Gebühr (~1,25 %), PumpPortal Local-API (0,5 %), Solana- und Priority-Fee | ja, pro Kauf/Verkauf |

## So funktioniert er

### 🧠 Lern-Modus (Standard, `AUTO_TUNE=true`)

Der Bot rät keine Einstellungen, er **beweist** sie:

1. Jeder neue Coin wird 5 Minuten lang aufgezeichnet: Market Cap alle 3 s und über den kostenlosen
   **Handelsstrom** (Solana-Logs) jeder Kauf und Verkauf, also echte Käufer, Kaufdruck, Sniper-/Bundle-Käufe in den
   ersten 2 s, größter Halter und ob der Dev verkauft.
2. Ab 300 Coins testet er alle 15 Min. **~250.000 Regeln** (Einstiegszeitpunkt, Anstieg, Market Cap, Käufer,
   Kaufdruck, „keine Bundles“, Dev hält, Trend, Stop-Loss, Take-Profit, Trailing-Stop, Haltedauer), mit
   Gebühren und Verzögerung.
3. **Strenge Prüfung gegen Zufallstreffer:** Ausgewählt wird nur an den älteren 2/3 der Coins, und nur Regeln,
   die in *beiden* Hälften davon im Plus sind. Geprüft wird an den neuesten 1/3: mind. 25 Trades, und der Gewinn
   muss größer sein als seine Schwankung.
4. **Notbremse:** Verliert die aktive Regel danach im Papier- oder Livehandel (6 Trades im Minus), wird sie für
   6 Std. gesperrt, und der Bot sucht eine andere.
5. Ohne bewährte Regel kauft der Bot **nichts**, macht also auch keinen Verlust.

Weitere Schutzfunktionen: Jeder Coin wird nur einmal gekauft, **Nachahmer** (gleicher Name/Symbol) 3 Std. nicht,
und Stop-Loss/Take-Profit reagieren **bei jedem einzelnen Trade** sofort statt erst bei der nächsten Kursabfrage.

### 📱 App

Die App unter deiner Adresse hat fünf Bereiche: **Start** (Guthaben, Gewinn-Verlauf, offene Trades),
**Coins** (jeder neue Coin live und was der Bot damit macht), **Lernen** (aktive Regel, Training/Test,
echtes Ergebnis), **Trades** und **Einstellungen**. Die Einstellungen werden sofort und ohne Neustart übernommen.
Installieren aufs Handy: im Browser **Teilen → Zum Home-Bildschirm** (iPhone) bzw. **Menü → App installieren**
(Android).

### Ablauf eines Trades

1. **Neuer Launch** kommt über den PumpPortal-Stream.
2. **Vorfilter:** Blacklist-Wörter, Dev-Kauf zu klein oder zu groß (`DEV_BUY_MIN_SOL` / `DEV_BUY_MAX_SOL`).
3. **Beobachten** für `WATCH_SECONDS`, dann Kauf nur wenn
   - die Market Cap um mind. `MIN_RISE_PCT` % gestiegen ist (echtes Kaufinteresse),
   - sie noch unter `MAX_MC_SOL` liegt,
   - der Dev noch mind. die Hälfte seiner Tokens hält (`CHECK_DEV_HOLDS`),
   - optional: Twitter/Telegram/Website vorhanden (`REQUIRE_SOCIALS`).
   Mit `WATCH_SECONDS=0` kauft er sofort beim Launch (reiner Snipe, viel riskanter).
4. **Verkauf**, sobald eins zutrifft: `TAKE_PROFIT_PCT` erreicht, `STOP_LOSS_PCT` unterschritten,
   Trailing-Stop (ab `TRAIL_START_PCT` Gewinn, `TRAIL_PCT` % unter dem Hoch), `MAX_HOLD_SECONDS` vorbei,
   oder der Coin ist auf PumpSwap migriert.
5. **Schutz:** max. `MAX_OPEN` offene Trades, max. `MAX_BUYS_PER_HOUR`, Stopp bei `DAILY_LOSS_LIMIT_SOL`
   Tagesverlust.

Mit `AUTO_TUNE=false` nutzt der Bot stattdessen deine festen Werte (`WATCH_SECONDS`, `MIN_RISE_PCT`,
`MAX_RISE_PCT`, `MAX_MC_SOL`, `MIN_BUYERS`, `MIN_BUY_PRESSURE`, `CLEAN_ONLY`, `STOP_LOSS_PCT` …).

Alle Einstellungen mit Erklärung stehen in [`.env.example`](.env.example) und [`config.py`](config.py).

## Start auf dem eigenen PC

```bash
pip install -r requirements.txt
cp .env.example .env        # anpassen, z. B. kostenlosen Helius-Key eintragen
python bot.py
```

App: <http://localhost:8080>. Dort siehst du Guthaben, offene Trades und Verlauf. Du kannst
pausieren und Trades sofort verkaufen.

## Kostenlos rund um die Uhr auf Render

1. Repo auf GitHub, bei [render.com](https://render.com) **New → Blueprint** und das Repo wählen
   (`render.yaml` ist schon fertig, Plan „free“).
2. Bei den Umgebungsvariablen mindestens `APP_PASSWORD` setzen, am besten auch `HELIUS_API_KEY`.
3. Fertig: Die App läuft unter deiner Render-Adresse. Der Bot pingt sich selbst, damit der
   Gratis-Plan nicht einschläft.

Hinweis: Beim Gratis-Plan wird der Speicher bei jedem Neustart oder Deploy gelöscht. Statistik,
Papier-Guthaben und Aufzeichnungen fangen dann wieder von vorne an, und der Lern-Modus braucht etwa
1 Stunde, bis er wieder genug Coins hat (300). Gut zu wissen: Mit einem kostenlosen `HELIUS_API_KEY` laufen
RPC und Handelsstrom deutlich stabiler als über den öffentlichen Solana-RPC.

## Live gehen (echtes Geld)

1. **Neue Wallet nur für den Bot** anlegen (z. B. in Phantom) und nur so viel SOL einzahlen, wie du
   komplett verlieren kannst.
2. Deren Private Key (Base58) als `PRIVATE_KEY` setzen und `MODE=live`.
3. Der Key bleibt bei dir: PumpPortal baut nur die Transaktion, **signiert wird lokal** im Bot.

Lass den Bot vorher mindestens einige Tage im Papier-Modus laufen. Geh nur live, wenn er dort
dauerhaft im Plus ist.

## ⚠️ Risiko

Die allermeisten pump.fun-Coins fallen auf null, viele sind Rugs. Kein Filter erkennt alle davon, und
Papier-Ergebnisse sind besser als echte, weil echte Käufe durch Slippage und Verzögerung teurer werden.
Setz nur Geld ein, dessen Verlust dir nichts ausmacht. Keine Anlageberatung.

## Tests

```bash
python -m unittest -v
```

Die Tests laufen ohne Internet mit simulierten Coins und Kursverläufen.
