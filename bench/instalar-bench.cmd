@echo off
rem Instala o LarpBench: copia LarpBench.dll para a pasta mods do Neo.
rem Coloque este arquivo e o LarpBench.dll na pasta raiz do Neo (onde estao series-s.cmd e bin\), ou aponte a pasta como 1o argumento.
setlocal
set "NEO=%~1"
if "%NEO%"=="" set "NEO=%~dp0"
tasklist | find /i "larp.exe" >nul && (echo Feche o jogo antes. & exit /b 1)
if not exist "%NEO%\bin\larp.exe" (echo Nao achei bin\larp.exe em "%NEO%". & exit /b 1)
if not exist "%NEO%\LarpBench.dll" if not exist "%~dp0LarpBench.dll" (echo LarpBench.dll nao encontrado. & exit /b 1)
if not exist "%NEO%\mods" mkdir "%NEO%\mods"
if exist "%NEO%\LarpBench.dll" (copy /y "%NEO%\LarpBench.dll" "%NEO%\mods\LarpBench.dll" >nul) else (copy /y "%~dp0LarpBench.dll" "%NEO%\mods\LarpBench.dll" >nul)
echo LarpBench instalado em "%NEO%\mods". No jogo, dentro do mundo, aperte F4.
if exist "%~dp0routes\route-1.txt" (mkdir "%NEO%\mods\routes" 2>nul & copy /y "%~dp0routes\route-*.txt" "%NEO%\mods\routes\" >nul & echo Rotas padrao copiadas.) else echo Aviso: nao achei a pasta routes ao lado deste arquivo.
