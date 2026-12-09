<#!
.SYNOPSIS
Configures untracked local Git identity files in ~/.config/git.

.DESCRIPTION
Creates or updates ~/.config/git/config.local (personal) and optionally
~/.config/git/config-work.local (work) so personal and work email addresses
stay out of version control. Supports CLI parameters, WINDOTS_GIT_* environment
variables, interactive prompts, and non-interactive fallback.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
param(
    [string]$GitName,
    [string]$GitEmail,
    [string]$WorkGitEmail,
    [string]$WorkGitName,
    [string]$TargetConfigDir = (Join-Path -Path $HOME -ChildPath '.config\git'),
    [switch]$NonInteractive,
    [switch]$Force,
    [switch]$Quiet
)

############################################################
# Initialization
############################################################
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
Initialize-DotfilesLogging -Quiet:$Quiet

############################################################
# Functions
############################################################
function Format-IniValue {
    param(
        [AllowNull()][AllowEmptyString()][string]$Value
    )
    if ($null -eq $Value) {
        return ''
    }
    return (($Value -replace "[\r\n]", '').Trim())
}

function Resolve-IdentityValue {
    param(
        [AllowNull()][AllowEmptyString()][string]$CliValue,
        [Parameter(Mandatory)][string]$EnvVarName
    )
    $cleanCli = Format-IniValue -Value $CliValue
    if (-not [string]::IsNullOrWhiteSpace($cleanCli)) {
        return $cleanCli
    }
    $envValue = [Environment]::GetEnvironmentVariable($EnvVarName)
    $cleanEnv = Format-IniValue -Value $envValue
    if (-not [string]::IsNullOrWhiteSpace($cleanEnv)) {
        return $cleanEnv
    }
    return ''
}

function Test-GitIdentityConfigured {
    param(
        [Parameter(Mandatory)][string]$ConfigPath
    )
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        return $false
    }
    $content = Get-Content -Raw -LiteralPath $ConfigPath -ErrorAction SilentlyContinue
    if ([string]::IsNullOrWhiteSpace($content)) {
        return $false
    }
    $match = [regex]::Match($content, '(?im)^\s*email\s*=\s*(?<email>.+?)\s*$')
    if (-not $match.Success) {
        return $false
    }
    $email = $match.Groups['email'].Value.Trim().Trim('"', "'")
    if ([string]::IsNullOrWhiteSpace($email)) {
        return $false
    }
    if ($email -ieq 'you@example.com' -or $email -ieq 'you@company.com') {
        return $false
    }
    return $true
}

function Get-ConfiguredGitName {
    param(
        [Parameter(Mandatory)][string]$ConfigPath
    )
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        return ''
    }
    $content = Get-Content -Raw -LiteralPath $ConfigPath -ErrorAction SilentlyContinue
    if ([string]::IsNullOrWhiteSpace($content)) {
        return ''
    }
    $match = [regex]::Match($content, '(?im)^\s*name\s*=\s*(?<name>.+?)\s*$')
    if (-not $match.Success) {
        return ''
    }
    $name = Format-IniValue -Value $match.Groups['name'].Value
    if ([string]::IsNullOrWhiteSpace($name) -or $name -ieq 'Your Name') {
        return ''
    }
    return $name
}

function Format-GitConfigValue {
    param(
        [Parameter(Mandatory)][string]$Value
    )
    $clean = Format-IniValue -Value $Value
    if ($clean -match '[\\";#]') {
        $escaped = ($clean -replace '\\', '\\') -replace '"', '\"'
        return "`"$escaped`""
    }
    return $clean
}

function Test-InteractiveSession {
    param(
        [switch]$ForceNonInteractive
    )
    if ($ForceNonInteractive) {
        return $false
    }
    if (-not [Environment]::UserInteractive) {
        return $false
    }
    try {
        foreach ($arg in [Environment]::GetCommandLineArgs()) {
            if ($arg -match '^-(?i)noni') {
                return $false
            }
        }
    }
    catch {
        $null = $_
    }
    try {
        if ([Console]::IsInputRedirected) {
            return $false
        }
    }
    catch {
        return $false
    }
    return $true
}

function Build-GitIdentityContent {
    param(
        [Parameter(Mandatory)][string]$HeaderComment,
        [AllowEmptyString()][string]$Name,
        [AllowEmptyString()][string]$Email
    )
    $cleanName = Format-IniValue -Value $Name
    $cleanEmail = Format-IniValue -Value $Email
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add($HeaderComment)
    $lines.Add('[user]')
    if (-not [string]::IsNullOrWhiteSpace($cleanName)) {
        $lines.Add("    name = $(Format-GitConfigValue -Value $cleanName)")
    }
    if (-not [string]::IsNullOrWhiteSpace($cleanEmail)) {
        $lines.Add("    email = $(Format-GitConfigValue -Value $cleanEmail)")
    }
    return (($lines -join "`n") + "`n")
}

function Save-GitIdentityFile {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [Parameter(Mandatory)][string]$HeaderComment,
        [Parameter(Mandatory)][string]$Label,
        [AllowEmptyString()][string]$Name,
        [AllowEmptyString()][string]$Email,
        [switch]$ForceOverwrite
    )

    $fileExists = Test-Path -LiteralPath $ConfigPath -PathType Leaf
    if ($fileExists -and -not $ForceOverwrite) {
        Write-Warn "$Label already exists at $ConfigPath; pass -Force to update."
        return $false
    }

    $cleanName = Format-IniValue -Value $Name
    $cleanEmail = Format-IniValue -Value $Email
    if ([string]::IsNullOrWhiteSpace($cleanName) -and [string]::IsNullOrWhiteSpace($cleanEmail)) {
        return $false
    }

    if (-not $PSCmdlet.ShouldProcess($ConfigPath, "Write $Label configuration")) {
        return $false
    }

    if ($fileExists) {
        $gitCmd = Get-Command -Name 'git' -ErrorAction SilentlyContinue
        if ($gitCmd) {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                if (-not [string]::IsNullOrWhiteSpace($cleanName)) {
                    $null = & $gitCmd.Source config --file $ConfigPath user.name $cleanName 2>&1
                    if ($LASTEXITCODE -ne 0) { throw "git config failed setting user.name in $ConfigPath." }
                }
                if (-not [string]::IsNullOrWhiteSpace($cleanEmail)) {
                    $null = & $gitCmd.Source config --file $ConfigPath user.email $cleanEmail 2>&1
                    if ($LASTEXITCODE -ne 0) { throw "git config failed setting user.email in $ConfigPath." }
                }
            }
            finally {
                $ErrorActionPreference = $prevEap
            }
            # Normalize CRLF written by git config on Windows back to LF without BOM
            $normalized = ([System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8) -replace "`r`n", "`n")
            Write-Utf8NoBomFile -Path $ConfigPath -Content $normalized
            Write-Ok "Updated $Label at $ConfigPath."
            return $true
        }

        # Fallback if git is not installed yet: preserve omitted field from existing file
        if ([string]::IsNullOrWhiteSpace($cleanName)) {
            $cleanName = Get-ConfiguredGitName -ConfigPath $ConfigPath
        }
        if ([string]::IsNullOrWhiteSpace($cleanEmail)) {
            $existingContent = Get-Content -Raw -LiteralPath $ConfigPath -ErrorAction SilentlyContinue
            $emailMatch = [regex]::Match([string]$existingContent, '(?im)^\s*email\s*=\s*(?<email>.+?)\s*$')
            if ($emailMatch.Success) {
                $cleanEmail = Format-IniValue -Value $emailMatch.Groups['email'].Value.Trim('"', "'")
            }
        }
    }

    $content = Build-GitIdentityContent -HeaderComment $HeaderComment -Name $cleanName -Email $cleanEmail
    Write-Utf8NoBomFile -Path $ConfigPath -Content $content
    Write-Ok "Wrote $Label to $ConfigPath."
    return $true
}

function Write-NextStepsGuidance {
    param(
        [Parameter(Mandatory)][string]$WarningMessage
    )
    Write-Warn $WarningMessage
    Write-Warn 'Configure Git identity with either command:'
    Write-Warn '  .\bin\git-identity.ps1 -GitName "Your Name" -GitEmail "you@example.com"'
    Write-Warn '  Copy-Item ~/.config/git/config.local.example ~/.config/git/config.local'
}

############################################################
# Execution
############################################################
$localConfigPath = Join-Path -Path $TargetConfigDir -ChildPath 'config.local'
$workConfigPath = Join-Path -Path $TargetConfigDir -ChildPath 'config-work.local'

$resolvedName = Resolve-IdentityValue -CliValue $GitName -EnvVarName 'WINDOTS_GIT_NAME'
$resolvedEmail = Resolve-IdentityValue -CliValue $GitEmail -EnvVarName 'WINDOTS_GIT_EMAIL'
$resolvedWorkEmail = Resolve-IdentityValue -CliValue $WorkGitEmail -EnvVarName 'WINDOTS_WORK_GIT_EMAIL'
$resolvedWorkName = Resolve-IdentityValue -CliValue $WorkGitName -EnvVarName 'WINDOTS_WORK_GIT_NAME'

$hasPersonalInput = (-not [string]::IsNullOrWhiteSpace($resolvedName)) -or (-not [string]::IsNullOrWhiteSpace($resolvedEmail))
$hasWorkInput = -not [string]::IsNullOrWhiteSpace($resolvedWorkEmail)
$hasAnyExplicitInput = $hasPersonalInput -or $hasWorkInput

$localFileExists = Test-Path -LiteralPath $localConfigPath -PathType Leaf
$alreadyConfigured = Test-GitIdentityConfigured -ConfigPath $localConfigPath

# Path 1: Existing config.local, no -Force, and no explicit CLI params or env vars
if ($localFileExists -and -not $Force -and -not $hasAnyExplicitInput) {
    if ($alreadyConfigured) {
        Write-Ok 'Git identity already configured.'
    }
    else {
        Write-NextStepsGuidance -WarningMessage "Existing $localConfigPath has no configured email; leaving untouched (pass -Force to update)."
    }
    exit 0
}

# Path 2: Explicit values provided via CLI params or environment variables
if ($hasAnyExplicitInput) {
    if ($hasPersonalInput) {
        $null = Save-GitIdentityFile `
            -ConfigPath $localConfigPath `
            -HeaderComment '# Local personal Git identity (untracked; managed by bin\git-identity.ps1)' `
            -Label 'personal Git identity' `
            -Name $resolvedName `
            -Email $resolvedEmail `
            -ForceOverwrite:$Force
    }

    if ($hasWorkInput) {
        $effectiveWorkName = $resolvedWorkName
        if ([string]::IsNullOrWhiteSpace($effectiveWorkName)) {
            $effectiveWorkName = $resolvedName
        }
        if ([string]::IsNullOrWhiteSpace($effectiveWorkName)) {
            $effectiveWorkName = Get-ConfiguredGitName -ConfigPath $localConfigPath
        }
        $null = Save-GitIdentityFile `
            -ConfigPath $workConfigPath `
            -HeaderComment '# Local work Git identity (untracked; managed by bin\git-identity.ps1)' `
            -Label 'work Git identity' `
            -Name $effectiveWorkName `
            -Email $resolvedWorkEmail `
            -ForceOverwrite:$Force
    }

    exit 0
}

# Path 3: Interactive session, not configured (or -Force), no explicit values provided
if (Test-InteractiveSession -ForceNonInteractive:$NonInteractive) {
    Write-Info 'Configuring local Git identity (stored untracked in ~/.config/git/).'
    $workFileExists = Test-Path -LiteralPath $workConfigPath -PathType Leaf
    try {
        $promptName = Format-IniValue -Value (Read-Host -Prompt 'Git display name (Enter to skip)')
        $promptEmail = Format-IniValue -Value (Read-Host -Prompt 'Personal Git email (Enter to skip)')
        $promptWorkEmail = ''
        if (-not $workFileExists -or $Force) {
            $promptWorkEmail = Format-IniValue -Value (Read-Host -Prompt 'Work Git email (optional, Enter to skip)')
        }
    }
    catch {
        Write-NextStepsGuidance -WarningMessage "Unable to prompt interactively ($($_.Exception.Message))."
        exit 0
    }

    if (-not [string]::IsNullOrWhiteSpace($promptName) -or -not [string]::IsNullOrWhiteSpace($promptEmail)) {
        $null = Save-GitIdentityFile `
            -ConfigPath $localConfigPath `
            -HeaderComment '# Local personal Git identity (untracked; managed by bin\git-identity.ps1)' `
            -Label 'personal Git identity' `
            -Name $promptName `
            -Email $promptEmail `
            -ForceOverwrite:$Force
    }

    if (-not [string]::IsNullOrWhiteSpace($promptWorkEmail)) {
        $effectiveWorkName = if (-not [string]::IsNullOrWhiteSpace($promptName)) {
            $promptName
        }
        else {
            Get-ConfiguredGitName -ConfigPath $localConfigPath
        }
        $null = Save-GitIdentityFile `
            -ConfigPath $workConfigPath `
            -HeaderComment '# Local work Git identity (untracked; managed by bin\git-identity.ps1)' `
            -Label 'work Git identity' `
            -Name $effectiveWorkName `
            -Email $promptWorkEmail `
            -ForceOverwrite:$Force
    }

    if (-not (Test-GitIdentityConfigured -ConfigPath $localConfigPath)) {
        Write-NextStepsGuidance -WarningMessage 'Personal Git identity was skipped or is incomplete.'
    }

    exit 0
}

# Path 4: Non-interactive session (or -NonInteractive), not configured, no values provided
Write-NextStepsGuidance -WarningMessage "Git identity is not configured at $localConfigPath."
exit 0
