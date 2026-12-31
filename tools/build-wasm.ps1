# Compiles the authoritative pure-Odin simulation core to WebAssembly on Windows.
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$Out = Join-Path $Root "web\terminal\0rb1t-core.wasm"
odin build (Join-Path $Root "src\wasm") -target:js_wasm32 -o:speed -out:$Out
Get-Item $Out | Select-Object Name, Length, LastWriteTime
