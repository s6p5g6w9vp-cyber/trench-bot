#!/usr/bin/env bash
# Meme Sniper auf einem eigenen Gratis-Server installieren (Oracle Cloud Always Free, Google Cloud e2-micro
# oder jeder andere Ubuntu-Server).
#
#   curl -fsSL https://raw.githubusercontent.com/s6p5g6w9vp-cyber/trench-bot/claude/relaxed-planck-lql60o/scripts/server-install.sh | bash
#
# Was passiert:
#   * Python, Redis (Speicher) und Caddy (HTTPS) werden installiert
#   * der Bot läuft als Dienst rund um die Uhr und startet nach einem Neustart von selbst
#   * beim ersten Start holt er alles Gelernte vom alten Render-Bot (gleiches App-Passwort)
#   * die App ist danach unter https://<deine-IP>.sslip.io erreichbar (kostenloses Zertifikat)
set -euo pipefail
export HOME="${HOME:-/root}" USER="${USER:-$(id -un)}"

REPO="https://github.com/s6p5g6w9vp-cyber/trench-bot.git"
BRANCH="${BRANCH:-claude/relaxed-planck-lql60o}"
DIR="$HOME/trench-bot"
OLD_BOT="${OLD_BOT:-https://meme-sniper-nowv.onrender.com}"

say() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
ask() {  # ask VAR "Frage" [geheim]
  local __v
  if [ "${3:-}" = "geheim" ]; then read -r -s -p "$2: " __v </dev/tty; echo; else read -r -p "$2: " __v </dev/tty; fi
  printf -v "$1" '%s' "$__v"
}

if ! command -v apt-get >/dev/null; then
  echo "Dieses Skript braucht Ubuntu oder Debian (bei Oracle: Image „Canonical Ubuntu 24.04“ wählen)." >&2
  exit 1
fi

MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
if [ "${MEM_MB:-0}" -gt 0 ] && [ "$MEM_MB" -lt 3000 ] && ! swapon --show 2>/dev/null | grep -q .; then
  say "Wenig RAM (${MEM_MB} MB): 2 GB Auslagerungsspeicher anlegen"
  if [ ! -f /swapfile ]; then
    sudo fallocate -l 2G /swapfile 2>/dev/null || sudo dd if=/dev/zero of=/swapfile bs=1M count=2048
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile >/dev/null
  fi
  sudo swapon /swapfile || true
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi

say "Pakete installieren (Python, Redis, Git)"
sudo apt-get -o DPkg::Lock::Timeout=900 update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=900 install -y python3 python3-venv python3-pip git redis-server curl iptables-persistent
sudo systemctl enable --now redis-server

say "Caddy installieren (HTTPS)"
if ! sudo apt-get -o DPkg::Lock::Timeout=900 install -y caddy 2>/dev/null; then
  sudo apt-get -o DPkg::Lock::Timeout=900 install -y debian-keyring debian-archive-keyring apt-transport-https gnupg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | sudo gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | sudo tee /etc/apt/sources.list.d/caddy-stable.list >/dev/null
  sudo apt-get -o DPkg::Lock::Timeout=900 update -y && sudo apt-get -o DPkg::Lock::Timeout=900 install -y caddy
fi

say "Bot herunterladen"
if [ -d "$DIR/.git" ]; then git -C "$DIR" pull --ff-only; else git clone -b "$BRANCH" "$REPO" "$DIR"; fi
cd "$DIR"
python3 -m venv venv
venv/bin/pip install --upgrade pip >/dev/null
venv/bin/pip install -r requirements.txt

if [ ! -f .env ]; then
  # Werte kommen entweder als Umgebungsvariablen (Oracle „Initialization script“) oder werden abgefragt
  APP_PASSWORD="${APP_PASSWORD:-}"; HELIUS_API_KEY="${HELIUS_API_KEY:-}"; TELEGRAM_TOKEN="${TELEGRAM_TOKEN:-}"
  if [ -z "$APP_PASSWORD" ] && [ -r /dev/tty ]; then
    say "Einstellungen (dieselben Werte wie bei Render – Enter = leer lassen)"
    ask APP_PASSWORD "App-Passwort (GLEICH wie beim alten Bot, sonst können die Daten nicht umziehen)" geheim
    ask HELIUS_API_KEY "Helius API-Key" geheim
    ask TELEGRAM_TOKEN "Telegram-Bot-Token" geheim
  fi
  cat > .env <<EOF
MODE=paper
APP_PASSWORD=$APP_PASSWORD
HELIUS_API_KEY=$HELIUS_API_KEY
TELEGRAM_TOKEN=$TELEGRAM_TOKEN
PUMPPORTAL_API_KEY=${PUMPPORTAL_API_KEY:-}
BUY_SOL=0.05
PORT=8080
REDIS_URL=redis://localhost:6379/0
MIGRATE_FROM=$OLD_BOT
EOF
  chmod 600 .env
fi

say "Dienst einrichten (läuft rund um die Uhr)"
sudo tee /etc/systemd/system/meme-sniper.service >/dev/null <<EOF
[Unit]
Description=Meme Sniper Bot
After=network-online.target redis-server.service
Wants=network-online.target

[Service]
User=$USER
WorkingDirectory=$DIR
ExecStart=$DIR/venv/bin/python bot.py
Restart=always
RestartSec=5
TimeoutStopSec=40

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now meme-sniper
sudo systemctl restart meme-sniper

say "Firewall öffnen (Port 80 + 443)"
for p in 80 443; do
  sudo iptables -C INPUT -p tcp --dport "$p" -j ACCEPT 2>/dev/null || sudo iptables -I INPUT -p tcp --dport "$p" -j ACCEPT
done
sudo netfilter-persistent save >/dev/null 2>&1 || true

IP="$(curl -fsS https://api.ipify.org || curl -fsS https://ifconfig.me)"
DOMAIN="${IP//./-}.sslip.io"
say "HTTPS für $DOMAIN"
sudo tee /etc/caddy/Caddyfile >/dev/null <<EOF
$DOMAIN {
	encode gzip
	reverse_proxy localhost:8080
}
EOF
sudo systemctl enable caddy >/dev/null 2>&1 || true
sudo systemctl restart caddy

say "Fertig!"
cat <<EOF

  App:      https://$DOMAIN
  Logs:     sudo journalctl -u meme-sniper -f
  Update:   cd $DIR && git pull && sudo systemctl restart meme-sniper

  Wichtig: Bei Oracle zusätzlich im Web-Portal Port 80 und 443 freigeben
  (Networking → Virtual Cloud Network → Security List → Ingress Rules: 0.0.0.0/0, TCP 80 und 443).

  Die alten Daten werden beim ersten Start übernommen (Log: „Umzug: alle Daten … übernommen“).
  Danach den Render-Bot pausieren, sonst streiten sich beide um Telegram.
EOF
