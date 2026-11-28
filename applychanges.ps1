#Requires -Version 7.0
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    winpowershell-auto: Windows setup/automation script.

.DESCRIPTION
    Performs the requested administrative tasks on Windows:
      Task 1 - Disable Windows Firewall (all profiles).
      Task 3 - Create local admin account "UFCAdmin" (password configurable, never expires)
               and add it to the Administrators group; rename the built-in
               Administrator account (RID 500) to "UTIPCAdmin" (password configurable,
               never expires, disabled & hidden from the logon screen).
      Disk C - Take ownership, grant Everyone Full Control (read/write/all) recursively,
               then shrink C: by half its total size to create a new data partition.
      services.msc - Launch the Services console.
      Task 6 - Disable Event Log services via service control + GPO-style registry,
               restrict the Event Viewer MMC snap-in, and clear all event logs.

.PARAMETER AdminPassword
    Password applied to UFCAdmin and UTIPCAdmin. Defaults to "Pass@!23".

.PARAMETER NewPartitionLetter
    Drive letter for the new half-size partition. Defaults to "D".

.EXAMPLE
    PS> .\applychanges.ps1

.EXAMPLE
    PS> .\applychanges.ps1 -AdminPassword 'Pass@!23' -NewPartitionLetter E -Verbose

.NOTES
    Author  : NOOBGLITCH
    Version : 1.1.0
    Requires: Windows, PowerShell 7+, elevated session.
#>

[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$AdminPassword = 'Pass@!23',

    [Parameter()]
    [ValidatePattern('^[A-Za-z]$')]
    [string]$NewPartitionLetter = 'D',

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$WifiSsid = 'UTI-Board',

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$WifiPassword = 'tuKy@b01r@#@#@!',

    [Parameter()]
    [switch]$ConnectWifi,

    [Parameter()]
    [switch]$InstallSkills
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Write-Section {
    param([Parameter(Mandatory)][string]$Title)
    Write-Host ''
    Write-Host "=== $Title ===" -ForegroundColor Cyan
}

function Invoke-Safe {
    # Run a script block, reporting failures without aborting the whole script.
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

# ---------------------------------------------------------------------------
# Platform guard
# ---------------------------------------------------------------------------
if (-not $IsWindows) {
    Write-Error 'This script targets Windows only.'
    exit 1
}

$securePassword = ConvertTo-SecureString -String $AdminPassword -AsPlainText -Force

# Optional transcript for auditing
$transcriptPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "winpowershell-auto-transcript.txt"
try { Start-Transcript -Path $transcriptPath -Append -ErrorAction SilentlyContinue | Out-Null } catch { }

try {
    # =======================================================================
    # Skills - check installed OpenCode skills / install missing ones
    # =======================================================================
    Write-Section 'Skills: check / install OpenCode skills'

    Invoke-Safe -Context 'Skill verification/installation' -Action {
        # Known skills originally installed at the start of this project.
        $requiredSkills = @(
            @{ Name = 'powershell-master'; Source = 'https://github.com/josiahsiegel/claude-plugin-marketplace'; Skill = 'powershell-master' }
        )

        $projectRoot = if ($PSScriptRoot) { Split-Path -Path $PSScriptRoot -Parent } else { (Get-Location).Path }
        $skillDir = Join-Path -Path $projectRoot -ChildPath '.agents\skills'

        foreach ($skill in $requiredSkills) {
            $skillPath = Join-Path -Path $skillDir -ChildPath $skill.Name
            if (Test-Path -Path $skillPath) {
                Write-Verbose "Skill '$($skill.Name)' is already installed at $skillPath."
                continue
            }

            Write-Verbose "Skill '$($skill.Name)' not found. Installing from $($skill.Source)..."
            if ($InstallSkills) {
                # Use the 'skills' CLI (npx skills add) with OpenCode agent target.
                & npx.cmd -y skills add $skill.Source --skill $skill.Skill -a opencode -y 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    Write-Warning "Could not install skill '$($skill.Name)' via npx."
                }
                else {
                    Write-Verbose "Installed skill '$($skill.Name)'."
                }
            }
            else {
                Write-Warning "Skill '$($skill.Name)' is missing. Re-run with -InstallSkills to install it."
            }
        }

        # Also list any currently installed skills for visibility.
        if (Test-Path -Path $skillDir) {
            Get-ChildItem -Path $skillDir -Directory | ForEach-Object {
                Write-Verbose "Installed skill detected: $($_.Name)"
            }
        }
    }

    # =======================================================================
    # Task 1 - Disable Windows Firewall
    # =======================================================================
    Write-Section 'Task 1: Disabling Windows Firewall'

    Invoke-Safe -Context 'Set-NetFirewallProfile' -Action {
        Set-NetFirewallProfile -Profile Domain, Public, Private -Enabled False -ErrorAction Stop
        Write-Verbose 'Firewall profiles (Domain/Public/Private) disabled.'
    }

    Invoke-Safe -Context 'netsh advfirewall' -Action {
        netsh advfirewall set allprofiles state off | Out-Null
        netsh advfirewall set currentprofile state off | Out-Null
    }

    Invoke-Safe -Context 'Firewall service (MpsSvc)' -Action {
        Stop-Service -Name 'MpsSvc' -Force -ErrorAction SilentlyContinue
        Set-Service -Name 'MpsSvc' -StartupType Disabled -ErrorAction SilentlyContinue
        & sc.exe config MpsSvc start= disabled | Out-Null
        Write-Verbose 'MpsSvc stopped and disabled.'
    }

    Write-Host 'Windows Firewall disabled.' -ForegroundColor Green

    # =======================================================================
    # Task 3 - Local admin accounts
    # =======================================================================
    Write-Section 'Task 3: Local admin accounts'

    # --- Create / update UFCAdmin ---
    Invoke-Safe -Context 'UFCAdmin creation' -Action {
        $existing = Get-LocalUser -Name 'UFCAdmin' -ErrorAction SilentlyContinue
        if (-not $existing) {
            New-LocalUser -Name 'UFCAdmin' `
                -Password $securePassword `
                -FullName 'UFC Administrator' `
                -Description 'UFC admin account' `
                -PasswordNeverExpires:$true | Out-Null
            Write-Verbose 'Created local user UFCAdmin.'
        }
        else {
            Set-LocalUser -Name 'UFCAdmin' -Password $securePassword -PasswordNeverExpires:$true
            Write-Verbose 'Updated existing UFCAdmin account.'
        }
    }

    # --- Add UFCAdmin to Administrators group ---
    Invoke-Safe -Context 'UFCAdmin -> Administrators' -Action {
        try {
            Add-LocalGroupMember -Group 'Administrators' -Member 'UFCAdmin' -ErrorAction Stop
            Write-Verbose 'Added UFCAdmin to Administrators group.'
        }
        catch {
            if ($_.Exception.Message -match 'already a member') {
                Write-Verbose 'UFCAdmin already in Administrators group.'
            }
            else { throw }
        }
        & net.exe localgroup Administrators UFCAdmin /add 2>$null | Out-Null
    }

    # --- Rename built-in Administrator (RID 500) to UTIPCAdmin ---
    Invoke-Safe -Context 'Built-in Administrator rename' -Action {
        $builtinAdmin = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
        if (-not $builtinAdmin) {
            Write-Warning 'Built-in Administrator (RID 500) not found.'
            return
        }

        $oldName = $builtinAdmin.Name
        Write-Verbose "Found built-in Administrator account: $oldName"

        if ($oldName -ne 'UTIPCAdmin') {
            try {
                Rename-LocalUser -Name $oldName -NewName 'UTIPCAdmin'
                Write-Verbose "Renamed $oldName -> UTIPCAdmin."
            }
            catch {
                Write-Warning "Rename-LocalUser failed: $($_.Exception.Message); trying net user."
                & net.exe user $oldName UTIPCAdmin /rename 2>$null | Out-Null
            }
        }

        Set-LocalUser -Name 'UTIPCAdmin' -Password $securePassword -PasswordNeverExpires:$true -AccountDisabled:$true -ErrorAction SilentlyContinue
        & net.exe user UTIPCAdmin $AdminPassword /passwordchg:no 2>$null | Out-Null
        & wmic.exe useraccount where "name='UTIPCAdmin'" set PasswordExpires=False 2>$null | Out-Null

        # Hide account from logon screen
        $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
        if (-not (Test-Path -Path $regPath)) {
            New-Item -Path $regPath -Force | Out-Null
        }
        New-ItemProperty -Path $regPath -Name 'UTIPCAdmin' -Value 0 -PropertyType DWord -Force | Out-Null

        Write-Verbose 'UTIPCAdmin configured: password set, never expires, disabled & hidden.'
    }

    # Explicitly disable any account literally named "Administrator"
    Invoke-Safe -Context 'Disable Administrator account' -Action {
        Disable-LocalUser -Name 'Administrator' -ErrorAction SilentlyContinue
    }

    Write-Host 'Local accounts configured.' -ForegroundColor Green

    # =======================================================================
    # Disk C - permissions + half-size partition
    # =======================================================================
    Write-Section 'Disk C: permissions & partition'

    Invoke-Safe -Context 'Take ownership C:' -Action {
        & takeown.exe /F 'C:\' /R /D Y 2>$null | Out-Null
    }

    Invoke-Safe -Context 'Grant Everyone Full Control on C:' -Action {
        & icacls.exe 'C:\' /grant 'Everyone:(OI)(CI)F' /T /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /grant 'Users:(OI)(CI)M' /T /C /Q 2>$null | Out-Null
        Write-Verbose 'Granted Everyone Full Control (read/write/all) on C:\.'
    }

    Invoke-Safe -Context 'Create half-size partition' -Action {
        $volume = Get-Volume -DriveLetter C -ErrorAction Stop
        $totalBytes = $volume.Size
        $halfMegabytes = [math]::Floor($totalBytes / 2 / 1MB)
        Write-Verbose ("C: total ~ {0:N2} GB; shrinking by ~ {1:N2} GB." -f ($totalBytes / 1GB), ($halfMegabytes / 1024))

        $diskpartFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'diskpart_wpa.txt'
        @"
select volume C
shrink desired=$halfMegabytes
create partition primary
format fs=ntfs quick label=Data
assign letter=$NewPartitionLetter
"@ | Set-Content -Path $diskpartFile -Encoding ASCII

        & diskpart.exe /s $diskpartFile
        Remove-Item -Path $diskpartFile -ErrorAction SilentlyContinue
        Write-Verbose 'Partition creation attempted (see diskpart output above).'
    }

    Write-Host 'Disk C permissions & partition step done.' -ForegroundColor Green

    # =======================================================================
    # WiFi configuration - hidden WPA2-PSK network
    # =======================================================================
    Write-Section 'WiFi: configure hidden network profile'

    Invoke-Safe -Context 'WiFi profile creation' -Action {
        # Verify a WLAN interface is available
        $interfaces = & netsh.exe wlan show interfaces 2>$null
        if ($LASTEXITCODE -ne 0 -or -not ($interfaces -match 'Name\s*:')) {
            Write-Warning 'No WLAN interface found. Skipping WiFi configuration.'
            return
        }

        $profileFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("wifi-{0}.xml" -f $WifiSsid)

        # Build profile XML for a hidden (non-broadcast) WPA2-PSK network
        $xml = @"
<?xml version="1.0" encoding="UTF-8"?>
<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
  <name>$WifiSsid</name>
  <SSIDConfig>
    <SSID>
      <name>$WifiSsid</name>
    </SSID>
    <nonBroadcast>true</nonBroadcast>
  </SSIDConfig>
  <connectionType>ESS</connectionType>
  <connectionMode>manual</connectionMode>
  <MSM>
    <security>
      <authEncryption>
        <authentication>WPA2PSK</authentication>
        <encryption>AES</encryption>
        <useOneX>false</useOneX>
      </authEncryption>
      <sharedKey>
        <keyType>passPhrase</keyType>
        <protected>false</protected>
        <keyMaterial>$WifiPassword</keyMaterial>
      </sharedKey>
    </security>
  </MSM>
</WLANProfile>
"@
        Set-Content -Path $profileFile -Value $xml -Encoding UTF8

        # Add/overwrite the profile for all users
        & netsh.exe wlan add profile filename="$profileFile" user=all 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            # Fallback: current user only
            & netsh.exe wlan add profile filename="$profileFile" 2>$null | Out-Null
        }
        Remove-Item -Path $profileFile -ErrorAction SilentlyContinue
        Write-Verbose "Hidden WiFi profile '$WifiSsid' (WPA2-PSK) added."

        if ($ConnectWifi) {
            & netsh.exe wlan connect name="$WifiSsid" 2>$null | Out-Null
            Write-Verbose "Connection attempt issued for '$WifiSsid'."
        }
    }

    Write-Host "WiFi profile '$WifiSsid' configured (hidden WPA2-PSK)." -ForegroundColor Green

    # =======================================================================
    # services.msc
    # =======================================================================
    Write-Section 'Opening services.msc'
    Invoke-Safe -Context 'Launch services.msc' -Action {
        Start-Process -FilePath 'services.msc' -ErrorAction SilentlyContinue
        Write-Verbose 'services.msc launched.'
    }

    # =======================================================================
    # Task 6 - Disable Event Log services via Group Policy
    # =======================================================================
    Write-Section 'Task 6: Disable Event Log services (GPO)'

    Invoke-Safe -Context 'Restrict Event Viewer MMC snap-in' -Action {
        $mmcRestrictPath = 'HKLM:\SOFTWARE\Policies\Microsoft\MMC'
        if (-not (Test-Path -Path $mmcRestrictPath)) {
            New-Item -Path $mmcRestrictPath -Force | Out-Null
        }
        $eventViewerClsid = '{975797FC-4E2A-11D0-B702-00C04FD8DBF7}'
        $restrictPath = Join-Path -Path $mmcRestrictPath -ChildPath $eventViewerClsid
        if (-not (Test-Path -Path $restrictPath)) {
            New-Item -Path $restrictPath -Force | Out-Null
        }
        New-ItemProperty -Path $restrictPath -Name 'Restrict_Run' -Value 1 -PropertyType DWord -Force | Out-Null
        Write-Verbose 'Event Viewer snap-in restricted via GPO registry.'
    }

    Invoke-Safe -Context 'Disable event log services' -Action {
        foreach ($serviceName in @('EventLog', 'Wecsvc', 'EventSystem', 'WdiServiceHost', 'WdiSystemHost')) {
            Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
            Set-Service -Name $serviceName -StartupType Disabled -ErrorAction SilentlyContinue
            & sc.exe config $serviceName start= disabled 2>$null | Out-Null
        }
        Write-Verbose 'Event log related services disabled.'
    }

    Invoke-Safe -Context 'Clear event logs' -Action {
        $logs = & wevtutil.exe el 2>$null
        foreach ($logName in $logs) {
            if (-not [string]::IsNullOrWhiteSpace($logName)) {
                & wevtutil.exe cl "$logName" 2>$null
            }
        }
        Write-Verbose 'Event logs cleared.'
    }

    Write-Host 'Event Log services disabled & logs cleared.' -ForegroundColor Green

    Write-Host ''
    Write-Host '=== All tasks completed ===' -ForegroundColor Green
}
finally {
    try { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null } catch { }
}
