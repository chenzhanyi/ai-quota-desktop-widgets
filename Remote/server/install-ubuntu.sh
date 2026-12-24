#!/usr/bin/env bash
# Bare-metal Ubuntu 22.04 / 24.04 one-command installer for AIQuota E2EE Relay Server
set -euo pipefail

APP_DIR="/opt/aiquota-relay"
SERVICE_USER="aiquota"
PORT="${PORT:-8787}"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "Please run with sudo: sudo bash install-ubuntu.sh" >&2
  exit 1
fi

echo "==> Checking Node.js 20+..."
if ! command -v node >/dev/null 2>&1 || [[ "$(node -v | sed 's/v//' | cut -d. -f1)" -lt 20 ]]; then
  apt-get update
  apt-get install -y ca-certificates curl gnupg openssl
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsS --proto '=https' https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key -o "$tmp/node.asc"
  # Pin the reviewed key. Recheck the upstream key before changing this checksum.
  echo "b42e0321dabdc24e892115da705cf061167eac12a317f23d329862d0aa0a271d  $tmp/node.asc" | sha256sum -c -
  gpg --batch --dearmor -o "$tmp/node.gpg" "$tmp/node.asc"
  install -D -m 0644 "$tmp/node.gpg" /usr/share/keyrings/nodesource.gpg
  echo "deb [signed-by=/usr/share/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" > /etc/apt/sources.list.d/nodesource.list
  apt-get update
  apt-get install -y nodejs
fi

if [[ ! -e /etc/aiquota-relay.env ]]; then
  secret="$(openssl rand -hex 32)"
  (umask 077; printf 'AIQUOTA_RELAY_SECRET=%s\n' "$secret" > /etc/aiquota-relay.env)
  unset secret
fi
if ! grep -Eq '^AIQUOTA_RELAY_SECRET=[^[:space:]]+' /etc/aiquota-relay.env; then
  echo "Set AIQUOTA_RELAY_SECRET in /etc/aiquota-relay.env before installing." >&2
  exit 1
fi
chmod 600 /etc/aiquota-relay.env

echo "==> Installing files into $APP_DIR..."
id -u "$SERVICE_USER" >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin "$SERVICE_USER"
install -d -o root -g root -m 0755 "$APP_DIR" "$APP_DIR/web"
install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 0700 "$APP_DIR/data"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
install -o root -g root -m 0644 "$SRC_DIR/relay.mjs" "$SRC_DIR/crypto-e2ee.mjs" "$SRC_DIR/web-auth.mjs" "$APP_DIR/"
install -o root -g root -m 0644 "$SRC_DIR/web/index.html" "$SRC_DIR/web/login.html" "$APP_DIR/web/"
chown -R "$SERVICE_USER:$SERVICE_USER" "$APP_DIR/data"

echo "==> Creating systemd unit aiquota-relay.service..."
cat > /etc/systemd/system/aiquota-relay.service <<EOF
[Unit]
Description=AIQuota Remote Zero-Knowledge E2EE Relay
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SERVICE_USER
WorkingDirectory=$APP_DIR
EnvironmentFile=/etc/aiquota-relay.env
Environment=HOST=127.0.0.1
Environment=PORT=$PORT
Environment=DATA_FILE=$APP_DIR/data/relay-state.json
ExecStart=/usr/bin/node $APP_DIR/relay.mjs
Restart=always
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=$APP_DIR/data

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable aiquota-relay
systemctl restart aiquota-relay
systemctl status aiquota-relay --no-pager

echo ""
echo "✅ aiquota-relay is running on http://127.0.0.1:$PORT"
echo "   Configure the Mac with the administrator secret in /etc/aiquota-relay.env before pairing."
echo "   Put Caddy or Nginx in front of 127.0.0.1:$PORT for HTTPS/WSS (WebSocket upgrade enabled)."
