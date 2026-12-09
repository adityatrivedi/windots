BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:auditScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\audit.ps1'
    $script:revertScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\revert.ps1'
    $script:pwshCmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
}

Describe 'Live local-machine smoke tests' -Tag 'Live' {
    It 'bin\audit.ps1 -Json returns valid JSON' {
        $shellExe = if ($script:pwshCmd) { $script:pwshCmd.Source } else { (Get-Process -Id $PID).Path }
        $rawJson = & $shellExe -NoProfile -File $script:auditScript -Json -Quiet 2>$null | Out-String
        $exitCode = $LASTEXITCODE

        # Exit 0 = all installed, exit 1 = missing/drift detected, exit 2 = manifest error
        $exitCode | Should -BeIn @(0, 1)
        [string]::IsNullOrWhiteSpace($rawJson) | Should -BeFalse

        $parsed = @($rawJson | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
        $parsed.Count | Should -BeGreaterThan 0
        $null -ne $parsed[0].PSObject.Properties['Id'] | Should -BeTrue
        $null -ne $parsed[0].PSObject.Properties['Status'] | Should -BeTrue
    }

    It 'bin\revert.ps1 -All -WhatIf exits with code 0' {
        $shellExe = if ($script:pwshCmd) { $script:pwshCmd.Source } else { (Get-Process -Id $PID).Path }
        $null = & $shellExe -NoProfile -File $script:revertScript -All -WhatIf -Quiet 2>&1
        $LASTEXITCODE | Should -Be 0
    }

    It 'nvim --headless loads init.lua without errors' {
        $nvimCmd = Get-Command -Name 'nvim' -ErrorAction SilentlyContinue
        if (-not $nvimCmd) {
            Set-ItResult -Skipped -Because 'nvim is not installed on PATH'
            return
        }

        $savedXdg = $env:XDG_CONFIG_HOME
        if ([string]::IsNullOrWhiteSpace($savedXdg)) {
            $env:XDG_CONFIG_HOME = Join-Path -Path $script:repoRoot -ChildPath '.config'
        }
        try {
            $nvimOut = & $nvimCmd.Source --headless -c 'if !empty(v:errmsg) | echoerr v:errmsg | cquit 1 | endif' +qa 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            $env:XDG_CONFIG_HOME = $savedXdg
        }

        $exitCode | Should -Be 0
        ($nvimOut -join "`n").Trim() | Should -BeNullOrEmpty
    }

    It 'measures pwsh startup timing with and without profile (diagnostic)' {
        if (-not $script:pwshCmd) {
            Set-ItResult -Skipped -Because 'pwsh is not installed on PATH'
            return
        }

        $swNoProfile = [System.Diagnostics.Stopwatch]::StartNew()
        $null = & $script:pwshCmd.Source -NoLogo -NoProfile -Command 'exit 0' 2>&1
        $swNoProfile.Stop()
        $noProfileExit = $LASTEXITCODE

        $swWithProfile = [System.Diagnostics.Stopwatch]::StartNew()
        $null = & $script:pwshCmd.Source -NoLogo -Command 'exit 0' 2>&1
        $swWithProfile.Stop()
        $withProfileExit = $LASTEXITCODE

        $deltaMs = $swWithProfile.ElapsedMilliseconds - $swNoProfile.ElapsedMilliseconds
        Write-Information -MessageData "[DIAG] pwsh startup: -NoProfile = $($swNoProfile.ElapsedMilliseconds) ms, with profile = $($swWithProfile.ElapsedMilliseconds) ms (delta = $deltaMs ms)" -InformationAction Continue

        $noProfileExit | Should -Be 0
        $withProfileExit | Should -Be 0
    }
}
