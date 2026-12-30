#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - continuous validation
    The collector writes French AND English, whatever the Windows language.

    Build-ANSSIData.ps1 runs a French pass and an English pass so that one
    report-data.json renders in either language. Until v0.10.1 neither
    switch ran (a path one level short, and -Lang/-LangDir, which
    Initialize-Locale does not have): every text came out in the language
    Windows detected. On a French Windows the English report was French; on
    an English Windows the French report was English, and the finding classes
    (read from the French text) changed with the OS language.

    The demo fleet renders from the shipped sample, which carries both
    languages, so no render test saw this. These tests run the real
    collector, out of process, on engine logs written here.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $script:Build    = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'

    $logs = Join-Path $TestDrive 'LOGS'
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $when = Get-Date
    foreach ($engine in 'SecurityScan', 'PCHealth', 'NetRepair') {
        $p = Join-Path $logs ("{0}_PC-L_{1}.json" -f $engine, $when.ToString('yyyyMMdd_HHmmss'))
        $o = [ordered]@{ Hostname = 'PC-L'; Timestamp = $when.ToString('yyyy-MM-dd HH:mm:ss'); Checks = @() }
        [System.IO.File]::WriteAllText($p, ($o | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    }
    $out = Join-Path $TestDrive 'out\report-data.json'
    # Out of process: the collector initialises the shared locale module.
    $script:Console = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:Build `
        -LogsDir $logs -ComputerName 'PC-L' -OutputFile $out -Technician 'Test' -NoFleetArchive 2>&1 | Out-String
    $script:Data  = Get-Content -LiteralPath $out -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:Rules = @{}
    foreach ($m in @($script:Data.ModuleDetails)) { foreach ($r in @($m.Rules)) { $script:Rules["$($r.Id)"] = $r } }
}

Describe 'Build-ANSSIData writes both languages' -Tag 'Slow' {
    It 'runs its English pass' {
        $script:Console | Should -Match 'English pass: 42 rules resolved'
    }
    It 'writes the French rule name in fr and the English one in en' {
        $script:Rules['R9'].Name.fr | Should -Match '^Attribuer les bons droits'
        $script:Rules['R9'].Name.en | Should -Match '^Assign correct rights'
    }
    It 'writes French and English status labels' {
        $script:Rules['R9'].StatusLabel.fr | Should -Be 'Partiel'
        $script:Rules['R9'].StatusLabel.en | Should -Be 'Partial'
    }
    It 'writes French and English evidence text' {
        $script:Rules['R9'].Meta.fr | Should -Match 'partages SMB'
        $script:Rules['R9'].Meta.en | Should -Match 'SMB share inventory'
    }
    It 'classes findings from the French text, whatever the OS language' {
        # No log was collected, so the shares were not read.
        $script:Rules['R9'].FindingClass | Should -Be 'blind'
    }
    It 'has no rule whose English name is its French name' {
        $same = @($script:Rules.Values | Where-Object { "$($_.Name.fr)" -eq "$($_.Name.en)" } | ForEach-Object { $_.Id })
        $same | Should -BeNullOrEmpty
    }
}
