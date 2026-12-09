BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:updateScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\update.ps1'
    $script:pwshCmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
    $script:shellExe = if ($script:pwshCmd) { $script:pwshCmd.Source } else { (Get-Process -Id $PID).Path }

    function Invoke-UpdateScript {
        param(
            [string[]]$Arguments = @(),
            [string]$LocalAppDataOverride
        )

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:shellExe
        $argParts = @('-NoLogo', '-NoProfile', '-File', "`"$($script:updateScript)`"") + $Arguments
        $psi.Arguments = ($argParts -join ' ')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

        if ($LocalAppDataOverride) {
            $psi.EnvironmentVariables['LOCALAPPDATA'] = $LocalAppDataOverride
        }

        $proc = [System.Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $stdOut = $proc.StandardOutput.ReadToEnd()
        $stdErr = $errTask.GetAwaiter().GetResult()
        $proc.WaitForExit()

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            StdOut   = $stdOut
            StdErr   = $stdErr
        }
    }
}

Describe 'bin\update.ps1' {
    BeforeEach {
        $script:isolatedLocal = Join-Path -Path $TestDrive -ChildPath ('local_' + [guid]::NewGuid().ToString('N'))
        $script:cacheDir = Join-Path -Path $script:isolatedLocal -ChildPath 'windots-cache'
        New-Item -ItemType Directory -Path $script:cacheDir -Force | Out-Null
        $script:sentinel = Join-Path -Path $script:cacheDir -ChildPath 'starship-init.ps1'
        Set-Content -LiteralPath $script:sentinel -Value '# cached init' -Encoding UTF8
    }

    It 'leaves the cache untouched and exits 0 when -WhatIf is passed' {
        $res = Invoke-UpdateScript -Arguments @('-WhatIf', '-Quiet') -LocalAppDataOverride $script:isolatedLocal

        $res.ExitCode | Should -Be 0
        Test-Path -LiteralPath $script:cacheDir -PathType Container | Should -BeTrue
        Test-Path -LiteralPath $script:sentinel -PathType Leaf | Should -BeTrue
        (Get-Content -LiteralPath $script:sentinel -Raw).Trim() | Should -Be '# cached init'
    }

    It 'clears an isolated LOCALAPPDATA\windots-cache directory cleanly when -SkipPackages -SkipNvim -SkipYazi are passed' {
        $res = Invoke-UpdateScript `
            -Arguments @('-SkipPackages', '-SkipNvim', '-SkipYazi', '-Quiet') `
            -LocalAppDataOverride $script:isolatedLocal

        $res.ExitCode | Should -Be 0
        $res.StdErr.Trim() | Should -BeNullOrEmpty
        Test-Path -LiteralPath $script:cacheDir | Should -BeFalse
    }

    It 'preserves the cache when -SkipCacheClear is passed' {
        $res = Invoke-UpdateScript `
            -Arguments @('-SkipPackages', '-SkipNvim', '-SkipYazi', '-SkipCacheClear', '-Quiet') `
            -LocalAppDataOverride $script:isolatedLocal

        $res.ExitCode | Should -Be 0
        Test-Path -LiteralPath $script:sentinel -PathType Leaf | Should -BeTrue
    }
}
