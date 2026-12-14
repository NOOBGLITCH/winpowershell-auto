@echo off
setlocal EnableExtensions EnableDelayedExpansion
title winpowershell-auto - Install Apps (CMD Edition)
mode con: cols=100 lines=35 >nul 2>&1

rem ============================================================================
rem  Optional app installer - pure CMD, no winget, no PowerShell.
rem  Installs ONLY: Google Chrome + 7-Zip.
rem  Downloads official vendor .exe with certutil and installs SILENTLY.
rem  Each app asks Yes/No.
rem  Created by NOOBGLITCH (JIDNYESH PATIL)
rem  https://github.com/NOOBGLITCH
rem ============================================================================

cls
echo.
echo ===========================================================================
echo   Optional app installation (official .exe / silent)
echo   Apps: Google Chrome, 7-Zip
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo Each app will ask Yes/No before downloading.
set "AUTOYES=0"
if /I "%~1"=="-y" set "AUTOYES=1"
if /I "%~1"=="/y" set "AUTOYES=1"
if /I "%~1"=="yes" set "AUTOYES=1"
if /I "%~1"=="y" set "AUTOYES=1"
if "%AUTOYES%"=="1" (
  echo Auto-yes: installing all apps.
) else (
  set /p "ANSWER=Continue to elevation? [Y/N]: "
  if /I not "%ANSWER%"=="Y" if /I not "%ANSWER%"=="YES" (
    echo Cancelled.
    timeout /t 3 >nul
    exit /b 0
  )
)

net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting Administrator privileges...
  set "VBS=%TEMP%\wpa_elevate_i.vbs"
  > "%VBS%" echo Set UAC = CreateObject("Shell.Application"^)
  if "%AUTOYES%"=="1" (>>"%VBS%" echo UAC.ShellExecute "%~f0", "-y", "", "runas", 1) else (>>"%VBS%" echo UAC.ShellExecute "%~f0", "", "", "runas", 1)
  cscript //nologo "%VBS%" >nul 2>&1
  del /f /q "%VBS%" >nul 2>&1
  echo If UAC did not appear, right-click this file and choose "Run as administrator".
  exit /b
)

set "DLDIR=%TEMP%\winpowershell-auto-apps"
if not exist "%DLDIR%" mkdir "%DLDIR%"

echo.
call :ASK "Install Google Chrome"
if "!SKIPSTAGE!"=="1" goto :SKIPGOOGLE
setlocal DisableDelayedExpansion
echo Downloading Google Chrome...
set "URL=https://dl.google.com/tag/s/appguid%%3D%%7B8A69D345-D564-463C-AFF1-A69D9E530F96%%7D%%26iid%%3D%%7BFE901152-E62D-B6A4-1428-F6D32C8995F1%%7D%%26lang%%3Den%%26browser%%3D4%%26usagestats%%3D1%%26appname%%3DGoogle%%2520Chrome%%26needsadmin%%3Dprefers%%26ap%%3D-arch_x64-statsdef_1%%26installdataindex%%3Dempty/update2/installers/ChromeSetup.exe"
set "FILE=%DLDIR%\ChromeSetup.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing Google Chrome silently...
  "%FILE%" /S >nul 2>&1
  echo Google Chrome installed.
) else (echo Download failed for Google Chrome.)
endlocal
:SKIPGOOGLE
echo.

call :ASK "Install 7-Zip"
if "!SKIPSTAGE!"=="1" goto :SKIP7ZIP
echo Downloading 7-Zip...
set "URL=https://www.7-zip.org/a/7z2409-x64.exe"
set "FILE=%DLDIR%\7z2409-x64.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing 7-Zip silently...
  "%FILE%" /S >nul 2>&1
  echo 7-Zip installed.
) else (echo Download failed for 7-Zip.)
:SKIP7ZIP
echo.

echo ===========================================================================
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo App installation finished. Press any key to close.
pause >nul
endlocal
exit /b 0

:ASK
set "SKIPSTAGE=0"
echo.
echo ---------------------------------------------------------------------------
echo %~1
echo ---------------------------------------------------------------------------
if "%AUTOYES%"=="1" (
  set "STAGEANS=Y"
) else (
  set /p "STAGEANS=Run this step? (Y/N): "
)
if /I not "%STAGEANS%"=="Y" if /I not "%STAGEANS%"=="YES" (
  echo Skipped.
  set "SKIPSTAGE=1"
)
exit /b 0
