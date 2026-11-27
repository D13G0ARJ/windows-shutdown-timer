@echo off
title Desinstalar Apagado Pro
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\instalar.ps1" -Quitar
echo.
pause
