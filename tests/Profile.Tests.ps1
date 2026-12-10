BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:profilePath = Join-Path -Path $script:repoRoot -ChildPath '.config\powershell\profile.ps1'
    $script:repoConfigDir = Join-Path -Path $script:repoRoot -ChildPath '.config'
    $script:shellExe = (Get-Process -Id $PID).Path

    $script:stubBinDir = Join-Path -Path $TestDrive -ChildPath 'stub-bin'
    New-Item -ItemType Directory -Path $script:stubBinDir -Force | Out-Null

    $starshipStub = @(
        '@echo off'
        "echo function global:prompt { 'stub-starship' }"
    ) -join "`r`n"
    $zoxideStub = @(
        '@echo off'
        'echo function global:__zoxide_hook { }'
        "echo if (-not (Test-Path -Path 'Variable:\Global:__zoxide_hooked')) {"
        'echo     $global:__zoxide_hooked = 1'
        "echo     function global:prompt { __zoxide_hook; 'stub-prompt' }"
        'echo }'
    ) -join "`r`n"

    $ascii = [System.Text.Encoding]::ASCII
    [System.IO.File]::WriteAllText((Join-Path -Path $script:stubBinDir -ChildPath 'starship.cmd'), $starshipStub + "`r`n", $ascii)
    [System.IO.File]::WriteAllText((Join-Path -Path $script:stubBinDir -ChildPath 'zoxide.cmd'), $zoxideStub + "`r`n", $ascii)
    foreach ($tool in @('bat', 'eza', 'fd')) {
        [System.IO.File]::WriteAllText((Join-Path -Path $script:stubBinDir -ChildPath "${tool}.cmd"), "@echo off`r`n", $ascii)
    }
    $script:stubPath = "$($script:stubBinDir);$env:PATH"

    function Invoke-ShellCommand {
        param(
            [Parameter(Mandatory)][string]$CommandText,
            [string]$LocalAppDataOverride,
            [string]$XdgConfigHomeOverride,
            [hashtable]$EnvOverrides
        )

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:shellExe
        $tmpScript = Join-Path -Path $TestDrive -ChildPath ('cmd_' + [guid]::NewGuid().ToString('N') + '.ps1')
        [System.IO.File]::WriteAllText($tmpScript, $CommandText, (New-Object System.Text.UTF8Encoding($false)))
        $psi.Arguments = "-NoLogo -NoProfile -File `"$tmpScript`""
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

        $psi.EnvironmentVariables['PATH'] = $script:stubPath
        if ($LocalAppDataOverride) {
            $psi.EnvironmentVariables['LOCALAPPDATA'] = $LocalAppDataOverride
        }
        if ($XdgConfigHomeOverride) {
            $psi.EnvironmentVariables['XDG_CONFIG_HOME'] = $XdgConfigHomeOverride
        }
        if ($null -ne $EnvOverrides) {
            foreach ($key in $EnvOverrides.Keys) {
                $val = $EnvOverrides[$key]
                if ($null -eq $val) {
                    $psi.EnvironmentVariables.Remove($key)
                }
                else {
                    $psi.EnvironmentVariables[$key] = [string]$val
                }
            }
        }

        try {
            $proc = [System.Diagnostics.Process]::Start($psi)
            $errTask = $proc.StandardError.ReadToEndAsync()
            $stdOut = $proc.StandardOutput.ReadToEnd()
            $stdErr = $errTask.GetAwaiter().GetResult()
            $proc.WaitForExit()
        }
        finally {
            if (Test-Path -LiteralPath $tmpScript) {
                Remove-Item -LiteralPath $tmpScript -Force -ErrorAction SilentlyContinue
            }
        }

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            StdOut   = $stdOut
            StdErr   = $stdErr
        }
    }
}

Describe '.config\powershell\profile.ps1' {
    It 'loads cleanly with empty stderr and exit 0 when output is redirected' {
        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ('local_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null

        $escapedProfile = $script:profilePath -replace "'", "''"
        $res = Invoke-ShellCommand `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText ". '$escapedProfile'; exit 0"

        $res.ExitCode | Should -Be 0
        $res.StdErr.Trim() | Should -BeNullOrEmpty
    }

    It 'creates, reuses, and invalidates init caches and preserves __zoxide_hook across Refresh-Profile' {
        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ('cache_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null
        $cacheDir = Join-Path -Path $isolatedLocal -ChildPath 'windots-cache'
        $expectedFiles = @('starship-init.ps1', 'zoxide-init.ps1')

        $escapedProfile = $script:profilePath -replace "'", "''"
        $first = Invoke-ShellCommand `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText ". '$escapedProfile'; exit 0"

        $first.ExitCode | Should -Be 0
        $first.StdErr.Trim() | Should -BeNullOrEmpty

        $initialTicks = @{}
        foreach ($fileName in $expectedFiles) {
            $cacheFile = Join-Path -Path $cacheDir -ChildPath $fileName
            Test-Path -LiteralPath $cacheFile | Should -BeTrue
            (Get-Content -LiteralPath $cacheFile -TotalCount 1) | Should -Match '^# source: .+\|\d+$'
            $initialTicks[$fileName] = (Get-Item -LiteralPath $cacheFile).LastWriteTimeUtc.Ticks
        }

        Start-Sleep -Milliseconds 50

        $refreshCmd = @"
. '$escapedProfile'
Refresh-Profile 6>&1 | Out-Null
`$promptDef = (Get-Item -Path 'Function:\prompt' -ErrorAction SilentlyContinue).Definition
Write-Output ("HAS_ZOXIDE_HOOK=" + (`$promptDef -match '__zoxide_hook'))
"@
        $second = Invoke-ShellCommand `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText $refreshCmd

        $second.ExitCode | Should -Be 0
        $second.StdErr.Trim() | Should -BeNullOrEmpty
        $second.StdOut | Should -Match 'HAS_ZOXIDE_HOOK=True'

        foreach ($fileName in $expectedFiles) {
            $cacheFile = Join-Path -Path $cacheDir -ChildPath $fileName
            (Get-Item -LiteralPath $cacheFile).LastWriteTimeUtc.Ticks | Should -Be $initialTicks[$fileName]
        }

        # Verify cache invalidation when source header becomes stale
        $probeFile = Join-Path -Path $cacheDir -ChildPath 'starship-init.ps1'
        Set-Content -LiteralPath $probeFile -Value "# source: stale|0`n" -Encoding UTF8

        $third = Invoke-ShellCommand `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText ". '$escapedProfile'; exit 0"

        $third.ExitCode | Should -Be 0
        $third.StdErr.Trim() | Should -BeNullOrEmpty
        (Get-Content -LiteralPath $probeFile -TotalCount 1) | Should -Not -Be '# source: stale|0'
        (Get-Content -LiteralPath $probeFile -TotalCount 1) | Should -Match '^# source: .+\|\d+$'
    }

    It 'sets Options = None on cat and ls aliases and respects pre-existing FZF_* overrides' {
        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ('alias_fzf_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null
        $escapedProfile = $script:profilePath -replace "'", "''"

        $cmd = @"
. '$escapedProfile'
`$cat = Get-Alias -Name cat -ErrorAction SilentlyContinue
`$ls = Get-Alias -Name ls -ErrorAction SilentlyContinue
Write-Output ("CAT=" + `$cat.Definition + "|" + `$cat.Options)
Write-Output ("LS=" + `$ls.Definition + "|" + `$ls.Options)
Write-Output ("DEF_DEFAULT=" + `$env:FZF_DEFAULT_COMMAND)
Write-Output ("DEF_CTRL_T=" + `$env:FZF_CTRL_T_COMMAND)
Write-Output ("DEF_ALT_C=" + `$env:FZF_ALT_C_COMMAND)
`$env:FZF_DEFAULT_COMMAND = 'custom-default-cmd'
`$env:FZF_CTRL_T_COMMAND = 'custom-ctrl-t-cmd'
`$env:FZF_ALT_C_COMMAND = 'custom-alt-c-cmd'
. '$escapedProfile'
Write-Output ("OVR_DEFAULT=" + `$env:FZF_DEFAULT_COMMAND)
Write-Output ("OVR_CTRL_T=" + `$env:FZF_CTRL_T_COMMAND)
Write-Output ("OVR_ALT_C=" + `$env:FZF_ALT_C_COMMAND)
"@

        $res = Invoke-ShellCommand `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -EnvOverrides @{
                FZF_DEFAULT_COMMAND = $null
                FZF_CTRL_T_COMMAND  = $null
                FZF_ALT_C_COMMAND   = $null
            } `
            -CommandText $cmd

        $res.ExitCode | Should -Be 0
        $res.StdErr.Trim() | Should -BeNullOrEmpty
        $res.StdOut | Should -Match 'CAT=bat\|None'
        $res.StdOut | Should -Match 'LS=Get-ChildItemEza\|None'
        $res.StdOut | Should -Match 'DEF_DEFAULT=fd .*--hidden.*--follow.*--exclude \.git'
        $res.StdOut | Should -Match 'DEF_CTRL_T=fd .*--hidden.*--follow.*--exclude \.git'
        $res.StdOut | Should -Match 'DEF_ALT_C=fd .*--type d.*--hidden.*--follow.*--exclude \.git'
        $res.StdOut | Should -Match 'OVR_DEFAULT=custom-default-cmd'
        $res.StdOut | Should -Match 'OVR_CTRL_T=custom-ctrl-t-cmd'
        $res.StdOut | Should -Match 'OVR_ALT_C=custom-alt-c-cmd'
    }
}
