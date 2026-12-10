BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:auditScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\audit.ps1'
    $script:revertScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\revert.ps1'
    $script:shellExe = (Get-Process -Id $PID).Path
}

Describe 'Live local-machine smoke tests' -Tag 'Live' {
    It 'bin\audit.ps1 -Json returns valid JSON' {
        $rawJson = & $script:shellExe -NoProfile -File $script:auditScript -Json -Quiet 2>$null | Out-String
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
        $null = & $script:shellExe -NoProfile -File $script:revertScript -All -WhatIf -Quiet 2>&1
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
}
