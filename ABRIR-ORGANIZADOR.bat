@echo off
title Organizador de Musicas
cd /d "%~dp0"
where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo PowerShell nao encontrado neste Windows.
    pause
    exit /b 1
)
if not exist "%~dp0organizador-musicas\HUD_Musicas.bat" (
    echo.
    echo Nao encontrei organizador-musicas\HUD_Musicas.bat
    echo A pasta organizador-musicas faz parte do kit; confira se ela nao foi apagada.
    pause
    exit /b 1
)
call "%~dp0organizador-musicas\HUD_Musicas.bat" %*
exit /b %ERRORLEVEL%
