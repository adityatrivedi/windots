BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:profileSetupScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\profile-setup.ps1'
    $script:repoProfile = Join-Path -Path $script:repoRoot -ChildPath '.config\powershell\profile.ps1'
}

Describe 'bin\profile-setup.ps1' {
    BeforeEach {
        $script:docsDir = Join-Path -Path $TestDrive -ChildPath ('docs_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:docsDir -Force | Out-Null
        $script:winPsProfile = Join-Path -Path $script:docsDir -ChildPath 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'
        $script:ps7Profile = Join-Path -Path $script:docsDir -ChildPath 'PowerShell\Microsoft.PowerShell_profile.ps1'
    }

    It 'creates properly encoded profile stubs for WindowsPowerShell (UTF-8 BOM) and PowerShell 7 (UTF-8 no-BOM)' {
        & $script:profileSetupScript -TargetDocumentsPath $script:docsDir -CentralProfilePath $script:repoProfile -Quiet

        Test-Path -LiteralPath $script:winPsProfile | Should -BeTrue
        $winBytes = [System.IO.File]::ReadAllBytes($script:winPsProfile)
        ($winBytes.Length -ge 3 -and $winBytes[0] -eq 0xEF -and $winBytes[1] -eq 0xBB -and $winBytes[2] -eq 0xBF) | Should -BeTrue

        Test-Path -LiteralPath $script:ps7Profile | Should -BeTrue
        $ps7Bytes = [System.IO.File]::ReadAllBytes($script:ps7Profile)
        ($ps7Bytes.Length -ge 3 -and $ps7Bytes[0] -eq 0xEF -and $ps7Bytes[1] -eq 0xBB -and $ps7Bytes[2] -eq 0xBF) | Should -BeFalse

        foreach ($profileFile in @($script:winPsProfile, $script:ps7Profile)) {
            $content = Get-Content -LiteralPath $profileFile -Raw
            $content | Should -Match 'Dotfiles profile stub'
            $content | Should -Match ([regex]::Escape($script:repoProfile))
        }
    }

    It 'loads a central profile from a non-ASCII path in Windows PowerShell 5.1' {
        $winPs = Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue
        if (-not $winPs) {
            Set-ItResult -Skipped -Because 'powershell.exe is not installed on PATH'
            return
        }

        $nonAsciiDir = Join-Path -Path $TestDrive -ChildPath ('user-Jos' + [char]0x00E9)
        New-Item -ItemType Directory -Path $nonAsciiDir -Force | Out-Null
        $fakeCentral = Join-Path -Path $nonAsciiDir -ChildPath 'profile.ps1'
        Set-Content -LiteralPath $fakeCentral -Value "Write-Output 'NON_ASCII_LOADED'" -Encoding UTF8

        & $script:profileSetupScript -TargetDocumentsPath $script:docsDir -CentralProfilePath $fakeCentral -Quiet
        $out = & $winPs.Source -NoLogo -NoProfile -File $script:winPsProfile 2>&1
        $LASTEXITCODE | Should -Be 0
        ($out -join "`n") | Should -Match 'NON_ASCII_LOADED'
    }

    It 'backs up a pre-existing custom profile before overwriting and logs a warning' {
        $ps7Dir = Split-Path -Path $script:ps7Profile -Parent
        New-Item -ItemType Directory -Path $ps7Dir -Force | Out-Null
        Set-Content -LiteralPath $script:ps7Profile -Value '# My custom user profile' -Encoding UTF8

        $warnings = @(& $script:profileSetupScript -TargetDocumentsPath $script:docsDir -CentralProfilePath $script:repoProfile -Quiet 3>&1)

        ($warnings | ForEach-Object { $_.Message }) -join "`n" | Should -Match 'Backed up existing profile'
        $backups = @(Get-ChildItem -Path $ps7Dir -Filter 'Microsoft.PowerShell_profile.ps1.bak.*' -File)
        $backups.Count | Should -Be 1
        (Get-Content -LiteralPath $backups[0].FullName -Raw) | Should -Match 'My custom user profile'

        (Get-Content -LiteralPath $script:ps7Profile -Raw) | Should -Match 'Dotfiles profile stub'
    }

    It 'is idempotent on re-runs and does not create backups of existing stubs' {
        & $script:profileSetupScript -TargetDocumentsPath $script:docsDir -CentralProfilePath $script:repoProfile -Quiet

        $warnings = @(& $script:profileSetupScript -TargetDocumentsPath $script:docsDir -CentralProfilePath $script:repoProfile -Quiet 3>&1)
        $warnings | Should -BeNullOrEmpty

        $allBackups = @(Get-ChildItem -Path $script:docsDir -Recurse -Filter '*.bak.*' -File)
        $allBackups.Count | Should -Be 0
    }
}
