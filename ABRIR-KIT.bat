@echo off
title Duplicar Pendrives de Musica
cd /d "%~dp0"
where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo PowerShell nao encontrado neste Windows.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0DuplicarPendrive.ps1" -Modo Menu
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" pause
exit /b %RC%
