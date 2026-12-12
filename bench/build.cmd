@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" || exit /b 1
set "PATH=%USERPROFILE%\.cargo\bin;%PATH%"
cd /d %~dp0
if not exist target\native mkdir target\native
cl /nologo /std:c++20 /O2 /MD /EHsc /c src\native_overlay.cpp /Fotarget\native\native_overlay.obj || exit /b 1
lib /nologo /OUT:target\native\larpbench_native_overlay.lib target\native\native_overlay.obj || exit /b 1
rem The C++ library is produced outside Cargo, so force cargo to relink the cdylib each time.
del /q target\release\LarpBench.dll target\release\LarpBench.dll.lib target\release\LarpBench.dll.exp target\release\deps\LarpBench*.dll target\release\deps\LarpBench*.dll.lib target\release\deps\LarpBench*.dll.exp 2>nul
cargo +1.98.1 build --release 2>&1
echo EXIT=%ERRORLEVEL%
