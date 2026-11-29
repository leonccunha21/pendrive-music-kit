@echo off
setlocal EnableExtensions EnableDelayedExpansion
title Converter USBExtreme PS2
cd /d "%~dp0"

where powershell.exe >nul 2>&1
if errorlevel 1 (
    echo.
    echo PowerShell nao encontrado. Use Windows 10/11.
    echo.
    pause
    exit /b 1
)

if not exist "%~dp0ConverterUSBExtreme.ps1" (
    echo.
    echo ConverterUSBExtreme.ps1 nao encontrado ao lado deste .bat.
    echo.
    pause
    exit /b 1
)

if "%~1"=="" (
    echo.
    echo ==============================================
    echo  CONVERTER USBExtreme  ^(OPL FAT32 + ISO ^>4GB^)
    echo ==============================================
    echo.
    echo Gera ul.cfg + ul.* para jogos ISO maiores que 4 GB.
    echo EXPERIMENTAL: teste UM jogo no OPL antes de gravar tudo.
    echo.
    set /p "IN= Pasta com os ISOs (mestre): "
    set /p "OUT= Pasta de saida (vazio = ..._USBExtreme): "
    if not defined OUT set "OUT=!IN!_USBExtreme"
) else (
    set "IN=%~1"
    if "%~2"=="" ( set "OUT=%~dpn1_USBExtreme" ) else ( set "OUT=%~2" )
)

if not defined IN (
    echo.
    echo Pasta de entrada nao informada.
    echo.
    pause
    exit /b 1
)
if not defined OUT (
    echo.
    echo Pasta de saida nao informada.
    echo.
    pause
    exit /b 1
)
if not exist "!IN!\" (
    echo.
    echo Pasta de entrada nao encontrada: "!IN!"
    echo.
    pause
    exit /b 1
)

if not exist "!OUT!\" mkdir "!OUT!" >nul 2>&1

echo.
echo Entrada : "!IN!"
echo Saida   : "!OUT!"
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ConverterUSBExtreme.ps1" -InputDir "!IN!" -OutputDir "!OUT!"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo.
    echo ERRO na conversao ^(codigo %RC%^).
    echo.
    pause
    exit /b 1
)

echo.
echo Concluido. ul.cfg + ul.* em: "!OUT!"
echo Copie esses arquivos para a RAIZ do pendrive e use UsbExtreme=Sim no kit PS2.
echo EXPERIMENTAL: teste UM jogo no OPL antes de gravar tudo.
echo.
pause
exit /b 0
