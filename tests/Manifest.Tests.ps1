BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:wingetManifestPath = Join-Path -Path $script:repoRoot -ChildPath 'packages\windows-winget.json'
    $script:wtThemeManifestPath = Join-Path -Path $script:repoRoot -ChildPath 'packages\windows-terminal-theme.json'
    $script:lazygitConfigPath = Join-Path -Path $script:repoRoot -ChildPath '.config\lazygit\config.yml'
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

    Context 'packages\*.json encoding' {
        It 'stores all packages\*.json files as UTF-8 without BOM' {
            $jsonFiles = @(Get-ChildItem -Path (Join-Path -Path $script:repoRoot -ChildPath 'packages') -Filter '*.json' -File -ErrorAction Stop)
            $jsonFiles.Count | Should -BeGreaterThan 0
            foreach ($file in $jsonFiles) {
                $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
                $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
                $hasBom | Should -BeFalse -Because "$($file.Name) must be UTF-8 without BOM"
            }
        }
    }

    Context '.config\lazygit\config.yml' {
        BeforeAll {
            $script:lazygitLines = @(Get-Content -LiteralPath $script:lazygitConfigPath -ErrorAction Stop)
        }

        It 'nests unstagedChangesColor, defaultFgColor, and searchingActiveBorderColor under gui.theme and omits lightTheme' {
            Test-Path -LiteralPath $script:lazygitConfigPath | Should -BeTrue

            $inGui = $false
            $inTheme = $false
            $themeKeys = New-Object 'System.Collections.Generic.List[string]'

            foreach ($line in $script:lazygitLines) {
                if ($line -match '^\s*#' -or [string]::IsNullOrWhiteSpace($line)) { continue }
                if ($line -match '^([A-Za-z0-9_]+):') {
                    $inGui = ($Matches[1] -eq 'gui')
                    $inTheme = $false
                    continue
                }
                if ($inGui -and $line -match '^  ([A-Za-z0-9_]+):') {
                    $inTheme = ($Matches[1] -eq 'theme')
                    continue
                }
                if ($inTheme -and $line -match '^    ([A-Za-z0-9_]+):') {
                    $themeKeys.Add($Matches[1])
                }
            }

            @($themeKeys) | Should -Contain 'unstagedChangesColor'
            @($themeKeys) | Should -Contain 'defaultFgColor'
            @($themeKeys) | Should -Contain 'searchingActiveBorderColor'
            @($themeKeys) | Should -Not -Contain 'lightTheme'
        }
    }

    Context '.config\git' {
        It 'tracked .config\git\config contains no hardcoded email addresses and .config\git\config-work is not tracked' {
            $gitConfigPath = Join-Path -Path $script:repoRoot -ChildPath '.config\git\config'
            Test-Path -LiteralPath $gitConfigPath -PathType Leaf | Should -BeTrue

            $gitConfigContent = [System.IO.File]::ReadAllText($gitConfigPath, [System.Text.Encoding]::UTF8)
            $gitConfigContent | Should -Not -Match '@'
            $gitConfigContent | Should -Match '(?m)^\s*path\s*=\s*~/.config/git/config\.local\s*$'
            $gitConfigContent | Should -Match '(?m)^\s*path\s*=\s*~/.config/git/config-work\.local\s*$'

            $trackedWork = @(git -C $script:repoRoot ls-files -- '.config/git/config-work')
            $LASTEXITCODE | Should -Be 0
            $trackedWork.Count | Should -Be 0

            $workPath = Join-Path -Path $script:repoRoot -ChildPath '.config\git\config-work'
            Test-Path -LiteralPath $workPath | Should -BeFalse

            Test-Path -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath '.config\git\config.local.example') -PathType Leaf | Should -BeTrue
            Test-Path -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath '.config\git\config-work.local.example') -PathType Leaf | Should -BeTrue
        }
    }

    Context 'Tracked line endings' {
        It 'uses LF (no CRLF) across all tracked .ps1, .lua, .json, .toml, .yml, and .md files' {
            $tracked = @(git -C $script:repoRoot ls-files -- '*.ps1' '*.lua' '*.json' '*.toml' '*.yml' '*.md')
            $LASTEXITCODE | Should -Be 0
            $tracked.Count | Should -BeGreaterThan 0

            $crlfFiles = New-Object 'System.Collections.Generic.List[string]'
            foreach ($relPath in $tracked) {
                $fullPath = Join-Path -Path $script:repoRoot -ChildPath ($relPath -replace '/', '\')
                if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { continue }
                $text = [System.IO.File]::ReadAllText($fullPath, [System.Text.Encoding]::UTF8)
                if ($text.IndexOf("`r`n", [System.StringComparison]::Ordinal) -ge 0) {
                    $crlfFiles.Add($relPath)
                }
            }

            $crlfFiles.Count | Should -Be 0 -Because ("Tracked files with CRLF line endings: " + ($crlfFiles -join ', '))
        }
    }
}
