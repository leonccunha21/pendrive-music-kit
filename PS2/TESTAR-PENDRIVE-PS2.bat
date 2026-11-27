@echo off
title Testar Pendrive - Kit PS2
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0PS2\DuplicarPendrivePS2.ps1" -Modo Testar
if errorlevel 1 pause
exit /b 0
