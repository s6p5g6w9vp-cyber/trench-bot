# Rückruf-Wächter (SPAR · HOFER · dm · Lidl)

Prüft alle 2 Stunden die Rückrufseiten von SPAR, HOFER, dm und Lidl (Österreich)
sowie Google News (letzte 14 Tage) und meldet **neue** Produktrückrufe per Telegram
(und/oder als Push über ntfy.sh).

## Einrichten (einmalig)
1. Den Branch nach `main` mergen (geplante GitHub Actions laufen nur auf dem Standard-Branch).
2. GitHub → Repo → Settings → Secrets and variables → Actions → **New repository secret**:
   - `TELEGRAM_TOKEN` – Bot-Token (am besten ein eigener Bot über @BotFather, damit nichts mit dem Trading-Bot vermischt wird)
   - `TELEGRAM_CHAT_ID` – deine Chat-ID
   - optional `NTFY_TOPIC` – ein geheimer Name, z. B. `rueckruf-x7k2p9`; in der ntfy-App abonnieren
3. Actions → „Rückruf-Wächter“ → **Run workflow**. Du bekommst eine Startmeldung,
   danach nur noch Nachrichten bei neuen Rückrufen.

Optional: Repository-Variable `MIT_AGES=1` meldet zusätzlich alle offiziellen
AGES-Lebensmittelwarnungen (auch von anderen Händlern).

Lokal testen: `python rueckruf/rueckruf.py`
