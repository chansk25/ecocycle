@echo off
setlocal
if defined PSModulePath set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules;%PSModulePath%"
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Setup.ps1" -CopyForTeammate
set "copyResult=%errorlevel%"
pause
exit /b %copyResult%
