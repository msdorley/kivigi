#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - Phase 8.2a
    Unit tests for SCRIPTS\Fleet\Kivigi-FleetDrift.psm1

    Small hand-built snapshots make each rule of the engine visible: what is
    a new finding and what is a regression, that a probe going blind is not
    drift, which scan is the baseline, and how each machine state is chosen.

    The last block runs the engine over the synthetic demo fleet (10 machines
    x 4 scans), whose drift stories are scripted, and checks that every story
    comes out as written (design 6.3-SC-1, SC-2).
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetDrift.psm1') -Force -DisableNameChecking

    function New-Snap {
        # anssi: hashtable rule -> class; controls optional.
        param([hashtable]$Anssi = @{}, [hashtable]$Nis2 = @{}, [hashtable]$Iso = @{}, [hashtable]$Severity = @{})
        return @{ anssi = $Anssi; nis2 = $Nis2; iso27001 = $Iso; Severity = $Severity }
    }

    function New-Scan {
        param([datetime]$At, [hashtable]$Snapshot)
        return [PSCustomObject]@{ ScanUtc = $At; Snapshot = $Snapshot }
    }

    function Get-Kind {
        param([string]$Framework, [string]$From, [string]$To)
        $p = @{}; $c = @{}
        if ($From) { $p['X'] = $From }
        if ($To)   { $c['X'] = $To }
        $a = New-Snap; $b = New-Snap
        $a[$Framework] = $p; $b[$Framework] = $c
        $r = Compare-MachineScans -Prior $a -Current $b
        $ch = @($r.Changes)
        if ($ch.Count -eq 0) { return $null }
        return $ch[0].Kind
    }

    $script:T0 = [datetime]'2026-06-01T00:00:00'
}

AfterAll { Remove-Module 'Kivigi-FleetDrift' -Force -ErrorAction SilentlyContinue }

Describe 'Kinds of change' -Tag 'Fast' {

    It 'a clean measure that breaks is a new finding' {
        Get-Kind 'anssi' 'ok' 'defect' | Should -Be 'new'
        Get-Kind 'anssi' 'ok' 'partial' | Should -Be 'new'
        Get-Kind 'nis2' 'clear' 'issue' | Should -Be 'new'
    }

    It 'a finding that gets worse is a regression' {
        Get-Kind 'anssi' 'partial' 'defect' | Should -Be 'regressed'
        Get-Kind 'iso27001' 'partial' 'issue' | Should -Be 'regressed'
    }

    It 'a finding that eases but stays is an improvement, one that clears is resolved' {
        Get-Kind 'anssi' 'defect' 'partial' | Should -Be 'improved'
        Get-Kind 'anssi' 'gap' 'ok' | Should -Be 'resolved'
        Get-Kind 'nis2' 'issue' 'clear' | Should -Be 'resolved'
    }

    It 'a probe going blind or seeing again is visibility, not drift' {
        Get-Kind 'anssi' 'ok' 'blind' | Should -Be 'lostVisibility'
        Get-Kind 'anssi' 'blind' 'defect' | Should -Be 'gainedVisibility'
        Get-Kind 'nis2' 'clear' 'notAssessed' | Should -Be 'lostVisibility'
    }

    It 'no change, or a move between two unranked states, is nothing' {
        Get-Kind 'anssi' 'defect' 'defect' | Should -BeNullOrEmpty
        Get-Kind 'anssi' 'hp' 'blind' | Should -BeNullOrEmpty
    }

    It 'only new and regressed items make a machine worse' {
        $a = New-Snap -Anssi @{ R1 = 'ok'; R2 = 'blind' }
        $b = New-Snap -Anssi @{ R1 = 'ok'; R2 = 'defect' }
        (Compare-MachineScans -Prior $a -Current $b).Worsened | Should -BeFalse
    }

    It 'a new finding carries the severity the current scan gives it' {
        $a = New-Snap -Anssi @{ R5 = 'ok' } -Severity @{ R5 = 0 }
        $b = New-Snap -Anssi @{ R5 = 'defect' } -Severity @{ R5 = 3 }
        @((Compare-MachineScans -Prior $a -Current $b).Changes)[0].Severity | Should -Be 3
    }
}

Describe 'Scores' -Tag 'Fast' {

    It 'is the share of ranked items in the best state' {
        $s = Get-SnapshotScore -Snapshot (New-Snap -Anssi @{ R1 = 'ok'; R2 = 'ok'; R3 = 'defect'; R4 = 'partial' }) -Framework 'anssi'
        $s.Score  | Should -Be 0.5
        $s.Ranked | Should -Be 4
    }

    It 'leaves unranked items out of the denominator' {
        $s = Get-SnapshotScore -Snapshot (New-Snap -Anssi @{ R1 = 'ok'; R2 = 'hp'; R3 = 'blind' }) -Framework 'anssi'
        $s.Score  | Should -Be 1
        $s.Ranked | Should -Be 1
    }

    It 'is null, not zero, when nothing could be ranked' {
        $s = Get-SnapshotScore -Snapshot (New-Snap -Nis2 @{ A = 'notAssessed' }) -Framework 'nis2'
        $s.Score | Should -BeNullOrEmpty
    }
}

Describe 'Snapshot of a scan' -Tag 'Fast' {

    BeforeAll {
        $script:Set = Import-FleetFrameworkSet -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        $script:SampleData = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\report-data.sample.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    }

    It 'holds all 42 measures and a state for every NIS2 and ISO control' {
        $s = Get-ScanSnapshot -ReportData $script:SampleData -Set $script:Set
        $s.anssi.Count | Should -Be 42
        $s.nis2.Count | Should -Be @($script:Set.Frameworks['nis2'].controls).Count
        $s.iso27001.Count | Should -Be @($script:Set.Frameworks['iso27001'].controls).Count
    }

    It 'falls back on Status when a rule has no FindingClass' {
        $d = $script:SampleData | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        foreach ($m in $d.ModuleDetails) { foreach ($r in $m.Rules) { $r.PSObject.Properties.Remove('FindingClass') } }
        $s = Get-ScanSnapshot -ReportData $d -Set $script:Set
        @($s.anssi.Values | Sort-Object -Unique) | Should -Not -Contain ''
        @($s.anssi.Values | Where-Object { $_ -notin @('ok', 'partial', 'hp') }).Count | Should -Be 0
    }
}

Describe 'Machine state over a window' -Tag 'Fast' {

    BeforeAll {
        $script:Ok  = New-Snap -Anssi @{ R1 = 'ok'; R2 = 'partial' }
        $script:Bad = New-Snap -Anssi @{ R1 = 'defect'; R2 = 'partial' }
        $script:Fix = New-Snap -Anssi @{ R1 = 'ok'; R2 = 'ok' }
        $script:WS = $script:T0
        $script:WE = $script:T0.AddDays(60)
    }

    It 'a single scan is a baseline, not stable' {
        $d = Get-MachineDrift -Scans @(New-Scan $script:T0.AddDays(50) $script:Ok) -WindowStart $script:WS -WindowEnd $script:WE
        $d.State | Should -Be 'baseline'
    }

    It 'a new finding makes the machine regressing, even if something else improved' {
        $mixed = New-Snap -Anssi @{ R1 = 'defect'; R2 = 'ok' }
        $d = Get-MachineDrift -Scans @((New-Scan $script:T0.AddDays(10) $script:Ok), (New-Scan $script:T0.AddDays(50) $mixed)) -WindowStart $script:WS -WindowEnd $script:WE
        $d.State | Should -Be 'regressing'
    }

    It 'only fixes make it improving; no change makes it stable' {
        $i = Get-MachineDrift -Scans @((New-Scan $script:T0.AddDays(10) $script:Ok), (New-Scan $script:T0.AddDays(50) $script:Fix)) -WindowStart $script:WS -WindowEnd $script:WE
        $s = Get-MachineDrift -Scans @((New-Scan $script:T0.AddDays(10) $script:Ok), (New-Scan $script:T0.AddDays(50) $script:Ok)) -WindowStart $script:WS -WindowEnd $script:WE
        $i.State | Should -Be 'improving'
        $s.State | Should -Be 'stable'
    }

    It 'the baseline is the last scan before the window, not the first inside it' {
        $scans = @(
            (New-Scan $script:T0.AddDays(-5) $script:Ok),
            (New-Scan $script:T0.AddDays(5)  $script:Bad),
            (New-Scan $script:T0.AddDays(50) $script:Bad)
        )
        $d = Get-MachineDrift -Scans $scans -WindowStart $script:WS -WindowEnd $script:WE
        $d.Baseline.ScanUtc | Should -Be $script:T0.AddDays(-5)
        $d.State | Should -Be 'regressing'
    }

    It 'a machine whose last scan is older than the silence threshold is silent' {
        $d = Get-MachineDrift -Scans @(New-Scan $script:T0.AddDays(5) $script:Ok) -WindowStart $script:WS -WindowEnd $script:WE -SilentDays 30
        $d.State | Should -Be 'silent'
    }

    It 'the operator''s status wins over anything the scans say' {
        $scans = @((New-Scan $script:T0.AddDays(10) $script:Ok), (New-Scan $script:T0.AddDays(50) $script:Bad))
        (Get-MachineDrift -Scans $scans -Status 'paused' -WindowStart $script:WS -WindowEnd $script:WE).State | Should -Be 'paused'
        (Get-MachineDrift -Scans $scans -Status 'decommissioned' -WindowStart $script:WS -WindowEnd $script:WE).State | Should -Be 'decommissioned'
    }

    It 'scans after the window end are ignored' {
        $scans = @((New-Scan $script:T0.AddDays(10) $script:Ok), (New-Scan $script:T0.AddDays(90) $script:Bad))
        $d = Get-MachineDrift -Scans $scans -WindowStart $script:WS -WindowEnd $script:WE -SilentDays 60
        $d.State | Should -Be 'baseline'
    }
}

Describe 'Fleet aggregation' -Tag 'Fast' {

    It 'an empty fleet gives an empty, valid aggregation (6.3-R10)' {
        $a = New-FleetAggregation -Machines @() -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(30)
        $a.InScope | Should -Be 0
        $a.Posture['anssi'].End | Should -BeNullOrEmpty
        @($a.Series['anssi']).Count | Should -BeGreaterThan 0
    }

    It 'paused and decommissioned machines take no part in scores or counts of change' {
        $ok  = New-Snap -Anssi @{ R1 = 'ok' }
        $bad = New-Snap -Anssi @{ R1 = 'defect' }
        $m = @(
            [PSCustomObject]@{ Id = 'a'; Label = 'A'; Status = 'active'; Scans = @((New-Scan $script:T0.AddDays(1) $ok), (New-Scan $script:T0.AddDays(20) $ok)) },
            [PSCustomObject]@{ Id = 'b'; Label = 'B'; Status = 'paused'; Scans = @((New-Scan $script:T0.AddDays(1) $ok), (New-Scan $script:T0.AddDays(20) $bad)) }
        )
        $a = New-FleetAggregation -Machines $m -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28)
        $a.InScope | Should -Be 1
        $a.StateCounts.paused | Should -Be 1
        $a.Totals['anssi'].new | Should -Be 0
        $a.Posture['anssi'].End | Should -Be 1
    }

    It 'ranks worsened items by machines, then severity' {
        $ok = New-Snap -Anssi @{ R1 = 'ok'; R2 = 'ok' } -Severity @{ R1 = 0; R2 = 0 }
        $b1 = New-Snap -Anssi @{ R1 = 'partial'; R2 = 'defect' } -Severity @{ R1 = 1; R2 = 3 }
        $b2 = New-Snap -Anssi @{ R1 = 'partial'; R2 = 'ok' } -Severity @{ R1 = 1; R2 = 0 }
        $m = @(
            [PSCustomObject]@{ Id = 'a'; Label = 'A'; Status = 'active'; Scans = @((New-Scan $script:T0.AddDays(1) $ok), (New-Scan $script:T0.AddDays(20) $b1)) },
            [PSCustomObject]@{ Id = 'b'; Label = 'B'; Status = 'active'; Scans = @((New-Scan $script:T0.AddDays(1) $ok), (New-Scan $script:T0.AddDays(20) $b2)) }
        )
        $a = New-FleetAggregation -Machines $m -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28)
        $w = @(Get-FleetWorsenedItems -Aggregation $a -Framework 'anssi')
        $w[0].Item | Should -Be 'R1'
        $w[1].Item | Should -Be 'R2'
        $w[1].MaxSeverity | Should -Be 3
    }
}

Describe 'Demo fleet, 10 machines x 4 scans (6.3-SC-1, SC-2)' -Tag 'Slow' {

    BeforeAll {
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetStore.psm1') -Force -DisableNameChecking
        $script:FWork = Join-Path ([System.IO.Path]::GetTempPath()) ('fofleetfx-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $gen = Join-Path $script:FWork 'gen'
        $root = Join-Path $script:FWork 'store'
        New-Item -ItemType Directory -Path $gen -Force | Out-Null
        & (Join-Path $script:RepoRoot 'TOOLS\New-DemoFleet.ps1') -Count 10 -History 4 -OutputDir $gen *>&1 | Out-Null
        foreach ($f in @(Get-ChildItem -LiteralPath $gen -Filter '*.json')) { $null = Add-FleetScan -Root $root -Path $f.FullName }

        $set = Import-FleetFrameworkSet -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        $machines = @()
        foreach ($m in @((Get-FleetManifest -Root $root).machines)) {
            $scans = @()
            foreach ($s in @(Get-FleetScans -Root $root -MachineId $m.id)) {
                $scans += [PSCustomObject]@{ ScanUtc = $s.ScanUtc; Snapshot = (Get-ScanSnapshot -ReportData $s.Data -Set $set) }
            }
            $machines += [PSCustomObject]@{ Id = $m.id; Label = $m.hostname; Status = $m.status; Scans = $scans }
        }
        # The demo fleet starts 2026-06-01 and scans every 14 days, four
        # times: the last scans land on 13-14 July.
        $script:Agg = New-FleetAggregation -Machines $machines -WindowStart ([datetime]'2026-05-25') -WindowEnd ([datetime]'2026-07-20') -SilentDays 30
        function Get-Row { param([string]$Label) return ($script:Agg.Machines | Where-Object { $_.Label -eq $Label }) }
    }

    AfterAll {
        Remove-Module 'Kivigi-FleetStore' -Force -ErrorAction SilentlyContinue
        if ($script:FWork -and (Test-Path -LiteralPath $script:FWork)) { Remove-Item -LiteralPath $script:FWork -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'files 10 machines' {
        @($script:Agg.Machines).Count | Should -Be 10
    }

    It 'tells every scripted story' {
        foreach ($h in @('DEMO-HEALTHY-001', 'DEMO-HEALTHY-007')) { (Get-Row $h).Drift.State | Should -Be 'stable' -Because $h }
        foreach ($h in @('DEMO-NOTPM-002', 'DEMO-NOTPM-008', 'DEMO-FRESH-006')) { (Get-Row $h).Drift.State | Should -Be 'improving' -Because $h }
        foreach ($h in @('DEMO-REGRESSED-003', 'DEMO-REGRESSED-009', 'DEMO-LAPTOP-005')) { (Get-Row $h).Drift.State | Should -Be 'regressing' -Because $h }
        foreach ($h in @('DEMO-VM-004', 'DEMO-VM-010')) { (Get-Row $h).Drift.State | Should -Be 'silent' -Because $h }
    }

    It 'counts every break and every fix the stories script' {
        # regressing: 2 breaks x 3 later scans; mixed: 1 break and 1 fix x 3;
        # improving: 1 fix x 3; hardening: 3 fixes x 3, but this machine has
        # only six rules that a scan can still find verified. A rule that was
        # to complete (R17) and falls in defect counts as regressed, not new.
        $c = (Get-Row 'DEMO-REGRESSED-003').Drift.Compare.Summary['anssi']
        ($c.new + $c.regressed) | Should -Be 6
        $c.resolved | Should -Be 0
        $l = (Get-Row 'DEMO-LAPTOP-005').Drift.Compare.Summary['anssi']
        ($l.new + $l.regressed) | Should -Be 3
        $l.resolved | Should -Be 3
        (Get-Row 'DEMO-NOTPM-002').Drift.Compare.Summary['anssi'].resolved | Should -Be 3
        (Get-Row 'DEMO-FRESH-006').Drift.Compare.Summary['anssi'].resolved | Should -Be 6
    }

    It 'every state count adds up to the fleet' {
        $sum = 0
        foreach ($p in $script:Agg.StateCounts.PSObject.Properties) { $sum += [int]$p.Value }
        $sum | Should -Be 10
    }

    It 'drift reaches NIS2 and ISO 27001 controls, not only ANSSI measures' {
        ($script:Agg.Totals['nis2'].new + $script:Agg.Totals['nis2'].regressed) | Should -BeGreaterThan 0
        ($script:Agg.Totals['iso27001'].new + $script:Agg.Totals['iso27001'].regressed) | Should -BeGreaterThan 0
    }
}
