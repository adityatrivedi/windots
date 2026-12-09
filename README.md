# WinDots

Windows dotfiles with an XDG-style layout under `$HOME/.config`.

- Links tool configurations with symlinks and requests elevation only when symlink creation requires it.
- Installs packages from a single winget manifest.
- Shares one PowerShell profile across PowerShell 5.x, PowerShell 7.x, and Visual Studio Code.

## Table of contents

- [Quick start](#quick-start)
- [What bootstrap.ps1 does](#what-bootstrapps1-does)
- [Updating](#updating)
- [Repository layout](#repository-layout)
- [Winget manifest](#winget-manifest)
- [Audit and self-test](#audit-and-self-test)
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
- `-Quiet` suppresses informational log output.
- `-WhatIf` and `-Verbose` enable standard PowerShell dry-run and diagnostic output where supported.
- `-Help` or `-?` prints the usage summary and exits.

## What bootstrap.ps1 does

1. Detects whether Developer Mode is enabled and may elevate to enable it.
2. Tests non-admin symlink creation and falls back to an elevated run when `-ElevateLink` is set.
3. Sets `XDG_CONFIG_HOME` to `$HOME/.config` and creates the directory if it is missing.
4. Installs winget via App Installer if winget is not present.
5. Installs packages listed in `packages\windows-winget.json` and skips packages that are already installed.
6. Installs the `PSReadLine` and `CompletionPredictor` PowerShell modules in the current-user scope.
7. Creates PowerShell profile stubs that dot-source `.config\powershell\profile.ps1`.
8. Creates symlinks from `.config\*` into `$HOME/.config\*`, and adds an include entry in `%USERPROFILE%\.gitconfig` pointing to `$HOME/.config/git/config`.
9. Runs `self-test.ps1` when `-Verify` is passed.
10. Leaves `audit.ps1` available to check package drift later.

## Updating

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
| `bin\bootstrap.ps1` | Runs the full setup flow. Supports `-ElevateLink`, `-Verify`, and `-Quiet`. |
| `bin\install.ps1` | Installs packages and fonts from `packages\windows-winget.json`. |
| `bin\modules.ps1` | Installs required PowerShell modules in the current-user scope. |
| `bin\link.ps1` | Creates symlinks in `$HOME/.config` for every entry in `.config\`. |
| `bin\profile-setup.ps1` | Writes PowerShell profile stubs that dot-source the central profile. |
| `bin\self-test.ps1` | Verifies symlinks, packages, PowerShell modules, and profile stubs after setup. |
| `bin\audit.ps1` | Compares installed packages against `packages\windows-winget.json` and outputs a table or JSON. |
| `bin\revert.ps1` | Removes links, stubs, or theme changes selectively or with `-All`. Supports `-WhatIf`. |
| `bin\wt-theme.ps1` | Exports and imports Windows Terminal theme settings. |
| `bin\_common.ps1` | Shared logging and helper functions used by the other scripts. |
| `packages\windows-winget.json` | Canonical list of winget package IDs. |
| `packages\windows-terminal-theme.json` | Exported Windows Terminal color schemes, UI themes, and font defaults. |
| `.config\` | Tool configuration files linked into `$HOME/.config`. |

## Winget manifest

`packages\windows-winget.json` accepts entries with an `id`, an optional `scope`, and optional custom source fields:

```json
[
  { "id": "PackageName" },
  { "id": "PackageName2", "scope": "machine" },
  {
    "id": "Superlogical.RexServer",
    "scope": "machine",
    "source": "rex",
    "sourceArg": "https://pkgs.superlogical.com/rex/winget",
    "sourceType": "Microsoft.Rest",
    "installerType": "msi"
  }
]
```

- Entries default to the `user` scope, which does not require elevation.
- Set `"scope": "machine"` for packages that require machine-level installation.
- Set `source`, `sourceArg`, and `sourceType` to register an explicit custom winget source before installing, and set `installerType` when a package requires a specific installer format.
- Edit [packages\windows-winget.json](./packages/windows-winget.json) to add or remove packages.
- Run `.\bin\install.ps1` to install new entries.
- Run `.\bin\audit.ps1` to verify the installed packages match the manifest.

## Audit and self-test

`self-test.ps1` checks symlinks, installed packages, PowerShell modules, and profile stubs. `audit.ps1` checks whether installed packages match `packages\windows-winget.json`.

`audit.ps1` prints a table by default or JSON with `-Json`, and returns one of three exit codes:

- `0` when all manifest packages are installed.
- `1` when packages are missing or drifted.
- `2` when the manifest is invalid or an internal error occurs.

Examples:

```powershell
.\bin\self-test.ps1
.\bin\audit.ps1
.\bin\audit.ps1 -Json | Out-File audit.json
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

The central profile lives at `.config\powershell\profile.ps1`. It sets up four areas:

- Sets `XDG_CONFIG_HOME`, `EDITOR`, and `PAGER`.
- Initializes `starship`, `zoxide`, `eza`, and `bat` when those binaries are on `PATH`.
- Configures Starship, PSReadLine, and CompletionPredictor.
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
