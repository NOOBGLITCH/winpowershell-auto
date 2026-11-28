#Requires -Version 7.0
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    winpowershell-auto: revert all changes made by applychanges.ps1.

.DESCRIPTION
    Reverses every task performed by applychanges.ps1:
      1. Re-enables Windows Firewall (all profiles + MpsSvc).
      2. Restores accounts: removes UFCAdmin, renames UTIPCAdmin back to
         "Administrator", enables it, un-hides it, and resets password expiry.
      3. Restores default-ish ACLs on C:\ (removes Everyone Full Control grant).
      4. Removes the half-size data partition created by applychanges.ps1.
      5. Removes the hidden WiFi profile (UTI-Board).
      6. Re-enables Event Log services, removes the Event Viewer MMC restriction,
         and removes related GPO registry keys.

.PARAMETER NewPartitionLetter
    Drive letter of the partition to remove. Defaults to "D".

.PARAMETER WifiSsid
    SSID of the WiFi profile to remove. Defaults to "UTI-Board".

.EXAMPLE
    PS> .\revertallchanges.ps1

.EXAMPLE
    PS> .\revertallchanges.ps1 -NewPartitionLetter E -WifiSsid 'UTI-Board' -Verbose

.NOTES
    Author  : NOOBGLITCH
    Version : 1.0.0
    Requires: Windows, PowerShell 7+, elevated session.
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

if (-not $IsWindows) {
    Write-Error 'This script targets Windows only.'
    exit 1
}

$transcriptPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'winpowershell-auto-revert-transcript.txt'
try { Start-Transcript -Path $transcriptPath -Append -ErrorAction SilentlyContinue | Out-Null } catch { }

try {
    # =======================================================================
    # 1. Re-enable Windows Firewall
    # =======================================================================
    Write-Section 'Revert: Re-enable Windows Firewall'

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
    Write-Host 'Windows Firewall re-enabled.' -ForegroundColor Green

    # =======================================================================
    # 2. Restore accounts
    # =======================================================================
    Write-Section 'Revert: Restore local accounts'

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
        # Remove from Administrators group first
        & net.exe localgroup Administrators UFCAdmin /delete 2>$null | Out-Null
        Remove-LocalUser -Name 'UFCAdmin' -ErrorAction SilentlyContinue
        Write-Verbose 'Removed UFCAdmin (if present).'
    }

    Write-Host 'Accounts restored.' -ForegroundColor Green

    # =======================================================================
    # 3. Restore C:\ ACLs
    # =======================================================================
    Write-Section 'Revert: Restore C:\ permissions'

    Invoke-Safe -Context 'Remove Everyone / Users grants on C:' -Action {
        & icacls.exe 'C:\' /remove:g Everyone /T /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /remove:g Users /T /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /setowner 'NT AUTHORITY\SYSTEM' /T /C /Q 2>$null | Out-Null
        Write-Verbose 'Removed Everyone/Users grants; owner reset to SYSTEM.'
    }

    Write-Host 'C:\ permissions restored.' -ForegroundColor Green

    # =======================================================================
    # 4. Remove data partition
    # =======================================================================
    Write-Section 'Revert: Remove data partition'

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

    Write-Host 'Partition removal attempted.' -ForegroundColor Green

    # =======================================================================
    # 5. Remove WiFi profile
    # =======================================================================
    Write-Section 'Revert: Remove WiFi profile'

    Invoke-Safe -Context 'Remove WiFi profile' -Action {
        & netsh.exe wlan delete profile name="$WifiSsid" 2>$null | Out-Null
        Write-Verbose "Removed WiFi profile '$WifiSsid' (if present)."
    }

    Write-Host 'WiFi profile removed.' -ForegroundColor Green

    # =======================================================================
    # 6. Re-enable Event Log services / GPO
    # =======================================================================
    Write-Section 'Revert: Restore Event Log services & GPO'

    Invoke-Safe -Context 'Remove Event Viewer MMC restriction' -Action {
        $eventViewerClsid = '{975797FC-4E2A-11D0-B702-00C04FD8DBF7}'
        $restrictPath = Join-Path -Path 'HKLM:\SOFTWARE\Policies\Microsoft\MMC' -ChildPath $eventViewerClsid
        if (Test-Path -Path $restrictPath) {
            Remove-Item -Path $restrictPath -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Verbose 'Event Viewer MMC restriction removed.'
    }

    Invoke-Safe -Context 'Re-enable event log services' -Action {
        foreach ($serviceName in @('EventLog', 'Wecsvc', 'EventSystem', 'WdiServiceHost', 'WdiSystemHost')) {
            Set-Service -Name $serviceName -StartupType Automatic -ErrorAction SilentlyContinue
            & sc.exe config $serviceName start= auto 2>$null | Out-Null
            Start-Service -Name $serviceName -ErrorAction SilentlyContinue
        }
        Write-Verbose 'Event log related services re-enabled.'
    }

    Write-Host 'Event Log services & GPO restored.' -ForegroundColor Green

    Write-Host ''
    Write-Host '=== All changes reverted ===' -ForegroundColor Green
}
finally {
    try { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null } catch { }
}
