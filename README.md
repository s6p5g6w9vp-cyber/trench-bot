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
2. Ab 300 Coins testet er alle 15 Min. **~750.000 Regeln** (Einstiegszeitpunkt, Anstieg, Market Cap, Käufer,
   Kaufdruck, Smart Money, „keine Bundles“, Dev hält, Trend, Stop-Loss, Take-Profit, Trailing-Stop, Haltedauer),
   mit Gebühren und Verzögerung.
3. **Strenge Prüfung gegen Zufallstreffer:** Ausgewählt wird nur an den älteren 2/3 der Coins, und nur Regeln,
   die in *beiden* Hälften davon im Plus sind.
   Geprüft wird an den neuesten 1/3: mind. 30 Trades, und der Gewinn muss **doppelt** so groß sein wie seine
   Schwankung (≈ 98 % sicher).
4. **Probezeit:** Eine neue Regel handelt zuerst nur **virtuell** an echten, neuen Coins (`PROBE_TRADES`, Standard 8).
   Erst wenn diese Probe-Trades im Schnitt im Plus sind, kauft der Bot damit (Papier oder echt).
5. **Notbremse:** Verliert die aktive Regel danach (6 Trades im Minus) oder fällt sie in der Probezeit durch, wird
   der **ganze Einstieg** für 6 Std. gesperrt (nicht nur eine Ausstiegs-Variante), und der Bot sucht eine andere.
6. Ohne bewährte Regel kauft der Bot **nichts**, macht also auch keinen Verlust.

### 💎 Smart Money

Nach jeder Aufzeichnung rechnet der Bot für jeden Käufer aus, ob er bei diesem Coin Gewinn gemacht hat. Wallets,
die bei mind. 3 Coins dabei waren und bei mind. 60 % davon im Plus lagen, gelten als **Smart Money**. Wie viele davon
bei einem neuen Coin einsteigen, ist ein eigenes Merkmal, das der Lern-Modus mit testet. Bewertet wird dabei nur mit
Ergebnissen *früherer* Coins, es gibt also keinen Blick in die Zukunft.

### 💾 Dauerhafter Speicher

Mit `REDIS_URL` (kostenloser Render Key Value, im `render.yaml` schon eingerichtet) überleben Aufzeichnungen (bis
6.000 Coins), Gelerntes, Smart-Money-Wallets, Einstellungen aus der App, Papier-Konto und Telegram-Chat jeden
Neustart. Ohne `REDIS_URL` speichert der Bot in Dateien.

Weitere Schutzfunktionen: Jeder Coin wird nur einmal gekauft, **Nachahmer** (gleicher Name/Symbol) 3 Std. nicht,
und Stop-Loss/Take-Profit reagieren **bei jedem einzelnen Trade** sofort statt erst bei der nächsten Kursabfrage.

### 📱 App

Die App unter deiner Adresse hat fünf Bereiche: **Cockpit** (Guthaben, Gewinnkurve, wo der Bot gerade steht:
Daten → Training → Test → Probezeit → Jagd, offene Trades), **Radar** (jeder neue Coin live mit Market Cap,
Käufern und Smart Money), **KI** (Regel, Training/Test/Probe, beste Kandidaten, Smart-Money-Wallets),
**Trades** (echte Trades, Probe-Trades, Protokoll) und **Mehr** (Verbindungen, Einstellungen). Einstellungen
werden sofort übernommen und bleiben gespeichert. **Anmelden musst du dich nur einmal:** Die App merkt sich das
Login (Cookie + Gerät, bis zu 400 Tage).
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

## Eigener Gratis-Server (40× mehr Leistung)

Oracle Cloud „Always Free“ (4 Kerne, 24 GB RAM, dauerhaft 0 €) statt Render-Gratis (0,1 Kerne): Anleitung in
[SERVER.md](SERVER.md). Ein Befehl installiert alles; der neue Server holt alles Gelernte automatisch vom alten Bot.

## Papier-Jagd und späte Einstiege

* **Papier-Jagd (`PAPER_HUNT`, an):** Solange keine Regel bewiesen ist, handelt der Bot im Papier-Modus mit der
  besten Regel aus dem Training – nur mit Spielgeld. So siehst du sofort echte Trades und wie sie ausgehen.
  Im Live-Modus kauft er nie mit einer unbewiesenen Regel.
* **Späte Einstiege (2, 5 und 10 Min. nach Start):** Nach 6.000 Coins war klar: In den ersten Sekunden verliert ein
  Gratis-Bot mit 2 s Verzögerung im Schnitt 2–8 % pro Trade – die Profi-Sniper sind schneller. Deshalb zeichnet der
  Bot Coins, die 5 Min. überleben und dann mind. 60 SOL Market Cap haben, bis 20 Min. weiter auf und testet
  dort Einstiege. Bei diesen Einstiegen spielt Geschwindigkeit kaum eine Rolle.

## Ehrliche Simulation: trade-genau und mit Verzögerung

* **Trade-genaue Kurse:** Zusätzlich zur RPC-Abfrage alle 3 s speichert der Bot den Kurs nach **jedem Trade**
  aus dem Handelsstrom (kompakt, bis 300 Punkte je Coin). Stop-Loss, Take-Profit und Trailing werden in der
  Simulation bei jedem dieser Punkte geprüft, nicht nur alle 3 s.
* **Echte Verzögerung (`LATENCY_S`, Standard 2 s):** Ein Gratis-Bot ist nicht im ersten Block. Deshalb kauft und
  verkauft die Simulation erst 2 s nach der Entscheidung, zum dann gültigen Kurs. Papierhandel und Probezeit
  warten genauso lange. Ein Ergebnis aus dem Lernen ist so viel näher an dem, was echt passieren würde.
* **Sofort-Snipe:** Einstiegszeitpunkte jetzt 2, 5, 10, 20, 30 und 60 s nach dem Start. Die Handelsdaten werden
  per Timer genau zu diesen Zeitpunkten eingefroren.

### ⚡ Sofort-Sniper (`SNIPE_ALL`, Standard an)
Kauft **jeden** neuen Coin, der die Filter (Blacklist, Dev-Kauf) besteht, direkt beim Launch, ohne Regel und ohne
RPC-Umweg. Er verkauft wie ein echter Sniper bei **kleinen Gewinnen**: Take-Profit `SNIPE_TP` (+15 %), Stop-Loss `SNIPE_SL`
(−8 %), Gewinn sichern ab +5 % sobald der Kurs 4 % unter sein Hoch fällt (`SNIPE_TRAIL`), sofort raus wenn der Dev
verkauft oder jemand ≥ `SNIPE_DUMP_SOL` (1,5 SOL) auf einmal verkauft, spätestens nach `SNIPE_HOLD` (15 s). Jeder Trade
aus dem Handelsstrom löst die Prüfung sofort aus. Mit Spielgeld gibt es keine Mengen-Limits; mit echtem Geld gelten
Max. offene Trades, Käufe pro Stunde und Tagesverlust. **Doppelter Start-Erkenner:** Neue Coins kommen von PumpPortal UND direkt aus der Blockchain (Helius-WebSocket,
„processed“, nur pump.fun-„create“-Transaktionen über die Mint-Authority). Wer zuerst meldet, gewinnt; die
Bonding-Curve-Adresse wird gegen die Mint geprüft, sonst wird die Meldung verworfen. In der App unter
Verbindungen steht, wie oft welche Quelle schneller war. Im Sofort-Sniper zeichnet der Bot nichts auf und lernt nicht (kein Hintergrund-RPC, keine
Rechenlast, die den Kauf bremst). Live: Bestand und Guthaben nach dem Kauf gleichzeitig gelesen, Verkauf direkt über
die Bonding Curve. In der App unter Einstellungen → Sofort-Sniper abschaltbar,
dann gilt wieder die gelernte Regel.

### 🚀 Lightning-Kauf (optional, `PUMPPORTAL_API_KEY`)
Normal: PumpPortal baut die Transaktion, der Bot signiert sie und schickt sie an mehrere RPCs. Mit Lightning macht
PumpPortal alles in **einem** Aufruf über eigene schnelle Leitungen (spart den zweiten Netzweg). Dafür auf
pumpportal.fun einen API-Key + Lightning-Wallet erstellen und in `.env` eintragen: `PUMPPORTAL_API_KEY=…` und
`PRIVATE_KEY=` den Key **dieser** Wallet (für Guthaben). Lehnt Lightning ab, nimmt der Bot den normalen Weg; ist
unklar, ob gesendet wurde, kauft er sicherheitshalber nicht doppelt. Bestätigung wird alle 0,2 s geprüft.

### ⚡ Tempo: gemessen statt geschätzt (`LATENCY_AUTO`, Standard an)
* **Messen:** Jeder Trade aus dem Helius-Strom trägt die Blockzeit → der Bot weiß, wie lange Trades bis zu ihm
  brauchen. Alle 20 s misst er die Antwortzeit von Solana-RPC und PumpPortal. Daraus: Erkennung + Ausführung
  (+ 0,8 s bis zum Block), vorsichtig (75-%-Wert) und auf 0,5 s aufgerundet. Simulation, Papier und Probe rechnen
  mit **diesem** Wert – ein schneller Server lernt mit kürzerer Verzögerung, nie schöner als echt.
  Zu sehen in der App unter *Mehr → Verbindungen → Tempo* und in Telegram `/status`.
* **Schnellere Entscheidung:** Der Kurs kommt direkt aus dem Handelsstrom statt per RPC-Abfrage; Kurs- und
  Dev-Abfrage laufen, falls doch nötig, gleichzeitig.
* **Schnellerer Live-Kauf:** Guthaben wird gleichzeitig mit dem Bauen der Transaktion gelesen (vorher ein
  Extra-Umweg), die signierte Transaktion geht gleichzeitig an Helius **und** den öffentlichen Solana-RPC
  (+ `SEND_URLS`), Bestätigung alle 0,4 s statt 1,5 s. Verbindungen werden warm gehalten (kein neuer TLS-Aufbau).

### Schneller werden – kostenlos
* **Helius Sender** (für Live-Modus): kostenlos auf allen Plänen, keine Credits; braucht einen Tip
  (ab 0,000005 SOL für den SWQOS-Weg) plus Priority Fee. https://www.helius.dev/docs/sending-transactions/sender
* **Oracle Cloud Always Free:** 4 ARM-Kerne / 24 GB RAM dauerhaft gratis (statt 0,1 CPU bei Render) – den Account
  muss man selbst anlegen. https://docs.oracle.com/iaas/Content/FreeTier/freetier.htm
* **Erster Block** geht nur mit Co-Location, Jito-Bundles und eigenem Node – das kostet Geld und ist nicht gratis
  zu haben. https://rpcfast.com/blog/how-to-launches-snipe-pump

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

Hinweis: Beim Gratis-Plan wird die Festplatte bei jedem Neustart gelöscht, deshalb legt das Blueprint einen
kostenlosen **Key Value** an (`REDIS_URL`), in dem alles Wichtige überlebt. Gut zu wissen: Mit einem kostenlosen
`HELIUS_API_KEY` laufen RPC und Handelsstrom deutlich stabiler als über den öffentlichen Solana-RPC.

### 📲 Telegram

`TELEGRAM_TOKEN` (von @BotFather) setzen und deinem Bot einmal `/start` schicken – der Chat wird automatisch
erkannt und gespeichert. Befehle: `/status`, `/trades`, `/regel`, `/pause`, `/weiter`, `/hilfe`.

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
