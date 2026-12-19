@echo off
title Smoke test seguro - Kit PS2 (Administrador)
cd /d "%~dp0"
echo.
echo Vou abrir o smoke test PS2 COMO ADMINISTRADOR.
echo Voce ainda precisa informar -Drive e -Master, e confirmar PENDRIVE-DESCARTAVEL.
echo Exemplo (apos a janela Admin abrir):
echo   .\SMOKE-TEST-PS2.ps1 -Drive X -Master "D:\JogosPS2" -Simular
echo   .\SMOKE-TEST-PS2.ps1 -Drive X -Master "D:\JogosPS2" -Formatar
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-NoExit','-File','\"%~dp0SMOKE-TEST-PS2.ps1\"') -Verb RunAs"
if errorlevel 1 (
    echo.
    echo Nao foi possivel abrir como Administrador.
    pause
)
exit /b 0
