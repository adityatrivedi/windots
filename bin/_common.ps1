$script:DotfilesQuiet = $false
$script:DotfilesLogFile = $null

function Get-DotfilesLogPath {
    [CmdletBinding()]
    param(
        [Alias('Name')]
        [string]$Prefix = 'windots'
    )
    $localAppData = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $env:LOCALAPPDATA
    }
    else {
        Join-Path -Path $HOME -ChildPath 'AppData\Local'
    }
    $logDir = Join-Path -Path $localAppData -ChildPath 'windots\logs'
    $timestamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    return (Join-Path -Path $logDir -ChildPath "${Prefix}-${timestamp}.log")
}

function Initialize-DotfilesLogging {
    [CmdletBinding()]
    param(
        [switch]$Quiet,
        [string]$LogFile
    )
    $script:DotfilesQuiet = [bool]$Quiet
    if ([string]::IsNullOrWhiteSpace($LogFile)) {
        $script:DotfilesLogFile = $null
    }
    else {
        $resolvedLog = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LogFile)
        $logDir = Split-Path -Path $resolvedLog -Parent
        if ($logDir -and -not (Test-Path -LiteralPath $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        $script:DotfilesLogFile = $resolvedLog
    }
}

function Write-DotfilesLogLine {
    param(
        [Parameter(Mandatory)][string]$Level,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message
    )
    $logVar = Get-Variable -Name 'DotfilesLogFile' -Scope Script -ErrorAction SilentlyContinue
    if ($null -eq $logVar -or [string]::IsNullOrWhiteSpace($logVar.Value)) {
        return
    }
    try {
        $logPath = [string]$logVar.Value
        $logDir = Split-Path -Path $logPath -Parent
        if ($logDir -and -not (Test-Path -LiteralPath $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::AppendAllText($logPath, "[$ts] [$Level] $Message`n", $utf8NoBom)
    }
    catch {
        $null = $_
    }
}

function Test-DotfilesQuiet {
    $qVar = Get-Variable -Name 'DotfilesQuiet' -Scope Script -ErrorAction SilentlyContinue
    if ($null -eq $qVar) { return $false }
    return [bool]$qVar.Value
}

# Logging functions
function Write-Info {
    param([string]$Message)
    Write-DotfilesLogLine -Level 'INFO' -Message $Message
    if (Test-DotfilesQuiet) { return }
    Write-Information -MessageData "[INFO] $Message" -InformationAction Continue
}

function Write-Warn {
    param([string]$Message)
    Write-DotfilesLogLine -Level 'WARN' -Message $Message
    Write-Warning $Message
}

function Write-Ok {
    param([string]$Message)
    Write-DotfilesLogLine -Level ' OK ' -Message $Message
    if (Test-DotfilesQuiet) { return }
    Write-Information -MessageData "[ OK ] $Message" -InformationAction Continue
}

function Write-Err {
    param([string]$Message)
    Write-DotfilesLogLine -Level 'ERR ' -Message $Message
    Write-Error -Message $Message -ErrorAction Continue
}

function Invoke-ElevatedPowerShell {
    [CmdletBinding(DefaultParameterSetName = 'ScriptBlock')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'ScriptBlock')]
        [scriptblock]$ScriptBlock,

        [Parameter(Mandatory, ParameterSetName = 'CommandText')]
        [string]$CommandText,

        [hashtable]$Arguments,

        [string]$LogFile
    )

    $effectiveLogFile = $LogFile
    if ([string]::IsNullOrWhiteSpace($effectiveLogFile)) {
        $logVar = Get-Variable -Name 'DotfilesLogFile' -Scope Script -ErrorAction SilentlyContinue
        if ($null -ne $logVar -and -not [string]::IsNullOrWhiteSpace($logVar.Value)) {
            $effectiveLogFile = [string]$logVar.Value
        }
        else {
            $effectiveLogFile = Get-DotfilesLogPath -Prefix 'elevated'
        }
    }
    $resolvedLogFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($effectiveLogFile)
    $logB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($resolvedLogFile))

    $body = if ($PSCmdlet.ParameterSetName -eq 'ScriptBlock') { $ScriptBlock.ToString() } else { $CommandText }

    $argsSetup = ''
    $invokeExpr = "& {`n$body`n}"
    if ($null -ne $Arguments -and $Arguments.Count -gt 0) {
        $argsJson = $Arguments | ConvertTo-Json -Depth 10 -Compress
        $argsB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($argsJson))
        $argsSetup = @"
`$__params = @{}
`$__argsObj = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$argsB64')) | ConvertFrom-Json
foreach (`$__prop in `$__argsObj.PSObject.Properties) {
    `$__params[`$__prop.Name] = `$__prop.Value
}
"@
        $invokeExpr = "& {`n$body`n} @__params"
    }

    $wrapper = @"
`$ErrorActionPreference = 'Stop'
`$__logPath = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$logB64'))
`$__logDir = Split-Path -Path `$__logPath -Parent
if (`$__logDir -and -not (Test-Path -LiteralPath `$__logDir)) {
    New-Item -ItemType Directory -Path `$__logDir -Force | Out-Null
}
`$__transcriptStarted = `$false
try {
    Start-Transcript -Path `$__logPath -Append -Force | Out-Null
    `$__transcriptStarted = `$true
}
catch {
    `$null = `$_
}
`$__exitCode = 0
try {
$argsSetup
    $invokeExpr
}
catch {
    Write-Error `$_
    `$__exitCode = 1
}
finally {
    if (`$__transcriptStarted) {
        try { Stop-Transcript | Out-Null } catch { `$null = `$_ }
    }
}
exit `$__exitCode
"@

    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($wrapper))
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded) -Verb RunAs -PassThru
    $proc.WaitForExit()
    return $proc.ExitCode
}

# Safely unlink a symbolic link or junction without traversing target directory contents (PS 5.1 safe)
function Remove-ReparsePoint {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][System.IO.FileSystemInfo]$Item
    )
    if ($Item.Attributes -band [System.IO.FileAttributes]::Directory) {
        [System.IO.Directory]::Delete($Path)
    }
    else {
        [System.IO.File]::Delete($Path)
    }
}

function Get-WingetManifest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Package manifest not found: $Path"
    }
    $raw = @(Get-Content -Raw -LiteralPath $Path -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
    $entries = New-Object 'System.Collections.Generic.List[object]'
    foreach ($item in $raw) {
        if ($item -is [string]) {
            $entries.Add([pscustomobject]@{
                Id              = $item
                Scope           = 'user'
                Source          = 'winget'
                SourceArg       = $null
                SourceType      = 'Microsoft.Rest'
                InstallerType   = ''
                ExpectedVersion = $null
                Pinned          = $false
                Command         = $null
            })
        }
        else {
            $scope = if ($null -ne $item.PSObject.Properties['scope'] -and -not [string]::IsNullOrWhiteSpace([string]$item.scope)) { [string]$item.scope } else { 'user' }
            $source = if ($null -ne $item.PSObject.Properties['source'] -and -not [string]::IsNullOrWhiteSpace([string]$item.source)) { [string]$item.source } else { 'winget' }
            $sourceArg = if ($null -ne $item.PSObject.Properties['sourceArg']) { $item.sourceArg } else { $null }
            $sourceType = if ($null -ne $item.PSObject.Properties['sourceType'] -and -not [string]::IsNullOrWhiteSpace([string]$item.sourceType)) { [string]$item.sourceType } else { 'Microsoft.Rest' }
            $installerType = if ($null -ne $item.PSObject.Properties['installerType'] -and $null -ne $item.installerType) { [string]$item.installerType } else { '' }
            $expectedVersion = if ($null -ne $item.PSObject.Properties['version']) { $item.version } else { $null }
            $pinned = if ($null -ne $item.PSObject.Properties['pinned']) { [bool]$item.pinned } else { $false }
            $command = if ($null -ne $item.PSObject.Properties['command'] -and -not [string]::IsNullOrWhiteSpace([string]$item.command)) { ([string]$item.command).Trim() } else { $null }
            $entries.Add([pscustomobject]@{
                Id              = [string]$item.id
                Scope           = $scope
                Source          = $source
                SourceArg       = $sourceArg
                SourceType      = $sourceType
                InstallerType   = $installerType
                ExpectedVersion = $expectedVersion
                Pinned          = $pinned
                Command         = $command
            })
        }
    }
    return $entries.ToArray()
}

function Test-ExternalCommandAvailable {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][AllowNull()][string]$Command
    )
    return [bool](-not [string]::IsNullOrWhiteSpace($Command) -and (Get-Command -Name $Command -ErrorAction SilentlyContinue))
}

function Invoke-NativeCapture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [switch]$StdoutOnly
    )
    # In Windows PowerShell 5.1, native stderr lines become ErrorRecords that
    # terminate under $ErrorActionPreference = 'Stop' (even with 2>&1 or 2>$null).
    # Capture under Continue and judge success solely by $LASTEXITCODE.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($StdoutOnly) {
            $raw = & $FilePath @ArgumentList 2>$null
        }
        else {
            $raw = & $FilePath @ArgumentList 2>&1
        }
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prevEap
    }
    $text = (($raw | ForEach-Object { [string]$_ }) -join "`n").Trim()
    return [PSCustomObject]@{
        ExitCode = $code
        Output   = $text
    }
}

function Get-WingetSnapshots {
    [CmdletBinding()]
    param(
        [string[]]$Sources = @('winget')
    )
    $snapshots = @{}
    try {
        $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList @('list', '--accept-source-agreements') -StdoutOnly
        $snapshots['winget'] = $res.Output
    }
    catch {
        $snapshots['winget'] = ''
    }
    $customSources = @($Sources | Where-Object { $_ -and $_ -ne 'winget' } | Select-Object -Unique)
    foreach ($src in $customSources) {
        try {
            $res = Invoke-NativeCapture -FilePath 'winget' -ArgumentList @('list', '--source', $src, '--accept-source-agreements') -StdoutOnly
            $snapshots[$src] = $res.Output
        }
        catch {
            $snapshots[$src] = ''
        }
    }
    return $snapshots
}

function Test-WingetPackageInSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Id,
        [AllowEmptyString()][AllowNull()][string]$Snapshot
    )
    if ([string]::IsNullOrEmpty($Snapshot)) {
        return $false
    }
    return ($Snapshot -match "(?im)(?:^|\s)$([regex]::Escape($Id))(?:\s|$)")
}

function Get-WingetInstalledVersionFromSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Id,
        [AllowEmptyString()][AllowNull()][string]$Snapshot
    )
    if ([string]::IsNullOrEmpty($Snapshot)) {
        return $null
    }
    $escapedId = [regex]::Escape($Id)
    $lines = $Snapshot -split "`r?`n"
    $line = $lines | Where-Object { $_ -match "(?i)(?:^|\s)$escapedId(?:\s|$)" } | Select-Object -First 1
    if (-not $line) {
        return $null
    }

    $cols = @(($line -split '\s{2,}') | Where-Object { $_ -and ($_ -notmatch '^\-+$') })
    if ($cols.Count -ge 2) {
        $idIdx = -1
        for ($i = 0; $i -lt $cols.Count; $i++) {
            if ($cols[$i].Trim() -ieq $Id) {
                $idIdx = $i
                break
            }
        }
        if ($idIdx -ge 0 -and ($idIdx + 1) -lt $cols.Count) {
            $candidate = ($cols[$idIdx + 1].Trim() -split '\s+')[0]
            if ($candidate -and $candidate -match '^[vV]?[0-9]') {
                return $candidate
            }
        }
        elseif ($cols.Count -ge 3) {
            $candidate = ($cols[2].Trim() -split '\s+')[0]
            if ($candidate -and $candidate -match '^[vV]?[0-9]') {
                return $candidate
            }
        }
    }

    if ($line -match "(?i)(?:^|\s)$escapedId\s+(?<rest>.+)$") {
        $tokens = @($Matches['rest'] -split '\s+' | Where-Object { $_ -ne '' })
        $verToken = $tokens | Where-Object { $_ -match '^[vV]?[0-9][0-9A-Za-z.+_-]*$' } | Select-Object -First 1
        if ($verToken) { return $verToken }
    }
    return 'UNKNOWN'
}

function Read-Utf8File {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path
    )
    $resolvedPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    return [System.IO.File]::ReadAllText($resolvedPath, [System.Text.Encoding]::UTF8)
}

function ConvertFrom-Jsonc {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][AllowEmptyString()][string]$InputText
    )
    process {
        $clean = $InputText.TrimStart([char]0xFEFF)
        # Strip // line comments and /* ... */ block comments while preserving JSON string literals
        $clean = $clean -replace '(?s)("(?:\\.|[^"\\])*")|//[^\r\n]*|/\*.*?\*/', '$1'
        # Strip trailing commas before } or ] while preserving JSON string literals
        $clean = $clean -replace '("(?:\\.|[^"\\])*")|,(?=\s*[\}\]])', '$1'
        if ([string]::IsNullOrWhiteSpace($clean)) {
            throw 'JSON input is empty.'
        }
        return ($clean | ConvertFrom-Json -ErrorAction Stop)
    }
}

function Write-Utf8NoBomFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content
    )
    $resolvedPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $parentDir = Split-Path -Path $resolvedPath -Parent
    if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    $fileName = [System.IO.Path]::GetFileName($resolvedPath)
    $tmpPath = Join-Path -Path $parentDir -ChildPath (".${fileName}." + [guid]::NewGuid().ToString('N') + '.tmp')
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    try {
        [System.IO.File]::WriteAllText($tmpPath, $Content, $utf8NoBom)
        if (Test-Path -LiteralPath $resolvedPath) {
            [System.IO.File]::Replace($tmpPath, $resolvedPath, [NullString]::Value)
        }
        else {
            [System.IO.File]::Move($tmpPath, $resolvedPath)
        }
    }
    catch {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
        throw
    }
}

function Get-DocumentsPath {
    [CmdletBinding()]
    param()
    $docs = [Environment]::GetFolderPath('MyDocuments')
    if (-not [string]::IsNullOrWhiteSpace($docs)) {
        return $docs
    }
    return (Join-Path -Path $HOME -ChildPath 'Documents')
}
