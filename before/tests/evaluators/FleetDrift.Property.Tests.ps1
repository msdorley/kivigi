#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - Phase 8.2a (design 6.3-D15, 6.3-SC-3)
    Property tests for the fleet drift engine.

    Hand-picked cases show the rules; these show the arithmetic holds for any
    input. Each property runs 150 random cases from a fixed seed, so a failure
    replays exactly: the seed and the case number are in the message.

      P1  a scan compared with itself shows no change
      P2  comparing back undoes comparing forward, kind for kind
      P3  a score is null or within [0, 1], and Good never exceeds Ranked
      P4  machine states add up to the fleet; series and posture stay in
          [0, 1]; no series point counts more machines than are in scope
#>

BeforeAll {
    $repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    Import-Module (Join-Path $repoRoot 'SCRIPTS\Fleet\Kivigi-FleetDrift.psm1') -Force -DisableNameChecking

    $script:Iterations = 150
    $script:AnssiStates = @('ok', 'partial', 'gap', 'defect', 'blind', 'hp')
    $script:CtrlStates  = @('clear', 'partial', 'issue', 'notAssessed')

    function New-RandomSnap {
        param([System.Random]$Rng)
        $a = @{}; $sev = @{}; $n = @{}; $i = @{}
        for ($r = 1; $r -le 42; $r++) {
            $st = $script:AnssiStates[$Rng.Next(0, $script:AnssiStates.Count)]
            $a["R$r"] = $st
            $sev["R$r"] = switch ($st) { 'defect' { 3 } 'blind' { 3 } 'gap' { 2 } 'partial' { 1 } default { 0 } }
        }
        foreach ($c in @('a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j')) { $n["Art21-2-$c"] = $script:CtrlStates[$Rng.Next(0, 4)] }
        for ($c = 1; $c -le 20; $c++) { $i["A.8.$c"] = $script:CtrlStates[$Rng.Next(0, 4)] }
        return @{ anssi = $a; nis2 = $n; iso27001 = $i; Severity = $sev }
    }

    $script:Opposite = @{
        new = 'resolved'; resolved = 'new'; regressed = 'improved'; improved = 'regressed'
        lostVisibility = 'gainedVisibility'; gainedVisibility = 'lostVisibility'
    }
}

AfterAll { Remove-Module 'Kivigi-FleetDrift' -Force -ErrorAction SilentlyContinue }

Describe 'Fleet drift properties' -Tag 'Slow' {

    It 'P1 a scan compared with itself shows no change' {
        $seed = 8201
        $rng = New-Object System.Random($seed)
        for ($k = 0; $k -lt $script:Iterations; $k++) {
            $s = New-RandomSnap $rng
            $r = Compare-MachineScans -Prior $s -Current $s
            @($r.Changes).Count | Should -Be 0 -Because "seed $seed case $k"
            $r.Worsened | Should -BeFalse
        }
    }

    It 'P2 comparing back undoes comparing forward, kind for kind' {
        $seed = 8202
        $rng = New-Object System.Random($seed)
        for ($k = 0; $k -lt $script:Iterations; $k++) {
            $a = New-RandomSnap $rng
            $b = New-RandomSnap $rng
            $fwd = Compare-MachineScans -Prior $a -Current $b
            $bwd = Compare-MachineScans -Prior $b -Current $a
            @($fwd.Changes).Count | Should -Be @($bwd.Changes).Count -Because "seed $seed case $k"
            foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
                foreach ($kind in $script:Opposite.Keys) {
                    $fwd.Summary[$fw].$kind | Should -Be ($bwd.Summary[$fw].($script:Opposite[$kind])) -Because "seed $seed case $k $fw $kind"
                }
            }
            $fwd.Worsened | Should -Be $bwd.Bettered -Because "seed $seed case $k"
        }
    }

    It 'P3 a score is null or within [0, 1], and Good never exceeds Ranked' {
        $seed = 8203
        $rng = New-Object System.Random($seed)
        for ($k = 0; $k -lt $script:Iterations; $k++) {
            $s = New-RandomSnap $rng
            foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
                $sc = Get-SnapshotScore -Snapshot $s -Framework $fw
                $sc.Good | Should -BeLessOrEqual $sc.Ranked -Because "seed $seed case $k $fw"
                if ($sc.Ranked -eq 0) { $sc.Score | Should -BeNullOrEmpty }
                else {
                    $sc.Score | Should -BeGreaterOrEqual 0
                    $sc.Score | Should -BeLessOrEqual 1
                }
            }
        }
    }

    It 'P4 states add up to the fleet and every aggregate stays in range' {
        $seed = 8204
        $rng = New-Object System.Random($seed)
        $t0 = [datetime]'2026-01-01T00:00:00'
        $statuses = @('active', 'active', 'active', 'paused', 'decommissioned')
        for ($k = 0; $k -lt $script:Iterations; $k++) {
            $machines = @()
            $count = $rng.Next(0, 6)
            for ($m = 0; $m -lt $count; $m++) {
                $scans = @()
                $nScans = $rng.Next(0, 4)
                for ($s = 0; $s -lt $nScans; $s++) {
                    $scans += [PSCustomObject]@{ ScanUtc = $t0.AddDays($rng.Next(0, 120)); Snapshot = (New-RandomSnap $rng) }
                }
                $machines += [PSCustomObject]@{
                    Id = "m$m"; Label = "M$m"; Status = $statuses[$rng.Next(0, $statuses.Count)]
                    Scans = @($scans | Sort-Object ScanUtc)
                }
            }
            $ws = $t0.AddDays($rng.Next(0, 60))
            $we = $ws.AddDays($rng.Next(1, 90))
            $agg = New-FleetAggregation -Machines $machines -WindowStart $ws -WindowEnd $we -SilentDays ($rng.Next(1, 60))

            $sum = 0
            foreach ($p in $agg.StateCounts.PSObject.Properties) { $sum += [int]$p.Value }
            $sum | Should -Be $count -Because "seed $seed case $k"
            foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
                foreach ($pt in @($agg.Series[$fw])) {
                    $pt.Machines | Should -BeLessOrEqual $agg.InScope -Because "seed $seed case $k $fw"
                    if ($null -ne $pt.Score) {
                        $pt.Score | Should -BeGreaterOrEqual 0
                        $pt.Score | Should -BeLessOrEqual 1
                    }
                }
                $po = $agg.Posture[$fw]
                if ($null -ne $po.Delta) {
                    $po.Delta | Should -BeGreaterOrEqual -1
                    $po.Delta | Should -BeLessOrEqual 1
                }
            }
        }
    }
}
