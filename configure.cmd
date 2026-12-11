@echo off
title LarpCity Neo - Test 3 (configure)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\configure.ps1" %*
pause
