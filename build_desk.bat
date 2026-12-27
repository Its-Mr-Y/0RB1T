@echo off
setlocal
cd /d "%~dp0"
odin build desk -out:telemetry-desk.exe
if errorlevel 1 exit /b 1
if not exist SDL3.dll (
  for /f "delims=" %%R in ('odin root') do (
    if exist "%%R\vendor\sdl3\SDL3.dll" copy /y "%%R\vendor\sdl3\SDL3.dll" "SDL3.dll" >nul
  )
)
echo Built telemetry-desk.exe
