# 🔨 Auction Arena – Roblox

Spieler stehen auf einer schwebenden Arena, sammeln Münzen und bieten alle 20 Sekunden in einer
Live-Auktion auf Items oder Chaos-Events. Wer als Letzter oben bleibt, gewinnt.

## Veröffentlichen (ohne Roblox Studio)
Jeder Push auf `auction-arena/**` startet den Workflow `.github/workflows/auction-arena-publish.yml`:
Code prüfen → mit Rojo bauen → per Roblox Open Cloud hochladen.
Ziel ist das Erlebnis aus den Secrets `ROBLOX_UNIVERSE_ID` / `ROBLOX_PLACE_ID` (bisher Slime Fusion).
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
