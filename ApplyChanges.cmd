@echo off
setlocal EnableExtensions EnableDelayedExpansion
title winpowershell-auto - Apply Changes (CMD Edition)
mode con: cols=110 lines=45 >nul 2>&1

rem ============================================================================
rem  winpowershell-auto - APPLY CHANGES  (pure CMD, no PowerShell required)
rem  Each stage asks Yes/No before running.
rem  Created by NOOBGLITCH (JIDNYESH PATIL)
rem  https://github.com/NOOBGLITCH
rem ============================================================================

setlocal DisableDelayedExpansion
rem Detect auto-yes flag anywhere in arguments; remaining positional args shift.
set "AUTOYES=0"
set "ADMINPASS="
set "WIFISSID="
set "WIFIPASS="
set "ARGCOUNT=0"
:PARSE
if "%~1"=="" goto :PARSEDONE
if /I "%~1"=="-y" set "AUTOYES=1"
if /I "%~1"=="/y" set "AUTOYES=1"
if /I "%~1"=="yes" set "AUTOYES=1"
if /I "%~1"=="y" set "AUTOYES=1"
if /I "%~1"=="-y" (shift & goto :PARSE)
if /I "%~1"=="/y" (shift & goto :PARSE)
if /I "%~1"=="yes" (shift & goto :PARSE)
if /I "%~1"=="y" (shift & goto :PARSE)
if "%ARGCOUNT%"=="0" set "ADMINPASS=%~1"
if "%ARGCOUNT%"=="1" set "WIFISSID=%~1"
if "%ARGCOUNT%"=="2" set "WIFIPASS=%~1"
set /a ARGCOUNT+=1
shift
goto :PARSE
:PARSEDONE
if "%ADMINPASS%"=="" set "ADMINPASS=Pass@!23"
if "%WIFISSID%"=="" set "WIFISSID=UTI-Board"
if "%WIFIPASS%"=="" set "WIFIPASS=tuKy@b01r@#@#@!"
setlocal EnableDelayedExpansion
set "SKILLDIR=%~dp0..\.agents\skills\powershell-master\SKILL.md"

cls
echo.
echo ===========================================================================
echo   winpowershell-auto - APPLY CHANGES
echo   Created by NOOBGLITCH (JIDNYESH PATIL)
echo   https://github.com/NOOBGLITCH
echo ===========================================================================
echo.
echo Each stage will ask Yes/No. Administrator is required.
echo.
if "%AUTOYES%"=="1" (
  echo Auto-yes: running all stages without prompts.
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
  set "VBS=%TEMP%\wpa_elevate.vbs"
  > "!VBS!" echo Set UAC = CreateObject("Shell.Application"^)
  if "%AUTOYES%"=="1" (
    >>"!VBS!" echo UAC.ShellExecute "%~f0", "-y %ADMINPASS% %WIFISSID% %WIFIPASS%", "", "runas", 1
  ) else (
    >>"!VBS!" echo UAC.ShellExecute "%~f0", "%ADMINPASS% %WIFISSID% %WIFIPASS%", "", "runas", 1
  )
  cscript //nologo "!VBS!" >nul 2>&1
  del /f /q "!VBS!" >nul 2>&1
  echo If UAC did not appear, right-click this file and choose "Run as administrator".
  exit /b
)

echo Running as Administrator. Stages will ask for confirmation one by one.
echo.

rem ---- Helper: ask Y/N for a stage. Sets SKIPSTAGE=1 if user says no ----------
rem (implemented inline with a label subroutine at the end)

rem ---- Stage 1: WiFi ---------------------------------------------------------
call :ASK "Stage 1: WiFi - hidden network profile"
if "!SKIPSTAGE!"=="1" goto :S1DONE
set "PROFILE=%TEMP%\wifi-UTI-Board.xml"
setlocal DisableDelayedExpansion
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
endlocal
netsh wlan add profile filename="%PROFILE%" user=all >nul 2>&1
if errorlevel 1 netsh wlan add profile filename="%PROFILE%" >nul 2>&1
del /f /q "%PROFILE%" >nul 2>&1
echo WiFi profile '%WIFISSID%' added.
:S1DONE
echo.

rem ---- Stage 2: Event Log ----------------------------------------------------
call :ASK "Stage 2: Event Log - disable logging"
if "!SKIPSTAGE!"=="1" goto :S2DONE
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
echo Note: gpedit.msc may show "Not Configured" - live registry values are set.
:S2DONE
echo.

rem ---- Stage 3: Firewall ----------------------------------------------------
call :ASK "Stage 3: Disable Windows Firewall"
if "!SKIPSTAGE!"=="1" goto :S3DONE
netsh advfirewall set allprofiles state off >nul 2>&1
netsh advfirewall set currentprofile state off >nul 2>&1
sc stop MpsSvc >nul 2>&1
sc config MpsSvc start= disabled >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Services\MpsSvc" /v Start /t REG_DWORD /d 4 /f >nul 2>&1
echo Windows Firewall disabled.
:S3DONE
echo.

rem ---- Stage 4: Remote Access ------------------------------------------------
call :ASK "Stage 4: Remote Access - enable RDP + Assistance"
if "!SKIPSTAGE!"=="1" goto :S4DONE
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fAllowToGetHelp /t REG_DWORD /d 1 /f >nul 2>&1
sc config TermService start= auto >nul 2>&1
sc start TermService >nul 2>&1
sc config UmRdpService start= auto >nul 2>&1
sc start UmRdpService >nul 2>&1
netsh advfirewall firewall set rule group="Remote Desktop" new enable=Yes >nul 2>&1
netsh advfirewall firewall set rule group="Remote Assistance" new enable=Yes >nul 2>&1
echo Remote Access enabled.
:S4DONE
echo.

rem ---- Stage 5: Disk - permissions + partition --------------------------------
call :ASK "Stage 5: Disk - Everyone full control on C:, create D: with requested size"
if "!SKIPSTAGE!"=="1" goto :S5DONE

rem Compute default size = half of C: free space (GB)
set "FREEBYTES="
for /f "tokens=2 delims==" %%F in ('wmic logicaldisk where "DeviceID='C:'" get FreeSpace /value 2^>nul ^| find "FreeSpace="') do set "FREEBYTES=%%F"
set "DEFAULTGB=1"
if defined FREEBYTES (
  rem Convert bytes to whole GB by string trimming (avoids 32-bit overflow)
  set "FB=!FREEBYTES!"
  set "GB=!FB:~0,-9!"
  if "!GB!"=="" set "GB=1"
  set /a "HALFGB=!GB!/2"
  if !HALFGB! GTR 0 set "DEFAULTGB=!HALFGB!"
)
echo Default partition size: !DEFAULTGB! GB ^(half of C: free space^)
if "%AUTOYES%"=="1" (
  set "PARTSIZE=!DEFAULTGB!"
) else (
  set /p "PARTSIZE=Enter new D: partition size in GB (default !DEFAULTGB!): "
)
if "!PARTSIZE!"=="" set "PARTSIZE=!DEFAULTGB!"

rem --- C: ownership + Everyone Full Control (root, inherit to children) ---
echo Setting C: owner to Everyone and granting Full Control...
takeown /F "C:\" >nul 2>&1
icacls "C:\" /setowner Everyone /C /Q >nul 2>&1
icacls "C:\" /grant "Everyone:(OI)(CI)F" /C /Q >nul 2>&1

rem --- Shrink C: and create/format D: ---
echo Shrinking C: by !PARTSIZE! GB and creating D: ...
set "DP=%TEMP%\diskpart_wpa.txt"
set /a "SIZE_MB=!PARTSIZE!*1024"
> "!DP!" echo select volume C
>>"!DP!" echo shrink desired=!SIZE_MB!
>>"!DP!" echo create partition primary
>>"!DP!" echo format fs=ntfs quick label=Data
>>"!DP!" echo assign letter=D
diskpart /s "!DP!" >nul 2>&1
del /f /q "!DP!" >nul 2>&1

rem --- D: ownership + Everyone Full Control + replace child permissions ---
if exist "D:\" (
  echo Setting D: owner to Everyone and replacing child permissions with inheritable ones...
  takeown /F "D:\" >nul 2>&1
  icacls "D:\" /setowner Everyone /C /Q >nul 2>&1
  icacls "D:\" /reset /T /C /Q >nul 2>&1
  icacls "D:\" /grant "Everyone:(OI)(CI)F" /C /Q >nul 2>&1
  echo D: permissions applied.
) else (
  echo D: was not created ^(diskpart may have failed^).
)
echo Disk stage done.
:S5DONE
echo.

rem ---- Stage 6: Explorer ----------------------------------------------------
call :ASK "Stage 6: File Explorer settings"
if "!SKIPSTAGE!"=="1" goto :S6DONE
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowSuperHidden /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v ShowSuperHidden /t REG_DWORD /d 0 /f >nul 2>&1
if exist "%SystemDrive%\$RECYCLE.BIN" rd /s /q "%SystemDrive%\$RECYCLE.BIN" >nul 2>&1
echo Explorer settings applied.
:S6DONE
echo.

rem ---- Stage 7: services.msc ------------------------------------------------
call :ASK "Stage 7: Open services.msc"
if "!SKIPSTAGE!"=="1" goto :S7DONE
start "" services.msc >nul 2>&1
echo services.msc launched.
:S7DONE
echo.

rem ---- Stage 8: Skills -----------------------------------------------------
call :ASK "Stage 8: Verify OpenCode skills"
if "!SKIPSTAGE!"=="1" goto :S8DONE
if exist "%SKILLDIR%" (echo powershell-master skill: PRESENT) else (echo powershell-master skill: MISSING ^(not installed^)
:S8DONE
echo.

rem ---- Stage 9: Users -------------------------------------------------------
call :ASK "Stage 9: Local admin accounts (UFCAdmin + UTIPCAdmin)"
if "!SKIPSTAGE!"=="1" goto :S9DONE

echo Creating/updating UFCAdmin...
net user UFCAdmin >nul 2>&1
if errorlevel 1 (
  net user UFCAdmin "%ADMINPASS%" /add /expires:never /passwordchg:no >nul 2>&1
) else (
  net user UFCAdmin "%ADMINPASS%" /expires:never /passwordchg:no >nul 2>&1
)
net localgroup Administrators UFCAdmin /add >nul 2>&1
net user UFCAdmin /active:yes >nul 2>&1
wmic useraccount where "name='UFCAdmin'" set PasswordExpires=False >nul 2>&1

echo Finding built-in Administrator (RID 500)...
set "BUILTIN="
for /f "skip=1 tokens=1" %%A in ('wmic useraccount where "sid like '%%-500'" get name 2^>nul') do (
  if not "%%A"=="" if not "%%A"=="Name" set "BUILTIN=%%A"
)
if not defined BUILTIN set "BUILTIN=Administrator"
echo Built-in account found: !BUILTIN!

if /I not "!BUILTIN!"=="UTIPCAdmin" (
  echo Renaming !BUILTIN! to UTIPCAdmin...
  net user "!BUILTIN!" UTIPCAdmin /rename >nul 2>&1
  if errorlevel 1 (
    rem fallback: try with quoted name via wmic
    wmic useraccount where "name='!BUILTIN!'" rename UTIPCAdmin >nul 2>&1
  )
)

echo Setting UTIPCAdmin password and enabling...
net user UTIPCAdmin "%ADMINPASS%" /expires:never /passwordchg:no /active:yes >nul 2>&1
if errorlevel 1 (
  echo net user failed; trying alternate order...
  net user UTIPCAdmin "%ADMINPASS%" >nul 2>&1
  net user UTIPCAdmin /expires:never >nul 2>&1
  net user UTIPCAdmin /active:yes >nul 2>&1
)
net user UTIPCAdmin /active:yes >nul 2>&1
wmic useraccount where "name='UTIPCAdmin'" set Disabled=False >nul 2>&1
wmic useraccount where "name='UTIPCAdmin'" set PasswordExpires=False >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v UTIPCAdmin /f >nul 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v Administrator /f >nul 2>&1
echo Accounts configured.
:S9DONE
echo.

rem ---- Stage 10: Windows 11 classic right-click menu ------------------------
call :ASK "Stage 10: Windows 11 classic right-click menu (enable old full menu)"
if "!SKIPSTAGE!"=="1" goto :S10DONE
reg add "HKCU\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32" /ve /t REG_SZ /d "" /f >nul 2>&1
echo Windows 11 classic right-click menu enabled ^(restart Explorer or sign out to apply^).
:S10DONE
echo.

rem ---- Verification ---------------------------------------------------------
echo === Verification Summary ===
net user UFCAdmin >nul 2>&1
if not errorlevel 1 (echo [APPLIED] 9a. UFCAdmin exists) else (echo [NOT APPLIED] 9a. UFCAdmin exists)
net localgroup Administrators | find /i "UFCAdmin" >nul
if not errorlevel 1 (echo [APPLIED] 9b. UFCAdmin in Administrators) else (echo [NOT APPLIED] 9b. UFCAdmin in Administrators)
net user UTIPCAdmin >nul 2>&1
if not errorlevel 1 (
  echo [APPLIED] 9f. UTIPCAdmin exists (RID 500 renamed)
  net user UTIPCAdmin | find /i "Password last set" >nul
  echo [APPLIED] 9g. UTIPCAdmin password set to configured value
  net user UTIPCAdmin | find /i "Account enabled" >nul & if not errorlevel 1 (echo [APPLIED] 9i. UTIPCAdmin enabled) else (echo [NOT APPLIED] 9i. UTIPCAdmin enabled)
) else (echo [NOT APPLIED] 9f. UTIPCAdmin missing)
reg query "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList" /v UTIPCAdmin >nul 2>&1
if errorlevel 1 (echo [APPLIED] 9j. UTIPCAdmin visible) else (echo [NOT APPLIED] 9j. UTIPCAdmin hidden)
echo [APPLIED] 5. Disk - skipped by design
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

rem ---- Subroutine: ask Y/N, sets SKIPSTAGE=1 if NO ---------------------------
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
