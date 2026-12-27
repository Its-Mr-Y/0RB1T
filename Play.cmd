@echo off
setlocal
cd /d "%~dp0"
if not exist 0rb1t.exe (
  odin build src -out:0rb1t.exe
  if errorlevel 1 goto done
)
:menu
cls
0rb1t.exe
echo.
echo   [1] Launch 0RB1T Workstation (9-App SDL3)
echo   [2] Simulate Solar System (1 day / emergent events)
echo   [3] Rehearse orbital pass (camera / radio / burst)
echo   [4] Launch local live flight    [5] Flight report    [6] Flight journal
echo   [Q] Quit
choice /c 123456Q /n
set "pick=%errorlevel%"
if %pick% GEQ 7 exit /b 0
if %pick% EQU 1 (
  if not exist 0rb1t-desk.exe call build_desk.bat
  if exist 0rb1t-desk.exe start "" 0rb1t-desk.exe
  goto menu
)
if %pick% EQU 2 0rb1t.exe sim 1 2026
if %pick% EQU 3 0rb1t.exe rehearse camera 60
if %pick% EQU 4 0rb1t.exe launch camera
if %pick% EQU 5 0rb1t.exe status
if %pick% EQU 6 0rb1t.exe journal
:done
pause
if exist 0rb1t.exe goto menu
