<#!
.SYNOPSIS
Creates symbolic links from repo .config to user's home .config.

.DESCRIPTION
Iterates top-level directories in the repository .config and ensures matching links exist
in the target home .config. Supports -Force replacement and WhatIf/Confirm semantics.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
param(
    [switch]$Quiet,
    [switch]$Force,
    [string]$TargetHomePath
)
############################################################
# Initialization
############################################################
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
Initialize-DotfilesLogging -Quiet:$Quiet

$repoConfig = Join-Path (Split-Path $PSScriptRoot -Parent) '.config'
$baseHome = if ($TargetHomePath) { $TargetHomePath } else { $HOME }
$homeConfig = Join-Path $baseHome '.config'
if (-not (Test-Path $homeConfig)) {
    New-Item -ItemType Directory -Path $homeConfig | Out-Null
}

############################################################
# Functions
############################################################
function Ensure-GitGlobalConfigInclude {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param(
        [Parameter(Mandatory)][string]$HomePath
    )
    $gitconfig = Join-Path $HomePath '.gitconfig'
    $includeBlock = "[include]`n    path = ~/.config/git/config`n"
    if (-not (Test-Path $gitconfig)) {
        if ($PSCmdlet.ShouldProcess($gitconfig, 'Create .gitconfig to include XDG config')) {
            $includeBlock | Out-File -FilePath $gitconfig -Encoding utf8 -Force
            Write-Ok "Created $gitconfig to include ~/.config/git/config."
        }
        return
    }
    try {
        $content = Get-Content -Raw -LiteralPath $gitconfig -ErrorAction Stop
    }
    catch {
        Write-Warn "Unable to read existing ${gitconfig}: $($_.Exception.Message)"; return
    }
    if ($content -notmatch "(?im)^\s*\[include\]\s*(?:\r?\n)+\s*path\s*=\s*~/.config/git/config\s*$") {
        if ($PSCmdlet.ShouldProcess($gitconfig, 'Append include to XDG config')) {
            Add-Content -LiteralPath $gitconfig -Value ("`n" + $includeBlock)
            Write-Ok "Updated $gitconfig to include ~/.config/git/config."
        }
    }
}
function New-Link {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param(
        [Parameter(Mandatory)][string]$Src,
        [Parameter(Mandatory)][string]$Dst
    )
    $item = Get-Item -LiteralPath $Dst -Force -ErrorAction SilentlyContinue
    if ($null -ne $item) {
        # If an existing link/junction (including dangling links) exists, unlink safely and recreate
        if ($item.LinkType -or ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            if ($PSCmdlet.ShouldProcess($Dst, 'Replace existing symbolic link')) {
                Remove-ReparsePoint -Path $Dst -Item $item
            }
            else { return }
        }
        else {
            if ($Force) {
                $timestamp = (Get-Date).ToString('yyyyMMddHHmmss')
                $backupPath = "${Dst}.bak.${timestamp}"
                $suffix = 1
                while (Test-Path -LiteralPath $backupPath) {
                    $backupPath = "${Dst}.bak.${timestamp}.${suffix}"
                    $suffix++
                }
                if ($PSCmdlet.ShouldProcess($Dst, "Back up existing non-link to $backupPath before linking")) {
                    Move-Item -LiteralPath $Dst -Destination $backupPath -Force -Confirm:$false
                    Write-Warn "Backed up existing non-link at $Dst to $backupPath."
                }
                else { return }
            }
            else {
                Write-Warn "Destination exists and is not a link: $Dst (skipping)"
                return
            }
        }
    }
    if ($PSCmdlet.ShouldProcess($Dst, "Create symbolic link to $Src")) {
        try {
            New-Item -ItemType SymbolicLink -Path $Dst -Target $Src -Force | Out-Null
            Write-Ok "Created symbolic link: $Dst -> $Src."
        }
        catch {
            Write-Err "Failed to create symbolic link: $Dst -> $Src. Ensure Windows Developer Mode is enabled or run this script elevated. Error: $($_.Exception.Message)"
            throw
        }
    }
}

############################################################
# Execution
############################################################
Get-ChildItem -Path $repoConfig -Directory | ForEach-Object {
    $name = $_.Name
    New-Link -Src $_.FullName -Dst (Join-Path $homeConfig $name)
}

# Ensure Git picks up the XDG config even on setups that only read %USERPROFILE%\.gitconfig
Ensure-GitGlobalConfigInclude -HomePath $baseHome
