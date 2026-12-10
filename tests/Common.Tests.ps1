BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:commonScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\_common.ps1'
}

Describe 'bin\_common.ps1 logging helpers' {
    BeforeEach {
        . $script:commonScript
    }

    Context 'initialization and log paths' {
        It 'works cleanly even when Initialize-DotfilesLogging is not explicitly called' {
            $out = Write-Info 'implicit init' 6>&1
            $out | Should -Not -BeNullOrEmpty
            $out.MessageData | Should -Be '[INFO] implicit init'
        }

        It 'Get-DotfilesLogPath returns a timestamped path under LOCALAPPDATA\windots\logs' {
            $path = Get-DotfilesLogPath -Prefix 'bootstrap'
            $path | Should -Match '[\\/]windots[\\/]logs[\\/]bootstrap-\d{8}-\d{6}\.log$'
        }
    }

    Context 'quiet mode and log file output' {
        It 'suppresses Write-Info and Write-Ok on console while still emitting warnings, errors, and timestamped log lines' {
            $logPath = Join-Path -Path $TestDrive -ChildPath ('logs\quiet_' + [guid]::NewGuid().ToString('N') + '.log')
            Initialize-DotfilesLogging -Quiet -LogFile $logPath

            $infoOut = Write-Info 'hidden on console' 6>&1
            $okOut = Write-Ok 'also hidden' 6>&1
            $warnOut = Write-Warn 'important warning' 3>&1
            $errOut = Write-Err 'important error' 2>&1

            $infoOut | Should -BeNullOrEmpty
            $okOut | Should -BeNullOrEmpty
            $warnOut.Message | Should -Be 'important warning'
            $errOut.Exception.Message | Should -Be 'important error'

            Test-Path -LiteralPath $logPath | Should -BeTrue
            $lines = @(Get-Content -LiteralPath $logPath)
            $lines.Count | Should -Be 4
            $lines[0] | Should -Match '^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] \[INFO\] hidden on console$'
            $lines[1] | Should -Match '^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] \[ OK \] also hidden$'
            $lines[2] | Should -Match '^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] \[WARN\] important warning$'
            $lines[3] | Should -Match '^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] \[ERR \] important error$'
        }
    }
}

Describe 'bin\_common.ps1 winget and file helpers' {
    BeforeAll {
        . $script:commonScript
    }

    Context 'Get-WingetManifest' {
        It 'normalizes string and object entries with expected defaults' {
            $manifestFile = Join-Path -Path $TestDrive -ChildPath 'manifest.json'
            $json = @'
[
  "Legacy.StringPkg",
  { "id": "Default.Pkg" },
  {
    "id": "Custom.Pkg",
    "scope": "machine",
    "source": "customsrc",
    "sourceArg": "https://example.invalid/winget",
    "sourceType": "Microsoft.PreIndexed.Package",
    "installerType": "msi",
    "version": "1.2.3",
    "pinned": true,
    "command": "  customcmd  "
  }
]
'@
            Set-Content -LiteralPath $manifestFile -Value $json -Encoding UTF8

            $entries = @(Get-WingetManifest -Path $manifestFile)
            $entries.Count | Should -Be 3

            $entries[0].Id | Should -Be 'Legacy.StringPkg'
            $entries[0].Scope | Should -Be 'user'
            $entries[0].Source | Should -Be 'winget'
            $entries[0].SourceArg | Should -BeNullOrEmpty
            $entries[0].SourceType | Should -Be 'Microsoft.Rest'
            $entries[0].InstallerType | Should -Be ''
            $entries[0].ExpectedVersion | Should -BeNullOrEmpty
            $entries[0].Pinned | Should -BeFalse
            $entries[0].Command | Should -BeNullOrEmpty

            $entries[1].Id | Should -Be 'Default.Pkg'
            $entries[1].Scope | Should -Be 'user'
            $entries[1].Source | Should -Be 'winget'
            $entries[1].Pinned | Should -BeFalse
            $entries[1].Command | Should -BeNullOrEmpty

            $entries[2].Id | Should -Be 'Custom.Pkg'
            $entries[2].Scope | Should -Be 'machine'
            $entries[2].Source | Should -Be 'customsrc'
            $entries[2].SourceArg | Should -Be 'https://example.invalid/winget'
            $entries[2].SourceType | Should -Be 'Microsoft.PreIndexed.Package'
            $entries[2].InstallerType | Should -Be 'msi'
            $entries[2].ExpectedVersion | Should -Be '1.2.3'
            $entries[2].Pinned | Should -BeTrue
            $entries[2].Command | Should -Be 'customcmd'
        }
    }

    Context 'Test-ExternalCommandAvailable' {
        It 'returns true for an available command and false for empty or nonexistent commands' {
            Test-ExternalCommandAvailable -Command 'cmd' | Should -BeTrue
            Test-ExternalCommandAvailable -Command $null | Should -BeFalse
            Test-ExternalCommandAvailable -Command '' | Should -BeFalse
            Test-ExternalCommandAvailable -Command '   ' | Should -BeFalse
            Test-ExternalCommandAvailable -Command 'windots_nonexistent_cmd_9c8b7a' | Should -BeFalse
        }
    }

    Context 'Test-WingetPackageInSnapshot' {
        BeforeAll {
            $script:sampleSnapshot = @"
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
1Password CLI       AgileBits.1Password.CLI     2.43.0                    winget
Copilot CLI         GitHub.Copilot              v1.0.79        1.0.123    winget
GitHub Copilot      GitHub.CopilotApp           1.6.2                     winget
Git                 Git.Git                     2.47.1                    winget
GitHub CLI          GitHub.cli                  2.106.1                   winget
Some Tool           Vendor.FooBar               Unknown                   winget
"@
        }

        It 'matches exact package IDs case-insensitively' {
            Test-WingetPackageInSnapshot -Id 'Git.Git' -Snapshot $script:sampleSnapshot | Should -BeTrue
            Test-WingetPackageInSnapshot -Id 'git.git' -Snapshot $script:sampleSnapshot | Should -BeTrue
            Test-WingetPackageInSnapshot -Id 'AgileBits.1Password.CLI' -Snapshot $script:sampleSnapshot | Should -BeTrue
        }

        It 'does not false-match prefix or substring package IDs' {
            Test-WingetPackageInSnapshot -Id 'AgileBits.1Password' -Snapshot $script:sampleSnapshot | Should -BeFalse
            Test-WingetPackageInSnapshot -Id 'GitHub.CopilotA' -Snapshot $script:sampleSnapshot | Should -BeFalse
            Test-WingetPackageInSnapshot -Id 'Vendor.Foo' -Snapshot $script:sampleSnapshot | Should -BeFalse
            Test-WingetPackageInSnapshot -Id 'Git' -Snapshot "MyGit  Other.GitHub  1.0  winget" | Should -BeFalse
        }

        It 'returns false for null or empty snapshots' {
            Test-WingetPackageInSnapshot -Id 'Git.Git' -Snapshot '' | Should -BeFalse
            Test-WingetPackageInSnapshot -Id 'Git.Git' -Snapshot $null | Should -BeFalse
        }
    }

    Context 'Get-WingetInstalledVersionFromSnapshot' {
        BeforeAll {
            $script:sampleSnapshot = @"
Name                Id                          Version        Available  Source
--------------------------------------------------------------------------------
1Password CLI       AgileBits.1Password.CLI     2.43.0                    winget
Copilot CLI         GitHub.Copilot              v1.0.79        1.0.123    winget
Git 2.0 Installer   Git.Git                     2.47.1                    winget
Mystery Tool        Vendor.Mystery              Unknown                   winget
"@
        }

        It 'extracts standard and v-prefixed installed versions without confusing Name or Available columns' {
            Get-WingetInstalledVersionFromSnapshot -Id 'AgileBits.1Password.CLI' -Snapshot $script:sampleSnapshot | Should -Be '2.43.0'
            Get-WingetInstalledVersionFromSnapshot -Id 'GitHub.Copilot' -Snapshot $script:sampleSnapshot | Should -Be 'v1.0.79'
            Get-WingetInstalledVersionFromSnapshot -Id 'Git.Git' -Snapshot $script:sampleSnapshot | Should -Be '2.47.1'
        }

        It 'returns UNKNOWN when the package is present without a parseable version and null when absent' {
            Get-WingetInstalledVersionFromSnapshot -Id 'Vendor.Mystery' -Snapshot $script:sampleSnapshot | Should -Be 'UNKNOWN'
            Get-WingetInstalledVersionFromSnapshot -Id 'AgileBits.1Password' -Snapshot $script:sampleSnapshot | Should -BeNullOrEmpty
            Get-WingetInstalledVersionFromSnapshot -Id 'Not.Installed' -Snapshot $script:sampleSnapshot | Should -BeNullOrEmpty
        }
    }

    Context 'Read-Utf8File, ConvertFrom-Jsonc, and Write-Utf8NoBomFile' {
        It 'Read-Utf8File reads non-ASCII UTF-8 without BOM intact' {
            $sample = 'Caf' + [char]0x00E9 + ' ' + [char]0x2014 + ' ' + [char]::ConvertFromUtf32(0x1F680)
            $target = Join-Path -Path $TestDrive -ChildPath ('read_utf8_' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($target, $sample, (New-Object System.Text.UTF8Encoding($false)))

            Read-Utf8File -Path $target | Should -Be $sample
        }

        It 'ConvertFrom-Jsonc strips comments and trailing commas while preserving URLs inside strings' {
            $jsonc = @'
// Leading comment
{
  "url": "https://example.invalid/path//not-a-comment",
  "blockLiteral": "/* still a string, */",
  /* Multi-line
     block comment */
  "items": [
    "one",
    "two",
  ],
}
'@
            $parsed = ConvertFrom-Jsonc -InputText $jsonc
            $parsed.url | Should -Be 'https://example.invalid/path//not-a-comment'
            $parsed.blockLiteral | Should -Be '/* still a string, */'
            @($parsed.items) | Should -Be @('one', 'two')

            { ConvertFrom-Jsonc -InputText '// only a comment' } | Should -Throw
        }

        It 'Write-Utf8NoBomFile writes UTF-8 without BOM and atomically replaces existing files without stray temp files' {
            $dir = Join-Path -Path $TestDrive -ChildPath ('utf8_' + [guid]::NewGuid().ToString('N'))
            $target = Join-Path -Path $dir -ChildPath 'sample.txt'

            Write-Utf8NoBomFile -Path $target -Content "first line`nsecond line`n"
            Test-Path -LiteralPath $target | Should -BeTrue
            $bytes = [System.IO.File]::ReadAllBytes($target)
            ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse
            [System.Text.Encoding]::UTF8.GetString($bytes) | Should -Be "first line`nsecond line`n"

            Write-Utf8NoBomFile -Path $target -Content "replaced content`n"
            $bytes2 = [System.IO.File]::ReadAllBytes($target)
            ($bytes2.Length -ge 3 -and $bytes2[0] -eq 0xEF -and $bytes2[1] -eq 0xBB -and $bytes2[2] -eq 0xBF) | Should -BeFalse
            [System.Text.Encoding]::UTF8.GetString($bytes2) | Should -Be "replaced content`n"

            @(Get-ChildItem -LiteralPath $dir -Force | Where-Object { $_.Name -like '*.tmp' }).Count | Should -Be 0
        }
    }
}

Describe 'External command fallback in audit.ps1 and install.ps1' {
    BeforeAll {
        $script:auditScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\audit.ps1'
        $script:installScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\install.ps1'
        $script:shellExe = (Get-Process -Id $PID).Path
        $script:stubBinDir = Join-Path -Path $TestDrive -ChildPath ('stub_bin_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:stubBinDir -Force | Out-Null

        $script:installLogFile = Join-Path -Path $script:stubBinDir -ChildPath 'winget-calls.log'
        $wingetStub = @"
@echo off
if /I "%~1"=="list" (
    echo Name                Id                          Version        Available  Source
    echo --------------------------------------------------------------------------------
    echo Managed Tool        Fake.Managed                1.0.0                     winget
    exit /b 0
)
echo %*>>"$($script:installLogFile)"
exit /b 1
"@
        [System.IO.File]::WriteAllText(
            (Join-Path -Path $script:stubBinDir -ChildPath 'winget.cmd'),
            $wingetStub,
            (New-Object System.Text.UTF8Encoding($false))
        )

        function Invoke-ScriptWithStubPath {
            param(
                [Parameter(Mandatory)][string]$ScriptPath,
                [string[]]$Arguments = @()
            )
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:shellExe
            $argParts = @('-NoLogo', '-NoProfile', '-File', "`"$ScriptPath`"") + $Arguments
            $psi.Arguments = ($argParts -join ' ')
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $psi.EnvironmentVariables['PATH'] = "$($script:stubBinDir);$($env:PATH)"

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

    It 'audit.ps1 marks unpinned PATH-available packages as External (OK) and pinned ones as Drift' {
        $okManifest = Join-Path -Path $TestDrive -ChildPath 'audit-external-ok.json'
        $okJson = @'
[
  { "id": "Fake.Managed" },
  { "id": "Fake.ExternalTool", "command": "cmd" }
]
'@
        [System.IO.File]::WriteAllText($okManifest, $okJson, (New-Object System.Text.UTF8Encoding($false)))

        $resOk = Invoke-ScriptWithStubPath -ScriptPath $script:auditScript -Arguments @('-ManifestPath', "`"$okManifest`"", '-Json', '-Quiet')
        $resOk.ExitCode | Should -Be 0
        $rowsOk = @($resOk.StdOut | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
        $extRow = $rowsOk | Where-Object { $_.Id -eq 'Fake.ExternalTool' }
        $extRow.Version | Should -Be 'PATH'
        $extRow.Status | Should -Be 'External'
        $extRow.Note | Should -Be 'Available on PATH (cmd); not managed by winget'
        $extRow.OK | Should -BeTrue

        $driftManifest = Join-Path -Path $TestDrive -ChildPath 'audit-external-drift.json'
        $driftJson = @'
[
  { "id": "Fake.PinnedExternal", "command": "cmd", "version": "2.0.0", "pinned": true },
  { "id": "Fake.TrulyMissing", "command": "windots_nonexistent_cmd_9c8b7a" }
]
'@
        [System.IO.File]::WriteAllText($driftManifest, $driftJson, (New-Object System.Text.UTF8Encoding($false)))

        $resDrift = Invoke-ScriptWithStubPath -ScriptPath $script:auditScript -Arguments @('-ManifestPath', "`"$driftManifest`"", '-Json', '-Quiet')
        $resDrift.ExitCode | Should -Be 1
        $rowsDrift = @($resDrift.StdOut | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })

        $pinnedRow = $rowsDrift | Where-Object { $_.Id -eq 'Fake.PinnedExternal' }
        $pinnedRow.Status | Should -Be 'Drift'
        $pinnedRow.Note | Should -Be 'Available on PATH (cmd); cannot verify pinned version 2.0.0'
        $pinnedRow.OK | Should -BeFalse

        $missingRow = $rowsDrift | Where-Object { $_.Id -eq 'Fake.TrulyMissing' }
        $missingRow.Status | Should -Be 'Missing'
        $missingRow.OK | Should -BeFalse
    }

    It 'install.ps1 skips winget install when the manifest command is available on PATH' {
        if (Test-Path -LiteralPath $script:installLogFile) {
            Remove-Item -LiteralPath $script:installLogFile -Force
        }
        $manifest = Join-Path -Path $TestDrive -ChildPath 'install-external.json'
        $json = @'
[
  { "id": "Fake.Managed" },
  { "id": "Fake.ExternalTool", "command": "cmd" }
]
'@
        [System.IO.File]::WriteAllText($manifest, $json, (New-Object System.Text.UTF8Encoding($false)))

        $res = Invoke-ScriptWithStubPath -ScriptPath $script:installScript -Arguments @('-ManifestPath', "`"$manifest`"")
        $res.ExitCode | Should -Be 0
        $res.StdOut | Should -Match 'Already installed: Fake\.Managed\.'
        $res.StdOut | Should -Match 'Already available on PATH: Fake\.ExternalTool \(cmd\)\.'
        Test-Path -LiteralPath $script:installLogFile | Should -BeFalse
    }
}
