<#!
.SYNOPSIS
Reverts prior dotfiles setup actions selectively or entirely.

.DESCRIPTION
Supports granular removal of links, packages, profile stubs, modules, environment
variables, and extracted repo copy. Use -All to perform every revert action.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$Quiet,
    [switch]$RemoveLinks,
    [switch]$UninstallPackages,
    [switch]$RemoveProfiles,
    [switch]$UninstallModules,
    [switch]$ResetEnv,
    [switch]$RevertTheme,
    [switch]$RemoveRepo,
    [switch]$All,
    [string]$TargetHomePath,
    [string]$SettingsPath,
    [string]$ManifestPath
)
############################################################
# Initialization
############################################################

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
Initialize-DotfilesLogging -Quiet:$Quiet

$repoRoot = Split-Path $PSScriptRoot -Parent
$repoConfig = Join-Path $repoRoot '.config'
$baseHome = if ($TargetHomePath) { $TargetHomePath } else { $HOME }
$homeConfig = Join-Path $baseHome '.config'

############################################################
# Functions
############################################################
function Remove-GitConfigInclude {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param(
        [Parameter(Mandatory)][string]$HomePath
    )
    $gitconfig = Join-Path -Path $HomePath -ChildPath '.gitconfig'
    if (-not (Test-Path -LiteralPath $gitconfig)) { return }
    try {
        $raw = Get-Content -Raw -LiteralPath $gitconfig -ErrorAction Stop
    }
    catch {
        Write-Warn "Unable to read ${gitconfig}: $($_.Exception.Message)"
        return
    }
    if ([string]::IsNullOrEmpty($raw) -or ($raw -notmatch '(?im)^\s*path\s*=\s*~/.config/git/config\s*$')) {
        return
    }

    $lines = @($raw -split "`r?`n")
    # Drop trailing empty element created by final newline before rejoining
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') {
        $lines = if ($lines.Count -gt 1) { $lines[0..($lines.Count - 2)] } else { @() }
    }

    $out = New-Object 'System.Collections.Generic.List[string]'
    $modified = $false
    $i = 0
    while ($i -lt $lines.Count) {
        $line = $lines[$i]
        if ($line -match '^\s*\[include\]\s*$') {
            $header = $line
            $sectionBody = New-Object 'System.Collections.Generic.List[string]'
            $i++
            while ($i -lt $lines.Count -and $lines[$i] -notmatch '^\s*\[') {
                if ($lines[$i] -match '^\s*path\s*=\s*~/.config/git/config\s*$') {
                    $modified = $true
                }
                else {
                    $sectionBody.Add($lines[$i])
                }
                $i++
            }
            $hasRemainingEntries = $false
            foreach ($b in $sectionBody) {
                if (-not [string]::IsNullOrWhiteSpace($b) -and $b -notmatch '^\s*[#;]') {
                    $hasRemainingEntries = $true
                    break
                }
            }
            if ($hasRemainingEntries) {
                $out.Add($header)
                foreach ($b in $sectionBody) { $out.Add($b) }
            }
            else {
                # Trim a single blank separator line preceding the removed [include] block
                while ($out.Count -gt 0 -and [string]::IsNullOrWhiteSpace($out[$out.Count - 1])) {
                    $out.RemoveAt($out.Count - 1)
                }
            }
        }
        else {
            $out.Add($line)
            $i++
        }
    }

    if (-not $modified) { return }

    while ($out.Count -gt 0 -and [string]::IsNullOrWhiteSpace($out[$out.Count - 1])) {
        $out.RemoveAt($out.Count - 1)
    }

    if ($PSCmdlet.ShouldProcess($gitconfig, 'Remove windots include from .gitconfig')) {
        if ($out.Count -eq 0) {
            Remove-Item -LiteralPath $gitconfig -Force -Confirm:$false
            Write-Ok "Removed empty $gitconfig after clearing windots include."
        }
        else {
            $newContent = ($out -join "`n") + "`n"
            Write-Utf8NoBomFile -Path $gitconfig -Content $newContent
            Write-Ok "Removed windots include from $gitconfig."
        }
    }
}

function Remove-ProgramDataBatLink {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param(
        [Parameter(Mandatory)][string]$HomePath
    )
    $programDataBat = Join-Path -Path ([Environment]::GetFolderPath('CommonApplicationData')) -ChildPath 'bat\config'
    $batItem = Get-Item -LiteralPath $programDataBat -Force -ErrorAction SilentlyContinue
    if ($null -eq $batItem) { return }
    if (-not ($batItem.LinkType -or ($batItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint))) {
        return
    }
    $expectedTarget = [System.IO.Path]::GetFullPath((Join-Path -Path $HomePath -ChildPath '.config\bat\config')).TrimEnd('\')
    $matchesUserBat = $false
    foreach ($t in @($batItem.Target)) {
        if (-not [string]::IsNullOrWhiteSpace($t)) {
            $normTarget = try { [System.IO.Path]::GetFullPath($t).TrimEnd('\') } catch { $t.TrimEnd('\') }
            if ($normTarget -ieq $expectedTarget) {
                $matchesUserBat = $true
                break
            }
        }
    }
    if (-not $matchesUserBat) { return }

    if ($PSCmdlet.ShouldProcess($programDataBat, 'Remove ProgramData bat config link')) {
        try {
            Remove-ReparsePoint -Path $programDataBat -Item $batItem
            Write-Ok "Removed ProgramData bat config link: $programDataBat."
        }
        catch {
            Write-Warn "Failed to remove ProgramData bat config link ${programDataBat}: $($_.Exception.Message)"
        }
    }
}

function Remove-ConfigLinks {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param()
    if ((Test-Path -LiteralPath $repoConfig) -and (Test-Path -LiteralPath $homeConfig)) {
        Get-ChildItem -Path $repoConfig -Directory | ForEach-Object {
            $name = $_.Name
            $dst = Join-Path $homeConfig $name
            $item = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
            if ($null -ne $item) {
                try {
                    if ($item.LinkType -or ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
                        if ($PSCmdlet.ShouldProcess($dst, 'Remove link/junction')) {
                            Remove-ReparsePoint -Path $dst -Item $item
                            Write-Ok "Removed link: $dst."
                        }
                    }
                    else { Write-Warn "Skipping non-link at $dst." }
                }
                catch { Write-Warn "Failed to inspect or remove ${dst}: $($_.Exception.Message)" }
            }
        }
    }

    Remove-GitConfigInclude -HomePath $baseHome

    # Skip machine-wide ProgramData cleanup when -TargetHomePath is explicitly provided (keeps tests isolated)
    if (-not $TargetHomePath) {
        Remove-ProgramDataBatLink -HomePath $baseHome
    }
}

function Uninstall-Packages {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param()
    $pkgListPath = if ($ManifestPath) {
        if (Test-Path -LiteralPath $ManifestPath) {
            (Resolve-Path -LiteralPath $ManifestPath -ErrorAction Stop).Path
        }
        else {
            $ManifestPath
        }
    }
    else {
        Join-Path $repoRoot 'packages\windows-winget.json'
    }
    if (-not (Test-Path -LiteralPath $pkgListPath)) { Write-Warn 'Package list not found; skipping package uninstall.'; return }
    $pkgs = @(Get-WingetManifest -Path $pkgListPath)
    $snapshots = Get-WingetSnapshots -Sources @($pkgs | ForEach-Object { $_.Source })
    foreach ($pkg in $pkgs) {
        $id = $pkg.Id
        $source = $pkg.Source
        $snap = if ($snapshots.ContainsKey($source)) { $snapshots[$source] } else { '' }

        Write-Info "Attempting to uninstall $id via Winget (source: $source)."
        if (-not (Test-WingetPackageInSnapshot -Id $id -Snapshot $snap)) {
            Write-Ok "Not installed or not detectable: $id."; continue
        }
        if ($PSCmdlet.ShouldProcess($id, 'Uninstall package via Winget')) {
            $uninstallArgs = @('uninstall', '-e', '--id', $id, '--silent', '--accept-source-agreements')
            if ($source -ne 'winget') {
                $uninstallArgs += @('--source', $source)
            }
            $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList $uninstallArgs
            if ($res.ExitCode -eq 0) { Write-Ok "Uninstalled: $id." }
            else { Write-Warn "Unable to uninstall ${id}: $($res.Output)" }
        }
        else { Write-Info "Would uninstall: $id." }
    }
}

function Remove-ProfileStubs {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param()
    $docsDir = if ($TargetHomePath) { Join-Path -Path $baseHome -ChildPath 'Documents' } else { Get-DocumentsPath }
    $paths = @(
        (Join-Path -Path $docsDir -ChildPath 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'),
        (Join-Path -Path $docsDir -ChildPath 'PowerShell\Microsoft.PowerShell_profile.ps1')
    )
    foreach ($p in $paths) {
        if (Test-Path -LiteralPath $p) {
            $content = Get-Content -LiteralPath $p -Raw -ErrorAction SilentlyContinue
            if ($content -match 'Dotfiles profile stub') {
                if ($PSCmdlet.ShouldProcess($p, 'Remove profile stub')) {
                    Remove-Item -LiteralPath $p -Force -Confirm:$false
                    Write-Ok "Removed profile stub: $p."
                }
            }
            else { Write-Warn "Skipping profile (no stub marker): $p." }
        }
    }
}

function Uninstall-Modules {
    [CmdletBinding(SupportsShouldProcess=$true, ConfirmImpact='Medium')]
    param()
    foreach ($m in @('PSFzf', 'CompletionPredictor', 'PSReadLine')) {
        try {
            if ($PSCmdlet.ShouldProcess($m, 'Uninstall module')) {
                Uninstall-Module -Name $m -AllVersions -Force -ErrorAction SilentlyContinue
                Write-Ok "Requested uninstall for module: $m."
            }
        }
        catch { Write-Warn "Failed to uninstall module ${m}: $($_.Exception.Message)" }
    }
}

function Reset-Env {
    [CmdletBinding(SupportsShouldProcess=$true, ConfirmImpact='Low')]
    param()
    try {
        $current = [Environment]::GetEnvironmentVariable('XDG_CONFIG_HOME', 'User')
        $expected = Join-Path $HOME '.config'
        if ($current -and ($current -eq $expected)) {
            if ($PSCmdlet.ShouldProcess('XDG_CONFIG_HOME', 'Clear User environment variable')) {
                [Environment]::SetEnvironmentVariable('XDG_CONFIG_HOME', $null, 'User')
                Write-Ok 'Cleared User environment variable: XDG_CONFIG_HOME.'
            }
        }
        else { Write-Warn 'XDG_CONFIG_HOME not set to the default path or already cleared; leaving unchanged.' }
    }
    catch { Write-Warn "Failed to reset XDG_CONFIG_HOME: $($_.Exception.Message)" }
}

function Remove-Repo {
    [CmdletBinding(SupportsShouldProcess=$true, ConfirmImpact='High')]
    param()
    $dot = Join-Path $HOME '.dotfiles'
    if (Test-Path $dot) {
        if ($PSCmdlet.ShouldProcess($dot, 'Remove extracted dotfiles repo')) {
            Remove-Item -LiteralPath $dot -Recurse -Force -Confirm:$false
            Write-Ok "Removed $dot."
        }
    }
}

function Revert-WTTheme {
    [CmdletBinding(SupportsShouldProcess=$true, ConfirmImpact='Low')]
    param()
    $themeFile = Join-Path $repoRoot 'packages\windows-terminal-theme.json'
    if (-not (Test-Path -LiteralPath $themeFile)) { Write-Info 'No saved theme file; skipping theme revert.'; return }

    $wtSettingsPath = if ($SettingsPath) {
        if (Test-Path -LiteralPath $SettingsPath) { $SettingsPath } else { $null }
    }
    else {
        $stableSettings = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
        if (Test-Path -LiteralPath $stableSettings) {
            $stableSettings
        }
        else {
            $candidates = Get-ChildItem "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal*\LocalState\settings.json" -ErrorAction SilentlyContinue
            if (-not $candidates) { $null } else { ($candidates | Select-Object -First 1).FullName }
        }
    }
    if (-not $wtSettingsPath) { Write-Info 'Windows Terminal not installed; skipping theme revert.'; return }

    $theme    = ConvertFrom-Jsonc -InputText (Read-Utf8File -Path $themeFile)
    $settings = ConvertFrom-Jsonc -InputText (Read-Utf8File -Path $wtSettingsPath)

    # Remove imported schemes by name
    if ($settings.PSObject.Properties['schemes'] -and $theme.PSObject.Properties['schemes']) {
        $importedNames = @($theme.schemes | ForEach-Object { $_.name })
        $settings.schemes = @($settings.schemes | Where-Object { $_.name -notin $importedNames })
    }
    # Remove imported themes by name
    if ($settings.PSObject.Properties['themes'] -and $theme.PSObject.Properties['themes']) {
        $importedNames = @($theme.themes | ForEach-Object { $_.name })
        $settings.themes = @($settings.themes | Where-Object { $_.name -notin $importedNames })
    }
    # Clear profile defaults set by import
    if ($theme.PSObject.Properties['profileDefaults'] -and $settings.PSObject.Properties['profiles'] -and $settings.profiles.PSObject.Properties['defaults']) {
        $pd = $theme.profileDefaults
        if ($pd.PSObject.Properties['colorScheme'] -and $settings.profiles.defaults.PSObject.Properties['colorScheme']) {
            if ($settings.profiles.defaults.colorScheme -eq $pd.colorScheme) {
                $settings.profiles.defaults.PSObject.Properties.Remove('colorScheme')
            }
        }
        if (
            $pd.PSObject.Properties['font'] -and
            $null -ne $pd.font -and
            $pd.font.PSObject.Properties['face'] -and
            $settings.profiles.defaults.PSObject.Properties['font'] -and
            $null -ne $settings.profiles.defaults.font -and
            $settings.profiles.defaults.font.PSObject.Properties['face'] -and
            $settings.profiles.defaults.font.face -eq $pd.font.face
        ) {
            $settings.profiles.defaults.PSObject.Properties.Remove('font')
        }
    }

    if ($PSCmdlet.ShouldProcess($wtSettingsPath, 'Revert imported Windows Terminal theme')) {
        $timestamp = (Get-Date).ToString('yyyyMMddHHmmss')
        $backupPath = "${wtSettingsPath}.bak.${timestamp}"
        $suffix = 1
        while (Test-Path -LiteralPath $backupPath) {
            $backupPath = "${wtSettingsPath}.bak.${timestamp}.${suffix}"
            $suffix++
        }
        Copy-Item -LiteralPath $wtSettingsPath -Destination $backupPath -Force
        $json = (($settings | ConvertTo-Json -Depth 20) -replace "`r`n", "`n").TrimEnd("`n") + "`n"
        Write-Utf8NoBomFile -Path $wtSettingsPath -Content $json
        Write-Ok 'Reverted Windows Terminal theme.'
    }
}

############################################################
# Execution
############################################################
try {
    if ($All) {
        $RemoveLinks = $true; $UninstallPackages = $true; $RemoveProfiles = $true; $UninstallModules = $true; $ResetEnv = $true; $RevertTheme = $true; $RemoveRepo = $true
    }
    if ($RemoveLinks) { Remove-ConfigLinks }
    if ($UninstallPackages) { Uninstall-Packages }
    if ($RemoveProfiles) { Remove-ProfileStubs }
    if ($UninstallModules) { Uninstall-Modules }
    if ($ResetEnv) { Reset-Env }
    if ($RevertTheme) { Revert-WTTheme }
    if ($RemoveRepo) { Remove-Repo }
    Write-Ok 'Revert completed.'
}
catch {
    Write-Err $_
    exit 1
}
