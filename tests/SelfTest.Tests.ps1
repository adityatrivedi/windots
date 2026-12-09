BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:selfTestScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\self-test.ps1'
    $script:repoConfig = Join-Path -Path $script:repoRoot -ChildPath '.config'
    $script:themeFile = Join-Path -Path $script:repoRoot -ChildPath 'packages\windows-terminal-theme.json'
    $script:configDirs = @(Get-ChildItem -LiteralPath $script:repoConfig -Directory | Select-Object -ExpandProperty Name)
    $script:pwshCmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
    $script:shellExe = if ($script:pwshCmd) { $script:pwshCmd.Source } else { (Get-Process -Id $PID).Path }

    $probeSrc = Join-Path -Path $TestDrive -ChildPath 'selftest_symlink_src'
    $probeDst = Join-Path -Path $TestDrive -ChildPath 'selftest_symlink_dst'
    New-Item -ItemType Directory -Path $probeSrc -Force | Out-Null
    $script:canCreateSymlink = $false
    try {
        New-Item -ItemType SymbolicLink -Path $probeDst -Target $probeSrc -ErrorAction Stop | Out-Null
        $script:canCreateSymlink = $true
    }
    catch {
        $script:canCreateSymlink = $false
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
                New-Item -ItemType SymbolicLink -Path $dst -Target $src -ErrorAction Stop | Out-Null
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

        $themeData = Get-Content -Raw -LiteralPath $script:themeFile | ConvertFrom-Json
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

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:shellExe
        $argsList = @(
            '-NoLogo', '-NoProfile',
            '-File', "`"$($script:selfTestScript)`"",
            '-TargetHomePath', "`"$($EnvInfo.HomePath)`"",
            '-TargetDocumentsPath', "`"$($EnvInfo.DocsPath)`"",
            '-SettingsPath', "`"$($EnvInfo.SettingsPath)`"",
            '-GitLocalConfigPath', "`"$($EnvInfo.GitLocalPath)`"",
            '-SkipPackages', '-SkipModules'
        )
        $psi.Arguments = ($argsList -join ' ')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

        $proc = [System.Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $stdOut = $proc.StandardOutput.ReadToEnd()
        $stdErr = $errTask.GetAwaiter().GetResult()
        $proc.WaitForExit()

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            StdOut   = $stdOut
            StdErr   = $stdErr
            Combined = ($stdOut + "`n" + $stdErr)
        }
    }
}

Describe 'bin\self-test.ps1' {
    It 'passes all checks in an isolated TestDrive setup with valid links, gitconfig, profile stub, and WT theme' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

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

    It 'fails ConfigLinks when a symlink points to a different target directory' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $envInfo = Initialize-IsolatedSelfTestEnv
        $targetName = $script:configDirs[0]
        $dst = Join-Path -Path $envInfo.HomeConfig -ChildPath $targetName
        [System.IO.Directory]::Delete($dst)

        $elsewhere = Join-Path -Path $envInfo.Root -ChildPath 'elsewhere'
        New-Item -ItemType Directory -Path $elsewhere -Force | Out-Null
        New-Item -ItemType SymbolicLink -Path $dst -Target $elsewhere -ErrorAction Stop | Out-Null

        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 1
        $res.Combined | Should -Match 'ConfigLinks: FAIL'
        $res.Combined | Should -Match 'target mismatch'
    }

    It 'fails ConfigLinks when a config link is missing' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $envInfo = Initialize-IsolatedSelfTestEnv
        $targetName = $script:configDirs[0]
        $dst = Join-Path -Path $envInfo.HomeConfig -ChildPath $targetName
        [System.IO.Directory]::Delete($dst)

        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 1
        $res.Combined | Should -Match 'ConfigLinks: FAIL'
        $res.Combined | Should -Match 'missing'
    }

    It 'fails ConfigLinks when a destination is a regular directory instead of a reparse point' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $envInfo = Initialize-IsolatedSelfTestEnv
        $targetName = $script:configDirs[0]
        $dst = Join-Path -Path $envInfo.HomeConfig -ChildPath $targetName
        [System.IO.Directory]::Delete($dst)
        New-Item -ItemType Directory -Path $dst -Force | Out-Null

        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 1
        $res.Combined | Should -Match 'ConfigLinks: FAIL'
        $res.Combined | Should -Match 'not a reparse point'
    }

    It 'fails GitConfigInclude when .gitconfig is missing or lacks the XDG include block' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $envInfo = Initialize-IsolatedSelfTestEnv -SkipGitConfig
        $resMissing = Invoke-SelfTest -EnvInfo $envInfo
        $resMissing.ExitCode | Should -Be 1
        $resMissing.Combined | Should -Match 'GitConfigInclude: FAIL'

        $gitconfig = Join-Path -Path $envInfo.HomePath -ChildPath '.gitconfig'
        [System.IO.File]::WriteAllText($gitconfig, "[user]`n    name = Test`n", (New-Object System.Text.UTF8Encoding($false)))
        $resNoInclude = Invoke-SelfTest -EnvInfo $envInfo
        $resNoInclude.ExitCode | Should -Be 1
        $resNoInclude.Combined | Should -Match 'GitConfigInclude: FAIL'
    }

    It 'fails ProfileStub when no profile stub exists under TargetDocumentsPath' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $envInfo = Initialize-IsolatedSelfTestEnv -SkipProfileStub
        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 1
        $res.Combined | Should -Match 'ProfileStub: FAIL'
    }

    It 'warns on WindowsTerminalTheme when schemes or themes are missing from settings.json without failing exit code' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $envInfo = Initialize-IsolatedSelfTestEnv -IncompleteTheme
        $res = Invoke-SelfTest -EnvInfo $envInfo

        $res.ExitCode | Should -Be 0
        $res.Combined | Should -Match 'WindowsTerminalTheme: WARN'
        $res.Combined | Should -Match 'Self-test passed with warnings'
    }

    It 'warns on GitIdentityConfigured when config.local is missing or uses a placeholder email without failing exit code' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $envMissing = Initialize-IsolatedSelfTestEnv -SkipGitIdentity
        $resMissing = Invoke-SelfTest -EnvInfo $envMissing
        $resMissing.ExitCode | Should -Be 0
        $resMissing.Combined | Should -Match 'GitIdentityConfigured: WARN'
        $resMissing.Combined | Should -Match 'Self-test passed with warnings'

        $envPlaceholder = Initialize-IsolatedSelfTestEnv -PlaceholderGitIdentity
        $resPlaceholder = Invoke-SelfTest -EnvInfo $envPlaceholder
        $resPlaceholder.ExitCode | Should -Be 0
        $resPlaceholder.Combined | Should -Match 'GitIdentityConfigured: WARN'
        $resPlaceholder.Combined | Should -Match 'Self-test passed with warnings'
    }
}
