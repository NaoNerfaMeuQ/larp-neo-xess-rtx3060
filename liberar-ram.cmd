@echo off
rem Lista os programas que usam RAM e deixa escolher quais fechar, antes de abrir o jogo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\ram.ps1" %*
pause
