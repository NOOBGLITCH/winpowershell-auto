# Skills

This project uses the `powershell-master` skill from
[JosiahSiegel/claude-plugin-marketplace](https://github.com/josiahsiegel/claude-plugin-marketplace)
for authoring and reviewing both PowerShell scripts:

- `Applychanges.ps1`
- `Revertallchanges.ps1`

The skill provides PowerShell 7+ best practices, cross-platform patterns,
security guidance, CI/CD integration and cmdlet syntax mastery that were used
to structure and harden both scripts.

## Install / verify the skill

The skill is tracked in `../skills-lock.json` and installed to the OpenCode agent
directory at `../.agents/skills/powershell-master`.

To install or reinstall it manually, from the parent directory:

```powershell
npx skills add https://github.com/josiahsiegel/claude-plugin-marketplace --skill powershell-master -a opencode -y
```

Or on Linux/macOS/Termux:

```sh
npx skills add https://github.com/josiahsiegel/claude-plugin-marketplace --skill powershell-master -a opencode -y
```

`Applychanges.ps1` checks for this skill at startup (stage 8) and **only
verifies** it. The scripts never install skills — there is no `-InstallSkills`
parameter and no `npx` call. If the skill is missing, a warning is printed and
stage 8 reports `NOT APPLIED`; install it manually with the command above.

## Skill references applied

| Reference | Used for |
|-----------|----------|
| `references/cross-platform-patterns.md` | Platform detection, `Join-Path` / `[IO.Path]` paths, UTF-8 encoding, full cmdlet names (no aliases). |
| `references/syntax-reference.md` | `#Requires`, `CmdletBinding`, parameter validation, `try/catch`, `Set-StrictMode`, `ForEach-Object`, structured script layout. |
| `references/security-2025.md` | Credential handling, GPO/registry hardening, service hardening, input validation. |

## How the skill shaped the scripts

### Applychanges.ps1

- `#Requires -RunAsAdministrator` (no version lock — works on Windows PowerShell 5.1+ and PowerShell 7+).
- `[CmdletBinding()]` with validated parameters and `Set-StrictMode -Version Latest`.
- Full cmdlet names, `Join-Path` / `GetTempPath()` for files, UTF-8 encoded XML.
- `Write-Section` / `Invoke-Safe` helpers: each task is isolated in `try/catch`
  so one failure does not abort the whole run.
- Transcript logging for auditing.
- Tasks: firewall, accounts, disk C permissions/partition, hidden WiFi profile,
  services.msc, Event Log GPO disable, plus skill verification/install.

### Revertallchanges.ps1

- Mirrors the same structure and conventions as `Applychanges.ps1`.
- Same `#Requires`, strict mode, helpers and transcript approach.
- Reverses every task: firewall, accounts, C:\ ACLs, partition, WiFi profile,
  Event Log services/GPO.

## Viewing the installed skill

The installed skill's instructions live in:

```
../.agents/skills/powershell-master/SKILL.md
```

Load it in OpenCode whenever editing these scripts so the changes follow the
same PowerShell best practices.
