<#
 Central PowerShell profile (dotfiles)
 - Dot-sourced by per-shell stubs in standard $PROFILE locations
 - Keep lightweight: perform cheap checks first, then cached/conditional inits
 - Idempotent: safe to Reload
 - Non-essential tools (CompletionPredictor) are deferred to OnIdle
#>

############################################################
# 0. Core Environment / Paths
############################################################
if (-not $env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME = Join-Path $HOME '.config' }
if (-not $env:EDITOR) { $env:EDITOR = 'nvim' }
if (-not $env:PAGER) { $env:PAGER = 'bat' }
if (-not $env:BAT_CONFIG_DIR) { $env:BAT_CONFIG_DIR = Join-Path $env:XDG_CONFIG_HOME 'bat' }
if (-not $env:BAT_CONFIG_PATH) { $env:BAT_CONFIG_PATH = Join-Path $env:BAT_CONFIG_DIR 'config' }
if (-not $env:BAT_PAGER) {
    if (Get-Command -Name 'less' -ErrorAction SilentlyContinue) {
        $env:BAT_PAGER = 'less -FRX'
    }
    else {
        $gitBin = Get-Command -Name 'git' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        $gitLess = if ($gitBin -and $gitBin.Source) {
            Join-Path (Split-Path (Split-Path $gitBin.Source -Parent) -Parent) 'usr\bin\less.exe'
        }
        if ($gitLess -and (Test-Path -LiteralPath $gitLess -PathType Leaf)) {
            $env:BAT_PAGER = "`"$gitLess`" -FRX"
        }
        else {
            $env:BAT_PAGER = 'builtin'
        }
    }
}

# Prevent routing of native command failures through $ErrorActionPreference
$PSNativeCommandUseErrorActionPreference = $false

############################################################
# 1. Utilities
############################################################
function Test-Cmd { param([Parameter(Mandatory)][string]$Name) [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue) }
function Import-SafeModule {
    param([Parameter(Mandatory)][string]$Name)
    if (-not (Get-Module -Name $Name)) { Import-Module $Name -ErrorAction SilentlyContinue }
}
function Resolve-CachedInit {
    param(
        [Parameter(Mandatory)][string]$ToolName,
        [Parameter(Mandatory)][string]$CacheFileName,
        [Parameter(Mandatory)][scriptblock]$Generator
    )
    $cmd = Get-Command -Name $ToolName -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) { $cmd = Get-Command -Name $ToolName -ErrorAction SilentlyContinue | Select-Object -First 1 }
    if (-not $cmd) { return $null }

    $binPath = $cmd.Source
    $ticks = 0L
    if ($binPath -and (Test-Path -LiteralPath $binPath)) {
        try { $ticks = (Get-Item -LiteralPath $binPath -ErrorAction Stop).LastWriteTimeUtc.Ticks }
        catch { $ticks = 0L }
    }
    $header = "# source: $binPath|$ticks"

    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $cacheDir = Join-Path $env:LOCALAPPDATA 'windots-cache'
        $cachePath = Join-Path $cacheDir $CacheFileName
        if (Test-Path -LiteralPath $cachePath) {
            try {
                $reader = New-Object System.IO.StreamReader($cachePath)
                try { $firstLine = $reader.ReadLine() } finally { $reader.Dispose() }
                if ($firstLine -eq $header) {
                    return @{ Path = $cachePath; Script = $null }
                }
            }
            catch {
                Write-Verbose ("Init cache read failed for ${ToolName}: " + $_.Exception.Message)
            }
        }
    }

    $generated = (& $Generator | Out-String)
    if ([string]::IsNullOrWhiteSpace($generated)) { return $null }

    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $tmpPath = $null
        try {
            $cacheDir = Join-Path $env:LOCALAPPDATA 'windots-cache'
            if (-not (Test-Path -LiteralPath $cacheDir)) {
                New-Item -ItemType Directory -Path $cacheDir -Force -ErrorAction Stop | Out-Null
            }
            $cachePath = Join-Path $cacheDir $CacheFileName
            $tmpPath = "$cachePath.$PID.$([Guid]::NewGuid().ToString('N')).tmp"
            $utf8Bom = New-Object System.Text.UTF8Encoding($true)
            [System.IO.File]::WriteAllText($tmpPath, ($header + "`n" + $generated), $utf8Bom)
            Move-Item -LiteralPath $tmpPath -Destination $cachePath -Force -ErrorAction Stop
            return @{ Path = $cachePath; Script = $null }
        }
        catch {
            if ($tmpPath -and (Test-Path -LiteralPath $tmpPath)) {
                Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
            }
            Write-Verbose ("Init cache write failed for ${ToolName}: " + $_.Exception.Message)
        }
    }

    return @{ Path = $null; Script = $generated }
}
function Refresh-Profile {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $profilePath = Join-Path $env:XDG_CONFIG_HOME 'powershell/profile.ps1'
    if (-not (Test-Path $profilePath)) { Write-Warning "Profile not found: $profilePath"; return }
    . $profilePath
    $sw.Stop()
    Write-Information "[profile reloaded in $($sw.ElapsedMilliseconds) ms]" -InformationAction Continue
}

############################################################
# 2. Prompt & Navigation (synchronous, cached)
############################################################
if (Test-Cmd starship) {
    $env:STARSHIP_CONFIG = Join-Path $env:XDG_CONFIG_HOME 'starship/starship.toml'
    try {
        $starshipInit = Resolve-CachedInit -ToolName 'starship' -CacheFileName 'starship-init.ps1' -Generator {
            & starship init powershell --print-full-init
        }
        if ($starshipInit) {
            if ($starshipInit.Path) { . $starshipInit.Path }
            elseif ($starshipInit.Script) { Invoke-Expression $starshipInit.Script }
        }
    }
    catch { Write-Verbose ("Starship init failed: " + $_.Exception.Message) }
}

if (Test-Cmd zoxide) {
    try {
        $zoxideInit = Resolve-CachedInit -ToolName 'zoxide' -CacheFileName 'zoxide-init.ps1' -Generator {
            & zoxide init powershell
        }
        if ($zoxideInit) {
            $promptItem = Get-Item -Path 'Function:\prompt' -ErrorAction SilentlyContinue
            if (-not $promptItem -or ($promptItem.Definition -notmatch '__zoxide_hook')) {
                Remove-Variable -Name '__zoxide_hooked' -Scope Global -ErrorAction SilentlyContinue
            }
            if ($zoxideInit.Path) { . $zoxideInit.Path }
            elseif ($zoxideInit.Script) { Invoke-Expression $zoxideInit.Script }
        }
    }
    catch { Write-Verbose ("Zoxide init failed: " + $_.Exception.Message) }
}

if (Test-Cmd fd) {
    if (-not $env:FZF_DEFAULT_COMMAND) { $env:FZF_DEFAULT_COMMAND = 'fd --type f --strip-cwd-prefix --hidden --follow --exclude .git' }
    if (-not $env:FZF_CTRL_T_COMMAND)  { $env:FZF_CTRL_T_COMMAND  = $env:FZF_DEFAULT_COMMAND }
    if (-not $env:FZF_ALT_C_COMMAND)   { $env:FZF_ALT_C_COMMAND   = 'fd --type d --strip-cwd-prefix --hidden --follow --exclude .git' }
}

############################################################
# 3. Line Editing / Prediction (synchronous - needed for input)
############################################################
Import-SafeModule PSReadLine
$psrlModule = Get-Module PSReadLine
if ($psrlModule) {
    $psrlOpts = @{
        EditMode                      = 'Windows'
        HistorySearchCursorMovesToEnd = $true
    }
    if (
        $psrlModule.Version -ge [version]'2.2.0' -and
        -not [Console]::IsOutputRedirected -and
        $Host.UI -and
        $Host.UI.SupportsVirtualTerminal
    ) {
        $psrlOpts['PredictionSource']    = 'History'
        $psrlOpts['PredictionViewStyle'] = 'ListView'
    }
    try { Set-PSReadLineOption @psrlOpts -ErrorAction SilentlyContinue }
    catch { Write-Verbose ("PSReadLine option configuration failed: " + $_.Exception.Message) }

    try { Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete -ErrorAction SilentlyContinue }
    catch { Write-Verbose ("PSReadLine Tab handler failed: " + $_.Exception.Message) }
    try { Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward -ErrorAction SilentlyContinue }
    catch { Write-Verbose ("PSReadLine UpArrow handler failed: " + $_.Exception.Message) }
    try { Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward -ErrorAction SilentlyContinue }
    catch { Write-Verbose ("PSReadLine DownArrow handler failed: " + $_.Exception.Message) }
}

############################################################
# 4. Eza Configuration
############################################################
function Get-ChildItemEza {
    $defaultArgs = @(
        '--all', '--git-repos-no-status', '--long', '--show-symlinks',
        '--header', '--icons', '--hyperlink', '--color', 'always',
        '--group-directories-first', '--time-style', 'relative'
    )
    if ($args.Count -gt 0) {
        & eza @defaultArgs @args
    }
    else {
        & eza @defaultArgs (Get-Location).Path
    }
}

############################################################
# 5. Aliases
############################################################
function .. { Set-Location .. }
function ... { Set-Location ..\.. }
function .... { Set-Location ..\..\.. }
function - { Set-Location - }
function ~ { Set-Location ~ }
function mkcd {
    param([Parameter(Mandatory)][string]$Path)
    New-Item -ItemType Directory -Path $Path -Force | Set-Location
}
if (Test-Cmd bat) {
    $catAlias = Get-Alias -Name cat -ErrorAction SilentlyContinue
    if ($catAlias -and ($catAlias.Options -band ([System.Management.Automation.ScopedItemOptions]::AllScope -bor [System.Management.Automation.ScopedItemOptions]::ReadOnly))) {
        Remove-Item Alias:cat -Force -ErrorAction SilentlyContinue
    }
    Set-Alias -Name cat -Value bat
}
Set-Alias -Name g   -Value git
Set-Alias -Name lg  -Value lazygit
if (Test-Cmd eza) {
    $lsAlias = Get-Alias -Name ls -ErrorAction SilentlyContinue
    if ($lsAlias -and ($lsAlias.Options -band ([System.Management.Automation.ScopedItemOptions]::AllScope -bor [System.Management.Automation.ScopedItemOptions]::ReadOnly))) {
        Remove-Item Alias:ls -Force -ErrorAction SilentlyContinue
    }
    Set-Alias -Name ls -Value Get-ChildItemEza
}
Set-Alias -Name v   -Value nvim

############################################################
# 6. Deferred Init (loads after first prompt via OnIdle)
############################################################
$null = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -Action {
    $isInteractiveVt = (-not [Console]::IsOutputRedirected -and $Host.UI -and $Host.UI.SupportsVirtualTerminal)

    # CompletionPredictor (enhances PSReadLine predictions)
    try {
        Import-Module CompletionPredictor -ErrorAction SilentlyContinue
        if ((Get-Module CompletionPredictor) -and $isInteractiveVt) {
            Set-PSReadLineOption -PredictionSource HistoryAndPlugin -ErrorAction SilentlyContinue
        }
    }
    catch {
        Write-Verbose ("CompletionPredictor init failed: " + $_.Exception.Message)
    }

    # PSFzf (wires Ctrl+T file picker and Ctrl+R history search to fzf + fd)
    if ($isInteractiveVt -and (Get-Command -Name 'fzf' -ErrorAction SilentlyContinue)) {
        try {
            Import-Module PSFzf -ErrorAction SilentlyContinue
            if (Get-Module PSFzf) {
                Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t' -PSReadlineChordReverseHistory 'Ctrl+r' -ErrorAction SilentlyContinue
            }
        }
        catch {
            Write-Verbose ("PSFzf init failed: " + $_.Exception.Message)
        }
    }
}
