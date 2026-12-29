@echo off
setlocal
set "ROOT=%~dp0.."
"C:\Program Files\Git\bin\bash.exe" -c "cd '%ROOT:\=/%' && bash tools/app-local.sh %*"
