<#
.SYNOPSIS
    Optional app installer: asks yes/no before installing anything.

.DESCRIPTION
    Prompts once for all four apps. If you answer Y, it installs Google
    Chrome, Adobe Acrobat Reader, Zoom and TeamViewer with winget. If you
    answer N (or anything else), nothing is installed.

    This script is NOT called by Applychanges.ps1 and is NOT run
    automatically. Run it yourself only when you want the prompt.
#>

[CmdletBinding()]
param()

$apps = @(
    @{ Name = 'Google Chrome';       Id = 'Google.Chrome' }
    @{ Name = 'Adobe Acrobat Reader'; Id = 'Adobe.Acrobat.Reader.64-bit' }
    @{ Name = 'Zoom';                 Id = 'Zoom.Zoom' }
    @{ Name = 'TeamViewer';           Id = 'TeamViewer.TeamViewer' }
)

Write-Host ''
Write-Host '=== Optional app installation ===' -ForegroundColor Cyan
Write-Host 'Apps offered:'
foreach ($app in $apps) { Write-Host ("  - {0}" -f $app.Name) }
Write-Host ''

$answer = Read-Host 'Install all four apps? [Y/N]'
if ($answer -notmatch '^[Yy]') {
    Write-Host 'No apps will be installed.' -ForegroundColor Green
    return
}

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Write-Error 'winget is not available on PATH. Install Git/app packages manually.'
    return
}

foreach ($app in $apps) {
    Write-Host ("Installing {0}..." -f $app.Name) -ForegroundColor Cyan
    winget install --id $app.Id -e --accept-source-agreements --accept-package-agreements
    if ($LASTEXITCODE -ne 0) {
        Write-Warning ("Failed to install {0}." -f $app.Name)
    }
    else {
        Write-Host ("{0} installed." -f $app.Name) -ForegroundColor Green
    }
}

Write-Host ''
Write-Host '=== App installation finished ===' -ForegroundColor Green
