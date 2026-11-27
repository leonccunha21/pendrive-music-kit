@echo off
title Duplicar Pendrives de Jogos PS2
cd /d "%~dp0"
where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo PowerShell nao encontrado neste Windows.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0DuplicarPendrivePS2.ps1" -Modo Menu
if errorlevel 1 pause
exit /b 0

