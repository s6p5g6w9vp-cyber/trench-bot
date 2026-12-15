# Eigener Gratis-Server: 40-mal mehr Leistung, 0 €

Render-Gratis gibt dem Bot **0,1 CPU-Kerne und 512 MB RAM**. Das reicht zum Laufen, aber:
* nach jedem Neustart rechnet er ~25 Min. alles neu durch und kauft solange nichts,
* das Lernen dauert Minuten statt Sekunden,
* bei vielen neuen Coins reagiert er langsamer.

**Oracle Cloud „Always Free“** gibt dir dauerhaft kostenlos **4 Kerne und 24 GB RAM** (ARM-Server).
Das ist der stärkste Gratis-Server, den es gibt. Quelle: https://docs.oracle.com/iaas/Content/FreeTier/freetier.htm

> Ehrlich: Ein stärkerer Server macht den Bot schneller und stabiler – an den ersten Block der Profi-Sniper
> kommt er damit trotzdem nicht. Gewinn ist dadurch nicht garantiert.

## 1. Konto anlegen (≈ 10 Min., einmalig)
1. https://signup.cloud.oracle.com öffnen und registrieren.
   * Eine Kreditkarte wird nur zur Prüfung verlangt (kurz 1 € reserviert, kommt zurück). Solange du bei
     „Always Free“ bleibst, kostet nichts etwas.
   * „Home Region“: **Germany Central (Frankfurt)** – nah an Render/Helius.
2. Nach der Freischaltung (manchmal ein paar Minuten bis Stunden) anmelden.

## 2. Server erstellen (≈ 5 Min.)
1. Menü → **Compute → Instances → Create instance**.
2. **Image:** „Canonical Ubuntu 24.04“.
3. **Shape:** „Ampere“ → **VM.Standard.A1.Flex**, **4 OCPUs, 24 GB** (zeigt „Always Free eligible“).
   * Kommt „Out of capacity“: später nochmal probieren oder 2 OCPUs / 12 GB nehmen.
4. **SSH-Schlüssel:** „Generate a key pair“ → privaten Schlüssel herunterladen (nur für Notfälle).
5. **Show advanced options → Management → Initialization script → „Paste cloud-init script“** und das hier
   einfügen – die drei Werte durch **dieselben wie bei Render** ersetzen (App-Passwort MUSS gleich sein,
   sonst können die Daten nicht umziehen):

```bash
#!/bin/bash
export APP_PASSWORD='DEIN-APP-PASSWORT'
export HELIUS_API_KEY='DEIN-HELIUS-KEY'
export TELEGRAM_TOKEN='DEIN-TELEGRAM-TOKEN'
curl -fsSL https://raw.githubusercontent.com/s6p5g6w9vp-cyber/trench-bot/claude/relaxed-planck-lql60o/scripts/server-install.sh | bash
```

6. **Create**. Nach 1–2 Min. steht oben die **Public IP address**.

## 3. Ports öffnen (≈ 2 Min.)
Instanz → **Subnet** anklicken → **Security Lists** → **Default Security List** → **Add Ingress Rules**:
* Source CIDR `0.0.0.0/0`, IP Protocol TCP, Destination Port Range `80,443` → **Add**.

## 4. Fertig – App öffnen
Nach ~10 Min. (Installation läuft von selbst) ist die App erreichbar unter
**https://<Public-IP mit Bindestrichen statt Punkten>.sslip.io** – z. B. IP `141.147.1.2` →
`https://141-147-1-2.sslip.io`. Anmelden mit deinem App-Passwort.

Der Bot hat dann automatisch alle Aufzeichnungen, Wallets, Einstellungen und den Telegram-Chat vom Render-Bot
übernommen und läuft rund um die Uhr (startet nach Absturz/Neustart von selbst).

<details><summary>Alternative: per SSH installieren</summary>

```bash
ssh -i <privater-schlüssel> ubuntu@<Public-IP>
curl -fsSL https://raw.githubusercontent.com/s6p5g6w9vp-cyber/trench-bot/claude/relaxed-planck-lql60o/scripts/server-install.sh | bash
```
Das Skript fragt dann nach den drei Werten. Am Handy geht SSH z. B. mit der App „Termius“.
</details>

## 5. Render pausieren
Wenn im Log „Umzug: alle Daten … übernommen“ steht (`sudo journalctl -u meme-sniper -f`), den Render-Bot
pausieren – sonst streiten sich beide um Telegram. Das kann Claude für dich machen: einfach Bescheid sagen.

## Nützliche Befehle
| Was | Befehl |
|---|---|
| Live-Log | `sudo journalctl -u meme-sniper -f` |
| Neustart | `sudo systemctl restart meme-sniper` |
| Update | `cd ~/trench-bot && git pull && sudo systemctl restart meme-sniper` (bei Installation über Initialization script: `/root/trench-bot`) |
| Einstellungen | `nano ~/trench-bot/.env` (danach Neustart) |

## Andere Gratis-Server
* **Google Cloud e2-micro** (immer gratis in us-west1/us-central1/us-east1, 2 geteilte Kerne kurzzeitig, 1 GB RAM):
  gleiche Installation mit dem Befehl oben, aber deutlich schwächer als Oracle.
  https://cloud.google.com/free/docs/free-cloud-features#compute
* Fly.io, Railway, Heroku: kein dauerhaft kostenloser Plan mehr.
