@echo off
setlocal
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Setup.ps1" %*
set "setupResult=%errorlevel%"
if "%~1"=="" pause
exit /b %setupResult%
