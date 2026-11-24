@echo off
setlocal
if defined PSModulePath set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules;%PSModulePath%"
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Setup.ps1" %*
set "setupResult=%errorlevel%"
if "%~1"=="" pause
exit /b %setupResult%
