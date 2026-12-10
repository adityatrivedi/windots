@{
  Severity     = @('Error', 'Warning')
  ExcludeRules = @(
    # Shared quiet flag and winget cache state across dot-sourced bin scripts
    'PSAvoidGlobalVars'
    # Intentional for starship and zoxide shell init in .config/powershell/profile.ps1
    'PSAvoidUsingInvokeExpression'
    # Intentional for standalone irm|iex bootstrap path and help output in bin/bootstrap.ps1
    'PSAvoidUsingWriteHost'
    # Intentional shell navigation shortcut (`function ~`) in .config/powershell/profile.ps1
    'PSReservedCmdletChar'
    # Suppress false positives on scriptblocks, Pester hooks, and wrapper functions
    'PSReviewUnusedParameter'
    # Existing helper names across bin/ and profile (Ensure-*, Refresh-*, Revert-*)
    'PSUseApprovedVerbs'
    # Repository standardizes on UTF-8 without BOM (.editorconfig / .gitattributes)
    'PSUseBOMForUnicodeEncodedFile'
    # Internal Set-* helper functions in bin/bootstrap.ps1 and bin/modules.ps1
    'PSUseShouldProcessForStateChangingFunctions'
    # Existing plural helper names (Remove-ConfigLinks, Uninstall-Packages, etc.)
    'PSUseSingularNouns'
  )
  Rules        = @{
    PSUseCompatibleSyntax = @{
      Enable         = $true
      TargetVersions = @('5.1', '7.0')
    }
  }
}
