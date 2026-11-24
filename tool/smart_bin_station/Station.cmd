@echo off
setlocal
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Station.ps1" %*
set "stationResult=%errorlevel%"
if not "%stationResult%"=="0" if "%~1"=="" pause
exit /b %stationResult%
