BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:selfTestScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\self-test.ps1'
    $script:repoConfig = Join-Path -Path $script:repoRoot -ChildPath '.config'
    $script:themeFile = Join-Path -Path $script:repoRoot -ChildPath 'packages\windows-terminal-theme.json'
    $script:configDirs = @(Get-ChildItem -LiteralPath $script:repoConfig -Directory | Select-Object -ExpandProperty Name)

    $probeSrc = Join-Path -Path $TestDrive -ChildPath 'selftest_symlink_src'
    $probeDst = Join-Path -Path $TestDrive -ChildPath 'selftest_symlink_dst'
    New-Item -ItemType Directory -Path $probeSrc -Force | Out-Null
    $script:linkType = 'Junction'
    try {
        New-Item -ItemType SymbolicLink -Path $probeDst -Target $probeSrc -ErrorAction Stop | Out-Null
        $script:linkType = 'SymbolicLink'
    }
    catch {
        $script:linkType = 'Junction'
    }
    finally {
        Remove-Item -LiteralPath $probeDst -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $probeSrc -Recurse -Force -ErrorAction SilentlyContinue
    }

    function Initialize-IsolatedSelfTestEnv {
        param(
            [switch]$SkipConfigLinks,
            [switch]$SkipGitConfig,
            [switch]$SkipGitIdentity,
            [switch]$PlaceholderGitIdentity,
            [switch]$SkipProfileStub,
            [switch]$IncompleteTheme
        )

        $root = Join-Path -Path $TestDrive -ChildPath ('st_' + [guid]::NewGuid().ToString('N'))
        $homeDir = Join-Path -Path $root -ChildPath 'home'
        $homeCfg = Join-Path -Path $homeDir -ChildPath '.config'
        $docsDir = Join-Path -Path $root -ChildPath 'docs'
        $settingsPath = Join-Path -Path $root -ChildPath 'settings.json'
        $gitLocalPath = Join-Path -Path $root -ChildPath 'git-config.local'

        New-Item -ItemType Directory -Path $homeCfg -Force | Out-Null
        New-Item -ItemType Directory -Path $docsDir -Force | Out-Null

        if (-not $SkipConfigLinks) {
            foreach ($dirName in $script:configDirs) {
                $src = Join-Path -Path $script:repoConfig -ChildPath $dirName
                $dst = Join-Path -Path $homeCfg -ChildPath $dirName
                New-Item -ItemType $script:linkType -Path $dst -Target $src -ErrorAction Stop | Out-Null
            }
        }

        if (-not $SkipGitConfig) {
            $gitconfig = Join-Path -Path $homeDir -ChildPath '.gitconfig'
            [System.IO.File]::WriteAllText(
                $gitconfig,
                "[include]`n    path = ~/.config/git/config`n",
                (New-Object System.Text.UTF8Encoding($false))
            )
        }

        if (-not $SkipGitIdentity) {
            $emailValue = if ($PlaceholderGitIdentity) { 'you@example.com' } else { 'tester@example.net' }
            [System.IO.File]::WriteAllText(
                $gitLocalPath,
                "[user]`n    name = Test User`n    email = $emailValue`n",
                (New-Object System.Text.UTF8Encoding($false))
            )
        }

        if (-not $SkipProfileStub) {
            $psDir = Join-Path -Path $docsDir -ChildPath 'PowerShell'
            New-Item -ItemType Directory -Path $psDir -Force | Out-Null
            $stub = Join-Path -Path $psDir -ChildPath 'Microsoft.PowerShell_profile.ps1'
            [System.IO.File]::WriteAllText(
                $stub,
                "# Dotfiles profile stub`n",
                (New-Object System.Text.UTF8Encoding($false))
            )
        }

        $themeData = [System.IO.File]::ReadAllText($script:themeFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($IncompleteTheme) {
            $wtObj = [ordered]@{
                schemes = @()
                themes  = @()
            }
        }
        else {
            $wtObj = [ordered]@{
                schemes = @($themeData.schemes)
                themes  = @($themeData.themes)
            }
        }
        $wtJson = (($wtObj | ConvertTo-Json -Depth 20) -replace "`r`n", "`n").TrimEnd("`n") + "`n"
        [System.IO.File]::WriteAllText($settingsPath, $wtJson, (New-Object System.Text.UTF8Encoding($false)))

        return [PSCustomObject]@{
            Root         = $root
            HomePath     = $homeDir
            HomeConfig   = $homeCfg
            DocsPath     = $docsDir
            SettingsPath = $settingsPath
            GitLocalPath = $gitLocalPath
        }
    }

    function Invoke-SelfTest {
        param(
            [Parameter(Mandatory)]$EnvInfo
        )

        $records = @(
            & $script:selfTestScript `
                -TargetHomePath $EnvInfo.HomePath `
                -TargetDocumentsPath $EnvInfo.DocsPath `
                -SettingsPath $EnvInfo.SettingsPath `
                -GitLocalConfigPath $EnvInfo.GitLocalPath `
                -SkipPackages `
                -SkipModules *>&1
        )
        $exitCode = $LASTEXITCODE
        $combined = ($records | ForEach-Object { $_.ToString() }) -join "`n"

        return [PSCustomObject]@{
            ExitCode = $exitCode
            Combined = $combined
        }
    }
}

Describe 'bin\self-test.ps1' {
    It 'passes all checks in an isolated TestDrive setup with valid links, gitconfig, profile stub, and WT theme' {
        $envInfo = Initialize-IsolatedSelfTestEnv
        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 0
        $res.Combined | Should -Match 'ConfigLinks: PASS'
        $res.Combined | Should -Match 'GitConfigInclude: PASS'
        $res.Combined | Should -Match 'GitIdentityConfigured: PASS'
        $res.Combined | Should -Match 'ProfileStub: PASS'
        $res.Combined | Should -Match 'WindowsTerminalTheme: PASS'
        $res.Combined | Should -Match 'All self-tests passed'
    }

    It 'warns without failing when GitIdentityConfigured and WindowsTerminalTheme are incomplete' {
        $envInfo = Initialize-IsolatedSelfTestEnv -PlaceholderGitIdentity -IncompleteTheme
        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 0
        $res.Combined | Should -Match 'GitIdentityConfigured: WARN'
        $res.Combined | Should -Match 'WindowsTerminalTheme: WARN'
        $res.Combined | Should -Match 'Self-test passed with warnings'
    }

    It 'fails with exit code 1 and reports issues across ConfigLinks, GitConfigInclude, ProfileStub, GitIdentityConfigured, and WindowsTerminalTheme' {
        $envInfo = Initialize-IsolatedSelfTestEnv -SkipGitConfig -SkipGitIdentity -SkipProfileStub -IncompleteTheme

        # Introduce all three ConfigLinks failure modes: target mismatch, missing, regular dir
        $mismatchDst = Join-Path -Path $envInfo.HomeConfig -ChildPath $script:configDirs[0]
        [System.IO.Directory]::Delete($mismatchDst)
        $elsewhere = Join-Path -Path $envInfo.Root -ChildPath 'elsewhere'
        New-Item -ItemType Directory -Path $elsewhere -Force | Out-Null
        New-Item -ItemType $script:linkType -Path $mismatchDst -Target $elsewhere -ErrorAction Stop | Out-Null

        $missingDst = Join-Path -Path $envInfo.HomeConfig -ChildPath $script:configDirs[1]
        [System.IO.Directory]::Delete($missingDst)

        $regularDst = Join-Path -Path $envInfo.HomeConfig -ChildPath $script:configDirs[2]
        [System.IO.Directory]::Delete($regularDst)
        New-Item -ItemType Directory -Path $regularDst -Force | Out-Null

        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 1
        $res.Combined | Should -Match 'ConfigLinks: FAIL'
        $res.Combined | Should -Match 'target mismatch'
        $res.Combined | Should -Match 'missing'
        $res.Combined | Should -Match 'not a reparse point'
        $res.Combined | Should -Match 'GitConfigInclude: FAIL'
        $res.Combined | Should -Match 'ProfileStub: FAIL'
        $res.Combined | Should -Match 'GitIdentityConfigured: WARN'
        $res.Combined | Should -Match 'WindowsTerminalTheme: WARN'
    }
}
