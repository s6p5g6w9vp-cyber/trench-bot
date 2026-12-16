# 🧬 Slime Fusion – Roblox Simulator
**Fangen • Fusionieren • Klauen**

Fang wilde Schleime, fusioniere zwei gleiche zu einem selteneren, bau deine Schleimfarm aus und mach Rebirths für immer höhere Multiplikatoren.

## ✅ Deine Checkliste (nur du kannst das, das meiste geht am Handy)
1. [ ] Spiel einmal veröffentlichen (Laptop, siehe unten) und die GitHub-Secrets eintragen
2. [ ] Name „Slime Fusion“ und „Schleimfusion“ in der Roblox-App suchen, ob er frei ist
3. [ ] Icon `art/icon.png` und Thumbnail `art/thumb.png` hochladen, Beschreibung einfügen
4. [ ] Creator Hub → *Localization* → automatische Übersetzung an
5. [ ] Creator Hub → *Monetization*: Game Passes (2x Coins, VIP) und 2 Developer Products (Coin Pack, Coin Mountain) anlegen
       und mir die IDs schicken, ich trage sie in `Config.luau` ein
6. [ ] Mit 1–2 Freunden testen: Klauen, Schubsen, Schild
7. [ ] Creator Hub → *Places* → *Access/Server* → **Max Players auf 8** stellen. Kleine Server füllen sich schneller und wirken voll statt leer.
8. [ ] Nach ein paar Tagen: Creator Hub → *Analytics* → *Onboarding Funnel* ansehen, wo neue Spieler aufhören

## 🧪 Testen
Siehe **[TESTING.md](TESTING.md)**: Checkliste, Test mit 2 Spielern, 🛠-Test-Menü mit FPS-Anzeige.
Bei jedem Push prüft GitHub automatisch den Code. Fehlerhafter Code wird nie veröffentlicht.

## Bindung & Monetarisierung
- 📨 **Freunde einladen**: Knopf oben rechts öffnet die Roblox-Einladung. Tritt der Freund bei, bekommen beide Münzen.
- ⭐ **Favorisieren**: nach 6 Minuten eine freundliche Frage, einmalig Münzen als Dank
- 🎁 **Spielzeit-Geschenke**: alle 5 Minuten eins (max. 6 pro Besuch), jedes 3. ist ein Schleim
- 💤 **Offline-Einnahmen**: 50 % des Einkommens für bis zu 2 Stunden Abwesenheit
- 👫 **Freunde-Bonus**: +10 % Einkommen pro Freund auf dem Server (max. +50 %)
- 💰 **Coin-Pakete** (Developer Products) mit sicherer Verbuchung: jeder Kauf zählt genau einmal, und erst nach dem Speichern wird er bestätigt
- 📊 **Onboarding-Funnel**: Beitreten → erster Fang → 3 Fänge → erste Fusion → erstes Upgrade

## Präsentation
- **Sprache:** Das Spiel ist auf **Englisch**. Für deutsche und andere Spieler im Creator Hub unter
  *Localization* die **automatische Übersetzung** einschalten. Dann übersetzt Roblox alle Texte automatisch.
- **Schleime** haben süße Gesichter (Augen mit Glanz, Bäckchen, Mund), wackeln, hüpfen und platzen beim Fangen in Glibber-Tropfen.
- **Map** mit Terrain-Gras, Bäumen, Büschen, Riesenpilzen und Blumenring. In der Mitte steht die **Fusionsmaschine** (Glastank mit Schleimen, bunte Rohre; mit E werden alle Schleime fusioniert). Drei **Stände** (Upgrades, Shop, Rebirth) öffnen per E das Menü. Die 8 Farmen haben eigene Farben, einen Torbogen mit Laternen und einen Steinweg zum Feld. Am Himmel fliegen **Schleim-Heißluftballons**, über dem Feld schweben Seifenblasen.
- **Boden**: Terrain mit echtem Gras (3D-Halme), lila Schleimwiese in der Mitte, Hügel, Berge mit Schnee am Horizont und ein See mit Sandstrand.
- **Knöpfe**: Farbverlauf, Glanzstreifen, dicker Rand, Text mit Umriss, leichtes Vergrößern beim Drüberfahren. Die Aktionsknöpfe rechts sind rund.
- **Licht**: Schatten (ShadowMap), Wolken, Farbkorrektur, Bloom, Sonnenstrahlen, Atmosphäre.
- **Flüssig**: Schleime werden nur in Kameranähe und gesammelt animiert (`BulkMoveTo`). Farmen werden nur bei Änderungen angepasst, statt jedes Mal neu gebaut zu werden.
- **Fusions-Moment:** Beim Fusionieren erscheint eine große Karte mit Lichtstrahlen, dem neuen Schleim und „⭐ NEW SLIME! ⭐“ (bei einer neuen Stufe).
- **Server-Events** alle 7 Minuten (das erste nach 2,5 Minuten) mit Countdown für alle: 🌧️ **Slime Rain** (Schleime fallen vom Himmel, 60 zusätzliche) und ✨ **Golden Hour** (5x Mutations-Chance, goldener Himmel). Im 🛠-Menü kann man ein Event sofort starten.
- **Nächstes Ziel** oben links: „🎯 Next: Crystal (1/2 Bouncy)“, damit man immer weiß, worauf man hinarbeitet.
- **Tutorial** für neue Spieler: 1) 3 Schleime fangen (ein gelber Leitstrahl zeigt zum nächsten Schleim) → 2) Fusionieren → 3) Upgrade kaufen → 250 Münzen Belohnung.
- **Sounds** für Fangen, Fusionieren, Münzen, Schubsen, Treffer, Diebstahl-Alarm und Klicks. Dazu Bildschirm-Blitze bei großen Momenten.

### Musik und bessere Sounds (optional, geht am Handy)
Eingebaut sind einfache Roblox-Standardsounds. Bessere findest du kostenlos im **Creator Store** (create.roblox.com → Store → Audio),
z. B. „happy upbeat“ als Musik oder „pop“ und „coin“ als Effekte. Die ID aus der URL kopieren und in `src/shared/Config.luau` unter
`Config.Sounds` eintragen, z. B. `Music = { id = "rbxassetid://1234567890", ... }`. Schick mir die IDs einfach, dann trage ich sie ein.

## Name und Texte für Roblox
**Titel:** `Slime Fusion 🟢` (deutsche Spieler sehen automatisch „Schleimfusion“) (bei Updates z. B. `[⚡ UPDATE] Slime Fusion 🟢`)

**Beschreibung (zum Kopieren, auf Englisch, Roblox übersetzt automatisch):**
```
🧬 FUSE 2 slimes into 1 stronger slime – all the way to the legendary RAINBOW GOD!

🟢 Catch wild slimes in the field
🧬 Fuse matching slimes into rarer, richer ones
✨ Find ultra rare GOLD and SHADOW mutations
🦹 Sneak into other nests and steal slimes – but watch out, they can push you!
⚡ HEIST FUSION: bring a stolen slime home and it fuses instantly
🐾 Get a slime pet that catches for you
🌀 Rebirth for huge multipliers
👫 Play with friends for bonus income

🎁 Codes: RELEASE, SLIME, FUSION
```

**Bilder:** `art/icon.png` (512×512, als Icon hochladen) und `art/thumb.png` (1920×1080, als Thumbnail).
Erzeugt aus `art/art.html`: Farben und Figuren lassen sich dort ändern.

**Genre:** Simulation · **Altersfreigabe:** Fragebogen im Creator Hub ausfüllen (keine Gewalt, kein Blut).


1. **Fangen**: Lauf im lila Feld in der Mitte in wilde Schleime hinein.
2. **Fusionieren**: 2 gleiche ergeben die nächste Stufe (12 Stufen, von *Glibber* bis *Regenbogen-Gott*).
3. **Verdienen**: Jeder Schleim auf deiner Farm bringt jede Sekunde Münzen.
4. **Upgraden**: mehr Platz, mehr Glück (seltenere Fänge), mehr Tempo, Auto-Fusion.
5. **Mutationen**: Beim Fangen kann ein ✨ **Gold**-Schleim (2 %, x3 Einkommen) oder ein 🌑 **Schatten**-Schleim (0,4 %, x10) entstehen. Mehr Glück erhöht die Chance. Mutierte Schleime glänzen bzw. haben eine lila Aura und stehen ganz vorne auf der Farm.
6. **Haustier** 🐾: ein Schleim mit Augen, der dir hinterherhüpft und Schleime in deiner Nähe von selbst fängt. 5 Stufen bringen mehr Reichweite und schnelleres Fangen. Er hat die Farbe deiner besten Schleim-Stufe und bleibt beim Rebirth erhalten.
7. **Spieler gegen Spieler** 😈:
   - 👊 **Schubsen** (Taste F oder Button): stößt alle Spieler in der Nähe weg. Trägt einer gerade einen geklauten Schleim, lässt er ihn fallen und der Schleim hüpft zurück zum Besitzer.
   - 🦹 **Klauen**: Am rosa **Nest** einer fremden Farm 2 Sekunden gedrückt halten, um einen zufälligen Schleim zu klauen. Der Dieb leuchtet rot, ist langsamer und hat 40 Sekunden Zeit, zur eigenen Farm zu kommen. Der Besitzer wird sofort alarmiert.
   - 🛡️ **Schild**: schützt die eigene Farm 60 Sekunden lang (Abklingzeit 3 Minuten). Neue Spieler sind beim Beitreten 2 Minuten geschützt.
   - ⚡ **Diebes-Fusion**: Hast du zu Hause schon einen normalen Schleim derselben Stufe, fusioniert der geklaute sofort zur nächsten Stufe. Dazu gibt es eine Beute von 30 Sekunden Einkommen und eine 25 %-Chance auf eine Gold-Mutation. Eine Lichtsäule zeigt allen den Coup.
   - Fair bleiben: Spieler mit weniger als der Hälfte deines Einkommens kannst du nicht beklauen. Mit aktivem Schild kannst du selbst nicht klauen.
8. **Rebirth**: Fortschritt zurücksetzen und dafür dauerhaft +50 % Einkommen. Alle 3 Rebirths gibt es bessere wilde Schleime.

Dazu: tägliche Belohnung mit Streak, Codes, ein Schleim-Index zum Sammeln, eine globale Bestenliste und zwei Game Passes.

## 📱 Nur mit dem Handy veröffentlichen (ohne Studio)
GitHub baut das Spiel und lädt es über die offizielle Roblox-Open-Cloud-Schnittstelle hoch
(Datei `.github/workflows/roblox-publish.yml`). Am Handy im Browser **„Desktop-Website“** aktivieren.

1. **Erlebnis anlegen**: Dafür braucht es irgendein Roblox-Spiel von dir als „Hülle“, das danach überschrieben wird.
   Hast du schon eins, nimm das. Sonst im **Erstellen/Build-Tab der Roblox-App** per Text ein beliebiges Mini-Spiel erzeugen und veröffentlichen.
2. **IDs kopieren**: create.roblox.com → *Creations* → dein Erlebnis → **⋯** → *Copy Universe ID* und *Copy Start Place ID*.
3. **API-Key**: create.roblox.com/credentials → *Create API Key*
   - Access Permissions: **universe-places** → dein Erlebnis → **Write**
   - Accepted IP Addresses: `0.0.0.0/0`
   - Speichern und den Key kopieren (wird nur einmal angezeigt!)
4. **In GitHub eintragen**: Repo → *Settings* → *Secrets and variables* → *Actions* → *New repository secret*, dreimal:
   `ROBLOX_API_KEY`, `ROBLOX_UNIVERSE_ID`, `ROBLOX_PLACE_ID`
5. **Starten**: Repo → *Actions* → „Roblox veröffentlichen“ → letzten Lauf öffnen → **Re-run all jobs**.
   Grüner Haken = das Spiel ist live. Danach läuft das bei jeder Code-Änderung automatisch.
6. **Öffentlich machen**: create.roblox.com → Erlebnis → *Configure* → Privacy auf **Public**, Name/Icon/Beschreibung setzen.

Spielstände werden im Live-Spiel automatisch gespeichert, ohne weitere Einstellung.

## Schnellstart am PC (ohne Rojo)
1. `SlimeFusion.rbxlx` herunterladen und mit Roblox Studio öffnen (PC oder Mac).
2. *File → Publish to Roblox*, dann in den Game Settings den API-Zugriff einschalten und das Spiel auf **Public** setzen.
3. Fertig, ab jetzt läuft es in der Roblox-App auf jedem Handy.

Die Datei wird mit `rojo build -o SlimeFusion.rbxlx` neu erzeugt, wenn sich der Code ändert.

## Installation mit Rojo (für Entwickler)
1. [Rojo](https://rojo.space) installieren (VS-Code-Erweiterung **oder** `aftman add rojo-rbx/rojo`) und das Rojo-Plugin in Roblox Studio installieren.
2. In diesem Ordner `rojo serve` ausführen.
3. In Roblox Studio eine neue **Baseplate** öffnen → Rojo-Plugin → **Connect**.
4. **Game Settings → Security → „Enable Studio Access to API Services“** aktivieren (zum Speichern).
5. **Play** drücken. Die komplette Welt wird per Code gebaut, Modelle brauchst du keine.
6. Veröffentlichen: *File → Publish to Roblox*. Grundstücke werden automatisch für jeden Spieler gebaut.

## Game Passes einrichten
Im Creator Dashboard zwei Game Passes anlegen und die IDs in `src/shared/Config.luau` unter `Config.GamePasses` eintragen.
Empfohlene Preise: 2x Münzen für 149 Robux, VIP für 249 Robux.

## Dateien
| Datei | Inhalt |
|---|---|
| `src/shared/Config.luau` | **Alles Balancing**: Stufen, Preise, Codes, Belohnungen |
| `src/shared/Util.luau` | Formeln (Kosten, Multiplikator) und Zahlenformat (1.2K, 3.4M) |
| `src/server/Main.server.luau` | Spiellogik, komplett serverseitig geprüft (gegen Exploits) |
| `src/server/DataService.luau` | Speichern mit **Sitzungssperre** (kein Datenverlust beim Serverwechsel), Retries, Autosave, Bestenliste |
| `src/server/World.luau` | Baut Map, Grundstücke und Schleime |
| `src/client/Main.client.luau` | HUD, Menüs, Animationen (Handy-tauglich) |

## Damit es wirklich beliebt wird
Der Code liefert die Spielmechanik. Ob ein Spiel groß wird, hängt auf Roblox vor allem hieran:

- **Icon & Thumbnail**: bestimmen den größten Teil der Klicks. Knallige Farben, ein großer süßer Schleim, wenig Text. Mehrere Varianten testen (Dashboard → Thumbnail-Tests).
- **Die ersten 60 Sekunden**: Neue Spieler müssen sofort fangen und fusionieren. Das Spiel lenkt sie mit pulsierendem Button und Hinweisen dahin.
- **Wöchentliche Updates**: neue Schleim-Stufen, Events, neue Codes. Den Algorithmus interessieren vor allem Rückkehrrate und Spielzeit.
- **Codes in Beschreibung, Discord und TikTok** posten, das bringt Spieler zurück.
- **Kurze Clips** auf TikTok/YouTube Shorts: „Ich habe den REGENBOGEN-GOTT fusioniert!“
- **Werbung**: Mit kleinem Budget über Roblox Sponsored Experiences testen und dann auf das beste Thumbnail setzen.

### Ideen für die nächsten Updates
- Handel zwischen Spielern
- Neue Welten mit eigenen Schleimen (Lava-Insel, Eis-Welt)
- Zeitlich begrenzte Event-Schleime (Weihnachten, Halloween)
- Mehrere Haustiere gleichzeitig ausrüsten
- Mutationen in einer „Mutations-Maschine“ gezielt erzeugen
