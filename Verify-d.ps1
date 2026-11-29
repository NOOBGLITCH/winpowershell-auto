<#
.SYNOPSIS
    Read-only verification of the D:\ "Replace all child object permission
    entries with inheritable permission entries from this object" setting.
#>
[CmdletBinding()]
param(
    [string]$DriveLetter = 'D'
)

$root = "${DriveLetter}:\"
$ok = $true

if (-not (Test-Path -LiteralPath $root)) {
    Write-Host "[${DriveLetter}:] drive not present" -ForegroundColor Red
    exit 1
}

$acl = Get-Acl -LiteralPath $root -ErrorAction Stop
$inheritable = @($acl.Access | Where-Object {
    $_.IdentityReference.Value -match 'Everyone' -and
    $_.FileSystemRights -match 'FullControl' -and
    ($_.InheritanceFlags -band [System.Security.AccessControl.InheritanceFlags]::ContainerInherit) -and
    ($_.InheritanceFlags -band [System.Security.AccessControl.InheritanceFlags]::ObjectInherit)
}).Count -gt 0
'Root owner: {0}' -f $acl.Owner
'Inheritable Everyone FullControl ACE on root: {0}' -f $inheritable
if (-not $inheritable) { $ok = $false }

foreach ($child in @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue)) {
    $childAcl = Get-Acl -LiteralPath $child.FullName -ErrorAction SilentlyContinue
    if ($null -eq $childAcl) { continue }
    $explicit = @($childAcl.Access | Where-Object { -not $_.IsInherited }).Count
    '{0}: explicit ACEs = {1}' -f $child.Name, $explicit
    if ($explicit -gt 0) { $ok = $false }
}

if ($ok) {
    Write-Host "`nRESULT: APPLIED - child permissions are inherited from ${DriveLetter}:\ root" -ForegroundColor Green
}
else {
    Write-Host "`nRESULT: NOT APPLIED - run: icacls ${DriveLetter}:\ /reset /T /C /Q" -ForegroundColor Red
}
exit $(if ($ok) { 0 } else { 1 })
