# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - fleet drift engine (Phase 8.2a, after design 6.3-R2/R3/R5).
.DESCRIPTION
    Pure functions over stored scans: no registry, no WMI, no network, no
    clock. Every time it needs ("now", the window) is a parameter, so the
    same history always gives the same drift.

    THREE FRAMEWORKS, ONE VOCABULARY OF CHANGE

      anssi     the 42 measures, by FindingClass
                  ok(0) < partial(1) < gap(2) < defect(3)
      nis2      Article 21(2) points, by cross-reference posture
      iso27001  Annex A controls, by cross-reference posture
                  clear(0) < partial(1) < issue(2)

    'blind', 'hp' and 'notAssessed' have no rank: the scan could not say.
    A move between two ranked states is

      new        from the best state to a worse one   (a new finding)
      regressed  from a worse state to a worse one still
      improved   from a bad state to a less bad one
      resolved   from any worse state to the best one

    and a move into or out of an unranked state is a change of visibility,
    reported apart, never counted as drift: a probe that could not look is
    not a machine that got better or worse.

    SCORES ARE RATIOS WITH THEIR DENOMINATOR

      anssi     ok / ranked measures
      nis2/iso  clear / ranked controls

    A score is $null when nothing could be ranked, never 0: "we could not
    see" must not read as "everything failed". Like the 8.1 posture, a score
    describes technical posture, not compliance.
#>

Set-StrictMode -Version 1.0

$here = Split-Path -Parent $PSCommandPath
Import-Module (Join-Path (Join-Path (Split-Path -Parent $here) 'Compliance') 'Kivigi-CrossReference.psm1') -DisableNameChecking

$script:Frameworks = @('anssi', 'nis2', 'iso27001')
$script:Ranks = @{
    anssi    = @{ 'ok' = 0; 'partial' = 1; 'gap' = 2; 'defect' = 3 }
    nis2     = @{ 'clear' = 0; 'partial' = 1; 'issue' = 2 }
    iso27001 = @{ 'clear' = 0; 'partial' = 1; 'issue' = 2 }
}
$script:MachineStates = @('regressing', 'improving', 'stable', 'baseline', 'silent', 'paused', 'decommissioned')

function Get-FleetFrameworkIds { return $script:Frameworks }
function Get-FleetMachineStates { return $script:MachineStates }

function Import-FleetFrameworkSet {
    # The cross-reference module is imported into this module's scope only;
    # callers get the framework set through here rather than importing it a
    # second time.
    param([Parameter(Mandatory)][string]$ConfigDir)
    return (Import-FrameworkSet -ConfigDir $ConfigDir)
}
function Get-FleetStateRank {
    <#
    .SYNOPSIS
        Rank of a state within a framework; $null when it is unranked.
    #>
    param([Parameter(Mandatory)][string]$Framework, [AllowEmptyString()][string]$State)
    $r = $script:Ranks[$Framework]
    if ($null -eq $r) { throw "Unknown framework '$Framework'." }
    if ($State -and $r.ContainsKey($State)) { return [int]$r[$State] }
    return $null
}

function Get-RuleClass {
    # Older report-data and hand-made files carry Status but no FindingClass.
    # Fall back on what Status alone can say, and no more.
    param($Rule)
    $names = @($Rule.PSObject.Properties.Name)
    if ($names -contains 'FindingClass' -and "$($Rule.FindingClass)") { return "$($Rule.FindingClass)" }
    switch ("$($Rule.Status)") {
        'cv'    { return 'ok' }
        'pv'    { return 'partial' }
        'hp'    { return 'hp' }
        default { return '' }
    }
}

function Get-ScanSnapshot {
    <#
    .SYNOPSIS
        One scan reduced to a state per item per framework.
    .PARAMETER ReportData
        Parsed report-data.json.
    .PARAMETER Set
        Import-FrameworkSet output.
    .OUTPUTS
        @{ anssi = @{ R1 = 'ok'; ... }; nis2 = @{ ... }; iso27001 = @{ ... };
           Severity = @{ R1 = 0; ... } }
    #>
    param([Parameter(Mandatory)]$ReportData, [Parameter(Mandatory)][hashtable]$Set)
    $anssi = @{}
    $sev   = @{}
    foreach ($m in @($ReportData.ModuleDetails)) {
        foreach ($r in @($m.Rules)) {
            $id = "$($r.Id)"
            $anssi[$id] = Get-RuleClass $r
            $s = 0
            if (@($r.PSObject.Properties.Name) -contains 'Severity') { try { $s = [int]$r.Severity } catch { $s = 0 } }
            $sev[$id] = $s
        }
    }
    $snap = @{ anssi = $anssi; Severity = $sev }
    foreach ($fw in @('nis2', 'iso27001')) {
        $states = @{}
        if ($Set.Frameworks.ContainsKey($fw)) {
            $p = Get-FrameworkPosture -Verdicts $anssi -FrameworkId $fw -Set $Set
            foreach ($c in @($p.Controls)) { $states["$($c.Id)"] = "$($c.State)" }
        }
        $snap[$fw] = $states
    }
    return $snap
}

function Get-SnapshotScore {
    <#
    .SYNOPSIS
        Share of ranked items in the best state, with its denominator.
    #>
    param([Parameter(Mandatory)][hashtable]$Snapshot, [Parameter(Mandatory)][string]$Framework)
    $good = 0; $ranked = 0
    $items = $Snapshot[$Framework]
    if ($null -ne $items) {
        foreach ($k in $items.Keys) {
            $r = Get-FleetStateRank -Framework $Framework -State $items[$k]
            if ($null -eq $r) { continue }
            $ranked++
            if ($r -eq 0) { $good++ }
        }
    }
    $score = $null
    if ($ranked -gt 0) { $score = [double]$good / [double]$ranked }
    return [PSCustomObject]@{ Framework = $Framework; Score = $score; Good = $good; Ranked = $ranked }
}

function Get-ChangeKind {
    param([string]$Framework, [string]$From, [string]$To)
    $rf = Get-FleetStateRank -Framework $Framework -State $From
    $rt = Get-FleetStateRank -Framework $Framework -State $To
    if ($null -eq $rf -and $null -eq $rt) { return $null }
    if ($null -eq $rf) { return 'gainedVisibility' }
    if ($null -eq $rt) { return 'lostVisibility' }
    if ($rt -eq $rf)   { return $null }
    if ($rt -gt $rf) {
        if ($rf -eq 0) { return 'new' }
        return 'regressed'
    }
    if ($rt -eq 0) { return 'resolved' }
    return 'improved'
}

function Compare-MachineScans {
    <#
    .SYNOPSIS
        What changed between two snapshots of one machine (design 6.3-R3).
    .OUTPUTS
        PSCustomObject: Changes (one per changed item: Framework, Item, From,
        To, Kind, Severity), Summary (per framework: counts per kind),
        Worsened (bool: any new or regressed item in any framework).
    #>
    param([Parameter(Mandatory)][hashtable]$Prior, [Parameter(Mandatory)][hashtable]$Current)
    $changes = @()
    $summary = @{}
    foreach ($fw in $script:Frameworks) {
        $counts = [ordered]@{ new = 0; regressed = 0; improved = 0; resolved = 0; lostVisibility = 0; gainedVisibility = 0 }
        $p = $Prior[$fw];   if ($null -eq $p) { $p = @{} }
        $c = $Current[$fw]; if ($null -eq $c) { $c = @{} }
        $keys = @(@($p.Keys) + @($c.Keys) | Sort-Object -Unique)
        foreach ($k in $keys) {
            $from = ''; if ($p.ContainsKey($k)) { $from = "$($p[$k])" }
            $to   = ''; if ($c.ContainsKey($k)) { $to   = "$($c[$k])" }
            $kind = Get-ChangeKind -Framework $fw -From $from -To $to
            if ($null -eq $kind) { continue }
            $counts[$kind]++
            $sev = 0
            if ($fw -eq 'anssi') {
                $sv = $Current['Severity']
                if ($kind -in @('resolved', 'improved', 'lostVisibility')) { $sv = $Prior['Severity'] }
                if ($null -ne $sv -and $sv.ContainsKey($k)) { $sev = [int]$sv[$k] }
            } else {
                $worse = Get-FleetStateRank -Framework $fw -State $to
                if ($kind -in @('resolved', 'improved', 'lostVisibility')) { $worse = Get-FleetStateRank -Framework $fw -State $from }
                if ($null -ne $worse) { $sev = [int]$worse }
            }
            $changes += [PSCustomObject]@{ Framework = $fw; Item = $k; From = $from; To = $to; Kind = $kind; Severity = $sev }
        }
        $summary[$fw] = [PSCustomObject]$counts
    }
    $worsened = @($changes | Where-Object { $_.Kind -in @('new', 'regressed') }).Count -gt 0
    $bettered = @($changes | Where-Object { $_.Kind -in @('resolved', 'improved') }).Count -gt 0
    return [PSCustomObject]@{ Changes = $changes; Summary = $summary; Worsened = $worsened; Bettered = $bettered }
}

function Get-MachineDrift {
    <#
    .SYNOPSIS
        One machine over a window: its state, baseline and latest scan, and
        what changed between them.
    .PARAMETER Scans
        Oldest first. Each: ScanUtc, Snapshot.
    .DESCRIPTION
        Baseline is the last scan at or before WindowStart, so that "drift in
        the last 90 days" compares against where the machine stood 90 days
        ago. A machine first seen inside the window uses its first scan.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Scans = @(),
        [string]$Status = 'active',
        [Parameter(Mandatory)][datetime]$WindowStart,
        [Parameter(Mandatory)][datetime]$WindowEnd,
        [int]$SilentDays = 30
    )
    $scans = @($Scans | Where-Object { $_.ScanUtc -le $WindowEnd } | Sort-Object ScanUtc)
    $inWin = @($scans | Where-Object { $_.ScanUtc -ge $WindowStart })
    $before = @($scans | Where-Object { $_.ScanUtc -lt $WindowStart })

    $baseline = $null; $latest = $null
    if ($scans.Count -gt 0) { $latest = $scans[$scans.Count - 1] }
    if ($before.Count -gt 0) { $baseline = $before[$before.Count - 1] }
    elseif ($inWin.Count -gt 0) { $baseline = $inWin[0] }

    $compare = $null
    if ($null -ne $baseline -and $null -ne $latest -and -not [object]::ReferenceEquals($baseline, $latest)) {
        $compare = Compare-MachineScans -Prior $baseline.Snapshot -Current $latest.Snapshot
    }

    $state = 'stable'
    if ($Status -eq 'paused') { $state = 'paused' }
    elseif ($Status -eq 'decommissioned') { $state = 'decommissioned' }
    elseif ($null -eq $latest -or $inWin.Count -eq 0 -or ($WindowEnd - $latest.ScanUtc).TotalDays -gt $SilentDays) { $state = 'silent' }
    elseif ($null -eq $compare) { $state = 'baseline' }
    elseif ($compare.Worsened) { $state = 'regressing' }
    elseif ($compare.Bettered) { $state = 'improving' }

    $scores = @{}
    foreach ($fw in $script:Frameworks) {
        $b = $null; $l = $null
        if ($null -ne $baseline) { $b = Get-SnapshotScore -Snapshot $baseline.Snapshot -Framework $fw }
        if ($null -ne $latest)   { $l = Get-SnapshotScore -Snapshot $latest.Snapshot -Framework $fw }
        $scores[$fw] = [PSCustomObject]@{ Baseline = $b; Latest = $l }
    }

    return [PSCustomObject]@{
        State         = $state
        Status        = $Status
        Baseline      = $baseline
        Latest        = $latest
        ScansInWindow = $inWin.Count
        Compare       = $compare
        Scores        = $scores
    }
}

function Get-SeriesPoints {
    # Bucket ends walking back from WindowEnd every BucketDays, plus
    # WindowStart itself, oldest first.
    param([datetime]$WindowStart, [datetime]$WindowEnd, [int]$BucketDays)
    $pts = @()
    $t = $WindowEnd
    while ($t -gt $WindowStart) { $pts += $t; $t = $t.AddDays(-$BucketDays) }
    $pts += $WindowStart
    return @($pts | Sort-Object)
}

function New-FleetAggregation {
    <#
    .SYNOPSIS
        The fleet over a window (design 6.3-R2, R5).
    .PARAMETER Machines
        Each: Id, Label, Status, Scans (oldest first; ScanUtc, Snapshot).
    .OUTPUTS
        PSCustomObject: Window, Machines (Id, Label, Drift), StateCounts,
        Series (per framework: At, Score, Machines), Posture (per framework:
        Start, End, Delta, and the same over the machines scanned at both
        ends: SameStart, SameEnd, SameDelta, SameMachines), Items (per framework, per item: machines that
        worsened / bettered on it, and latest state per machine), Totals.
    .DESCRIPTION
        Paused and decommissioned machines are listed but take no part in
        any score, series or count of change: they are out of the fleet the
        operator is answering for. A silent machine keeps its last known
        drift in the per-machine list but is left out of the series once its
        last scan is older than SilentDays at that point.
    #>
    param(
        [AllowEmptyCollection()][object[]]$Machines = @(),
        [Parameter(Mandatory)][datetime]$WindowStart,
        [Parameter(Mandatory)][datetime]$WindowEnd,
        [int]$SilentDays = 30,
        [ValidateRange(1, 366)][int]$BucketDays = 7
    )
    if ($WindowEnd -lt $WindowStart) { throw 'WindowEnd is before WindowStart.' }

    $rows = @()
    foreach ($m in @($Machines)) {
        $status = 'active'; if ($m.Status) { $status = "$($m.Status)" }
        $d = Get-MachineDrift -Scans @($m.Scans) -Status $status -WindowStart $WindowStart -WindowEnd $WindowEnd -SilentDays $SilentDays
        $rows += [PSCustomObject]@{ Id = "$($m.Id)"; Label = "$($m.Label)"; Scans = @($m.Scans); Drift = $d }
    }

    $counts = [ordered]@{}
    foreach ($s in $script:MachineStates) { $counts[$s] = @($rows | Where-Object { $_.Drift.State -eq $s }).Count }
    $inScope = @($rows | Where-Object { $_.Drift.Status -eq 'active' })

    # --- series: mean machine score at each point -----------------------
    $points = Get-SeriesPoints -WindowStart $WindowStart -WindowEnd $WindowEnd -BucketDays $BucketDays
    $series = @{}
    foreach ($fw in $script:Frameworks) {
        $line = @()
        foreach ($t in $points) {
            $vals = @()
            foreach ($r in $inScope) {
                $at = @($r.Scans | Where-Object { $_.ScanUtc -le $t } | Sort-Object ScanUtc)
                if ($at.Count -eq 0) { continue }
                $last = $at[$at.Count - 1]
                if (($t - $last.ScanUtc).TotalDays -gt $SilentDays) { continue }
                $sc = Get-SnapshotScore -Snapshot $last.Snapshot -Framework $fw
                if ($null -ne $sc.Score) { $vals += [double]$sc.Score }
            }
            $avg = $null
            if ($vals.Count -gt 0) { $avg = ($vals | Measure-Object -Average).Average }
            $line += [PSCustomObject]@{ At = $t; Score = $avg; Machines = $vals.Count }
        }
        $series[$fw] = $line
    }

    $posture = @{}
    foreach ($fw in $script:Frameworks) {
        $withData = @($series[$fw] | Where-Object { $null -ne $_.Score })
        $start = $null; $end = $null; $delta = $null
        if ($withData.Count -gt 0) {
            $start = $withData[0].Score
            $end   = $withData[$withData.Count - 1].Score
            $delta = $end - $start
        }
        # The same machines at both ends: each one's baseline against its
        # latest scan. Delta above also moves when a weak machine falls silent
        # or a new one joins, and that is not progress.
        $same = @($inScope | Where-Object {
            $_.Drift.State -ne 'silent' -and $null -ne $_.Drift.Compare -and
            $null -ne $_.Drift.Scores[$fw].Baseline.Score -and $null -ne $_.Drift.Scores[$fw].Latest.Score })
        $sameStart = $null; $sameEnd = $null; $sameDelta = $null
        if ($same.Count -gt 0) {
            $sameStart = ($same | ForEach-Object { $_.Drift.Scores[$fw].Baseline.Score } | Measure-Object -Average).Average
            $sameEnd   = ($same | ForEach-Object { $_.Drift.Scores[$fw].Latest.Score } | Measure-Object -Average).Average
            $sameDelta = $sameEnd - $sameStart
        }
        $posture[$fw] = [PSCustomObject]@{
            Start = $start; End = $end; Delta = $delta
            SameStart = $sameStart; SameEnd = $sameEnd; SameDelta = $sameDelta; SameMachines = $same.Count
        }
    }

    # --- per item: who worsened, who bettered, latest state per machine ---
    $items = @{}
    foreach ($fw in $script:Frameworks) { $items[$fw] = @{} }
    $ensure = {
        param($fw, $id)
        if (-not $items[$fw].ContainsKey($id)) {
            $items[$fw][$id] = [PSCustomObject]@{
                Framework = $fw; Item = $id
                New = @(); Regressed = @(); Improved = @(); Resolved = @()
                MaxSeverity = 0; Latest = @{}
            }
        }
        return $items[$fw][$id]
    }
    foreach ($r in $inScope) {
        if ($null -ne $r.Drift.Latest) {
            foreach ($fw in $script:Frameworks) {
                $st = $r.Drift.Latest.Snapshot[$fw]
                if ($null -eq $st) { continue }
                foreach ($k in $st.Keys) { (& $ensure $fw $k).Latest[$r.Id] = "$($st[$k])" }
            }
        }
        if ($null -eq $r.Drift.Compare) { continue }
        foreach ($ch in @($r.Drift.Compare.Changes)) {
            $it = & $ensure $ch.Framework $ch.Item
            switch ($ch.Kind) {
                'new'       { $it.New       += $r.Id }
                'regressed' { $it.Regressed += $r.Id }
                'improved'  { $it.Improved  += $r.Id }
                'resolved'  { $it.Resolved  += $r.Id }
            }
            if ($ch.Kind -in @('new', 'regressed') -and $ch.Severity -gt $it.MaxSeverity) { $it.MaxSeverity = $ch.Severity }
        }
    }

    $totals = @{}
    foreach ($fw in $script:Frameworks) {
        $t = [ordered]@{ new = 0; regressed = 0; improved = 0; resolved = 0 }
        foreach ($it in $items[$fw].Values) {
            $t.new += $it.New.Count; $t.regressed += $it.Regressed.Count
            $t.improved += $it.Improved.Count; $t.resolved += $it.Resolved.Count
        }
        $totals[$fw] = [PSCustomObject]$t
    }

    return [PSCustomObject]@{
        WindowStart = $WindowStart
        WindowEnd   = $WindowEnd
        SilentDays  = $SilentDays
        BucketDays  = $BucketDays
        Machines    = $rows
        StateCounts = [PSCustomObject]$counts
        InScope     = $inScope.Count
        Series      = $series
        Posture     = $posture
        Items       = $items
        Totals      = $totals
    }
}

function Get-FleetWorsenedItems {
    <#
    .SYNOPSIS
        Items that worsened on at least MinMachines machines, most machines
        first, then most severe, then by id.
    #>
    param(
        [Parameter(Mandatory)]$Aggregation,
        [Parameter(Mandatory)][string]$Framework,
        [int]$MinMachines = 1
    )
    $list = @($Aggregation.Items[$Framework].Values | Where-Object { ($_.New.Count + $_.Regressed.Count) -ge $MinMachines })
    return @($list | Sort-Object @{ Expression = { $_.New.Count + $_.Regressed.Count }; Descending = $true },
                                @{ Expression = { $_.MaxSeverity }; Descending = $true },
                                @{ Expression = { [regex]::Replace("$($_.Item)", '\d+', { param($m) $m.Value.PadLeft(4, '0') }) }; Descending = $false })
}

Export-ModuleMember -Function Get-FleetFrameworkIds, Get-FleetMachineStates, Import-FleetFrameworkSet, Get-FleetStateRank,
    Get-ScanSnapshot, Get-SnapshotScore, Compare-MachineScans, Get-MachineDrift,
    New-FleetAggregation, Get-FleetWorsenedItems
