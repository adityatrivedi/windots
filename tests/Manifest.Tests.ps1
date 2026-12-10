BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:wingetManifestPath = Join-Path -Path $script:repoRoot -ChildPath 'packages\windows-winget.json'
    $script:wtThemeManifestPath = Join-Path -Path $script:repoRoot -ChildPath 'packages\windows-terminal-theme.json'
}

Describe 'Package and theme manifests' {
    Context 'packages\windows-winget.json' {
        BeforeAll {
            $script:wingetRaw = Get-Content -LiteralPath $script:wingetManifestPath -Raw -ErrorAction Stop
            $script:wingetEntries = @($script:wingetRaw | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
        }

        It 'exists and parses as a non-empty JSON array' {
            Test-Path -LiteralPath $script:wingetManifestPath | Should -BeTrue
            $script:wingetEntries.Count | Should -BeGreaterThan 1
            $script:wingetEntries[0] | Should -Not -BeOfType [object[]]
        }

        It 'gives every entry a non-empty trimmed id' {
            foreach ($entry in $script:wingetEntries) {
                $id = if ($entry -is [string]) { $entry } else { $entry.id }
                $id | Should -BeOfType [string]
                [string]::IsNullOrWhiteSpace($id) | Should -BeFalse
                $id.Trim() | Should -Be $id
            }
        }

        It 'contains no duplicate package ids' {
            $ids = foreach ($entry in $script:wingetEntries) {
                if ($entry -is [string]) { $entry } else { $entry.id }
            }
            $uniqueIds = @($ids | Select-Object -Unique)
            $uniqueIds.Count | Should -Be @($ids).Count
        }

        It 'uses valid scope values (user or machine) whenever scope is specified' {
            $allowedScopes = @('user', 'machine')
            foreach ($entry in $script:wingetEntries) {
                if ($entry -isnot [string] -and $null -ne $entry.PSObject.Properties['scope']) {
                    $entry.scope | Should -BeIn $allowedScopes
                }
            }
        }

        It 'specifies a non-empty sourceArg whenever a custom source is configured' {
            foreach ($entry in $script:wingetEntries) {
                if ($entry -isnot [string] -and $null -ne $entry.PSObject.Properties['source']) {
                    if ($entry.source -and $entry.source -ne 'winget') {
                        $null -ne $entry.PSObject.Properties['sourceArg'] | Should -BeTrue
                        [string]::IsNullOrWhiteSpace($entry.sourceArg) | Should -BeFalse
                    }
                }
            }
        }

        It 'uses a non-empty trimmed string whenever command is specified' {
            foreach ($entry in $script:wingetEntries) {
                if ($entry -isnot [string] -and $null -ne $entry.PSObject.Properties['command']) {
                    $entry.command | Should -BeOfType [string]
                    [string]::IsNullOrWhiteSpace($entry.command) | Should -BeFalse
                    $entry.command.Trim() | Should -Be $entry.command
                }
            }
        }
    }

    Context 'packages\windows-terminal-theme.json' {
        BeforeAll {
            $script:wtRaw = Get-Content -LiteralPath $script:wtThemeManifestPath -Raw -ErrorAction Stop
            $script:wtTheme = $script:wtRaw | ConvertFrom-Json -ErrorAction Stop
        }

        It 'exists and parses as valid JSON' {
            Test-Path -LiteralPath $script:wtThemeManifestPath | Should -BeTrue
            $script:wtTheme | Should -Not -BeNullOrEmpty
        }

        It 'defines schemes, themes, and profileDefaults sections' {
            $null -ne $script:wtTheme.PSObject.Properties['schemes'] | Should -BeTrue
            $null -ne $script:wtTheme.PSObject.Properties['themes'] | Should -BeTrue
            $null -ne $script:wtTheme.PSObject.Properties['profileDefaults'] | Should -BeTrue
            @($script:wtTheme.schemes).Count | Should -BeGreaterThan 0
            @($script:wtTheme.themes).Count | Should -BeGreaterThan 0
        }

        It 'assigns a non-empty name to every scheme and theme' {
            foreach ($scheme in @($script:wtTheme.schemes)) {
                [string]::IsNullOrWhiteSpace($scheme.name) | Should -BeFalse
            }
            foreach ($theme in @($script:wtTheme.themes)) {
                [string]::IsNullOrWhiteSpace($theme.name) | Should -BeFalse
            }
        }
    }

    Context '.config\git' {
        It 'tracked .config\git\config contains no hardcoded emails and no non-example *.local files are tracked' {
            $gitConfigPath = Join-Path -Path $script:repoRoot -ChildPath '.config\git\config'
            Test-Path -LiteralPath $gitConfigPath -PathType Leaf | Should -BeTrue

            $gitConfigContent = [System.IO.File]::ReadAllText($gitConfigPath, [System.Text.Encoding]::UTF8)
            $gitConfigContent | Should -Not -Match '@'
            $gitConfigContent | Should -Match '(?m)^\s*path\s*=\s*~/.config/git/config\.local\s*$'
            $gitConfigContent | Should -Match '(?m)^\s*path\s*=\s*~/.config/git/config-work\.local\s*$'

            $trackedGitFiles = @(git -C $script:repoRoot ls-files -- '.config/git')
            $LASTEXITCODE | Should -Be 0
            $trackedLocals = @($trackedGitFiles | Where-Object { $_ -like '*.local' -or ($_ -like '*.local.*' -and $_ -notlike '*.example') })
            $trackedLocals.Count | Should -Be 0 -Because ("Unexpected tracked local git files: " + ($trackedLocals -join ', '))

            Test-Path -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath '.config\git\config.local.example') -PathType Leaf | Should -BeTrue
            Test-Path -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath '.config\git\config-work.local.example') -PathType Leaf | Should -BeTrue
        }
    }

    Context 'PowerShell source encoding' {
        It 'keeps tracked bin\*.ps1 and .config\powershell\profile.ps1 pure ASCII' {
            $tracked = @(git -C $script:repoRoot ls-files -- 'bin/*.ps1' '.config/powershell/profile.ps1')
            $LASTEXITCODE | Should -Be 0
            $tracked.Count | Should -BeGreaterThan 0

            $nonAscii = New-Object 'System.Collections.Generic.List[string]'
            foreach ($relPath in $tracked) {
                $fullPath = Join-Path -Path $script:repoRoot -ChildPath ($relPath -replace '/', '\')
                if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { continue }
                $bytes = [System.IO.File]::ReadAllBytes($fullPath)
                for ($i = 0; $i -lt $bytes.Length; $i++) {
                    if ($bytes[$i] -gt 0x7F) {
                        $nonAscii.Add("${relPath} (byte 0x$($bytes[$i].ToString('X2')) at offset $i)")
                        break
                    }
                }
            }

            $nonAscii.Count | Should -Be 0 -Because ("Non-ASCII bytes found in: " + ($nonAscii -join ', '))
        }
    }
}
