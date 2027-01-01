# tests/unit/Core/Locale.Core.Tests.ps1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Repo   = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
    $script:Module = Join-Path $script:Repo 'SCRIPTS/Core/Kivigi-Locale.psm1'
    Import-Module $script:Module -Force -DisableNameChecking

    function Get-LimitedText {
        # The same calls in a PowerShell limited as AppLocker or App Control do.
        param([string]$Call)
        $shell = (Get-Process -Id $PID).Path
        $code = "`$ExecutionContext.SessionState.LanguageMode = 'ConstrainedLanguage'; Import-Module '$script:Module' -DisableNameChecking; " +
                "`$null = Initialize-Locale -Language fr -ConfigDir '$(Join-Path $script:Repo 'CONFIG')'; $Call"
        $ErrorActionPreference = 'Continue'
        return (& $shell -NoProfile -Command $code 2>&1 | Out-String).Trim()
    }
}

Describe 'Locale: a number in a text' -Tag 'Unit', 'Fast' {

    It 'writes <Count> as "<Want>"' -ForEach @(
        @{ Count = 0; Want = '0 defects' }, @{ Count = 1; Want = '1 defect' }, @{ Count = 2; Want = '2 defects' }
    ) {
        Get-LocaleString -Key 'test.no.such.key' -Default '{count} {count|defect|defects}' -Vars @{ count = $Count } | Should -Be $Want
    }
}

Describe 'Locale: PowerShell limited by a policy' -Tag 'Unit', 'Fast' {

    It 'still reads the French texts, and their plurals' {
        $three = Get-LimitedText "Get-LocaleString 'window.defects' -Vars @{ count = 3 }"
        $three | Should -Match '^3 .+s$'
        Get-LimitedText "Get-LocaleString 'window.defects' -Vars @{ count = 0 }" | Should -Be $three.Replace('3', '0').TrimEnd('s')
    }
}
