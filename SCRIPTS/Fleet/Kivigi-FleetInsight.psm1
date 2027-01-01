# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - what a fleet history lets one conclude.
.DESCRIPTION
    Reads an aggregation (Kivigi-FleetDrift) and answers two questions from
    the scans alone: no network, no model, and the same answer every time.

      Get-FleetOutlook   what the score is made of, and what it would become
                         if the defects were found verified at the next scan
      Get-FleetSignal    what moved together, what keeps slipping, what came
                         back, what is shared, what was never read

    FACT AND HYPOTHESIS STAY APART

    That two workstations lost the same rule between the same dates is a
    fact. That one cause explains both is a hypothesis, and the signal says
    so (Hypothesis). Dates come from scans, so a change is only known to lie
    between two of them.

    Everything here speaks in machine ids; the caller gives them names.
#>

Set-StrictMode -Version 1.0

$here = Split-Path -Parent $PSCommandPath
Import-Module (Join-Path $here 'Kivigi-FleetDrift.psm1') -DisableNameChecking
Import-Module (Join-Path (Join-Path (Split-Path -Parent $here) 'Compliance') 'Kivigi-CrossReference.psm1') -DisableNameChecking

function Get-CurrentRows {
    # The machines whose state today is known: active, scanned recently.
    param($Aggregation)
    return @($Aggregation.Machines | Where-Object { $_.Drift.Status -eq 'active' -and $_.Drift.State -ne 'silent' -and $null -ne $_.Drift.Latest })
}

function Get-StateShare {
    # One snapshot, one framework: shares found good, in defect, and the rest.
    param([hashtable]$States, [string]$Framework)
    $good = 0; $bad = 0; $ranked = 0
    foreach ($k in $States.Keys) {
        $r = Get-FleetStateRank -Framework $Framework -State "$($States[$k])"
        if ($null -eq $r) { continue }
        $ranked++
        if ($r -eq 0) { $good++ }
        elseif ("$($States[$k])" -in @('defect', 'issue')) { $bad++ }
    }
    return @{ Good = $good; Bad = $bad; Ranked = $ranked }
}

# The rules the collector reports as verified once their defect is corrected.
# For the others (R9, R11, R12, R15, R17, R21) the defect goes, but one scan
# cannot show the whole rule, so it stays to complete and the score does not
# move. Tests hold this list against Build-ANSSIData.ps1.
$script:Verifiable = @('R8', 'R10', 'R14', 'R20', 'R29', 'R31', 'R34', 'R35', 'R36')

function Get-FleetVerifiableRule { return @($script:Verifiable) }

function Get-FleetOutlook {
    <#
    .SYNOPSIS
        What the fleet score is made of, and where the corrections lead.
    .DESCRIPTION
        After is an estimate: every ANSSI rule in defect counted as the next
        scan can show it once corrected, verified or left to complete, and
        everything else as it is. NIS2 and ISO follow through the same
        cross-reference as their scores, so they need -Set.
    .OUTPUTS
        Machines: Id, Good, Ranked, Defects (rule ids), Verifiable (those of
        them that bring points once corrected) for each current one, and
        Controls: for NIS2 and ISO, Good, Ranked and Waiting, the rules to
        correct together for one more control to be clear.
        Frameworks: per framework Good, Todo, Bad (shares, averaged like the
        score), After ($null when it cannot be worked out) and Highest, the
        most one scan of these workstations could show.
    #>
    param([Parameter(Mandatory)]$Aggregation, [hashtable]$Set)
    $rows = @(Get-CurrentRows $Aggregation)
    $machines = @(); $controls = @{}
    foreach ($r in $rows) {
        $controls[$r.Id] = @{}
        $st = $r.Drift.Latest.Snapshot['anssi']
        $sh = Get-StateShare -States $st -Framework 'anssi'
        $bad = @($st.Keys | Where-Object { $st[$_] -eq 'defect' } | Sort-Object)
        $machines += [PSCustomObject]@{ Id = $r.Id; Good = $sh.Good; Ranked = $sh.Ranked; Defects = $bad; Verifiable = @($bad | Where-Object { $script:Verifiable -contains $_ }); Controls = $controls[$r.Id] }
    }
    $out = @{}
    foreach ($fw in @(Get-FleetFrameworkIds)) {
        $g = @(); $b = @(); $a = @(); $t = @()
        foreach ($r in $rows) {
            $snap = $r.Drift.Latest.Snapshot
            $sh = Get-StateShare -States $snap[$fw] -Framework $fw
            if ($sh.Ranked -eq 0) { continue }
            $g += [double]$sh.Good / $sh.Ranked; $b += [double]$sh.Bad / $sh.Ranked
            $best = Get-HighestVerdicts -Verdicts $snap['anssi']
            if ($fw -eq 'anssi') { $t += [double](Get-StateShare -States $best -Framework 'anssi').Good / $sh.Ranked; $st = $snap['anssi']; $a += [double]($sh.Good + @($st.Keys | Where-Object { $st[$_] -eq 'defect' -and $script:Verifiable -contains $_ }).Count) / $sh.Ranked; continue }
            if ($null -eq $Set -or -not $Set.Frameworks.ContainsKey($fw)) { continue }
            $t += [double]@((Get-FrameworkPosture -Verdicts $best -FrameworkId $fw -Set $Set).Controls | Where-Object { "$($_.State)" -eq 'clear' }).Count / $sh.Ranked
            # A control in defect becomes clear once all its defects are
            # corrected, unless one of its rules is, or stays, incomplete.
            $v = $snap['anssi']; $wait = @()
            foreach ($c in @((Get-FrameworkPosture -Verdicts $v -FrameworkId $fw -Set $Set).Controls)) {
                if ("$($c.State)" -ne 'issue') { continue }
                $j = @($c.JudgedRules)
                if (@($j | Where-Object { $v[$_] -in @('gap', 'partial') }).Count -gt 0) { continue }
                $bad = @($j | Where-Object { $v[$_] -eq 'defect' })
                if (@($bad | Where-Object { $script:Verifiable -notcontains $_ }).Count -gt 0) { continue }
                $wait += ($bad -join ' ')
            }
            $controls[$r.Id][$fw] = [PSCustomObject]@{ Good = $sh.Good; Ranked = $sh.Ranked; Waiting = $wait }
            $a += [double]($sh.Good + $wait.Count) / $sh.Ranked
        }
        $good = $null; $bad = $null; $todo = $null; $after = $null; $top = $null
        if ($g.Count -gt 0) {
            $good = ($g | Measure-Object -Average).Average; $bad = ($b | Measure-Object -Average).Average
            $todo = [math]::Max(0.0, 1.0 - $good - $bad)
        }
        if ($a.Count -gt 0) { $after = ($a | Measure-Object -Average).Average }
        if ($t.Count -gt 0) { $top = ($t | Measure-Object -Average).Average }
        $out[$fw] = [PSCustomObject]@{ Good = $good; Todo = $todo; Bad = $bad; After = $after; Highest = $top }
    }
    return [PSCustomObject]@{ Machines = $machines; Frameworks = $out }
}

function Get-MachineFalls {
    # Each time an ANSSI rule got worse between two scans in a row and has not
    # recovered since. Step counts back from the last scan: 1 is the last move.
    param($Row)
    $d = $Row.Drift
    if ($null -eq $d.Baseline -or $null -eq $d.Latest) { return @() }
    $scans = @($Row.Scans | Where-Object { $_.ScanUtc -ge $d.Baseline.ScanUtc -and $_.ScanUtc -le $d.Latest.ScanUtc } | Sort-Object ScanUtc)
    $now = $d.Latest.Snapshot['anssi']
    $out = @()
    for ($i = 1; $i -lt $scans.Count; $i++) {
        $p = $scans[$i - 1].Snapshot['anssi']; $c = $scans[$i].Snapshot['anssi']
        foreach ($k in @($c.Keys | Sort-Object)) {
            if (-not $p.ContainsKey($k)) { continue }
            $a = Get-FleetStateRank -Framework 'anssi' -State "$($p[$k])"
            $b = Get-FleetStateRank -Framework 'anssi' -State "$($c[$k])"
            if ($null -eq $a -or $null -eq $b -or $b -le $a) { continue }
            $n = $null; if ($now.ContainsKey($k)) { $n = Get-FleetStateRank -Framework 'anssi' -State "$($now[$k])" }
            if ($null -eq $n -or $n -lt $b) { continue }
            $out += [PSCustomObject]@{ Id = $Row.Id; Rule = $k; From = $scans[$i - 1].ScanUtc; To = $scans[$i].ScanUtc; Step = ($scans.Count - $i) }
        }
    }
    return $out
}

# Defects that open the way to one another, as Kivigi reads the rules: an entry,
# then what it leads to. Each rule here is a defect the collector observes, so a
# chain says what is possible on that workstation, not that it happened.
#   R12 opens by itself, R15 a USB stick starts a program, R29 a program gets
#   every right unasked, R11 passwords readable in memory with those rights
#   R8 a session without a name, R9 shares open to everyone
#   R21 passwords caught on the network, R10 passwords easy to guess
$script:Chains = @(
    @('R15', 'R29', 'R11'), @('R12', 'R29', 'R11'), @('R15', 'R29'), @('R12', 'R29'), @('R8', 'R9'), @('R21', 'R10'), @('R29', 'R11')
)

function New-Signal {
    param([string]$Kind, [string[]]$Machines = @(), [string[]]$Rules = @(), [int]$Count = 0, [int]$Total = 0, $From = $null, $To = $null, [bool]$Hypothesis = $false, [object[]]$Trace = @())
    return [PSCustomObject]@{ Kind = $Kind; Machines = @($Machines); Rules = @($Rules); Count = $Count; Total = $Total; From = $From; To = $To; Hypothesis = $Hypothesis; Trace = @($Trace) }
}

function Get-FleetSignal {
    <#
    .SYNOPSIS
        What the history shows that no single scan does, most telling first.
    .OUTPUTS
        Kind, Machines (ids), Rules, Count, Total, From, To, Hypothesis:
          chain     defects that open the way to one another on one machine
          together  one rule lost on several machines between the same dates
          slide     a machine with something worse at each of its last scans
          burst     three rules or more lost at once on one machine
          returned  a defect that was gone, and is back
          few       a few machines that hold most of the defects
          common    one defect on half of the machines or more
          unread    rules not fully read on any machine
          silent    machines whose state today is not known
        Trace is what a drawing of it needs:
          together  Id, From, To: between which scans each machine lost the rule
          slide     At, Rules: what each scan added
          few       Id, Defects: every current machine, the most first
          returned  At, State: the rule on the first machine, scan by scan
    #>
    param([Parameter(Mandatory)]$Aggregation)
    $rows = @(Get-CurrentRows $Aggregation)
    $out = @()
    $falls = @{}
    foreach ($r in $rows) { $falls[$r.Id] = @(Get-MachineFalls $r) }
    $all = @($falls.Values | ForEach-Object { $_ })

    foreach ($g in @($all | Group-Object Rule | Sort-Object Name)) {
        # The moment shared by the most machines; each counted once.
        $best = @()
        foreach ($at in @($g.Group | ForEach-Object { $_.From } | Sort-Object -Unique)) {
            $hit = @($g.Group | Where-Object { $_.From -le $at -and $_.To -gt $at })
            if (@($hit | ForEach-Object { $_.Id } | Sort-Object -Unique).Count -gt @($best | ForEach-Object { $_.Id } | Sort-Object -Unique).Count) { $best = $hit }
        }
        $ids = @($best | ForEach-Object { $_.Id } | Sort-Object -Unique)
        if ($ids.Count -lt 2) { continue }
        $from = @($best | ForEach-Object { $_.From } | Sort-Object)[-1]
        $to = @($best | ForEach-Object { $_.To } | Sort-Object)[0]
        $out += New-Signal -Kind 'together' -Machines $ids -Rules @($g.Name) -Count $ids.Count -From $from -To $to -Hypothesis $true -Trace @($best | Sort-Object Id -Unique | ForEach-Object { [PSCustomObject]@{ Id = $_.Id; From = $_.From; To = $_.To } })
    }
    foreach ($r in $rows) {
        $f = @($falls[$r.Id])
        $n = 0
        while (@($f | Where-Object { $_.Step -eq ($n + 1) }).Count -gt 0) { $n++ }
        if ($n -ge 2) {
            $mine = @($f | Where-Object { $_.Step -le $n } | Sort-Object Step -Descending)
            $out += New-Signal -Kind 'slide' -Machines @($r.Id) -Rules @($mine | ForEach-Object { $_.Rule }) -Count $n -From $mine[0].From -To $r.Drift.Latest.ScanUtc -Trace @($mine | Group-Object Step | Sort-Object { [int]$_.Name } -Descending | ForEach-Object { [PSCustomObject]@{ At = $_.Group[0].To; Rules = @($_.Group | ForEach-Object { $_.Rule }) } })
        }
        foreach ($g in @($f | Group-Object Step)) {
            if ($g.Count -lt 3) { continue }
            $out += New-Signal -Kind 'burst' -Machines @($r.Id) -Rules @($g.Group | ForEach-Object { $_.Rule }) -Count $g.Count -From $g.Group[0].From -To $g.Group[0].To -Hypothesis $true
        }
    }
    $back = @{}
    foreach ($r in $rows) {
        $now = $r.Drift.Latest.Snapshot['anssi']
        $past = @($r.Scans | Where-Object { $_.ScanUtc -le $r.Drift.Latest.ScanUtc } | Sort-Object ScanUtc)
        foreach ($k in @($now.Keys | Where-Object { $now[$_] -eq 'defect' })) {
            # Still back after further scans; a return before the period is old news.
            $was = $false; $gone = $false; $since = $null
            foreach ($s in $past) {
                $v = ''; if ($s.Snapshot['anssi'].ContainsKey($k)) { $v = "$($s.Snapshot['anssi'][$k])" }
                if ($v -eq 'defect') { if ($gone) { $since = $s.ScanUtc }; $was = $true; $gone = $false } elseif ($was -and $v -eq 'ok') { $gone = $true }
            }
            if ($null -ne $since -and $since -ge $Aggregation.WindowStart) { if (-not $back.ContainsKey($k)) { $back[$k] = @() }; $back[$k] += $r.Id }
        }
    }
    foreach ($k in @($back.Keys | Sort-Object)) {
        $one = @($rows | Where-Object { $_.Id -eq $back[$k][0] })[0]
        $trace = @($one.Scans | Where-Object { $_.ScanUtc -le $one.Drift.Latest.ScanUtc } | Sort-Object ScanUtc | Select-Object -Last 6 | ForEach-Object {
            $v = 'none'; if ($_.Snapshot['anssi'].ContainsKey($k)) { $v = "$($_.Snapshot['anssi'][$k])" }
            [PSCustomObject]@{ At = $_.ScanUtc; State = $v }
        })
        $out += New-Signal -Kind 'returned' -Machines $back[$k] -Rules @($k) -Count $back[$k].Count -Trace $trace
    }

    # One chain for each machine, the longest; the longest first.
    foreach ($r in $rows) {
        $s = $r.Drift.Latest.Snapshot['anssi']
        foreach ($c in $script:Chains) {
            if (@($c | Where-Object { $s[$_] -ne 'defect' }).Count -gt 0) { continue }
            $out += New-Signal -Kind 'chain' -Machines @($r.Id) -Rules $c -Count $c.Count -Hypothesis $true
            break
        }
    }

    $n = $rows.Count
    # Few machines, most of the defects: 60% of them or more on 40% of the
    # machines or fewer. A tie at the edge would make the choice arbitrary.
    $load = @($rows | ForEach-Object { $s = $_.Drift.Latest.Snapshot['anssi']; [PSCustomObject]@{ Id = $_.Id; Defects = @($s.Keys | Where-Object { $s[$_] -eq 'defect' }).Count } } | Sort-Object @{ Expression = { $_.Defects }; Descending = $true }, Id)
    $sum = 0; foreach ($m in $load) { $sum += $m.Defects }
    if ($n -ge 5 -and $sum -ge 5) {
        $held = 0
        for ($i = 0; ($i + 1) * 5 -le $n * 2; $i++) {
            $held += $load[$i].Defects
            if ($held * 5 -lt $sum * 3 -or $load[$i].Defects -eq $load[$i + 1].Defects) { continue }
            $out += New-Signal -Kind 'few' -Machines @($load | Select-Object -First ($i + 1) | ForEach-Object { $_.Id }) -Count ($i + 1) -Total $n -Trace $load
            break
        }
    }
    $rules = @{}
    foreach ($r in $rows) { foreach ($k in $r.Drift.Latest.Snapshot['anssi'].Keys) { $rules[$k] = $true } }
    $never = @()
    foreach ($k in @($rules.Keys | Sort-Object)) {
        $with = @($rows | Where-Object { $_.Drift.Latest.Snapshot['anssi'][$k] -eq 'defect' })
        if ($with.Count -ge 3 -and ($with.Count * 2) -ge $n) { $out += New-Signal -Kind 'common' -Machines @($with | ForEach-Object { $_.Id }) -Rules @($k) -Count $with.Count -Total $n -Hypothesis $true }
        if (@($rows | Where-Object { "$($_.Drift.Latest.Snapshot['anssi'][$k])" -in @('partial', 'gap', 'blind') }).Count -eq $n) { $never += $k }
    }
    if ($n -ge 2 -and $never.Count -gt 0) { $out += New-Signal -Kind 'unread' -Rules $never -Count $never.Count -Total $n }

    $quiet = @($Aggregation.Machines | Where-Object { $_.Drift.Status -eq 'active' -and $_.Drift.State -eq 'silent' })
    if ($quiet.Count -gt 0) { $out += New-Signal -Kind 'silent' -Machines @($quiet | ForEach-Object { $_.Id }) -Count $quiet.Count -Total ([int]$Aggregation.InScope) }

    $order = @('chain', 'together', 'returned', 'slide', 'burst', 'few', 'common', 'unread', 'silent')
    $i = 0
    return @($out | ForEach-Object { [PSCustomObject]@{ S = $_; A = [array]::IndexOf($order, $_.Kind); B = $i++ } } |
        Sort-Object A, @{ Expression = { $_.S.Count }; Descending = $true }, B | ForEach-Object { $_.S })
}

Export-ModuleMember -Function Get-FleetOutlook, Get-FleetSignal, Get-FleetVerifiableRule
