@echo off
title Duplicar Pendrives de Jogos PS2
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0PS2\DuplicarPendrivePS2.ps1" -Modo Menu
if errorlevel 1 pause
exit /b 0
