BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:commonScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\_common.ps1'
}

Describe 'bin\_common.ps1 logging helpers' {
    BeforeEach {
        Remove-Variable -Name 'DOTFILES_QUIET' -Scope Global -ErrorAction SilentlyContinue
        . $script:commonScript
    }

    Context 'initialization and isolation' {
        It 'does not create or leak $Global:DOTFILES_QUIET' {
            Initialize-DotfilesLogging -Quiet
            (Test-Path -Path 'Variable:\Global:DOTFILES_QUIET') | Should -BeFalse
        }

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

    Context 'normal mode (Quiet = false)' {
        BeforeEach {
            Initialize-DotfilesLogging -Quiet:$false
        }

        It 'Write-Info emits an [INFO] information record' {
            $out = Write-Info 'starting step' 6>&1
            $out | Should -Not -BeNullOrEmpty
            $out.MessageData | Should -Be '[INFO] starting step'
        }

        It 'Write-Ok emits an [ OK ] information record' {
            $out = Write-Ok 'step complete' 6>&1
            $out | Should -Not -BeNullOrEmpty
            $out.MessageData | Should -Be '[ OK ] step complete'
        }

        It 'Write-Warn emits a warning record' {
            $out = Write-Warn 'minor issue' 3>&1
            $out | Should -Not -BeNullOrEmpty
            $out.Message | Should -Be 'minor issue'
        }

        It 'Write-Err emits a non-terminating error record' {
            $out = Write-Err 'failure detail' 2>&1
            $out | Should -Not -BeNullOrEmpty
            $out.Exception.Message | Should -Be 'failure detail'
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
    "pinned": true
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

            $entries[1].Id | Should -Be 'Default.Pkg'
            $entries[1].Scope | Should -Be 'user'
            $entries[1].Source | Should -Be 'winget'
            $entries[1].Pinned | Should -BeFalse

            $entries[2].Id | Should -Be 'Custom.Pkg'
            $entries[2].Scope | Should -Be 'machine'
            $entries[2].Source | Should -Be 'customsrc'
            $entries[2].SourceArg | Should -Be 'https://example.invalid/winget'
            $entries[2].SourceType | Should -Be 'Microsoft.PreIndexed.Package'
            $entries[2].InstallerType | Should -Be 'msi'
            $entries[2].ExpectedVersion | Should -Be '1.2.3'
            $entries[2].Pinned | Should -BeTrue
        }

        It 'parses the repository packages\windows-winget.json cleanly' {
            $repoManifest = Join-Path -Path $script:repoRoot -ChildPath 'packages\windows-winget.json'
            $entries = @(Get-WingetManifest -Path $repoManifest)
            $entries.Count | Should -BeGreaterThan 1
            $rex = $entries | Where-Object { $_.Id -eq 'Superlogical.RexServer' } | Select-Object -First 1
            $rex | Should -Not -BeNullOrEmpty
            $rex.Source | Should -Be 'rex'
            $rex.Scope | Should -Be 'machine'
            $rex.InstallerType | Should -Be 'msi'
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

    Context 'Write-Utf8NoBomFile' {
        It 'writes UTF-8 without BOM and atomically replaces existing files without stray temp files' {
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
