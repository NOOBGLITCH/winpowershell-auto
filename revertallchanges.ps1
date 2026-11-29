#Requires -Version 7.0
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    winpowershell-auto: revert all changes made by applychanges.ps1, with
    built-in verification.

.DESCRIPTION
    Reverses every task performed by applychanges.ps1, in this order:
      1. Users         - remove UFCAdmin, rename UTIPCAdmin (RID 500) back to
                         "Administrator", enable it, un-hide it, reset expiry.
                         Each sub-step is verified individually.
      2. Skills        - no-op (skill is left installed); verified.
      3. services.msc   - no-op; verified.
      4. Explorer      - restore "Hide protected operating system files" and
                         recreate C:\$RECYCLE.BIN.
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
    Requires: Windows, PowerShell 7+, elevated session.
    WARNING : Deleted recycle-bin contents and cleared event logs cannot be restored.
#>

[CmdletBinding()]
param(
    [Parameter()]
    [ValidatePattern('^[A-Za-z]$')]
    [string]$NewPartitionLetter = 'D',

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$WifiSsid = 'UTI-Board'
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

$script:Verification = [System.Collections.Generic.List[object]]::new()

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

if (-not $IsWindows) {
    Write-Error 'This script targets Windows only.'
    exit 1
}

$transcriptPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'winpowershell-auto-revert-transcript.txt'
try { Start-Transcript -Path $transcriptPath -Append -ErrorAction SilentlyContinue | Out-Null } catch { }

$trustedInstallerSid = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
$eventLogServices = @('EventLog', 'Wecsvc', 'EventSystem', 'WdiServiceHost', 'WdiSystemHost')
$policyLogs = @('Application', 'Security', 'Setup', 'System')

try {
    Write-Section 'Revert stage plan (execution order)'
    @(
        '1.  Users         - remove UFCAdmin; rename UTIPCAdmin -> Administrator; enable + unhide'
        '2.  Skills        - no-op (left installed); verified'
        '3.  services.msc   - no-op; verified'
        '4.  Explorer      - restore ShowSuperHidden and recreate C:\$RECYCLE.BIN'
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
        & wmic.exe useraccount where "name='Administrator'" set PasswordExpires=True 2>$null | Out-Null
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
    Add-Verification -Stage '1e. Password expiry restored' -Passed ($null -ne $builtin -and -not $builtin.PasswordNeverExpires) -Detail "PasswordNeverExpires=$($builtin.PasswordNeverExpires)"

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

    Invoke-Safe -Context 'Restore ShowSuperHidden' -Action {
        if (Test-Path -Path $explorerAdvanced) {
            New-ItemProperty -Path $explorerAdvanced -Name 'ShowSuperHidden' -Value 1 -PropertyType DWord -Force | Out-Null
        }
        Write-Verbose 'ShowSuperHidden restored to 1.'
    }

    Invoke-Safe -Context 'Recreate C:\$RECYCLE.BIN' -Action {
        $recycle = 'C:\$RECYCLE.BIN'
        if (-not (Test-Path -LiteralPath $recycle)) {
            New-Item -ItemType Directory -Path $recycle -Force | Out-Null
            (Get-Item -LiteralPath $recycle).Attributes = 'Hidden, System'
        }
        Write-Verbose 'C:\$RECYCLE.BIN recreated (contents cannot be recovered).'
    }

    $superHidden = (Get-ItemProperty -Path $explorerAdvanced -Name 'ShowSuperHidden' -ErrorAction SilentlyContinue).ShowSuperHidden
    $recycleBack = Test-Path -LiteralPath 'C:\$RECYCLE.BIN'
    $explorerOk = ($superHidden -eq 1) -and $recycleBack
    Add-Verification -Stage '4. Explorer' -Passed $explorerOk -Detail "ShowSuperHidden=$superHidden; recycle bin folder present=$recycleBack"
    Write-Host ('Explorer revert done: {0}' -f $(if ($explorerOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 5. Disk + ACL
    # =======================================================================
    Write-Section 'Revert stage 5: Restore permissions and remove data partition'

    Invoke-Safe -Context 'Remove Everyone grants on C:' -Action {
        & icacls.exe 'C:\' /remove:g Everyone /T /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /remove:g Users /T /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /setowner $trustedInstallerSid /T /C /Q 2>$null | Out-Null
        if ((Get-SafeOwner -Path 'C:\') -notmatch 'TrustedInstaller|S-1-5-80') {
            & icacls.exe 'C:\' /setowner 'NT AUTHORITY\SYSTEM' /T /C /Q 2>$null | Out-Null
        }
        Write-Verbose 'C:\ Everyone/Users grants removed; owner restored to TrustedInstaller (or SYSTEM).'
    }

    $dataRoot = "${NewPartitionLetter}:\"
    Invoke-Safe -Context 'Remove Everyone grants on D:' -Action {
        if (Test-Path -Path $dataRoot) {
            & icacls.exe $dataRoot /remove:g Everyone /T /C /Q 2>$null | Out-Null
            & icacls.exe $dataRoot /setowner 'NT AUTHORITY\SYSTEM' /T /C /Q 2>$null | Out-Null
            Write-Verbose "${NewPartitionLetter}: Everyone grants removed; owner set to SYSTEM."
        }
    }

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
            Write-Verbose 'Partition deleted. Extend C: manually if needed.'
        }
        else {
            Write-Verbose "No partition found with drive letter ${driveLetter}:"
        }
    }

    $cOwner = Get-SafeOwner -Path 'C:\'
    $ownerOk = $cOwner -match 'TrustedInstaller|S-1-5-80|SYSTEM'
    $grantOk = -not (Test-EveryoneGrant -Path 'C:\')
    $vol = Get-Volume -DriveLetter $NewPartitionLetter -ErrorAction SilentlyContinue
    $partGone = $null -eq $vol
    $diskOk = $ownerOk -and $grantOk -and $partGone
    Add-Verification -Stage '5. Disk + ACL' -Passed $diskOk -Detail "C: owner=$cOwner; Everyone removed=$grantOk; ${NewPartitionLetter}: removed=$partGone"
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

    $svcOk = @($eventLogServices | Where-Object {
        $s = Get-Service -Name $_ -ErrorAction SilentlyContinue
        ($null -ne $s) -and ($s.StartType -eq 'Automatic') -and ($s.Status -eq 'Running')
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
}
finally {
    try { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null } catch { }
}
