# 👻🧹 Paranormal Janitors

Ein Koop-Spiel für Roblox, in dem man als **Geister-Tatortreiniger** arbeitet: 1–8 Spieler fahren mit dem Van zu einem Spukhaus, putzen es in 6 Minuten sauber und werden dabei von einem Schatten-Geist gestört.

**Alles wird beim Spielstart per Code gebaut**: Straße, Garten, Van, Spukhaus mit Räumen, Türen, Lichtschaltern, Sicherungskasten, Möbeln, Werkzeugen, Aufgaben und Geist. In Studio muss nichts von Hand gebaut werden.

## Spielablauf
1. **Lobby am Van** (45 s): Am **Spind** Werkzeuge holen, am **Terminal** Upgrades kaufen. Mit dem **großen roten Knopf** startet die Schicht sofort.
2. **Einsatz** (6 Minuten): Im Haus sind zufällig verteilt:
   - 10–15 **Ektoplasma-Flecken** auf Boden und Wänden → 🧽 **Mopp** (anklicken)
   - 8–10 **Orbs, Spinnweben und Staubwolken** → 🌀 **Staubsauger** (Maustaste halten)
   - 5–7 **verfluchte Gegenstände** (Puppe, Buch, Spiegel, Spieluhr, Porträt) → 🧤 **Handschuhe** (aufheben, zur grünen Zone am Van tragen)
   - 5–8 **umgeworfene Möbel** → 🧤 **Handschuhe** (Taste halten zum Aufrichten)
   - Unsichtbare **UV-Fußspuren** führen zu Gegenständen → 🔦 **Taschenlampe** macht sie sichtbar
3. **Der Geist** streift durchs Haus. Sieht er dich, flackert das Licht und deine **Angst** steigt. Kommt er ganz nah, gibt es einen **Schreck**. Bei 100 % Angst bist du **gelähmt**, bis ein Mitspieler dich mit der Taschenlampe anleuchtet oder dir aufhilft (allein stehst du nach 25 s wieder auf). Ab und zu schaltet er den **Strom** ab (Sicherungskasten im Flur) oder hinterlässt **neue Flecken**, wenn ihr zu langsam seid. Mit der Taschenlampe angeleuchtet verschwindet er für 10 Sekunden.
4. **Ende**: bei 100 % Sauberkeit, wenn alle am Van stehen, oder wenn die Zeit abläuft. Danach kommt eine **Auswertung** (Zeit, Aufgaben, verdientes Geld). Das Haus wird geleert und neu verteilt.
5. **Geld & Upgrades** werden gespeichert: Turbo-Mopp (3 → 1 Wischer), Mega-Staubsauger (Reichweite und Saugkraft), Laufschuhe, hellere Taschenlampe.

## Welches Skript gehört wohin? (Roblox Studio)

Am einfachsten öffnest du **`ParanormalJanitors.rbxlx`** direkt in Roblox Studio. Dann ist schon alles am richtigen Platz. Von Hand geht es so:

| Skript | Art in Studio | Ordner in Studio |
|---|---|---|
| `src/shared/Config.luau` | **ModuleScript** namens `Config` | `ReplicatedStorage` → Ordner **`Shared`** |
| `src/server/Main.server.luau` | **Script** namens `Main` | `ServerScriptService` → Ordner **`Server`** |
| `src/server/DataService.luau` | **ModuleScript** `DataService` | `ServerScriptService` → `Server` |
| `src/server/World.luau` | **ModuleScript** `World` | `ServerScriptService` → `Server` |
| `src/server/Tasks.luau` | **ModuleScript** `Tasks` | `ServerScriptService` → `Server` |
| `src/server/Crew.luau` | **ModuleScript** `Crew` | `ServerScriptService` → `Server` |
| `src/server/Ghost.luau` | **ModuleScript** `Ghost` | `ServerScriptService` → `Server` |
| `src/server/ToolFactory.luau` | **ModuleScript** `ToolFactory` | `ServerScriptService` → `Server` |
| `src/client/HUD.client.luau` | **LocalScript** `HUD` | `StarterPlayer` → `StarterPlayerScripts` → Ordner `Client` |
| `src/client/Tools.client.luau` | **LocalScript** `Tools` | `StarterPlayer` → `StarterPlayerScripts` → `Client` |
| `src/client/Effects.client.luau` | **LocalScript** `Effects` | `StarterPlayer` → `StarterPlayerScripts` → `Client` |

Wichtig:
- Die Ordner müssen genau **`Shared`** und **`Server`** heißen. Die Module laden sich gegenseitig über diese Namen.
- Die Endung `.server` / `.client` gehört **nicht** zum Namen in Studio. Sie zeigt nur, ob es ein Script oder ein LocalScript ist.
- Die Basisplatte (Baseplate) wird automatisch entfernt.
- Zum Speichern in Studio: *Game Settings → Security → Enable Studio Access to API Services*. Ohne diese Einstellung kann man spielen, es wird aber nichts gespeichert.
- Für das schönste Licht: *Lighting → Technology = Future*. Bei der `.rbxlx`-Datei ist das schon so eingestellt.

### Was macht welches Skript?
- **Config**: alle Zahlen (Rundenzeit, Anzahl der Aufgaben, Preise, Angst-Werte, Geist). Balancing nur hier.
- **Main** (Server): baut die Welt, verbindet alle Module, steuert die Runden (Lobby → Einsatz → Auswertung → Reset), prüft alle Aktionen der Spieler und zahlt das Geld aus.
- **DataService**: speichert Geld und Upgrades (DataStore mit Sitzungssperre, Autosave, sicheres Speichern beim Server-Ende).
- **World**: Straße, Garten, Van mit Spind, Terminal, Start-Knopf und Abgabezone; Haus mit Flur, Wohnzimmer, Küche und Schlafzimmer, Türen (öffnen/schließen), Lichtschaltern, Sicherungskasten und Möbeln.
- **Tasks**: verteilt Flecken, Orbs/Spinnweben/Staub, verfluchte Gegenstände, umgeworfene Möbel und UV-Fußspuren; prüft Mopp, Staubsauger, Aufheben, Abgeben und Aufrichten; berechnet die Sauberkeit.
- **Crew**: Werkzeuge aus dem Spind, Upgrades, Laufgeschwindigkeit, Taschenlampe, Angst, Lähmung und Retten.
- **Ghost**: Schatten-Geist (Bewegung durch Türen, Sichtprüfung, Licht flackern, Schreck, Verjagen mit der Taschenlampe, Sabotage).
- **ToolFactory**: baut die 4 Werkzeuge aus Bauteilen (keine Toolbox-Modelle nötig).
- **HUD** (Client): Timer, Sauberkeitsbalken, Aufgaben-Zähler, Angstbalken, Geld, Meldungen, Spind-Menü, Upgrade-Shop mit Robux-Bereich, Auswertung, Ablegen-Knopf, Einladen-Knopf, Test-Menü.
- **Tools** (Client): Steuerung von Mopp, Staubsauger und Taschenlampe (PC und Handy), UV-Fußspuren sichtbar machen.
- **Effects** (Client): Sounds und Musik, Herzschlag bei viel Angst, Angst-Rand am Bildschirm, Schreck-Effekt, Lähmungs-Anzeige, Putz-Funken.

## Sicherheit im Mehrspieler-Modus
Der Client schickt nur **Wünsche** („ich wische diesen Fleck“). Der Server prüft jedes Mal Werkzeug, Abstand, Abklingzeit, Rundenstatus und Geld. Ausnutzen ist dadurch sehr schwer.

## Veröffentlichen ohne Studio
Der GitHub-Workflow `.github/workflows/paranormal-publish.yml` prüft und baut das Spiel bei jeder Änderung. Sobald du ein zweites Erlebnis angelegt und die Secrets **`PJ_UNIVERSE_ID`** und **`PJ_PLACE_ID`** eingetragen hast, lädt er es automatisch hoch. Dafür muss der vorhandene API-Key auch für dieses Erlebnis freigegeben sein.

## Extras, die schon drin sind
- **Mehr Spieler = mehr Arbeit**: pro zusätzlichem Spieler +20 % Aufgaben (höchstens doppelt so viele).
- **Freunde-Bonus**: +10 % Geld pro Freund auf dem Server (höchstens +30 %). Dazu gibt es oben rechts den Knopf **„👥 Invite“**.
- **Robux**: Game Pass „2x Cash“ und zwei Geld-Pakete im Terminal. Solange keine IDs eingetragen sind, steht dort „Coming soon“.
- **Sounds**: Schreck, Herzschlag, Mopp, Staubsauger, Türen, Strom aus, Belohnung (eingebaute Roblox-Sounds). Musik und Grusel-Hintergrund sind leer, bis du eigene IDs einträgst.
- **Ziel-Anzeige**: Oben steht immer, was noch fehlt (🧽 Flecken, 🌀 Orbs, 📦 Gegenstände, 🪑 Möbel) und was du gerade tun sollst.
- **Analytics**: Unter *Creator Dashboard → Analytics → Funnels* siehst du, wo Spieler aufhören (Beitreten → Werkzeug → Schicht → Aufgabe → Auswertung → Upgrade).
- **🛠 Test-Menü**: Das gibt es nur in Studio und für dich als Ersteller (bzw. Gruppen-Rang ab 254). Damit kannst du die Runde starten, alles erledigen, die Zeit verkürzen, Geld bekommen, dich lähmen, den Strom abschalten oder den Geist holen. Siehe `TESTING.md`.
- **Bilder**: `art/icon.png` (512×512) und `art/thumb.png` (1920×1080) zum Hochladen im Creator Hub.

## ✅ Was du zu Hause noch machen musst
1. **Erlebnis anlegen**: Creator Hub → *Create* → neues Erlebnis „Paranormal Janitors“. Lade dort `art/icon.png` und `art/thumb.png` hoch. Unter *Places → Settings* stellst du **Max Players** auf 6–8.
2. **IDs als GitHub-Secrets** eintragen: Repo → *Settings → Secrets and variables → Actions*:
   - `PJ_UNIVERSE_ID`: die Zahl aus der Erlebnis-URL im Creator Hub
   - `PJ_PLACE_ID`: die Zahl in der Spiel-URL (`roblox.com/games/<Zahl>/…`)
   - Beim vorhandenen API-Key unter *Access Permissions* dieses Erlebnis hinzufügen (Place Publishing).
   - Den Key **niemals in den Chat oder in Dateien** kopieren, nur in die Secrets.
3. **Einmal in Studio testen** mit `TESTING.md` (Datei → `ParanormalJanitors.rbxlx` öffnen → Play). Schick mir Screenshots vom *Output*-Fenster, falls rote Fehler auftauchen.
4. **API-Zugriff für Speichern**: *Game Settings → Security → Enable Studio Access to API Services*.
5. Optional **Robux**: Game Pass und 2 Developer Products anlegen (*Monetization*), dann die IDs in `Config.luau` bei `GamePasses` und `Products` eintragen.
6. Optional **Musik**: Im Creator Store unter *Audio* nach „horror ambience“ und „spooky music“ suchen und die IDs bei `Config.Sounds.Ambience` und `LobbyMusic` als `"rbxassetid://123…"` eintragen.
7. Auf geteilten Computern nach dem Arbeiten in Roblox Studio **abmelden**.

## Ideen für später
- Mehr Häuser (Keller, Dachboden), verschiedene Geisterarten, Schwierigkeitsstufen.
- Kosmetik: Mopp-Skins, Van-Lackierungen, Hausmeister-Kappen.
- Tägliche Belohnung und Ranglisten-Tafel am Van.
