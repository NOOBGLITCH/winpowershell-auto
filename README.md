# winpowershell-auto

Windows PowerShell automation scripts for system setup, with a full revert script.

## Files

| File | Purpose |
|------|---------|
| `applychanges.ps1` | Applies all setup tasks (renamed from `WinPowershellAuto.ps1`). |
| `revertallchanges.ps1` | Reverses every task applied by `applychanges.ps1`. |
| `skills.md` | Documents the `powershell-master` skill used for both scripts, install/verify commands and references. |
| `README.md` | This documentation. |

## Usage

Run from an elevated PowerShell 7+ session.

### Apply changes

```powershell
.\applychanges.ps1
```

With all options:

```powershell
.\applychanges.ps1 `
  -AdminPassword 'Pass@!23' `
  -NewPartitionLetter D `
  -WifiSsid 'UTI-Board' `
  -WifiPassword 'tuKy@b01r@#@#@!' `
  -ConnectWifi `
  -InstallSkills `
  -Verbose
```

### Revert all changes

```powershell
.\revertallchanges.ps1
```

With options:

```powershell
.\revertallchanges.ps1 -NewPartitionLetter D -WifiSsid 'UTI-Board' -Verbose
```

## Tasks applied by applychanges.ps1

1. **Skills** — checks installed OpenCode skills (from `skills-lock.json`, e.g. `powershell-master`); installs missing ones with `-InstallSkills` via `npx skills add ... -a opencode`.
2. **Disable Windows Firewall** — disables all profiles (Domain/Public/Private), stops and disables `MpsSvc`.
3. **Local admin accounts**
   - Create/update `UFCAdmin` (password configurable, never expires) and add to Administrators.
   - Rename built-in Administrator (RID 500) to `UTIPCAdmin` (password configurable, never expires), disable and hide it.
4. **Disk C permissions & partition** — take ownership, grant Everyone Full Control (read/write/all), shrink C: by half and create a data partition.
5. **WiFi (hidden network)** — add non-broadcast WPA2-PSK profile (`UTI-Board`, AES). `-ConnectWifi` connects after adding.
6. **services.msc** — launch the Services console.
7. **Disable Event Log services (GPO)** — restrict Event Viewer MMC snap-in, disable event-log services, clear all logs.

## What revertallchanges.ps1 restores

1. Re-enables Windows Firewall (all profiles + `MpsSvc`).
2. Removes `UFCAdmin`; renames `UTIPCAdmin` back to `Administrator`, enables it, un-hides it, resets password expiry.
3. Removes Everyone/Users ACL grants on `C:\` and resets owner to SYSTEM.
4. Deletes the created data partition (drive letter configurable).
5. Removes the hidden WiFi profile.
6. Re-enables Event Log services, removes the Event Viewer MMC restriction, restores service startup to Automatic.

## Parameters

### applychanges.ps1

| Parameter | Default | Description |
|-----------|---------|-------------|
| `-AdminPassword` | `Pass@!23` | Password for `UFCAdmin` and `UTIPCAdmin`. |
| `-NewPartitionLetter` | `D` | Drive letter for the new half-size partition. |
| `-WifiSsid` | `UTI-Board` | SSID of the hidden WiFi network. |
| `-WifiPassword` | `tuKy@b01r@#@#@!` | WPA2-PSK passphrase. |
| `-ConnectWifi` | off | Connect to the WiFi network after adding its profile. |
| `-InstallSkills` | off | Install any missing skills detected at startup. |

### revertallchanges.ps1

| Parameter | Default | Description |
|-----------|---------|-------------|
| `-NewPartitionLetter` | `D` | Drive letter of the partition to delete. |
| `-WifiSsid` | `UTI-Board` | SSID of the WiFi profile to remove. |

## Skills

Both scripts were authored using the `powershell-master` skill from
[JosiahSiegel/claude-plugin-marketplace](https://github.com/josiahsiegel/claude-plugin-marketplace).
See [skills.md](skills.md) for install/verify commands, the skill references
used, and how the skill shaped both scripts.

Quick install (from the parent projects directory):

```sh
npx skills add https://github.com/josiahsiegel/claude-plugin-marketplace --skill powershell-master -a opencode -y
```

`applychanges.ps1 -InstallSkills` also installs missing skills automatically.

## Notes

- Requires Windows, PowerShell 7+, elevated session.
- Transcripts: `%TEMP%\winpowershell-auto-transcript.txt` and `%TEMP%\winpowershell-auto-revert-transcript.txt`.
- Destructive operations (partitioning, ACLs) should be tested in a VM before production use.
