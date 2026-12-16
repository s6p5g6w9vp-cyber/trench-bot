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
- **HUD** (Client): Timer, Sauberkeitsbalken, Angstbalken, Geld, Meldungen, Spind-Menü, Upgrade-Shop, Auswertung, Ablegen-Knopf.
- **Tools** (Client): Steuerung von Mopp, Staubsauger und Taschenlampe (PC und Handy), UV-Fußspuren sichtbar machen.
- **Effects** (Client): Angst-Rand am Bildschirm, Schreck-Effekt, Lähmungs-Anzeige, Putz-Funken.

## Sicherheit im Mehrspieler-Modus
Der Client schickt nur **Wünsche** („ich wische diesen Fleck“). Der Server prüft jedes Mal Werkzeug, Abstand, Abklingzeit, Rundenstatus und Geld. Ausnutzen ist dadurch sehr schwer.

## Veröffentlichen ohne Studio
Der GitHub-Workflow `.github/workflows/paranormal-publish.yml` prüft und baut das Spiel bei jeder Änderung. Sobald du ein zweites Erlebnis angelegt und die Secrets **`PJ_UNIVERSE_ID`** und **`PJ_PLACE_ID`** eingetragen hast, lädt er es automatisch hoch. Dafür muss der vorhandene API-Key auch für dieses Erlebnis freigegeben sein.

## Noch offen / Ideen
- **Sounds** (Schritte, Geisterflüstern, Staubsauger, Herzschlag): Sound-IDs aus dem Creator Store eintragen.
- Mehr Häuser (Keller, Dachboden), verschiedene Geisterarten, Schwierigkeitsstufen.
- Game Pass „Gold-Mopp“ oder Kosmetik für den Van.
