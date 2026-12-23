# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - fleet drift dashboard renderer (Phase 8.2b, design 6.3.4.5,
    6.3.4.8 to 6.3.4.10).
.DESCRIPTION
    Turns a fleet aggregation (Kivigi-FleetDrift) into two artifacts:

      a model      plain data, written as fleet-drift.json
      a page       one self-contained HTML file: inline CSS, inline SVG, no
                   script, no font, no network (6.3-R6, R11). It opens the
                   same offline in ten years and prints to PDF.

    Every word on the page comes through L, which reads the operator's
    bundle through the lookup the caller installs (Set-FleetDashboardLookup).
    Without one, the English defaults are used, which is what the tests see.

    ANONYMISED EXPORT (6.3-R13, 6.3.4.10)

    With -Anonymize the model holds no hostname and no machine id: machines
    become Machine-A, Machine-B, ... in label order. The mapping back is
    returned separately so the caller can keep it apart from the export.
#>

Set-StrictMode -Version 1.0

Import-Module (Join-Path (Split-Path -Parent $PSCommandPath) 'Kivigi-FleetDrift.psm1') -DisableNameChecking

$script:LookupBlock = $null
$script:Invariant   = [System.Globalization.CultureInfo]::InvariantCulture

# Palette after design 6.3.4.5. Every colour that carries text or a line is at
# least 4.5:1 against white.
$script:FrameworkColors = @{ anssi = '#0050a0'; nis2 = '#6a3d9a'; iso27001 = '#1f6e8c' }
$script:StateColors = @{
    regressing = '#b03a2e'; improving = '#2d8659'; stable = '#3d6b8c'; baseline = '#8a6d1f'
    silent = '#6b6b6b'; paused = '#7d7d7d'; decommissioned = '#5d5d5d'
}
$script:CellColors = @{
    ok = '#2d8659'; clear = '#2d8659'; partial = '#d9a441'; gap = '#e07b39'
    defect = '#b03a2e'; issue = '#b03a2e'; blind = '#c9c9c9'; hp = '#ececec'; notAssessed = '#c9c9c9'; none = '#ffffff'
}

function Set-FleetDashboardLookup {
    <#
    .SYNOPSIS
        Installs the bundle lookup: a scriptblock taking (key, default) and
        returning the text in the operator's language.
    #>
    param([scriptblock]$Lookup)
    $script:LookupBlock = $Lookup
}

function L {
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = Get-FleetText -Key $Key -Default $Default
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}

function Get-FleetText {
    # Lookup for keys computed at run time (rule and control names), which L
    # does not take so that the console audit can check every L call.
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][AllowEmptyString()][string]$Default)
    $text = $Default
    if ($script:LookupBlock) {
        try {
            $t = & $script:LookupBlock $Key $Default
            if ($t) { $text = [string]$t }
        } catch { $text = $Default }
    }
    return $text
}

function ConvertTo-HtmlText {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ($null -eq $Text) { return '' }
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

function Format-Pct {
    # A share 0..1 as a whole percentage in the operator's typography
    # ("45%" / "45 %"). $null reads as a dash, never as 0.
    param($Value)
    if ($null -eq $Value) { return (L 'fleetDrift.html.none' '-') }
    $n = [int][math]::Round([double]$Value * 100, [System.MidpointRounding]::AwayFromZero)
    return (L 'fleetDrift.html.pct' '{n}%' @{ n = $n.ToString($script:Invariant) })
}

function Format-Delta {
    # A change in points, signed: "+3 pts", "-2 pts", "0 pts".
    param($Value)
    if ($null -eq $Value) { return (L 'fleetDrift.html.none' '-') }
    $n = [int][math]::Round([double]$Value * 100, [System.MidpointRounding]::AwayFromZero)
    $s = $n.ToString($script:Invariant)
    if ($n -gt 0) { $s = '+' + $s }
    return (L 'fleetDrift.html.points' '{n} pts' @{ n = $s })
}

function Format-Day {
    param($Value)
    if ($null -eq $Value) { return (L 'fleetDrift.html.none' '-') }
    return ([datetime]$Value).ToString('yyyy-MM-dd', $script:Invariant)
}

function Get-AnonLabel {
    # 0 -> A, 25 -> Z, 26 -> AA: as many as a fleet needs.
    param([int]$Index)
    $s = ''
    $n = $Index
    do {
        $s = [string][char][int](65 + ($n % 26)) + $s
        $n = [int][math]::Floor($n / 26) - 1
    } while ($n -ge 0)
    return ('Machine-' + $s)
}

function Get-ItemTitle {
    param([string]$Framework, [string]$Item, [hashtable]$Set)
    if ($Framework -eq 'anssi') {
        return (Get-FleetText -Key ("report.anssi.rules.$Item.name") -Default $Item)
    }
    if ($null -ne $Set -and $Set.Frameworks.ContainsKey($Framework)) {
        $c = @($Set.Frameworks[$Framework].controls) | Where-Object { $_.id -eq $Item } | Select-Object -First 1
        if ($c -and $c.titleKey) { return (Get-FleetText -Key "$($c.titleKey)" -Default $Item) }
    }
    return $Item
}

function Get-ItemOrder {
    # R2 before R10, A.8.9 before A.8.10, Art21-2-a before Art21-2-b.
    param([string]$Item)
    return (($Item -split '[^0-9A-Za-z]+' | ForEach-Object {
        if ($_ -match '^\d+$') { $_.PadLeft(4, '0') } elseif ($_ -match '^([A-Za-z]+)(\d+)$') { $Matches[1] + $Matches[2].PadLeft(4, '0') } else { $_ }
    }) -join '.')
}

function Get-FleetSeverityLevel {
    <#
    .SYNOPSIS
        Overall level after design 6.3.4.6, from the numbers alone:
          critical         >= 20% of machines in scope worsened on a
                           severity-3 measure
          actionRequired   >= 10% did
          advisory         any machine is regressing
          informational    none is
    #>
    param([Parameter(Mandatory)]$Aggregation)
    $n = [int]$Aggregation.InScope
    if ($n -le 0) { return 'informational' }
    $hit = @{}
    foreach ($it in $Aggregation.Items['anssi'].Values) {
        if ($it.MaxSeverity -ge 3) { foreach ($id in @($it.New) + @($it.Regressed)) { $hit[$id] = $true } }
    }
    $share = [double]$hit.Count / [double]$n
    if ($share -ge 0.20) { return 'critical' }
    if ($share -ge 0.10) { return 'actionRequired' }
    if ([int]$Aggregation.StateCounts.regressing -gt 0) { return 'advisory' }
    return 'informational'
}

function New-FleetDriftModel {
    <#
    .SYNOPSIS
        The dashboard as plain data: what fleet-drift.json holds and what the
        page is drawn from.
    .OUTPUTS
        @{ Model = <PSCustomObject>; Mapping = <array> } -- Mapping is empty
        unless -Anonymize; it pairs each label with the machine it hides.
    #>
    param(
        [Parameter(Mandatory)]$Aggregation,
        [hashtable]$Set,
        [switch]$Anonymize,
        [string]$GeneratedAtUtc = '',
        [string]$ProductVersion = '',
        [int]$TopItems = 10
    )
    $fws = @('anssi', 'nis2', 'iso27001')
    $stateOrder = @{ regressing = 0; improving = 1; stable = 2; baseline = 3; silent = 4; paused = 5; decommissioned = 6 }

    $rows = @($Aggregation.Machines | Sort-Object @{ Expression = { "$($_.Label)".ToUpperInvariant() } }, @{ Expression = { $_.Id } })
    $labels = @{}
    $mapping = @()
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ($Anonymize) {
            $labels[$rows[$i].Id] = Get-AnonLabel -Index $i
            $mapping += [PSCustomObject]@{ label = $labels[$rows[$i].Id]; machineId = $rows[$i].Id; hostname = $rows[$i].Label }
        } else {
            $labels[$rows[$i].Id] = "$($rows[$i].Label)"
        }
    }

    $machines = @()
    foreach ($r in $rows) {
        $d = $r.Drift
        $scores = [ordered]@{}
        foreach ($fw in $fws) {
            $b = $null; $l = $null
            if ($d.Scores[$fw].Baseline) { $b = $d.Scores[$fw].Baseline.Score }
            if ($d.Scores[$fw].Latest)   { $l = $d.Scores[$fw].Latest.Score }
            $delta = $null
            if ($null -ne $b -and $null -ne $l -and $null -ne $d.Compare) { $delta = $l - $b }
            $scores[$fw] = [PSCustomObject]@{ baseline = $b; latest = $l; delta = $delta }
        }
        $chg = [ordered]@{ new = 0; regressed = 0; improved = 0; resolved = 0; lostVisibility = 0; gainedVisibility = 0 }
        if ($null -ne $d.Compare) {
            foreach ($k in @($chg.Keys)) { $chg[$k] = [int]$d.Compare.Summary['anssi'].$k }
        }
        $last = $null; if ($d.Latest) { $last = $d.Latest.ScanUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
        $base = $null; if ($d.Baseline) { $base = $d.Baseline.ScanUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
        $entry = [ordered]@{
            label = $labels[$r.Id]
            state = $d.State
            status = $d.Status
            baselineScan = $base
            lastScan = $last
            scansInWindow = [int]$d.ScansInWindow
            scores = [PSCustomObject]$scores
            anssiChanges = [PSCustomObject]$chg
        }
        if (-not $Anonymize) {
            $entry['machineId'] = $r.Id
            $entry['hostname'] = "$($r.Label)"
        }
        $machines += [PSCustomObject]$entry
    }
    $machines = @($machines | Sort-Object @{ Expression = { $stateOrder[$_.state] } }, @{ Expression = { $_.label } })

    # Worsened items: the ones the operator acts on first.
    $worsened = [ordered]@{}
    foreach ($fw in $fws) {
        $list = @()
        foreach ($it in @(Get-FleetWorsenedItems -Aggregation $Aggregation -Framework $fw | Select-Object -First $TopItems)) {
            $list += [PSCustomObject]@{
                item = $it.Item
                title = (Get-ItemTitle -Framework $fw -Item $it.Item -Set $Set)
                worsened = ($it.New.Count + $it.Regressed.Count)
                newFindings = $it.New.Count
                regressed = $it.Regressed.Count
                bettered = ($it.Improved.Count + $it.Resolved.Count)
                maxSeverity = [int]$it.MaxSeverity
                machines = @(@($it.New) + @($it.Regressed) | ForEach-Object { $labels[$_] } | Sort-Object)
            }
        }
        $worsened[$fw] = $list
    }

    # Heatmap: latest ANSSI state per measure per in-scope machine, for the
    # measures not clean on every machine.
    $heatCols = @($rows | Where-Object { $_.Drift.Status -eq 'active' -and $null -ne $_.Drift.Latest } | ForEach-Object { $labels[$_.Id] })
    $heatRows = @()
    $anssiItems = $Aggregation.Items['anssi']
    foreach ($key in @($anssiItems.Keys | Sort-Object { Get-ItemOrder $_ })) {
        $it = $anssiItems[$key]
        $cells = @()
        $allClean = $true; $anyRanked = $false
        foreach ($r in @($rows | Where-Object { $_.Drift.Status -eq 'active' -and $null -ne $_.Drift.Latest })) {
            $st = 'none'
            if ($it.Latest.ContainsKey($r.Id)) { $st = "$($it.Latest[$r.Id])" }
            if ($st -in @('partial', 'gap', 'defect')) { $allClean = $false }
            if ($st -in @('ok', 'partial', 'gap', 'defect')) { $anyRanked = $true }
            $cells += $st
        }
        if ($allClean -or -not $anyRanked) { continue }
        $heatRows += [PSCustomObject]@{ item = $key; title = (Get-ItemTitle -Framework 'anssi' -Item $key -Set $Set); cells = $cells }
    }

    $series = [ordered]@{}
    foreach ($fw in $fws) {
        $series[$fw] = @($Aggregation.Series[$fw] | ForEach-Object {
            [PSCustomObject]@{ at = $_.At.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant); score = $_.Score; machines = [int]$_.Machines }
        })
    }
    $posture = [ordered]@{}
    $totals = [ordered]@{}
    foreach ($fw in $fws) {
        $p = $Aggregation.Posture[$fw]
        $posture[$fw] = [PSCustomObject]@{ start = $p.Start; end = $p.End; delta = $p.Delta }
        $totals[$fw] = $Aggregation.Totals[$fw]
    }

    $model = [PSCustomObject]@{
        schemaVersion = '1.0'
        product = 'Kivigi'
        productVersion = $ProductVersion
        generatedAt = $GeneratedAtUtc
        anonymized = [bool]$Anonymize
        window = [PSCustomObject]@{
            start = $Aggregation.WindowStart.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant)
            end = $Aggregation.WindowEnd.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant)
            silentDays = [int]$Aggregation.SilentDays
            bucketDays = [int]$Aggregation.BucketDays
        }
        fleet = [PSCustomObject]@{
            machines = $rows.Count
            inScope = [int]$Aggregation.InScope
            states = $Aggregation.StateCounts
        }
        level = (Get-FleetSeverityLevel -Aggregation $Aggregation)
        posture = [PSCustomObject]$posture
        totals = [PSCustomObject]$totals
        series = [PSCustomObject]$series
        worsened = [PSCustomObject]$worsened
        heatmap = [PSCustomObject]@{ columns = $heatCols; rows = $heatRows }
        machines = $machines
    }
    return @{ Model = $model; Mapping = $mapping }
}

# ----------------------------------------------------------------------------
# Inline SVG (6.3-R11). Each chart has an empty state rather than an error.
# ----------------------------------------------------------------------------

function Format-Num {
    param([double]$Value)
    return ([math]::Round($Value, 1)).ToString($script:Invariant)
}

function New-FleetLineSvg {
    <#
    .SYNOPSIS
        Posture over time: one line per framework, 0 to 100 %.
    #>
    param([Parameter(Mandatory)]$Model)
    $w = 760; $h = 290; $ml = 64; $mr = 16; $mt = 16; $mb = 66
    $pw = $w - $ml - $mr; $ph = $h - $mt - $mb
    $fws = @('anssi', 'nis2', 'iso27001')
    $names = @{
        anssi = (L 'fleetDrift.html.fw.anssi' 'ANSSI hygiene')
        nis2 = (L 'fleetDrift.html.fw.nis2' 'NIS2 Art. 21')
        iso27001 = (L 'fleetDrift.html.fw.iso27001' 'ISO/IEC 27001 Annex A')
    }
    $title = ConvertTo-HtmlText (L 'fleetDrift.html.chart.lineTitle' 'Fleet posture over time, by framework')
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg class=""chart"" viewBox=""0 0 $w $h"" role=""img"" aria-label=""$title"" xmlns=""http://www.w3.org/2000/svg"">")

    $pts = @($Model.series.anssi)
    $any = $false
    foreach ($fw in $fws) { if (@($Model.series.$fw | Where-Object { $null -ne $_.score }).Count -gt 0) { $any = $true } }

    # Grid and axis labels.
    for ($g = 0; $g -le 5; $g++) {
        $y = $mt + $ph - ($ph * $g / 5)
        $lbl = ConvertTo-HtmlText (Format-Pct ($g / 5))
        [void]$sb.Append("<line x1=""$ml"" y1=""$(Format-Num $y)"" x2=""$($ml + $pw)"" y2=""$(Format-Num $y)"" class=""grid""/>")
        [void]$sb.Append("<text x=""$($ml - 6)"" y=""$(Format-Num ($y + 4))"" class=""axis"" text-anchor=""end"">$lbl</text>")
    }
    $n = $pts.Count
    $xAt = {
        param([int]$i)
        if ($n -le 1) { return $ml + $pw / 2 }
        return $ml + ($pw * $i / ($n - 1))
    }
    # At most about twelve date labels, always including the last.
    $step = [math]::Max(1, [math]::Ceiling($n / 12))
    for ($i = 0; $i -lt $n; $i++) {
        if (($i % $step) -ne 0 -and $i -ne ($n - 1)) { continue }
        $x = & $xAt $i
        $day = ConvertTo-HtmlText (Format-Day ([datetime]::Parse($pts[$i].at, $script:Invariant, [System.Globalization.DateTimeStyles]::AdjustToUniversal)))
        [void]$sb.Append("<text x=""$(Format-Num $x)"" y=""$($mt + $ph + 14)"" class=""axis"" text-anchor=""end"" transform=""rotate(-35 $(Format-Num $x) $($mt + $ph + 14))"">$day</text>")
    }

    if (-not $any) {
        $msg = ConvertTo-HtmlText (L 'fleetDrift.html.chart.noData' 'No scans in this window')
        [void]$sb.Append("<text x=""$($ml + $pw / 2)"" y=""$($mt + $ph / 2)"" class=""empty"" text-anchor=""middle"">$msg</text></svg>")
        return $sb.ToString()
    }

    foreach ($fw in $fws) {
        $color = $script:FrameworkColors[$fw]
        $line = @($Model.series.$fw)
        # A gap in the data breaks the line rather than drawing through it.
        $segment = @()
        $segments = @()
        for ($i = 0; $i -lt $line.Count; $i++) {
            if ($null -eq $line[$i].score) {
                if ($segment.Count -gt 0) { $segments += ,$segment; $segment = @() }
                continue
            }
            $x = & $xAt $i
            $y = $mt + $ph - ($ph * [double]$line[$i].score)
            $segment += ,@($x, $y, $i)
        }
        if ($segment.Count -gt 0) { $segments += ,$segment }
        foreach ($seg in $segments) {
            $coords = @($seg | ForEach-Object { (Format-Num $_[0]) + ',' + (Format-Num $_[1]) }) -join ' '
            [void]$sb.Append("<polyline points=""$coords"" fill=""none"" stroke=""$color"" stroke-width=""2.5""/>")
            foreach ($p in $seg) {
                $pt = $line[$p[2]]
                $tip = ConvertTo-HtmlText ((L 'fleetDrift.html.chart.pointTip' '{framework}: {score} on {date}, {machines} machine(s)' @{
                    framework = $names[$fw]; score = (Format-Pct $pt.score); machines = $pt.machines
                    date = (Format-Day ([datetime]::Parse($pt.at, $script:Invariant, [System.Globalization.DateTimeStyles]::AdjustToUniversal))) }))
                [void]$sb.Append("<circle cx=""$(Format-Num $p[0])"" cy=""$(Format-Num $p[1])"" r=""3.5"" fill=""$color""><title>$tip</title></circle>")
            }
        }
    }
    [void]$sb.Append('</svg>')

    $legend = New-Object System.Text.StringBuilder
    [void]$legend.Append('<div class="legend">')
    foreach ($fw in $fws) {
        [void]$legend.Append("<span><i style=""background:$($script:FrameworkColors[$fw])""></i>$(ConvertTo-HtmlText $names[$fw])</span>")
    }
    [void]$legend.Append('</div>')
    return ($sb.ToString() + $legend.ToString())
}

function Get-StateName {
    param([string]$State)
    switch ($State) {
        'regressing'     { return (L 'fleetDrift.html.state.regressing' 'Regressing') }
        'improving'      { return (L 'fleetDrift.html.state.improving' 'Improving') }
        'stable'         { return (L 'fleetDrift.html.state.stable' 'Stable') }
        'baseline'       { return (L 'fleetDrift.html.state.baseline' 'Baseline only') }
        'silent'         { return (L 'fleetDrift.html.state.silent' 'Silent') }
        'paused'         { return (L 'fleetDrift.html.state.paused' 'Paused') }
        'decommissioned' { return (L 'fleetDrift.html.state.decommissioned' 'Decommissioned') }
        default          { return $State }
    }
}

function New-FleetBarSvg {
    <#
    .SYNOPSIS
        Machines by state, one bar per state.
    #>
    param([Parameter(Mandatory)]$Model)
    $states = @('regressing', 'improving', 'stable', 'baseline', 'silent', 'paused', 'decommissioned')
    $w = 760; $h = 230; $ml = 16; $mt = 22; $mb = 46
    $ph = $h - $mt - $mb
    $title = ConvertTo-HtmlText (L 'fleetDrift.html.chart.barTitle' 'Machines by state')
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg class=""chart"" viewBox=""0 0 $w $h"" role=""img"" aria-label=""$title"" xmlns=""http://www.w3.org/2000/svg"">")
    if ([int]$Model.fleet.machines -eq 0) {
        $msg = ConvertTo-HtmlText (L 'fleetDrift.html.chart.noMachines' 'No machines in the fleet yet')
        [void]$sb.Append("<text x=""$($w / 2)"" y=""$($h / 2)"" class=""empty"" text-anchor=""middle"">$msg</text></svg>")
        return $sb.ToString()
    }
    $max = 1
    foreach ($s in $states) { if ([int]$Model.fleet.states.$s -gt $max) { $max = [int]$Model.fleet.states.$s } }
    $slot = ($w - 2 * $ml) / $states.Count
    $bw = $slot * 0.6
    for ($i = 0; $i -lt $states.Count; $i++) {
        $s = $states[$i]
        $v = [int]$Model.fleet.states.$s
        $bh = $ph * $v / $max
        $x = $ml + $slot * $i + ($slot - $bw) / 2
        $y = $mt + $ph - $bh
        $name = ConvertTo-HtmlText (Get-StateName $s)
        [void]$sb.Append("<rect x=""$(Format-Num $x)"" y=""$(Format-Num $y)"" width=""$(Format-Num $bw)"" height=""$(Format-Num $bh)"" fill=""$($script:StateColors[$s])""><title>$name`: $v</title></rect>")
        [void]$sb.Append("<text x=""$(Format-Num ($x + $bw / 2))"" y=""$(Format-Num ($y - 5))"" class=""val"" text-anchor=""middle"">$v</text>")
        [void]$sb.Append("<text x=""$(Format-Num ($x + $bw / 2))"" y=""$($mt + $ph + 18)"" class=""axis"" text-anchor=""middle"">$name</text>")
    }
    [void]$sb.Append("<line x1=""$ml"" y1=""$($mt + $ph)"" x2=""$($w - $ml)"" y2=""$($mt + $ph)"" class=""base""/></svg>")
    return $sb.ToString()
}

function Get-CellName {
    param([string]$State)
    switch ($State) {
        'ok'      { return (L 'fleetDrift.html.cell.ok' 'Verified') }
        'partial' { return (L 'fleetDrift.html.cell.partial' 'Partial') }
        'gap'     { return (L 'fleetDrift.html.cell.gap' 'Not evaluated in full') }
        'defect'  { return (L 'fleetDrift.html.cell.defect' 'Defect found') }
        'blind'   { return (L 'fleetDrift.html.cell.blind' 'Could not be observed') }
        'hp'      { return (L 'fleetDrift.html.cell.hp' 'Out of scope') }
        default   { return (L 'fleetDrift.html.cell.none' 'No data') }
    }
}

function New-FleetHeatmapSvg {
    <#
    .SYNOPSIS
        ANSSI measure x machine, latest state, for measures not clean on
        every machine in scope.
    #>
    param([Parameter(Mandatory)]$Model, [int]$MaxColumns = 60)
    $cols = @($Model.heatmap.columns)
    $rows = @($Model.heatmap.rows)
    if ($cols.Count -gt $MaxColumns) { $cols = @($cols | Select-Object -First $MaxColumns) }
    $title = ConvertTo-HtmlText (L 'fleetDrift.html.chart.heatTitle' 'Latest state of each ANSSI measure on each machine')
    if ($rows.Count -eq 0 -or $cols.Count -eq 0) {
        $msg = ConvertTo-HtmlText (L 'fleetDrift.html.chart.heatEmpty' 'Every assessed measure is verified on every machine in scope')
        return "<svg class=""chart"" viewBox=""0 0 760 60"" role=""img"" aria-label=""$title"" xmlns=""http://www.w3.org/2000/svg""><text x=""380"" y=""34"" class=""empty"" text-anchor=""middle"">$msg</text></svg>"
    }
    # Column labels are rotated; leave room above and to the right for the
    # longest one rather than clipping it.
    $maxLen = 4
    foreach ($c in $cols) { if ("$c".Length -gt $maxLen) { $maxLen = "$c".Length } }
    $cell = 18; $ml = 52
    $mt = [int](16 + $maxLen * 6.2 * 0.87)
    $w = $ml + $cols.Count * $cell + [int]($maxLen * 6.2 * 0.5) + 12
    $h = $mt + $rows.Count * $cell + 8
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg class=""chart heat"" viewBox=""0 0 $w $h"" width=""$w"" role=""img"" aria-label=""$title"" xmlns=""http://www.w3.org/2000/svg"">")
    for ($c = 0; $c -lt $cols.Count; $c++) {
        $x = $ml + $c * $cell + $cell / 2
        [void]$sb.Append("<text x=""$(Format-Num $x)"" y=""$($mt - 6)"" class=""axis"" transform=""rotate(-60 $(Format-Num $x) $($mt - 6))"">$(ConvertTo-HtmlText $cols[$c])</text>")
    }
    for ($r = 0; $r -lt $rows.Count; $r++) {
        $y = $mt + $r * $cell
        $row = $rows[$r]
        [void]$sb.Append("<text x=""$($ml - 6)"" y=""$($y + 12)"" class=""axis"" text-anchor=""end""><title>$(ConvertTo-HtmlText $row.title)</title>$(ConvertTo-HtmlText $row.item)</text>")
        $cells = @($row.cells)
        for ($c = 0; $c -lt $cols.Count; $c++) {
            $st = 'none'; if ($c -lt $cells.Count) { $st = "$($cells[$c])" }
            $fill = $script:CellColors[$st]; if (-not $fill) { $fill = $script:CellColors['none'] }
            $tip = ConvertTo-HtmlText ("$($row.item) - $($cols[$c]): " + (Get-CellName $st))
            [void]$sb.Append("<rect x=""$($ml + $c * $cell)"" y=""$y"" width=""$($cell - 1)"" height=""$($cell - 1)"" fill=""$fill""><title>$tip</title></rect>")
        }
    }
    [void]$sb.Append('</svg>')
    $legend = New-Object System.Text.StringBuilder
    [void]$legend.Append('<div class="legend">')
    foreach ($s in @('ok', 'partial', 'gap', 'defect', 'blind', 'hp')) {
        [void]$legend.Append("<span><i style=""background:$($script:CellColors[$s])""></i>$(ConvertTo-HtmlText (Get-CellName $s))</span>")
    }
    [void]$legend.Append('</div>')
    $note = ''
    if (@($Model.heatmap.columns).Count -gt $cols.Count) {
        $note = '<p class="note">' + (ConvertTo-HtmlText (L 'fleetDrift.html.chart.heatCapped' 'The first {shown} of {total} machines are shown; the full list is in fleet-drift.json.' @{ shown = $cols.Count; total = @($Model.heatmap.columns).Count })) + '</p>'
    }
    return ('<div class="scroll">' + $sb.ToString() + '</div>' + $legend.ToString() + $note)
}

# ----------------------------------------------------------------------------
# Page
# ----------------------------------------------------------------------------

function Get-LevelName {
    param([string]$Level)
    switch ($Level) {
        'critical'       { return (L 'fleetDrift.html.level.critical' 'Critical') }
        'actionRequired' { return (L 'fleetDrift.html.level.actionRequired' 'Action required') }
        'advisory'       { return (L 'fleetDrift.html.level.advisory' 'Advisory') }
        default          { return (L 'fleetDrift.html.level.informational' 'Informational') }
    }
}

function Get-FleetLocalSummary {
    <#
    .SYNOPSIS
        The summary written from the numbers alone: no model, no network, no
        cost, and the same words for the same fleet every time. It is always
        on the page; an AI summary, when asked for, sits beside it.
    .OUTPUTS
        Array of sentences.
    #>
    param([Parameter(Mandatory)]$Model)
    $out = @()
    $f = $Model.fleet
    if ([int]$f.machines -eq 0) {
        $out += (L 'fleetDrift.html.summary.empty' 'The fleet history is empty. Run an ANSSI diagnostic on each machine, or import report-data.json files, then build this dashboard again.')
        return $out
    }
    $out += (L 'fleetDrift.html.summary.fleet' '{inScope} of {machines} machine(s) are in scope over this window: {regressing} regressing, {improving} improving, {stable} stable, {baseline} with a first scan only and {silent} silent.' @{
        inScope = $f.inScope; machines = $f.machines; regressing = $f.states.regressing; improving = $f.states.improving
        stable = $f.states.stable; baseline = $f.states.baseline; silent = $f.states.silent })
    $names = @{
        anssi = (L 'fleetDrift.html.fw.anssi' 'ANSSI hygiene')
        nis2 = (L 'fleetDrift.html.fw.nis2' 'NIS2 Art. 21')
        iso27001 = (L 'fleetDrift.html.fw.iso27001' 'ISO/IEC 27001 Annex A')
    }
    foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
        $p = $Model.posture.$fw
        if ($null -eq $p.end) { continue }
        $out += (L 'fleetDrift.html.summary.posture' '{framework}: {start} at the start of the window, {end} at the end ({delta}).' @{
            framework = $names[$fw]; start = (Format-Pct $p.start); end = (Format-Pct $p.end); delta = (Format-Delta $p.delta) })
    }
    $top = @($Model.worsened.anssi | Select-Object -First 1)
    if ($top.Count -gt 0) {
        $out += (L 'fleetDrift.html.summary.top' 'The measure that worsened on the most machines is {item} ({title}): {count} machine(s).' @{
            item = $top[0].item; title = $top[0].title; count = $top[0].worsened })
    } elseif ([int]$f.inScope -gt 0) {
        $out += (L 'fleetDrift.html.summary.noWorse' 'No measure worsened on any machine in scope over this window.')
    }
    if ([int]$f.states.silent -gt 0) {
        $out += (L 'fleetDrift.html.summary.silent' '{silent} machine(s) have no scan in the last {days} days; their posture is not known.' @{ silent = $f.states.silent; days = $Model.window.silentDays })
    }
    return $out
}

function Get-FleetDashboardCss {
    return @'
*{box-sizing:border-box}
body{margin:0;font-family:"Segoe UI",Arial,sans-serif;color:#1d1d1f;background:#f4f5f7;font-size:14px;line-height:1.45}
main{max-width:1100px;margin:0 auto;padding:24px}
header{background:#0b2545;color:#fff;padding:22px 24px;border-radius:6px}
header h1{margin:0 0 4px;font-size:22px}
header p{margin:2px 0;color:#d6e0ee}
section{background:#fff;border:1px solid #dfe3e8;border-radius:6px;margin:16px 0;padding:16px 20px;page-break-inside:avoid}
h2{font-size:16px;margin:0 0 10px;color:#0b2545}
.kpis{display:flex;flex-wrap:wrap;gap:10px;margin-top:12px}
.kpi{background:#13315c;border-radius:4px;padding:8px 12px;min-width:120px}
.kpi b{display:block;font-size:20px;color:#fff}
.kpi span{font-size:12px;color:#d6e0ee}
.level{display:inline-block;padding:3px 10px;border-radius:3px;color:#fff;font-weight:600;font-size:12px;text-transform:uppercase}
.level.critical{background:#8e1b10}.level.actionRequired{background:#b03a2e}.level.advisory{background:#8a6d1f}.level.informational{background:#2d6a4f}
.summary p{margin:6px 0}
.ai{border-left:4px solid #6a3d9a;padding-left:12px;margin-top:12px;white-space:pre-wrap}
table{border-collapse:collapse;width:100%;font-size:13px}
th,td{border-bottom:1px solid #e6e8eb;padding:6px 8px;text-align:left;vertical-align:top}
th{background:#f0f2f5;font-weight:600}
td.n{text-align:right;font-variant-numeric:tabular-nums}
.pill{display:inline-block;padding:1px 8px;border-radius:10px;color:#fff;font-size:12px}
.chart{width:100%;height:auto}
.chart.heat{width:auto;max-width:none}
.scroll{overflow-x:auto}
.grid{stroke:#e3e6ea;stroke-width:1}
.base{stroke:#9aa1a9;stroke-width:1}
.axis{font-size:11px;fill:#4a4f55}
.val{font-size:12px;fill:#1d1d1f;font-weight:600}
.empty{font-size:14px;fill:#6b6b6b}
.legend{display:flex;flex-wrap:wrap;gap:14px;font-size:12px;margin-top:6px}
.legend i{display:inline-block;width:12px;height:12px;margin-right:5px;vertical-align:-1px;border:1px solid #c9c9c9}
.note{font-size:12px;color:#5b6168}
.muted{color:#6b6b6b}
h3{font-size:14px;margin:14px 0 6px}
@media print{body{background:#fff}main{padding:0}section,header{border-radius:0}header{-webkit-print-color-adjust:exact;print-color-adjust:exact}.pill,.level,rect,i{-webkit-print-color-adjust:exact;print-color-adjust:exact}}
'@
}

function ConvertTo-FleetDriftHtml {
    <#
    .SYNOPSIS
        The page, from the model. Self-contained: no script, no external
        resource of any kind.
    .PARAMETER AiSummary
        Optional text shown beside the local summary (8.2c).
    #>
    param(
        [Parameter(Mandatory)]$Model,
        [string]$Language = 'en',
        [string]$AiSummary = '',
        [string]$AiNote = ''
    )
    $e = { param($t) ConvertTo-HtmlText $t }
    $sb = New-Object System.Text.StringBuilder
    $title = L 'fleetDrift.html.title' 'Fleet drift dashboard'
    $lang = 'en'; if ($Language -eq 'fr') { $lang = 'fr' }

    [void]$sb.Append("<!DOCTYPE html>`n<html lang=""$lang""><head><meta charset=""utf-8""><meta name=""viewport"" content=""width=device-width, initial-scale=1"">")
    [void]$sb.Append("<title>$(& $e $title)</title><style>$(Get-FleetDashboardCss)</style></head><body><main>")

    # --- header ---
    $winText = L 'fleetDrift.html.window' 'Window: {start} to {end} ({days} days), generated {generated}' @{
        start = (Format-Day ([datetime]::Parse($Model.window.start, $script:Invariant, [System.Globalization.DateTimeStyles]::AdjustToUniversal)))
        end = (Format-Day ([datetime]::Parse($Model.window.end, $script:Invariant, [System.Globalization.DateTimeStyles]::AdjustToUniversal)))
        days = [int][math]::Round(([datetime]::Parse($Model.window.end, $script:Invariant) - [datetime]::Parse($Model.window.start, $script:Invariant)).TotalDays)
        generated = $Model.generatedAt }
    [void]$sb.Append("<header><h1>$(& $e $title)</h1><p>$(& $e $winText)</p>")
    if ($Model.anonymized) {
        [void]$sb.Append("<p>$(& $e (L 'fleetDrift.html.anonymized' 'Anonymised export: machines are labelled Machine-A, Machine-B, and so on.'))</p>")
    }
    [void]$sb.Append('<div class="kpis">')
    $kpis = @(
        @($Model.fleet.machines, (L 'fleetDrift.html.kpi.machines' 'machines in the history')),
        @($Model.fleet.inScope, (L 'fleetDrift.html.kpi.inScope' 'in scope (active)')),
        @($Model.fleet.states.regressing, (L 'fleetDrift.html.kpi.regressing' 'regressing')),
        @($Model.fleet.states.silent, (L 'fleetDrift.html.kpi.silent' 'silent'))
    )
    foreach ($k in $kpis) { [void]$sb.Append("<div class=""kpi""><b>$(& $e ([string]$k[0]))</b><span>$(& $e $k[1])</span></div>") }
    foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
        $nm = switch ($fw) { 'anssi' { L 'fleetDrift.html.fw.anssi' 'ANSSI hygiene' } 'nis2' { L 'fleetDrift.html.fw.nis2' 'NIS2 Art. 21' } default { L 'fleetDrift.html.fw.iso27001' 'ISO/IEC 27001 Annex A' } }
        $p = $Model.posture.$fw
        [void]$sb.Append("<div class=""kpi""><b>$(& $e (Format-Pct $p.end))</b><span>$(& $e $nm) ($(& $e (Format-Delta $p.delta)))</span></div>")
    }
    [void]$sb.Append('</div></header>')

    # --- summary ---
    [void]$sb.Append("<section class=""summary""><h2>$(& $e (L 'fleetDrift.html.h.summary' 'Summary'))</h2>")
    [void]$sb.Append("<p><span class=""level $($Model.level)"">$(& $e (Get-LevelName $Model.level))</span></p>")
    foreach ($s in @(Get-FleetLocalSummary -Model $Model)) { [void]$sb.Append("<p>$(& $e $s)</p>") }
    if ($AiSummary) {
        [void]$sb.Append("<h3>$(& $e (L 'fleetDrift.html.h.aiSummary' 'Narrative summary'))</h3><div class=""ai"">$(& $e $AiSummary)</div>")
    }
    if ($AiNote) { [void]$sb.Append("<p class=""note"">$(& $e $AiNote)</p>") }
    [void]$sb.Append('</section>')

    # --- charts ---
    [void]$sb.Append("<section><h2>$(& $e (L 'fleetDrift.html.h.posture' 'Posture over time'))</h2>$(New-FleetLineSvg -Model $Model)")
    [void]$sb.Append("<p class=""note"">$(& $e (L 'fleetDrift.html.note.posture' 'Each point is the mean score of the machines in scope, each taken from its latest scan at that date. A machine silent for longer than the silence threshold at that date is left out.'))</p></section>")
    [void]$sb.Append("<section><h2>$(& $e (L 'fleetDrift.html.h.states' 'Machines by state'))</h2>$(New-FleetBarSvg -Model $Model)</section>")

    # --- worsened items ---
    [void]$sb.Append("<section><h2>$(& $e (L 'fleetDrift.html.h.worsened' 'What worsened, and on how many machines'))</h2>")
    $fwNames = @{
        anssi = (L 'fleetDrift.html.fw.anssi' 'ANSSI hygiene')
        nis2 = (L 'fleetDrift.html.fw.nis2' 'NIS2 Art. 21')
        iso27001 = (L 'fleetDrift.html.fw.iso27001' 'ISO/IEC 27001 Annex A')
    }
    $anyWorse = $false
    foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
        $list = @($Model.worsened.$fw)
        if ($list.Count -eq 0) { continue }
        $anyWorse = $true
        [void]$sb.Append("<h3>$(& $e $fwNames[$fw])</h3><table><tr><th>$(& $e (L 'fleetDrift.html.col.item' 'Item'))</th><th>$(& $e (L 'fleetDrift.html.col.title' 'Title'))</th><th>$(& $e (L 'fleetDrift.html.col.new' 'New findings'))</th><th>$(& $e (L 'fleetDrift.html.col.regressed' 'Worse'))</th><th>$(& $e (L 'fleetDrift.html.col.bettered' 'Better'))</th><th>$(& $e (L 'fleetDrift.html.col.machines' 'Machines'))</th></tr>")
        foreach ($it in $list) {
            [void]$sb.Append("<tr><td>$(& $e $it.item)</td><td>$(& $e $it.title)</td><td class=""n"">$($it.newFindings)</td><td class=""n"">$($it.regressed)</td><td class=""n"">$($it.bettered)</td><td>$(& $e (@($it.machines) -join ', '))</td></tr>")
        }
        [void]$sb.Append('</table>')
    }
    if (-not $anyWorse) { [void]$sb.Append("<p class=""muted"">$(& $e (L 'fleetDrift.html.nothingWorsened' 'Nothing worsened over this window.'))</p>") }
    [void]$sb.Append('</section>')

    # --- heatmap ---
    [void]$sb.Append("<section><h2>$(& $e (L 'fleetDrift.html.h.heatmap' 'ANSSI measures across the fleet'))</h2>$(New-FleetHeatmapSvg -Model $Model)</section>")

    # --- machines ---
    [void]$sb.Append("<section><h2>$(& $e (L 'fleetDrift.html.h.machines' 'Machines'))</h2><table><tr>")
    foreach ($h in @(
        (L 'fleetDrift.html.col.machine' 'Machine'), (L 'fleetDrift.html.col.state' 'State'), (L 'fleetDrift.html.col.lastScan' 'Last scan'),
        (L 'fleetDrift.html.col.scans' 'Scans in window'), (L 'fleetDrift.html.fw.anssi' 'ANSSI hygiene'), (L 'fleetDrift.html.fw.nis2' 'NIS2 Art. 21'),
        (L 'fleetDrift.html.fw.iso27001' 'ISO/IEC 27001 Annex A'), (L 'fleetDrift.html.col.changes' 'ANSSI changes'))) {
        [void]$sb.Append("<th>$(& $e $h)</th>")
    }
    [void]$sb.Append('</tr>')
    foreach ($m in @($Model.machines)) {
        $name = & $e $m.label
        if (-not $Model.anonymized -and $m.machineId) { $name += "<br><span class=""muted"">$(& $e $m.machineId.Substring(0, 12))</span>" }
        $last = (L 'fleetDrift.html.none' '-')
        if ($m.lastScan) { $last = Format-Day ([datetime]::Parse($m.lastScan, $script:Invariant, [System.Globalization.DateTimeStyles]::AdjustToUniversal)) }
        [void]$sb.Append("<tr><td>$name</td><td><span class=""pill"" style=""background:$($script:StateColors[$m.state])"">$(& $e (Get-StateName $m.state))</span></td><td>$(& $e $last)</td><td class=""n"">$($m.scansInWindow)</td>")
        foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
            $sc = $m.scores.$fw
            $txt = Format-Pct $sc.latest
            if ($null -ne $sc.delta) { $txt += ' (' + (Format-Delta $sc.delta) + ')' }
            [void]$sb.Append("<td class=""n"">$(& $e $txt)</td>")
        }
        $c = $m.anssiChanges
        $chg = L 'fleetDrift.html.changes' '{new} new, {regressed} worse, {resolved} resolved, {improved} better' @{ new = $c.new; regressed = $c.regressed; resolved = $c.resolved; improved = $c.improved }
        [void]$sb.Append("<td>$(& $e $chg)</td></tr>")
    }
    [void]$sb.Append('</table></section>')

    # --- method ---
    [void]$sb.Append("<section><h2>$(& $e (L 'fleetDrift.html.h.method' 'How to read this page'))</h2>")
    foreach ($t in @(
        (L 'fleetDrift.html.method.scores' 'ANSSI score: share of the observable measures found verified. NIS2 and ISO scores: share of the observable controls with no issue, through the Kivigi cross-reference. Measures that could not be observed and out-of-scope measures are left out of every score.'),
        (L 'fleetDrift.html.method.baseline' 'Drift compares each machine''s latest scan with its last scan before the window, or its first scan in it.'),
        (L 'fleetDrift.html.method.states' 'Regressing: at least one new or worsened finding, even if others improved. Silent: no scan in the last {days} days. Paused and decommissioned machines are listed but take no part in any score or count.' @{ days = $Model.window.silentDays }),
        (L 'fleetDrift.html.method.disclaimer' 'This page shows the technical posture observed on each workstation. It is not a statement of compliance with NIS2 or ISO/IEC 27001, which also cover organisation, processes and evidence beyond what a workstation shows.'))) {
        [void]$sb.Append("<p class=""note"">$(& $e $t)</p>")
    }
    $foot = L 'fleetDrift.html.footer' 'Kivigi {version} - fleet drift dashboard' @{ version = $Model.productVersion }
    [void]$sb.Append("<p class=""note"">$(& $e $foot)</p></section></main></body></html>")
    return $sb.ToString()
}

Export-ModuleMember -Function Set-FleetDashboardLookup, New-FleetDriftModel, ConvertTo-FleetDriftHtml,
    New-FleetLineSvg, New-FleetBarSvg, New-FleetHeatmapSvg, Get-FleetLocalSummary, Get-FleetSeverityLevel,
    Get-AnonLabel
