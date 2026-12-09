<#!
.SYNOPSIS
Installs packages listed in packages/windows-winget.json via winget.

.DESCRIPTION
Reads the manifest (array of package objects with ID and optional scope) and performs
idempotent installations, preferring user scope unless scope is explicitly set to "machine".
Skips already installed packages using a cached 'winget list' snapshot to reduce overhead.
Safe for repeated runs and provides concise logging.
#>
[CmdletBinding()]
param(
    [switch]$Quiet
)
############################################################
# Initialization
############################################################
$PSDefaultParameterValues = @{}
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\_common.ps1"
if ($Quiet) { $Global:DOTFILES_QUIET = $true }

############################################################
# Data / Manifest Load
############################################################
$wingetPkgs = Get-Content -Raw -Path (Join-Path $PSScriptRoot '..\packages\windows-winget.json') | ConvertFrom-Json

# Capture a snapshot of installed packages. We'll refresh this after each install to avoid stale checks.
function Refresh-WingetListCache {
    try {
        $Global:__DOTFILES_WINGET_LIST_CACHE = winget list --accept-source-agreements 2>$null | Out-String
    }
    catch { $Global:__DOTFILES_WINGET_LIST_CACHE = '' }
}
Refresh-WingetListCache

############################################################
# Functions
############################################################
$Global:__DOTFILES_WINGET_SOURCES = $null
function Ensure-WingetSource {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Arg,
        [string]$Type = 'Microsoft.Rest'
    )
    if ($null -eq $Global:__DOTFILES_WINGET_SOURCES) {
        try { $Global:__DOTFILES_WINGET_SOURCES = winget source list 2>$null | Out-String } catch { $Global:__DOTFILES_WINGET_SOURCES = '' }
    }
    if ($Global:__DOTFILES_WINGET_SOURCES -match "(?im)^\s*$([regex]::Escape($Name))\s+") {
        return
    }
    Write-Info "Adding Winget source '$Name' ($Arg)."
    $sourceArgs = @('source', 'add', '--name', $Name, '--arg', $Arg, '--type', $Type, '--explicit', '--accept-source-agreements')
    $output = & winget @sourceArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Info "Retrying Winget source add for '$Name' with elevation."
        $proc = Start-Process -FilePath 'winget' -ArgumentList $sourceArgs -Verb RunAs -PassThru
        $proc.WaitForExit()
        if ($proc.ExitCode -ne 0) { throw "Failed to add Winget source '${Name}' (exit code $($proc.ExitCode)): $output" }
    }
    try { $Global:__DOTFILES_WINGET_SOURCES = winget source list 2>$null | Out-String } catch { $Global:__DOTFILES_WINGET_SOURCES = '' }
}

function Test-Installed {
    param(
        [Parameter(Mandatory)][string]$Id,
        [string]$Source = 'winget',
        [switch]$Live
    )
    if ($Live -or $Source -ne 'winget') {
        # Explicit/custom sources are omitted from default 'winget list' output.
        try {
            $listArgs = @('list', '--id', $Id, '-e', '--accept-source-agreements')
            if ($Source -ne 'winget') { $listArgs += @('--source', $Source) }
            $out = & winget @listArgs 2>$null | Out-String
            return ($out -match "(?im)\b$([regex]::Escape($Id))\b")
        }
        catch { return $false }
    }
    if (-not $Global:__DOTFILES_WINGET_LIST_CACHE) { return $false }
    # Regex word boundary match of the ID to reduce false positives.
    return ($Global:__DOTFILES_WINGET_LIST_CACHE -match "(?im)\b$([regex]::Escape($Id))\b")
}

function Invoke-WingetInstall {
    param(
        [Parameter(Mandatory)][string]$Id,
        [string]$Scope = 'user',
        [string]$Source = 'winget',
        [string]$InstallerType = ''
    )

    $baseArgs = @('install', '--id', $Id, '--source', $Source, '--silent', '--accept-package-agreements', '--accept-source-agreements')
    if ($InstallerType) { $baseArgs += @('--installer-type', $InstallerType) }

    if ($Scope -eq 'machine') {
        Write-Info "Installing $Id via Winget (machine-scope, source: $Source)."
        $output = & winget @baseArgs 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Winget installation failed for ${Id}: $output" }
        return
    }

    Write-Info "Installing $Id via Winget in user-scope (source: $Source)."
    $userArgs = $baseArgs + @('--scope', 'user')
    $output = & winget @userArgs 2>&1
    if ($LASTEXITCODE -eq 0) { return }
    # Retry without scope if user-scope installer is not applicable (may prompt UAC)
    if ($output -match 'No applicable installer found') {
        Write-Info "Retrying $Id with default scope (a UAC prompt may appear)."
        $output = & winget @baseArgs 2>&1
    }
    if ($LASTEXITCODE -ne 0) { throw "Winget installation failed for ${Id}: $output" }
}

############################################################
# Winget-only install execution
############################################################
foreach ($pkg in $wingetPkgs) {
    if ($pkg -is [string]) {
        $id = $pkg
        $scope = 'user'
        $source = 'winget'
        $sourceArg = $null
        $sourceType = 'Microsoft.Rest'
        $installerType = ''
    }
    else {
        $id = $pkg.id
        $scope = if ($pkg.PSObject.Properties['scope']) { $pkg.scope } else { 'user' }
        $source = if ($pkg.PSObject.Properties['source']) { $pkg.source } else { 'winget' }
        $sourceArg = if ($pkg.PSObject.Properties['sourceArg']) { $pkg.sourceArg } else { $null }
        $sourceType = if ($pkg.PSObject.Properties['sourceType']) { $pkg.sourceType } else { 'Microsoft.Rest' }
        $installerType = if ($pkg.PSObject.Properties['installerType']) { $pkg.installerType } else { '' }
    }

    if ($source -ne 'winget' -and $sourceArg) {
        try {
            Ensure-WingetSource -Name $source -Arg $sourceArg -Type $sourceType
        }
        catch {
            Write-Warn "Skipping ${id}: $($_.Exception.Message)"
            continue
        }
    }

    if (Test-Installed -Id $id -Source $source) {
        Write-Ok "Already installed: $id."; continue
    }
    try {
        Invoke-WingetInstall -Id $id -Scope $scope -Source $source -InstallerType $installerType
    }
    catch {
        Write-Warn "Installation failed for ${id}: $($_.Exception.Message)"
        continue
    }
    # Refresh cache and confirm using a precise live check to avoid false negatives from stale cache.
    Refresh-WingetListCache
    if (Test-Installed -Id $id -Source $source -Live) {
        Write-Ok "Installed: $id."; continue
    }
    Write-Warn "Winget did not confirm the installation of $id. It may require Microsoft Store interaction or manual installation."
}
