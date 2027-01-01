#!/bin/bash
# tools/app-page.sh FOLDER SITE : turns a copy of web/terminal into the page inside the Android app
set -e
d=$1
site=$2
cp "$(dirname "$0")/../mobile/phone.js" "$d/phone.js"
printf '%s\n' "$site" > "$d/site.txt"
sed -i 's|<script[^>]*src="./app.js"></script>|&<script src="./phone.js"></script>|' "$d/index.html"
[ -z "$COUNTER" ] || cat "$(dirname "$0")/../mobile/counter.js" >> "$d/phone.js"
grep -q 'phone.js' "$d/index.html" || { echo "index.html changed, phone.js was not added"; exit 1; }
