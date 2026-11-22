# winpowershell-auto

Windows PowerShell automation script for system setup tasks.

## Usage

Run from an elevated PowerShell 7+ session:

```powershell
.\WinPowershellAuto.ps1
```

Optional parameters:

```powershell
.\WinPowershellAuto.ps1 `
  -AdminPassword 'Pass@!23' `
  -NewPartitionLetter D `
  -WifiSsid 'UTI-Board' `
  -WifiPassword 'tuKy@b01r@#@#@!' `
  -ConnectWifi `
  -Verbose
```

## Tasks performed

1. **Disable Windows Firewall** — disables all profiles (Domain/Public/Private), stops and disables `MpsSvc`.
2. **Local admin accounts**
   - Create/update `UFCAdmin` (password configurable, never expires) and add it to the Administrators group.
   - Rename the built-in Administrator (RID 500) to `UTIPCAdmin` (password configurable, never expires), disable it, and hide it from the logon screen via `SpecialAccounts\UserList`.
3. **Disk C permissions & partition**
   - Take ownership of `C:\`.
   - Grant Everyone Full Control (read/write/all) recursively, plus Users Modify.
   - Shrink `C:` by half its total size and create a new data partition with the configured drive letter.
4. **WiFi (hidden network)** — add a non-broadcast WPA2-PSK profile (SSID `UTI-Board`, AES, no 802.1X). Optional `-ConnectWifi` connects after adding.
5. **services.msc** — launch the Services console.
6. **Disable Event Log services (GPO)** — restrict the Event Viewer MMC snap-in via policy registry, disable event-log-related services (`EventLog`, `Wecsvc`, `EventSystem`, `WdiServiceHost`, `WdiSystemHost`), and clear all event logs.

## Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `-AdminPassword` | `Pass@!23` | Password applied to `UFCAdmin` and `UTIPCAdmin`. |
| `-NewPartitionLetter` | `D` | Drive letter for the new half-size data partition. |
| `-WifiSsid` | `UTI-Board` | SSID of the hidden WiFi network to configure. |
| `-WifiPassword` | `tuKy@b01r@#@#@!` | WPA2-PSK passphrase for the hidden WiFi network. |
| `-ConnectWifi` | off | Connect to the configured WiFi network after adding its profile. |

## Notes

- Requires Windows, PowerShell 7+, and an elevated session.
- A transcript is written to `%TEMP%\winpowershell-auto-transcript.txt`.
- Destructive operations (partitioning, ACL changes) should be tested in a VM first.
