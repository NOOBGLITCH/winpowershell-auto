<#
.SYNOPSIS
    Read-only dry run of winpowershell-auto.

.DESCRIPTION
    Walks the exact 9-stage flow of applychanges.ps1, prints what each stage
    would do, and inspects the CURRENT system state. It makes NO changes and
    does not call applychanges.ps1 or revertallchanges.ps1.

    Compatible with Windows PowerShell 5.1+ and PowerShell 7+.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'SilentlyContinue'

function Write-Section {
    param([Parameter(Mandatory)][string]$Title)
    Write-Host ''
    Write-Host "=== $Title ===" -ForegroundColor Cyan
}

$rows = [System.Collections.Generic.List[object]]::new()

function Report {
    param(
        [Parameter(Mandatory)][string]$Stage,
        [Parameter(Mandatory)][string]$Planned,
        [Parameter(Mandatory)][string]$Current,
        [ValidateSet('WOULD CHANGE', 'ALREADY SET', 'INFO', 'CANNOT CHECK')]
        [string]$Status = 'INFO'
    )
    $rows.Add([pscustomobject]@{
        Stage = $Stage
        Planned = $Planned
        Current = $Current
        Status = $Status
    })
    $color = switch ($Status) {
        'WOULD CHANGE' { 'Yellow' }
        'ALREADY SET'  { 'Green' }
        'CANNOT CHECK' { 'Red' }
        default        { 'Gray' }
    }
    Write-Host ("  [{0}] {1}" -f $Status, $Stage) -ForegroundColor $color
    Write-Host ("         plan : {0}" -f $Planned) -ForegroundColor DarkGray
    Write-Host ("         now  : {0}" -f $Current) -ForegroundColor DarkGray
}

function Get-SafeOwner {
    param([Parameter(Mandatory)][string]$Path)
    try { return (Get-Acl -Path $Path -ErrorAction Stop).Owner } catch { return '<unreadable>' }
}

function Test-EveryoneFullControl {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $acl = Get-Acl -Path $Path -ErrorAction Stop
        return [bool](@($acl.Access | Where-Object {
            $_.IdentityReference.Value -match 'Everyone' -and
            $_.FileSystemRights -match 'FullControl'
        }).Count -gt 0)
    }
    catch { return $false }
}

$adminPassword = 'Pass@!23'
$newDrive = 'D'
$wifiSsid = 'UTI-Board'
$tsPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
$explorerAdvanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$eventLogServices = @('EventLog', 'Wecsvc', 'EventSystem', 'WdiServiceHost', 'WdiSystemHost')
$policyLogs = @('Application', 'Security', 'Setup', 'System')

Write-Section 'DRY RUN - no changes will be made'
Write-Host 'Simulating applychanges.ps1 flow (9 stages, in execution order).'
Write-Host ("Admin password value in script: {0} (not tested in dry run)" -f $adminPassword)

# ---------------------------------------------------------------------------
Write-Section 'Stage 1: WiFi (hidden WPA2-PSK profile)'
$profiles = & netsh.exe wlan show profiles 2>$null
if ($LASTEXITCODE -eq 0 -and "$profiles" -match [regex]::Escape($wifiSsid)) {
    Report -Stage '1. WiFi' -Planned "Add hidden profile '$wifiSsid' (always, no hardware check)" -Current "Profile '$wifiSsid' already exists" -Status 'ALREADY SET'
}
elseif ($LASTEXITCODE -ne 0) {
    Report -Stage '1. WiFi' -Planned "Add hidden profile '$wifiSsid' (always, no hardware check)" -Current "Profile not listed; no WLAN interface - add is still attempted (may fail)" -Status 'WOULD CHANGE'
}
else {
    Report -Stage '1. WiFi' -Planned "Add hidden profile '$wifiSsid' (always, no hardware check)" -Current "Profile '$wifiSsid' not present" -Status 'WOULD CHANGE'
}

# ---------------------------------------------------------------------------
Write-Section 'Stage 2: Event Log'
$svcState = @($eventLogServices | ForEach-Object {
    $s = Get-Service -Name $_ -ErrorAction SilentlyContinue
    if ($null -eq $s) { "$_=absent" } else { "$_=$($s.Status)/$($s.StartType)" }
}) -join '; '
$policyState = @($policyLogs | ForEach-Object {
    $p = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\$_"
    $v = if (Test-Path $p) { (Get-ItemProperty -Path $p -ErrorAction SilentlyContinue).Retention } else { $null }
    "$_=$(if ($null -eq $v) {'off'} else {"Retention=$v"})"
}) -join '; '
$logTarget = @($eventLogServices | Where-Object {
    $s = Get-Service -Name $_ -ErrorAction SilentlyContinue
    ($null -eq $s) -or ($s.Status -eq 'Stopped' -and $s.StartType -eq 'Disabled')
}).Count
if ($logTarget -eq $eventLogServices.Count) {
    Report -Stage '2. Event Log' -Planned 'Disable policy, services, clear all logs' -Current "already disabled: $svcState" -Status 'ALREADY SET'
}
else {
    Report -Stage '2. Event Log' -Planned 'Disable policy, services, clear all logs' -Current "$svcState | policy: $policyState" -Status 'WOULD CHANGE'
}

# ---------------------------------------------------------------------------
Write-Section 'Stage 3: Firewall'
$fwProfiles = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue)
$fwState = @($fwProfiles | ForEach-Object { "$($_.Name)=$($_.Enabled)" }) -join '; '
$mps = Get-Service -Name 'MpsSvc' -ErrorAction SilentlyContinue
$mpsState = if ($null -eq $mps) { 'absent' } else { "$($mps.Status)/$($mps.StartType)" }
$allOff = @($fwProfiles | Where-Object { -not $_.Enabled }).Count -eq 3
if ($allOff -and ($null -eq $mps -or $mps.StartType -eq 'Disabled')) {
    Report -Stage '3. Firewall' -Planned 'Disable all profiles + MpsSvc' -Current "already off: $fwState; MpsSvc=$mpsState" -Status 'ALREADY SET'
}
else {
    Report -Stage '3. Firewall' -Planned 'Disable all profiles + MpsSvc' -Current "$fwState; MpsSvc=$mpsState" -Status 'WOULD CHANGE'
}

# ---------------------------------------------------------------------------
Write-Section 'Stage 4: Remote Access'
$rdpDeny = (Get-ItemProperty -Path $tsPath -Name 'fDenyTSConnections' -ErrorAction SilentlyContinue).fDenyTSConnections
$raAllow = (Get-ItemProperty -Path $tsPath -Name 'fAllowToGetHelp' -ErrorAction SilentlyContinue).fAllowToGetHelp
$term = Get-Service -Name 'TermService' -ErrorAction SilentlyContinue
$umrdp = Get-Service -Name 'UmRdpService' -ErrorAction SilentlyContinue
$rdpDesc = "fDenyTSConnections=$rdpDeny; fAllowToGetHelp=$raAllow; TermService=$($term.Status)/$($term.StartType); UmRdpService=$($umrdp.Status)/$($umrdp.StartType)"
if ($rdpDeny -eq 0 -and $raAllow -eq 1 -and $term.Status -eq 'Running') {
    Report -Stage '4. Remote Access' -Planned 'Enable Remote Desktop + Remote Assistance' -Current "already enabled: $rdpDesc" -Status 'ALREADY SET'
}
else {
    Report -Stage '4. Remote Access' -Planned 'Enable Remote Desktop + Remote Assistance' -Current $rdpDesc -Status 'WOULD CHANGE'
}

# ---------------------------------------------------------------------------
Write-Section 'Stage 5: Disk + ACL'
$cVol = Get-Volume -DriveLetter C -ErrorAction SilentlyContinue
$dVol = Get-Volume -DriveLetter $newDrive -ErrorAction SilentlyContinue
if ($null -eq $cVol) {
    Report -Stage '5. Disk' -Planned 'Shrink C: by free/2, format NTFS D:' -Current 'C: volume not found' -Status 'CANNOT CHECK'
}
else {
    $shrinkMb = [math]::Floor($cVol.SizeRemaining / 2 / 1MB)
    $desc = ("C: total {0:N2} GB, free {1:N2} GB -> shrink {2:N2} GB ({3} MB); D: {4}; C: owner={5}; {6}: owner={7}; Everyone FullControl C={8} D={9}" -f
        ($cVol.Size/1GB), ($cVol.SizeRemaining/1GB), ($shrinkMb/1024), $shrinkMb,
        $(if ($null -eq $dVol) {'absent'} else { "$($dVol.FileSystem) $($dVol.DriveLetter):" }),
        (Get-SafeOwner 'C:\'), $newDrive,
        $(if ($dVol) { Get-SafeOwner "${newDrive}:\" } else {'n/a'}),
        (Test-EveryoneFullControl 'C:\'), $(if ($dVol) { Test-EveryoneFullControl "${newDrive}:\" } else {'n/a'}))
    if ($null -ne $dVol -and $shrinkMb -le 0) {
        Report -Stage '5. Disk' -Planned 'Shrink C: by free/2, format NTFS D:' -Current $desc -Status 'CANNOT CHECK'
    }
    elseif ($null -ne $dVol) {
        Report -Stage '5. Disk' -Planned 'Shrink C: by free/2, format NTFS D:' -Current $desc -Status 'ALREADY SET'
    }
    else {
        Report -Stage '5. Disk' -Planned 'Shrink C: by free/2, format NTFS D:' -Current $desc -Status 'WOULD CHANGE'
    }
}

# ---------------------------------------------------------------------------
Write-Section 'Stage 6: Explorer'
$showSuper = (Get-ItemProperty -Path $explorerAdvanced -Name 'ShowSuperHidden' -ErrorAction SilentlyContinue).ShowSuperHidden
$recycleExists = Test-Path -LiteralPath 'C:\$RECYCLE.BIN'
$expDesc = "ShowSuperHidden=$showSuper; C:\`$RECYCLE.BIN exists=$recycleExists"
if ($showSuper -eq 0 -and -not $recycleExists) {
    Report -Stage '6. Explorer' -Planned 'Hide protected OS files, delete C:\$RECYCLE.BIN' -Current "already set: $expDesc" -Status 'ALREADY SET'
}
else {
    Report -Stage '6. Explorer' -Planned 'Hide protected OS files, delete C:\$RECYCLE.BIN' -Current $expDesc -Status 'WOULD CHANGE'
}

# ---------------------------------------------------------------------------
Write-Section 'Stage 7: services.msc'
$svcmgr = Get-Process -Name 'mmc' -ErrorAction SilentlyContinue
Report -Stage '7. services.msc' -Planned 'Open Services console' -Current ("mmc.exe processes: {0}" -f @($svcmgr).Count) -Status 'INFO'

# ---------------------------------------------------------------------------
Write-Section 'Stage 8: Skills'
$skillFile = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath '.agents\skills\powershell-master\SKILL.md'
if (Test-Path -Path $skillFile) {
    Report -Stage '8. Skills' -Planned 'Verify ONLY (no install) powershell-master' -Current "$skillFile present" -Status 'ALREADY SET'
}
else {
    Report -Stage '8. Skills' -Planned 'Verify ONLY (no install) powershell-master' -Current "$skillFile missing" -Status 'CANNOT CHECK'
}

# ---------------------------------------------------------------------------
Write-Section 'Stage 9: Users (last)'
$u1 = Get-LocalUser -Name 'UFCAdmin' -ErrorAction SilentlyContinue
$u2 = Get-LocalUser -Name 'UTIPCAdmin' -ErrorAction SilentlyContinue
$admins = & net.exe localgroup Administrators 2>$null
$builtin = Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { $_.SID.Value -match '-500$' }
$regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
$hidden = if (Test-Path $regPath) { (Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue).UTIPCAdmin } else { $null }
$userDesc = "UFCAdmin=$($u1.Name)/enabled=$($u1.Enabled); inAdministrators=$("$admins" -match 'UFCAdmin'); RID500 name=$($builtin.Name)/enabled=$($builtin.Enabled); hiddenEntry=$hidden"
if ($null -ne $u1 -and $u1.Enabled -and "$admins" -match 'UFCAdmin' -and $builtin.Name -eq 'UTIPCAdmin' -and $builtin.Enabled) {
    Report -Stage '9. Users' -Planned 'UFCAdmin + rename Administrator->UTIPCAdmin, enable both' -Current "already set: $userDesc" -Status 'ALREADY SET'
}
else {
    Report -Stage '9. Users' -Planned 'UFCAdmin + rename Administrator->UTIPCAdmin, enable both' -Current $userDesc -Status 'WOULD CHANGE'
}
Report -Stage '9. Password test' -Planned 'Logon test with Pass@!23 for both accounts' -Current 'skipped in dry run (would run during apply, stages 9d/9g)' -Status 'INFO'

# ---------------------------------------------------------------------------
Write-Section 'Dry-run summary'
$rows | Where-Object { $_.Status -ne 'INFO' } | Format-Table Stage, Status, Current -AutoSize -Wrap | Out-Host
$change = @($rows | Where-Object { $_.Status -eq 'WOULD CHANGE' }).Count
$already = @($rows | Where-Object { $_.Status -eq 'ALREADY SET' }).Count
$cannot = @($rows | Where-Object { $_.Status -eq 'CANNOT CHECK' }).Count
Write-Host ("  WOULD CHANGE: {0} | ALREADY SET: {1} | CANNOT CHECK: {2}" -f $change, $already, $cannot) -ForegroundColor Yellow
Write-Host ''
Write-Host '  No changes were made. No real scripts were executed.' -ForegroundColor Green
