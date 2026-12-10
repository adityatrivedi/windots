<#!
.SYNOPSIS
Audits installed winget packages versus manifest.

.DESCRIPTION
Normalizes manifest entries, captures a single winget list snapshot, and reports status
per package (Installed, External, Missing, Drift). Can emit JSON for automation.
#>
[CmdletBinding()]
param(
    [switch]$Quiet,
    [switch]$Json,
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
$pkgFile  = if ($ManifestPath) {
    if (Test-Path -LiteralPath $ManifestPath) {
        (Resolve-Path -LiteralPath $ManifestPath -ErrorAction Stop).Path
    }
    else {
        $ManifestPath
    }
}
else {
    Join-Path -Path $repoRoot -ChildPath 'packages\windows-winget.json'
}
if (-not (Test-Path -LiteralPath $pkgFile)) {
    if (-not $Json) { Write-Err 'Package manifest not found.' }
    exit 2
}

try {
    $entries = @(Get-WingetManifest -Path $pkgFile)
}
catch {
    if (-not $Json) { Write-Err "Failed to parse package manifest: $($_.Exception.Message)" }
    exit 2
}

############################################################
# Snapshot Current State
############################################################
$wingetLists = Get-WingetSnapshots -Sources @($entries | ForEach-Object { $_.Source })

############################################################
# Evaluation
############################################################
$result = @()
foreach ($pkg in $entries) {
    $snapshot = if ($wingetLists.ContainsKey($pkg.Source)) { $wingetLists[$pkg.Source] } else { '' }
    $installedVer = Get-WingetInstalledVersionFromSnapshot -Id $pkg.Id -Snapshot $snapshot
    $status = if ($installedVer) { 'Installed' } else { 'Missing' }
    $note = ''
    $ok = $true
    if (-not $installedVer) {
        if (Test-ExternalCommandAvailable -Command $pkg.Command) {
            $installedVer = 'PATH'
            if ($pkg.Pinned -and $pkg.ExpectedVersion) {
                $ok = $false
                $status = 'Drift'
                $note = "Available on PATH ($($pkg.Command)); cannot verify pinned version $($pkg.ExpectedVersion)"
            }
            else {
                $status = 'External'
                $note = "Available on PATH ($($pkg.Command)); not managed by winget"
            }
        }
        else {
            $ok = $false; $note = 'Not installed'
        }
    }
    elseif ($pkg.Pinned -and $pkg.ExpectedVersion) {
        if ($installedVer -ne $pkg.ExpectedVersion) { $ok = $false; $status = 'Drift'; $note = "Expected $($pkg.ExpectedVersion)" }
    }
    $result += [pscustomobject]@{
        Id       = $pkg.Id
        Version  = $installedVer
        Expected = $pkg.ExpectedVersion
        Pinned   = $pkg.Pinned
        Status   = $status
        Note     = $note
        OK       = $ok
    }
}

############################################################
# Output
############################################################
if ($Json) { $result | ConvertTo-Json -Depth 4 }
else { $result | Sort-Object Status, Id | Format-Table Id, Version, Expected, Pinned, Status, Note -AutoSize }

############################################################
# Exit Status
############################################################
$bad = @($result | Where-Object { -not $_.OK })
$failCount = $bad.Count
if ($failCount -gt 0) {
    if (-not $Json) { Write-Err "Audit detected $failCount issue(s)." }
    exit 1
}
else {
    if (-not $Json) { Write-Ok 'Audit passed (no issues detected).' }
}
