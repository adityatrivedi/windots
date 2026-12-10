BeforeAll {
    $script:repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:bootstrapScript = Join-Path -Path $script:repoRoot -ChildPath 'bin\bootstrap.ps1'
    $script:winPsExe = (Get-Command -Name 'powershell.exe' -ErrorAction Stop).Source

    function New-BootstrapStubArchive {
        param(
            [Parameter(Mandatory)][string]$StubContent
        )

        $stageRoot = Join-Path -Path $TestDrive -ChildPath ('bs_stage_' + [guid]::NewGuid().ToString('N'))
        $innerBin = Join-Path -Path $stageRoot -ChildPath 'windots-main\bin'
        New-Item -ItemType Directory -Path $innerBin -Force | Out-Null

        $stubPath = Join-Path -Path $innerBin -ChildPath 'bootstrap.ps1'
        [System.IO.File]::WriteAllText($stubPath, $StubContent, (New-Object System.Text.UTF8Encoding($false)))

        $zipPath = Join-Path -Path $TestDrive -ChildPath ('bs_archive_' + [guid]::NewGuid().ToString('N') + '.zip')
        Compress-Archive -Path (Join-Path -Path $stageRoot -ChildPath 'windots-main') -DestinationPath $zipPath -Force
        return $zipPath
    }

    function Invoke-BootstrapRemoteShim {
        param(
            [Parameter(Mandatory)][string]$ArchiveUrl,
            [Parameter(Mandatory)][string]$TargetDir
        )

        $escapedBootstrap = $script:bootstrapScript -replace "'", "''"
        $cmd = "iex ([System.IO.File]::ReadAllText('$escapedBootstrap', [System.Text.Encoding]::UTF8))"

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:winPsExe
        $psi.Arguments = "-NoLogo -NoProfile -ExecutionPolicy Restricted -Command `"$cmd`""
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        # Remove inherited PSModulePath so powershell.exe does not try to load PS 7 modules
        if ($psi.EnvironmentVariables.ContainsKey('PSModulePath')) {
            $psi.EnvironmentVariables.Remove('PSModulePath')
        }
        $psi.EnvironmentVariables['WINDOTS_ARCHIVE_URL'] = $ArchiveUrl
        $psi.EnvironmentVariables['WINDOTS_DIR'] = $TargetDir

        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $exited = $proc.WaitForExit(30000)
        if (-not $exited) {
            try { $proc.Kill() } catch { $null = $_ }
            throw 'Remote bootstrap shim timed out.'
        }

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            StdOut   = $outTask.GetAwaiter().GetResult()
            StdErr   = $errTask.GetAwaiter().GetResult()
        }
    }
}

Describe 'bin\bootstrap.ps1' {
    Context 'irm | iex remote execution shim' {
        It 'extracts archive and runs bin\bootstrap.ps1 under ExecutionPolicy Restricted' {
            $extractDir = Join-Path -Path $TestDrive -ChildPath ('bs_ok_' + [guid]::NewGuid().ToString('N'))
            $markerPath = Join-Path -Path $TestDrive -ChildPath ('bs_marker_' + [guid]::NewGuid().ToString('N') + '.txt')
            $escapedMarker = $markerPath -replace "'", "''"

            $stub = @"
param(
    [switch]`$ElevateLink,
    [switch]`$Verify
)
[System.IO.File]::WriteAllText('$escapedMarker', "ElevateLink=`$ElevateLink;Verify=`$Verify")
exit 0
"@
            $zipPath = New-BootstrapStubArchive -StubContent $stub
            $res = Invoke-BootstrapRemoteShim -ArchiveUrl $zipPath -TargetDir $extractDir

            $res.ExitCode | Should -Be 0 -Because ("StdErr: " + $res.StdErr)
            Test-Path -LiteralPath $markerPath -PathType Leaf | Should -BeTrue
            [System.IO.File]::ReadAllText($markerPath) | Should -Be 'ElevateLink=True;Verify=True'
        }

        It 'throws with the child exit code without closing the caller host when extracted bootstrap fails' {
            $extractDir = Join-Path -Path $TestDrive -ChildPath ('bs_fail_' + [guid]::NewGuid().ToString('N'))
            $stub = "exit 42`n"

            $zipPath = New-BootstrapStubArchive -StubContent $stub
            $res = Invoke-BootstrapRemoteShim -ArchiveUrl $zipPath -TargetDir $extractDir

            $res.ExitCode | Should -Not -Be 0
            ($res.StdOut + "`n" + $res.StdErr) | Should -Match '42'

            # Verify a try/catch around iex keeps the caller's shell alive (does not call exit)
            $escapedBootstrap = $script:bootstrapScript -replace "'", "''"
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:winPsExe
            $psi.Arguments = "-NoLogo -NoProfile -ExecutionPolicy Restricted -Command `"try { Invoke-Expression ([System.IO.File]::ReadAllText('$escapedBootstrap')) } catch { Write-Output ('CAUGHT=' + `$_.Exception.Message) }; Write-Output 'HOST_ALIVE'`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $psi.EnvironmentVariables['WINDOTS_ARCHIVE_URL'] = $zipPath
            $psi.EnvironmentVariables['WINDOTS_DIR'] = (Join-Path -Path $TestDrive -ChildPath ('bs_alive_' + [guid]::NewGuid().ToString('N')))
            $proc = [System.Diagnostics.Process]::Start($psi)
            $errTask = $proc.StandardError.ReadToEndAsync()
            $out = $proc.StandardOutput.ReadToEnd()
            $null = $errTask.GetAwaiter().GetResult()
            $proc.WaitForExit(30000) | Should -BeTrue
            $proc.ExitCode | Should -Be 0
            $out | Should -Match 'CAUGHT=.*42'
            $out | Should -Match 'HOST_ALIVE'
        }
    }

    Context 'parameter contract' {
        It 'passes only valid parameters to every child script invoked via $PSScriptRoot' {
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:bootstrapScript, [ref]$tokens, [ref]$parseErrors)
            $parseErrors.Count | Should -Be 0

            $invocations = @($ast.FindAll({
                param($node)
                if ($node -isnot [System.Management.Automation.Language.CommandAst]) { return $false }
                if ($node.InvocationOperator -ne [System.Management.Automation.Language.TokenKind]::Ampersand) { return $false }
                if ($node.CommandElements.Count -eq 0) { return $false }
                $first = $node.CommandElements[0]
                if ($first -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
                    return ($first.Value -match '^\$PSScriptRoot[\\/][^\\/]+\.ps1$')
                }
                return $false
            }, $true))

            $invocations.Count | Should -BeGreaterThan 0

            $binDir = Split-Path -Path $script:bootstrapScript -Parent
            foreach ($cmdAst in $invocations) {
                $rawTarget = $cmdAst.CommandElements[0].Value
                $relName = $rawTarget -replace '^\$PSScriptRoot[\\/]', ''
                $targetPath = Join-Path -Path $binDir -ChildPath $relName
                Test-Path -LiteralPath $targetPath -PathType Leaf | Should -BeTrue -Because "Child script '$relName' invoked by bootstrap.ps1 must exist"

                $targetCmd = Get-Command -Name $targetPath -CommandType ExternalScript -ErrorAction Stop
                $validNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($pKey in $targetCmd.Parameters.Keys) {
                    $null = $validNames.Add($pKey)
                    foreach ($alias in @($targetCmd.Parameters[$pKey].Aliases)) {
                        if (-not [string]::IsNullOrWhiteSpace($alias)) {
                            $null = $validNames.Add($alias)
                        }
                    }
                }

                for ($i = 1; $i -lt $cmdAst.CommandElements.Count; $i++) {
                    $el = $cmdAst.CommandElements[$i]
                    if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                        $validNames.Contains($el.ParameterName) | Should -BeTrue -Because "bootstrap.ps1 passes -$($el.ParameterName) to $relName"
                    }
                }
            }
        }
    }
}
