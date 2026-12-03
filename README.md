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

Alle Einstellungen mit Erklärung stehen in [`.env.example`](.env.example) und [`config.py`](config.py).

## Start auf dem eigenen PC

```bash
pip install -r requirements.txt
cp .env.example .env        # anpassen, z. B. kostenlosen Helius-Key eintragen
python bot.py
```

Dashboard: <http://localhost:8080>. Dort siehst du Guthaben, offene Trades und Verlauf. Du kannst
pausieren und Trades sofort verkaufen.

## Kostenlos rund um die Uhr auf Render

1. Repo auf GitHub, bei [render.com](https://render.com) **New → Blueprint** und das Repo wählen
   (`render.yaml` ist schon fertig, Plan „free“).
2. Bei den Umgebungsvariablen mindestens `APP_PASSWORD` setzen, am besten auch `HELIUS_API_KEY`.
3. Fertig: Das Dashboard läuft unter deiner Render-Adresse. Der Bot pingt sich selbst, damit der
   Gratis-Plan nicht einschläft.

Hinweis: Beim Gratis-Plan wird der Speicher bei jedem Neustart oder Deploy gelöscht, deshalb fangen Statistik
und Papier-Guthaben dann wieder von vorne an.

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
