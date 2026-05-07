#!/usr/bin/env bash
# Operator Framework — VPS bootstrap (Ubuntu 22)
# Idempotent: safe to re-run.
#
# Usage on a fresh VPS:
#   curl -fsSL https://raw.githubusercontent.com/AppCacti/operator-framework/main/bootstrap.sh | sudo bash
# Or paste this script into ~/bootstrap.sh and: sudo bash ~/bootstrap.sh

set -euo pipefail

# ---------- Pretty output ----------
ok()    { printf "\033[32m[ok]\033[0m %s\n" "$*"; }
info()  { printf "\033[34m[..]\033[0m %s\n" "$*"; }
warn()  { printf "\033[33m[!]\033[0m %s\n" "$*"; }
fail()  { printf "\033[31m[x]\033[0m %s\n" "$*"; exit 1; }

[[ $EUID -eq 0 ]] || fail "Run as root (use sudo)."
. /etc/os-release
[[ "$ID" == "ubuntu" ]] || warn "Tested on Ubuntu only — you're on $ID. Continuing anyway."

# ---------- 1. System packages ----------
info "Installing system packages..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
    software-properties-common \
    build-essential \
    git curl ca-certificates \
    sqlite3 \
    ffmpeg \
    libnss3 libatk1.0-0 libatk-bridge2.0-0 libcups2 libdrm2 \
    libxkbcommon0 libxcomposite1 libxdamage1 libxfixes3 libxrandr2 \
    libgbm1 libasound2 libpangocairo-1.0-0 libpango-1.0-0 libcairo2 \
    fonts-liberation libxshmfence1 libwayland-client0 \
    >/dev/null
ok "System packages installed."

# ---------- 2. Python 3.12 (deadsnakes) ----------
if ! command -v python3.12 >/dev/null 2>&1; then
    info "Installing Python 3.12..."
    add-apt-repository -y ppa:deadsnakes/ppa >/dev/null
    apt-get update -qq
    apt-get install -y -qq python3.12 python3.12-venv python3.12-dev >/dev/null
fi
ok "Python 3.12 ready: $(python3.12 --version)"

# ---------- 3. operators user + directory layout ----------
if ! id -u operators >/dev/null 2>&1; then
    info "Creating 'operators' system user..."
    useradd -m -d /opt/operators -s /bin/bash operators
fi

install -d -o operators -g operators \
    /opt/operators \
    /opt/operators/operator-framework \
    /opt/operators/apps \
    /opt/operators/logs \
    /opt/operators/run

ok "User + dirs ready: /opt/operators/"

# ---------- 4. Python venv + dependencies ----------
VENV=/opt/operators/venv
if [[ ! -d "$VENV" ]]; then
    info "Creating Python venv..."
    sudo -u operators python3.12 -m venv "$VENV"
fi

info "Installing Python packages (this takes a couple minutes)..."
sudo -u operators "$VENV/bin/pip" install --upgrade --quiet pip wheel
sudo -u operators "$VENV/bin/pip" install --quiet \
    anthropic \
    aiogram \
    aiohttp \
    aiosqlite \
    apscheduler \
    cryptography \
    elevenlabs \
    groq \
    httpx \
    playwright \
    pydantic \
    pyjwt \
    python-dotenv \
    requests \
    tomli
ok "Python packages installed."

# ---------- 5. Playwright Chromium ----------
info "Installing Playwright Chromium (this is slow — ~150MB download)..."
sudo -u operators "$VENV/bin/python" -m playwright install chromium >/dev/null
sudo -u operators "$VENV/bin/python" -m playwright install-deps chromium >/dev/null 2>&1 || true
ok "Playwright Chromium installed."

# ---------- 6. SSH deploy key ----------
KEYFILE=/opt/operators/.ssh/id_ed25519
if [[ ! -f "$KEYFILE" ]]; then
    info "Generating SSH deploy key for the operators user..."
    sudo -u operators mkdir -p /opt/operators/.ssh
    sudo -u operators chmod 700 /opt/operators/.ssh
    sudo -u operators ssh-keygen -t ed25519 -f "$KEYFILE" -N "" -C "operators@$(hostname)" >/dev/null
fi

# ---------- 7. systemd service template ----------
SERVICE=/etc/systemd/system/operator@.service
if [[ ! -f "$SERVICE" ]]; then
    info "Installing systemd service template..."
    cat > "$SERVICE" <<'EOF'
[Unit]
Description=Operator (%i) — long-running AI operator service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=operators
Group=operators
WorkingDirectory=/opt/operators
EnvironmentFile=-/opt/operators/apps/%i/secrets.env
ExecStart=/opt/operators/venv/bin/python -m operator.main --app %i
Restart=on-failure
RestartSec=5
StandardOutput=append:/opt/operators/logs/%i.log
StandardError=append:/opt/operators/logs/%i.err
# Security tightening
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/opt/operators
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
fi
ok "systemd template installed at /etc/systemd/system/operator@.service"

# ---------- Done ----------
echo ""
echo "================================================================"
echo " Bootstrap complete."
echo "================================================================"
echo ""
echo " Next: I'll deploy the operator-framework code + apps/edgenode config."
echo ""
echo " Below is the public SSH deploy key for this VPS."
echo " You don't need to do anything with it manually — paste it back to me"
echo " and I'll add it to the GitHub repo as a deploy key, then push the"
echo " framework. (Or if you want to set up GitHub yourself, add it under"
echo " repo Settings → Deploy keys → Add → Allow read access.)"
echo ""
echo "----------BEGIN DEPLOY KEY----------"
cat "$KEYFILE.pub"
echo "----------END DEPLOY KEY----------"
echo ""
