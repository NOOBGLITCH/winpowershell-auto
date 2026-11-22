# winpowershell-auto

Windows PowerShell automation script for system setup tasks.

## Usage

Run from an elevated PowerShell 7+ session:

```powershell
.\WinPowershellAuto.ps1
```

Optional parameters:

```powershell
.\WinPowershellAuto.ps1 -AdminPassword 'Pass@!23' -NewPartitionLetter D -Verbose
```

## Tasks performed

1. Disable Windows Firewall (all profiles).
2. Create local admin `UFCAdmin` and rename/disable built-in Administrator as `UTIPCAdmin`.
3. Grant Everyone Full Control on `C:\` and create a half-size data partition.
4. Configure a hidden WiFi profile (SSID `UTI-Board`, WPA2-PSK).
5. Open `services.msc`.
6. Disable Event Log services via Group Policy and clear event logs.

A transcript is written to `%TEMP%\winpowershell-auto-transcript.txt`.
