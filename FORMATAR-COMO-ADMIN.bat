@echo off
title Formatar Pendrives FAT32/MBR (Administrador)
cd /d "%~dp0"
echo.
echo Vou abrir o kit como Administrador para formatar os pendrives.
echo O Windows vai pedir permissao (Sim).
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0DuplicarPendrive.ps1\"','-Modo','Formatar') -Verb RunAs"
if errorlevel 1 (
    echo.
    echo Nao foi possivel abrir como Administrador.
    pause
)
exit /b 0
