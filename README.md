# WinDots

[![Validate](https://github.com/adityatrivedi/windots/actions/workflows/validate.yml/badge.svg)](https://github.com/adityatrivedi/windots/actions/workflows/validate.yml)

Windows dotfiles with an XDG-style layout under `$HOME/.config`.

- Links tool configurations with symlinks and requests elevation only when symlink creation requires it.
- Installs packages from a single winget manifest.
- Shares one PowerShell profile across PowerShell 5.x, PowerShell 7.x, and Visual Studio Code.

## Table of contents

- [Quick start](#quick-start)
- [What bootstrap.ps1 does](#what-bootstrapps1-does)
- [Git identity](#git-identity)
- [Updating](#updating)
- [Repository layout](#repository-layout)
- [Winget manifest](#winget-manifest)
- [Audit, self-test, and validation](#audit-self-test-and-validation)
- [Revert examples](#revert-examples)
- [PowerShell profile](#powershell-profile)
- [Extending](#extending)
- [Windows Terminal theme](#windows-terminal-theme)
- [License](#license)

## Quick start

Run the remote installer in PowerShell:

```powershell
irm https://raw.githubusercontent.com/adityatrivedi/windots/main/bin/bootstrap.ps1 | iex
```

If you already cloned the repository, run `bootstrap.ps1` from the repository root:

```powershell
.\bin\bootstrap.ps1 -ElevateLink -Verify -Quiet
```

Print usage help and available options:

```powershell
.\bin\bootstrap.ps1 -Help
```

Key flags for `bootstrap.ps1`:

- `-ElevateLink` requests elevation only if non-admin symlink creation fails.
- `-Verify` runs `self-test.ps1` after setup finishes.
- `-GitName` sets the personal Git `user.name` in `$HOME/.config/git/config.local`.
- `-GitEmail` sets the personal Git `user.email` in `$HOME/.config/git/config.local`.
- `-WorkGitEmail` sets the work Git `user.email` in `$HOME/.config/git/config-work.local`.
- `-NonInteractive` skips interactive prompts during bootstrap.
- `-Quiet` suppresses informational log output.
- `-WhatIf` and `-Verbose` enable standard PowerShell dry-run and diagnostic output where supported.
- `-Help` or `-?` prints the usage summary and exits.

## What bootstrap.ps1 does

1. Detects whether Developer Mode is enabled and may elevate to enable it.
2. Tests non-admin symlink creation and falls back to an elevated run when `-ElevateLink` is set.
3. Sets `XDG_CONFIG_HOME` to `$HOME/.config` and creates the directory if it is missing.
4. Installs winget via App Installer if winget is not present.
5. Installs packages listed in `packages\windows-winget.json` and skips packages that are already installed.
6. Installs the `PSReadLine`, `CompletionPredictor`, and `PSFzf` PowerShell modules in the current-user scope.
7. Creates PowerShell profile stubs that dot-source `.config\powershell\profile.ps1`.
8. Creates symlinks from `.config\*` into `$HOME/.config\*`, and adds an include entry in `%USERPROFILE%\.gitconfig` pointing to `$HOME/.config/git/config`.
9. Calls `git-identity.ps1` to configure untracked local Git identity files in `$HOME/.config/git`.
10. Runs `self-test.ps1` when `-Verify` is passed.
11. Writes timestamped run logs to `%LOCALAPPDATA%\windots\logs`.
12. Leaves `audit.ps1` available to check package drift later.

## Git identity

Tracked `.config\git\config` contains no email addresses. It includes `~/.config/git/config.local` for personal repositories and `~/.config/git/config-work.local` for repositories under `q:/` and `~/src/`. Both `.local` files stay ignored by Git, while `.config\git\config.local.example` and `.config\git\config-work.local.example` remain tracked as templates.

Run `bin\git-identity.ps1` to create or update the local identity files:

```powershell
.\bin\git-identity.ps1 -GitName "Your Name" -GitEmail "you@example.com" -WorkGitEmail "you@company.com"
```

`bin\git-identity.ps1` accepts `-GitName`, `-GitEmail`, `-WorkGitEmail`, `-WorkGitName`, `-TargetConfigDir`, `-NonInteractive`, `-Force`, `-Quiet`, and `-WhatIf`. CLI parameters take precedence over the `WINDOTS_GIT_NAME`, `WINDOTS_GIT_EMAIL`, `WINDOTS_WORK_GIT_EMAIL`, and `WINDOTS_WORK_GIT_NAME` environment variables. In an interactive shell without arguments, the script prompts for each value. In a non-interactive shell without arguments, the script exits `0` and prints the setup commands without hanging. Existing `config.local` files stay untouched unless you pass `-Force`.

For remote installs with `irm | iex`, export the environment variables before running the bootstrap command:

```powershell
$env:WINDOTS_GIT_NAME = "Your Name"
$env:WINDOTS_GIT_EMAIL = "you@example.com"
$env:WINDOTS_WORK_GIT_EMAIL = "you@company.com"
irm https://raw.githubusercontent.com/adityatrivedi/windots/main/bin/bootstrap.ps1 | iex
```

## Updating

To update installed packages, plugins, and caches without running a full bootstrap, run `bin\update.ps1`:

```powershell
.\bin\update.ps1
```

`update.ps1` upgrades installed manifest packages with winget, runs `nvim --headless "+Lazy! sync" +qa`, and clears `%LOCALAPPDATA%\windots-cache` so cached Starship and zoxide scripts regenerate. Pass `-WhatIf` to preview each step, or pass `-SkipPackages`, `-SkipNvim`, or `-SkipCacheClear` to skip individual steps.

If you installed with the remote command, re-run it. It downloads the latest archive, overwrites `~/.dotfiles`, and re-runs `bootstrap.ps1`:

```powershell
irm https://raw.githubusercontent.com/adityatrivedi/windots/main/bin/bootstrap.ps1 | iex
```

If you cloned the repository, pull the latest commits and re-run `bootstrap.ps1`:

```powershell
git pull; .\bin\bootstrap.ps1 -ElevateLink -Verify
```

## Repository layout

| Path | Purpose |
| --- | --- |
| `bin\bootstrap.ps1` | Runs the full setup flow and writes logs to `%LOCALAPPDATA%\windots\logs`. Supports `-ElevateLink`, `-Verify`, `-GitName`, `-GitEmail`, `-WorkGitEmail`, `-NonInteractive`, and `-Quiet`. |
| `bin\install.ps1` | Installs packages and fonts from `packages\windows-winget.json`. |
| `bin\update.ps1` | Upgrades installed manifest packages, syncs Neovim plugins, and clears the shell init cache. Supports `-WhatIf`. |
| `bin\modules.ps1` | Installs required PowerShell modules in the current-user scope. |
| `bin\link.ps1` | Creates symlinks in `$HOME/.config` for every entry in `.config\`. |
| `bin\git-identity.ps1` | Writes untracked personal and work Git identity files in `$HOME/.config/git`. Supports CLI parameters, `WINDOTS_GIT_*` environment variables, interactive prompts, `-NonInteractive`, `-Force`, and `-WhatIf`. |
| `bin\profile-setup.ps1` | Writes PowerShell profile stubs that dot-source the central profile. |
| `bin\self-test.ps1` | Verifies symlink capability, config links, `XDG_CONFIG_HOME`, Git config include, Git local identity, bat ProgramData link, Windows Terminal theme, packages, PowerShell modules, and profile stubs. |
| `bin\audit.ps1` | Compares installed packages against `packages\windows-winget.json` and outputs a table or JSON. |
| `bin\revert.ps1` | Removes links, stubs, or theme changes selectively or with `-All`. Supports `-WhatIf`. |
| `bin\wt-theme.ps1` | Exports and imports Windows Terminal theme settings. |
| `bin\_common.ps1` | Shared logging and helper functions used by the other scripts. |
| `tests\Validate.ps1` | Runs PowerShell 5.1 and 7 syntax checks, `PSScriptAnalyzer`, and the Pester 5 test suite. |
| `packages\windows-winget.json` | Canonical list of winget package IDs. |
| `packages\windows-terminal-theme.json` | Exported Windows Terminal color schemes, UI themes, and font defaults. |
| `.config\` | Tool configuration files linked into `$HOME/.config`. |

## Winget manifest

`packages\windows-winget.json` accepts entries with an `id` and optional `scope`, `command`, and custom source fields:

```json
[
  { "id": "PackageName", "command": "tool" },
  { "id": "PackageName2", "scope": "machine" },
  {
    "id": "Superlogical.RexServer",
    "scope": "machine",
    "source": "rex",
    "sourceArg": "https://pkgs.superlogical.com/rex/winget",
    "sourceType": "Microsoft.Rest",
    "installerType": "msi",
    "command": "rex"
  }
]
```

- Entries default to the `user` scope, which does not require elevation.
- Set `"scope": "machine"` for packages that require machine-level installation.
- Set `"command"` to the binary name for CLI tools so `install.ps1`, `audit.ps1`, and `self-test.ps1` detect installations on `PATH` outside winget.
- Set `source`, `sourceArg`, and `sourceType` to register an explicit custom winget source before installing, and set `installerType` when a package requires a specific installer format.
- Edit [packages\windows-winget.json](./packages/windows-winget.json) to add or remove packages.
- Run `.\bin\install.ps1` to install new entries.
- Run `.\bin\audit.ps1` to verify the installed packages match the manifest.

## Audit, self-test, and validation

`self-test.ps1` runs eleven checks against the local setup:

- `SymlinkCapability` tests whether the session can create symlinks.
- `ConfigLinks` verifies that every directory in `.config\` links from `$HOME/.config` to the repository target.
- `XdgConfigHome` verifies that the user `XDG_CONFIG_HOME` environment variable is set and points to an existing directory.
- `GitConfigInclude` verifies that `%USERPROFILE%\.gitconfig` includes `~/.config/git/config`.
- `GitIdentityConfigured` warns when `$HOME/.config/git/config.local` is missing or still contains a placeholder email.
- `ProgramDataBatConfig` warns when `%USERPROFILE%\.config\bat\config` exists and `C:\ProgramData\bat\config` is not a symlink.
- `WindowsTerminalTheme` warns when Windows Terminal `settings.json` is missing a scheme or theme from `packages\windows-terminal-theme.json`.
- `WingetAvailable` warns when `winget` is not on `PATH`.
- `PackagesInstalled` checks every package in `packages\windows-winget.json`.
- `ModulesInstalled` checks `PSReadLine`, `CompletionPredictor`, and `PSFzf`.
- `ProfileStub` checks that a PowerShell or WindowsPowerShell profile stub exists.

`audit.ps1` checks whether installed packages match `packages\windows-winget.json`. When a package is absent from winget but its `"command"` binary is on `PATH`, `audit.ps1` reports the status as `External` and passes unless the entry pins an expected version. It prints a table by default or JSON with `-Json`, and it returns one of three exit codes:

- `0` when all manifest packages are installed or available as `External`.
- `1` when packages are missing or drifted.
- `2` when the manifest is invalid or an internal error occurs.

`tests\Validate.ps1` parses all PowerShell scripts in both PowerShell 7 and Windows PowerShell 5.1, runs `PSScriptAnalyzer`, and executes the Pester 5 test suite. Pass `-IncludeLive` to run tests that inspect the local machine.

Examples:

```powershell
.\bin\self-test.ps1
.\bin\audit.ps1
.\bin\audit.ps1 -Json | Out-File audit.json
pwsh -NoProfile -File .\tests\Validate.ps1
pwsh -NoProfile -File .\tests\Validate.ps1 -IncludeLive
```

## Revert examples

Preview a full cleanup without making changes:

```powershell
.\bin\revert.ps1 -All -WhatIf
```

Run a full cleanup:

```powershell
.\bin\revert.ps1 -All
```

Remove only the `.config` symlinks:

```powershell
.\bin\revert.ps1 -RemoveLinks
```

## PowerShell profile

The central profile lives at `.config\powershell\profile.ps1`. It sets up five areas:

- Sets `XDG_CONFIG_HOME`, `EDITOR`, and `PAGER`.
- Initializes `starship`, `zoxide`, `eza`, and `bat` when those binaries are on `PATH`.
- Sets `FZF_DEFAULT_COMMAND`, `FZF_CTRL_T_COMMAND`, and `FZF_ALT_C_COMMAND` using `fd` when `fd` is on `PATH` and those variables are unset.
- Configures Starship, PSReadLine, CompletionPredictor, and PSFzf (`Ctrl+T` for files, `Ctrl+R` for history).
- Defines a guarded module import helper and a profile reload helper.

The Documents profile stubs dot-source `.config\powershell\profile.ps1`. Running `.\bin\revert.ps1` removes those stubs.

## Extending

- To add a tool configuration, place it under `.config\<tool>` and run `.\bin\link.ps1 -Force`.
- To add a package, edit `packages\windows-winget.json`, run `.\bin\install.ps1`, and verify with `.\bin\audit.ps1`.
- To add shell startup logic, add a guarded `Initialize-*` function to `.config\powershell\profile.ps1` so missing tools do not break startup.

## Windows Terminal theme

`bootstrap.ps1` imports Windows Terminal color schemes, UI themes, and default font settings from `packages\windows-terminal-theme.json`.

Export the theme from your current machine:

```powershell
.\bin\wt-theme.ps1 -Export
```

Import the saved theme on another machine:

```powershell
.\bin\wt-theme.ps1 -Import
```

Remove the imported theme from Windows Terminal:

```powershell
.\bin\revert.ps1 -RevertTheme
```

## License

See [LICENSE](./LICENSE) for the full license text.
