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

    It 'nvim --headless passes Test-NeovimConfig.lua in standalone, vscode, and ssh modes' {
        $nvimCmd = Get-Command -Name 'nvim' -ErrorAction SilentlyContinue
        if (-not $nvimCmd) {
            Set-ItResult -Skipped -Because 'nvim is not installed on PATH'
            return
        }

        $testLua = Join-Path -Path $script:repoRoot -ChildPath 'tests\Test-NeovimConfig.lua'
        $savedXdg = $env:XDG_CONFIG_HOME
        $savedRoot = $env:WINDOTS_REPO_ROOT
        $savedMode = $env:WINDOTS_NVIM_TEST_MODE
        $savedSsh = $env:SSH_TTY
        try {
            $env:XDG_CONFIG_HOME = Join-Path -Path $script:repoRoot -ChildPath '.config'
            $env:WINDOTS_REPO_ROOT = $script:repoRoot

            # Standalone mode
            $env:WINDOTS_NVIM_TEST_MODE = 'standalone'
            Remove-Item -Path 'Env:SSH_TTY' -ErrorAction SilentlyContinue
            $outStandalone = & $nvimCmd.Source --headless "+luafile $testLua" +qa 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ("standalone output: " + ($outStandalone -join "`n"))

            # VS Code mode
            $env:WINDOTS_NVIM_TEST_MODE = 'vscode'
            $outVscode = & $nvimCmd.Source --headless --cmd 'let g:vscode=1' "+luafile $testLua" +qa 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ("vscode output: " + ($outVscode -join "`n"))

            # SSH copy-only OSC 52 mode
            $env:WINDOTS_NVIM_TEST_MODE = 'ssh'
            $env:SSH_TTY = '/dev/pts/0'
            $outSsh = & $nvimCmd.Source --headless "+luafile $testLua" +qa 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ("ssh output: " + ($outSsh -join "`n"))
        }
        finally {
            $env:XDG_CONFIG_HOME = $savedXdg
            $env:WINDOTS_REPO_ROOT = $savedRoot
            $env:WINDOTS_NVIM_TEST_MODE = $savedMode
            $env:SSH_TTY = $savedSsh
        }
    }
}
