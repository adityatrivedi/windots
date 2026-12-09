<#
.SYNOPSIS
Runs syntax parsing, static analysis, and Pester tests for the windots repository.

.DESCRIPTION
Single validation entry point:
  1. Parses bin\*.ps1, .config\powershell\profile.ps1, and tests\*.ps1 with the PowerShell
     AST parser in the current PowerShell AND in Windows PowerShell 5.1 (powershell.exe) when available.
  2. Runs PSScriptAnalyzer using PSScriptAnalyzerSettings.psd1 if installed (or fails when
     -RequireAnalyzer is specified).
  3. Runs Pester 5 suites in tests\*.Tests.ps1, excluding the 'Live' tag unless -IncludeLive is passed.
#>
[CmdletBinding()]
param(
    [switch]$IncludeLive,
    [switch]$SkipAnalyzer,
    [switch]$RequireAnalyzer
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$settingsPath = Join-Path -Path $repoRoot -ChildPath 'PSScriptAnalyzerSettings.psd1'
$hasFailures = $false

function Write-Status {
    param([Parameter(Mandatory)][string]$Message)
    Write-Information -MessageData $Message -InformationAction Continue
}

function Get-ValidationTargetFiles {
    param([Parameter(Mandatory)][string]$Root)

    $files = New-Object 'System.Collections.Generic.List[string]'
    $binFiles = Get-ChildItem -Path (Join-Path -Path $Root -ChildPath 'bin') -Filter '*.ps1' -File -ErrorAction Stop |
        Sort-Object -Property FullName
    foreach ($f in $binFiles) { $files.Add($f.FullName) }

    $profilePath = Join-Path -Path $Root -ChildPath '.config\powershell\profile.ps1'
    if (Test-Path -LiteralPath $profilePath) {
        $files.Add((Resolve-Path -LiteralPath $profilePath).Path)
    }

    $testFiles = Get-ChildItem -Path (Join-Path -Path $Root -ChildPath 'tests') -Filter '*.ps1' -File -ErrorAction Stop |
        Sort-Object -Property FullName
    foreach ($f in $testFiles) { $files.Add($f.FullName) }

    return @($files)
}

function Test-SyntaxCurrentHost {
    param([Parameter(Mandatory)][string[]]$Files)

    $hostLabel = "PowerShell $($PSVersionTable.PSVersion)"
    Write-Status "=== [1/3] Syntax check ($hostLabel) ==="
    $errorCount = 0

    foreach ($file in $Files) {
        $tokens = $null
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$parseErrors)
        if ($null -ne $parseErrors -and $parseErrors.Count -gt 0) {
            foreach ($err in $parseErrors) {
                $errorCount++
                Write-Error -Message "Syntax error in ${file}:$($err.Extent.StartLineNumber):$($err.Extent.StartColumnNumber): $($err.Message)" -ErrorAction Continue
            }
        }
    }

    if ($errorCount -gt 0) {
        Write-Status "[FAIL] $hostLabel syntax check found $errorCount error(s) across $($Files.Count) file(s)."
        return $false
    }

    Write-Status "[ OK ] $hostLabel parsed $($Files.Count) file(s) with 0 syntax errors."
    return $true
}

function Test-SyntaxWindowsPowerShell {
    param([Parameter(Mandatory)][string[]]$Files)

    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        return $true
    }

    $winPs = Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue
    if (-not $winPs) {
        Write-Warning 'powershell.exe (Windows PowerShell 5.1) not found; skipping 5.1 syntax check.'
        return $true
    }

    Write-Status '=== [1b/3] Syntax check (Windows PowerShell 5.1) ==='
    $quotedPaths = ($Files | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }) -join ",`n"
    $ps51Script = @"
`$ErrorActionPreference = 'Stop'
`$files = @(
$quotedPaths
)
`$errorCount = 0
foreach (`$file in `$files) {
    `$tokens = `$null
    `$parseErrors = `$null
    `$null = [System.Management.Automation.Language.Parser]::ParseFile(`$file, [ref]`$tokens, [ref]`$parseErrors)
    if (`$null -ne `$parseErrors -and `$parseErrors.Count -gt 0) {
        foreach (`$err in `$parseErrors) {
            `$errorCount++
            [Console]::Error.WriteLine("Syntax error in `${file}:`$(`$err.Extent.StartLineNumber):`$(`$err.Extent.StartColumnNumber): `$(`$err.Message)")
        }
    }
}
if (`$errorCount -gt 0) { exit 1 }
exit 0
"@

    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($ps51Script))
    $output = & $winPs.Source -NoProfile -NonInteractive -EncodedCommand $encoded 2>&1
    if ($LASTEXITCODE -ne 0) {
        foreach ($line in $output) {
            Write-Error -Message ([string]$line) -ErrorAction Continue
        }
        Write-Status "[FAIL] Windows PowerShell 5.1 syntax check failed."
        return $false
    }

    Write-Status "[ OK ] Windows PowerShell 5.1 parsed $($Files.Count) file(s) with 0 syntax errors."
    return $true
}

function Invoke-StaticAnalysis {
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [Parameter(Mandatory)][string]$SettingsFile,
        [switch]$Skip,
        [switch]$Required
    )

    Write-Status '=== [2/3] PSScriptAnalyzer ==='
    if ($Skip) {
        Write-Status '[SKIP] PSScriptAnalyzer skipped (-SkipAnalyzer).'
        return $true
    }

    $module = Get-Module -ListAvailable -Name 'PSScriptAnalyzer' | Select-Object -First 1
    if (-not $module) {
        if ($Required) {
            Write-Error -Message 'PSScriptAnalyzer is required (-RequireAnalyzer) but is not installed.' -ErrorAction Continue
            return $false
        }
        Write-Warning 'PSScriptAnalyzer is not installed; skipping static analysis. Install with: Install-Module PSScriptAnalyzer -Scope CurrentUser'
        return $true
    }

    Import-Module -Name 'PSScriptAnalyzer' -ErrorAction Stop
    $findings = New-Object 'System.Collections.Generic.List[object]'
    foreach ($file in $Files) {
        $fileFindings = Invoke-ScriptAnalyzer -Path $file -Settings $SettingsFile
        foreach ($item in $fileFindings) {
            $findings.Add($item)
        }
    }

    $errors = @($findings | Where-Object { $_.Severity -eq 'Error' -or $_.Severity -eq 'ParseError' })
    $warnings = @($findings | Where-Object { $_.Severity -eq 'Warning' })

    foreach ($finding in $findings) {
        $msg = "[$($finding.Severity)] $($finding.RuleName) at $($finding.ScriptPath):$($finding.Line): $($finding.Message)"
        if ($finding.Severity -eq 'Error' -or $finding.Severity -eq 'ParseError') {
            Write-Error -Message $msg -ErrorAction Continue
        }
        else {
            Write-Warning -Message $msg
        }
    }

    if ($errors.Count -gt 0) {
        Write-Status "[FAIL] PSScriptAnalyzer found $($errors.Count) error(s) and $($warnings.Count) warning(s)."
        return $false
    }

    if ($warnings.Count -gt 0) {
        Write-Status "[WARN] PSScriptAnalyzer found 0 errors and $($warnings.Count) warning(s)."
    }
    else {
        Write-Status "[ OK ] PSScriptAnalyzer passed with 0 errors and 0 warnings across $($Files.Count) file(s)."
    }
    return $true
}

function Invoke-TestSuite {
    param(
        [Parameter(Mandatory)][string]$TestsDirectory,
        [switch]$Live
    )

    Write-Status '=== [3/3] Pester 5 ==='
    $pesterModule = Get-Module -ListAvailable -Name 'Pester' |
        Where-Object { $_.Version -ge [Version]'5.0.0' } |
        Sort-Object -Property Version -Descending |
        Select-Object -First 1

    if (-not $pesterModule) {
        Write-Error -Message 'Pester 5+ is required but not installed. Install with: Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck' -ErrorAction Continue
        return $false
    }

    Import-Module -Name $pesterModule.Path -ErrorAction Stop

    $config = New-PesterConfiguration
    $config.Run.Path = $TestsDirectory
    $config.Run.PassThru = $true
    $config.Output.Verbosity = 'Normal'
    if (-not $Live) {
        $config.Filter.ExcludeTag = @('Live')
    }

    $result = Invoke-Pester -Configuration $config
    if ($result.TotalCount -eq 0) {
        Write-Error -Message 'Pester discovered 0 tests.' -ErrorAction Continue
        return $false
    }

    if ($result.FailedCount -gt 0 -or $result.FailedBlocksCount -gt 0 -or $result.FailedContainersCount -gt 0) {
        Write-Status "[FAIL] Pester: $($result.PassedCount) passed, $($result.FailedCount) failed, $($result.SkippedCount) skipped."
        return $false
    }

    Write-Status "[ OK ] Pester: $($result.PassedCount) passed, $($result.FailedCount) failed, $($result.SkippedCount) skipped."
    return $true
}

$targetFiles = Get-ValidationTargetFiles -Root $repoRoot

if (-not (Test-SyntaxCurrentHost -Files $targetFiles)) {
    $hasFailures = $true
}

if (-not (Test-SyntaxWindowsPowerShell -Files $targetFiles)) {
    $hasFailures = $true
}

if (-not (Invoke-StaticAnalysis -Files $targetFiles -SettingsFile $settingsPath -Skip:$SkipAnalyzer -Required:$RequireAnalyzer)) {
    $hasFailures = $true
}

if (-not (Invoke-TestSuite -TestsDirectory $PSScriptRoot -Live:$IncludeLive)) {
    $hasFailures = $true
}

if ($hasFailures) {
    Write-Status '=== Validation FAILED ==='
    exit 1
}

Write-Status '=== Validation PASSED ==='
exit 0
