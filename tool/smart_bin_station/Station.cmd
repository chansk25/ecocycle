@echo off
setlocal
if defined PSModulePath set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules;%PSModulePath%"
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Station.ps1" %*
set "stationResult=%errorlevel%"
if not "%stationResult%"=="0" if "%~1"=="" pause
exit /b %stationResult%
