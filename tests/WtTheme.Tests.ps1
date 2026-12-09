BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:wtThemeScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\wt-theme.ps1'
}

Describe 'bin\wt-theme.ps1' {
    BeforeEach {
        $script:workDir = Join-Path -Path $TestDrive -ChildPath ('wt_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:workDir -Force | Out-Null
        $script:settingsPath = Join-Path -Path $script:workDir -ChildPath 'settings.json'
    }

    It 'imports cleanly under StrictMode when settings.json lacks schemes and themes properties' {
        $minimal = "{`n  `"defaultProfile`": `"{00000000-0000-0000-0000-000000000000}`"`n}`n"
        [System.IO.File]::WriteAllText($script:settingsPath, $minimal, (New-Object System.Text.UTF8Encoding($false)))

        & $script:wtThemeScript -Import -SettingsPath $script:settingsPath -Quiet

        $result = Get-Content -LiteralPath $script:settingsPath -Raw | ConvertFrom-Json
        $null -ne $result.PSObject.Properties['schemes'] | Should -BeTrue
        $null -ne $result.PSObject.Properties['themes'] | Should -BeTrue
        @($result.schemes | Where-Object { $_.name -eq 'Catppuccin Macchiato' }).Count | Should -Be 1
        @($result.themes | Where-Object { $_.name -eq 'Catppuccin Macchiato' }).Count | Should -Be 1
        $result.profiles.defaults.colorScheme | Should -Be 'Catppuccin Macchiato'
    }

    It 'merges schemes and themes while preserving existing user entries, creates a .bak backup, and writes UTF-8 without BOM' {
        $initial = @'
{
  "schemes": [
    {
      "name": "User Custom Scheme",
      "background": "#111111",
      "foreground": "#EEEEEE"
    },
    {
      "name": "Catppuccin Macchiato",
      "background": "#000000",
      "foreground": "#FFFFFF"
    }
  ],
  "themes": [
    {
      "name": "User Custom Theme"
    }
  ],
  "profiles": {
    "defaults": {
      "cursorShape": "bar"
    }
  }
}
'@
        [System.IO.File]::WriteAllText($script:settingsPath, $initial, (New-Object System.Text.UTF8Encoding($false)))

        & $script:wtThemeScript -Import -SettingsPath $script:settingsPath -Quiet

        $backupPath = "$($script:settingsPath).bak"
        Test-Path -LiteralPath $backupPath | Should -BeTrue
        (Get-Content -LiteralPath $backupPath -Raw) | Should -Match '"background": "#000000"'

        $bytes = [System.IO.File]::ReadAllBytes($script:settingsPath)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse

        $updated = Get-Content -LiteralPath $script:settingsPath -Raw | ConvertFrom-Json
        $schemeNames = @($updated.schemes | ForEach-Object { $_.name })
        $schemeNames | Should -Contain 'User Custom Scheme'
        $schemeNames | Should -Contain 'Catppuccin Macchiato'
        @($updated.schemes | Where-Object { $_.name -eq 'Catppuccin Macchiato' }).Count | Should -Be 1
        ($updated.schemes | Where-Object { $_.name -eq 'Catppuccin Macchiato' }).background | Should -Be '#24273A'

        $themeNames = @($updated.themes | ForEach-Object { $_.name })
        $themeNames | Should -Contain 'User Custom Theme'
        $themeNames | Should -Contain 'Catppuccin Macchiato'

        $updated.profiles.defaults.cursorShape | Should -Be 'bar'
        $updated.profiles.defaults.colorScheme | Should -Be 'Catppuccin Macchiato'
    }
}
