@echo off
rem Monitor de GPU/CPU em segundo plano (grava logs\gpu-monitor-*.csv). Apague a linha abaixo para desativar.
start "" /min powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0bin\monitor.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\launch.ps1" -SeriesS %*
rem Resumo automatico do log (logs\resumo.txt): e este arquivo que se envia para analise.
timeout /t 3 /nobreak >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\resumo.ps1"
pause
