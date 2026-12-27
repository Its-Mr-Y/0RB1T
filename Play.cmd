@echo off
setlocal
cd /d "%~dp0"
if not exist telemetry.exe (
  odin build src -out:telemetry.exe
  if errorlevel 1 goto done
)
:menu
cls
telemetry.exe
echo.
echo   [1] Rehearse camera     [2] Rehearse radio    [3] Try burst
echo   [4] Launch camera       [5] Launch radio      [6] Flight report
echo   [7] Flight Desk (SDL3)  [Q] Quit
choice /c 1234567Q /n
set "pick=%errorlevel%"
if %pick% GEQ 8 exit /b 0
if %pick% EQU 7 (
  if not exist telemetry-desk.exe call build_desk.bat
  if exist telemetry-desk.exe start "" telemetry-desk.exe
  goto menu
)
if %pick% EQU 6 telemetry.exe status
if %pick% EQU 5 telemetry.exe launch radio
if %pick% EQU 4 telemetry.exe launch camera
if %pick% GEQ 4 goto done
echo   [1] T+60 s    [2] T+87 s    [3] T+88 s
choice /c 123 /n
set "sec=60"
if errorlevel 2 set "sec=87"
if errorlevel 3 set "sec=88"
if %pick% EQU 1 telemetry.exe rehearse camera %sec%
if %pick% EQU 2 telemetry.exe rehearse radio %sec%
if %pick% EQU 3 telemetry.exe rehearse burst %sec%
:done
pause
if exist telemetry.exe goto menu
