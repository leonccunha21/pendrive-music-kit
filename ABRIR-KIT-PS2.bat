@echo off
rem ==============================================================
rem  ABRIR-KIT-PS2.bat (raiz) - delega para PS2\ABRIR-KIT-PS2.bat
rem  Um so launcher para manter (sem copia duplicada p/ sincronizar).
rem ==============================================================
call "%~dp0PS2\ABRIR-KIT-PS2.bat" %*
exit /b %ERRORLEVEL%
