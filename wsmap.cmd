@echo off
rem Mostra quanto da memoria do jogo esta na RAM (rode com o jogo aberto, de preferencia no fim de uma janela do cronometro).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\wsmap.ps1" %*
pause
