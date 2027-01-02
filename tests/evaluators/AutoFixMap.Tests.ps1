#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - Does an AutoFix correction really end the defect?

    The window sends a technician to AutoFix only for the rules listed in
    Get-WindowFixMap. Each line of that list is proved here on the functions
    that judge the rules: with the reading before the correction the rule is a
    defect, with the reading after it the rule is not one any more.
#>

BeforeDiscovery {
    # Check = what SecurityScan reads; Bad and Good = value and status before and after.
    $script:Cases = @(
        @{ Rule = 8;  Fix = 'SEC-001'; Checks = @(, @('Identity', 'Guest Account', 'Enabled', 'Fail', 'Disabled', 'Pass')) }
        @{ Rule = 11; Fix = 'SEC-011'; Checks = @(@('Identity', 'LSA Protection (PPL)', 'Disabled', 'Warning', 'Enabled', 'Pass'), @('Identity', 'Stored Credentials', '2 found', 'Info', '2 found', 'Info')) }
        @{ Rule = 12; Fix = 'SEC-006'; Checks = @(, @('Identity', 'Auto-Logon', 'Enabled (test)', 'Fail', 'Disabled', 'Pass')) }
        @{ Rule = 14; Fix = 'NET-003'; Checks = @(@('NetSec', 'Firewall (Public)', 'Disabled', 'Fail', 'Enabled', 'Pass'), @('Defender', 'Real-Time Protection', 'Enabled', 'Pass', 'Enabled', 'Pass')) }
        @{ Rule = 14; Fix = 'SEC-003'; Checks = @(@('NetSec', 'Firewall (Public)', 'Enabled', 'Pass', 'Enabled', 'Pass'), @('Defender', 'Real-Time Protection', 'Disabled', 'Fail', 'Enabled', 'Pass')) }
        @{ Rule = 17; Fix = 'NET-003'; Checks = @(, @('NetSec', 'Firewall (Public)', 'Disabled', 'Fail', 'Enabled', 'Pass')) }
        @{ Rule = 21; Fix = 'SEC-002'; Checks = @(, @('Surface', 'SMBv1 Protocol', 'ENABLED', 'Fail', 'Disabled', 'Pass')) }
        @{ Rule = 36; Fix = 'SEC-017'; Checks = @(, @('WinSec', 'Logon Audit Policy', 'Minimal', 'Fail', 'Full', 'Pass')) }
    )
}
BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    . (Join-Path $script:RepoRoot 'tests\Get-EvaluatorSource.ps1')
    . ([scriptblock]::Create((Get-EvaluatorSource -ScriptPath (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'))))
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Core\Kivigi-WindowModel.psm1') -Force -DisableNameChecking
    $script:AutoFix = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'SCRIPTS\Core\Invoke-AutoFix.ps1'))
    function Get-Judgement {
        param([int]$Rule, [object[]]$Checks, [int]$At)
        $e = @{ Checks = @($Checks | ForEach-Object { @{ Category = $_[0]; Check = $_[1]; Value = $_[$At]; Status = $_[$At + 1] } }) }
        $r = switch ($Rule) { 8 { Get-R8 $e } 11 { Get-R11 $e } 12 { Get-R12 $e } 14 { Get-R14 $e $null } 17 { Get-R17 $e $null $null } 21 { Get-R21 $e } 36 { Get-R36 $e } }
        return $r
    }
    function New-Data {
        param([hashtable]$Detail)
        return [PSCustomObject]@{ ModuleDetails = @([PSCustomObject]@{ Rules = @($Detail.Keys | ForEach-Object { [PSCustomObject]@{ Id = "R$_"; Detail = ''; Meta = [PSCustomObject]@{ fr = $Detail[$_]; en = $Detail[$_] } } }) }) }
    }
    function Get-Letters { param([int[]]$Defects) return (@(1..42 | ForEach-Object { if ($Defects -contains $_) { 'd' } else { 'o' } }) -join '') }
}

Describe 'AutoFix ends the defect it is offered for' -Tag 'Fast' {
    It 'rule <Rule>, <Fix>' -ForEach $script:Cases {
        (Get-Judgement $Rule $Checks 2).FindingClass | Should -Be 'defect'
        (Get-Judgement $Rule $Checks 4).FindingClass | Should -Not -Be 'defect'
        (Get-WindowFixMap)[$Rule] | Should -Contain $Fix
        $script:AutoFix | Should -Match "@\{Id='$Fix'"
    }
    It 'lists no correction without such a proof' {
        $proved = @('8 SEC-001', '11 SEC-011', '12 SEC-006', '14 NET-003', '14 SEC-003', '17 NET-003', '21 SEC-002', '36 SEC-017')
        $map = Get-WindowFixMap
        $listed = @(foreach ($r in $map.Keys) { foreach ($f in $map[$r]) { "$r $f" } })
        @($listed | Sort-Object) -join ';' | Should -Be (@($proved | Sort-Object) -join ';')
    }
    It 'promises a way back only where AutoFix has one' {
        # The window says it in Get-Return: no way back for rule 12, half of one for 14.
        $none = @(foreach ($r in (Get-WindowFixMap).Keys) {
            foreach ($f in (Get-WindowFixMap)[$r]) {
                $one = [regex]::Match($script:AutoFix, "(?s)@\{Id='$f'.*?(?=@\{Id='|\z)").Value
                $one | Should -Match "Touches=|NoUndo='"
                if ($one -match "NoUndo='") { "$r $f" }
            }
        })
        @($none | Sort-Object) -join ';' | Should -Be '12 SEC-006;14 SEC-003'
    }
    It 'sends rules 9, 10 and 15 to the command guide' {
        $c = @(Get-WindowCorrection -Data (New-Data @{}) -Verdicts (Get-Letters 9, 10, 15))
        $c.Count | Should -Be 3
        @($c | Where-Object { @($_.Fixes).Count -gt 0 }).Count | Should -Be 0
    }
    It 'does not promise AutoFix for rule 14 when the disk is not encrypted' {
        @(Get-WindowCorrection -Data (New-Data @{}) -Verdicts (Get-Letters 14))[0].Fixes.Count | Should -Be 2
        @(@(Get-WindowCorrection -Data (New-Data @{}) -Verdicts (Get-Letters 14, 31)) | Where-Object { @($_.Fixes).Count -gt 0 }).Count | Should -Be 0
    }
    It 'offers AutoFix for rule 21 only when SMBv1 is the one thing to switch off: <Legacy>' -ForEach @(
        @{ Legacy = 'NTLMv1=Off; TLS10=Off; TLS11=Off; LLMNR=On; NetBIOS=On'; Fixes = 1 }
        @{ Legacy = 'NTLMv1=On; TLS10=Off; TLS11=Off; LLMNR=On; NetBIOS=On'; Fixes = 0 }
        @{ Legacy = 'NTLMv1=Off; TLS10=On; TLS11=Off; LLMNR=Off; NetBIOS=Off'; Fixes = 0 }
    ) {
        $e = @{ Checks = @(@{ Category = 'Surface'; Check = 'SMBv1 Protocol'; Value = 'ENABLED'; Status = 'Fail' }, @{ Category = 'Surface'; Check = 'Legacy Protocols'; Value = $Legacy; Status = 'Warning' }) }
        $r = Get-R21 $e
        $r.FindingClass | Should -Be 'defect'
        @(@(Get-WindowCorrection -Data (New-Data @{ 21 = $r.Detail }) -Verdicts (Get-Letters 21))[0].Fixes).Count | Should -Be $Fixes
    }
}
