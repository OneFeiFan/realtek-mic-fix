@echo off
setlocal DisableDelayedExpansion
title Realtek Microphone - Repair
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -File "%~dp0files\MicFix.ps1" -Action Repair
set "MicFixResult=%ERRORLEVEL%"
pause
exit /b %MicFixResult%
