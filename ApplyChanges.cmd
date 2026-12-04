@echo off
setlocal EnableExtensions EnableDelayedExpansion
title winpowershell-auto - Apply Changes (CMD Edition)
mode con: cols=110 lines=45 >nul 2>&1

rem ============================================================================
rem  winpowershell-auto - APPLY CHANGES  (pure CMD, no PowerShell required)
rem  Created by NOOBGLITCH (JIDNYESH PATIL)
rem  https://github.com/NOOBGLITCH
rem ============================================================================

rem ---- Configurable values (edit here or pass as args: %1 password, %2 SSID, %3 wifi pass)
set "ADMINPASS=%~1"
if "%ADMINPASS%"=="" set "ADMINPASS=Pass@!23"
set "WIFISSID=%~2"
if "%WIFISSID%"=="" set "WIFISSID=UTI-Board"
set "WIFIPASS=%~3"
if "%WIFIPASS%"=="" set "WIFIPASS=tuKy@b01r@#@#@!"
set "SKILLDIR=%~dp0..\.agents\skills\powershell-master\SKILL.md"

cls
echo.
echo ===========================================================================
echo   winpowershell-auto - APPLY CHANGES
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo This will APPLY system changes: WiFi, Event Log, Firewall, Remote Access,
echo Explorer, services.msc and local admin accounts. Administrator is required.
echo.
set /p "ANSWER=Continue? (Y/N): "
if /I not "%ANSWER%"=="Y" if /I not "%ANSWER%"=="YES" (
  echo Cancelled by user.
  timeout /t 3 >nul
  exit /b 0
)

net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting Administrator privileges...
  rem Self-elevate with a tiny VBScript (no PowerShell dependency)
  set "VBS=%TEMP%\wpa_elevate.vbs"
  > "%VBS%" echo Set UAC = CreateObject("Shell.Application"^)
  >>"%VBS%" echo UAC.ShellExecute "%~f0", "%ADMINPASS% %WIFISSID% %WIFIPASS%", "", "runas", 1
  cscript //nologo "%VBS%" >nul 2>&1
  del /f /q "%VBS%" >nul 2>&1
  echo If UAC did not appear, right-click this file and choose "Run as administrator".
  exit /b
)

echo Running as Administrator. Starting stages...
echo.

rem ---- Stage 1: WiFi (hidden WPA2-PSK profile) -------------------------------
echo === Stage 1: WiFi - hidden network profile ===
set "PROFILE=%TEMP%\wifi-UTI-Board.xml"
> "%PROFILE%" echo ^<?xml version="1.0" encoding="UTF-8"?^>
>>"%PROFILE%" echo ^<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1"^>
>>"%PROFILE%" echo   ^<name^>%WIFISSID%^</name^>
>>"%PROFILE%" echo   ^<SSIDConfig^>
>>"%PROFILE%" echo     ^<SSID^>
>>"%PROFILE%" echo       ^<name^>%WIFISSID%^</name^>
>>"%PROFILE%" echo     ^</SSID^>
>>"%PROFILE%" echo     ^<nonBroadcast^>true^</nonBroadcast^>
>>"%PROFILE%" echo   ^</SSIDConfig^>
>>"%PROFILE%" echo   ^<connectionType^>ESS^</connectionType^>
>>"%PROFILE%" echo   ^<connectionMode^>manual^</connectionMode^>
>>"%PROFILE%" echo   ^<MSM^>
>>"%PROFILE%" echo     ^<security^>
>>"%PROFILE%" echo       ^<authEncryption^>
>>"%PROFILE%" echo         ^<authentication^>WPA2PSK^</authentication^>
>>"%PROFILE%" echo         ^<encryption^>AES^</encryption^>
>>"%PROFILE%" echo         ^<useOneX^>false^</useOneX^>
>>"%PROFILE%" echo       ^</authEncryption^>
>>"%PROFILE%" echo       ^<sharedKey^>
>>"%PROFILE%" echo         ^<keyType^>passPhrase^</keyType^>
>>"%PROFILE%" echo         ^<protected^>false^</protected^>
>>"%PROFILE%" echo         ^<keyMaterial^>%WIFIPASS%^</keyMaterial^>
>>"%PROFILE%" echo       ^</sharedKey^>
>>"%PROFILE%" echo     ^</security^>
>>"%PROFILE%" echo   ^</MSM^>
>>"%PROFILE%" echo ^</WLANProfile^>
netsh wlan add profile filename="%PROFILE%" user=all >nul 2>&1
if errorlevel 1 netsh wlan add profile filename="%PROFILE%" >nul 2>&1
del /f /q "%PROFILE%" >nul 2>&1
echo WiFi profile '%WIFISSID%' added.
echo.

rem ---- Stage 2: Event Log ----------------------------------------------------
echo === Stage 2: Event Log - disable logging ===
reg add "HKLM\SOFTWARE\Policies\Microsoft\MMC\{975797FC-4E2A-11D0-B702-00C04FD8DBF7}" /v Restrict_Run /t REG_DWORD /d 1 /f >nul 2>&1
for %%L in (Application Security Setup System) do (
  reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\EventLog\%%L" /v Retention /t REG_SZ /d 0 /f >nul 2>&1
  reg delete "HKLM\SOFTWARE\Policies\Microsoft\Windows\EventLog\%%L" /v MaxSize /f >nul 2>&1
  wevtutil sl %%L /rt:true >nul 2>&1
)
for %%S in (EventLog Wecsvc EventSystem WdiServiceHost WdiSystemHost) do (
  sc stop %%S >nul 2>&1
  sc config %%S start= disabled >nul 2>&1
)
for /f "tokens=*" %%E in ('wevtutil el 2^>nul') do wevtutil cl "%%E" >nul 2>&1
echo Event Log disabled and logs cleared.
echo Note: gpedit.msc reads Registry.pol; live registry values are set.
echo.

rem ---- Stage 3: Firewall -----------------------------------------------------
echo === Stage 3: Disable Windows Firewall ===
netsh advfirewall set allprofiles state off >nul 2>&1
netsh advfirewall set currentprofile state off >nul 2>&1
sc stop MpsSvc >nul 2>&1
sc config MpsSvc start= disabled >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Services\MpsSvc" /v Start /t REG_DWORD /d 4 /f >nul 2>&1
echo Windows Firewall disabled.
echo.

rem ---- Stage 4: Remote Access ------------------------------------------------
echo === Stage 4: Remote Access - enable RDP + Assistance ===
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fAllowToGetHelp /t REG_DWORD /d 1 /f >nul 2>&1
sc config TermService start= auto >nul 2>&1
sc start TermService >nul 2>&1
sc config UmRdpService start= auto >nul 2>&1
sc start UmRdpService >nul 2>&1
netsh advfirewall firewall set rule group="Remote Desktop" new enable=Yes >nul 2>&1
netsh advfirewall firewall set rule group="Remote Assistance" new enable=Yes >nul 2>&1
echo Remote Access enabled.
echo.

rem ---- Stage 5: Disk --------------------------------------------------------
echo === Stage 5: Disk - SKIPPED (no disk/ACL/ownership operations) ===
echo.

rem ---- Stage 6: Explorer ----------------------------------------------------
echo === Stage 6: File Explorer settings ===
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowSuperHidden /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowSuperHidden /t REG_DWORD /d 0 /f >nul 2>&1
if exist "%SystemDrive%\$RECYCLE.BIN" rd /s /q "%SystemDrive%\$RECYCLE.BIN" >nul 2>&1
echo Explorer settings applied.
echo.

rem ---- Stage 7: services.msc ------------------------------------------------
echo === Stage 7: Open services.msc ===
start "" services.msc >nul 2>&1
echo services.msc launched.
echo.

rem ---- Stage 8: Skills verify ------------------------------------------------
echo === Stage 8: Verify OpenCode skills ===
if exist "%SKILLDIR%" (
  echo powershell-master skill: PRESENT
) else (
  echo powershell-master skill: MISSING ^(not installed by this script^)
)
echo.

rem ---- Stage 9: Users -------------------------------------------------------
echo === Stage 9: Local admin accounts ===
net user UFCAdmin >nul 2>&1
if errorlevel 1 (
  net user UFCAdmin "%ADMINPASS%" /add /expires:never /passwordchg:no >nul 2>&1
) else (
  net user UFCAdmin "%ADMINPASS%" /expires:never /passwordchg:no >nul 2>&1
)
net localgroup Administrators UFCAdmin /add >nul 2>&1
net user UFCAdmin /active:yes >nul 2>&1

rem Find built-in Administrator (RID 500) by well-known name
net user Administrator >nul 2>&1
if not errorlevel 1 (
  net user Administrator UTIPCAdmin /rename >nul 2>&1
)
net user UTIPCAdmin "%ADMINPASS%" /expires:never /passwordchg:no /active:yes >nul 2>&1
net user UTIPCAdmin /active:yes >nul 2>&1
wmic useraccount where "name='UTIPCAdmin'" set Disabled=False >nul 2>&1
wmic useraccount where "name='UTIPCAdmin'" set PasswordExpires=False >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v UTIPCAdmin /f >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v Administrator /f >nul 2>&1
echo Accounts configured: UFCAdmin and UTIPCAdmin enabled, password never expires.
echo.

rem ---- Verification ---------------------------------------------------------
echo === Verification Summary ===
net user UFCAdmin >nul 2>&1 & if not errorlevel 1 (echo [APPLIED] 9a. UFCAdmin exists) else (echo [NOT APPLIED] 9a. UFCAdmin exists)
net localgroup Administrators >nul 2>&1
net localgroup Administrators | find /i "UFCAdmin" >nul & if not errorlevel 1 (echo [APPLIED] 9b. UFCAdmin in Administrators) else (echo [NOT APPLIED] 9b. UFCAdmin in Administrators)
net user UTIPCAdmin >nul 2>&1 & if not errorlevel 1 (echo [APPLIED] 9f. RID 500 renamed to UTIPCAdmin) else (echo [NOT APPLIED] 9f. RID 500 renamed to UTIPCAdmin)
net user UTIPCAdmin | find /i "Account enabled" >nul & if not errorlevel 1 (echo [APPLIED] 9i. UTIPCAdmin enabled) else (echo [NOT APPLIED] 9i. UTIPCAdmin enabled)
reg query "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v UTIPCAdmin >nul 2>&1 & if errorlevel 1 (echo [APPLIED] 9j. UTIPCAdmin visible) else (echo [NOT APPLIED] 9j. UTIPCAdmin visible)
echo [APPLIED] 5. Disk - skipped by design ^(no disk operations^)
echo.

echo ===========================================================================
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo All tasks completed. Press any key to close.
pause >nul
endlocal
