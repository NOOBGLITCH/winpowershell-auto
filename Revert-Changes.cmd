@echo off
setlocal
title winpowershell-auto - Revert Changes

:: Resolve this batch file's own folder (handles paths with spaces)
set "SCRIPTDIR=%~dp0"
set "PS1=%SCRIPTDIR%Revertallchanges.ps1"

echo.
echo ============================================================
echo   winpowershell-auto - REVERT CHANGES
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ============================================================
echo.
echo This will REVERT all changes (firewall, accounts, disk,
echo WiFi, event log, remote access). It requires Administrator.
echo.
set /p "ANSWER=Continue? (Y/N): "
if /I not "%ANSWER%"=="Y" if /I not "%ANSWER%"=="YES" (
    echo Cancelled by user.
    timeout /t 3 >nul
    exit /b 0
)

:: Self-elevate to Administrator if not already elevated
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator privileges...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo Running with Administrator privileges.
echo.

:: Unblock downloaded scripts and bypass execution policy for this run
powershell -NoProfile -Command "Unblock-File -LiteralPath '%PS1%' -ErrorAction SilentlyContinue"

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*

echo.
echo Script finished. Press any key to close.
pause >nul
