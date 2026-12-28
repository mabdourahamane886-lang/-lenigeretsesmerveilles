@echo off
rem Lance un script sans modifier la strategie d'execution PowerShell du PC.
if "%~1"=="" goto usage
if not exist "%~dp0scripts\%~1.ps1" goto usage
set "BICKRI_CMD=%~1"
shift
set "BICKRI_ARGS="
:loop
if "%~1"=="" goto run
set BICKRI_ARGS=%BICKRI_ARGS% %1
shift
goto loop
:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\%BICKRI_CMD%.ps1" %BICKRI_ARGS%
exit /b %ERRORLEVEL%
:usage
echo Usage : bickri.cmd install^|start^|stop^|restart^|health-check^|validate^|backup^|restore^|update [-App nom] [options]
exit /b 1
