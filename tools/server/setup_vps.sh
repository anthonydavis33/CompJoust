#!/usr/bin/env bash
# CompJoust match server: install or update on a fresh Ubuntu 24.04 VPS, in one go.
#
#   ssh root@YOUR_SERVER_IP
#   curl -fsSL https://raw.githubusercontent.com/anthonydavis33/CompJoust/main/tools/server/setup_vps.sh | bash
#
# Safe to run again: the second time it pulls the latest code, re-imports and restarts.
# Installs Godot 4.7.2 (must match the game build), runs the server as the "compjoust"
# user under systemd (starts on boot, restarts on crash) and opens UDP 7777 in ufw.
set -euo pipefail

GODOT_VERSION="4.7.2"
GODOT_ZIP="Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip"
GODOT_BIN="/opt/Godot_v${GODOT_VERSION}-stable_linux.x86_64"
GODOT_URL="https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/${GODOT_ZIP}"
REPO="https://github.com/anthonydavis33/CompJoust.git"
BRANCH="${COMPJOUST_BRANCH:-main}"
PORT="${COMPJOUST_PORT:-7777}"
HOME_DIR="/home/compjoust"
APP_DIR="${HOME_DIR}/CompJoust"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this as root (ssh root@... or sudo bash)." >&2
  exit 1
fi

echo "== packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q git unzip wget ufw ca-certificates libfontconfig1

echo "== user"
id compjoust >/dev/null 2>&1 || adduser --disabled-password --gecos "" compjoust

echo "== Godot ${GODOT_VERSION}"
if [ ! -x "${GODOT_BIN}" ]; then
  cd /opt
  wget -q "${GODOT_URL}" -O "${GODOT_ZIP}"
  unzip -o -q "${GODOT_ZIP}"
  rm -f "${GODOT_ZIP}"
  chmod +x "${GODOT_BIN}"
fi
ln -sf "${GODOT_BIN}" /usr/local/bin/godot
godot --headless --version

echo "== game code (${BRANCH})"
if [ -d "${APP_DIR}/.git" ]; then
  sudo -u compjoust git -C "${APP_DIR}" fetch -q origin "${BRANCH}"
  sudo -u compjoust git -C "${APP_DIR}" checkout -q "${BRANCH}"
  sudo -u compjoust git -C "${APP_DIR}" reset -q --hard "origin/${BRANCH}"
else
  sudo -u compjoust git clone -q --branch "${BRANCH}" "${REPO}" "${APP_DIR}"
fi
echo "commit: $(git -C "${APP_DIR}" log --oneline -1)"
echo "importing (about a minute the first time) ..."
sudo -u compjoust godot --headless --path "${APP_DIR}" --import >/dev/null 2>&1 || true

echo "== firewall"
ufw allow OpenSSH >/dev/null
ufw allow "${PORT}/udp" >/dev/null
ufw --force enable >/dev/null
ufw status | grep -E "OpenSSH|${PORT}" || true

echo "== service"
cat > /etc/systemd/system/compjoust.service <<UNIT
[Unit]
Description=CompJoust match server
After=network-online.target
Wants=network-online.target

[Service]
User=compjoust
WorkingDirectory=${APP_DIR}
ExecStart=/usr/local/bin/godot --headless --path ${APP_DIR} -- --server --port=${PORT} --no-beacon
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable -q compjoust
systemctl restart compjoust
sleep 3
journalctl -u compjoust -n 3 --no-pager

IP="$(hostname -I | awk '{print $1}')"
echo
echo "Done. The server is running on ${IP}:${PORT} (UDP)."
echo "If your provider has its own firewall (Hetzner Firewalls, DigitalOcean Cloud Firewalls),"
echo "allow inbound UDP ${PORT} there too."
echo "Log: journalctl -u compjoust -f    Update: run this script again."
