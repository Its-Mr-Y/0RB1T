#!/bin/bash
# Deploys the native Linux `0rb1t` server binary + systemd units to Proxmox (CT 101 by default).
# Usage:
#   tools/deploy-server.sh [path/to/0rb1t-linux-amd64]
#   CTID=101 tools/deploy-server.sh bin/0rb1t-linux-amd64
#
# Notes:
# - Compiles or uploads a Linux x86_64 ELF binary of `src/` (built via `odin build src -o:speed -out:bin/0rb1t-linux-amd64` on Linux/WSL, or pass your built binary path).
# - Runs `0rb1t serve /var/lib/0rb1t/0rb1t.db 8085 --bind 127.0.0.1` as user `orbit`.
# - Preserves `/var/lib/0rb1t/0rb1t.db` and installs daily online SQLite backups via `0rb1t-backup.timer`.
set -euo pipefail
cd "$(dirname "$0")/.."

PVE=${PVE:-/c/Users/defyd/OneDrive/Documents/claude-homelab/pve.sh}
CTID=${CTID:-101}
BIN=${1:-bin/0rb1t-linux-amd64}

if [ ! -f "$BIN" ]; then
	echo "Missing Linux x86_64 binary: $BIN" >&2
	echo "Build it on Linux or WSL with:" >&2
	echo "  odin build src -o:speed -out:bin/0rb1t-linux-amd64" >&2
	echo "(Requires libsqlite3-dev / libsqlite3.so on the target container.)" >&2
	exit 1
fi

if ! file "$BIN" 2>/dev/null | grep -qi 'ELF.*64-bit'; then
	echo "Warning: $BIN does not look like a 64-bit Linux ELF binary; aborting to avoid breaking CT $CTID." >&2
	exit 1
fi

[ "$(bash "$PVE" "pct status $CTID" | awk '{print $2}')" = "running" ] || {
	echo "Container $CTID is not running on pve1." >&2
	exit 1
}

echo "Deploying $BIN + systemd units to CT $CTID..."

# 1. Ensure orbit user, state directory, and libsqlite3 runtime exist
bash "$PVE" "pct exec $CTID -- bash -c 'set -e
id -u orbit >/dev/null 2>&1 || useradd --system --home-dir /var/lib/0rb1t --shell /usr/sbin/nologin orbit
mkdir -p /var/lib/0rb1t/backups
chown -R orbit:orbit /var/lib/0rb1t
chmod 750 /var/lib/0rb1t /var/lib/0rb1t/backups
ldconfig -p | grep -q libsqlite3 || (apt-get update -qq && apt-get install -y -qq libsqlite3-0)
'"

# 2. Atomically stage the binary & daily Real-World Sky fetcher
bash "$PVE" "pct exec $CTID -- bash -c 'set -e; cat > /usr/local/bin/.0rb1t.new && chown root:root /usr/local/bin/.0rb1t.new && chmod 755 /usr/local/bin/.0rb1t.new && mv /usr/local/bin/.0rb1t.new /usr/local/bin/0rb1t'" < "$BIN"
bash "$PVE" "pct exec $CTID -- bash -c 'set -e; cat > /usr/local/bin/.0rb1t-fetch-realsky.py.new && chown root:root /usr/local/bin/.0rb1t-fetch-realsky.py.new && chmod 755 /usr/local/bin/.0rb1t-fetch-realsky.py.new && mv /usr/local/bin/.0rb1t-fetch-realsky.py.new /usr/local/bin/0rb1t-fetch-realsky.py'" < tools/fetch-realsky.py

# 3. Install systemd service + backup timer + daily Real-World Sky refresh timer
bash "$PVE" "pct exec $CTID -- bash -c 'cat > /etc/systemd/system/0rb1t-server.service'" < tools/0rb1t-server.service
bash "$PVE" "pct exec $CTID -- bash -c 'cat > /etc/systemd/system/0rb1t-backup.service'" < tools/0rb1t-backup.service
bash "$PVE" "pct exec $CTID -- bash -c 'cat > /etc/systemd/system/0rb1t-backup.timer'" < tools/0rb1t-backup.timer
bash "$PVE" "pct exec $CTID -- bash -c 'cat > /etc/systemd/system/0rb1t-realsky.service'" < tools/0rb1t-realsky.service
bash "$PVE" "pct exec $CTID -- bash -c 'cat > /etc/systemd/system/0rb1t-realsky.timer'" < tools/0rb1t-realsky.timer

# 4. Reload systemd, refresh Real-World Sky feed, restart service, enable timers, and verify health + realsky
bash "$PVE" "pct exec $CTID -- bash -c 'set -e
systemctl daemon-reload
systemctl enable --now 0rb1t-realsky.timer
systemctl start 0rb1t-realsky.service || true
systemctl enable --now 0rb1t-server.service
systemctl restart 0rb1t-server.service
systemctl enable --now 0rb1t-backup.timer
sleep 1
curl -fsS http://127.0.0.1:8085/api/v1/universe/health
echo
curl -fsS http://127.0.0.1:8085/api/v1/realsky | head -c 220
echo
systemctl is-active 0rb1t-server.service
'"

echo "0RB1T backend deployed on CT $CTID (127.0.0.1:8085)."
echo "Ensure CT 101 /etc/caddy/Caddyfile routes /api/* to 127.0.0.1:8085 (see docs/PROXMOX.md)."
