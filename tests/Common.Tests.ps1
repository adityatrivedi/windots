BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:commonScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\_common.ps1'
}

Describe 'bin\_common.ps1 logging helpers' {
    BeforeEach {
        $script:hadQuietVar = Test-Path -Path 'Variable:\Global:DOTFILES_QUIET'
        $script:savedQuietVal = if ($script:hadQuietVar) { $Global:DOTFILES_QUIET } else { $null }
        $Global:DOTFILES_QUIET = $false
        . $script:commonScript
    }

    AfterEach {
        if ($script:hadQuietVar) {
            $Global:DOTFILES_QUIET = $script:savedQuietVal
        }
        else {
            Remove-Variable -Name 'DOTFILES_QUIET' -Scope Global -ErrorAction SilentlyContinue
        }
    }

    Context 'initialization' {
        It 'defaults DOTFILES_QUIET to false when unset' {
            Remove-Variable -Name 'DOTFILES_QUIET' -Scope Global -ErrorAction SilentlyContinue
            . $script:commonScript
            $Global:DOTFILES_QUIET | Should -BeFalse
        }

        It 'preserves an existing DOTFILES_QUIET value when re-sourced' {
            $Global:DOTFILES_QUIET = $true
            . $script:commonScript
            $Global:DOTFILES_QUIET | Should -BeTrue
        }
    }

    Context 'normal mode (DOTFILES_QUIET = false)' {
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

    Context 'quiet mode (DOTFILES_QUIET = true)' {
        BeforeEach {
            $Global:DOTFILES_QUIET = $true
        }

        It 'suppresses Write-Info output' {
            $out = Write-Info 'should not appear' 6>&1
            $out | Should -BeNullOrEmpty
        }

        It 'suppresses Write-Ok output' {
            $out = Write-Ok 'should not appear' 6>&1
            $out | Should -BeNullOrEmpty
        }

        It 'still emits Write-Warn output' {
            $out = Write-Warn 'important warning' 3>&1
            $out | Should -Not -BeNullOrEmpty
            $out.Message | Should -Be 'important warning'
        }

        It 'still emits Write-Err output' {
            $out = Write-Err 'important error' 2>&1
            $out | Should -Not -BeNullOrEmpty
            $out.Exception.Message | Should -Be 'important error'
        }
    }
}
