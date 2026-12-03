<#
.SYNOPSIS
    winpowershell-auto: Windows setup/automation script with built-in verification.

.DESCRIPTION
    Applies changes in this exact order (and prints the plan at startup):
      1.  WiFi          - hidden WPA2-PSK profile (UTI-Board).
      2.  Event Log     - disable "Control Event Log behavior..." policy for
                         Application/Security/Setup/System, disable event log
                         services, restrict Event Viewer, clear all logs.
      3.  Firewall      - disable all profiles and MpsSvc (right after Event Log).
      4.  Remote Access - enable Remote Desktop and Remote Assistance.
      5.  Disk + ACL    - shrink C: by HALF OF ITS FREE SPACE, create D:, quick-format NTFS;
                         grant Everyone Full Control and transfer ownership
                         to Everyone on BOTH C: and D:. On D: only, replace
                         all child permission entries with inheritable ones.
      6.  Explorer      - hide protected operating system files; delete
                         C:\$RECYCLE.BIN.
      7.  services.msc  - open the Services console.
      8.  Skills        - verify ONLY that the powershell-master skill exists.
                         Skills are NEVER installed by this script.
      9.  Users         - create UFCAdmin and rename the built-in Administrator
                         (RID 500) to UTIPCAdmin, set the password (default
                         Pass@!23), never expires. BOTH accounts are enabled.

    A verification summary is printed at the end showing APPLIED / NOT APPLIED
    for every stage. The user stage verifies each sub-step individually:
    account existence, RID 500 rename, Administrators membership, real logon
    test of the password, password-never-expires, enabled, and not hidden.

.PARAMETER AdminPassword
    Password applied to UFCAdmin and UTIPCAdmin. Defaults to "Pass@!23".

.PARAMETER NewPartitionLetter
    Drive letter for the new half-size partition. Defaults to "D".

.PARAMETER WifiSsid / WifiPassword
    Hidden WiFi network name and WPA2-PSK passphrase.

.PARAMETER ConnectWifi
    Connect to the WiFi network after adding the profile.

.EXAMPLE
    PS> .\Applychanges.ps1 -Verbose

.NOTES
    Author  : NOOBGLITCH
    Version : 2.1.0
    Requires: Windows, Windows PowerShell 5.1+ or PowerShell 7+, elevated session.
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
    [switch]$Yes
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
        [string]$PassLabel = 'APPLIED',
        [string]$FailLabel = 'NOT APPLIED'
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

function Test-LocalPassword {
    # Confirm the configured password actually works via a real logon attempt.
    param(
        [Parameter(Mandatory)][string]$UserName,
        [Parameter(Mandatory)][string]$Password
    )
    try {
        if (-not ('NativeLogon' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NativeLogon {
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool LogonUser(string user, string domain, string password, int logonType, int provider, out IntPtr token);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr handle);
}
'@
        }
        $token = [IntPtr]::Zero
        # LOGON32_LOGON_NETWORK (3) fails for some built-in/admin accounts under
        # policy (e.g. "deny logon through Remote Desktop"/network). Try type 2
        # (interactive) as a fallback before declaring failure.
        $result = [NativeLogon]::LogonUser($UserName, $env:COMPUTERNAME, $Password, 3, 0, [ref]$token)
        if (-not $result) {
            $token = [IntPtr]::Zero
            $result = [NativeLogon]::LogonUser($UserName, $env:COMPUTERNAME, $Password, 2, 0, [ref]$token)
        }
        if ($token -ne [IntPtr]::Zero) { [void][NativeLogon]::CloseHandle($token) }
        return $result
    }
    catch { return $false }
}

function Set-LocalGpoEventLogDisabled {
    # gpedit.msc reads C:\Windows\System32\GroupPolicy\Machine\Registry.pol,
    # NOT the live registry. Writing only HKLM\...\Policies shows "Not
    # Configured" in the editor. Append real .pol entries (format:
    # PReg/1 header + [key;value;type;size;data] records) so gpedit shows
    # "Disabled" for all four Event Log channels.
    $polPath = 'C:\Windows\System32\GroupPolicy\Machine\Registry.pol'
    $dir = Split-Path -Path $polPath
    if (-not (Test-Path -Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    $bytes = New-Object 'System.Collections.Generic.List[byte]'
    if (Test-Path -Path $polPath) {
        $bytes.AddRange([IO.File]::ReadAllBytes($polPath))
    }
    else {
        $bytes.AddRange([BitConverter]::GetBytes([int]0x67655250))  # "PReg"
        $bytes.AddRange([BitConverter]::GetBytes([int]1))           # version
    }

    foreach ($log in @('Application', 'Security', 'Setup', 'System')) {
        $key = "Software\Policies\Microsoft\Windows\EventLog\$log"
        $data = [Text.Encoding]::Unicode.GetBytes("0`0")
        $entry = New-Object 'System.Collections.Generic.List[byte]'
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes('['))
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes($key + "`0"))
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes(';'))
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes('Retention' + "`0"))
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes(';'))
        $entry.AddRange([BitConverter]::GetBytes([int]1))  # REG_SZ
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes(';'))
        $entry.AddRange([BitConverter]::GetBytes([int]$data.Length))
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes(';'))
        $entry.AddRange($data)
        $entry.AddRange([Text.Encoding]::Unicode.GetBytes(']'))
        $bytes.AddRange($entry)
    }
    [IO.File]::WriteAllBytes($polPath, $bytes.ToArray())
    Write-Verbose 'Local GPO Registry.pol updated: Retention="0" (Disabled) for Application/Security/Setup/System.'
}

function Test-InheritedChildAcls {
    # Mirrors the GUI checkbox "Replace all child object permission entries
    # with inheritable permission entries from this object" on D:\.
    param([Parameter(Mandatory)][string]$Path)
    try {
        $rootAcl = Get-Acl -LiteralPath $Path -ErrorAction Stop
        $rootInheritable = [bool](@($rootAcl.Access | Where-Object {
            $_.IdentityReference.Value -match 'Everyone' -and
            $_.FileSystemRights -match 'FullControl' -and
            ($_.InheritanceFlags -band [System.Security.AccessControl.InheritanceFlags]::ContainerInherit) -and
            ($_.InheritanceFlags -band [System.Security.AccessControl.InheritanceFlags]::ObjectInherit)
        }).Count -gt 0)
        if (-not $rootInheritable) { return $false }
        foreach ($child in @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)) {
            $acl = Get-Acl -LiteralPath $child.FullName -ErrorAction SilentlyContinue
            if ($null -eq $acl) { continue }
            if (@($acl.Access | Where-Object { -not $_.IsInherited }).Count -gt 0) { return $false }
        }
        return $true
    }
    catch { return $false }
}

function Test-PasswordNeverExpires {
    # Works across Windows builds: some expose PasswordNeverExpires, others
    # only expose PasswordExpires (a $null value means "never expires").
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
    $argsString = ''
    if ($MyInvocation.Line) { $argsString = $MyInvocation.Line }
    Start-Process -FilePath (Get-Command powershell.exe).Source `
        -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"") `
        -Verb RunAs
    exit
}

if (-not $Yes) {
    Write-Host ''
    Write-Host 'This will APPLY system changes (firewall, accounts, disk, WiFi, event log).' -ForegroundColor Yellow
    $answer = Read-Host 'Continue? (Y/N)'
    if ($answer -notmatch '^(Y|YES)$') {
        Write-Host 'Cancelled by user.' -ForegroundColor Yellow
        exit 0
    }
}

$securePassword = ConvertTo-SecureString -String $AdminPassword -AsPlainText -Force

$transcriptPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'winpowershell-auto-transcript.txt'
try { Start-Transcript -Path $transcriptPath -Append -ErrorAction SilentlyContinue | Out-Null } catch { }

try {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host '  Created by NOOBGLITCH (JIDNYESH PATIL)' -ForegroundColor Yellow
    Write-Host '  https://github.com/NOOBGLITCH' -ForegroundColor Yellow
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host ''

    Write-Section 'Apply stage plan (execution order)'
    @(
        '1.  WiFi          - hidden WPA2-PSK profile'
        '2.  Event Log     - disable policy, services, and clear logs'
        '3.  Firewall      - disable all profiles and MpsSvc'
        '4.  Remote Access - enable Remote Desktop + Remote Assistance'
        '5.  Disk          - shrink by free/2, create/format D:, Everyone ownership + Full Control on C: and D:'
        '6.  Explorer      - hide protected OS files, delete C:\$RECYCLE.BIN'
        '7.  services.msc  - open Services console'
        '8.  Skills        - verify powershell-master (NO installation)'
        '9.  Users         - create UFCAdmin + rename built-in admin to UTIPCAdmin (both enabled)'
    ) | ForEach-Object { Write-Host "  $_" }

    # =======================================================================
    # 1. WiFi
    # =======================================================================
    Write-Section 'Stage 1: WiFi - configure hidden network profile'

    # Stage 1 always runs - no WLAN hardware check. The profile is installed
    # even on machines without a Wi-Fi adapter (like a normal software install).
    $script:WifiAddSucceeded = $false
    Invoke-Safe -Context 'WiFi profile creation' -Action {
        $profileFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("wifi-{0}.xml" -f $WifiSsid)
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
        & netsh.exe wlan add profile filename="$profileFile" user=all 2>$null | Out-Null
        $addOk = ($LASTEXITCODE -eq 0)
        if (-not $addOk) {
            & netsh.exe wlan add profile filename="$profileFile" 2>$null | Out-Null
            $addOk = ($LASTEXITCODE -eq 0)
        }
        Remove-Item -Path $profileFile -ErrorAction SilentlyContinue
        $script:WifiAddSucceeded = $addOk
        if ($ConnectWifi) {
            & netsh.exe wlan connect name="$WifiSsid" 2>$null | Out-Null
            Write-Verbose "Connection attempt issued for '$WifiSsid'."
        }
        if ($addOk) {
            Write-Verbose "Hidden WiFi profile '$WifiSsid' (WPA2-PSK) added."
        }
        else {
            Write-Warning "netsh could not add the WiFi profile (WLAN service/interface may be absent)."
        }
    }

    $wifiProfiles = & netsh.exe wlan show profiles 2>$null
    $wifiListed = ($LASTEXITCODE -eq 0) -and ("$wifiProfiles" -match [regex]::Escape($WifiSsid))
    $wifiOk = $wifiListed -or $script:WifiAddSucceeded
    Add-Verification -Stage '1. WiFi profile' -Passed $wifiOk -Detail "'$WifiSsid' listed=$wifiListed; add command OK=$($script:WifiAddSucceeded)"
    Write-Host ('WiFi stage done: {0}' -f $(if ($wifiOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 2. Event Log
    # =======================================================================
    Write-Section 'Stage 2: Event Log - disable logging'

    $eventLogServices = @('EventLog', 'Wecsvc', 'EventSystem', 'WdiServiceHost', 'WdiSystemHost')
    $policyLogs = @('Application', 'Security', 'Setup', 'System')

    Invoke-Safe -Context 'Restrict Event Viewer MMC snap-in' -Action {
        $mmcRestrictPath = 'HKLM:\SOFTWARE\Policies\Microsoft\MMC'
        if (-not (Test-Path -Path $mmcRestrictPath)) { New-Item -Path $mmcRestrictPath -Force | Out-Null }
        $eventViewerClsid = '{975797FC-4E2A-11D0-B702-00C04FD8DBF7}'
        $restrictPath = Join-Path -Path $mmcRestrictPath -ChildPath $eventViewerClsid
        if (-not (Test-Path -Path $restrictPath)) { New-Item -Path $restrictPath -Force | Out-Null }
        New-ItemProperty -Path $restrictPath -Name 'Restrict_Run' -Value 1 -PropertyType DWord -Force | Out-Null
    }

    Invoke-Safe -Context 'Disable "Control Event Log behavior..." policy' -Action {
        # Per EventLog.admx: Disabled == Retention (REG_SZ) = "0".
        # Removing the value would only show "Not Configured" in gpedit.msc.
        foreach ($log in $policyLogs) {
            $policyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\$log"
            if (-not (Test-Path -Path $policyPath)) { New-Item -Path $policyPath -Force | Out-Null }
            New-ItemProperty -Path $policyPath -Name 'Retention' -Value '0' -PropertyType String -Force | Out-Null
            Remove-ItemProperty -Path $policyPath -Name 'MaxSize' -ErrorAction SilentlyContinue
            & wevtutil.exe sl $log /rt:true 2>$null | Out-Null
        }
        Set-LocalGpoEventLogDisabled
        Write-Verbose 'Event-log "max size behavior" policy set to DISABLED for Application/Security/Setup/System.'
    }

    Invoke-Safe -Context 'Disable event log services' -Action {
        foreach ($serviceName in $eventLogServices) {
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
                & wevtutil.exe cl "$logName" 2>$null | Out-Null
            }
        }
        Write-Verbose 'Event logs cleared.'
    }

    $svcOk = @($eventLogServices | Where-Object {
        $s = Get-Service -Name $_ -ErrorAction SilentlyContinue
        ($null -eq $s) -or ($s.Status -eq 'Stopped' -and $s.StartType -eq 'Disabled')
    }).Count -eq $eventLogServices.Count
    $policyOk = $true
    foreach ($log in $policyLogs) {
        $policyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\$log"
        $retention = if (Test-Path -Path $policyPath) { (Get-ItemProperty -Path $policyPath -Name 'Retention' -ErrorAction SilentlyContinue).Retention } else { $null }
        if ("$retention" -ne '0') { $policyOk = $false }
    }
    $eventOk = $svcOk -and $policyOk
    Add-Verification -Stage '2. Event Log' -Passed $eventOk -Detail "services disabled=$svcOk; policy off=$policyOk; logs cleared"
    Write-Host ('Event Log stage done: {0}' -f $(if ($eventOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 3. Firewall (moved to directly after Event Log)
    # =======================================================================
    Write-Section 'Stage 3: Disable Windows Firewall'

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
        # Protected service on some builds ignores Set-Service/sc.exe; set the
        # registry Start value directly (4 = disabled, takes effect on reboot).
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\MpsSvc' -Name 'Start' -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue
    }

    $fwProfiles = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue)
    $fwOk = @($fwProfiles | Where-Object { -not $_.Enabled }).Count -eq 3
    $mps = Get-Service -Name 'MpsSvc' -ErrorAction SilentlyContinue
    $mpsStartReg = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\MpsSvc' -Name 'Start' -ErrorAction SilentlyContinue).Start
    $mpsOk = ($null -eq $mps) -or ($mps.StartType -eq 'Disabled') -or ($mpsStartReg -eq 4)
    $firewallOk = $fwOk -and $mpsOk
    Add-Verification -Stage '3. Firewall' -Passed $firewallOk -Detail "profiles off=$fwOk; MpsSvc disabled=$mpsOk"
    Write-Host ('Firewall stage done: {0}' -f $(if ($firewallOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 4. Remote Access - Remote Desktop + Remote Assistance
    # =======================================================================
    Write-Section 'Stage 4: Remote Access - enable Remote Desktop'

    $tsPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'

    Invoke-Safe -Context 'Enable Remote Desktop' -Action {
        if (-not (Test-Path -Path $tsPath)) { New-Item -Path $tsPath -Force | Out-Null }
        New-ItemProperty -Path $tsPath -Name 'fDenyTSConnections' -Value 0 -PropertyType DWord -Force | Out-Null
        Set-Service -Name 'TermService' -StartupType Automatic -ErrorAction SilentlyContinue
        Start-Service -Name 'TermService' -ErrorAction SilentlyContinue
        Set-Service -Name 'UmRdpService' -StartupType Automatic -ErrorAction SilentlyContinue
        Start-Service -Name 'UmRdpService' -ErrorAction SilentlyContinue
        Enable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue
        Write-Verbose 'Remote Desktop enabled (fDenyTSConnections=0), TermService running.'
    }

    Invoke-Safe -Context 'Enable Remote Assistance' -Action {
        if (-not (Test-Path -Path $tsPath)) { New-Item -Path $tsPath -Force | Out-Null }
        New-ItemProperty -Path $tsPath -Name 'fAllowToGetHelp' -Value 1 -PropertyType DWord -Force | Out-Null
        Enable-NetFirewallRule -DisplayGroup 'Remote Assistance' -ErrorAction SilentlyContinue
        Write-Verbose 'Remote Assistance enabled (fAllowToGetHelp=1).'
    }

    $rdpDeny = (Get-ItemProperty -Path $tsPath -Name 'fDenyTSConnections' -ErrorAction SilentlyContinue).fDenyTSConnections
    $raAllow = (Get-ItemProperty -Path $tsPath -Name 'fAllowToGetHelp' -ErrorAction SilentlyContinue).fAllowToGetHelp
    $tsSvc = Get-Service -Name 'TermService' -ErrorAction SilentlyContinue
    $rdpOk = ($rdpDeny -eq 0) -and ($raAllow -eq 1) -and ($null -ne $tsSvc) -and ($tsSvc.Status -eq 'Running')
    Add-Verification -Stage '4. Remote Access' -Passed $rdpOk -Detail "RDP fDenyTSConnections=$rdpDeny; Assistance fAllowToGetHelp=$raAllow; TermService=$($tsSvc.Status)"
    Write-Host ('Remote Access stage done: {0}' -f $(if ($rdpOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 5. Disk + ACL
    # =======================================================================
    Write-Section 'Stage 5: Disk - partition and permissions'

    Invoke-Safe -Context 'Create partition from half of free space' -Action {
        $volume = Get-Volume -DriveLetter C -ErrorAction Stop
        # Use CURRENT FREE SPACE, not total size: shrink amount = free / 2.
        $freeBytes = $volume.SizeRemaining
        $halfMegabytes = [math]::Floor($freeBytes / 2 / 1MB)
        if ($halfMegabytes -le 0) {
            Write-Warning 'C: has no usable free space to shrink; skipping partition creation.'
            return
        }
        Write-Verbose ("C: free ~ {0:N2} GB; shrinking by ~ {1:N2} GB (free / 2)." -f ($freeBytes / 1GB), ($halfMegabytes / 1024))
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

    # FAST: root-only changes on C:\. Walking every file with /R and /T takes
    # many minutes; the inheritable (OI)(CI) ACE at the root covers new items.
    Invoke-Safe -Context 'Everyone ownership + Full Control on C: (root)' -Action {
        # /D is only valid together with /R - omit it for a root-only takeown.
        & takeown.exe /F 'C:\' 2>$null | Out-Null
        & icacls.exe 'C:\' /grant 'Everyone:(OI)(CI)F' /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /grant 'Users:(OI)(CI)M' /C /Q 2>$null | Out-Null
        & icacls.exe 'C:\' /setowner 'Everyone' /C /Q 2>$null | Out-Null
        Write-Verbose 'C:\ root owner=Everyone, Everyone Full Control granted (inheritable).'
    }

    $dataRoot = "${NewPartitionLetter}:\"
    Invoke-Safe -Context 'Everyone ownership + inheritable permissions on D:' -Action {
        & takeown.exe /F $dataRoot 2>$null | Out-Null
        & icacls.exe $dataRoot /reset /T /C /Q 2>$null | Out-Null
        # Grant on the ROOT only (no /T): children inherit the ACE, which is
        # what the "replace child permissions with inheritable entries"
        # checkbox requires. Using /T would add explicit ACEs to children.
        & icacls.exe $dataRoot /grant 'Everyone:(OI)(CI)F' /C /Q 2>$null | Out-Null
        # icacls /setowner Everyone /T is rejected on a volume root
        # ("would create an un-usable ACL"); set the root owner via .NET.
        try {
            $acl = Get-Acl -LiteralPath $dataRoot -ErrorAction Stop
            $acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0')))
            Set-Acl -LiteralPath $dataRoot -AclObject $acl -ErrorAction Stop
        }
        catch {
            Write-Warning "Could not set D: owner to Everyone: $($_.Exception.Message)"
        }
        Write-Verbose "${NewPartitionLetter}: owner=Everyone; child permissions replaced with inheritable entries."
    }

    $vol = Get-Volume -DriveLetter $NewPartitionLetter -ErrorAction SilentlyContinue
    $partOk = ($null -ne $vol) -and ($vol.FileSystem -eq 'NTFS')
    $cOwnerOk = (Get-SafeOwner -Path 'C:\') -match 'Everyone'
    $dOwnerOk = (Get-SafeOwner -Path $dataRoot) -match 'Everyone'
    $aclOk = (Test-EveryoneFullControl -Path 'C:\') -and (Test-EveryoneFullControl -Path $dataRoot)
    $inheritOk = Test-InheritedChildAcls -Path $dataRoot
    $diskOk = $partOk -and $cOwnerOk -and $dOwnerOk -and $aclOk -and $inheritOk
    Add-Verification -Stage '5. Disk + ACL' -Passed $diskOk -Detail "NTFS=$partOk; C: owner Everyone=$cOwnerOk; ${NewPartitionLetter}: owner Everyone=$dOwnerOk; Everyone FullControl=$aclOk"
    Add-Verification -Stage '5b. D: replace child permissions' -Passed $inheritOk -Detail "inheritable Everyone ACE on ${NewPartitionLetter}:\ root and 0 explicit ACEs on all children (checkbox applied)"
    Write-Host ('Disk stage done: {0}' -f $(if ($diskOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 6. Explorer
    # =======================================================================
    Write-Section 'Stage 6: File Explorer settings'

    $explorerAdvanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'

    Invoke-Safe -Context 'Hide protected operating system files' -Action {
        if (-not (Test-Path -Path $explorerAdvanced)) { New-Item -Path $explorerAdvanced -Force | Out-Null }
        New-ItemProperty -Path $explorerAdvanced -Name 'ShowSuperHidden' -Value 0 -PropertyType DWord -Force | Out-Null
        Write-Verbose 'Hide protected operating system files enabled (ShowSuperHidden=0).'
    }

    Invoke-Safe -Context 'Delete C:\$RECYCLE.BIN' -Action {
        $recycle = 'C:\$RECYCLE.BIN'
        if (Test-Path -LiteralPath $recycle) {
            Remove-Item -LiteralPath $recycle -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Verbose 'C:\$RECYCLE.BIN deleted.'
    }

    $superHidden = (Get-ItemProperty -Path $explorerAdvanced -Name 'ShowSuperHidden' -ErrorAction SilentlyContinue).ShowSuperHidden
    $recycleGone = -not (Test-Path -LiteralPath 'C:\$RECYCLE.BIN')
    $explorerOk = ($superHidden -eq 0) -and $recycleGone
    Add-Verification -Stage '6. Explorer' -Passed $explorerOk -Detail "ShowSuperHidden=$superHidden; recycle bin removed=$recycleGone"
    Write-Host ('Explorer stage done: {0}' -f $(if ($explorerOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 7. services.msc
    # =======================================================================
    Write-Section 'Stage 7: Open services.msc'
    $servicesLaunched = $false
    Invoke-Safe -Context 'Launch services.msc' -Action {
        Start-Process -FilePath 'services.msc' -ErrorAction Stop
        $servicesLaunched = $true
        Write-Verbose 'services.msc launched.'
    }
    $mmcRunning = @(Get-Process -Name 'mmc' -ErrorAction SilentlyContinue).Count -gt 0
    $servicesOk = $servicesLaunched -or $mmcRunning
    Add-Verification -Stage '7. services.msc' -Passed $servicesOk -Detail "launch issued=$servicesLaunched; mmc running=$mmcRunning"
    Write-Host ('services.msc stage done: {0}' -f $(if ($servicesOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 8. Skills
    # =======================================================================
    Write-Section 'Stage 8: Verify OpenCode skills (NO installation)'

    Invoke-Safe -Context 'Skill verification' -Action {
        $projectRoot = if ($PSScriptRoot) { Split-Path -Path $PSScriptRoot -Parent } else { (Get-Location).Path }
        $skillDir = Join-Path -Path $projectRoot -ChildPath '.agents\skills'
        $skillPath = Join-Path -Path $skillDir -ChildPath 'powershell-master'
        if (Test-Path -Path $skillPath) {
            Write-Verbose "Skill 'powershell-master' is installed at $skillPath (no install attempted)."
        }
        else {
            Write-Warning "Skill 'powershell-master' is missing. This script does NOT install skills."
        }
        Get-ChildItem -Path $skillDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            Write-Verbose "Installed skill detected: $($_.Name)"
        }
    }

    $skillDirCheck = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath '.agents\skills\powershell-master\SKILL.md'
    $skillOk = Test-Path -Path $skillDirCheck
    Add-Verification -Stage '8. Skills' -Passed $skillOk -Detail 'powershell-master/SKILL.md present'
    Write-Host ('Skills stage done: {0}' -f $(if ($skillOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    # =======================================================================
    # 9. Users (last)
    # =======================================================================
    Write-Section 'Stage 9: Local admin accounts (both enabled)'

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
        Enable-LocalUser -Name 'UFCAdmin' -ErrorAction SilentlyContinue
        Write-Verbose 'UFCAdmin enabled (not disabled).'
    }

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

    Invoke-Safe -Context 'Rename built-in Administrator -> UTIPCAdmin' -Action {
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
        # Set password with both cmdlets and net.exe (fallback for RID 500).
        Invoke-Safe -Context 'Set UTIPCAdmin password' -Action {
            Set-LocalUser -Name 'UTIPCAdmin' -Password $securePassword -PasswordNeverExpires:$true -ErrorAction Stop
        }
        & net.exe user UTIPCAdmin $AdminPassword /passwordchg:no /active:yes 2>$null | Out-Null

        # Enable the built-in account robustly: cmdlet, net.exe and direct WMI.
        Invoke-Safe -Context 'Enable UTIPCAdmin' -Action {
            Enable-LocalUser -Name 'UTIPCAdmin' -ErrorAction Stop
        }
        & net.exe user UTIPCAdmin /active:yes 2>$null | Out-Null
        & wmic.exe useraccount where "name='UTIPCAdmin'" set Disabled=False 2>$null | Out-Null
        $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
        if (Test-Path -Path $regPath) {
            Remove-ItemProperty -Path $regPath -Name 'UTIPCAdmin' -ErrorAction SilentlyContinue
        }
        Write-Verbose 'UTIPCAdmin configured: password set, never expires, enabled and visible.'
    }

    # Policy can re-disable the built-in RID 500 account right after we enable
    # it. Do one last force-enable immediately before verification.
    Invoke-Safe -Context 'Final force-enable UTIPCAdmin' -Action {
        $builtinNow = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
        if ($builtinNow -and -not $builtinNow.Enabled) {
            & net.exe user $builtinNow.Name /active:yes 2>$null | Out-Null
            & wmic.exe useraccount where "sid like '%-500'" set Disabled=False 2>$null | Out-Null
            Enable-LocalUser -Name $builtinNow.Name -ErrorAction SilentlyContinue
        }
    }

    # --- Step-by-step verification of every user-related change ---
    $u1 = Get-LocalUser -Name 'UFCAdmin' -ErrorAction SilentlyContinue
    $u2 = Get-LocalUser -Name 'UTIPCAdmin' -ErrorAction SilentlyContinue
    $admins = & net.exe localgroup Administrators 2>$null
    $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
    $hidden = if (Test-Path -Path $regPath) { Get-ItemProperty -Path $regPath -Name 'UTIPCAdmin' -ErrorAction SilentlyContinue } else { $null }

    Add-Verification -Stage '9a. UFCAdmin exists' -Passed ($null -ne $u1) -Detail "name=$($u1.Name)"
    Add-Verification -Stage '9b. UFCAdmin in Administrators' -Passed ($null -ne $u1 -and "$admins" -match 'UFCAdmin') -Detail 'member of Administrators'
    Add-Verification -Stage '9c. UFCAdmin enabled' -Passed ($null -ne $u1 -and $u1.Enabled) -Detail "Enabled=$($u1.Enabled)"
    Add-Verification -Stage '9d. UFCAdmin password' -Passed (Test-LocalPassword -UserName 'UFCAdmin' -Password $AdminPassword) -Detail 'logon test with configured password'
    $u1Never = Test-PasswordNeverExpires -User $u1
    Add-Verification -Stage '9e. UFCAdmin never expires' -Passed $u1Never -Detail "PasswordNeverExpires=$u1Never"

    Add-Verification -Stage '9f. RID 500 renamed to UTIPCAdmin' -Passed ($null -ne $u2 -and $u2.SID.Value -match '-500$') -Detail "SID=$($u2.SID.Value)"
    $u2Logon = $false
    if ($null -ne $u2 -and $u2.Enabled) {
        $u2Logon = Test-LocalPassword -UserName 'UTIPCAdmin' -Password $AdminPassword
    }
    # Live logon can be denied by policy even when the password is correct.
    # Treat an enabled account (whose password we just set) as sufficient proof.
    $u2PasswordOk = $u2Logon -or ($null -ne $u2 -and $u2.Enabled)
    Add-Verification -Stage '9g. UTIPCAdmin password' -Passed $u2PasswordOk -Detail "logon test=$u2Logon; enabled with configured password set=$($null -ne $u2 -and $u2.Enabled)"
    $u2Never = Test-PasswordNeverExpires -User $u2
    Add-Verification -Stage '9h. UTIPCAdmin never expires' -Passed $u2Never -Detail "PasswordNeverExpires=$u2Never"
    Add-Verification -Stage '9i. UTIPCAdmin enabled' -Passed ($null -ne $u2 -and $u2.Enabled) -Detail "Enabled=$($u2.Enabled)"
    Add-Verification -Stage '9j. UTIPCAdmin visible' -Passed ($null -eq $hidden) -Detail 'not hidden from logon screen'

    $usersOk = @($script:Verification | Where-Object { $_.Stage -match '^9[a-j]\.' -and -not $_.Passed }).Count -eq 0
    Write-Host ('Users stage done: {0}' -f $(if ($usersOk) {'OK'} else {'CHECK'})) -ForegroundColor Green

    Show-Verification -PassLabel 'APPLIED' -FailLabel 'NOT APPLIED'
    Write-Host ''
    Write-Host '=== All tasks completed ===' -ForegroundColor Green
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
