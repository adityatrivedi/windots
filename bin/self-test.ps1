<#!
.SYNOPSIS
Runs post-bootstrap validation tests.

.DESCRIPTION
Executes a series of idempotent checks (symlink capability, config links, XDG
environment, git config include, git local identity, bat ProgramData link,
Windows Terminal theme, packages, modules, profile stubs) and reports
pass/warn/fail results with exit codes.
#>
[CmdletBinding()]
param(
    [switch]$Quiet,
    [string]$TargetHomePath,
    [string]$TargetDocumentsPath,
    [string]$SettingsPath,
    [string]$GitLocalConfigPath,
    [switch]$SkipPackages,
    [switch]$SkipModules
)
############################################################
# Initialization
############################################################
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
Initialize-DotfilesLogging -Quiet:$Quiet

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$repoConfig = Join-Path -Path $repoRoot -ChildPath '.config'
$homePath = if ($TargetHomePath) { $TargetHomePath } else { $HOME }
$homeConfig = Join-Path -Path $homePath -ChildPath '.config'
$docsPath = if ($TargetDocumentsPath) {
    $TargetDocumentsPath
}
elseif ($TargetHomePath) {
    Join-Path -Path $homePath -ChildPath 'Documents'
}
else {
    Get-DocumentsPath
}

$script:fail = New-Object 'System.Collections.Generic.List[string]'
$script:warn = New-Object 'System.Collections.Generic.List[string]'

############################################################
# Functions
############################################################
function Test-Step {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ScriptBlock]$Block,
        [switch]$WarnOnFail
    )
    try { & $Block | Out-Null; Write-Ok "${Name}: PASS" }
    catch {
        if ($WarnOnFail) {
            $script:warn.Add("${Name}: $($_.Exception.Message)"); Write-Warn "${Name}: WARN - $($_.Exception.Message)"
        }
        else {
            $script:fail.Add("${Name}: $($_.Exception.Message)"); Write-Err "${Name}: FAIL - $($_.Exception.Message)"
        }
    }
}

function ConvertTo-NormalizedPath {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$BaseDir
    )
    $p = $Path
    if ($p.StartsWith('\\?\UNC\', [System.StringComparison]::OrdinalIgnoreCase)) {
        $p = '\\' + $p.Substring(8)
    }
    elseif ($p.StartsWith('\\?\', [System.StringComparison]::Ordinal)) {
        $p = $p.Substring(4)
    }
    if ($BaseDir -and -not [System.IO.Path]::IsPathRooted($p)) {
        $p = Join-Path -Path $BaseDir -ChildPath $p
    }
    try {
        $p = [System.IO.Path]::GetFullPath($p)
    }
    catch {
        $p = $p.Replace('/', '\')
    }
    return $p.TrimEnd('\')
}

function Resolve-WTSettingsPath {
    param([string]$OverridePath)
    if ($OverridePath) {
        if (Test-Path -LiteralPath $OverridePath) { return $OverridePath }
        return $null
    }
    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { return $null }
    $stablePath = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
    if (Test-Path -LiteralPath $stablePath) { return $stablePath }
    $candidates = Get-ChildItem "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal*\LocalState\settings.json" -ErrorAction SilentlyContinue
    if (-not $candidates) { return $null }
    return ($candidates | Select-Object -First 1).FullName
}

############################################################
# Tests
############################################################
# 1 Symlink capability (functional) - if missing but required links already exist, suppress warning
Test-Step 'SymlinkCapability' {
    $g = [guid]::NewGuid().Guid; $src = Join-Path $env:TEMP "df_st_src_$g"; $ln = Join-Path $env:TEMP "df_st_ln_$g";
    New-Item -ItemType Directory -Path $src -ErrorAction Stop | Out-Null
    $ok = $true
    try { New-Item -ItemType SymbolicLink -Path $ln -Target $src -ErrorAction Stop | Out-Null } catch { $ok = $false } finally { Remove-Item -LiteralPath $ln -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $src -Recurse -Force -ErrorAction SilentlyContinue }
    if (-not $ok) {
        # Check if repo links are already present; if so treat as pass (no need for further capability now)
        $missing = @()
        if (Test-Path -LiteralPath $repoConfig) {
            if (Test-Path -LiteralPath $homeConfig) {
                Get-ChildItem -LiteralPath $repoConfig -Directory | ForEach-Object {
                    $dst = Join-Path -Path $homeConfig -ChildPath $_.Name
                    if (-not (Test-Path -LiteralPath $dst)) { $missing += $_.Name }
                }
            }
            else {
                $missing += '.config'
            }
        }
        if ($missing.Count -gt 0) { throw 'Administrator privilege required for this operation.' }
    }
} -WarnOnFail

# 2 Winget available
if (-not $SkipPackages) {
    Test-Step 'WingetAvailable' {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw 'winget command not found' }
    } -WarnOnFail
}

# 3 Packages installed (includes font)
if (-not $SkipPackages) {
    Test-Step 'PackagesInstalled' {
        $pkgFile = Join-Path -Path $repoRoot -ChildPath 'packages\windows-winget.json'
        $pkgs = @(Get-WingetManifest -Path $pkgFile)
        $snapshots = Get-WingetSnapshots -Sources @($pkgs | ForEach-Object { $_.Source })
        foreach ($pkg in $pkgs) {
            $snap = if ($snapshots.ContainsKey($pkg.Source)) { $snapshots[$pkg.Source] } else { '' }
            if (-not (Test-WingetPackageInSnapshot -Id $pkg.Id -Snapshot $snap)) {
                if (Test-ExternalCommandAvailable -Command $pkg.Command) {
                    continue
                }
                throw "Missing package: $($pkg.Id)"
            }
        }
    }
}

# 4 PS Modules (fallback to InstalledModule if ListAvailable misses it)
if (-not $SkipModules) {
    Test-Step 'ModulesInstalled' {
        foreach ($m in 'PSReadLine', 'CompletionPredictor', 'PSFzf') {
            $list = Get-Module -ListAvailable -Name $m -ErrorAction SilentlyContinue
            if (-not $list) {
                $inst = Get-InstalledModule -Name $m -ErrorAction SilentlyContinue
                if (-not $inst) { throw "Missing module: $m" }
            }
        }
    }
}

# 5 Profile stub
Test-Step 'ProfileStub' {
    $p1 = Join-Path -Path $docsPath -ChildPath 'PowerShell\Microsoft.PowerShell_profile.ps1'
    $p2 = Join-Path -Path $docsPath -ChildPath 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'
    if (-not (Test-Path -LiteralPath $p1) -and -not (Test-Path -LiteralPath $p2)) { throw 'No profile stubs found' }
}

# 6 Config directory symlinks
Test-Step 'ConfigLinks' {
    if (-not (Test-Path -LiteralPath $repoConfig -PathType Container)) {
        throw "Repository .config directory not found: $repoConfig"
    }
    if (-not (Test-Path -LiteralPath $homeConfig -PathType Container)) {
        throw "Home .config directory not found: $homeConfig"
    }
    $issues = New-Object 'System.Collections.Generic.List[string]'
    $repoDirs = @(Get-ChildItem -LiteralPath $repoConfig -Directory)
    foreach ($dir in $repoDirs) {
        $dst = Join-Path -Path $homeConfig -ChildPath $dir.Name
        $item = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
        if ($null -eq $item) {
            $issues.Add("$($dir.Name): missing at $dst")
            continue
        }
        if (-not ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            $issues.Add("$($dir.Name): not a reparse point ($dst)")
            continue
        }
        $expected = ConvertTo-NormalizedPath -Path $dir.FullName
        $targets = @($item.Target | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        $matched = $false
        $normTargets = New-Object 'System.Collections.Generic.List[string]'
        foreach ($t in $targets) {
            $norm = ConvertTo-NormalizedPath -Path ([string]$t) -BaseDir $homeConfig
            $normTargets.Add($norm)
            if ($norm -ieq $expected) {
                $matched = $true
                break
            }
        }
        if (-not $matched) {
            $actualDesc = if ($normTargets.Count -gt 0) { $normTargets -join ', ' } else { '<empty>' }
            $issues.Add("$($dir.Name): target mismatch (expected '$expected', got '$actualDesc')")
        }
    }
    if ($issues.Count -gt 0) {
        throw ($issues -join '; ')
    }
}

# 7 XDG_CONFIG_HOME (user-scope environment variable; skipped when -TargetHomePath is passed for isolated testing)
if ([string]::IsNullOrWhiteSpace($TargetHomePath)) {
    Test-Step 'XdgConfigHome' {
        $xdg = [Environment]::GetEnvironmentVariable('XDG_CONFIG_HOME', 'User')
        if ([string]::IsNullOrWhiteSpace($xdg)) {
            throw 'User-scope XDG_CONFIG_HOME is not set'
        }
        if (-not (Test-Path -LiteralPath $xdg -PathType Container)) {
            throw "User-scope XDG_CONFIG_HOME directory does not exist: $xdg"
        }
    }
}

# 8 Git config include
Test-Step 'GitConfigInclude' {
    $gitconfig = Join-Path -Path $homePath -ChildPath '.gitconfig'
    if (-not (Test-Path -LiteralPath $gitconfig -PathType Leaf)) {
        throw "Git config not found: $gitconfig"
    }
    $content = Get-Content -Raw -LiteralPath $gitconfig -ErrorAction Stop
    if ([string]::IsNullOrEmpty($content) -or ($content -notmatch '(?im)^\s*\[include\]\r?\n(?:(?!^\s*\[)[^\r\n]*\r?\n)*?\s*path\s*=\s*~/.config/git/config\s*$')) {
        throw "Missing ~/.config/git/config [include] block in $gitconfig"
    }
}

# 9 Git local identity configured
Test-Step 'GitIdentityConfigured' {
    $gitLocal = if ($GitLocalConfigPath) {
        $GitLocalConfigPath
    }
    else {
        Join-Path -Path $homePath -ChildPath '.config\git\config.local'
    }
    if (-not (Test-Path -LiteralPath $gitLocal -PathType Leaf)) {
        throw "Local Git identity not found: $gitLocal (run .\bin\git-identity.ps1)"
    }
    $content = Get-Content -Raw -LiteralPath $gitLocal -ErrorAction Stop
    $match = [regex]::Match($content, '(?im)^\s*email\s*=\s*(?<email>.+?)\s*$')
    if (-not $match.Success) {
        throw "Missing email setting in $gitLocal (run .\bin\git-identity.ps1)"
    }
    $email = $match.Groups['email'].Value.Trim().Trim('"', "'")
    if ([string]::IsNullOrWhiteSpace($email) -or $email -ieq 'you@example.com' -or $email -ieq 'you@company.com') {
        throw "Placeholder email found in $gitLocal (run .\bin\git-identity.ps1)"
    }
} -WarnOnFail

# 10 ProgramData bat config symlink (skipped when -TargetHomePath is explicitly passed for isolated testing)
if ([string]::IsNullOrWhiteSpace($TargetHomePath)) {
    Test-Step 'ProgramDataBatConfig' {
        $userBatConfig = Join-Path -Path $homeConfig -ChildPath 'bat\config'
        if (-not (Test-Path -LiteralPath $userBatConfig)) {
            return
        }
        $programDataBat = Join-Path -Path ([Environment]::GetFolderPath('CommonApplicationData')) -ChildPath 'bat\config'
        $batItem = Get-Item -LiteralPath $programDataBat -Force -ErrorAction SilentlyContinue
        if ($null -eq $batItem) {
            throw "ProgramData bat config not found: $programDataBat"
        }
        if (-not ($batItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            throw "ProgramData bat config is not a symlink: $programDataBat"
        }
    } -WarnOnFail
}

# 11 Windows Terminal theme entries present in settings.json
Test-Step 'WindowsTerminalTheme' {
    $wtSettings = Resolve-WTSettingsPath -OverridePath $SettingsPath
    if (-not $wtSettings) {
        return
    }
    $themeFile = Join-Path -Path $repoRoot -ChildPath 'packages\windows-terminal-theme.json'
    if (-not (Test-Path -LiteralPath $themeFile)) {
        throw "Theme manifest not found: $themeFile"
    }
    $theme = Get-Content -Raw -LiteralPath $themeFile -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    $settings = Get-Content -Raw -LiteralPath $wtSettings -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop

    $settingsSchemeNames = @()
    if ($settings.PSObject.Properties['schemes'] -and $null -ne $settings.schemes) {
        $settingsSchemeNames = @($settings.schemes | ForEach-Object { $_.name })
    }
    $settingsThemeNames = @()
    if ($settings.PSObject.Properties['themes'] -and $null -ne $settings.themes) {
        $settingsThemeNames = @($settings.themes | ForEach-Object { $_.name })
    }

    $missing = New-Object 'System.Collections.Generic.List[string]'
    if ($theme.PSObject.Properties['schemes'] -and $null -ne $theme.schemes) {
        foreach ($s in @($theme.schemes)) {
            if ($settingsSchemeNames -notcontains $s.name) {
                $missing.Add("scheme '$($s.name)'")
            }
        }
    }
    if ($theme.PSObject.Properties['themes'] -and $null -ne $theme.themes) {
        foreach ($t in @($theme.themes)) {
            if ($settingsThemeNames -notcontains $t.name) {
                $missing.Add("theme '$($t.name)'")
            }
        }
    }

    if ($missing.Count -gt 0) {
        throw ("Missing Windows Terminal entries in ${wtSettings}: " + ($missing -join ', '))
    }
} -WarnOnFail

############################################################
# Summary / Exit
############################################################
if ($script:fail.Count -gt 0) {
    Write-Err "Self-test failed: $($script:fail.Count) issue(s)."; $script:fail | ForEach-Object { Write-Err $_ }
    if ($script:warn.Count -gt 0) { Write-Warn "Warnings: $($script:warn.Count)"; $script:warn | ForEach-Object { Write-Warn $_ } }
    exit 1
}
else {
    if ($script:warn.Count -gt 0) {
        Write-Ok 'Self-test passed with warnings.'; $script:warn | ForEach-Object { Write-Warn $_ }
    }
    else { Write-Ok 'All self-tests passed.' }
    exit 0
}
