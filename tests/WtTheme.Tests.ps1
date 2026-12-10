BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:wtThemeScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\wt-theme.ps1'
    $script:revertScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\revert.ps1'
    $script:shellExe = (Get-Process -Id $PID).Path
    $script:nonAsciiProfileName = 'Caf' + [char]0x00E9 + ' ' + [char]::ConvertFromUtf32(0x1F680)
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

        $result = [System.IO.File]::ReadAllText($script:settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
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

        $backups = @(Get-ChildItem -LiteralPath $script:workDir -File -Filter 'settings.json.bak.*')
        $backups.Count | Should -Be 1
        $backups[0].Name | Should -Match '^settings\.json\.bak\.\d{14}$'
        (Get-Content -LiteralPath $backups[0].FullName -Raw) | Should -Match '"background": "#000000"'

        $bytes = [System.IO.File]::ReadAllBytes($script:settingsPath)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse

        $updated = [System.IO.File]::ReadAllText($script:settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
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

    It 'imports BOM-less UTF-8 JSONC with comments, trailing commas, URLs, and non-ASCII profile names intact' {
        $jsonc = @"
// Windows Terminal JSONC settings
{
  "`$schema": "https://aka.ms/terminal-profiles-schema",
  /* Multi-line block comment
     describing profiles */
  "profiles": {
    "defaults": {
      "cursorShape": "bar",
    },
    "list": [
      {
        "name": "$($script:nonAsciiProfileName)",
        "commandline": "pwsh.exe",
      },
    ],
  },
  "schemes": [
    {
      "name": "User Custom Scheme",
      "background": "#101010",
    },
  ],
}
"@
        [System.IO.File]::WriteAllText($script:settingsPath, $jsonc, (New-Object System.Text.UTF8Encoding($false)))

        $importErrors = @(& $script:wtThemeScript -Import -SettingsPath $script:settingsPath -Quiet 2>&1)
        $importErrors | Should -BeNullOrEmpty

        $bytes = [System.IO.File]::ReadAllBytes($script:settingsPath)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse

        $updated = [System.IO.File]::ReadAllText($script:settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $updated.'$schema' | Should -Be 'https://aka.ms/terminal-profiles-schema'
        $updated.profiles.list[0].name | Should -Be $script:nonAsciiProfileName
        $updated.profiles.defaults.colorScheme | Should -Be 'Catppuccin Macchiato'
        $updated.profiles.defaults.font.face | Should -Be 'JetBrainsMono Nerd Font'
    }

    It 'exits non-zero without overwriting malformed JSON' {
        $broken = "{ `"schemes`": [ "
        [System.IO.File]::WriteAllText($script:settingsPath, $broken, (New-Object System.Text.UTF8Encoding($false)))

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:shellExe
        $psi.Arguments = "-NoLogo -NoProfile -File `"$($script:wtThemeScript)`" -Import -SettingsPath `"$($script:settingsPath)`" -Quiet"
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true

        $proc = [System.Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $null = $proc.StandardOutput.ReadToEnd()
        $null = $errTask.GetAwaiter().GetResult()
        $proc.WaitForExit()

        $proc.ExitCode | Should -Not -Be 0
        [System.IO.File]::ReadAllText($script:settingsPath, [System.Text.Encoding]::UTF8) | Should -Be $broken
    }

    It 'preserves separate timestamped backups across repeated imports' {
        $initial = "{`n  `"defaultProfile`": `"{00000000-0000-0000-0000-000000000000}`"`n}`n"
        [System.IO.File]::WriteAllText($script:settingsPath, $initial, (New-Object System.Text.UTF8Encoding($false)))

        & $script:wtThemeScript -Import -SettingsPath $script:settingsPath -Quiet
        & $script:wtThemeScript -Import -SettingsPath $script:settingsPath -Quiet

        $backups = @(Get-ChildItem -LiteralPath $script:workDir -File -Filter 'settings.json.bak.*')
        $backups.Count | Should -Be 2
    }

    It 'bin\revert.ps1 -RevertTheme removes matching imported font, preserves user font, creates backup, and preserves non-ASCII' {
        $initial = @"
{
  "schemes": [
    { "name": "User Custom Scheme", "background": "#111111" },
    { "name": "Catppuccin Macchiato", "background": "#24273A" }
  ],
  "themes": [
    { "name": "User Custom Theme" },
    { "name": "Catppuccin Macchiato" }
  ],
  "profiles": {
    "defaults": {
      "colorScheme": "Catppuccin Macchiato",
      "font": { "face": "JetBrainsMono Nerd Font" }
    },
    "list": [
      { "name": "$($script:nonAsciiProfileName)" }
    ]
  }
}
"@
        [System.IO.File]::WriteAllText($script:settingsPath, $initial, (New-Object System.Text.UTF8Encoding($false)))

        $revertErrors = @(& $script:revertScript -RevertTheme -SettingsPath $script:settingsPath -Quiet 2>&1)
        $revertErrors | Should -BeNullOrEmpty

        $backups = @(Get-ChildItem -LiteralPath $script:workDir -File -Filter 'settings.json.bak.*')
        $backups.Count | Should -Be 1

        $reverted = [System.IO.File]::ReadAllText($script:settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        @($reverted.schemes | ForEach-Object { $_.name }) | Should -Not -Contain 'Catppuccin Macchiato'
        @($reverted.schemes | ForEach-Object { $_.name }) | Should -Contain 'User Custom Scheme'
        @($reverted.themes | ForEach-Object { $_.name }) | Should -Not -Contain 'Catppuccin Macchiato'
        @($reverted.themes | ForEach-Object { $_.name }) | Should -Contain 'User Custom Theme'
        ($null -ne $reverted.profiles.defaults.PSObject.Properties['colorScheme']) | Should -BeFalse
        ($null -ne $reverted.profiles.defaults.PSObject.Properties['font']) | Should -BeFalse
        $reverted.profiles.list[0].name | Should -Be $script:nonAsciiProfileName

        # User-customized font must be preserved on revert
        $customFontSettings = @"
{
  "schemes": [
    { "name": "Catppuccin Macchiato", "background": "#24273A" }
  ],
  "profiles": {
    "defaults": {
      "colorScheme": "Catppuccin Macchiato",
      "font": { "face": "Cascadia Code" }
    },
    "list": [
      { "name": "$($script:nonAsciiProfileName)" }
    ]
  }
}
"@
        [System.IO.File]::WriteAllText($script:settingsPath, $customFontSettings, (New-Object System.Text.UTF8Encoding($false)))

        $revertCustomErrors = @(& $script:revertScript -RevertTheme -SettingsPath $script:settingsPath -Quiet 2>&1)
        $revertCustomErrors | Should -BeNullOrEmpty

        $afterCustom = [System.IO.File]::ReadAllText($script:settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $afterCustom.profiles.defaults.font.face | Should -Be 'Cascadia Code'
        $afterCustom.profiles.list[0].name | Should -Be $script:nonAsciiProfileName
    }
}
