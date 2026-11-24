@echo off
setlocal
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Setup.ps1" -CopyForTeammate
set "copyResult=%errorlevel%"
pause
exit /b %copyResult%
