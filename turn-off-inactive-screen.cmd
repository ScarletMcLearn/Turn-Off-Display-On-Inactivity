@echo off
setlocal

set "SCRIPT_DIR=%~dp0"
set "ACTION=%~1"

if "%ACTION%"=="" goto help

if /i "%ACTION%"=="on" goto on
if /i "%ACTION%"=="-on" goto on
if /i "%ACTION%"=="start" goto on
if /i "%ACTION%"=="-start" goto on

if /i "%ACTION%"=="off" goto off
if /i "%ACTION%"=="-off" goto off
if /i "%ACTION%"=="stop" goto off
if /i "%ACTION%"=="-stop" goto off

if /i "%ACTION%"=="now" goto now
if /i "%ACTION%"=="-now" goto now

if /i "%ACTION%"=="status" goto status
if /i "%ACTION%"=="-status" goto status

goto help

:on
call "%SCRIPT_DIR%Start-Inactivity-Monitor.cmd"
echo Inactivity monitor started.
echo Showing inactivity countdown. Press Ctrl+C to stop watching; monitor keeps running.
where pwsh.exe >nul 2>nul
if errorlevel 1 (
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Show-Inactivity-Countdown.ps1" -Watch
) else (
    pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Show-Inactivity-Countdown.ps1" -Watch
)
exit /b %errorlevel%

:off
where pwsh.exe >nul 2>nul
if errorlevel 1 (
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Stop-Inactivity-Monitor.ps1"
) else (
    pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Stop-Inactivity-Monitor.ps1"
)
exit /b %errorlevel%

:now
call "%SCRIPT_DIR%Turn-Off-Display.cmd"
exit /b 0

:status
set "PID_FILE=%SCRIPT_DIR%state\InactivityMonitor.pid"
if not exist "%PID_FILE%" (
    echo Inactivity monitor stopped.
    exit /b 0
)
where pwsh.exe >nul 2>nul
if errorlevel 1 (
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Show-Inactivity-Countdown.ps1"
) else (
    pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Show-Inactivity-Countdown.ps1"
)
exit /b %errorlevel%

:help
echo Usage:
echo   turn-off-inactive-screen on
echo   turn-off-inactive-screen off
echo   turn-off-inactive-screen now
echo   turn-off-inactive-screen status
exit /b 1
