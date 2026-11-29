@echo off
rem ==============================================================
rem  ABRIR-KIT-PS2.bat - launcher moderno do Kit PS2
rem  Abre o motor DuplicarPendrivePS2.ps1 em modo menu.
rem  Compativel com Windows 10/11 (cmd.exe), sem dependencias extras.
rem ==============================================================
setlocal EnableExtensions EnableDelayedExpansion

rem --- Console: UTF-8, titulo, limpa tela ---
chcp 65001 >nul 2>&1
cd /d "%~dp0"
title Duplicar Pendrives de Jogos PS2

set "KIT_DIR=%~dp0"
set "PS_SCRIPT=%KIT_DIR%DuplicarPendrivePS2.ps1"
set "CONFIG_FILE=%KIT_DIR%config.ini"
set "LOG_DIR=%KIT_DIR%logs"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%" >nul 2>&1

rem --- Detecta PowerShell (obrigatorio; o kit roda um .ps1) ---
set "HAS_PS=0"
where powershell.exe >nul 2>&1 && set "HAS_PS=1"

rem --- Ativa cores ANSI (VT) quando possivel; cai para modo simples ---
set "VT=0"
set "PSV=n/a"
if "!HAS_PS!"=="1" (
  for /F "usebackq tokens=1,2 delims==" %%a in (`powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$m=0;Add-Type -Name VT -Namespace K -MemberDefinition '[DllImport(\"kernel32.dll\",SetLastError=true)]public static extern bool SetConsoleMode(IntPtr h,int m);[DllImport(\"kernel32.dll\",SetLastError=true)]public static extern IntPtr GetStdHandle(int n);[DllImport(\"kernel32.dll\",SetLastError=true)]public static extern bool GetConsoleMode(IntPtr h,out int m);';$h=[K.VT]::GetStdHandle(-11);[void][K.VT]::GetConsoleMode($h,[ref]$m);if([K.VT]::SetConsoleMode($h,$m -bor 4)){'VT=1'}else{'VT=0'};'PSV='+$PSVersionTable.PSVersion.ToString()"`) do (
    if /I "%%a"=="VT"  set "VT=%%b"
    if /I "%%a"=="PSV" set "PSV=%%b"
  )
)

rem --- Paleta de cores (vazia se VT indisponivel) ---
set "ESC="
for /F "delims=" %%a in ('echo prompt $E^| cmd') do set "ESC=%%a"
set "C_RST="
set "C_B="
set "C_DIM="
set "C_TITLE="
set "C_DARK="
set "C_OK="
set "C_WARN="
set "C_ERR="
set "C_KEY="
if "!VT!"=="1" (
  set "C_RST=!ESC![0m"
  set "C_B=!ESC![1m"
  set "C_DIM=!ESC![2m"
  set "C_TITLE=!ESC![96m"
  set "C_DARK=!ESC![90m"
  set "C_OK=!ESC![92m"
  set "C_WARN=!ESC![93m"
  set "C_ERR=!ESC![91m"
  set "C_KEY=!ESC![97m"
) else (
  color 0B 2>nul
)

rem --- Versao do kit (le do motor) e status de administrador ---
set "KIT_VER=?"
if exist "%PS_SCRIPT%" (
  for /F "tokens=2 delims='" %%a in ('findstr /I /C:"$script:Version" "%PS_SCRIPT%"') do set "KIT_VER=%%a"
)
set "ADMIN=0"
net session >nul 2>&1 && set "ADMIN=1"

set "LINE=------------------------------------------------------------------------"
set "RC=0"

cls

rem ============================ CABECALHO ============================
echo.
echo %C_TITLE%========================================================================%C_RST%
echo %C_TITLE%  %C_B%DUPLICAR PENDRIVES DE JOGOS PS2%C_RST%   %C_DARK%Kit PS2  v!KIT_VER!%C_RST%
echo %C_TITLE%========================================================================%C_RST%
echo.
echo   %C_DARK%Kit     %C_RST% !KIT_DIR!
echo   %C_DARK%Script  %C_RST% !PS_SCRIPT!
echo   %C_DARK%Config  %C_RST% !CONFIG_FILE!
echo   %C_DARK%Logs    %C_RST% !LOG_DIR!
echo   %C_DARK%Motor   %C_RST% powershell.exe -NoProfile -ExecutionPolicy Bypass
echo   %C_DARK%Sessao  %C_RST% !DATE! !TIME!   %C_DARK%PowerShell !PSV!%C_RST%
if "!ADMIN!"=="1" (
  echo   %C_DARK%Privilegio%C_RST% %C_OK%Administrador%C_RST%
) else (
  echo   %C_DARK%Privilegio%C_RST% %C_WARN%usuario comum%C_RST% %C_DARK%^(formatar exige admin; o resto funciona^)%C_RST%
)
echo.
echo %C_DARK%!LINE!%C_RST%

rem ======================= VERIFICACAO RAPIDA =======================
echo %C_TITLE%  VERIFICACAO RAPIDA%C_RST%
if "!HAS_PS!"=="1" (
  echo   %C_OK%[OK]%C_RST% PowerShell !PSV!
) else (
  echo   %C_ERR%[X]%C_RST% PowerShell nao encontrado
)
if exist "%PS_SCRIPT%" (
  echo   %C_OK%[OK]%C_RST% Motor DuplicarPendrivePS2.ps1 encontrado
) else (
  echo   %C_ERR%[X]%C_RST% DuplicarPendrivePS2.ps1 nao encontrado
)
if exist "%CONFIG_FILE%" (
  echo   %C_OK%[OK]%C_RST% config.ini encontrado
) else (
  echo   %C_WARN%[^^!]%C_RST% config.ini ausente %C_DARK%^(usa padroes; veja config.exemplo.ini^)%C_RST%
)
if exist "%LOG_DIR%" (
  echo   %C_OK%[OK]%C_RST% Pasta de logs pronta
) else (
  echo   %C_ERR%[X]%C_RST% Nao foi possivel criar a pasta de logs
)
if "!ADMIN!"=="1" (
  echo   %C_OK%[OK]%C_RST% Executando como Administrador
) else (
  echo   %C_WARN%[^^!]%C_RST% Sem privilegio de administrador %C_DARK%^(formatacao/menu PS2 podem exigir^)%C_RST%
)
if "!VT!"=="1" (
  echo   %C_OK%[OK]%C_RST% Terminal com cores ANSI
) else (
  echo   %C_WARN%[^^!]%C_RST% Terminal sem cores ANSI %C_DARK%^(modo simples^)%C_RST%
)
echo %C_DARK%!LINE!%C_RST%
echo.

rem ========================= ERROS FATAIS ===========================
if not "!HAS_PS!"=="1" (
  echo %C_ERR%[X] PowerShell nao encontrado. Use Windows 10/11.%C_RST%
  echo.
  echo   %C_DARK%Pressione qualquer tecla para sair...%C_RST%
  pause >nul
  endlocal & exit /b 1
)

if not exist "%PS_SCRIPT%" (
  echo %C_ERR%[X] DuplicarPendrivePS2.ps1 nao encontrado ao lado deste .bat.%C_RST%
  echo   %C_DARK%Esperado em:%C_RST% !PS_SCRIPT!
  echo.
  echo   %C_DARK%Pressione qualquer tecla para sair...%C_RST%
  pause >nul
  endlocal & exit /b 1
)

rem ========================== EXECUCAO ==============================
echo %C_TITLE%  Iniciando menu do kit PS2...%C_RST% %C_DARK%^(Ctrl+C cancela^)%C_RST%
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Modo Menu
set "RC=%ERRORLEVEL%"

rem ============================ RODAPE ==============================
echo.
echo %C_TITLE%========================================================================%C_RST%
if "!RC!"=="0" (
  echo %C_TITLE%  %C_OK%[OK]%C_TITLE% KIT PS2 ENCERRADO - sucesso%C_RST%
) else (
  echo %C_TITLE%  %C_ERR%[X]%C_TITLE% KIT PS2 ENCERRADO - codigo !RC!%C_RST%
)
echo %C_TITLE%========================================================================%C_RST%
echo   %C_DARK%Codigo de saida%C_RST% : !RC!
echo   %C_DARK%Encerrado em    %C_RST% : !DATE! !TIME!
echo   %C_DARK%Logs            %C_RST% : !LOG_DIR!
echo   %C_DARK%Config          %C_RST% : !CONFIG_FILE!
echo   %C_DARK%!LINE!%C_RST%
echo   %C_DARK%Ultimo relatorio:%C_RST% !LOG_DIR!\relatorio_*.txt
echo   %C_DARK%Eventos JSONL   :%C_RST% !LOG_DIR!\eventos_*.jsonl
echo   %C_DARK%Transcricao     :%C_RST% !LOG_DIR!\transcricao_*.txt
echo   %C_DARK%Progresso       :%C_RST% !LOG_DIR!\*.progress
echo   %C_DARK%Checkpoint      :%C_RST% !LOG_DIR!\*.ok.csv
echo %C_DARK%!LINE!%C_RST%

if not "!RC!"=="0" (
  echo.
  echo %C_ERR%Ocorreu um erro. Veja as mensagens acima e a pasta de logs.%C_RST%
  echo.
  echo   %C_DARK%Pressione qualquer tecla para sair...%C_RST%
  pause >nul
)

endlocal & exit /b !RC!
