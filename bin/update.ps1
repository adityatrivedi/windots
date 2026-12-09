<#!
.SYNOPSIS
Performs incremental maintenance updates for packages, plugins, and caches.

.DESCRIPTION
Upgrades installed winget manifest packages, syncs Neovim Lazy.nvim plugins,
upgrades Yazi packages, and clears the windots shell init cache so cached
Starship and zoxide scripts regenerate cleanly. Respects -WhatIf across all
mutating steps.

.PARAMETER Quiet
Suppress informational messages.

.PARAMETER SkipPackages
Skip upgrading installed winget packages.

.PARAMETER SkipNvim
Skip syncing Neovim plugins via Lazy.nvim.

.PARAMETER SkipYazi
Skip upgrading Yazi packages via ya.

.PARAMETER SkipCacheClear
Skip clearing the windots init cache under LOCALAPPDATA.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
param(
    [switch]$Quiet,
    [switch]$SkipPackages,
    [switch]$SkipNvim,
    [switch]$SkipYazi,
    [switch]$SkipCacheClear
)

############################################################
# Initialization
############################################################
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
Initialize-DotfilesLogging -Quiet:$Quiet

############################################################
# Functions
############################################################
function Invoke-NativeCapture {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @()
    )
    # In Windows PowerShell 5.1, 2>&1 turns native stderr lines into ErrorRecords
    # that terminate under $ErrorActionPreference = 'Stop'. Capture under Continue
    # and judge success solely by $LASTEXITCODE.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = & $FilePath @ArgumentList 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prevEap
    }
    $text = (($raw | ForEach-Object { [string]$_ }) -join "`n").Trim()
    return [PSCustomObject]@{
        ExitCode = $code
        Output   = $text
    }
}

function Update-ManifestPackages {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param()

    if (-not (Get-Command -Name 'winget' -ErrorAction SilentlyContinue)) {
        Write-Warn 'winget command not found; skipping package upgrades.'
        return
    }

    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath '..\packages\windows-winget.json'
    $pkgs = @(Get-WingetManifest -Path $manifestPath)
    $snapshots = Get-WingetSnapshots -Sources @($pkgs | ForEach-Object { $_.Source })

    foreach ($pkg in $pkgs) {
        $id = $pkg.Id
        $source = $pkg.Source
        $snap = if ($snapshots.ContainsKey($source)) { $snapshots[$source] } else { '' }

        if (-not (Test-WingetPackageInSnapshot -Id $id -Snapshot $snap)) {
            Write-Info "Not installed (skipping upgrade): $id."
            continue
        }

        $upgradeArgs = @('upgrade', '--id', $id, '--source', $source, '--silent', '--accept-package-agreements', '--accept-source-agreements')
        if ($pkg.InstallerType) {
            $upgradeArgs += @('--installer-type', $pkg.InstallerType)
        }

        if ($PSCmdlet.ShouldProcess($id, "Upgrade winget package from source '$source'")) {
            Write-Info "Upgrading $id via Winget (source: $source)."
            $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList $upgradeArgs
            if ($res.ExitCode -eq 0) {
                Write-Ok "Upgraded: $id."
            }
            elseif ($res.ExitCode -eq -1978335189 -or ($res.Output -match 'No available upgrade found|No newer package versions')) {
                Write-Ok "Up to date: $id."
            }
            else {
                Write-Warn "Upgrade failed for ${id} (exit code $($res.ExitCode)): $($res.Output)"
            }
        }
    }
}

function Update-NeovimPlugins {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param()

    $nvimCmd = Get-Command -Name 'nvim' -ErrorAction SilentlyContinue
    if (-not $nvimCmd) {
        Write-Info 'nvim not found on PATH; skipping Neovim plugin sync.'
        return
    }

    if ($PSCmdlet.ShouldProcess('nvim', 'Sync Lazy.nvim plugins (nvim --headless "+Lazy! sync" +qa)')) {
        Write-Info 'Syncing Neovim plugins via Lazy.nvim...'
        $res = Invoke-NativeCapture -FilePath $nvimCmd.Source -ArgumentList @('--headless', '+Lazy! sync', '+qa')
        if ($res.ExitCode -eq 0) {
            Write-Ok 'Neovim plugins synced.'
        }
        else {
            Write-Warn "Neovim plugin sync exited with code $($res.ExitCode): $($res.Output)"
        }
    }
}

function Update-YaziPackages {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param()

    $yaCmd = Get-Command -Name 'ya' -ErrorAction SilentlyContinue
    if (-not $yaCmd) {
        Write-Info 'ya not found on PATH; skipping Yazi package upgrade.'
        return
    }

    if ($PSCmdlet.ShouldProcess('ya', 'Upgrade Yazi packages (ya pkg upgrade)')) {
        Write-Info 'Upgrading Yazi packages...'
        $savedYaziConfig = $env:YAZI_CONFIG_HOME
        if ([string]::IsNullOrWhiteSpace($savedYaziConfig)) {
            $env:YAZI_CONFIG_HOME = Join-Path -Path $HOME -ChildPath '.config\yazi'
        }
        try {
            $res = Invoke-NativeCapture -FilePath $yaCmd.Source -ArgumentList @('pkg', 'upgrade')
        }
        finally {
            if ([string]::IsNullOrWhiteSpace($savedYaziConfig)) {
                Remove-Item -Path 'Env:YAZI_CONFIG_HOME' -ErrorAction SilentlyContinue
            }
            else {
                $env:YAZI_CONFIG_HOME = $savedYaziConfig
            }
        }

        if ($res.ExitCode -eq 0) {
            Write-Ok 'Yazi packages upgraded.'
        }
        else {
            Write-Warn "Yazi package upgrade exited with code $($res.ExitCode): $($res.Output)"
        }
    }
}

function Clear-WindotsCache {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param()

    $localAppData = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $env:LOCALAPPDATA
    }
    else {
        Join-Path -Path $HOME -ChildPath 'AppData\Local'
    }
    $cacheDir = Join-Path -Path $localAppData -ChildPath 'windots-cache'

    if (-not (Test-Path -LiteralPath $cacheDir)) {
        Write-Info "Windots init cache not present: $cacheDir."
        return
    }

    if ($PSCmdlet.ShouldProcess($cacheDir, 'Clear windots init cache directory')) {
        Remove-Item -LiteralPath $cacheDir -Recurse -Force -Confirm:$false
        Write-Ok "Cleared windots init cache: $cacheDir."
    }
}

############################################################
# Execution
############################################################
try {
    if (-not $SkipPackages) { Update-ManifestPackages }
    if (-not $SkipNvim) { Update-NeovimPlugins }
    if (-not $SkipYazi) { Update-YaziPackages }
    if (-not $SkipCacheClear) { Clear-WindotsCache }
    Write-Ok 'Update completed.'
    exit 0
}
catch {
    Write-Err $_
    exit 1
}
