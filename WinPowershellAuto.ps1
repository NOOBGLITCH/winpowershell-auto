#Requires -RunAsAdministrator
<#
.SYNOPSIS
    winpowershell-auto setup script (Windows PowerShell)

.DESCRIPTION
    Performs the following tasks:
      Task 1 - Disable Windows Firewall (all profiles).
      Task 3 - Create local admin account "UFCAdmin" (password Pass@!23, never expires),
               add it to the Administrators group, rename the built-in Administrator
               account to "UTIPCAdmin" (password Pass@!23, never expires, hidden),
               and disable the built-in Administrator account.
      Disk C - Take ownership, grant Everyone Full Control (read/write/all), and
               shrink C: to create a new data partition using half of the total space.
      services.msc - Open the Services console.
      Task 6 - Disable Event Log services via Group Policy / registry and clear logs.

.NOTES
    Run from an elevated PowerShell session. Targets Windows only.
#>

param()

# --- Self-elevate if not already running as Administrator ---
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Not elevated. Relaunching as Administrator..."
    Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

$ErrorActionPreference = "Continue"
$passPlain = 'Pass@!23'
$securePass = ConvertTo-SecureString $passPlain -AsPlainText -Force

# ============================================================
# Task 1 - Disable Windows Firewall
# ============================================================
Write-Host ""
Write-Host "=== Task 1: Disabling Windows Firewall ===" -ForegroundColor Cyan

try {
    Set-NetFirewallProfile -Profile Domain, Public, Private -Enabled False -ErrorAction Stop
    Write-Host "Firewall profiles disabled."
} catch {
    Write-Warning "Set-NetFirewallProfile failed: $_"
}

# Legacy / fallback
netsh advfirewall set allprofiles state off 2>$null
netsh advfirewall set currentprofile state off 2>$null

# Stop & disable the Windows Firewall service (MpsSvc)
foreach ($svc in @("MpsSvc", "mpssvc")) {
    Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
    Set-Service -Name $svc -StartupType Disabled -ErrorAction SilentlyContinue
}
sc.exe config MpsSvc start= disabled 2>$null | Out-Null
Write-Host "Windows Firewall service disabled."

# ============================================================
# Task 3 - Local admin accounts
# ============================================================
Write-Host ""
Write-Host "=== Task 3: Local admin accounts ===" -ForegroundColor Cyan

# Create UFCAdmin if missing; otherwise reset password / never expire
$ufc = Get-LocalUser -Name "UFCAdmin" -ErrorAction SilentlyContinue
if (-not $ufc) {
    New-LocalUser -Name "UFCAdmin" `
        -Password $securePass `
        -FullName "UFC Administrator" `
        -Description "UFC admin account" `
        -PasswordNeverExpires:$true `
        -UserMayNotChangePassword:$false | Out-Null
    Write-Host "Created local user UFCAdmin."
} else {
    Set-LocalUser -Name "UFCAdmin" -Password $securePass -PasswordNeverExpires:$true
    Write-Host "Updated existing UFCAdmin account."
}

# Add UFCAdmin to Administrators group (grants admin permissions)
try {
    Add-LocalGroupMember -Group "Administrators" -Member "UFCAdmin" -ErrorAction Stop
    Write-Host "Added UFCAdmin to Administrators group."
} catch {
    if ($_.Exception.Message -match "already a member") {
        Write-Host "UFCAdmin already in Administrators group."
    } else {
        Write-Warning "Add-LocalGroupMember failed: $_"
    }
}

# Also ensure Administrators group has full control semantics via net localgroup
net localgroup Administrators UFCAdmin /add 2>$null | Out-Null

# Locate built-in Administrator by well-known RID 500
$builtinAdmin = Get-LocalUser | Where-Object { $_.SID.Value -match "-500$" }
if ($builtinAdmin) {
    $oldName = $builtinAdmin.Name
    Write-Host "Found built-in Administrator account: $oldName"

    # Rename to UTIPCAdmin if not already
    if ($oldName -ne "UTIPCAdmin") {
        try {
            Rename-LocalUser -Name $oldName -NewName "UTIPCAdmin"
            Write-Host "Renamed $oldName -> UTIPCAdmin."
        } catch {
            Write-Warning "Rename failed: $_ (trying net user)"; net user $oldName UTIPCAdmin /rename 2>$null | Out-Null
        }
    }

    # Set password, never expire, disable account
    Set-LocalUser -Name "UTIPCAdmin" -Password $securePass -PasswordNeverExpires:$true -AccountDisabled:$true -ErrorAction SilentlyContinue
    # Set password via net user as fallback
    net user UTIPCAdmin $passPlain /passwordchg:no 2>$null | Out-Null
    # Password never expires flag via WMIC
    wmic useraccount where "name='UTIPCAdmin'" set PasswordExpires=False 2>$null | Out-Null

    # Hide account from login screen (SpecialAccounts\UserList = 0)
    $regPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList"
    if (-not (Test-Path $regPath)) {
        New-Item -Path $regPath -Force | Out-Null
    }
    New-ItemProperty -Path $regPath -Name "UTIPCAdmin" -Value 0 -PropertyType DWord -Force | Out-Null
    Write-Host "UTIPCAdmin configured: password set, never expires, disabled & hidden."
} else {
    Write-Warning "Built-in Administrator (RID 500) not found."
}

# Explicitly disable the (possibly renamed) Administrator account name too
Disable-LocalUser -Name "Administrator" -ErrorAction SilentlyContinue

# ============================================================
# Disk C - permissions + half-size partition
# ============================================================
Write-Host ""
Write-Host "=== Disk C: permissions & partition ===" -ForegroundColor Cyan

# Take ownership of C:\ recursively
takeown /F "C:\" /R /D Y 2>$null | Out-Null
# Grant Everyone Full Control (read/write/all) recursively
icacls "C:\" /grant "Everyone:(OI)(CI)F" /T /C /Q 2>$null | Out-Null
# Grant Users Modify as well
icacls "C:\" /grant "Users:(OI)(CI)M" /T /C /Q 2>$null | Out-Null
Write-Host "Granted Everyone Full Control on C:\".

# Create a new partition using half of C:'s total space
try {
    $vol = Get-Volume -DriveLetter C -ErrorAction Stop
    $totalBytes = $vol.Size
    $halfMB = [math]::Floor($totalBytes / 2 / 1MB)
    Write-Host "C: total size ~ $([math]::Round($totalBytes/1GB,2)) GB; shrinking by ~ $([math]::Round($halfMB/1024,2)) GB."

    $diskpartFile = Join-Path $env:TEMP "diskpart_wpa.txt"
    @"
select volume C
shrink desired=$halfMB
create partition primary
format fs=ntfs quick label=Data
assign letter=D
"@ | Out-File -FilePath $diskpartFile -Encoding ASCII -Force

    diskpart /s $diskpartFile
    Remove-Item $diskpartFile -ErrorAction SilentlyContinue
    Write-Host "Partition creation attempted (see diskpart output above)."
} catch {
    Write-Warning "Partition step failed: $_"
}

# ============================================================
# services.msc
# ============================================================
Write-Host ""
Write-Host "=== Opening services.msc ===" -ForegroundColor Cyan
Start-Process "services.msc" -ErrorAction SilentlyContinue
Write-Host "services.msc launched."

# ============================================================
# Task 6 - Disable Event Log Services via Group Policy
# ============================================================
Write-Host ""
Write-Host "=== Task 6: Disable Event Log services (GPO) ===" -ForegroundColor Cyan

# Disable via Group Policy registry keys (machine scope)
$gpoBase = "HKLM:\SOFTWARE\Policies\Microsoft\Windows"
# Disable Event Viewer (restrict MMC snap-in for Event Viewer)
$mmcRestrict = "HKLM:\SOFTWARE\Policies\Microsoft\MMC"
if (-not (Test-Path $mmcRestrict)) { New-Item -Path $mmcRestrict -Force | Out-Null }
# Mark Event Viewer snap-in as restricted (CLSID {975797FC-4E2A-11D0-B702-00C04FD8DBF7})
$evClsid = "{975797FC-4E2A-11D0-B702-00C04FD8DBF7}"
$restrictPath = Join-Path $mmcRestrict $evClsid
if (-not (Test-Path $restrictPath)) { New-Item -Path $restrictPath -Force | Out-Null }
Set-ItemProperty -Path $restrictPath -Name "Restrict_Run" -Value 1 -Type DWord -Force

# Disable Windows Event Log service startup
foreach ($svc in @("EventLog", "Wecsvc", "EventSystem", "WdiServiceHost", "WdiSystemHost")) {
    Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
    Set-Service -Name $svc -StartupType Disabled -ErrorAction SilentlyContinue
    sc.exe config $svc start= disabled 2>$null | Out-Null
}

# Clear all event logs
try {
    wevtutil el 2>$null | ForEach-Object {
        wevtutil cl "$_" 2>$null
    }
    Write-Host "Event logs cleared."
} catch {
    Write-Warning "Clearing event logs failed: $_"
}

# Disable event logging via registry (CrashOnAuditFail style not needed); set MaxSize small? skip.
# Group Policy: "Turn off Event Viewer" not standard; also disable via service control manager already done.

Write-Host ""
Write-Host "=== All tasks completed ===" -ForegroundColor Green
