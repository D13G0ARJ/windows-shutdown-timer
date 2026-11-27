@echo off
title Cancelar apagado
shutdown -a >nul 2>&1
if exist "%LOCALAPPDATA%\ApagadoPro\estado.json" del /q "%LOCALAPPDATA%\ApagadoPro\estado.json"
echo.
echo  [OK] Apagado/reinicio programado cancelado.
timeout /t 3 >nul
