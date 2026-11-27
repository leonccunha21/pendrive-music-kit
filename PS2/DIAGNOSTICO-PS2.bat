@echo off
title Diagnostico - Kit PS2
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0PS2\DuplicarPendrivePS2.ps1" -Modo Diagnostico
pause
exit /b 0
