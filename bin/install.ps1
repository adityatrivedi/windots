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
    [switch]$Quiet,
    [string]$ManifestPath
)
############################################################
# Initialization
############################################################
$PSDefaultParameterValues = @{}
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\_common.ps1"
Initialize-DotfilesLogging -Quiet:$Quiet

############################################################
# Data / Manifest Load
############################################################
$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$pkgFile = if ($ManifestPath) { (Resolve-Path -LiteralPath $ManifestPath -ErrorAction Stop).Path } else { Join-Path -Path $repoRoot -ChildPath 'packages\windows-winget.json' }
$wingetPkgs = @(Get-WingetManifest -Path $pkgFile)
$wingetSnapshots = Get-WingetSnapshots -Sources @($wingetPkgs | ForEach-Object { $_.Source })
$installedIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

############################################################
# Functions
############################################################
$script:WingetSourcesCache = $null
function Ensure-WingetSource {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Arg,
        [string]$Type = 'Microsoft.Rest'
    )
    if ($null -eq $script:WingetSourcesCache) {
        try { $script:WingetSourcesCache = (Invoke-NativeCapture -FilePath 'winget' -ArgumentList @('source', 'list') -StdoutOnly).Output } catch { $script:WingetSourcesCache = '' }
    }
    if ($script:WingetSourcesCache -match "(?im)^\s*$([regex]::Escape($Name))\s+") {
        return
    }
    Write-Info "Adding Winget source '$Name' ($Arg)."
    $sourceArgs = @('source', 'add', '--name', $Name, '--arg', $Arg, '--type', $Type, '--explicit', '--accept-source-agreements')
    $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList $sourceArgs
    if ($res.ExitCode -ne 0) {
        Write-Info "Retrying Winget source add for '$Name' with elevation."
        $proc = Start-Process -FilePath 'winget' -ArgumentList $sourceArgs -Verb RunAs -PassThru
        $proc.WaitForExit()
        if ($proc.ExitCode -ne 0) { throw "Failed to add Winget source '${Name}' (exit code $($proc.ExitCode)): $($res.Output)" }
    }
    try { $script:WingetSourcesCache = (Invoke-NativeCapture -FilePath 'winget' -ArgumentList @('source', 'list') -StdoutOnly).Output } catch { $script:WingetSourcesCache = '' }
}

function Test-Installed {
    param(
        [Parameter(Mandatory)][string]$Id,
        [string]$Source = 'winget',
        [switch]$Live
    )
    if (-not $Live -and $installedIds.Contains($Id)) {
        return $true
    }
    if (-not $Live -and $wingetSnapshots.ContainsKey($Source) -and $wingetSnapshots[$Source]) {
        if (Test-WingetPackageInSnapshot -Id $Id -Snapshot $wingetSnapshots[$Source]) {
            $null = $installedIds.Add($Id)
            return $true
        }
        if ($Source -eq 'winget') {
            return $false
        }
    }
    try {
        $listArgs = @('list', '--id', $Id, '-e', '--accept-source-agreements')
        if ($Source -ne 'winget') { $listArgs += @('--source', $Source) }
        $out = (Invoke-NativeCapture -FilePath 'winget' -ArgumentList $listArgs -StdoutOnly).Output
        if (Test-WingetPackageInSnapshot -Id $Id -Snapshot $out) {
            $null = $installedIds.Add($Id)
            return $true
        }
        return $false
    }
    catch { return $false }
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
        $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList $baseArgs
        if ($res.ExitCode -ne 0) { throw "Winget installation failed for ${Id}: $($res.Output)" }
        return
    }

    Write-Info "Installing $Id via Winget in user-scope (source: $Source)."
    $userArgs = $baseArgs + @('--scope', 'user')
    $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList $userArgs
    if ($res.ExitCode -eq 0) { return }
    # Retry without scope if user-scope installer is not applicable (may prompt UAC)
    if ($res.Output -match 'No applicable installer found') {
        Write-Info "Retrying $Id with default scope (a UAC prompt may appear)."
        $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList $baseArgs
    }
    if ($res.ExitCode -ne 0) { throw "Winget installation failed for ${Id}: $($res.Output)" }
}

############################################################
# Winget-only install execution
############################################################
foreach ($pkg in $wingetPkgs) {
    $id = $pkg.Id
    $scope = $pkg.Scope
    $source = $pkg.Source
    $sourceArg = $pkg.SourceArg
    $sourceType = $pkg.SourceType
    $installerType = $pkg.InstallerType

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
    if (Test-ExternalCommandAvailable -Command $pkg.Command) {
        Write-Ok "Already available on PATH: $id ($($pkg.Command))."; continue
    }
    try {
        Invoke-WingetInstall -Id $id -Scope $scope -Source $source -InstallerType $installerType
    }
    catch {
        Write-Warn "Installation failed for ${id}: $($_.Exception.Message)"
        continue
    }
    # Confirm using a precise live check and record in the verified HashSet.
    if (Test-Installed -Id $id -Source $source -Live) {
        Write-Ok "Installed: $id."; continue
    }
    Write-Warn "Winget did not confirm the installation of $id. It may require Microsoft Store interaction or manual installation."
}
