BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:installScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\install.ps1'
    $script:auditScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\audit.ps1'
    $script:revertScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\revert.ps1'
    $script:updateScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\update.ps1'
    $script:shellExe = (Get-Process -Id $PID).Path
    $script:utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    $script:stubBinDir = Join-Path -Path $TestDrive -ChildPath 'stub-bin'
    New-Item -ItemType Directory -Path $script:stubBinDir -Force | Out-Null

    $wingetStubLines = @(
        '@echo off'
        'setlocal'
        'set "STUB_DIR=%WINGET_STUB_DIR%"'
        'if "%STUB_DIR%"=="" exit /b 99'
        '>>"%STUB_DIR%\calls.log" echo %*'
        'set "SUBCMD=%~1"'
        'set "SUBCMD2=%~2"'
        'set "PKG_ID="'
        'set "SRC=winget"'
        'set "HAS_USER_SCOPE=0"'
        'set "ADD_NAME="'
        'set "ADD_ARG="'
        ':parse'
        'if "%~1"=="" goto parsed'
        'if /I "%~1"=="--id" ('
        '    set "PKG_ID=%~2"'
        '    shift'
        '    shift'
        '    goto parse'
        ')'
        'if /I "%~1"=="--source" ('
        '    set "SRC=%~2"'
        '    shift'
        '    shift'
        '    goto parse'
        ')'
        'if /I "%~1"=="--scope" ('
        '    if /I "%~2"=="user" set "HAS_USER_SCOPE=1"'
        '    shift'
        '    shift'
        '    goto parse'
        ')'
        'if /I "%~1"=="--name" ('
        '    set "ADD_NAME=%~2"'
        '    shift'
        '    shift'
        '    goto parse'
        ')'
        'if /I "%~1"=="--arg" ('
        '    set "ADD_ARG=%~2"'
        '    shift'
        '    shift'
        '    goto parse'
        ')'
        'shift'
        'goto parse'
        ':parsed'
        'if /I "%SUBCMD%"=="list" goto do_list'
        'if /I "%SUBCMD%"=="source" goto do_source'
        'if /I "%SUBCMD%"=="install" goto do_install'
        'if /I "%SUBCMD%"=="uninstall" goto do_uninstall'
        'if /I "%SUBCMD%"=="upgrade" goto do_upgrade'
        'exit /b 0'
        ':do_list'
        'if not "%PKG_ID%"=="" ('
        '    if exist "%STUB_DIR%\list-%SRC%.txt" findstr /I /C:"%PKG_ID%" "%STUB_DIR%\list-%SRC%.txt"'
        '    if exist "%STUB_DIR%\installed-live.txt" findstr /I /C:"%PKG_ID%" "%STUB_DIR%\installed-live.txt"'
        '    exit /b 0'
        ')'
        'if exist "%STUB_DIR%\list-%SRC%.txt" type "%STUB_DIR%\list-%SRC%.txt"'
        'exit /b 0'
        ':do_source'
        'if /I "%SUBCMD2%"=="list" ('
        '    if exist "%STUB_DIR%\sources.txt" type "%STUB_DIR%\sources.txt"'
        '    exit /b 0'
        ')'
        'if /I "%SUBCMD2%"=="add" ('
        '    if exist "%STUB_DIR%\fail-source-%ADD_NAME%.flag" ('
        '        echo Failed to add source %ADD_NAME% 1>&2'
        '        exit /b 1'
        '    )'
        '    >>"%STUB_DIR%\sources.txt" echo %ADD_NAME%  %ADD_ARG%'
        '    exit /b 0'
        ')'
        'exit /b 0'
        ':do_install'
        'if "%HAS_USER_SCOPE%"=="1" ('
        '    if exist "%STUB_DIR%\fail-user-scope-%PKG_ID%.flag" ('
        '        echo No applicable installer found; see logs for more details. 1>&2'
        '        exit /b 1'
        '    )'
        ')'
        'if exist "%STUB_DIR%\fail-install-%PKG_ID%.flag" ('
        '    echo Installer failed for %PKG_ID%. 1>&2'
        '    exit /b 1'
        ')'
        '>>"%STUB_DIR%\installed-live.txt" echo %PKG_ID%  %PKG_ID%  1.0.0  %SRC%'
        'echo Successfully installed %PKG_ID%'
        'exit /b 0'
        ':do_uninstall'
        'if exist "%STUB_DIR%\fail-uninstall-%PKG_ID%.flag" ('
        '    echo Uninstall failed for %PKG_ID%. 1>&2'
        '    exit /b 1'
        ')'
        'echo Successfully uninstalled %PKG_ID%'
        'exit /b 0'
        ':do_upgrade'
        'if exist "%STUB_DIR%\upgrade-uptodate-%PKG_ID%.flag" ('
        '    echo Upgrade check completed.'
        '    exit /b -1978335189'
        ')'
        'if exist "%STUB_DIR%\fail-upgrade-%PKG_ID%.flag" ('
        '    echo Upgrade failed for %PKG_ID%. 1>&2'
        '    exit /b 1'
        ')'
        'echo Successfully upgraded %PKG_ID%'
        'exit /b 0'
    )
    [System.IO.File]::WriteAllText(
        (Join-Path -Path $script:stubBinDir -ChildPath 'winget.cmd'),
        ($wingetStubLines -join "`r`n") + "`r`n",
        $script:utf8NoBom
    )

    # Dedicated stub command on PATH for testing manifest "command" fallback
    [System.IO.File]::WriteAllText(
        (Join-Path -Path $script:stubBinDir -ChildPath 'faketool.cmd'),
        "@echo off`r`nexit /b 0`r`n",
        $script:utf8NoBom
    )

    function New-WingetFixture {
        param(
            [string]$WingetSnapshot = '',
            [hashtable]$ExtraSnapshots = @{},
            [string]$SourcesText = "Name    Argument`n--------------------------`nwinget  https://cdn.winget.microsoft.com/cache`n",
            [string[]]$Flags = @()
        )
        $dir = Join-Path -Path $TestDrive -ChildPath ('fixture_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null

        if ($WingetSnapshot) {
            $norm = ($WingetSnapshot -replace "`r?`n", "`r`n").TrimEnd("`r", "`n") + "`r`n"
            [System.IO.File]::WriteAllText((Join-Path -Path $dir -ChildPath 'list-winget.txt'), $norm, $script:utf8NoBom)
        }
        foreach ($src in $ExtraSnapshots.Keys) {
            $norm = ($ExtraSnapshots[$src] -replace "`r?`n", "`r`n").TrimEnd("`r", "`n") + "`r`n"
            [System.IO.File]::WriteAllText((Join-Path -Path $dir -ChildPath "list-$src.txt"), $norm, $script:utf8NoBom)
        }
        if ($SourcesText) {
            $norm = ($SourcesText -replace "`r?`n", "`r`n").TrimEnd("`r", "`n") + "`r`n"
            [System.IO.File]::WriteAllText((Join-Path -Path $dir -ChildPath 'sources.txt'), $norm, $script:utf8NoBom)
        }
        foreach ($flag in $Flags) {
            [System.IO.File]::WriteAllText((Join-Path -Path $dir -ChildPath $flag), '1', $script:utf8NoBom)
        }
        return $dir
    }

    function Write-FixtureManifest {
        param(
            [Parameter(Mandatory)][string]$FixtureDir,
            [Parameter(Mandatory)][string]$Content,
            [string]$FileName = 'manifest.json'
        )
        $path = Join-Path -Path $FixtureDir -ChildPath $FileName
        [System.IO.File]::WriteAllText($path, $Content, $script:utf8NoBom)
        return $path
    }

    function Get-WingetCalls {
        param([Parameter(Mandatory)][string]$FixtureDir)
        $logPath = Join-Path -Path $FixtureDir -ChildPath 'calls.log'
        if (-not (Test-Path -LiteralPath $logPath)) { return @() }
        return @(Get-Content -LiteralPath $logPath | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    }

    function Invoke-StubbedScript {
        param(
            [Parameter(Mandatory)][string]$ScriptPath,
            [Parameter(Mandatory)][string]$FixtureDir,
            [string[]]$Arguments = @(),
            [switch]$ConfirmFalse
        )
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:shellExe
        if ($ConfirmFalse) {
            # Windows PowerShell 5.1 -File cannot bind -Confirm:$false as a SwitchParameter;
            # invoke via -Command so both PS 7 and PS 5.1 bind -Confirm:$false cleanly.
            $escapedScript = $ScriptPath -replace "'", "''"
            $cmd = "& '$escapedScript' " + ($Arguments -join ' ') + ' -Confirm:$false'
            $psi.Arguments = "-NoLogo -NoProfile -NonInteractive -Command `"$cmd`""
        }
        else {
            $argParts = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', "`"$ScriptPath`"") + $Arguments
            $psi.Arguments = ($argParts -join ' ')
        }
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $psi.EnvironmentVariables['PATH'] = "$($script:stubBinDir);$($env:PATH)"
        $psi.EnvironmentVariables['WINGET_STUB_DIR'] = $FixtureDir

        $proc = [System.Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $stdOut = $proc.StandardOutput.ReadToEnd()
        $stdErr = $errTask.GetAwaiter().GetResult()
        $proc.WaitForExit()

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            StdOut   = $stdOut
            StdErr   = $stdErr
            Calls    = @(Get-WingetCalls -FixtureDir $FixtureDir)
        }
    }
}

Describe 'bin\install.ps1 (stubbed winget)' {
    It 'skips packages already in snapshot and packages whose command is available on PATH' {
        $snapshot = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Already Here        Fake.AlreadyInstalled       1.2.3                     winget
'@
        $fixture = New-WingetFixture -WingetSnapshot $snapshot
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.AlreadyInstalled" },
  { "id": "Fake.PathTool", "command": "faketool" }
]
'@

        $res = Invoke-StubbedScript -ScriptPath $script:installScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$manifest`"")
        $res.ExitCode | Should -Be 0
        $res.StdOut | Should -Match 'Already installed: Fake\.AlreadyInstalled\.'
        $res.StdOut | Should -Match 'Already available on PATH: Fake\.PathTool \(faketool\)\.'
        @($res.Calls | Where-Object { $_ -match '^install\s' }).Count | Should -Be 0
    }

    It 'retries default scope without --scope user when user-scope install fails with No applicable installer found' {
        $fixture = New-WingetFixture -Flags @('fail-user-scope-Fake.FallbackPkg.flag')
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.FallbackPkg" }
]
'@

        $res = Invoke-StubbedScript -ScriptPath $script:installScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$manifest`"")
        $res.ExitCode | Should -Be 0
        $res.StdOut | Should -Match 'Retrying Fake\.FallbackPkg with default scope'
        $res.StdOut | Should -Match 'Installed: Fake\.FallbackPkg\.'

        $installCalls = @($res.Calls | Where-Object { $_ -match '^install\s' })
        $installCalls.Count | Should -Be 2
        $installCalls[0] | Should -Match '--id Fake\.FallbackPkg'
        $installCalls[0] | Should -Match '--scope user'
        $installCalls[1] | Should -Match '--id Fake\.FallbackPkg'
        $installCalls[1] | Should -Not -Match '--scope user'
    }

    It 'registers a custom explicit winget source before installing and passes --source and --installer-type' {
        $fixture = New-WingetFixture
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  {
    "id": "Custom.MsiPkg",
    "scope": "machine",
    "source": "customsrc",
    "sourceArg": "https://pkgs.example.invalid/winget",
    "sourceType": "Microsoft.Rest",
    "installerType": "msi"
  }
]
'@

        $res = Invoke-StubbedScript -ScriptPath $script:installScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$manifest`"")
        $res.ExitCode | Should -Be 0
        $res.StdOut | Should -Match 'Installed: Custom\.MsiPkg\.'

        $addIdx = -1
        $installIdx = -1
        for ($i = 0; $i -lt $res.Calls.Count; $i++) {
            if ($addIdx -lt 0 -and $res.Calls[$i] -match '^source add\s') { $addIdx = $i }
            if ($installIdx -lt 0 -and $res.Calls[$i] -match '^install\s') { $installIdx = $i }
        }
        $addIdx | Should -BeGreaterOrEqual 0
        $installIdx | Should -BeGreaterThan $addIdx

        $res.Calls[$addIdx] | Should -Match '--name customsrc'
        $res.Calls[$addIdx] | Should -Match '--arg https://pkgs\.example\.invalid/winget'
        $res.Calls[$addIdx] | Should -Match '--type Microsoft\.Rest'
        $res.Calls[$addIdx] | Should -Match '--explicit'

        $res.Calls[$installIdx] | Should -Match '--id Custom\.MsiPkg'
        $res.Calls[$installIdx] | Should -Match '--source customsrc'
        $res.Calls[$installIdx] | Should -Match '--installer-type msi'
        $res.Calls[$installIdx] | Should -Not -Match '--scope user'
    }

    It 'continues installing subsequent packages when an earlier package fails' {
        $fixture = New-WingetFixture -Flags @('fail-install-Fake.BrokenPkg.flag')
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.BrokenPkg" },
  { "id": "Fake.GoodPkg" }
]
'@

        $res = Invoke-StubbedScript -ScriptPath $script:installScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$manifest`"")
        $res.ExitCode | Should -Be 0
        $res.StdOut | Should -Match 'Installation failed for Fake\.BrokenPkg'
        $res.StdOut | Should -Match 'Installed: Fake\.GoodPkg\.'

        $installCalls = @($res.Calls | Where-Object { $_ -match '^install\s' })
        @($installCalls | Where-Object { $_ -match '--id Fake\.BrokenPkg' }).Count | Should -Be 1
        @($installCalls | Where-Object { $_ -match '--id Fake\.GoodPkg' }).Count | Should -Be 1
    }
}

Describe 'bin\audit.ps1 (stubbed winget)' {
    It 'exits 0 when all packages are installed or available externally via PATH' {
        $wingetSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Managed Tool        Fake.Managed                1.0.0                     winget
'@
        $customSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Custom Tool         Custom.Tool                 3.4.5                     customsrc
'@
        $fixture = New-WingetFixture -WingetSnapshot $wingetSnap -ExtraSnapshots @{ customsrc = $customSnap }
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.Managed", "version": "1.0.0", "pinned": true },
  { "id": "Custom.Tool", "source": "customsrc" },
  { "id": "Fake.ExternalTool", "command": "faketool" }
]
'@

        $res = Invoke-StubbedScript -ScriptPath $script:auditScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$manifest`"", '-Json')
        $res.ExitCode | Should -Be 0
        $res.StdOut | Should -Not -Match '\[ OK \]|ERROR'
        $rows = @($res.StdOut | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
        $rows.Count | Should -Be 3

        $managedRow = $rows | Where-Object { $_.Id -eq 'Fake.Managed' }
        $managedRow.Status | Should -Be 'Installed'
        $managedRow.Version | Should -Be '1.0.0'
        $managedRow.OK | Should -BeTrue

        $customRow = $rows | Where-Object { $_.Id -eq 'Custom.Tool' }
        $customRow.Status | Should -Be 'Installed'
        $customRow.Version | Should -Be '3.4.5'
        $customRow.OK | Should -BeTrue

        $extRow = $rows | Where-Object { $_.Id -eq 'Fake.ExternalTool' }
        $extRow.Status | Should -Be 'External'
        $extRow.Version | Should -Be 'PATH'
        $extRow.Note | Should -Be 'Available on PATH (faketool); not managed by winget'
        $extRow.OK | Should -BeTrue
    }

    It 'exits 1 for missing packages and pinned version drift, and -Json emits pure JSON without log noise' {
        $wingetSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Pinned Tool         Fake.PinnedPkg              1.0.0                     winget
'@
        $fixture = New-WingetFixture -WingetSnapshot $wingetSnap
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.PinnedPkg", "version": "2.0.0", "pinned": true },
  { "id": "Fake.PinnedExternal", "command": "faketool", "version": "2.0.0", "pinned": true },
  { "id": "Fake.MissingPkg", "command": "windots_nonexistent_cmd_9c8b7a" }
]
'@

        $res = Invoke-StubbedScript -ScriptPath $script:auditScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$manifest`"", '-Json')
        $res.ExitCode | Should -Be 1
        $res.StdOut | Should -Not -Match '\[ OK \]|\[INFO\]|ERROR|Audit detected'
        $res.StdErr.Trim() | Should -BeNullOrEmpty

        $rows = @($res.StdOut | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
        $rows.Count | Should -Be 3

        $driftRow = $rows | Where-Object { $_.Id -eq 'Fake.PinnedPkg' }
        $driftRow.Status | Should -Be 'Drift'
        $driftRow.Version | Should -Be '1.0.0'
        $driftRow.Expected | Should -Be '2.0.0'
        $driftRow.OK | Should -BeFalse

        $pinnedExtRow = $rows | Where-Object { $_.Id -eq 'Fake.PinnedExternal' }
        $pinnedExtRow.Status | Should -Be 'Drift'
        $pinnedExtRow.Note | Should -Be 'Available on PATH (faketool); cannot verify pinned version 2.0.0'
        $pinnedExtRow.OK | Should -BeFalse

        $missingRow = $rows | Where-Object { $_.Id -eq 'Fake.MissingPkg' }
        $missingRow.Status | Should -Be 'Missing'
        $missingRow.OK | Should -BeFalse
    }

    It 'exits 2 when -ManifestPath is missing or contains invalid JSON' {
        $fixture = New-WingetFixture
        $missingPath = Join-Path -Path $fixture -ChildPath 'does-not-exist.json'

        $resMissing = Invoke-StubbedScript -ScriptPath $script:auditScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$missingPath`"", '-Json')
        $resMissing.ExitCode | Should -Be 2

        $badManifest = Write-FixtureManifest -FixtureDir $fixture -Content '{ invalid json ['
        $resInvalid = Invoke-StubbedScript -ScriptPath $script:auditScript -FixtureDir $fixture -Arguments @('-ManifestPath', "`"$badManifest`"", '-Json')
        $resInvalid.ExitCode | Should -Be 2
    }
}

Describe 'bin\revert.ps1 -UninstallPackages (stubbed winget)' {
    It 'does not invoke winget uninstall when -WhatIf is passed' {
        $wingetSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Installed Tool      Fake.Installed              1.0.0                     winget
'@
        $fixture = New-WingetFixture -WingetSnapshot $wingetSnap
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.Installed" }
]
'@

        $res = Invoke-StubbedScript -ScriptPath $script:revertScript -FixtureDir $fixture -Arguments @('-UninstallPackages', '-ManifestPath', "`"$manifest`"", '-WhatIf')
        $res.ExitCode | Should -Be 0
        @($res.Calls | Where-Object { $_ -match '^uninstall\s' }).Count | Should -Be 0
    }

    It 'uninstalls present packages with -Confirm:$false, passes --source for custom sources, and skips absent ones' {
        $wingetSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Default Tool        Fake.DefaultPkg             1.0.0                     winget
Failing Tool        Fake.FailUninstall          1.0.0                     winget
'@
        $customSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Custom Tool         Custom.Pkg                  2.0.0                     customsrc
'@
        $fixture = New-WingetFixture `
            -WingetSnapshot $wingetSnap `
            -ExtraSnapshots @{ customsrc = $customSnap } `
            -Flags @('fail-uninstall-Fake.FailUninstall.flag')
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.DefaultPkg" },
  { "id": "Fake.NotInstalled" },
  { "id": "Fake.FailUninstall" },
  { "id": "Custom.Pkg", "source": "customsrc" }
]
'@

        $escapedManifest = "'" + ($manifest -replace "'", "''") + "'"
        $res = Invoke-StubbedScript `
            -ScriptPath $script:revertScript `
            -FixtureDir $fixture `
            -Arguments @('-UninstallPackages', '-ManifestPath', $escapedManifest) `
            -ConfirmFalse

        $res.ExitCode | Should -Be 0
        $uninstallCalls = @($res.Calls | Where-Object { $_ -match '^uninstall\s' })
        $uninstallCalls.Count | Should -Be 3

        $defaultCall = $uninstallCalls | Where-Object { $_ -match '--id Fake\.DefaultPkg' } | Select-Object -First 1
        $defaultCall | Should -Not -BeNullOrEmpty
        $defaultCall | Should -Match '^uninstall -e --id Fake\.DefaultPkg --silent --accept-source-agreements$'
        $defaultCall | Should -Not -Match '--source'

        $customCall = $uninstallCalls | Where-Object { $_ -match '--id Custom\.Pkg' } | Select-Object -First 1
        $customCall | Should -Not -BeNullOrEmpty
        $customCall | Should -Match '^uninstall -e --id Custom\.Pkg --silent --accept-source-agreements --source customsrc$'

        @($uninstallCalls | Where-Object { $_ -match '--id Fake\.NotInstalled' }).Count | Should -Be 0
        $res.StdOut | Should -Match 'Unable to uninstall Fake\.FailUninstall'
        $res.StdOut | Should -Match 'Uninstalled: Custom\.Pkg\.'
    }
}

Describe 'bin\update.ps1 (stubbed winget)' {
    It 'upgrades installed packages with --source and --installer-type, skips uninstalled ones, and treats -1978335189 as up to date' {
        $wingetSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Upgradable Tool     Fake.Upgradable             1.0.0          2.0.0      winget
UpToDate Tool       Fake.UpToDate               3.0.0                     winget
'@
        $customSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Custom Tool         Custom.MsiPkg               1.0.0          1.1.0      customsrc
'@
        $fixture = New-WingetFixture `
            -WingetSnapshot $wingetSnap `
            -ExtraSnapshots @{ customsrc = $customSnap } `
            -Flags @('upgrade-uptodate-Fake.UpToDate.flag')
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.Upgradable" },
  { "id": "Fake.UpToDate" },
  { "id": "Fake.NotInstalled" },
  { "id": "Custom.MsiPkg", "source": "customsrc", "installerType": "msi" }
]
'@

        $res = Invoke-StubbedScript `
            -ScriptPath $script:updateScript `
            -FixtureDir $fixture `
            -Arguments @('-ManifestPath', "`"$manifest`"", '-SkipNvim', '-SkipYazi', '-SkipCacheClear')

        $res.ExitCode | Should -Be 0
        $upgradeCalls = @($res.Calls | Where-Object { $_ -match '^upgrade\s' })
        $upgradeCalls.Count | Should -Be 3

        @($upgradeCalls | Where-Object { $_ -match '--id Fake\.Upgradable' -and $_ -match '--source winget' }).Count | Should -Be 1
        @($upgradeCalls | Where-Object { $_ -match '--id Fake\.UpToDate' -and $_ -match '--source winget' }).Count | Should -Be 1
        @($upgradeCalls | Where-Object { $_ -match '--id Custom\.MsiPkg' -and $_ -match '--source customsrc' -and $_ -match '--installer-type msi' }).Count | Should -Be 1
        @($upgradeCalls | Where-Object { $_ -match '--id Fake\.NotInstalled' }).Count | Should -Be 0

        $res.StdOut | Should -Match 'Upgraded: Fake\.Upgradable\.'
        $res.StdOut | Should -Match 'Up to date: Fake\.UpToDate\.'
        $res.StdOut | Should -Match 'Upgraded: Custom\.MsiPkg\.'
    }

    It 'does not invoke winget upgrade when -WhatIf is passed' {
        $wingetSnap = @'
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
Upgradable Tool     Fake.Upgradable             1.0.0          2.0.0      winget
'@
        $fixture = New-WingetFixture -WingetSnapshot $wingetSnap
        $manifest = Write-FixtureManifest -FixtureDir $fixture -Content @'
[
  { "id": "Fake.Upgradable" }
]
'@

        $res = Invoke-StubbedScript `
            -ScriptPath $script:updateScript `
            -FixtureDir $fixture `
            -Arguments @('-ManifestPath', "`"$manifest`"", '-SkipNvim', '-SkipYazi', '-SkipCacheClear', '-WhatIf')

        $res.ExitCode | Should -Be 0
        @($res.Calls | Where-Object { $_ -match '^upgrade\s' }).Count | Should -Be 0
    }
}
