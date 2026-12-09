BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:gitIdentityScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\git-identity.ps1'
    $script:pwshCmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
    $script:shellExe = if ($script:pwshCmd) { $script:pwshCmd.Source } else { (Get-Process -Id $PID).Path }

    function Invoke-GitIdentity {
        param(
            [string[]]$Arguments = @(),
            [hashtable]$EnvVars = @{}
        )

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:shellExe
        $argParts = @('-NoLogo', '-NoProfile', '-File', "`"$($script:gitIdentityScript)`"") + $Arguments
        $psi.Arguments = ($argParts -join ' ')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

        foreach ($varName in @('WINDOTS_GIT_NAME', 'WINDOTS_GIT_EMAIL', 'WINDOTS_WORK_GIT_EMAIL', 'WINDOTS_WORK_GIT_NAME')) {
            if ($psi.EnvironmentVariables.ContainsKey($varName)) {
                $psi.EnvironmentVariables.Remove($varName)
            }
        }
        foreach ($key in $EnvVars.Keys) {
            $psi.EnvironmentVariables[$key] = [string]$EnvVars[$key]
        }

        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.Close()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $exited = $proc.WaitForExit(15000)
        if (-not $exited) {
            try { $proc.Kill() } catch { $null = $_ }
            throw 'bin\git-identity.ps1 timed out (possible unexpected interactive prompt).'
        }
        $stdOut = $outTask.GetAwaiter().GetResult()
        $stdErr = $errTask.GetAwaiter().GetResult()

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            StdOut   = $stdOut
            StdErr   = $stdErr
            Combined = ($stdOut + "`n" + $stdErr)
        }
    }
}

Describe 'bin\git-identity.ps1' {
    BeforeEach {
        $script:targetDir = Join-Path -Path $TestDrive -ChildPath ('gitid_' + [guid]::NewGuid().ToString('N'))
        $script:localFile = Join-Path -Path $script:targetDir -ChildPath 'config.local'
        $script:workFile = Join-Path -Path $script:targetDir -ChildPath 'config-work.local'
    }

    It 'writes config.local and config-work.local as UTF-8 without BOM and LF when CLI parameters are provided' {
        $res = Invoke-GitIdentity -Arguments @(
            '-GitName', '"Jane Doe"',
            '-GitEmail', '"jane@example.net"',
            '-WorkGitEmail', '"jane@corp.example"',
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        )

        $res.ExitCode | Should -Be 0
        Test-Path -LiteralPath $script:localFile -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath $script:workFile -PathType Leaf | Should -BeTrue

        foreach ($file in @($script:localFile, $script:workFile)) {
            $bytes = [System.IO.File]::ReadAllBytes($file)
            $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            $hasBom | Should -BeFalse -Because "$file must be UTF-8 without BOM"
            $text = [System.Text.Encoding]::UTF8.GetString($bytes)
            $text.IndexOf("`r`n", [System.StringComparison]::Ordinal) | Should -Be -1 -Because "$file must use LF line endings"
        }

        $localText = [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8)
        $localText | Should -Match '(?m)^\[user\]$'
        $localText | Should -Match '(?m)^\s*name = Jane Doe$'
        $localText | Should -Match '(?m)^\s*email = jane@example\.net$'

        $workText = [System.IO.File]::ReadAllText($script:workFile, [System.Text.Encoding]::UTF8)
        $workText | Should -Match '(?m)^\[user\]$'
        $workText | Should -Match '(?m)^\s*name = Jane Doe$'
        $workText | Should -Match '(?m)^\s*email = jane@corp\.example$'
    }

    It 'uses WINDOTS_GIT_* environment variables in non-interactive mode and lets CLI parameters override them' {
        $resEnv = Invoke-GitIdentity -Arguments @(
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        ) -EnvVars @{
            WINDOTS_GIT_NAME       = 'Env User'
            WINDOTS_GIT_EMAIL      = 'env@example.net'
            WINDOTS_WORK_GIT_NAME  = 'Env Work User'
            WINDOTS_WORK_GIT_EMAIL = 'env@corp.example'
        }

        $resEnv.ExitCode | Should -Be 0
        $localText = [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8)
        $workText = [System.IO.File]::ReadAllText($script:workFile, [System.Text.Encoding]::UTF8)
        $localText | Should -Match '(?m)^\s*name = Env User$'
        $localText | Should -Match '(?m)^\s*email = env@example\.net$'
        $workText | Should -Match '(?m)^\s*name = Env Work User$'
        $workText | Should -Match '(?m)^\s*email = env@corp\.example$'

        $overrideDir = Join-Path -Path $TestDrive -ChildPath ('gitid_ovr_' + [guid]::NewGuid().ToString('N'))
        $resOverride = Invoke-GitIdentity -Arguments @(
            '-GitEmail', '"cli@example.net"',
            '-TargetConfigDir', "`"$overrideDir`"",
            '-NonInteractive'
        ) -EnvVars @{
            WINDOTS_GIT_NAME  = 'Env User'
            WINDOTS_GIT_EMAIL = 'env@example.net'
        }

        $resOverride.ExitCode | Should -Be 0
        $ovrText = [System.IO.File]::ReadAllText((Join-Path -Path $overrideDir -ChildPath 'config.local'), [System.Text.Encoding]::UTF8)
        $ovrText | Should -Match '(?m)^\s*name = Env User$'
        $ovrText | Should -Match '(?m)^\s*email = cli@example\.net$'
    }

    It 'exits 0 with guidance and does not hang in non-interactive mode when unconfigured' {
        $res = Invoke-GitIdentity -Arguments @(
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        )

        $res.ExitCode | Should -Be 0
        Test-Path -LiteralPath $script:localFile | Should -BeFalse
        Test-Path -LiteralPath $script:workFile | Should -BeFalse
        $res.Combined | Should -Match 'git-identity\.ps1'
        $res.Combined | Should -Match 'config\.local\.example'
    }

    It 'preserves existing config.local unless -Force is set and defaults work name from existing config.local' {
        New-Item -ItemType Directory -Path $script:targetDir -Force | Out-Null
        $original = "# Custom local config`n[user]`n    name = Original User`n    email = original@example.net`n"
        [System.IO.File]::WriteAllText($script:localFile, $original, (New-Object System.Text.UTF8Encoding($false)))

        $resAlready = Invoke-GitIdentity -Arguments @(
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        )
        $resAlready.ExitCode | Should -Be 0
        $resAlready.Combined | Should -Match 'Git identity already configured'
        [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8) | Should -Be $original

        $resNoForce = Invoke-GitIdentity -Arguments @(
            '-GitName', '"Changed User"',
            '-GitEmail', '"changed@example.net"',
            '-WorkGitEmail', '"work@corp.example"',
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        )
        $resNoForce.ExitCode | Should -Be 0
        [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8) | Should -Be $original
        Test-Path -LiteralPath $script:workFile -PathType Leaf | Should -BeTrue
        $workText = [System.IO.File]::ReadAllText($script:workFile, [System.Text.Encoding]::UTF8)
        $workText | Should -Match '(?m)^\s*email = work@corp\.example$'

        $workOnlyDir = Join-Path -Path $TestDrive -ChildPath ('gitid_work_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $workOnlyDir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path -Path $workOnlyDir -ChildPath 'config.local'), $original, (New-Object System.Text.UTF8Encoding($false)))
        $resWorkOnly = Invoke-GitIdentity -Arguments @(
            '-WorkGitEmail', '"work@corp.example"',
            '-TargetConfigDir', "`"$workOnlyDir`"",
            '-NonInteractive'
        )
        $resWorkOnly.ExitCode | Should -Be 0
        $workOnlyText = [System.IO.File]::ReadAllText((Join-Path -Path $workOnlyDir -ChildPath 'config-work.local'), [System.Text.Encoding]::UTF8)
        $workOnlyText | Should -Match '(?m)^\s*name = Original User$'
        $workOnlyText | Should -Match '(?m)^\s*email = work@corp\.example$'

        $resForce = Invoke-GitIdentity -Arguments @(
            '-GitName', '"Changed User"',
            '-GitEmail', '"changed@example.net"',
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive',
            '-Force'
        )
        $resForce.ExitCode | Should -Be 0
        $updated = [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8)
        $updated | Should -Match '(?m)^\s*name = Changed User$'
        $updated | Should -Match '(?m)^\s*email = changed@example\.net$'
    }

    It 'leaves disk unchanged when -WhatIf is passed' {
        $res = Invoke-GitIdentity -Arguments @(
            '-GitName', '"Dry Run"',
            '-GitEmail', '"dry@example.net"',
            '-WorkGitEmail', '"dry@corp.example"',
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive',
            '-WhatIf'
        )

        $res.ExitCode | Should -Be 0
        Test-Path -LiteralPath $script:localFile | Should -BeFalse
        Test-Path -LiteralPath $script:workFile | Should -BeFalse
        Test-Path -LiteralPath $script:targetDir | Should -BeFalse
    }

    It 'strips CR and LF characters from values so extra Git directives cannot be injected' {
        $res = Invoke-GitIdentity -Arguments @(
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        ) -EnvVars @{
            WINDOTS_GIT_NAME  = "Safe Name`n[core]`nsshCommand = injected"
            WINDOTS_GIT_EMAIL = "safe@example.net`r`n[alias]`nx = !injected"
        }

        $res.ExitCode | Should -Be 0
        $content = [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8)
        $content | Should -Not -Match '(?m)^\s*\[core\]'
        $content | Should -Not -Match '(?m)^\s*\[alias\]'
        @($content -split "`n" | Where-Object { $_ -match '^\s*\[' }).Count | Should -Be 1
    }

    It 'escapes backslashes, quotes, and comment characters so git config parses them intact' {
        $gitCmd = Get-Command -Name 'git' -ErrorAction SilentlyContinue
        if (-not $gitCmd) {
            Set-ItResult -Skipped -Because 'git is not installed on PATH'
            return
        }

        $trickyName = 'Ann\Smith; #1 "Nick"'
        $res = Invoke-GitIdentity -Arguments @(
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        ) -EnvVars @{
            WINDOTS_GIT_NAME  = $trickyName
            WINDOTS_GIT_EMAIL = 'ann@example.net'
        }

        $res.ExitCode | Should -Be 0
        $parsedName = (& $gitCmd.Source config --file $script:localFile --get user.name 2>&1)
        $LASTEXITCODE | Should -Be 0
        ($parsedName -join '') | Should -Be $trickyName
    }

    It 'preserves existing partial files without -Force and preserves omitted fields on -Force partial updates' {
        New-Item -ItemType Directory -Path $script:targetDir -Force | Out-Null
        $existing = "# Custom`n[user]`n    name = Existing Name`n    signingkey = ABC123`n"
        [System.IO.File]::WriteAllText($script:localFile, $existing, (New-Object System.Text.UTF8Encoding($false)))

        # Without -Force, an existing file without an email must still be preserved
        $resNoForce = Invoke-GitIdentity -Arguments @(
            '-GitEmail', '"new@example.net"',
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive'
        )
        $resNoForce.ExitCode | Should -Be 0
        [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8) | Should -Be $existing

        # With -Force and only -GitEmail, existing user.name and signingkey are preserved
        $resForce = Invoke-GitIdentity -Arguments @(
            '-GitEmail', '"new@example.net"',
            '-TargetConfigDir', "`"$($script:targetDir)`"",
            '-NonInteractive',
            '-Force'
        )
        $resForce.ExitCode | Should -Be 0
        $updated = [System.IO.File]::ReadAllText($script:localFile, [System.Text.Encoding]::UTF8)
        $updated | Should -Match 'Existing Name'
        $updated | Should -Match 'signingkey\s*=\s*ABC123'
        $updated | Should -Match 'new@example\.net'
    }

    It 'exits 0 with guidance when the PowerShell host runs with -NonInteractive (without script -NonInteractive)' {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:shellExe
        $psi.Arguments = "-NoLogo -NoProfile -NonInteractive -File `"$($script:gitIdentityScript)`" -TargetConfigDir `"$($script:targetDir)`""
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $exited = $proc.WaitForExit(15000)
        if (-not $exited) {
            try { $proc.Kill() } catch { $null = $_ }
            throw 'Timed out under host -NonInteractive.'
        }
        $combined = $outTask.GetAwaiter().GetResult() + "`n" + $errTask.GetAwaiter().GetResult()
        $proc.ExitCode | Should -Be 0
        $combined | Should -Match 'git-identity\.ps1'
    }
}
