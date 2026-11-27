@echo off
title Testar Pendrive - velocidade e integridade
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0DuplicarPendrive.ps1" -Modo Testar
echo.
pause
exit /b 0
