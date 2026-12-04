@echo off
setlocal EnableExtensions
title winpowershell-auto - Install Apps (CMD Edition)
mode con: cols=100 lines=35 >nul 2>&1

rem ============================================================================
rem  Optional app installer - pure CMD, no winget, no PowerShell.
rem  Downloads official vendor .exe / .msi with certutil and
rem  installs them SILENTLY.
rem  Created by NOOBGLITCH (JIDNYESH PATIL)
rem  https://github.com/NOOBGLITCH
rem ============================================================================

cls
echo.
echo ===========================================================================
echo   Optional app installation (official .exe / silent)
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo Apps offered:
echo   - Google Chrome
echo   - Adobe Acrobat Reader
echo   - Zoom
echo   - TeamViewer
echo.
set /p "ANSWER=Download and silently install all four apps? [Y/N]: "
if /I not "%ANSWER%"=="Y" if /I not "%ANSWER%"=="YES" (
  echo No apps will be installed.
  timeout /t 3 >nul
  exit /b 0
)

net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting Administrator privileges...
  set "VBS=%TEMP%\wpa_elevate_i.vbs"
  > "%VBS%" echo Set UAC = CreateObject("Shell.Application"^)
  >>"%VBS%" echo UAC.ShellExecute "%~f0", "", "", "runas", 1
  cscript //nologo "%VBS%" >nul 2>&1
  del /f /q "%VBS%" >nul 2>&1
  echo If UAC did not appear, right-click this file and choose "Run as administrator".
  exit /b
)

set "DLDIR=%TEMP%\winpowershell-auto-apps"
if not exist "%DLDIR%" mkdir "%DLDIR%"

rem Helper is inlined per app (batch has no functions with clean returns).

echo.
echo Downloading Google Chrome...
set "URL=https://dl.google.com/chrome/install/latest/chrome_installer.exe"
set "FILE=%DLDIR%\chrome_installer.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing Google Chrome silently...
  "%FILE%" /S >nul 2>&1
  echo Google Chrome installed.
) else (echo Download failed for Google Chrome.)

echo.
echo Downloading Adobe Acrobat Reader...
set "URL=https://download.adobe.com/pub/adobe/reader/win/Acroreadlatest/AcroRead.msi"
set "FILE=%DLDIR%\AcroRead.msi"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing Adobe Acrobat Reader silently...
  start /wait msiexec /i "%FILE%" /quiet /norestart >nul 2>&1
  echo Adobe Acrobat Reader installed.
) else (echo Download failed for Adobe Acrobat Reader.)

echo.
echo Downloading Zoom...
set "URL=https://download.zoom.us/download/ZoomInstallerFull.exe"
set "FILE=%DLDIR%\ZoomInstallerFull.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing Zoom silently...
  "%FILE%" /quiet >nul 2>&1
  echo Zoom installed.
) else (echo Download failed for Zoom.)

echo.
echo Downloading TeamViewer...
set "URL=https://download.teamviewer.com/download/TeamViewer_Setup.exe"
set "FILE=%DLDIR%\TeamViewer_Setup.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing TeamViewer silently...
  "%FILE%" /S >nul 2>&1
  echo TeamViewer installed.
) else (echo Download failed for TeamViewer.)

echo.
echo ===========================================================================
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo App installation finished. Press any key to close.
pause >nul
endlocal
