@echo off
setlocal EnableExtensions
title winpowershell-auto - Verify D: (CMD Edition)

rem ============================================================================
rem  Read-only verification of the D:\ "Replace all child object permission
rem  entries with inheritable permission entries from this object" state.
rem  Created by NOOBGLITCH (JIDNYESH PATIL)
rem  https://github.com/NOOBGLITCH
rem ============================================================================

set "DRIVE=%~1"
if "%DRIVE%"=="" set "DRIVE=D"

echo.
echo Checking %DRIVE%:\ inheritance state...
if not exist "%DRIVE%:\" (
  echo RESULT: SKIPPED - drive %DRIVE%: does not exist.
  pause >nul
  exit /b 0
)

icacls "%DRIVE%:\" | find /i "Everyone" >nul
if errorlevel 1 (
  echo RESULT: NOT APPLIED - no inheritable Everyone ACE on %DRIVE%:\ root.
) else (
  echo RESULT: root has Everyone ACE ^(inheritance check requires manual inspection in Explorer^).
)
echo.
echo For a full check, open Explorer -^> %DRIVE%: Properties -^> Security -^> Advanced.
echo Press any key to close.
pause >nul
endlocal
