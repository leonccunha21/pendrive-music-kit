@echo off
title Diagnostico - Kit PS2
cd /d "%~dp0"
where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo PowerShell nao encontrado neste Windows.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0DuplicarPendrivePS2.ps1" -Modo Diagnostico
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
