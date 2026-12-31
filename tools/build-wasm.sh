#!/usr/bin/env bash
# Compiles the authoritative pure-Odin simulation core to WebAssembly for web, desktop, OpenGame, and Android WebView.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/web/terminal/0rb1t-core.wasm"
odin build "$ROOT/src/wasm" -target:js_wasm32 -o:speed -out:"$OUT"
ls -lh "$OUT"
