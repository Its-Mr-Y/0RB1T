# Convenience Windows wrapper around tools/app-local.sh
# Usage:
#   .\tools\build-app.ps1 test [SITE]
#   .\tools\build-app.ps1 live [SITE]
param(
    [ValidateSet("test", "live")]
    [string]$Kind = "test",
    [string]$Site = ""
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$bash = "C:\Program Files\Git\bin\bash.exe"
if (-not (Test-Path $bash)) {
    throw "Git Bash not found at $bash"
}

$script = "tools/app-local.sh"
$argsList = @($script, $Kind)
if ($Site -ne "") { $argsList += $Site }

Push-Location $repoRoot
try {
    & $bash @argsList
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    Pop-Location
}
