@echo off
setlocal
cd /d "%~dp0\..\.."
set "ECO_GPS_OUTPUT=F:\StudioProjects1\EcoCycle_Local_Artifacts\browser-gps-2026-11-24\web"
set "ECO_GPS_NODE=%ProgramFiles%\nodejs\node.exe"
if not exist "%ECO_GPS_NODE%" set "ECO_GPS_NODE=node"
echo Keep this window open. Paste your EcoCycle app address in the test browser.
"%ECO_GPS_NODE%" tool\qa\browser_gps\server.mjs --web-root "%ECO_GPS_OUTPUT%"
if errorlevel 1 goto failed
exit /b 0
:failed
echo.
echo The browser GPS test could not start. Read the error above.
pause
exit /b 1
