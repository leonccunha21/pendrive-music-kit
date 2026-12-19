@echo off
title Testar Pendrive - velocidade e integridade
cd /d "%~dp0"
where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo PowerShell nao encontrado neste Windows.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0DuplicarPendrive.ps1" -Modo Testar
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%
