@echo off
setlocal DisableDelayedExpansion
title Realtek Microphone - Undo
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -File "%~dp0files\MicFix.ps1" -Action Undo
set "MicFixResult=%ERRORLEVEL%"
pause
exit /b %MicFixResult%
