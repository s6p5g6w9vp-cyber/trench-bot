# 🔨 Auction Arena – Roblox

Spieler stehen auf einer schwebenden Arena, sammeln Münzen und bieten alle 20 Sekunden in einer
Live-Auktion auf Items oder Chaos-Events. Wer als Letzter oben bleibt, gewinnt.

## Veröffentlichen (ohne Roblox Studio)
Jeder Push auf `auction-arena/**` startet den Workflow `.github/workflows/auction-arena-publish.yml`:
Code prüfen → mit Rojo bauen → per Roblox Open Cloud hochladen.
Ziel ist das Erlebnis 10788799118 / Place 119295147881448 (bisher Paranormal Janitors).
Das alte Spiel lässt sich unter create.roblox.com → Places → Version History → Restore zurückholen.

## Aufbau
| Pfad | Ziel in Roblox |
|---|---|
| `src/shared/ItemCatalog.luau` | ReplicatedStorage → GameSystem → ItemCatalog |
| `default.project.json` | GameSystem → Remotes / Values / Config |
| `src/server/MainGameLoop.server.luau` | ServerScriptService → MainGameLoop |
| `src/server/Modules/*` | ServerScriptService → Modules (MapBuilder baut die Map beim Serverstart) |
| `src/client/*` | StarterPlayerScripts (AuctionClient, EffectsClient, ClientModules) |

## Einstellungen
Alle Werte stehen in `default.project.json` unter `Config`, z. B. `MinPlayers` (2), `AuctionInterval` (20 s),
`AuctionDuration` (8 s), `StartingCoins` (10), `CoinValue` (5).

## Shop (Robux)
- IDs in `default.project.json` → `Config`: `GamePassVIP`, `GamePassStarter`, `ProductCoinPack` (0 = ausgeblendet).
- Server: `src/server/Modules/MonetizationService.luau` (ProcessReceipt mit Beleg-DataStore, Game-Pass-Prüfung).
- Client: `src/client/ShopClient.client.luau` (Shop-Knopf oben rechts).
- Bilder: `art/pass-vip.png`, `art/pass-starter.png`, `art/pass-coins.png`.

## Bots
- `src/server/Modules/BotService.luau`: füllt Runden mit Bots auf (`Config.BotFillTo`, Standard 4), sobald 1 echter Spieler da ist.
- Bots laufen, sammeln Münzen, bieten auf Items/Chaos, werden von Chaos und Schockwellen getroffen und können runterfallen.
- Abschalten: `Config.BotsEnabled` = false (dann gilt wieder `MinPlayers`).
