@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1
color 0B
cls
title Duplicar Pendrives de Jogos PS2
cd /d "%~dp0"

set "KIT_DIR=%~dp0"
set "PS_SCRIPT=%KIT_DIR%DuplicarPendrivePS2.ps1"
set "CONFIG_FILE=%KIT_DIR%config.ini"
set "LOG_DIR=%KIT_DIR%logs"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%" >nul 2>&1

echo.
echo ==============================================================
echo   DUPLICAR PENDRIVES DE JOGOS PS2
echo ==============================================================
echo   Kit     : %KIT_DIR%
echo   Script  : %PS_SCRIPT%
echo   Config  : %CONFIG_FILE%
echo   Logs    : %LOG_DIR%
echo   Motor   : powershell.exe -NoProfile -ExecutionPolicy Bypass
echo ==============================================================
echo.

where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo PowerShell nao encontrado. Use Windows 10/11.
    echo.
    pause
    endlocal
    exit /b 1
)

if not exist "%PS_SCRIPT%" (
    echo.
    echo DuplicarPendrivePS2.ps1 nao encontrado ao lado deste .bat.
    echo Esperado em: %PS_SCRIPT%
    echo.
    pause
    endlocal
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Modo Menu
set "RC=%ERRORLEVEL%"

echo.
echo ==============================================================
echo   KIT PS2 ENCERRADO
echo ==============================================================
echo   Codigo de saida : !RC!
echo   Logs            : !LOG_DIR!
echo   Config          : !CONFIG_FILE!
echo   Ultimo relatorio: !LOG_DIR!\relatorio_*.txt
echo   Eventos JSONL   : !LOG_DIR!\eventos_*.jsonl
echo   Transcricao     : !LOG_DIR!\transcricao_*.txt
echo   Progresso       : !LOG_DIR!\*.progress
echo   Checkpoint      : !LOG_DIR!\*.ok.csv
echo ==============================================================

if not "!RC!"=="0" (
    echo.
    echo Ocorreu um erro. Veja as mensagens acima e a pasta de logs.
    pause
)

endlocal & exit /b !RC!
