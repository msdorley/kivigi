#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - continuous validation
    The fleet report tells the truth about what the master history holds.

    v0.10.0 rendered, for any real fleet:
      - hardware, security and identity compliance at 0%, and "No engine score
        data available": the master never wrote per-engine scores to history,
        and a machine without a score counted as failing;
      - "Engine findings from last scan: 3": the history's Chains is a count,
        and the parser took the number for a list of findings;
      - with Pct = 0 (every engine failed) a score guessed from Checks or
        Duration ("87 checks" became 87%).

    The fleet report's functions are lifted out of the script by AST, so the
    tests run them without running the script.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $script:FleetSrc = Join-Path $script:RepoRoot 'SCRIPTS\Core\Invoke-FleetReport.ps1'

    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:FleetSrc, [ref]$tokens, [ref]$errors)
    $wanted = 'L', 'Get-GradeFromScore', 'Get-RiskFromScore', 'Get-ScoreFromGrade', 'ConvertTo-ScanRecord', 'Build-FleetStats'
    $defs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name }, $false)
    foreach ($d in $defs) { . ([scriptblock]::Create($d.Extent.Text)) }
    $script:FrLocaleReady = $false
    $NOW = Get-Date

    function New-Record([hashtable]$H) {
        $json = $H | ConvertTo-Json -Depth 5
        return (ConvertTo-ScanRecord ($json | ConvertFrom-Json) 'C:\x\PC1_20261201_090000.json')
    }
}

Describe 'ConvertTo-ScanRecord reads the master history' -Tag 'Fast' {
    It 'reads per-engine scores and maps NetRepair to NetworkRepair' {
        $r = New-Record @{ Hostname = 'PC1'; Timestamp = '2026-12-01 09:00:00'; Pct = 74; Grade = 'C+'; Risk = 'LOW'
                           Engines = @{ PCHealth = 90; SecurityScan = 62; NetRepair = 80 } }
        $r.Engines['PCHealth']      | Should -Be 90
        $r.Engines['SecurityScan']  | Should -Be 62
        $r.Engines['NetworkRepair'] | Should -Be 80
        $r.Engines.ContainsKey('NetRepair') | Should -BeFalse
    }
    It 'reads chain names as findings' {
        $r = New-Record @{ Hostname = 'PC1'; Pct = 74; Chains = 2; RiskChains = @('High: Compliance Failure', 'High: Stealth Persistence') }
        @($r.Chains).Count | Should -Be 2
        $r.Chains[0] | Should -Be 'High: Compliance Failure'
    }
    It 'never takes a chain count for a finding (older history files)' {
        $r = New-Record @{ Hostname = 'PC1'; Pct = 74; Chains = 3 }
        @($r.Chains).Count | Should -Be 0
    }
    It 'does not guess a score from Checks when Pct is 0' {
        $r = New-Record @{ Hostname = 'PC1'; Pct = 0; Checks = 87; Duration = 95; Indicators = 60 }
        $r.Score | Should -Be 0
        $r.Grade | Should -Be 'F'
    }
}

Describe 'Build-FleetStats rates engines over the machines that have them' -Tag 'Fast' {
    It 'reports n/a ($null), not 0%, when no machine has an engine score' {
        $m = [PSCustomObject]@{ ScanCount = 1; LatestScore = 85; Risk = 'LOW'; Trend = 'Stable'; LastSeen = (Get-Date); LatestEngines = @{} }
        $s = Build-FleetStats @($m)
        $s.SecCompliance | Should -BeNullOrEmpty
        $s.HwCompliance  | Should -BeNullOrEmpty
        $s.AadCompliance | Should -BeNullOrEmpty
        $s.ComplianceRate | Should -Be 100
    }
    It 'does not count a machine without SecurityScan as failing it' {
        $a = [PSCustomObject]@{ ScanCount = 1; LatestScore = 85; Risk = 'LOW'; Trend = 'Stable'; LastSeen = (Get-Date); LatestEngines = @{ SecurityScan = 90 } }
        $b = [PSCustomObject]@{ ScanCount = 1; LatestScore = 85; Risk = 'LOW'; Trend = 'Stable'; LastSeen = (Get-Date); LatestEngines = @{} }
        (Build-FleetStats @($a, $b)).SecCompliance | Should -Be 100
    }
}

Describe 'The master writes what the fleet report reads' -Tag 'Fast' {
    BeforeAll { $script:Master = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS\Core\Invoke-Kivigi.ps1') -Raw }
    It 'saves each engine score in the history entry' {
        $script:Master | Should -Match 'Engines=\$histEngines'
    }
    It 'saves chain names, not only their count' {
        $script:Master | Should -Match 'RiskChains=\$histChainNames'
    }
    It 'saves the master report path for the machine identity' {
        $script:Master | Should -Match 'MasterReportPath='
    }
}

Describe 'Incident report and dashboard on an empty stick' -Tag 'Fast' {
    BeforeAll {
        $script:Inc  = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS\Reporting\New-IncidentReport.ps1') -Raw
        $script:Dash = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS\Core\Invoke-Dashboard.ps1') -Raw
    }
    It 'shows an unknown risk in grey, not in the colour of a healthy machine' {
        $script:Inc | Should -Match "'MINIMAL'\{'#4caf50'\}default\{'#9e9e9e'\}"
    }
    It 'shows N/A instead of a 0% unified score when there is no master history' {
        # v0.10.1: the heading is translated; it still shows $unifiedLabel.
        $script:Inc | Should -Match "'Unified Health Score: \{label\}' @\{ label = \`$unifiedLabel \}"
    }
    It 'never prints a lone dot as the actions taken' {
        $script:Inc | Should -Match 'if \(\$actionParts\.Count -gt 0\)'
    }
    It 'treats a missing Snapshots folder as no snapshots, not a failed collector' {
        $script:Dash | Should -Match 'if \(-not \(Test-Path -LiteralPath \$snapshotDir\)\) \{ return @\(\) \}'
    }
    It 'drops the $null an empty collection comes back as' {
        $script:Dash | Should -Match '\$state\.AllSnapshots = @\(\$state\.AllSnapshots \| Where-Object \{ \$null -ne \$_ \}\)'
    }
}
