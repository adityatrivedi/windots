BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:profilePath = Join-Path -Path $script:repoRoot -ChildPath '.config\powershell\profile.ps1'
    $script:repoConfigDir = Join-Path -Path $script:repoRoot -ChildPath '.config'
    $script:pwshCmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
    $script:winPsCmd = Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue

    function Invoke-ShellCommand {
        param(
            [Parameter(Mandatory)][string]$FilePath,
            [Parameter(Mandatory)][string]$CommandText,
            [switch]$NoProfile,
            [switch]$UseDirectCommand,
            [string]$LocalAppDataOverride,
            [string]$XdgConfigHomeOverride,
            [hashtable]$EnvOverrides
        )

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $FilePath
        $argParts = @('-NoLogo')
        if ($NoProfile) { $argParts += '-NoProfile' }

        $tmpScript = $null
        if ($UseDirectCommand) {
            $argParts += @('-Command', "`"$CommandText`"")
        }
        else {
            $tmpScript = Join-Path -Path $TestDrive -ChildPath ("cmd_" + [guid]::NewGuid().ToString('N') + '.ps1')
            Set-Content -LiteralPath $tmpScript -Value $CommandText -Encoding UTF8
            $argParts += @('-File', "`"$tmpScript`"")
        }

        $psi.Arguments = ($argParts -join ' ')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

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
            if ($tmpScript -and (Test-Path -LiteralPath $tmpScript)) {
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
    It 'exits 0 with empty stderr when output is redirected' {
        if (-not $script:pwshCmd) {
            Set-ItResult -Skipped -Because 'pwsh is not installed on PATH'
            return
        }

        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ("local_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null

        $escapedProfile = $script:profilePath -replace "'", "''"
        $res = Invoke-ShellCommand `
            -FilePath $script:pwshCmd.Source `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText ". '$escapedProfile'; exit 0"

        $res.ExitCode | Should -Be 0
        $res.StdErr.Trim() | Should -BeNullOrEmpty

        if (Test-Path -LiteralPath $PROFILE) {
            $liveRes = Invoke-ShellCommand `
                -FilePath $script:pwshCmd.Source `
                -UseDirectCommand `
                -LocalAppDataOverride $isolatedLocal `
                -CommandText 'exit 0'
            $liveRes.ExitCode | Should -Be 0
            $liveRes.StdErr.Trim() | Should -BeNullOrEmpty
        }
    }

    It 'creates init cache files under LOCALAPPDATA\windots-cache and reuses them on subsequent runs' {
        if (-not $script:pwshCmd) {
            Set-ItResult -Skipped -Because 'pwsh is not installed on PATH'
            return
        }

        $expectedFiles = New-Object 'System.Collections.Generic.List[string]'
        if (Get-Command -Name 'starship' -ErrorAction SilentlyContinue) { $expectedFiles.Add('starship-init.ps1') }
        if (Get-Command -Name 'zoxide' -ErrorAction SilentlyContinue) { $expectedFiles.Add('zoxide-init.ps1') }
        if ($expectedFiles.Count -eq 0) {
            Set-ItResult -Skipped -Because 'Neither starship nor zoxide is installed on PATH'
            return
        }

        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ("cache_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null
        $cacheDir = Join-Path -Path $isolatedLocal -ChildPath 'windots-cache'

        $escapedProfile = $script:profilePath -replace "'", "''"
        $first = Invoke-ShellCommand `
            -FilePath $script:pwshCmd.Source `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText ". '$escapedProfile'; exit 0"

        $first.ExitCode | Should -Be 0
        $first.StdErr.Trim() | Should -BeNullOrEmpty

        $initialTicks = @{}
        foreach ($fileName in $expectedFiles) {
            $cacheFile = Join-Path -Path $cacheDir -ChildPath $fileName
            Test-Path -LiteralPath $cacheFile | Should -BeTrue
            $firstLine = (Get-Content -LiteralPath $cacheFile -TotalCount 1)
            $firstLine | Should -Match '^# source: .+\|\d+$'
            $initialTicks[$fileName] = (Get-Item -LiteralPath $cacheFile).LastWriteTimeUtc.Ticks
        }

        Start-Sleep -Milliseconds 50

        $second = Invoke-ShellCommand `
            -FilePath $script:pwshCmd.Source `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText ". '$escapedProfile'; exit 0"

        $second.ExitCode | Should -Be 0
        $second.StdErr.Trim() | Should -BeNullOrEmpty

        foreach ($fileName in $expectedFiles) {
            $cacheFile = Join-Path -Path $cacheDir -ChildPath $fileName
            (Get-Item -LiteralPath $cacheFile).LastWriteTimeUtc.Ticks | Should -Be $initialTicks[$fileName]
        }

        # Verify cache invalidation when source header becomes stale
        $probeFile = Join-Path -Path $cacheDir -ChildPath $expectedFiles[0]
        Set-Content -LiteralPath $probeFile -Value "# source: stale|0`n" -Encoding UTF8

        $third = Invoke-ShellCommand `
            -FilePath $script:pwshCmd.Source `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText ". '$escapedProfile'; exit 0"

        $third.ExitCode | Should -Be 0
        $third.StdErr.Trim() | Should -BeNullOrEmpty
        (Get-Content -LiteralPath $probeFile -TotalCount 1) | Should -Not -Be '# source: stale|0'
        (Get-Content -LiteralPath $probeFile -TotalCount 1) | Should -Match '^# source: .+\|\d+$'
    }

    It 'Refresh-Profile emits reload timing and preserves __zoxide_hook in prompt' {
        if (-not $script:pwshCmd) {
            Set-ItResult -Skipped -Because 'pwsh is not installed on PATH'
            return
        }

        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ("refresh_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null

        $escapedProfile = $script:profilePath -replace "'", "''"
        $cmd = @"
. '$escapedProfile'
`$info = Refresh-Profile 6>&1 | ForEach-Object { `$_.ToString() }
Write-Output ("INFO=" + (`$info -join ';'))
`$promptDef = (Get-Item -Path 'Function:\prompt' -ErrorAction SilentlyContinue).Definition
Write-Output ("HAS_ZOXIDE_HOOK=" + (`$promptDef -match '__zoxide_hook'))
"@

        $res = Invoke-ShellCommand `
            -FilePath $script:pwshCmd.Source `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText $cmd

        $res.ExitCode | Should -Be 0
        $res.StdErr.Trim() | Should -BeNullOrEmpty
        $res.StdOut | Should -Match 'INFO=\[profile reloaded in \d+ ms\]'

        if (Get-Command -Name 'zoxide' -ErrorAction SilentlyContinue) {
            $res.StdOut | Should -Match 'HAS_ZOXIDE_HOOK=True'
        }
    }

    It 'Get-ChildItemEza accepts multiple flags and arguments cleanly' {
        $shellExe = if ($script:pwshCmd) { $script:pwshCmd.Source } else { (Get-Process -Id $PID).Path }
        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ("eza_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null

        $escapedProfile = $script:profilePath -replace "'", "''"
        $cmd = @"
. '$escapedProfile'
function eza { `$args -join '|' }
`$withArgs = Get-ChildItemEza --tree -L 2 -d -D -o -i -w 80 '.\bin'
`$noArgs = Get-ChildItemEza
Write-Output ("WITH_ARGS=" + `$withArgs)
Write-Output ("NO_ARGS=" + `$noArgs)
Write-Output ("CWD=" + (Get-Location).Path)
"@

        $res = Invoke-ShellCommand `
            -FilePath $shellExe `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -CommandText $cmd

        $res.ExitCode | Should -Be 0
        $res.StdErr.Trim() | Should -BeNullOrEmpty
        $res.StdOut | Should -Match 'WITH_ARGS=.*--tree\|-L\|2\|-d\|-D\|-o\|-i\|-w\|80\|\.\\bin'
        $lines = @($res.StdOut -split "`r?`n")
        $cwdLine = $lines | Where-Object { $_ -like 'CWD=*' } | Select-Object -First 1
        $noArgsLine = $lines | Where-Object { $_ -like 'NO_ARGS=*' } | Select-Object -First 1
        $cwd = $cwdLine.Substring(4)
        $noArgsLine | Should -BeLike "*$cwd"
    }

    It 'does not set AllScope on cat or ls aliases in PowerShell 7 and 5.1' {
        $hasBat = [bool](Get-Command -Name 'bat' -ErrorAction SilentlyContinue)
        $hasEza = [bool](Get-Command -Name 'eza' -ErrorAction SilentlyContinue)
        if (-not $hasBat -and -not $hasEza) {
            Set-ItResult -Skipped -Because 'Neither bat nor eza is installed on PATH'
            return
        }

        $shells = New-Object 'System.Collections.Generic.List[string]'
        if ($script:pwshCmd) { $shells.Add($script:pwshCmd.Source) }
        if ($script:winPsCmd) { $shells.Add($script:winPsCmd.Source) }

        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ("alias_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null
        $escapedProfile = $script:profilePath -replace "'", "''"

        $cmd = @"
. '$escapedProfile'
`$cat = Get-Alias -Name cat -ErrorAction SilentlyContinue
`$ls = Get-Alias -Name ls -ErrorAction SilentlyContinue
Write-Output ("CAT=" + `$cat.Definition + "|" + `$cat.Options)
Write-Output ("LS=" + `$ls.Definition + "|" + `$ls.Options)
"@

        foreach ($shellExe in $shells) {
            $res = Invoke-ShellCommand `
                -FilePath $shellExe `
                -NoProfile `
                -LocalAppDataOverride $isolatedLocal `
                -XdgConfigHomeOverride $script:repoConfigDir `
                -CommandText $cmd

            $res.ExitCode | Should -Be 0
            $res.StdErr.Trim() | Should -BeNullOrEmpty
            if ($hasBat) {
                $res.StdOut | Should -Match 'CAT=bat\|None'
            }
            if ($hasEza) {
                $res.StdOut | Should -Match 'LS=Get-ChildItemEza\|None'
            }
        }
    }

    It 'sets FZF_DEFAULT_COMMAND, FZF_CTRL_T_COMMAND, and FZF_ALT_C_COMMAND using fd when fd is on PATH and respects pre-existing overrides' {
        $shellExe = if ($script:pwshCmd) { $script:pwshCmd.Source } else { (Get-Process -Id $PID).Path }
        $isolatedLocal = Join-Path -Path $TestDrive -ChildPath ('fzf_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $isolatedLocal -Force | Out-Null

        $pathOverride = $env:PATH
        if (-not (Get-Command -Name 'fd' -ErrorAction SilentlyContinue)) {
            $shimDir = Join-Path -Path $TestDrive -ChildPath ('fd_shim_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $shimDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path -Path $shimDir -ChildPath 'fd.cmd') -Value '@echo off' -Encoding ASCII
            $pathOverride = "$shimDir;$env:PATH"
        }

        $escapedProfile = $script:profilePath -replace "'", "''"
        $cmd = @"
. '$escapedProfile'
Write-Output ("DEFAULT=" + `$env:FZF_DEFAULT_COMMAND)
Write-Output ("CTRL_T=" + `$env:FZF_CTRL_T_COMMAND)
Write-Output ("ALT_C=" + `$env:FZF_ALT_C_COMMAND)
"@

        $resUnset = Invoke-ShellCommand `
            -FilePath $shellExe `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -EnvOverrides @{
                PATH                = $pathOverride
                FZF_DEFAULT_COMMAND = $null
                FZF_CTRL_T_COMMAND  = $null
                FZF_ALT_C_COMMAND   = $null
            } `
            -CommandText $cmd

        $resUnset.ExitCode | Should -Be 0
        $resUnset.StdErr.Trim() | Should -BeNullOrEmpty
        $resUnset.StdOut | Should -Match 'DEFAULT=fd .*--hidden.*--follow.*--exclude \.git'
        $resUnset.StdOut | Should -Match 'CTRL_T=fd .*--hidden.*--follow.*--exclude \.git'
        $resUnset.StdOut | Should -Match 'ALT_C=fd .*--type d.*--hidden.*--follow.*--exclude \.git'

        $resPreset = Invoke-ShellCommand `
            -FilePath $shellExe `
            -NoProfile `
            -LocalAppDataOverride $isolatedLocal `
            -XdgConfigHomeOverride $script:repoConfigDir `
            -EnvOverrides @{
                PATH                = $pathOverride
                FZF_DEFAULT_COMMAND = 'custom-default-cmd'
                FZF_CTRL_T_COMMAND  = 'custom-ctrl-t-cmd'
                FZF_ALT_C_COMMAND   = 'custom-alt-c-cmd'
            } `
            -CommandText $cmd

        $resPreset.ExitCode | Should -Be 0
        $resPreset.StdErr.Trim() | Should -BeNullOrEmpty
        $resPreset.StdOut | Should -Match 'DEFAULT=custom-default-cmd'
        $resPreset.StdOut | Should -Match 'CTRL_T=custom-ctrl-t-cmd'
        $resPreset.StdOut | Should -Match 'ALT_C=custom-alt-c-cmd'
    }
}
