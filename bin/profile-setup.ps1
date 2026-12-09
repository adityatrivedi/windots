<#!
.SYNOPSIS
Installs per-shell profile stubs that source the central profile.

.DESCRIPTION
Ensures Windows PowerShell and PowerShell 7 profile paths contain a minimal stub that
dot-sources the central managed profile under XDG-style config path.
#>
[CmdletBinding()]
param(
    [switch]$Quiet,
    [string]$TargetDocumentsPath,
    [string]$CentralProfilePath
)
############################################################
# Initialization
############################################################
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
Initialize-DotfilesLogging -Quiet:$Quiet

$centralProfile = if ($CentralProfilePath) { $CentralProfilePath } else { Join-Path -Path $HOME -ChildPath '.config\powershell\profile.ps1' }
if (-not (Test-Path -LiteralPath $centralProfile)) {
    Write-Warn "Central profile not found at $centralProfile. Skipping stub installation."
    exit 0
}

############################################################
# Functions
############################################################
function Install-ProfileStub {
    param(
        [Parameter(Mandatory)][string]$ProfilePath,
        [switch]$Utf8Bom
    )
    $dir = Split-Path -Path $ProfilePath -Parent
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $ProfilePath) {
        $existing = Get-Content -LiteralPath $ProfilePath -Raw -ErrorAction SilentlyContinue
        if ($null -eq $existing -or $existing -notmatch 'Dotfiles profile stub') {
            $timestamp = (Get-Date).ToString('yyyyMMddHHmmss')
            $backupPath = "${ProfilePath}.bak.${timestamp}"
            Copy-Item -LiteralPath $ProfilePath -Destination $backupPath -Force
            Write-Warn "Backed up existing profile to: $backupPath."
        }
    }
    $escapedCentral = $centralProfile -replace "'", "''"
    $content = "# Dotfiles profile stub - do not remove.`nif (Test-Path -LiteralPath '$escapedCentral') { . '$escapedCentral' }`n"
    if ($Utf8Bom) {
        # Windows PowerShell 5.1 reads BOM-less UTF-8 scripts as ANSI, breaking non-ASCII user paths.
        $utf8WithBom = New-Object System.Text.UTF8Encoding($true)
        $tmp = "$ProfilePath.tmp.$([guid]::NewGuid().ToString('N'))"
        try {
            [System.IO.File]::WriteAllText($tmp, $content, $utf8WithBom)
            if (Test-Path -LiteralPath $ProfilePath) {
                [System.IO.File]::Replace($tmp, $ProfilePath, [NullString]::Value)
            }
            else {
                [System.IO.File]::Move($tmp, $ProfilePath)
            }
        }
        finally {
            if (Test-Path -LiteralPath $tmp) {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
        }
    }
    else {
        Write-Utf8NoBomFile -Path $ProfilePath -Content $content
    }
    Write-Ok "Installed PowerShell profile stub: $ProfilePath."
}

############################################################
# Execution
############################################################
$docsPath = if ($TargetDocumentsPath) { $TargetDocumentsPath } else { Get-DocumentsPath }

# Windows PowerShell (5.1)
$winPsProfile = Join-Path -Path $docsPath -ChildPath 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'
Install-ProfileStub -ProfilePath $winPsProfile -Utf8Bom

# PowerShell 7+
$ps7Profile = Join-Path -Path $docsPath -ChildPath 'PowerShell\Microsoft.PowerShell_profile.ps1'
Install-ProfileStub -ProfilePath $ps7Profile

Write-Ok 'Profile setup completed.'
