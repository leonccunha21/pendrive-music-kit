@echo off
title Diagnostico do Kit
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0DuplicarPendrive.ps1" -Modo Diagnostico
echo.
pause
exit /b 0
