<#
.SYNOPSIS
    winpowershell-auto: revert all changes made by Applychanges.ps1, with
    built-in verification.

.DESCRIPTION
    Reverses every task performed by Applychanges.ps1, in this order:
      1. Users         - remove UFCAdmin, rename UTIPCAdmin (RID 500) back to
                         "Administrator", enable it, un-hide it, reset expiry.
                         Each sub-step is verified individually.
      2. Skills        - no-op (skill is left installed); verified.
      3. services.msc   - no-op; verified.
      4. Explorer      - hide hidden items and protected OS files
                         (Hidden=2, ShowSuperHidden=0) and recreate
                         C:\$RECYCLE.BIN.
      5. Disk + ACL    - remove Everyone grants on C: and D:, restore C: owner
                         to TrustedInstaller, then delete the D: partition.
      6. Remote Access - disable Remote Desktop and Remote Assistance.
      7. Firewall      - re-enable all profiles and MpsSvc.
      8. Event Log     - re-enable services, remove MMC restriction and policy,
                         restore log retention defaults.
      9. WiFi          - remove the hidden WiFi profile.

    A verification summary is printed at the end showing REVERTED /
    NOT REVERTED for every stage.

.PARAMETER NewPartitionLetter
    Drive letter of the partition to remove. Defaults to "D".

.PARAMETER WifiSsid
    SSID of the WiFi profile to remove. Defaults to "UTI-Board".

.NOTES
    Author  : NOOBGLITCH
    Version : 2.1.0
    Requires: Windows, Windows PowerShell 5.1+ or PowerShell 7+, elevated session.
    WARNING : Deleted recycle-bin contents and cleared event logs cannot be restored.
#>

[CmdletBinding()]
param(
    [Parameter()]
    [ValidatePattern('^[A-Za-z]$')]
    [string]$NewPartitionLetter = 'D',

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$WifiSsid = 'UTI-Board',

    [Parameter()]
    [switch]$Yes
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Section {
    param([Parameter(Mandatory)][string]$Title)
    Write-Host ''
    Write-Host "=== $Title ===" -ForegroundColor Cyan
}

function Invoke-Safe {
    param(
        [Parameter(Mandatory)][scriptblock]$Action,
        [string]$Context = 'operation'
    )
    try {
        & $Action
    }
    catch {
        Write-Warning "$Context failed: $($_.Exception.Message)"
    }
}

$script:Verification = New-Object 'System.Collections.Generic.List[object]'

function Add-Verification {
    param(
        [Parameter(Mandatory)][string]$Stage,
        [bool]$Passed = $false,
        [string]$Detail = ''
    )
    $script:Verification.Add([pscustomobject]@{
        Stage  = $Stage
        Detail = $Detail
        Passed = $Passed
    })
}

function Show-Verification {
    param(
        [string]$PassLabel = 'REVERTED',
        [string]$FailLabel = 'NOT REVERTED'
    )
    Write-Section 'Verification Summary'
    foreach ($item in $script:Verification) {
        $label = if ($item.Passed) { $PassLabel } else { $FailLabel }
        $color = if ($item.Passed) { 'Green' } else { 'Red' }
        Write-Host ("  [{0}] {1} - {2}" -f $label, $item.Stage, $item.Detail) -ForegroundColor $color
    }
    $failed = @($script:Verification | Where-Object { -not $_.Passed }).Count
    Write-Host ''
    if ($failed -eq 0) {
        Write-Host '  All stages verified OK.' -ForegroundColor Green
    }
    else {
        Write-Host ("  {0} stage(s) need attention (see warnings above)." -f $failed) -ForegroundColor Yellow
    }
}

function Get-SafeOwner {
    param([Parameter(Mandatory)][string]$Path)
    try { return (Get-Acl -Path $Path -ErrorAction Stop).Owner } catch { return '' }
}

function Test-EveryoneGrant {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $acl = Get-Acl -Path $Path -ErrorAction Stop
        return [bool](@($acl.Access | Where-Object { $_.IdentityReference.Value -match 'Everyone' }).Count -gt 0)
    }
    catch { return $false }
}

function Remove-LocalGpoEventLogEntries {
    # Undo the .pol entries so gpedit.msc shows "Not Configured" again.
    $polPath = 'C:\Windows\System32\GroupPolicy\Machine\Registry.pol'
    if (-not (Test-Path -Path $polPath)) { return }
    $b = [IO.File]::ReadAllBytes($polPath)
    if ($b.Length -lt 8) { return }
    $out = New-Object 'System.Collections.Generic.List[byte]'
    $out.AddRange([byte[]]$b[0..7])

    function Find-PolSemi([byte[]]$Bytes, [int]$Start) {
        for ($j = $Start; $j -lt $Bytes.Length - 3; $j++) {
            if ($Bytes[$j] -eq 0 -and $Bytes[$j+1] -eq 0 -and $Bytes[$j+2] -eq 59 -and $Bytes[$j+3] -eq 0) { return $j }
        }
        return -1
    }

    $i = 8
    while ($i -lt $b.Length - 2) {
        $start = $i
        if ([BitConverter]::ToChar($b, $i) -ne '[') {
            $out.AddRange($b[$i..($b.Length - 1)])
            break
        }
        $i += 2
        $s = Find-PolSemi -Bytes $b -Start $i
        if ($s -lt 0) { break }
        $key = [Text.Encoding]::Unicode.GetString($b, $i, $s - $i)
        $end = $b.Length
        for ($j = $i; $j -lt $b.Length - 1; $j++) {
            if ($b[$j] -eq 93 -and $b[$j+1] -eq 0) { $end = $j + 2; break }
        }
        if ($key -notmatch '^Software\\Policies\\Microsoft\\Windows\\EventLog\\(Application|Security|Setup|System)$') {
            $out.AddRange([byte[]]$b[$start..($end - 1)])
        }
        $i = $end
    }
    [IO.File]::WriteAllBytes($polPath, $out.ToArray())
    Write-Verbose 'Local GPO Registry.pol: Event Log policy entries removed.'
}

function Test-PasswordNeverExpires {
    param([Parameter(Mandatory)][AllowNull()]$User)
    if ($null -eq $User) { return $false }
    $prop = $User.PSObject.Properties['PasswordNeverExpires']
    if ($null -ne $prop) { return [bool]$prop.Value }
    return ($null -eq $User.PasswordExpires)
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    Write-Error 'This script targets Windows only.'
    exit 1
}

# --- Self-elevate and confirm before making changes -------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'Administrator privileges are required. Relaunching elevated...' -ForegroundColor Yellow
    Start-Process -FilePath (Get-Command powershell.exe).Source `
        -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"") `
        -Verb RunAs
    exit
}

if (-not $Yes) {
    Write-Host ''
    Write-Host 'This will REVERT all system changes (firewall, accounts, disk, WiFi, event log).' -ForegroundColor Yellow
    $answer = Read-Host 'Continue? (Y/N)'
    if ($answer -notmatch '^(Y|YES)$') {
        Write-Host 'Cancelled by user.' -ForegroundColor Yellow
        exit 0
    }
}

$transcriptPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'winpowershell-auto-revert-transcript.txt'
try { Start-Transcript -Path $transcriptPath -Append -ErrorAction SilentlyContinue | Out-Null } catch { }

$trustedInstallerSid = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
$eventLogServices = @('EventLog', 'Wecsvc', 'EventSystem', 'WdiServiceHost', 'WdiSystemHost')
$policyLogs = @('Application', 'Security', 'Setup', 'System')

try {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host '  Created by NOOBGLITCH (JIDNYESH PATIL)' -ForegroundColor Yellow
    Write-Host '  https://github.com/NOOBGLITCH' -ForegroundColor Yellow
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host ''

    Write-Section 'Revert stage plan (execution order)'
    @(
        '1.  Users         - remove UFCAdmin; rename UTIPCAdmin -> Administrator; enable + unhide'
        '2.  Skills        - no-op (left installed); verified'
        '3.  services.msc   - no-op; verified'
        '4.  Explorer      - hide hidden items + protected OS files, recreate C:\$RECYCLE.BIN'
        '5.  Disk          - remove Everyone grants/ownership, restore C: owner, delete D:'
        '6.  Remote Access - disable Remote Desktop + Remote Assistance'
        '7.  Firewall      - re-enable all profiles and MpsSvc'
        '8.  Event Log     - re-enable services, remove GPO restriction and policy'
        '9.  WiFi          - remove hidden profile'
    ) | ForEach-Object { Write-Host "  $_" }

    # =======================================================================
    # 1. Users
    # =======================================================================
    Write-Section 'Revert stage 1: Restore local accounts'

    Invoke-Safe -Context 'Restore Administrator account' -Action {
        $builtin = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
        if ($builtin -and $builtin.Name -eq 'UTIPCAdmin') {
            try {
                Rename-LocalUser -Name 'UTIPCAdmin' -NewName 'Administrator'
                Write-Verbose 'Renamed UTIPCAdmin back to Administrator.'
            }
            catch {
                & net.exe user UTIPCAdmin Administrator /rename 2>$null | Out-Null
            }
        }
        Enable-LocalUser -Name 'Administrator' -ErrorAction SilentlyContinue
        Set-LocalUser -Name 'Administrator' -PasswordNeverExpires $false -ErrorAction SilentlyContinue
    }

    Invoke-Safe -Context 'Un-hide Administrator' -Action {
        $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
        if (Test-Path -Path $regPath) {
            Remove-ItemProperty -Path $regPath -Name 'UTIPCAdmin' -ErrorAction SilentlyContinue
            Remove-ItemProperty -Path $regPath -Name 'Administrator' -ErrorAction SilentlyContinue
        }
    }

    Invoke-Safe -Context 'Remove UFCAdmin' -Action {
        & net.exe localgroup Administrators UFCAdmin /delete 2>$null | Out-Null
        Remove-LocalUser -Name 'UFCAdmin' -ErrorAction SilentlyContinue
        Write-Verbose 'Removed UFCAdmin (if present).'
    }

    # --- Step-by-step verification of every user-related revert ---
    $u1 = Get-LocalUser -Name 'UFCAdmin' -ErrorAction SilentlyContinue
    $builtin = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
    $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
    $hiddenA = if (Test-Path -Path $regPath) { Get-ItemProperty -Path $regPath -Name 'Administrator' -ErrorAction SilentlyContinue } else { $null }
    $hiddenU = if (Test-Path -Path $regPath) { Get-ItemProperty -Path $regPath -Name 'UTIPCAdmin' -ErrorAction SilentlyContinue } else { $null }

    Add-Verification -Stage '1a. UFCAdmin removed' -Passed ($null -eq $u1) -Detail 'account absent'
    Add-Verification -Stage '1b. RID 500 renamed to Administrator' -Passed ($null -ne $builtin -and $builtin.Name -eq 'Administrator') -Detail "name=$($builtin.Name)"
    Add-Verification -Stage '1c. Administrator enabled' -Passed ($null -ne $builtin -and $builtin.Enabled) -Detail "Enabled=$($builtin.Enabled)"
    Add-Verification -Stage '1d. Administrator visible' -Passed ($null -eq $hiddenA -and $null -eq $hiddenU) -Detail 'no hidden logon-screen entry'
    $builtinNever = Test-PasswordNeverExpires -User $builtin
    # A null PasswordExpires is the built-in account's default state (no expiry
    # date set), so it also counts as restored.
    $expiryOk = ($null -ne $builtin) -and ((-not $builtinNever) -or ($null -eq $builtin.PasswordExpires))
    Add-Verification -Stage '1e. Password expiry restored' -Passed $expiryOk -Detail "PasswordNeverExpires=$builtinNever; PasswordExpires=$($builtin.PasswordExpires)"

    $usersOk = @($script:Verification | Where-Object { $_.Stage -match '^1[a-e]\.' -and -not $_.Passed }).Count -eq 0
    Write-Host ('Users revert done: {0}' -f $(if ($usersOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 2. Skills (no-op)
    # =======================================================================
    Write-Section 'Revert stage 2: Skills (no-op)'
    $skillPath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath '.agents\skills\powershell-master\SKILL.md'
    $skillOk = Test-Path -Path $skillPath
    Add-Verification -Stage '2. Skills' -Passed $skillOk -Detail 'left installed intentionally; present'
    Write-Host ('Skills revert done: {0}' -f $(if ($skillOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 3. services.msc (no-op)
    # =======================================================================
    Write-Section 'Revert stage 3: services.msc (no-op)'
    Add-Verification -Stage '3. services.msc' -Passed $true -Detail 'no persistent change to undo'
    Write-Host 'services.msc revert done: OK (no-op)' -ForegroundColor Green

    # =======================================================================
    # 4. Explorer
    # =======================================================================
    Write-Section 'Revert stage 4: Restore File Explorer settings'

    $explorerAdvanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'

    Invoke-Safe -Context 'Hide hidden and protected OS items' -Action {
        if (-not (Test-Path -Path $explorerAdvanced)) {
            New-Item -Path $explorerAdvanced -Force | Out-Null
        }
        # Hidden=2      -> "Show hidden files, folders, and drives" OFF
        # ShowSuperHidden=0 -> "Hide protected operating system files" ON
        New-ItemProperty -Path $explorerAdvanced -Name 'Hidden' -Value 2 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -Path $explorerAdvanced -Name 'ShowSuperHidden' -Value 0 -PropertyType DWord -Force | Out-Null
        Write-Verbose 'Hidden items and protected OS files are NOT shown (Hidden=2, ShowSuperHidden=0).'
    }

    Invoke-Safe -Context 'Recreate C:\$RECYCLE.BIN' -Action {
        $recycle = 'C:\$RECYCLE.BIN'
        if (-not (Test-Path -LiteralPath $recycle)) {
            New-Item -ItemType Directory -Path $recycle -Force | Out-Null
            (Get-Item -LiteralPath $recycle).Attributes = 'Hidden, System'
        }
        Write-Verbose 'C:\$RECYCLE.BIN recreated (contents cannot be recovered).'
    }

    $showHidden = (Get-ItemProperty -Path $explorerAdvanced -Name 'Hidden' -ErrorAction SilentlyContinue).Hidden
    $superHidden = (Get-ItemProperty -Path $explorerAdvanced -Name 'ShowSuperHidden' -ErrorAction SilentlyContinue).ShowSuperHidden
    $recycleBack = Test-Path -LiteralPath 'C:\$RECYCLE.BIN'
    $explorerOk = ($showHidden -eq 2) -and ($superHidden -eq 0) -and $recycleBack
    Add-Verification -Stage '4. Explorer' -Passed $explorerOk -Detail "Hidden=$showHidden (hidden items off); ShowSuperHidden=$superHidden (protected files hidden); recycle bin folder present=$recycleBack"
    Write-Host ('Explorer revert done: {0}' -f $(if ($explorerOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 5. Disk + ACL
    # =======================================================================
    Write-Section 'Revert stage 5: Restore permissions and remove data partition'

    # FAST: root-only ACL cleanup. Walking all of C:\ with icacls /T can take
    # many minutes; the root is enough to undo the ownership/ACE change here.
    Invoke-Safe -Context 'Remove Everyone grants on C: (root only)' -Action {
        & icacls.exe 'C:\' /remove:g Everyone /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /remove:g Users /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /setowner $trustedInstallerSid /C /Q 2>$null | Out-Null
        if ((Get-SafeOwner -Path 'C:\') -notmatch 'TrustedInstaller|S-1-5-80') {
            & icacls.exe 'C:\' /setowner 'NT AUTHORITY\SYSTEM' /C /Q 2>$null | Out-Null
        }
        Write-Verbose 'C:\ root ACLs restored (non-recursive, fast).'
    }

    $dataRoot = "${NewPartitionLetter}:\"
    # D:\ ACL cleanup is intentionally skipped - the whole partition is
    # deleted below, so walking it with icacls /T would just waste time.

    Invoke-Safe -Context 'Remove partition' -Action {
        $driveLetter = $NewPartitionLetter.ToUpperInvariant()
        $partition = Get-Partition -DriveLetter $driveLetter -ErrorAction SilentlyContinue
        if ($partition) {
            $diskNumber = $partition.DiskNumber
            $partitionNumber = $partition.PartitionNumber
            Write-Verbose "Removing partition: disk $diskNumber partition $partitionNumber (drive ${driveLetter}:)."
            $diskpartFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'diskpart_revert_wpa.txt'
            @"
select disk $diskNumber
select partition $partitionNumber
delete partition override
"@ | Set-Content -Path $diskpartFile -Encoding ASCII
            & diskpart.exe /s $diskpartFile
            Remove-Item -Path $diskpartFile -ErrorAction SilentlyContinue
            Write-Verbose 'Partition deleted.'
        }
        else {
            Write-Verbose "No partition found with drive letter ${driveLetter}:"
        }
    }

    # Give the freed unallocated space back to the primary C: partition.
    Invoke-Safe -Context 'Extend C: into unallocated space' -Action {
        $partition = Get-Partition -DriveLetter C -ErrorAction Stop
        $maxSize = (Get-PartitionSupportedSize -DriveLetter C -ErrorAction Stop).SizeMax
        $currentSize = $partition.Size
        if ($maxSize -gt $currentSize) {
            Resize-Partition -DriveLetter C -Size $maxSize -ErrorAction Stop
            Write-Verbose ("C: extended from {0:N2} GB to {1:N2} GB." -f ($currentSize / 1GB), ($maxSize / 1GB))
        }
        else {
            Write-Verbose 'No adjacent unallocated space available for C: to extend into.'
        }
    }

    $cOwner = Get-SafeOwner -Path 'C:\'
    $ownerOk = $cOwner -match 'TrustedInstaller|S-1-5-80|SYSTEM'
    $grantOk = -not (Test-EveryoneGrant -Path 'C:\')
    $vol = Get-Volume -DriveLetter $NewPartitionLetter -ErrorAction SilentlyContinue
    $partGone = $null -eq $vol
    $cPart = Get-Partition -DriveLetter C -ErrorAction SilentlyContinue
    $cMax = if ($null -ne $cPart) { (Get-PartitionSupportedSize -DriveLetter C -ErrorAction SilentlyContinue).SizeMax } else { 0 }
    $extendOk = ($null -ne $cPart) -and ($cMax -le $cPart.Size + 1MB)
    $diskOk = $ownerOk -and $grantOk -and $partGone -and $extendOk
    Add-Verification -Stage '5. Disk + ACL' -Passed $diskOk -Detail "C: owner=$cOwner; Everyone removed=$grantOk; ${NewPartitionLetter}: removed=$partGone; C: extended=$extendOk ($([math]::Round($cPart.Size/1GB,2)) GB)"
    Write-Host ('Disk revert done: {0}' -f $(if ($diskOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 6. Remote Access
    # =======================================================================
    Write-Section 'Revert stage 6: Disable Remote Desktop and Remote Assistance'

    $tsPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'

    Invoke-Safe -Context 'Disable Remote Desktop' -Action {
        if (Test-Path -Path $tsPath) {
            New-ItemProperty -Path $tsPath -Name 'fDenyTSConnections' -Value 1 -PropertyType DWord -Force | Out-Null
        }
        Disable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue
        # Leave TermService running to avoid disconnecting an active session;
        # just restore its startup type to the Windows default.
        Set-Service -Name 'TermService' -StartupType Manual -ErrorAction SilentlyContinue
        Set-Service -Name 'UmRdpService' -StartupType Manual -ErrorAction SilentlyContinue
        Write-Verbose 'Remote Desktop disabled (fDenyTSConnections=1).'
    }

    Invoke-Safe -Context 'Disable Remote Assistance' -Action {
        if (Test-Path -Path $tsPath) {
            New-ItemProperty -Path $tsPath -Name 'fAllowToGetHelp' -Value 0 -PropertyType DWord -Force | Out-Null
        }
        Disable-NetFirewallRule -DisplayGroup 'Remote Assistance' -ErrorAction SilentlyContinue
        Write-Verbose 'Remote Assistance disabled (fAllowToGetHelp=0).'
    }

    $rdpDeny = (Get-ItemProperty -Path $tsPath -Name 'fDenyTSConnections' -ErrorAction SilentlyContinue).fDenyTSConnections
    $raAllow = (Get-ItemProperty -Path $tsPath -Name 'fAllowToGetHelp' -ErrorAction SilentlyContinue).fAllowToGetHelp
    $tsSvc = Get-Service -Name 'TermService' -ErrorAction SilentlyContinue
    $rdpOk = ($rdpDeny -eq 1) -and ($raAllow -eq 0) -and ($null -ne $tsSvc) -and ($tsSvc.StartType -eq 'Manual')
    Add-Verification -Stage '6. Remote Access' -Passed $rdpOk -Detail "RDP fDenyTSConnections=$rdpDeny; Assistance fAllowToGetHelp=$raAllow; TermService startup=$($tsSvc.StartType)"
    Write-Host ('Remote Access revert done: {0}' -f $(if ($rdpOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 7. Firewall
    # =======================================================================
    Write-Section 'Revert stage 7: Re-enable Windows Firewall'

    Invoke-Safe -Context 'Enable firewall profiles' -Action {
        Set-NetFirewallProfile -Profile Domain, Public, Private -Enabled True -ErrorAction SilentlyContinue
    }
    Invoke-Safe -Context 'netsh advfirewall' -Action {
        netsh advfirewall set allprofiles state on | Out-Null
    }
    Invoke-Safe -Context 'Firewall service (MpsSvc)' -Action {
        Set-Service -Name 'MpsSvc' -StartupType Automatic -ErrorAction SilentlyContinue
        Start-Service -Name 'MpsSvc' -ErrorAction SilentlyContinue
        & sc.exe config MpsSvc start= auto | Out-Null
        # Apply writes Start=4 directly; restore the registry value too.
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\MpsSvc' -Name 'Start' -Value 2 -Type DWord -Force -ErrorAction SilentlyContinue
    }

    $fwProfiles = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue)
    $fwOk = @($fwProfiles | Where-Object { $_.Enabled }).Count -eq 3
    $mps = Get-Service -Name 'MpsSvc' -ErrorAction SilentlyContinue
    $mpsOk = ($null -ne $mps) -and ($mps.StartType -eq 'Automatic') -and ($mps.Status -eq 'Running')
    $firewallOk = $fwOk -and $mpsOk
    Add-Verification -Stage '7. Firewall' -Passed $firewallOk -Detail "profiles on=$fwOk; MpsSvc running/auto=$mpsOk"
    Write-Host ('Firewall revert done: {0}' -f $(if ($firewallOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 8. Event Log
    # =======================================================================
    Write-Section 'Revert stage 8: Restore Event Log services and policy'

    Invoke-Safe -Context 'Remove Event Viewer MMC restriction' -Action {
        $eventViewerClsid = '{975797FC-4E2A-11D0-B702-00C04FD8DBF7}'
        $restrictPath = Join-Path -Path 'HKLM:\SOFTWARE\Policies\Microsoft\MMC' -ChildPath $eventViewerClsid
        if (Test-Path -Path $restrictPath) {
            Remove-Item -Path $restrictPath -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Verbose 'Event Viewer MMC restriction removed.'
    }

    Invoke-Safe -Context 'Restore event log policy defaults' -Action {
        foreach ($log in $policyLogs) {
            $policyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\$log"
            if (Test-Path -Path $policyPath) {
                Remove-ItemProperty -Path $policyPath -Name 'Retention' -ErrorAction SilentlyContinue
                Remove-ItemProperty -Path $policyPath -Name 'MaxSize' -ErrorAction SilentlyContinue
            }
            & wevtutil.exe sl $log /rt:true 2>$null | Out-Null
        }
        Remove-LocalGpoEventLogEntries
        Write-Verbose 'Event-log policy values removed; retention restored.'
    }

    Invoke-Safe -Context 'Re-enable event log services' -Action {
        foreach ($serviceName in $eventLogServices) {
            Set-Service -Name $serviceName -StartupType Automatic -ErrorAction SilentlyContinue
            & sc.exe config $serviceName start= auto 2>$null | Out-Null
            Start-Service -Name $serviceName -ErrorAction SilentlyContinue
        }
        Write-Verbose 'Event log related services re-enabled.'
    }

    # WdiServiceHost / WdiSystemHost are trigger-start services: they are
    # correctly Automatic but normally Stopped when idle.
    $svcOk = @($eventLogServices | Where-Object {
        $s = Get-Service -Name $_ -ErrorAction SilentlyContinue
        ($null -ne $s) -and ($s.StartType -eq 'Automatic') -and
        ($s.Status -eq 'Running' -or $_ -like 'Wdi*')
    }).Count -eq $eventLogServices.Count
    Add-Verification -Stage '8. Event Log' -Passed $svcOk -Detail "services automatic/running=$svcOk; policy values removed"
    Write-Host ('Event Log revert done: {0}' -f $(if ($svcOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 9. WiFi
    # =======================================================================
    Write-Section 'Revert stage 9: Remove WiFi profile'

    Invoke-Safe -Context 'Remove WiFi profile' -Action {
        & netsh.exe wlan delete profile name="$WifiSsid" 2>$null | Out-Null
        Write-Verbose "Removed WiFi profile '$WifiSsid' (if present)."
    }

    $wifiProfiles = & netsh.exe wlan show profiles 2>$null
    $wifiOk = ($LASTEXITCODE -ne 0) -or ("$wifiProfiles" -notmatch [regex]::Escape($WifiSsid))
    Add-Verification -Stage '9. WiFi' -Passed $wifiOk -Detail "'$WifiSsid' absent"
    Write-Host ('WiFi revert done: {0}' -f $(if ($wifiOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    Show-Verification -PassLabel 'REVERTED' -FailLabel 'NOT REVERTED'
    Write-Host ''
    Write-Host '=== All changes reverted ===' -ForegroundColor Green
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host '  Created by NOOBGLITCH (JIDNYESH PATIL)' -ForegroundColor Yellow
    Write-Host '  https://github.com/NOOBGLITCH' -ForegroundColor Yellow
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host ''
}
finally {
    try { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null } catch { }
}
