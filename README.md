# winpowershell-auto

Windows PowerShell automation scripts for system setup, with a full revert
script and built-in verification.

> ⚠️ **Warning:** `Applychanges.ps1` is highly destructive. It disables the
> firewall and event logging, grants Everyone ownership/full control on `C:`
> and `D:`, shrinks the system volume, deletes the recycle bin, and creates
> enabled admin accounts with a hardcoded password. Test in a VM first.

## Files

| File | Purpose |
|------|---------|
| `Applychanges.ps1` | Applies all setup tasks in a fixed 9-stage order (v2.1.0). |
| `Revertallchanges.ps1` | Reverses every task applied by `Applychanges.ps1` (v2.1.0). |
| `Verify-d.ps1` | Read-only check of the D:\ "replace child permissions with inheritable entries" state. |
| `Install-apps.ps1` | Optional installer that **asks yes/no**, then downloads the **official vendor .exe/MSI** files with `Invoke-WebRequest` and installs them **silently** (no winget). Never run by the other scripts. |
| `Skills.md` | Documents the `powershell-master` skill, install/verify commands and references. |
| `README.md` | This documentation. |

## Usage

### Apply changes

Run from Windows PowerShell 5.1+ or PowerShell 7+:

**Easiest:** double-click `Apply-Changes.cmd`. It asks for confirmation,
self-elevates to Administrator, unblocks the script, bypasses the execution
policy for this run, and launches `Applychanges.ps1`. Say `Y` to continue.

Or run directly from an elevated PowerShell session:

```powershell
.\Applychanges.ps1
```

The `.ps1` also self-elevates and prompts `Y/N` when run directly. Pass `-Yes`
to skip the confirmation (e.g. `.\Applychanges.ps1 -Yes`).

With all options:

```powershell
.\Applychanges.ps1 `
  -AdminPassword 'Pass@!23' `
  -NewPartitionLetter D `
  -WifiSsid 'UTI-Board' `
  -WifiPassword 'tuKy@b01r@#@#@!' `
  -ConnectWifi `
  -Verbose
```

### Revert all changes

**Easiest:** double-click `Revert-Changes.cmd` (asks confirmation, self-elevates,
unblocks, bypasses policy). Say `Y` to continue.

Or directly:

```powershell
.\Revertallchanges.ps1
```

The `.ps1` self-elevates and prompts `Y/N`; use `-Yes` to skip the prompt.

With options:

```powershell
.\Revertallchanges.ps1 -NewPartitionLetter D -WifiSsid 'UTI-Board' -Verbose
```

## Apply flow (execution order)

Printed at startup by `Applychanges.ps1`. Each stage is wrapped in
`Invoke-Safe`, so a failure warns but does not abort later stages.

| # | Stage | Action |
|---|-------|--------|
| 1 | WiFi | Add hidden WPA2-PSK profile `UTI-Board` (AES) **unconditionally — no WLAN hardware check**, so it runs even on machines without a Wi-Fi adapter; `-ConnectWifi` connects after adding. |
| 2 | Event Log | Restrict Event Viewer MMC snap-in; set "Control Event Log behavior when the log file reaches its maximum size" to **Disabled** for Application/Security/Setup/System (`Retention` REG_SZ = `"0"` per `EventLog.admx`), both in the live registry **and in `C:\Windows\System32\GroupPolicy\Machine\Registry.pol`** — gpedit.msc reads the `.pol` file, so a registry-only write still shows "Not Configured"; stop + disable EventLog/Wecsvc/EventSystem/Wdi* services; clear all logs. |
| 3 | Firewall | Disable Domain/Public/Private profiles and `MpsSvc` (service, `sc.exe`, plus registry `Start=4` fallback for protected-service builds) — deliberately placed directly after Event Log. |
| 4 | Remote Access | Enable Remote Desktop (`fDenyTSConnections=0`, `TermService`/`UmRdpService` Automatic + started, RDP rule group) and Remote Assistance (`fAllowToGetHelp=1`, its rule group). |
| 5 | Disk + ACL | Shrink C: by **half of its current free space** (`SizeRemaining / 2`); create and quick-format NTFS `D:` labelled `Data`; transfer ownership to **Everyone on both C: and D:** and grant Everyone Full Control; on `D:` only, replace all child permission entries with inheritable ones (`icacls /reset /T`). |
| 6 | Explorer | Enable "Hide protected operating system files" (`ShowSuperHidden=0`); delete `C:\$RECYCLE.BIN`. |
| 7 | services.msc | Open the Services console. |
| 8 | Skills | **Verify only** that `powershell-master` is present. **No installation is ever attempted** — no `npx`, no `-InstallSkills` parameter. |
| 9 | Users (last) | Create/update `UFCAdmin` and add to Administrators; rename built-in Administrator (RID 500) to `UTIPCAdmin`; set password `Pass@!23`, never expires. **Both accounts stay enabled and visible.** |

If C: has no usable free space, stage 5 warns and skips partition creation;
the verifier then reports that stage as `NOT APPLIED`.

## Revert flow (execution order)

`Revertallchanges.ps1` mirrors the apply flow in reverse:

| # | Stage | Action |
|---|-------|--------|
| 1 | Users | Remove `UFCAdmin`; rename `UTIPCAdmin` (RID 500) back to `Administrator`; enable, un-hide, reset password expiry. |
| 2 | Skills | No-op — skill is intentionally left installed; verified. |
| 3 | services.msc | No-op; verified. |
| 4 | Explorer | Hide hidden items and protected OS files (`Hidden=2`, `ShowSuperHidden=0`); recreate `C:\$RECYCLE.BIN` (contents cannot be recovered). |
| 5 | Disk/ACL | Remove Everyone/Users grants on `C:\` (root only, fast); restore `C:\` owner to TrustedInstaller (SID `S-1-5-80-...`, fallback SYSTEM); delete the data partition, then **extend `C:` into the freed unallocated space** (`Resize-Partition` to the supported maximum) so no space is left unallocated. |
| 6 | Remote Access | Disable Remote Desktop (`fDenyTSConnections=1`) and Remote Assistance (`fAllowToGetHelp=0`); disable both rule groups; restore service startup to Manual (services are left running to avoid dropping an active RDP session). |
| 7 | Firewall | Re-enable all profiles and `MpsSvc` (Automatic + Running). |
| 8 | Event Log | Re-enable services (Automatic + Running); remove MMC restriction and policy values (live registry **and** `Registry.pol`, returning gpedit to "Not Configured"); restore retention defaults. |
| 9 | WiFi | Remove the hidden WiFi profile. |

## Built-in verifier

Both scripts print the stage plan at startup and a **Verification Summary** at
the end. Each row reports `APPLIED` / `NOT APPLIED`
(`Applychanges.ps1`) or `REVERTED` / `NOT REVERTED`
(`Revertallchanges.ps1`), with a detail line showing what was checked. Checks
inspect actual system state (ACL owners, service status, registry values,
volume/file system, group membership), not just whether a command ran.
Warnings from failed operations are printed as stages run.

The **account stage is verified step by step**:

- Apply (`9a`–`9j`): `UFCAdmin` exists → in Administrators → enabled → password
  works (real `LogonUser` API test with the configured password) → never
  expires; RID 500 renamed to `UTIPCAdmin` → password works → never expires →
  enabled → not hidden from the logon screen.
- Revert (`1a`–`1e`): `UFCAdmin` removed → RID 500 renamed back to
  `Administrator` → enabled → visible → password expiry restored.
- Stage 5 also verifies the D:\ checkbox state "Replace all child object
  permission entries with inheritable permission entries from this object":
  the root must carry an inheritable Everyone Full Control ACE and every child
  object must have **zero explicit ACEs** (all inherited). Apply enforces this
  with `icacls D:\ /reset /T`.

## Parameters

### Applychanges.ps1

| Parameter | Default | Description |
|-----------|---------|-------------|
| `-AdminPassword` | `Pass@!23` | Password for `UFCAdmin` and `UTIPCAdmin` (stored in plaintext in the script). |
| `-NewPartitionLetter` | `D` | Drive letter for the new partition. |
| `-WifiSsid` | `UTI-Board` | SSID of the hidden WiFi network. |
| `-WifiPassword` | `tuKy@b01r@#@#@!` | WPA2-PSK passphrase (stored in plaintext). |
| `-ConnectWifi` | off | Connect to the WiFi network after adding its profile. |
| `-Yes` | off | Skip the Y/N confirmation prompt (also self-elevates to admin). |

### Install-apps.ps1 (optional)

Run by itself (never called by apply/revert). Asks Y/N, then downloads the
**official vendor installers** with `Invoke-WebRequest` and installs them
**silently** — no winget or package manager:

| App | Source URL | Silent command |
|-----|------------|----------------|
| Google Chrome | `https://dl.google.com/chrome/install/latest/chrome_installer.exe` | `chrome_installer.exe /S` |
| Adobe Acrobat Reader | `https://download.adobe.com/pub/adobe/reader/win/Acroreadlatest/AcroRead.msi` | `msiexec /i AcroRead.msi /quiet /norestart` |
| Zoom | `https://download.zoom.us/download/ZoomInstallerFull.exe` | `ZoomInstallerFull.exe /quiet` |
| TeamViewer | `https://download.teamviewer.com/download/TeamViewer_Setup.exe` | `TeamViewer_Setup.exe /S` |

Downloads go to `%TEMP%\winpowershell-auto-apps`. The script self-elevates and
supports `-Yes` to skip the prompt.

### Revertallchanges.ps1

| Parameter | Default | Description |
|-----------|---------|-------------|
| `-NewPartitionLetter` | `D` | Drive letter of the partition to delete. |
| `-WifiSsid` | `UTI-Board` | SSID of the WiFi profile to remove. |

## Skills

Both scripts were authored using the `powershell-master` skill from
[JosiahSiegel/claude-plugin-marketplace](https://github.com/josiahsiegel/claude-plugin-marketplace).
See [Skills.md](Skills.md) for install/verify commands, the skill references
used, and how the skill shaped both scripts.

Quick install (from the parent projects directory):

```sh
npx skills add https://github.com/josiahsiegel/claude-plugin-marketplace --skill powershell-master -a opencode -y
```

The skill is installed to `../.agents/skills/powershell-master` and tracked in
`../skills-lock.json`. It was installed manually with the `npx` command above;
**the scripts never install skills — they only verify presence**. The skill
is intentionally left installed by the revert script.

## Notes

- Apply/revert require Windows, Windows PowerShell 5.1+ or PowerShell 7+, and an elevated session.
- Transcripts: `%TEMP%\winpowershell-auto-transcript.txt` and
  `%TEMP%\winpowershell-auto-revert-transcript.txt`.
- Passwords are hardcoded in the script — change them before using this on a
  real network, and avoid committing real credentials.
- Irreversible actions: deleted recycle-bin contents and cleared event logs
  cannot be restored by the revert script. Windows Update / SFC may also
  restore protected system files and settings.
- Local Git history: changes are committed on `main` and pushed to `origin`
  when requested.
