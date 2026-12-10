BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:linkScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\link.ps1'
    $script:revertScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\revert.ps1'
    $script:repoConfig = Join-Path -Path $script:repoRoot -ChildPath '.config'
    $script:configDirs = @(Get-ChildItem -Path $script:repoConfig -Directory | Select-Object -ExpandProperty Name)

    $probeSrc = Join-Path -Path $TestDrive -ChildPath 'symlink_probe_src'
    $probeDst = Join-Path -Path $TestDrive -ChildPath 'symlink_probe_dst'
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

    function Initialize-AllBlockingConfigDirs {
        param([Parameter(Mandatory)][string]$HomeDir)
        $cfgDir = Join-Path -Path $HomeDir -ChildPath '.config'
        New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
        foreach ($dirName in $script:configDirs) {
            $subDir = Join-Path -Path $cfgDir -ChildPath $dirName
            if (-not (Test-Path -LiteralPath $subDir)) {
                New-Item -ItemType Directory -Path $subDir -Force | Out-Null
            }
        }
    }
}

Describe 'bin\link.ps1' {
    BeforeEach {
        $script:targetHome = Join-Path -Path $TestDrive -ChildPath ("home_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:targetHome -Force | Out-Null
    }

    It 'creates symlinks for every directory in repo .config' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        & $script:linkScript -TargetHomePath $script:targetHome -Quiet

        $homeConfig = Join-Path -Path $script:targetHome -ChildPath '.config'
        foreach ($dirName in $script:configDirs) {
            $dst = Join-Path -Path $homeConfig -ChildPath $dirName
            $expectedTarget = Join-Path -Path $script:repoConfig -ChildPath $dirName
            Test-Path -LiteralPath $dst | Should -BeTrue
            $item = Get-Item -LiteralPath $dst -Force
            ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) | Should -BeTrue
            @($item.Target) | Should -Contain $expectedTarget
        }
    }

    It 'creates .gitconfig with XDG include and is idempotent on repeated runs' {
        if (-not $script:canCreateSymlink) {
            Initialize-AllBlockingConfigDirs -HomeDir $script:targetHome
        }

        $null = & $script:linkScript -TargetHomePath $script:targetHome -Quiet 3>&1
        $gitconfig = Join-Path -Path $script:targetHome -ChildPath '.gitconfig'
        Test-Path -LiteralPath $gitconfig | Should -BeTrue

        $firstContent = Get-Content -LiteralPath $gitconfig -Raw
        $firstContent | Should -Match '(?im)^\s*\[include\]\s*(?:\r?\n)+\s*path\s*=\s*~/.config/git/config\s*$'

        $null = & $script:linkScript -TargetHomePath $script:targetHome -Quiet 3>&1
        $secondContent = Get-Content -LiteralPath $gitconfig -Raw
        $includeMatches = [regex]::Matches($secondContent, '(?im)path\s*=\s*~/.config/git/config')
        $includeMatches.Count | Should -Be 1
    }

    It 'preserves existing .gitconfig content when appending the XDG include' {
        if (-not $script:canCreateSymlink) {
            Initialize-AllBlockingConfigDirs -HomeDir $script:targetHome
        }

        $gitconfig = Join-Path -Path $script:targetHome -ChildPath '.gitconfig'
        Set-Content -LiteralPath $gitconfig -Value "[user]`n    name = Test User`n" -Encoding UTF8

        $null = & $script:linkScript -TargetHomePath $script:targetHome -Quiet 3>&1
        $content = Get-Content -LiteralPath $gitconfig -Raw
        $content | Should -Match 'name = Test User'
        $content | Should -Match '(?im)path\s*=\s*~/.config/git/config'
    }

    It 'skips an existing non-link directory when -Force is not specified' {
        $targetDirName = $script:configDirs[0]
        if (-not $script:canCreateSymlink) {
            Initialize-AllBlockingConfigDirs -HomeDir $script:targetHome
        }
        else {
            New-Item -ItemType Directory -Path (Join-Path -Path $script:targetHome -ChildPath ".config\$targetDirName") -Force | Out-Null
        }

        $existingDir = Join-Path -Path $script:targetHome -ChildPath ".config\$targetDirName"
        $sentinel = Join-Path -Path $existingDir -ChildPath 'keep-me.txt'
        Set-Content -LiteralPath $sentinel -Value 'original' -Encoding UTF8

        $warnings = @(& $script:linkScript -TargetHomePath $script:targetHome -Quiet 3>&1)

        ($warnings | ForEach-Object { $_.Message }) -join "`n" | Should -Match 'not a link'
        $item = Get-Item -LiteralPath $existingDir -Force
        ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) | Should -BeFalse
        Test-Path -LiteralPath $sentinel | Should -BeTrue
    }

    It 'backs up and replaces an existing non-link directory when -Force is specified' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $targetDirName = $script:configDirs[0]
        $existingDir = Join-Path -Path $script:targetHome -ChildPath ".config\$targetDirName"
        New-Item -ItemType Directory -Path $existingDir -Force | Out-Null
        $sentinel = Join-Path -Path $existingDir -ChildPath 'replace-me.txt'
        Set-Content -LiteralPath $sentinel -Value 'old' -Encoding UTF8

        $warnings = @(& $script:linkScript -TargetHomePath $script:targetHome -Force -Quiet 3>&1)

        $item = Get-Item -LiteralPath $existingDir -Force
        ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) | Should -BeTrue
        @($item.Target) | Should -Contain (Join-Path -Path $script:repoConfig -ChildPath $targetDirName)
        Test-Path -LiteralPath $sentinel | Should -BeFalse

        $homeConfig = Join-Path -Path $script:targetHome -ChildPath '.config'
        $backups = @(Get-ChildItem -LiteralPath $homeConfig -Directory -Filter "${targetDirName}.bak.*")
        $backups.Count | Should -Be 1
        $backups[0].Name | Should -Match ("^$([regex]::Escape($targetDirName))\.bak\.\d{14}$")
        $backedUpSentinel = Join-Path -Path $backups[0].FullName -ChildPath 'replace-me.txt'
        Test-Path -LiteralPath $backedUpSentinel | Should -BeTrue
        (Get-Content -LiteralPath $backedUpSentinel -Raw).Trim() | Should -Be 'old'
        ($warnings | ForEach-Object { $_.Message }) -join "`n" | Should -Match ([regex]::Escape($backups[0].FullName))
    }

    It 'makes no filesystem changes when -WhatIf is passed on a clean home' {
        & $script:linkScript -TargetHomePath $script:targetHome -WhatIf -Quiet

        Test-Path -LiteralPath (Join-Path -Path $script:targetHome -ChildPath '.config') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path -Path $script:targetHome -ChildPath '.gitconfig') | Should -BeFalse
    }

    It 'leaves existing non-link directories untouched when -Force -WhatIf is passed' {
        $targetDirName = $script:configDirs[0]
        $existingDir = Join-Path -Path $script:targetHome -ChildPath ".config\$targetDirName"
        New-Item -ItemType Directory -Path $existingDir -Force | Out-Null
        $sentinel = Join-Path -Path $existingDir -ChildPath 'stay.txt'
        Set-Content -LiteralPath $sentinel -Value 'intact' -Encoding UTF8

        & $script:linkScript -TargetHomePath $script:targetHome -Force -WhatIf -Quiet

        $item = Get-Item -LiteralPath $existingDir -Force
        ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) | Should -BeFalse
        Test-Path -LiteralPath $sentinel | Should -BeTrue
        Test-Path -LiteralPath (Join-Path -Path $script:targetHome -ChildPath '.gitconfig') | Should -BeFalse
    }

    It 'replaces a dangling symbolic link cleanly' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $targetDirName = $script:configDirs[0]
        $homeConfig = Join-Path -Path $script:targetHome -ChildPath '.config'
        New-Item -ItemType Directory -Path $homeConfig -Force | Out-Null

        $ephemeralTarget = Join-Path -Path $TestDrive -ChildPath ("ephemeral_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $ephemeralTarget -Force | Out-Null
        $danglingLink = Join-Path -Path $homeConfig -ChildPath $targetDirName
        New-Item -ItemType SymbolicLink -Path $danglingLink -Target $ephemeralTarget -ErrorAction Stop | Out-Null
        Remove-Item -LiteralPath $ephemeralTarget -Force

        & $script:linkScript -TargetHomePath $script:targetHome -Quiet

        $item = Get-Item -LiteralPath $danglingLink -Force
        ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) | Should -BeTrue
        @($item.Target) | Should -Contain (Join-Path -Path $script:repoConfig -ChildPath $targetDirName)
    }

    It 'bin\revert.ps1 -RemoveLinks -TargetHomePath removes only the symlink and preserves target contents' {
        if (-not $script:canCreateSymlink) {
            Set-ItResult -Skipped -Because 'Machine lacks symlink creation privilege'
            return
        }

        $targetDirName = $script:configDirs[0]
        $homeConfig = Join-Path -Path $script:targetHome -ChildPath '.config'
        New-Item -ItemType Directory -Path $homeConfig -Force | Out-Null

        $realTargetDir = Join-Path -Path $TestDrive -ChildPath ("target_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $realTargetDir -Force | Out-Null
        $sentinel = Join-Path -Path $realTargetDir -ChildPath 'preserve-me.txt'
        Set-Content -LiteralPath $sentinel -Value 'must-remain-intact' -Encoding UTF8

        $linkPath = Join-Path -Path $homeConfig -ChildPath $targetDirName
        New-Item -ItemType SymbolicLink -Path $linkPath -Target $realTargetDir -ErrorAction Stop | Out-Null

        & $script:revertScript -RemoveLinks -TargetHomePath $script:targetHome -Quiet

        (Get-Item -LiteralPath $linkPath -Force -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
        Test-Path -LiteralPath $realTargetDir | Should -BeTrue
        Test-Path -LiteralPath $sentinel | Should -BeTrue
        (Get-Content -LiteralPath $sentinel -Raw).Trim() | Should -Be 'must-remain-intact'
    }

    It 'bin\revert.ps1 -RemoveLinks -TargetHomePath removes windots .gitconfig include while preserving other lines' {
        $gitconfig = Join-Path -Path $script:targetHome -ChildPath '.gitconfig'
        $initial = @"
[user]
    name = Test User
    email = test@example.com

[include]
    path = ~/.gitconfig.local

[include]
    path = ~/.config/git/config
"@
        Set-Content -LiteralPath $gitconfig -Value $initial -Encoding UTF8

        & $script:revertScript -RemoveLinks -TargetHomePath $script:targetHome -Quiet

        Test-Path -LiteralPath $gitconfig | Should -BeTrue
        $after = Get-Content -LiteralPath $gitconfig -Raw
        $after | Should -Match 'name = Test User'
        $after | Should -Match 'email = test@example.com'
        $after | Should -Match 'path = ~/.gitconfig.local'
        $after | Should -Not -Match '~/.config/git/config'
    }
}
