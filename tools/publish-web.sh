#!/bin/bash
# Publishes web/ + Android OTA manifest (terminal/ota-manifest.json + commit.txt) to https://0rb1t.mr-y.dev/ (CT 101:/var/www/0rb1t).
# Preserves /var/www/0rb1t/0RB1T.apk across web updates and keeps /var/www/.0rb1t-old as a rollback backup.
# Usage:
#   tools/publish-web.sh              publish web + OTA manifest only (auto-updates installed APKs)
#   tools/publish-web.sh --apk        also publish bin/0RB1T.apk and verify its public SHA-256
#   tools/publish-web.sh --allow-dirty [--apk]   allow deploying with uncommitted files outside web/
set -e
cd "$(dirname "$0")/.."
PVE=/c/Users/defyd/OneDrive/Documents/claude-homelab/pve.sh

UPLOAD_APK=0
ALLOW_DIRTY=0
for arg in "$@"; do
	case "$arg" in
		--apk) UPLOAD_APK=1 ;;
		--allow-dirty) ALLOW_DIRTY=1 ;;
		*) echo "usage: tools/publish-web.sh [--apk] [--allow-dirty]" >&2; exit 1 ;;
	esac
done

if [ "$ALLOW_DIRTY" -eq 0 ]; then
	[ -z "$(git status --porcelain -- web)" ] || { echo "commit web/ changes first so the OTA manifest maps to a commit"; exit 1; }
fi
[ -f web/terminal/index.html ] && [ -f web/terminal/app.js ] && [ -f web/terminal/0rb1t-core.wasm ] || { echo "missing web/terminal files (run ./tools/build-wasm.sh first)"; exit 1; }
if [ "$UPLOAD_APK" -eq 1 ]; then
	[ -f bin/0RB1T.apk ] || { echo "missing bin/0RB1T.apk — run tools/app-local.sh live first"; exit 1; }
fi

[ "$(bash "$PVE" 'pct exec 101 -- test -d /var/www/0rb1t && echo yes')" = yes ] || { echo "container 101 has no /var/www/0rb1t"; exit 1; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/new"
cp -r web/. "$T/new/"
rm -f "$T/new/CNAME" "$T/new/terminal/ota-manifest.json" "$T/new/terminal/commit.txt" "$T/new/terminal/"*.gz

COMMIT=${COMMIT_OVERRIDE:-$(git rev-parse HEAD)}
SHELL_VER=${SHELL_VER:-1}
printf '%s\n' "$COMMIT" > "$T/new/terminal/commit.txt"
bash tools/web-manifest.sh "$T/new/terminal" "$COMMIT" "$SHELL_VER" > "$T/new/terminal/ota-manifest.json"

tar czf - -C "$T" new | bash "$PVE" "pct exec 101 -- bash -c 'set -e; W=/var/www; rm -rf \$W/.0rb1t-new; mkdir \$W/.0rb1t-new; tar xzf - --no-same-owner -C \$W/.0rb1t-new; chown -R root:root \$W/.0rb1t-new; chmod -R u=rwX,go=rX \$W/.0rb1t-new
if [ -f \$W/0rb1t/0RB1T.apk ]; then cp -p \$W/0rb1t/0RB1T.apk \$W/.0rb1t-new/new/; fi
rm -rf \$W/.0rb1t-old; mv \$W/0rb1t \$W/.0rb1t-old; mv \$W/.0rb1t-new/new \$W/0rb1t; rmdir \$W/.0rb1t-new'"

if [ "$UPLOAD_APK" -eq 1 ]; then
	LOCAL_SHA=$(sha256sum -b bin/0RB1T.apk | awk '{print $1}')
	bash "$PVE" "pct exec 101 -- bash -c 'set -e; cat > /var/www/0rb1t/.0RB1T.apk.new && chown root:root /var/www/0rb1t/.0RB1T.apk.new && chmod 644 /var/www/0rb1t/.0RB1T.apk.new && mv /var/www/0rb1t/.0RB1T.apk.new /var/www/0rb1t/0RB1T.apk'" < bin/0RB1T.apk
	REMOTE_SHA=$(curl -fsSL "https://0rb1t.mr-y.dev/0RB1T.apk" | sha256sum -b | awk '{print $1}')
	[ "$LOCAL_SHA" = "$REMOTE_SHA" ] || { echo "APK upload SHA-256 mismatch! local=$LOCAL_SHA remote=$REMOTE_SHA" >&2; exit 1; }
	echo "APK live: https://0rb1t.mr-y.dev/0RB1T.apk (sha256=$REMOTE_SHA)"
fi

echo "OTA live: https://0rb1t.mr-y.dev/terminal/ota-manifest.json (commit=$COMMIT, minShell=$SHELL_VER)"
echo "Rollback backup: /var/www/.0rb1t-old on CT 101."
