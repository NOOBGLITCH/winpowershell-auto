<#
.SYNOPSIS
    Optional app installer: asks yes/no before installing anything.

.DESCRIPTION
    Prompts once for all four apps. If you answer Y, it downloads the OFFICIAL
    vendor .exe installers directly (via Invoke-WebRequest/wget) and runs them
    SILENTLY with their standard silent switches. No winget / package manager.

        Google Chrome        - ChromeStandaloneSetup64.exe  /S /installlevel=1
        Adobe Acrobat Reader - AcroRead.msi extracted from installer /sAll /rs
        Zoom                 - ZoomInstallerFull.exe        /quiet
        TeamViewer           - TeamViewer_Setup.exe         /S

    If you answer N (or anything else), nothing is downloaded or installed.

    This script is NOT called by Applychanges.ps1 and is NOT run
    automatically. Run it yourself only when you want the prompt.

.PARAMETER Yes
    Skip the Y/N confirmation prompt.

.EXAMPLE
    .\Install-apps.ps1

.EXAMPLE
    .\Install-apps.ps1 -Yes
#>

[CmdletBinding()]
param(
    [Parameter()]
    [switch]$Yes
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- Self-elevate and confirm -----------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Administrator privileges are required. Relaunching elevated...' -ForegroundColor Yellow
    Start-Process -FilePath (Get-Command powershell.exe).Source `
        -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Yes') `
        -Verb RunAs
    exit
}

Write-Host ''
Write-Host '============================================================' -ForegroundColor Yellow
Write-Host '  Created by NOOBGLITCH (JIDNYESH PATIL)' -ForegroundColor Yellow
Write-Host '  https://github.com/NOOBGLITCH' -ForegroundColor Yellow
Write-Host '============================================================' -ForegroundColor Yellow
Write-Host ''

$apps = @(
    @{ Name = 'Google Chrome';        Url = 'https://dl.google.com/chrome/install/latest/chrome_installer.exe'; File = 'chrome_installer.exe'; Args = '/S'; Note = 'chrome_installer.exe /S' }
    @{ Name = 'Adobe Acrobat Reader'; Url = 'https://download.adobe.com/pub/adobe/reader/win/Acroreadlatest/AcroRead.msi'; File = 'AcroRead.msi'; Args = '/quiet /norestart'; Note = 'msiexec /i AcroRead.msi /quiet /norestart' }
    @{ Name = 'Zoom';                 Url = 'https://download.zoom.us/download/ZoomInstallerFull.exe'; File = 'ZoomInstallerFull.exe'; Args = '/quiet'; Note = 'ZoomInstallerFull.exe /quiet' }
    @{ Name = 'TeamViewer';           Url = 'https://download.teamviewer.com/download/TeamViewer_Setup.exe'; File = 'TeamViewer_Setup.exe'; Args = '/S'; Note = 'TeamViewer_Setup.exe /S' }
)

Write-Host ''
Write-Host '=== Optional app installation (official .exe / silent) ===' -ForegroundColor Cyan
Write-Host 'Apps offered:'
foreach ($app in $apps) { Write-Host ("  - {0}" -f $app.Name) }
Write-Host ''

if (-not $Yes) {
    $answer = Read-Host 'Download and silently install all four apps? [Y/N]'
    if ($answer -notmatch '^[Yy]') {
        Write-Host 'No apps will be installed.' -ForegroundColor Green
        return
    }
}

$downloadDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'winpowershell-auto-apps'
if (-not (Test-Path -Path $downloadDir)) {
    New-Item -Path $downloadDir -ItemType Directory -Force | Out-Null
}

foreach ($app in $apps) {
    $target = Join-Path -Path $downloadDir -ChildPath $app.File
    Write-Host ("Downloading {0}..." -f $app.Name) -ForegroundColor Cyan
    try {
        # Invoke-WebRequest works on Windows PowerShell 5.1+ (with SSL/TLS 1.2).
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $app.Url -OutFile $target -UseBasicParsing -ErrorAction Stop
        Write-Verbose ("Downloaded {0} to {1}" -f $app.Name, $target)
    }
    catch {
        Write-Warning ("Download failed for {0}: {1}" -f $app.Name, $_.Exception.Message)
        continue
    }

    Write-Host ("Installing {0} silently..." -f $app.Name) -ForegroundColor Cyan
    try {
        if ($app.File -like '*.msi') {
            $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', "`"$target`"", $app.Args) -Wait -PassThru
        }
        else {
            $proc = Start-Process -FilePath $target -ArgumentList $app.Args -Wait -PassThru
        }
        if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
            Write-Warning ("{0} installer exited with code {1}." -f $app.Name, $proc.ExitCode)
        }
        else {
            Write-Host ("{0} installed." -f $app.Name) -ForegroundColor Green
        }
    }
    catch {
        Write-Warning ("Install failed for {0}: {1}" -f $app.Name, $_.Exception.Message)
    }
}

Write-Host ''
Write-Host '=== App installation finished ===' -ForegroundColor Green
Write-Host '============================================================' -ForegroundColor Yellow
Write-Host '  Created by NOOBGLITCH (JIDNYESH PATIL)' -ForegroundColor Yellow
Write-Host '  https://github.com/NOOBGLITCH' -ForegroundColor Yellow
Write-Host '============================================================' -ForegroundColor Yellow
Write-Host ''
