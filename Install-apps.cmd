@echo off
setlocal EnableExtensions EnableDelayedExpansion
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
echo Each app will ask Yes/No before downloading.
set /p "ANSWER=Continue to elevation? [Y/N]: "
if /I not "%ANSWER%"=="Y" if /I not "%ANSWER%"=="YES" (
  echo Cancelled.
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
call :ASK "Install Google Chrome"
if "!SKIPSTAGE!"=="1" goto :SKIPGOOGLE
echo Downloading Google Chrome...
set "URL=https://dl.google.com/tag/s/appguid%3D%7B8A69D345-D564-463C-AFF1-A69D9E530F96%7D%26iid%3D%7BFE901152-E62D-B6A4-1428-F6D32C8995F1%7D%26lang%3Den%26browser%3D4%26usagestats%3D1%26appname%3DGoogle%2520Chrome%26needsadmin%3Dprefers%26ap%3D-arch_x64-statsdef_1%26installdataindex%3Dempty/update2/installers/ChromeSetup.exe"
set "FILE=%DLDIR%\ChromeSetup.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing Google Chrome silently...
  "%FILE%" /S >nul 2>&1
  echo Google Chrome installed.
)
:SKIPGOOGLE
echo.

call :ASK "Install Adobe Acrobat Reader"
if "!SKIPSTAGE!"=="1" goto :SKIPADOBE
echo Downloading Adobe Acrobat Reader...
set "URL=https://trials.adobe.com/AdobeProducts/APRO/Acrobat_HelpX/win32/Acrobat_DC_Web_x64_WWMUI.zip"
set "FILE=%DLDIR%\Acrobat_DC_Web_x64_WWMUI.zip"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Extracting Adobe Acrobat installer from ZIP...
  set "EXDIR=%DLDIR%\AcrobatExtract"
  if not exist "!EXDIR!" mkdir "!EXDIR!"
  set "VBS=%TEMP%\wpa_unzip.vbs"
  > "!VBS!" echo Set objShell = CreateObject("Shell.Application"^)
  >>"!VBS!" echo Set objZip = objShell.NameSpace("%FILE%"^)
  >>"!VBS!" echo Set objDest = objShell.NameSpace("!EXDIR!"^)
  >>"!VBS!" echo objDest.CopyHere objZip.Items, 20
  cscript //nologo "!VBS!" >nul 2>&1
  del /f /q "!VBS!" >nul 2>&1
  echo Installing Adobe Acrobat Reader silently...
  for /r "!EXDIR!" %%I in (*.msi) do (
    start /wait msiexec /i "%%I" /quiet /norestart >nul 2>&1
  )
  for /r "!EXDIR!" %%I in (*.exe) do (
    start /wait "%%I" /sAll /rs >nul 2>&1
  )
  echo Adobe Acrobat Reader installed.
)
:SKIPADOBE
echo.

call :ASK "Install Zoom"
if "!SKIPSTAGE!"=="1" goto :SKIPZOOM
echo Downloading Zoom...
set "URL=https://download.zoom.us/download/ZoomInstallerFull.exe"
set "FILE=%DLDIR%\ZoomInstallerFull.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing Zoom silently...
  "%FILE%" /quiet >nul 2>&1
  echo Zoom installed.
)
:SKIPZOOM
echo.

call :ASK "Install TeamViewer"
if "!SKIPSTAGE!"=="1" goto :SKIPTEAMVIEWER
echo Downloading TeamViewer...
set "URL=https://download.teamviewer.com/download/TeamViewer_Setup_x64.exe"
set "FILE=%DLDIR%\TeamViewer_Setup_x64.exe"
certutil -urlcache -split -f "%URL%" "%FILE%" >nul 2>&1
if exist "%FILE%" (
  echo Installing TeamViewer silently...
  "%FILE%" /S >nul 2>&1
  echo TeamViewer installed.
)
:SKIPTEAMVIEWER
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
set /p "STAGEANS=Run this step? (Y/N): "
if /I not "%STAGEANS%"=="Y" if /I not "%STAGEANS%"=="YES" (
  echo Skipped.
  set "SKIPSTAGE=1"
)
exit /b 0
