# winpowershell-auto

Pure **CMD batch** automation for Windows — **no PowerShell required**.
All scripts are `.cmd` files, work on all Windows versions (XP/7/8/10/11
where the listed native commands exist), ask **Y/N** confirmation, and
self-elevate to Administrator.

> ⚠️ **Warning:** `ApplyChanges.cmd` is highly destructive: it disables the
> firewall and event logging, enables admin accounts with a hardcoded password,
> deletes the recycle bin and opens Remote Desktop. Test in a VM first.

## Files

| File | Purpose |
|------|---------|
| `ApplyChanges.cmd` | Applies all setup tasks (9 stages), asks Y/N, self-elevates, prints verification summary. |
| `RevertChanges.cmd` | Reverses all applied tasks, asks Y/N, self-elevates. |
| `Install-apps.cmd` | Optional: installs ONLY Google Chrome and 7-Zip (official `.exe`, `certutil` download, silent, per-app Y/N). |
| `Verify-d.cmd` | Read-only checker for D:\ inheritance state. |
| `Skills.md` | Documents the `powershell-master` skill (kept for reference; skill check is in `ApplyChanges.cmd`). |
| `README.md` | This documentation. |

## Usage

Double-click any `.cmd` file, answer `Y` to continue, and approve the UAC
prompt if it appears. If UAC does not appear, right-click the file and choose
**Run as administrator**.

**Auto-yes (no prompts):** pass `-y` (also accepts `/y`, `yes`, `y`) to run all
stages automatically:

```cmd
ApplyChanges.cmd -y
RevertChanges.cmd -y
Install-apps.cmd -y
```

Arguments after `-y` are treated as the normal parameters (password, SSID,
WiFi passphrase for ApplyChanges; SSID for RevertChanges).

### Apply changes

```cmd
ApplyChanges.cmd
```

Optional arguments (password, SSID, WiFi passphrase):

```cmd
ApplyChanges.cmd Pass@!23 UTI-Board tuKy@b01r@#@#@!
```

### Revert all changes

```cmd
RevertChanges.cmd
```

Optional: `RevertChanges.cmd UTI-Board`

### Install apps (optional, never run by the other scripts)

```cmd
Install-apps.cmd
```

Installs **only** these two apps (each asks Y/N):

| App | Source URL | Silent command |
|-----|------------|----------------|
| Google Chrome | `https://dl.google.com/tag/s/appguid%3D...%26installdataindex%3Dempty/update2/installers/ChromeSetup.exe` | `ChromeSetup.exe /S` |
| 7-Zip | `https://www.7-zip.org/a/7z2409-x64.exe` | `7z2409-x64.exe /S` |

Downloads go to `%TEMP%\winpowershell-auto-apps`.

### Verify D:

```cmd
Verify-d.cmd
```

## Apply stages (execution order)

| # | Stage | Action |
|---|-------|--------|
| 1 | WiFi | Add hidden WPA2-PSK profile `UTI-Board` (AES) via `netsh wlan add profile` from a generated XML file. |
| 2 | Event Log | Restrict Event Viewer MMC snap-in; set Event Log "Retention" policy for Application/Security/Setup/System; disable EventLog/Wecsvc/EventSystem/Wdi* services; clear all logs with `wevtutil`. |
| 3 | Firewall | `netsh advfirewall set allprofiles state off`; disable `MpsSvc` via `sc.exe` and registry `Start=4`. |
| 4 | Remote Access | Enable RDP (`fDenyTSConnections=0`) and Remote Assistance (`fAllowToGetHelp=1`); set services Automatic and open firewall rule groups. |
| 5 | Disk | Ask size in GB (default = half of C: free space); C: owner=Everyone + Full Control; shrink C: by that size; create/format NTFS `D:` labelled `Data`; D: owner=Everyone + Full Control and `icacls D:\ /reset /T` (tick "Replace all child object permission entries with inheritable entries"). Under `-y`, default size is used. |
| 6 | Explorer | Hide protected OS files (`ShowSuperHidden=0`); delete `%SystemDrive%\$RECYCLE.BIN`. |
| 7 | services.msc | Open the Services console. |
| 8 | Skills | Verify only that `powershell-master/SKILL.md` exists — no installation. |
| 9 | Users | Create/update `UFCAdmin`, add to Administrators; rename built-in Administrator (RID 500) to `UTIPCAdmin`; set password `Pass@!23`, never expires; both enabled and visible. |
| 10 | Classic menu | Enable the Windows 11 classic (full) right-click menu via `HKCU\Software\Classes\CLSID\{86ca1aa0-...}\InprocServer32`. Restart Explorer or sign out to apply. |

Note: gpedit.msc reads `Registry.pol`, not only the live registry. The live
policy values are set here; gpedit may still show "Not Configured" until a
policy refresh.

## Revert stages (reverse order)

1. Remove `UFCAdmin`; rename `UTIPCAdmin` back to `Administrator`, enable it, un-hide it, restore password expiry.
2. Skills — no-op.
3. services.msc — no-op.
4. Explorer — restore `Hidden=2`, `ShowSuperHidden=0`.
5. Disk — remove Everyone grants and reset ownership on C:\ and D:\; the D: partition is left intact.
6. Remote Access — disable RDP and Remote Assistance.
7. Firewall — re-enable all profiles and `MpsSvc`.
8. Event Log — remove restrictions/policy; restore services to Automatic and start them.
9. WiFi — remove the hidden profile.
10. Classic menu — remove the Windows 11 classic-menu registry key (restore default).

## Notes

- All scripts are plain `.cmd` using native commands: `reg`, `net`, `netsh`,
  `sc`, `wevtutil`, `wmic`, `certutil`, `icacls`, `cscript` (for elevation only).
- Self-elevation uses a tiny temporary VBScript via `cscript` — **no PowerShell dependency**.
- Skill check reads `..\.agents\skills\powershell-master\SKILL.md`.
- The `powershell-master` skill documentation lives in `Skills.md`.
- Created by **NOOBGLITCH (JIDNYESH PATIL)** — https://github.com/NOOBGLITCH
