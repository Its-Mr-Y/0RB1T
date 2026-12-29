#!/bin/bash
# tools/web-manifest.sh DIR COMMIT [MIN_SHELL] : writes ota-manifest.json for the Android app's in-app updater
set -e
dir=${1:-}
commit=${2:-}
min_shell=${3:-1}
[ -n "$dir" ] && [ -d "$dir" ] && [ -n "$commit" ] || { echo "usage: tools/web-manifest.sh DIR COMMIT [MIN_SHELL]" >&2; exit 1; }
[[ "$commit" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "invalid commit: $commit" >&2; exit 1; }
[[ "$min_shell" =~ ^[0-9]+$ ]] || { echo "invalid min_shell: $min_shell" >&2; exit 1; }

core=(index.html dossiers.js engine.js viewport3d.js audio.js app.js)
for f in "${core[@]}"; do
	[ -f "$dir/$f" ] || { echo "missing core file: $dir/$f" >&2; exit 1; }
done

files=("${core[@]}")
while IFS= read -r rel; do
	[ -n "$rel" ] || continue
	rel=${rel#./}
	case "$rel" in
		index.html|dossiers.js|engine.js|viewport3d.js|audio.js|app.js) continue ;;
		site.txt|phone.js|bundled-manifest.json|ota-manifest.json|manifest.json|sw.js|commit.txt|*.gz) continue ;;
	esac
	files+=("$rel")
done < <(cd "$dir" && find . -type f | LC_ALL=C sort)

printf '{\n  "schema": 1,\n  "commit": "%s",\n  "minShell": %s,\n  "files": {\n' "$commit" "$min_shell"
last=$((${#files[@]} - 1))
for i in "${!files[@]}"; do
	rel=${files[$i]}
	[[ "$rel" =~ ^[A-Za-z0-9._/-]+$ ]] && [[ "$rel" != *..* ]] && [[ "$rel" != /* ]] || { echo "unsafe path in manifest: $rel" >&2; exit 1; }
	full="$dir/$rel"
	hash=$(sha256sum -b "$full" | awk '{print $1}')
	size=$(wc -c < "$full" | tr -d ' \r\n')
	comma=","
	[ "$i" -eq "$last" ] && comma=""
	printf '    "%s": {"sha256": "%s", "size": %s}%s\n' "$rel" "$hash" "$size" "$comma"
done
printf '  }\n}\n'
