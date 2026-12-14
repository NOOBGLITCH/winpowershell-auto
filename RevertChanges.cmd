@echo off
setlocal EnableExtensions EnableDelayedExpansion
title winpowershell-auto - Revert Changes (CMD Edition)
mode con: cols=110 lines=45 >nul 2>&1

rem ============================================================================
rem  winpowershell-auto - REVERT CHANGES  (pure CMD)
rem  Each stage asks Yes/No before running.
rem  Created by NOOBGLITCH (JIDNYESH PATIL)
rem  https://github.com/NOOBGLITCH
rem ============================================================================

set "AUTOYES=0"
if /I "%~1"=="-y" set "AUTOYES=1"
if /I "%~1"=="/y" set "AUTOYES=1"
if /I "%~1"=="yes" set "AUTOYES=1"
if /I "%~1"=="y" set "AUTOYES=1"
set "WIFISSID=%~1"
if "%AUTOYES%"=="1" set "WIFISSID=%~2"
if "%WIFISSID%"=="" set "WIFISSID=UTI-Board"

cls
echo.
echo ===========================================================================
echo   winpowershell-auto - REVERT CHANGES
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo Each stage will ask Yes/No. Administrator is required.
echo.
if "%AUTOYES%"=="1" (
  echo Auto-yes: running all revert stages without prompts.
) else (
  set /p "ANSWER=Continue to elevation? (Y/N): "
  if /I not "%ANSWER%"=="Y" if /I not "%ANSWER%"=="YES" (
    echo Cancelled by user.
    timeout /t 3 >nul
    exit /b 0
  )
)

net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting Administrator privileges...
  set "VBS=%TEMP%\wpa_elevate_r.vbs"
  > "!VBS!" echo Set UAC = CreateObject("Shell.Application"^)
  if "%AUTOYES%"=="1" (>>"!VBS!" echo UAC.ShellExecute "%~f0", "-y %WIFISSID%", "", "runas", 1) else (>>"!VBS!" echo UAC.ShellExecute "%~f0", "%WIFISSID%", "", "runas", 1)
  cscript //nologo "!VBS!" >nul 2>&1
  del /f /q "!VBS!" >nul 2>&1
  echo If UAC did not appear, right-click this file and choose "Run as administrator".
  exit /b
)

echo Running as Administrator. Stages will ask for confirmation one by one.
echo.

rem ---- Stage 1: accounts ----------------------------------------------------
call :ASK "Revert stage 1: Restore local accounts"
if "!SKIPSTAGE!"=="1" goto :R1DONE
net localgroup Administrators UFCAdmin /delete >nul 2>&1
net user UFCAdmin /delete >nul 2>&1
net user UTIPCAdmin >nul 2>&1
if not errorlevel 1 net user UTIPCAdmin Administrator /rename >nul 2>&1
net user Administrator /active:yes >nul 2>&1
wmic useraccount where "name='Administrator'" set Disabled=False >nul 2>&1
wmic useraccount where "name='Administrator'" set PasswordExpires=True >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v UTIPCAdmin /f >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v Administrator /f >nul 2>&1
echo Local accounts restored.
:R1DONE
echo.

rem ---- Stage 2: skills (no-op) ----------------------------------------------
call :ASK "Revert stage 2: Skills - no-op"
if "!SKIPSTAGE!"=="1" goto :R2DONE
echo Nothing to do.
:R2DONE
echo.

rem ---- Stage 3: services.msc (no-op) ----------------------------------------
call :ASK "Revert stage 3: services.msc - no-op"
if "!SKIPSTAGE!"=="1" goto :R3DONE
echo Nothing to do.
:R3DONE
echo.

rem ---- Stage 4: Explorer ----------------------------------------------------
call :ASK "Revert stage 4: Restore File Explorer settings"
if "!SKIPSTAGE!"=="1" goto :R4DONE
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v Hidden /t REG_DWORD /d 2 /f >nul 2>&1
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v Hidden /t REG_DWORD /d 2 /f >nul 2>&1
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowSuperHidden /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowSuperHidden /t REG_DWORD /d 0 /f >nul 2>&1
echo Explorer settings restored.
:R4DONE
echo.

rem ---- Stage 5: Disk - restore ACLs/ownership (no partition deletion) ------
call :ASK "Revert stage 5: Restore C:/D: ownership and remove Everyone grants"
if "!SKIPSTAGE!"=="1" goto :R5DONE
echo Restoring C: owner to TrustedInstaller and removing Everyone grants...
icacls "C:\" /remove:g Everyone /C /Q >nul 2>&1
icacls "C:\" /setowner "NT AUTHORITY\SYSTEM" /C /Q >nul 2>&1
if exist "D:\" (
  icacls "D:\" /remove:g Everyone /C /Q >nul 2>&1
  icacls "D:\" /setowner "NT AUTHORITY\SYSTEM" /C /Q >nul 2>&1
)
echo ACLs restored. Partition D: left intact.
:R5DONE
echo.

rem ---- Stage 6: Remote Access -----------------------------------------------
call :ASK "Revert stage 6: Disable Remote Desktop + Assistance"
if "!SKIPSTAGE!"=="1" goto :R6DONE
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 1 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fAllowToGetHelp /t REG_DWORD /d 0 /f >nul 2>&1
sc config TermService start= demand >nul 2>&1
sc config UmRdpService start= demand >nul 2>&1
netsh advfirewall firewall set rule group="Remote Desktop" new enable=No >nul 2>&1
netsh advfirewall firewall set rule group="Remote Assistance" new enable=No >nul 2>&1
echo Remote Access disabled.
:R6DONE
echo.

rem ---- Stage 7: Firewall ----------------------------------------------------
call :ASK "Revert stage 7: Re-enable Windows Firewall"
if "!SKIPSTAGE!"=="1" goto :R7DONE
netsh advfirewall set allprofiles state on >nul 2>&1
sc config MpsSvc start= auto >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Services\MpsSvc" /v Start /t REG_DWORD /d 2 /f >nul 2>&1
sc start MpsSvc >nul 2>&1
echo Windows Firewall re-enabled.
:R7DONE
echo.

rem ---- Stage 8: Event Log ---------------------------------------------------
call :ASK "Revert stage 8: Restore Event Log services and policy"
if "!SKIPSTAGE!"=="1" goto :R8DONE
reg delete "HKLM\SOFTWARE\Policies\Microsoft\MMC\{975797FC-4E2A-11D0-B702-00C04FD8DBF7}" /f >nul 2>&1
for %%L in (Application Security Setup System) do (
  reg delete "HKLM\SOFTWARE\Policies\Microsoft\Windows\EventLog\%%L" /v Retention /f >nul 2>&1
  reg delete "HKLM\SOFTWARE\Policies\Microsoft\Windows\EventLog\%%L" /v MaxSize /f >nul 2>&1
  wevtutil sl %%L /rt:false >nul 2>&1
)
for %%S in (EventLog Wecsvc EventSystem WdiServiceHost WdiSystemHost) do (
  sc config %%S start= auto >nul 2>&1
  sc start %%S >nul 2>&1
)
echo Event Log services and policy restored.
:R8DONE
echo.

rem ---- Stage 9: WiFi --------------------------------------------------------
call :ASK "Revert stage 9: Remove WiFi profile"
if "!SKIPSTAGE!"=="1" goto :R9DONE
netsh wlan delete profile name="%WIFISSID%" >nul 2>&1
netsh wlan show profiles | find /i "%WIFISSID%" >nul
if errorlevel 1 (echo [REVERTED] 9. WiFi profile removed.) else (echo [NOT REVERTED] 9. WiFi profile still present.)
:R9DONE
echo.

rem ---- Stage 10: Windows 11 classic right-click menu (revert) ---------------
call :ASK "Revert stage 10: Windows 11 classic right-click menu (restore default)"
if "!SKIPSTAGE!"=="1" goto :R10DONE
reg delete "HKCU\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}" /f >nul 2>&1
echo Windows 11 right-click menu restored to default.
:R10DONE
echo.

echo === Verification Summary ===
net user UFCAdmin >nul 2>&1
if errorlevel 1 (echo [REVERTED] 1a. UFCAdmin removed) else (echo [NOT REVERTED] 1a. UFCAdmin still present)
net user Administrator >nul 2>&1
if not errorlevel 1 (echo [REVERTED] 1b. Administrator restored) else (echo [NOT REVERTED] 1b. Administrator missing)
echo.

echo ===========================================================================
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo Done. Press any key to close.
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
  set /p "STAGEANS=Run this stage? (Y/N): "
)
if /I not "%STAGEANS%"=="Y" if /I not "%STAGEANS%"=="YES" (
  echo Skipped.
  set "SKIPSTAGE=1"
)
exit /b 0
