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

## Tasks applied by applychanges.ps1 (execution order)

1. **WiFi (hidden network)** — add non-broadcast WPA2-PSK profile (`UTI-Board`, AES). `-ConnectWifi` connects after adding.
2. **Event Log** — disable the "Control Event Log behavior when the log file reaches its maximum size" policy for Application/Security/Setup/System, disable event-log services, restrict the Event Viewer MMC snap-in, and clear all logs.
3. **Windows Firewall** — disable all profiles (Domain/Public/Private), stop and disable `MpsSvc` (moved to directly after Event Log).
4. **Remote Access** — enable Remote Desktop (`fDenyTSConnections=0`, `TermService`/`UmRdpService` Automatic) and Remote Assistance (`fAllowToGetHelp=1`), plus their firewall rule groups.
5. **Disk C/D + permissions** — shrink C: by **half of its current free space** (`SizeRemaining / 2`), create and quick-format a new NTFS partition as `D:` (label `Data`); transfer ownership to **Everyone on both C: and D:** and grant Everyone Full Control. On `D:` only, replace all child permission entries with inheritable ones.
6. **File Explorer** — enable "Hide protected operating system files" (`ShowSuperHidden=0`) and delete `C:\$RECYCLE.BIN`.
7. **services.msc** — launch the Services console.
8. **Skills** — verify `powershell-master`; install missing skills with `-InstallSkills` via `npx skills add ... -a opencode`.
9. **Local admin accounts (last)** — create/update `UFCAdmin` and add it to Administrators; rename built-in Administrator (RID 500) to `UTIPCAdmin`. **Both accounts stay enabled and visible.**

## What revertallchanges.ps1 restores (execution order)

1. **Users** — remove `UFCAdmin`; rename `UTIPCAdmin` back to `Administrator`, enable it, un-hide it, reset password expiry.
2. **Skills** — no-op (skill is intentionally left installed); verified.
3. **services.msc** — no-op; verified.
4. **Explorer** — restore `ShowSuperHidden=1` and recreate `C:\$RECYCLE.BIN` (contents cannot be recovered).
5. **Disk/ACL** — remove Everyone/Users grants on `C:\` and `D:\`, restore `C:\` owner to TrustedInstaller (or SYSTEM), then delete the data partition.
6. **Remote Access** — disable Remote Desktop (`fDenyTSConnections=1`) and Remote Assistance (`fAllowToGetHelp=0`), disable their firewall rule groups, restore service startup to Manual.
7. **Firewall** — re-enable all profiles and `MpsSvc` (Automatic + Running).
8. **Event Log** — re-enable services (Automatic + Running), remove the MMC restriction and policy values, restore retention defaults.
9. **WiFi** — remove the hidden WiFi profile.

## Built-in verifier

Both scripts print the stage plan at startup and a **Verification Summary** at the end. Every stage reports `APPLIED` / `NOT APPLIED` (`applychanges.ps1`) or `REVERTED` / `NOT REVERTED` (`revertallchanges.ps1`), with a detail line showing what was checked. Warnings from failed operations are also printed as stages run.

The **user/account stage is verified step by step**:

- Apply (`9a`–`9j`): `UFCAdmin` exists → in Administrators → enabled → password works (real logon test with the configured password) → never expires; RID 500 renamed to `UTIPCAdmin` → password works → never expires → enabled → not hidden from the logon screen.
- Revert (`1a`–`1e`): `UFCAdmin` removed → RID 500 renamed back to `Administrator` → enabled → visible → password expiry restored.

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
