@echo off
rem Remove o LarpBench da pasta mods do Neo (nao apaga rotas nem relatorios).
setlocal
set "NEO=%~1"
if "%NEO%"=="" set "NEO=%~dp0"
tasklist | find /i "larp.exe" >nul && (echo Feche o jogo antes. & exit /b 1)
del /q "%NEO%\mods\LarpBench.dll" 2>nul
echo LarpBench removido.
