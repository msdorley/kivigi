# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - fleet drift dashboard renderer (Phase 8.2b, design 6.3.4.5,
    6.3.4.8 to 6.3.4.10).
.DESCRIPTION
    Turns a fleet aggregation (Kivigi-FleetDrift) into two artifacts:

      a model      plain data, written as fleet-drift.json
      a page       one self-contained HTML file: inline CSS, inline SVG,
                   embedded fonts, no network (6.3-R6, R11). Everything is in
                   the page without script; the one inline script, pinned by
                   the content policy, only filters, sorts and points. It
                   prints to PDF with the identity of the ANSSI report.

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
$script:TextFaults  = @{}
# Handed to the lookup in place of the English text, to see that a key is missing.
$script:NoText      = [string][char]1
$script:Invariant   = [System.Globalization.CultureInfo]::InvariantCulture

$script:PageLanguage = 'en'
$script:FleetFrameworks = @('anssi', 'nis2', 'iso27001')
$script:StateOrder = @('regressing', 'improving', 'stable', 'baseline', 'silent', 'paused', 'decommissioned')

# Brand, fonts, content policy and PDF come from the report: one identity for
# both documents. Its progress lines are not the dashboard's to print.
$ProjectRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
$script:KitWarnings = @()
function Write-Step { param([string]$m) Write-Verbose $m }
function Write-OK   { param([string]$m) Write-Verbose $m }
function Write-Warn { param([string]$m) $script:KitWarnings += $m; Write-Verbose $m }
. (Join-Path $ProjectRoot 'SCRIPTS\Compliance\Kivigi-ReportKit.ps1')

function Set-FleetDashboardLookup {
    <#
    .SYNOPSIS
        Installs the bundle lookup: a scriptblock taking (key, default) and
        returning the text in the operator's language.
    #>
    param([scriptblock]$Lookup)
    $script:LookupBlock = $Lookup
    $script:TextFaults = @{}
}

function Get-FleetTextFault {
    <#
    .SYNOPSIS
        Keys whose text was missing from the bundle, or did not hold the
        {values} the page fills in, since the lookup was installed. A page
        drawn with any of them mixes languages or shows a bare {name}.
    #>
    return @($script:TextFaults.Keys | Sort-Object)
}

function Get-TextValueNames {
    param([AllowEmptyString()][string]$Text)
    if ($Text.IndexOf('{') -lt 0) { return '' }
    return (@([regex]::Matches($Text, '\{(\w+)(?:\|[^{}]*)?\}') | ForEach-Object { $_.Groups[1].Value }) | Sort-Object -Unique) -join ','
}

function L {
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = Get-FleetText -Key $Key -Default $script:NoText
    if (-not $script:LookupBlock) { $text = $Default }
    elseif ($text -ceq $script:NoText) { $script:TextFaults[$Key] = $true; $text = $Default }
    elseif ((Get-TextValueNames $text) -cne (Get-TextValueNames $Default)) { $script:TextFaults[$Key] = $true }
    if ($Vars) {
        # {n|one form|other form}, as in Kivigi-Locale: French takes the
        # singular below 2, English for 1 only.
        foreach ($m in @([regex]::Matches($text, '\{(\w+)\|([^|{}]*)\|([^|{}]*)\}'))) {
            if (-not $Vars.ContainsKey($m.Groups[1].Value)) { continue }
            $n = [int]$Vars[$m.Groups[1].Value]
            $form = $m.Groups[3].Value
            if ($n -eq 1 -or ($n -eq 0 -and $script:PageLanguage -eq 'fr')) { $form = $m.Groups[2].Value }
            $text = $text.Replace($m.Value, $form)
        }
    }
    $text = Format-FleetTypography $text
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

function Format-FleetTypography {
    # The bundles keep the plain characters a translator types; the page gets
    # a curved apostrophe and, in French, the no-break spaces.
    param([AllowEmptyString()][string]$Text)
    if (-not $Text) { return $Text }
    $s = $Text.Replace("'", [string][char]0x2019)
    if ($script:PageLanguage -eq 'fr') { $s = [regex]::Replace($s, ' ([:;?!%])', ([string][char]0x00A0 + '$1')) }
    return $s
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

function Get-PointCount {
    param($Value)
    return [int][math]::Round([double]$Value * 100, [System.MidpointRounding]::AwayFromZero)
}

function Format-Signed {
    # +3, a real minus sign for -2, 0.
    param([int]$Number)
    if ($Number -gt 0) { return ('+' + $Number.ToString($script:Invariant)) }
    if ($Number -lt 0) { return ([string][char]0x2212 + ([math]::Abs($Number)).ToString($script:Invariant)) }
    return '0'
}

function Format-Delta {
    # A change in points, signed: "+3 pts". $null reads as a dash.
    param($Value)
    if ($null -eq $Value) { return (L 'fleetDrift.html.none' '-') }
    $n = Get-PointCount $Value
    return (L 'fleetDrift.html.points' '{s} {n|pt|pts}' @{ s = (Format-Signed $n); n = [math]::Abs($n) })
}

function ConvertFrom-ModelDate {
    param([string]$Text)
    return [datetime]::Parse($Text, $script:Invariant, [System.Globalization.DateTimeStyles]::AdjustToUniversal)
}

function Format-Day {
    # "20 juillet 2026", "20 July 2026"; -Short leaves the year out and cuts
    # the month: "20 juil.", "20 Jul".
    param($Value, [switch]$Short)
    if ($null -eq $Value -or "$Value" -eq '') { return (L 'fleetDrift.html.none' '-') }
    $d = $Value
    if ($d -isnot [datetime]) { $d = ConvertFrom-ModelDate "$Value" }
    $culture = $script:Invariant
    if ($script:PageLanguage -eq 'fr') { $culture = [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR') }
    $day = $d.Day.ToString($script:Invariant)
    if ($script:PageLanguage -eq 'fr' -and $d.Day -eq 1) { $day = '1er' }
    $form = 'MMMM yyyy'; if ($Short) { $form = 'MMM' }
    return ($day + [string][char]0x00A0 + $d.ToString($form, $culture).Replace(' ', [string][char]0x00A0))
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

function Get-RuleAction {
    # What to do, in plain words: the title of the rule's card in the command
    # guide. A rule without a card keeps its own name.
    param([Parameter(Mandatory)][string]$Rule)
    switch ($Rule) {
        'R20' { return (L 'fleetDrift.html.act.wifi' 'Secure the Wi-Fi network') }
        'R35' { return (L 'fleetDrift.html.act.windows' 'Move to a supported version of Windows') }
    }
    $t = Get-FleetText -Key "report.anssi.measures.$Rule.defect.card.t" -Default ''
    if ($t) { return $t }
    return (Get-FleetText -Key "report.anssi.rules.$Rule.name" -Default $Rule)
}

# What a defect of each rule exposes, as Kivigi ranks it. The ANSSI guide gives
# its rules no order of urgency, and the page says whose order this is.
#   3  a way into the workstation: open account, weak or missing password, open
#      share, no protection, no more updates
#   2  makes an attack go further: theft of passwords or disk, elevation,
#      interception
#   1  traces and organisation (every rule not listed)
$script:RuleRisk = @{
    R8 = 3; R9 = 3; R10 = 3; R12 = 3; R14 = 3; R17 = 3; R34 = 3; R35 = 3
    R11 = 2; R15 = 2; R20 = 2; R21 = 2; R29 = 2; R31 = 2
}

function Get-RuleRisk {
    param([Parameter(Mandatory)][string]$Rule)
    if ($script:RuleRisk.ContainsKey($Rule)) { return [int]$script:RuleRisk[$Rule] }
    return 1
}

function Get-RiskName {
    param([int]$Risk)
    switch ($Risk) {
        3 { return (L 'fleetDrift.html.risk.high' 'High risk') }
        2 { return (L 'fleetDrift.html.risk.medium' 'Medium risk') }
        default { return (L 'fleetDrift.html.risk.low' 'Limited risk') }
    }
}

function Get-ItemOrder {
    # R2 before R10, A.8.9 before A.8.10, Art21-2-a before Art21-2-b.
    param([string]$Item)
    return (($Item -split '[^0-9A-Za-z]+' | ForEach-Object {
        if ($_ -match '^\d+$') { $_.PadLeft(4, '0') } elseif ($_ -match '^([A-Za-z]+)(\d+)$') { $Matches[1] + $Matches[2].PadLeft(4, '0') } else { $_ }
    }) -join '.')
}

function Get-FleetSevereCount {
    # Machines in scope that worsened on a severity-3 measure.
    # A silent one still counts: what it lost before going quiet is lost.
    param([Parameter(Mandatory)]$Aggregation, [switch]$SilentOnly)
    $hit = @{}
    foreach ($it in $Aggregation.Items['anssi'].Values) {
        if ($it.MaxSeverity -ge 3) { foreach ($id in @($it.New) + @($it.Regressed)) { $hit[$id] = $true } }
    }
    if ($SilentOnly) { return @($Aggregation.Machines | Where-Object { $hit.ContainsKey($_.Id) -and $_.Drift.State -eq 'silent' }).Count }
    return $hit.Count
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
    $share = [double](Get-FleetSevereCount -Aggregation $Aggregation) / [double]$n
    if ($share -ge 0.20) { return 'critical' }
    if ($share -ge 0.10) { return 'actionRequired' }
    if ([int]$Aggregation.StateCounts.regressing -gt 0) { return 'advisory' }
    return 'informational'
}

function Get-MachineChangeList {
    # What moved on one machine, ANSSI measures only, worse before better.
    param($Drift, [hashtable]$Set)
    if ($null -eq $Drift.Compare) { return @() }
    $list = @()
    foreach ($c in @($Drift.Compare.Changes | Where-Object { $_.Framework -eq 'anssi' -and $_.Kind -in @('new', 'regressed', 'improved', 'resolved') })) {
        $list += [PSCustomObject]@{
            item = $c.Item; title = (Get-ItemTitle -Framework 'anssi' -Item $c.Item -Set $Set)
            from = $c.From; to = $c.To; kind = $c.Kind; worse = ($c.Kind -in @('new', 'regressed')); severity = [int]$c.Severity
        }
    }
    return @($list | Sort-Object @{ Expression = { $_.worse }; Descending = $true }, @{ Expression = { $_.severity }; Descending = $true }, @{ Expression = { Get-ItemOrder $_.item } })
}

function Get-MachineDefectList {
    # The defects its latest scan observed, whether or not they are recent.
    param($Drift, [hashtable]$Set)
    if ($null -eq $Drift.Latest) { return @() }
    $st = $Drift.Latest.Snapshot['anssi']
    return @($st.Keys | Where-Object { $st[$_] -eq 'defect' } | Sort-Object @{ Expression = { Get-RuleRisk $_ }; Descending = $true }, @{ Expression = { Get-ItemOrder $_ } } | ForEach-Object {
        [PSCustomObject]@{ item = $_; action = (Get-RuleAction $_); risk = (Get-RuleRisk $_); title = (Get-ItemTitle -Framework 'anssi' -Item $_ -Set $Set) }
    })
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
        [string]$Client = '',
        [int]$TopItems = 10
    )
    $fws = $script:FleetFrameworks
    $stateOrder = @{}
    for ($i = 0; $i -lt $script:StateOrder.Count; $i++) { $stateOrder[$script:StateOrder[$i]] = $i }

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
            changes = @(Get-MachineChangeList -Drift $d -Set $Set)
            defects = @(Get-MachineDefectList -Drift $d -Set $Set)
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
    $worsenedItems = [ordered]@{}
    foreach ($fw in $fws) {
        $list = @()
        $moved = @(Get-FleetWorsenedItems -Aggregation $Aggregation -Framework $fw)
        $worsenedItems[$fw] = @($moved | ForEach-Object { $_.Item } | Sort-Object { Get-ItemOrder $_ })
        foreach ($it in @($moved | Select-Object -First $TopItems)) {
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
    # Columns in the order of the machine list, so the two read together.
    $heatMachines = @($rows | Where-Object { $_.Drift.Status -eq 'active' -and $null -ne $_.Drift.Latest } |
        Sort-Object @{ Expression = { $stateOrder[$_.Drift.State] } }, @{ Expression = { $labels[$_.Id] } })
    $heatCols = @($heatMachines | ForEach-Object { $labels[$_.Id] })
    $heatRows = @()
    $anssiItems = $Aggregation.Items['anssi']
    foreach ($key in @($anssiItems.Keys | Sort-Object { Get-ItemOrder $_ })) {
        $it = $anssiItems[$key]
        $cells = @()
        $allClean = $true; $anyRanked = $false
        foreach ($r in $heatMachines) {
            $st = 'none'
            if ($it.Latest.ContainsKey($r.Id)) { $st = "$($it.Latest[$r.Id])" }
            if ($st -in @('partial', 'gap', 'defect')) { $allClean = $false }
            if ($st -in @('ok', 'partial', 'gap', 'defect')) { $anyRanked = $true }
            $cells += $st
        }
        if ($allClean -or -not $anyRanked) { continue }
        $heatRows += [PSCustomObject]@{ item = $key; title = (Get-ItemTitle -Framework 'anssi' -Item $key -Set $Set); cells = $cells }
    }

    # What to correct first: the defects observed today, by risk, then by the
    # number of machines. A silent machine is left out, because its state today is not known.
    $current = @($heatMachines | Where-Object { $_.Drift.State -ne 'silent' })
    $priorities = @()
    foreach ($key in @($anssiItems.Keys)) {
        $it = $anssiItems[$key]
        $on = @($current | Where-Object { $it.Latest.ContainsKey($_.Id) -and $it.Latest[$_.Id] -eq 'defect' })
        if ($on.Count -eq 0) { continue }
        $moved = @(@($it.New) + @($it.Regressed))
        $priorities += [PSCustomObject]@{
            item = $key; action = (Get-RuleAction $key); risk = (Get-RuleRisk $key); title = (Get-ItemTitle -Framework 'anssi' -Item $key -Set $Set)
            machinesWithDefect = $on.Count; machinesScanned = $current.Count
            worsened = @($on | Where-Object { $moved -contains $_.Id }).Count
            machines = @($on | ForEach-Object { $labels[$_.Id] } | Sort-Object)
        }
    }
    $priorities = @($priorities | Sort-Object @{ Expression = { $_.risk }; Descending = $true }, @{ Expression = { $_.machinesWithDefect }; Descending = $true }, @{ Expression = { $_.worsened }; Descending = $true }, @{ Expression = { Get-ItemOrder $_.item } })

    # The machines to start with: the lowest scores among those with a defect
    # that opens them to an attack.
    $exposed = @($machines | Where-Object { $_.status -eq 'active' -and $_.state -ne 'silent' } | ForEach-Object {
        [PSCustomObject]@{
            label = $_.label; score = $_.scores.anssi.latest; delta = $_.scores.anssi.delta
            defects = @($_.defects).Count; highRisk = @($_.defects | Where-Object { $_.risk -eq 3 }).Count
        }
    } | Where-Object { $_.highRisk -gt 0 } | Sort-Object @{ Expression = { $_.score } }, @{ Expression = { $_.highRisk }; Descending = $true }, @{ Expression = { $_.label } })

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
        # delta compares the same machines at both ends. Start and End are the
        # fleet as it was scanned on those dates; their difference also moves
        # when a machine joins or falls silent, so it is never called progress.
        $posture[$fw] = [PSCustomObject]@{ start = $p.Start; end = $p.End; delta = $p.SameDelta; sameStart = $p.SameStart; sameEnd = $p.SameEnd; sameMachines = [int]$p.SameMachines }
        $totals[$fw] = $Aggregation.Totals[$fw]
    }

    $shownClient = ''; if (-not $Anonymize) { $shownClient = $Client }
    $model = [PSCustomObject]@{
        schemaVersion = '1.1'
        product = 'Kivigi'
        productVersion = $ProductVersion
        generatedAt = $GeneratedAtUtc
        anonymized = [bool]$Anonymize
        client = $shownClient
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
        severeMachines = (Get-FleetSevereCount -Aggregation $Aggregation)
        severeSilent = (Get-FleetSevereCount -Aggregation $Aggregation -SilentOnly)
        priorities = $priorities
        exposed = $exposed
        posture = [PSCustomObject]$posture
        totals = [PSCustomObject]$totals
        series = [PSCustomObject]$series
        worsened = [PSCustomObject]$worsened
        worsenedItems = [PSCustomObject]$worsenedItems
        heatmap = [PSCustomObject]@{ columns = $heatCols; rows = $heatRows }
        machines = $machines
    }
    return @{ Model = $model; Mapping = $mapping }
}

# ----------------------------------------------------------------------------
# Words
# ----------------------------------------------------------------------------

function Get-FrameworkName {
    param([string]$Framework, [switch]$Short)
    if ($Short) {
        switch ($Framework) { 'anssi' { return 'ANSSI' } 'nis2' { return 'NIS2' } default { return 'ISO 27001' } }
    }
    switch ($Framework) {
        'anssi' { return (L 'fleetDrift.html.fw.anssi' 'ANSSI hygiene guide') }
        'nis2'  { return (L 'fleetDrift.html.fw.nis2' 'NIS2, Article 21') }
        default { return (L 'fleetDrift.html.fw.iso27001' 'ISO/IEC 27001, Annex A') }
    }
}

function Get-StateName {
    param([string]$State)
    switch ($State) {
        'regressing'     { return (L 'fleetDrift.html.state.regressing' 'Getting worse') }
        'improving'      { return (L 'fleetDrift.html.state.improving' 'Improving') }
        'stable'         { return (L 'fleetDrift.html.state.stable' 'Stable') }
        'baseline'       { return (L 'fleetDrift.html.state.baseline' 'First scan only') }
        'silent'         { return (L 'fleetDrift.html.state.silent' 'Silent') }
        'paused'         { return (L 'fleetDrift.html.state.paused' 'Paused') }
        'decommissioned' { return (L 'fleetDrift.html.state.decommissioned' 'Retired') }
        default          { return $State }
    }
}

function Get-CellName {
    # The report's own words. A measure only partly read, or not readable, is
    # "to complete": what was not seen is never counted as verified.
    param([string]$State)
    switch ($State) {
        'ok'      { return (L 'fleetDrift.html.cell.ok' 'Verified') }
        'partial' { return (L 'fleetDrift.html.cell.partial' 'To complete') }
        'gap'     { return (L 'fleetDrift.html.cell.gap' 'To complete, partly read') }
        'defect'  { return (L 'fleetDrift.html.cell.defect' 'Defect') }
        'blind'   { return (L 'fleetDrift.html.cell.blind' 'To complete, could not be read') }
        'hp'      { return (L 'fleetDrift.html.cell.hp' 'Out of scope') }
        default   { return (L 'fleetDrift.html.cell.none' 'No data') }
    }
}

function Get-LevelName {
    param([string]$Level)
    switch ($Level) {
        'critical'       { return (L 'fleetDrift.html.level.critical' 'Critical') }
        'actionRequired' { return (L 'fleetDrift.html.level.actionRequired' 'Action required') }
        'advisory'       { return (L 'fleetDrift.html.level.advisory' 'To watch') }
        default          { return (L 'fleetDrift.html.level.informational' 'For information') }
    }
}

function Get-ItemLabel {
    # Art21-2-i is a key, not something to read.
    param([string]$Item)
    if ($Item -match '^Art21-2-([a-z])$') { return (L 'fleetDrift.html.nis2Point' 'Point {letter}' @{ letter = $Matches[1] }) }
    return $Item
}

function Get-FleetHeadline {
    param([Parameter(Mandatory)]$Model)
    $s = $Model.fleet.states
    $n = [int]$Model.fleet.inScope
    if ([int]$Model.fleet.machines -eq 0) { return (L 'fleetDrift.html.chart.noMachines' 'No machines in the fleet yet') }
    if ([int]$s.regressing -gt 0) {
        return (L 'fleetDrift.html.headline.worse' '{n} of {total} {total|workstation|workstations} {n|is|are} getting worse.' @{ n = [int]$s.regressing; total = $n })
    }
    if ([int]$s.silent -eq $n) { return (L 'fleetDrift.html.headline.silent' 'No recent scan for this fleet.') }
    if (([int]$s.baseline + [int]$s.silent) -eq $n) { return (L 'fleetDrift.html.headline.first' 'The first scan of the fleet is in.') }
    return (L 'fleetDrift.html.headline.steady' 'No workstation is getting worse.')
}

function Get-FleetLocalSummary {
    <#
    .SYNOPSIS
        The summary written from the numbers alone: no model, no network, no
        cost, and the same words for the same fleet every time. It is always
        on the page; an AI summary, when asked for, sits below it.
    .OUTPUTS
        Array of sentences.
    #>
    param([Parameter(Mandatory)]$Model)
    $out = @()
    $f = $Model.fleet
    if ([int]$f.machines -eq 0) {
        $out += (L 'fleetDrift.html.summary.empty' 'The fleet history is empty. Run an ANSSI report on each workstation, or import report-data.json files, then build this dashboard again.')
        return $out
    }
    $s = $f.states
    $parts = @()
    if ([int]$s.improving -gt 0) { $parts += (L 'fleetDrift.html.summary.improving' '{n} {n|is improving|are improving}' @{ n = [int]$s.improving }) }
    if ([int]$s.stable -gt 0)    { $parts += (L 'fleetDrift.html.summary.stable' '{n} {n|is stable|are stable}' @{ n = [int]$s.stable }) }
    if ([int]$s.baseline -gt 0)  { $parts += (L 'fleetDrift.html.summary.baseline' '{n} {n|has|have} a first scan only' @{ n = [int]$s.baseline }) }
    if ([int]$s.silent -gt 0)    { $parts += (L 'fleetDrift.html.summary.silent' '{n} {n|has|have} not been scanned for more than {days} days' @{ n = [int]$s.silent; days = [int]$Model.window.silentDays }) }
    if ($parts.Count -gt 0) {
        $joined = $parts[0]
        if ($parts.Count -gt 1) { $joined = (@($parts[0..($parts.Count - 2)]) -join ', ') + ' ' + (L 'fleetDrift.html.and' 'and') + ' ' + $parts[$parts.Count - 1] }
        $joined = $joined.Substring(0, 1).ToUpperInvariant() + $joined.Substring(1) + '.'
        $out += $joined
    }
    $at = @($Model.exposed)
    if ($at.Count -gt 1) { $out += (L 'fleetDrift.html.summary.startTwo' 'Start with {a} and {b}.' @{ a = $at[0].label; b = $at[1].label }) }
    elseif ($at.Count -eq 1) { $out += (L 'fleetDrift.html.summary.startOne' 'Start with {a}.' @{ a = $at[0].label }) }
    return $out
}

function Get-LevelReason {
    param([Parameter(Mandatory)]$Model)
    $v = @{ n = [int]$Model.severeMachines; total = [int]$Model.fleet.inScope }
    if ([int]$Model.fleet.inScope -eq 0) { return '' }
    $also = ''
    if ([int]$Model.severeSilent -gt 0) { $also = ' ' + (L 'fleetDrift.html.reason.silent' 'Silent workstations are included.') }
    switch ($Model.level) {
        'critical'       { return ((L 'fleetDrift.html.reason.critical' '{n} of {total} workstations {n|has|have} a new serious finding. The threshold is 20%.' $v) + $also) }
        'actionRequired' { return ((L 'fleetDrift.html.reason.actionRequired' '{n} of {total} workstations {n|has|have} a new serious finding. The threshold is 10%.' $v) + $also) }
        'advisory'       { return (L 'fleetDrift.html.reason.advisory' 'Some findings are new, but serious ones stay below 10% of the workstations.') }
        default          { return (L 'fleetDrift.html.reason.informational' 'No finding got worse over the period.') }
    }
}

# ----------------------------------------------------------------------------
# Pieces. Each one has an empty state rather than an error.
# ----------------------------------------------------------------------------

function Format-Num {
    param([double]$Value)
    return ([math]::Round($Value, 1)).ToString($script:Invariant)
}

function New-FleetLineSvg {
    <#
    .SYNOPSIS
        Posture over time: one line per framework, 0 to 100 %, each named at
        its end. The axis starts at the first scan, not at an empty window.
    #>
    param([Parameter(Mandatory)]$Model)
    $w = 1120; $h = 290; $ml = 74; $mr = 190; $mt = 14; $mb = 40
    $pw = $w - $ml - $mr; $ph = $h - $mt - $mb
    $fws = $script:FleetFrameworks
    $title = ConvertTo-HtmlText (L 'fleetDrift.html.chart.lineTitle' 'Fleet posture over time, by framework')
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg class=""chart trend"" viewBox=""0 0 $w $h"" role=""img"" aria-label=""$title"" xmlns=""http://www.w3.org/2000/svg"">")

    $all = @($Model.series.anssi)
    $first = -1
    for ($i = 0; $i -lt $all.Count -and $first -lt 0; $i++) {
        foreach ($fw in $fws) { if ($null -ne @($Model.series.$fw)[$i].score) { $first = $i } }
    }
    if ($first -lt 0) {
        $msg = ConvertTo-HtmlText (L 'fleetDrift.html.chart.noData' 'No scans in this window')
        [void]$sb.Append("<text x=""$($w / 2)"" y=""$($h / 2)"" class=""empty"" text-anchor=""middle"">$msg</text></svg>")
        return $sb.ToString()
    }
    for ($g = 0; $g -le 4; $g++) {
        $y = Format-Num ($mt + $ph - ($ph * $g / 4))
        [void]$sb.Append("<line x1=""$ml"" y1=""$y"" x2=""$($ml + $pw)"" y2=""$y"" class=""grid""/>")
        [void]$sb.Append("<text x=""$($ml - 10)"" y=""$y"" dy="".35em"" text-anchor=""end"">$(ConvertTo-HtmlText (Format-Pct ($g / 4)))</text>")
    }
    $n = $all.Count - $first
    $xs = @()
    for ($i = 0; $i -lt $n; $i++) {
        if ($n -eq 1) { $xs += ($ml + $pw / 2) } else { $xs += ($ml + $pw * $i / ($n - 1)) }
    }
    # Dates counted back from the last one, six at most, so that none collide.
    $step = [int][math]::Max(1, [math]::Ceiling($n / 6))
    for ($i = $n - 1; $i -ge 0; $i -= $step) {
        $day = ConvertTo-HtmlText (Format-Day $all[$first + $i].at -Short)
        [void]$sb.Append("<text x=""$(Format-Num $xs[$i])"" y=""$($h - 8)"" text-anchor=""middle"">$day</text>")
    }
    $ends = @()
    foreach ($fw in $fws) {
        $line = @($Model.series.$fw)
        [void]$sb.Append("<g class=""l-$fw"">")
        # A gap in the data breaks the line rather than drawing through it.
        $run = @(); $lastPoint = $null
        for ($i = 0; $i -le $n; $i++) {
            $v = $null; if ($i -lt $n) { $v = $line[$first + $i].score }
            if ($null -ne $v) {
                $lastPoint = @($xs[$i], ($mt + $ph - $ph * [double]$v), $v)
                $run += ((Format-Num $lastPoint[0]) + ',' + (Format-Num $lastPoint[1]))
                continue
            }
            if ($run.Count -gt 1) { [void]$sb.Append("<polyline class=""ln"" points=""$($run -join ' ')""/>") }
            elseif ($run.Count -eq 1) { $c = $run[0].Split(','); [void]$sb.Append("<circle class=""end"" cx=""$($c[0])"" cy=""$($c[1])"" r=""5""/>") }
            $run = @()
        }
        if ($null -ne $lastPoint) {
            [void]$sb.Append("<circle class=""end"" cx=""$(Format-Num $lastPoint[0])"" cy=""$(Format-Num $lastPoint[1])"" r=""6""/>")
            $ends += [PSCustomObject]@{ Fw = $fw; X = $lastPoint[0]; Y = [double]$lastPoint[1]; Text = (Format-Pct $lastPoint[2]) }
        }
        [void]$sb.Append('</g>')
    }
    # Names at the end of the lines, pushed apart when two lines end together.
    $gap = 27
    $ends = @($ends | Sort-Object Y)
    for ($i = 1; $i -lt $ends.Count; $i++) { if (($ends[$i].Y - $ends[$i - 1].Y) -lt $gap) { $ends[$i].Y = $ends[$i - 1].Y + $gap } }
    if ($ends.Count -gt 0) {
        $over = $ends[$ends.Count - 1].Y - ($mt + $ph)
        if ($over -gt 0) {
            $ends[$ends.Count - 1].Y -= $over
            for ($i = $ends.Count - 2; $i -ge 0; $i--) { if (($ends[$i + 1].Y - $ends[$i].Y) -lt $gap) { $ends[$i].Y = $ends[$i + 1].Y - $gap } }
        }
    }
    foreach ($e in $ends) {
        [void]$sb.Append("<g class=""l-$($e.Fw)""><text class=""lab"" x=""$(Format-Num ($e.X + 16))"" y=""$(Format-Num $e.Y)"" dy="".35em""><tspan>$(ConvertTo-HtmlText $e.Text)</tspan> $(Get-FrameworkName $e.Fw -Short)</text></g>")
    }
    [void]$sb.Append("<line class=""cross"" x1=""0"" x2=""0"" y1=""$mt"" y2=""$($mt + $ph)""/>")
    # One invisible target per date: the words the pointer, and a reader
    # without one, gets for it.
    for ($i = 0; $i -lt $n; $i++) {
        $k = $first + $i
        $lines = @((Format-Day $all[$k].at))
        foreach ($fw in $fws) { $lines += ((Get-FrameworkName $fw -Short) + ' ' + (Format-Pct @($Model.series.$fw)[$k].score)) }
        $lines += (L 'fleetDrift.html.chart.scanned' '{n} {n|workstation|workstations}' @{ n = [int]$all[$k].machines })
        $slot = $pw; if ($n -gt 1) { $slot = $pw / ($n - 1) }
        [void]$sb.Append("<rect class=""pt"" data-x=""$(Format-Num $xs[$i])"" x=""$(Format-Num ($xs[$i] - $slot / 2))"" y=""$mt"" width=""$(Format-Num $slot)"" height=""$ph"" fill=""none""><title>$(ConvertTo-HtmlText ($lines -join "`n"))</title></rect>")
    }
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

function Get-FleetStatesHtml {
    # The fleet in one strip, then the same states as figures. On screen the
    # figures filter the list below.
    param([Parameter(Mandatory)]$Model)
    $strip = ''; $btn = ''
    foreach ($s in $script:StateOrder) {
        $v = [int]$Model.fleet.states.$s
        if ($v -eq 0) { continue }
        $strip += "<i class=""s-$s"" style=""flex:$v""></i>"
        $btn += "<button type=""button"" data-show=""$s"" aria-pressed=""false""><b>$v</b><span><i class=""dot s-$s""></i>$(ConvertTo-HtmlText (Get-StateName $s))</span></button>"
    }
    return "<div class=""strip"" aria-hidden=""true"">$strip</div><div class=""states"">$btn</div>"
}

function Get-RuleListHtml {
    param([object[]]$Items, [string]$Title, [switch]$Moves)
    # A defect reads as what to do; a change reads as the rule that moved.
    if (@($Items).Count -eq 0) { return '' }
    $h = "<div><h3>$(ConvertTo-HtmlText $Title)</h3><ul>"
    foreach ($c in $Items) {
        $t = $c.title; if (-not $Moves) { $t = $c.action }
        $h += "<li><span class=""rid"">$(ConvertTo-HtmlText $c.item)</span><span>$(ConvertTo-HtmlText (Format-FleetTypography $t))"
        if (-not $Moves) { $h += "<small>$(ConvertTo-HtmlText (Get-RiskName $c.risk))</small>" }
        if ($Moves) { $h += "<small>$(ConvertTo-HtmlText (Get-CellName $c.from))<i class=""ar""></i><span class=""vh""> $(ConvertTo-HtmlText (L 'fleetDrift.html.then' 'then')) </span>$(ConvertTo-HtmlText (Get-CellName $c.to))</small>" }
        $h += '</span></li>'
    }
    return ($h + '</ul></div>')
}

function Get-MachineRowHtml {
    param([Parameter(Mandatory)]$Machine, [bool]$Anonymized)
    $m = $Machine
    $name = ConvertTo-HtmlText $m.label
    $last = Format-Day $m.lastScan
    $known = $m.state -notin @('silent', 'paused', 'decommissioned')
    $c = $m.anssiChanges
    $worse = [int]$c.new + [int]$c.regressed
    $better = [int]$c.resolved + [int]$c.improved
    $iso = ''; if ($m.lastScan) { $iso = "$($m.lastScan)".Substring(0, 10) }

    $attr = "data-state=""$($m.state)"" data-word=""$(ConvertTo-HtmlText (Get-StateName $m.state))"" data-name=""$name"" data-last=""$iso"" data-worse=""$worse"" data-better=""$better"""
    $trk = ''; $now = ''; $dl = ''
    foreach ($fw in $script:FleetFrameworks) {
        $sc = $m.scores.$fw
        $a = ''; $d = ''
        if ($null -ne $sc.latest) { $a = (Get-PointCount $sc.latest).ToString($script:Invariant) }
        if ($null -ne $sc.delta)  { $d = (Get-PointCount $sc.delta).ToString($script:Invariant) }
        $attr += " data-score-$fw=""$a"" data-delta-$fw=""$d"""
        $inner = ''
        if ($null -ne $sc.latest) {
            $to = [double]$sc.latest * 100
            if ($null -ne $sc.delta -and $d -ne '0') {
                $from = [double]$sc.baseline * 100
                $cls = ''; if ($to -lt $from) { $cls = ' class="dn"' }
                $inner += "<u$cls style=""left:$(Format-Num ([math]::Min($from, $to)))%;width:$(Format-Num ([math]::Abs($to - $from)))%""></u><em style=""left:$(Format-Num $from)%""></em>"
            }
            $inner += "<i style=""left:$(Format-Num $to)%""></i>"
        }
        $trk += "<span class=""fw fw-$fw""><span class=""trk"" style=""display:block"" aria-hidden=""true"">$inner</span></span>"
        $now += "<span class=""fw fw-$fw"">$(ConvertTo-HtmlText (Format-Pct $sc.latest))</span>"
        $txt = Format-Delta $sc.delta
        $dl += "<span class=""fw fw-$fw"">$(ConvertTo-HtmlText $txt)</span>"
    }
    $chg = ConvertTo-HtmlText (L 'fleetDrift.html.none' '-')
    if ($null -ne $m.baselineScan -and $m.state -ne 'baseline' -and $null -ne $m.scores.anssi.delta) {
        $chg = ConvertTo-HtmlText (L 'fleetDrift.html.unchanged' 'No change')
        if (($worse + $better) -gt 0) {
            $chg = (ConvertTo-HtmlText (L 'fleetDrift.html.worse' '{n} worse' @{ n = $worse })) + '<br> ' + (ConvertTo-HtmlText (L 'fleetDrift.html.better' '{n} better' @{ n = $better }))
        }
    }
    # "Getting worse" beside a score that held asks for a word.
    $why = ''
    if ($m.state -eq 'regressing' -and $better -gt 0 -and $null -ne $m.scores.anssi.delta -and [double]$m.scores.anssi.delta -ge 0) {
        $why = "<small>$(ConvertTo-HtmlText (L 'fleetDrift.html.offset' 'score held'))</small>"
    }
    $off = ''; if (-not $known) { $off = ' off' }
    $html = "<details class=""s-$($m.state)$off"" $attr><summary class=""mr""><span class=""nm""><b>$name</b><small>$(ConvertTo-HtmlText $last)</small></span>"
    $html += "<span class=""st""><i class=""dot""></i><span>$(ConvertTo-HtmlText (Get-StateName $m.state))$why</span></span><span class=""tr"">$trk</span>"
    $html += "<span class=""now r"">$now</span><span class=""dl r"">$dl</span><span class=""chg r"">$chg</span><i class=""chev cv""></i></summary><div class=""md"">"

    $moves = @($m.changes)
    $html += Get-RuleListHtml -Items @($moves | Where-Object { $_.worse }) -Title (L 'fleetDrift.html.detail.worse' 'Got worse over the period') -Moves
    $html += Get-RuleListHtml -Items @($moves | Where-Object { -not $_.worse }) -Title (L 'fleetDrift.html.detail.better' 'Got better over the period') -Moves
    $defTitle = L 'fleetDrift.html.detail.defects' 'Defects at the last scan'
    if (@($m.defects).Count -gt 0) { $html += Get-RuleListHtml -Items @($m.defects) -Title $defTitle }
    elseif ($m.lastScan) { $html += "<div><h3>$(ConvertTo-HtmlText $defTitle)</h3><ul><li style=""display:block"">$(ConvertTo-HtmlText (L 'fleetDrift.html.detail.noDefect' 'None observed.'))</li></ul></div>" }
    $ids = L 'fleetDrift.html.detail.scans' '{n} {n|scan|scans} in the period' @{ n = [int]$m.scansInWindow }
    if ($m.baselineScan -and $m.state -ne 'baseline') { $ids += ', ' + (L 'fleetDrift.html.detail.since' 'compared with the scan of {date}' @{ date = (Format-Day $m.baselineScan) }) }
    $ids += '.'
    if (-not $Anonymized -and (@($m.PSObject.Properties.Name) -contains 'machineId') -and "$($m.machineId)".Length -ge 12) {
        $ids += ' ' + (L 'fleetDrift.html.detail.id' 'Identifier {id}.' @{ id = $m.machineId.Substring(0, 12) })
    }
    return ($html + "<p class=""ids"">$(ConvertTo-HtmlText $ids)</p></div></details>")
}

function New-FleetMatrixHtml {
    <#
    .SYNOPSIS
        ANSSI measure x machine, latest state, for the measures not verified
        on every machine in scope. Thirty machines to a table, so that it
        still reads on paper.
    #>
    param([Parameter(Mandatory)]$Model, [int]$MaxColumns = 90, [int]$PerTable = 30)
    $cols = @($Model.heatmap.columns)
    $rows = @($Model.heatmap.rows)
    $total = $cols.Count
    if ($total -gt $MaxColumns) { $cols = @($cols | Select-Object -First $MaxColumns) }
    if ($rows.Count -eq 0 -or $cols.Count -eq 0) {
        return "<p class=""empty"">$(ConvertTo-HtmlText (L 'fleetDrift.html.chart.heatEmpty' 'Nothing to show: no rule read on these workstations is in defect or left to complete.'))</p>"
    }
    $class = @{ ok = 'o'; partial = 'p'; gap = 'p'; blind = 'p'; defect = 'd' }
    $word = @{}
    foreach ($s in @('ok', 'partial', 'gap', 'defect', 'blind', 'hp', 'none')) { $word[$s] = ConvertTo-HtmlText (Get-CellName $s) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<div class="key">')
    foreach ($s in @('defect', 'partial', 'ok', 'hp')) { [void]$sb.Append("<span><i class=""sw $($class[$s])""></i>$($word[$s])</span>") }
    [void]$sb.Append("<label class=""js-only""><input type=""checkbox"" id=""only""> $(ConvertTo-HtmlText (L 'fleetDrift.html.matrix.only' 'Only rules with a defect'))</label></div>")
    $caption = ConvertTo-HtmlText (L 'fleetDrift.html.chart.heatTitle' 'Latest state of each ANSSI rule on each workstation')
    [void]$sb.Append('<div class="mx">')
    for ($at = 0; $at -lt $cols.Count; $at += $PerTable) {
        $to = [math]::Min($at + $PerTable, $cols.Count) - 1
        # A small fleet gives its spare width to the names of the rules.
        $few = ''; if ($cols.Count -le 14) { $few = ' class="few"' }
        [void]$sb.Append("<table$few><caption class=""vh"">$caption</caption><colgroup><col class=""c0""><col class=""c"" span=""$($to - $at + 1)""></colgroup><thead><tr><th class=""c0"" scope=""col"">$(ConvertTo-HtmlText (L 'fleetDrift.html.col.rule' 'Rule'))</th>")
        for ($c = $at; $c -le $to; $c++) { [void]$sb.Append("<th scope=""col""><button type=""button"">$(ConvertTo-HtmlText $cols[$c])</button></th>") }
        [void]$sb.Append('</tr></thead><tbody>')
        foreach ($row in $rows) {
            $cells = @($row.cells)
            $hd = ''; if ($cells -contains 'defect') { $hd = ' class="hd"' }
            $t = ConvertTo-HtmlText (Format-FleetTypography $row.title)
            [void]$sb.Append("<tr$hd><th scope=""row"" title=""$t""><span class=""rid"">$(ConvertTo-HtmlText $row.item)</span> <span class=""t"">$t</span></th>")
            for ($c = $at; $c -le $to; $c++) {
                $st = 'none'; if ($c -lt $cells.Count -and $word.ContainsKey("$($cells[$c])")) { $st = "$($cells[$c])" }
                [void]$sb.Append("<td class=""$($class[$st])""><span class=""vh"">$($word[$st])</span></td>")
            }
            [void]$sb.Append('</tr>')
        }
        [void]$sb.Append('</tbody></table>')
    }
    [void]$sb.Append('</div>')
    if ($total -gt $cols.Count) {
        [void]$sb.Append("<p class=""note"">$(ConvertTo-HtmlText (L 'fleetDrift.html.chart.heatCapped' 'The first {shown} of {total} workstations are shown; the full list is in fleet-drift.json.' @{ shown = $cols.Count; total = $total }))</p>")
    }
    return $sb.ToString()
}

# ----------------------------------------------------------------------------
# Page
# ----------------------------------------------------------------------------

function Format-MachineNames {
    param([object[]]$Names, [int]$Max = 6)
    # HTML: a name never breaks at its hyphen.
    $n = @($Names | ForEach-Object { '<span class="nw">' + (ConvertTo-HtmlText $_) + '</span>' })
    if ($n.Count -le $Max) { return ($n -join ', ') }
    return ((@($n | Select-Object -First $Max) -join ', ') + ' ' + (L 'fleetDrift.html.more' 'and {n} more' @{ n = ($n.Count - $Max) }))
}

function ConvertTo-FleetDriftHtml {
    <#
    .SYNOPSIS
        The page, from the model. Self-contained: no external resource.
    .PARAMETER AiSummary
        Optional text shown below the local summary (8.2c).
    .PARAMETER ConfigDir
        Where brand.json is. Default: this copy of the toolkit.
    #>
    param(
        [Parameter(Mandatory)]$Model,
        [string]$Language = 'en',
        [string]$AiSummary = '',
        [string]$AiNote = '',
        [string]$ConfigDir = ''
    )
    $script:PageLanguage = 'en'; if ($Language -eq 'fr') { $script:PageLanguage = 'fr' }
    if (-not $ConfigDir) { $ConfigDir = Join-Path $ProjectRoot 'CONFIG' }
    $e = { param($t) ConvertTo-HtmlText $t }
    $fws = $script:FleetFrameworks
    $brand = Get-BrandProfile -ConfigDir $ConfigDir
    $tones = Get-BrandTones $brand.SealColor
    $soft = $tones.On; $lineOn = $tones.On
    if ($tones.Dark) { $soft = Get-Tone $brand.SealColor 0.86 0.8; $lineOn = Get-Tone $brand.SealColor 0.38 0.9 }
    $title = L 'fleetDrift.html.title' 'Fleet dashboard'
    $brandName = ConvertTo-HtmlText $brand.ProductName
    $empty = ([int]$Model.fleet.machines -eq 0)
    $start = Format-Day $Model.window.start
    $end = Format-Day $Model.window.end
    $sb = New-Object System.Text.StringBuilder

    # --- bar ---
    [void]$sb.Append("<div class=""bar""><div class=""w""><div class=""brand"">$(Get-BrandMark -Brand $brand -Size 32)$brandName</div><nav aria-label=""$(& $e (L 'fleetDrift.html.nav.label' 'Sections'))"">")
    $links = @(
        @('first', (L 'fleetDrift.html.nav.first' 'Priorities')), @('machines', (L 'fleetDrift.html.nav.machines' 'Workstations')),
        @('trend', (L 'fleetDrift.html.nav.trend' 'Trend')), @('rules', (L 'fleetDrift.html.nav.rules' 'Rules')), @('changes', (L 'fleetDrift.html.nav.changes' 'Changes')))
    if ($empty) { $links = @() }
    foreach ($a in $links) {
        [void]$sb.Append("<a href=""#$($a[0])"">$(& $e $a[1])</a>")
    }
    [void]$sb.Append("</nav><div class=""seg js-only"" role=""group"" aria-label=""$(& $e (L 'fleetDrift.html.fw.label' 'Framework'))"">")
    foreach ($fw in $fws) { [void]$sb.Append("<button type=""button"" data-setfw=""$fw"" aria-pressed=""$(([string]($fw -eq 'anssi')).ToLowerInvariant())"">$(Get-FrameworkName $fw -Short)</button>") }
    [void]$sb.Append("</div><button type=""button"" class=""btn js-only"" id=""print"">$(& $e (L 'fleetDrift.html.print' 'Print'))</button></div></div>")

    # --- opening ---
    $kick = L 'fleetDrift.html.window' '{start} to {end}' @{ start = $start; end = $end }
    if ($Model.client) { $kick = "$($Model.client)" + ' ' + [string][char]0x00B7 + ' ' + $kick }
    elseif ($Model.anonymized) { $kick = (L 'fleetDrift.html.anonymized' 'Anonymised version') + ' ' + [string][char]0x00B7 + ' ' + $kick }
    [void]$sb.Append("<header class=""hero""><div class=""w""><div class=""pb""><div class=""brand"">$(Get-BrandMark -Brand $brand -Size 30 -Inverse $true)$brandName</div><span>$(& $e $title)</span></div>")
    [void]$sb.Append("<div class=""say""><p class=""kick"">$(& $e $kick)</p><h1>$(& $e (Get-FleetHeadline -Model $Model))</h1>")
    $lead = & $e (@(Get-FleetLocalSummary -Model $Model) -join ' ')
    foreach ($x in @($Model.exposed | Select-Object -First 2)) { $t = & $e $x.label; $lead = $lead.Replace($t, "<span class=""nw"">$t</span>") }
    [void]$sb.Append("<p class=""lead"">$lead</p>")
    $reason = Get-LevelReason -Model $Model
    if ($reason) { [void]$sb.Append("<p class=""lvl""><b class=""$($Model.level)"">$(& $e (Get-LevelName $Model.level))</b><span>$(& $e $reason)</span></p>") }
    [void]$sb.Append('</div><div>')
    # One score speaks for the page, the chosen framework's; the others follow.
    $fig = @{}
    foreach ($fw in $fws) {
        $p = $Model.posture.$fw
        $same = L 'fleetDrift.html.noCompare' 'Nothing to compare yet'
        if ($null -ne $p.delta) { $same = L 'fleetDrift.html.same' '{delta} on {n} comparable {n|workstation|workstations}' @{ delta = (Format-Delta $p.delta); n = [int]$p.sameMachines } }
        if ($null -ne $p.delta -and (Get-PointCount $p.delta) -eq 0) { $same = L 'fleetDrift.html.sameHeld' 'Unchanged on {n} comparable {n|workstation|workstations}' @{ n = [int]$p.sameMachines } }
        $fig[$fw] = "<span>$(& $e (Get-FrameworkName $fw))</span><b>$(& $e (Format-Pct $p.end))</b><small>$(& $e $same)</small></div>"
    }
    foreach ($fw in $fws) {
        if ($empty) { break }
        [void]$sb.Append("<div class=""fw fw-$fw""><div class=""fig main"">$($fig[$fw])")
        foreach ($o in $fws) { if ($o -ne $fw) { [void]$sb.Append("<div class=""fig"">$($fig[$o])") } }
        [void]$sb.Append('</div>')
    }
    [void]$sb.Append('</div></div></header><main class="w">')

    if ($AiSummary -or $AiNote) {
        [void]$sb.Append("<section><h2>$(& $e (L 'fleetDrift.html.h.aiSummary' 'Written summary'))</h2>")
        if ($AiSummary) { [void]$sb.Append("<div class=""ai"">$(& $e $AiSummary)</div>") }
        if ($AiNote) { [void]$sb.Append("<p class=""note"">$(& $e $AiNote)</p>") }
        [void]$sb.Append('</section>')
    }

    # An empty fleet gets the opening, which says what to do, and the method.
    # "No defect" about nobody would be a claim nothing supports.
    if (-not $empty) {
    # --- what to correct first ---
    [void]$sb.Append("<section id=""first""><h2>$(& $e (L 'fleetDrift.html.h.first' 'What to correct first'))</h2>")
    $top = @($Model.priorities | Select-Object -First 5)
    $recent = [int]$Model.fleet.inScope - [int]$Model.fleet.states.silent
    if ($recent -le 0) {
        [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.noneRecent' 'No workstation has a recent scan: what to correct today is not known.'))</p>")
    } elseif ($top.Count -eq 0) {
        [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.noDefects' 'No defect was observed on the workstations scanned recently.'))</p>")
    } else {
        # Ten in the headline and eight here: say where the two went.
        $quiet = ''; if ([int]$Model.fleet.states.silent -gt 0) { $quiet = ' ' + (L 'fleetDrift.html.sub.notSilent' 'Silent workstations are not counted here.') }
        $at = @($Model.exposed | Select-Object -First 3)
        if ($at.Count -gt 0 -and $recent -gt 1) {
            [void]$sb.Append("<h3 class=""lead3"">$(& $e (L 'fleetDrift.html.h.exposed' 'The workstations to start with'))</h3><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.exposed' 'The lowest ANSSI scores among those with a high-risk defect.'))</p><div class=""exp"">")
            foreach ($x in $at) {
                $d = ''; if ($null -ne $x.delta -and (Get-PointCount $x.delta) -ne 0) { $d = "<small>$(& $e (Format-Delta $x.delta))</small>" }
                $of = L 'fleetDrift.html.exposedOf' '{total} {total|defect|defects}, {n} at high risk' @{ total = [int]$x.defects; n = [int]$x.highRisk }
                [void]$sb.Append("<button type=""button"" data-open=""$(& $e $x.label)""><strong>$(& $e $x.label)</strong><b>$(& $e (Format-Pct $x.score))$d</b><span>$(& $e $of)</span></button>")
            }
            [void]$sb.Append('</div>')
        }
        [void]$sb.Append("<h3 class=""lead3"">$(& $e (L 'fleetDrift.html.h.actions' 'The corrections, by risk'))</h3><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.first' 'Order set by Kivigi: first what opens a workstation to an attack, then what makes it worse, then traces and organisation. At equal risk, what affects the most workstations.'))$(& $e $quiet)</p><ol class=""rows"">")
        foreach ($it in $top) {
            $n = [int]$it.machinesWithDefect; $all = [int]$it.machinesScanned
            $cells = ''
            # Past forty workstations a cell each would be a hairline.
            if ($all -le 40) { for ($i = 0; $i -lt $all; $i++) { $on = ''; if ($i -lt $n) { $on = ' class="on"' }; $cells += "<i$on></i>" } }
            else { $cells = "<i class=""on"" style=""flex:$n""></i><i style=""flex:$($all - $n)""></i>" }
            $cnt = L 'fleetDrift.html.onMachines' '{n} of {total} workstations' @{ n = $n; total = $all }
            $new = ''; if ([int]$it.worsened -gt 0) { $new = '<span class="nw"> ' + (& $e (L 'fleetDrift.html.newOn' '{n} new' @{ n = [int]$it.worsened })) + '</span>' }
            [void]$sb.Append("<li><div><h3>$(& $e (Format-FleetTypography $it.action))</h3><p><b class=""k$($it.risk)"">$(& $e (Get-RiskName $it.risk))</b> <span class=""nw ref"">$(& $e (L 'fleetDrift.html.ruleRef' 'ANSSI rule {item}' @{ item = $it.item }))</span> $(Format-MachineNames $it.machines)</p></div><div class=""cnt""><b>$(& $e $cnt)</b>$new<div class=""cells"" aria-hidden=""true"">$cells</div></div></li>")
        }
        [void]$sb.Append('</ol>')
        $rest = @($Model.priorities).Count - $top.Count
        if ($rest -gt 0) { [void]$sb.Append("<p class=""note""><a href=""#rules"">$(& $e (L 'fleetDrift.html.restFirst' '{n} other {n|defect is|defects are} in the rule by rule grid.' @{ n = $rest }))</a></p>") }
    }
    [void]$sb.Append('</section>')

    # --- workstations ---
    [void]$sb.Append("<section id=""machines"" class=""pg""><h2>$(& $e (L 'fleetDrift.html.h.machines' 'Workstation by workstation'))</h2>")
    if (@($Model.machines).Count -gt 0) {
        [void]$sb.Append("<p class=""sub"">$(& $e (L 'fleetDrift.html.sub.machines' 'The hollow circle is the score at the start of the period, the solid one the score at the last scan. A workstation is getting worse as soon as one rule does, even if its score holds.'))</p>")
        [void]$sb.Append((Get-FleetStatesHtml -Model $Model))
        $head = @((L 'fleetDrift.html.col.machine' 'Workstation'), (L 'fleetDrift.html.col.state' 'State'), (L 'fleetDrift.html.col.lastScan' 'Last scan'))
        foreach ($fw in $fws) { $head += ((Get-FrameworkName $fw -Short) + ' (%)'); $head += ((Get-FrameworkName $fw -Short) + ' (' + (L 'fleetDrift.html.col.points' 'change, points') + ')') }
        $head += (L 'fleetDrift.html.col.worse' 'Rules worse'); $head += (L 'fleetDrift.html.col.better' 'Rules better')
        [void]$sb.Append("<div class=""tools js-only""><label class=""vh"" for=""q"">$(& $e (L 'fleetDrift.html.find' 'Find a workstation'))</label><input id=""q"" type=""search"" placeholder=""$(& $e (L 'fleetDrift.html.find' 'Find a workstation'))"" autocomplete=""off"">")
        [void]$sb.Append("<label>$(& $e (L 'fleetDrift.html.sort.label' 'Sort by')) <select id=""by""><option value=""state"">$(& $e (L 'fleetDrift.html.sort.state' 'state'))</option><option value=""score"">$(& $e (L 'fleetDrift.html.sort.score' 'lowest score'))</option><option value=""delta"">$(& $e (L 'fleetDrift.html.sort.delta' 'largest drop'))</option><option value=""last"">$(& $e (L 'fleetDrift.html.sort.last' 'oldest scan'))</option><option value=""name"">$(& $e (L 'fleetDrift.html.sort.name' 'name'))</option></select></label>")
        [void]$sb.Append("<output id=""count"" aria-live=""polite"" data-t=""$(& $e (L 'fleetDrift.html.shown' '{n} of {total} shown'))""></output>")
        [void]$sb.Append("<button type=""button"" class=""btn"" id=""csv"" data-file=""fleet-drift.csv"" data-head=""$(& $e ($head -join '|'))"">$(& $e (L 'fleetDrift.html.csv' 'Export for Excel'))</button></div>")
        [void]$sb.Append("<div class=""ml""><div class=""mr mh"" aria-hidden=""true""><span>$(& $e $head[0])</span><span>$(& $e $head[1])</span><span class=""ax""><span>$(& $e (Format-Pct 0))</span><span>$(& $e (Format-Pct 0.5))</span><span>$(& $e (Format-Pct 1))</span></span><span class=""r"">$(& $e (L 'fleetDrift.html.col.score' 'Score'))</span><span class=""r"">$(& $e (L 'fleetDrift.html.col.change' 'Change'))</span><span class=""r"">$(& $e (L 'fleetDrift.html.col.rules' 'ANSSI rules'))</span><span class=""cv""></span></div><div id=""list"">")
        foreach ($m in @($Model.machines)) { [void]$sb.Append((Get-MachineRowHtml -Machine $m -Anonymized ([bool]$Model.anonymized))) }
        [void]$sb.Append("</div><p class=""empty"" id=""nil"" hidden>$(& $e (L 'fleetDrift.html.noMatch' 'No workstation matches.'))</p></div>")
    }
    [void]$sb.Append('</section>')

    # --- trend ---
    [void]$sb.Append("<section id=""trend""><h2>$(& $e (L 'fleetDrift.html.h.posture' 'The fleet over time'))</h2><div class=""plot"">$(New-FleetLineSvg -Model $Model)</div>")
    [void]$sb.Append("<p class=""note"">$(& $e (L 'fleetDrift.html.note.posture' 'Average score of the workstations with a recent scan on each date. The line also moves when a workstation joins or goes silent; the change at the top of the page does not.'))</p></section>")

    # --- rules x workstations ---
    [void]$sb.Append("<section id=""rules"" class=""pg""><h2>$(& $e (L 'fleetDrift.html.h.heatmap' 'Rule by rule, across the fleet'))</h2><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.rules' 'State at the last scan. Rules verified on every workstation, or that no workstation can show, are left out.'))</p>$(New-FleetMatrixHtml -Model $Model)</section>")

    # --- what got worse ---
    [void]$sb.Append("<section id=""changes"" class=""pg""><h2>$(& $e (L 'fleetDrift.html.h.worsened' 'What got worse over the period'))</h2><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.worsened' 'Between the two scans compared on each workstation, silent ones included.'))</p><div>")
    $compared = @($Model.machines | Where-Object { $null -ne $_.scores.anssi.delta -or $null -ne $_.scores.nis2.delta -or $null -ne $_.scores.iso27001.delta }).Count
    foreach ($fw in $fws) {
        $list = @($Model.worsened.$fw)
        [void]$sb.Append("<div class=""fw fw-$fw""><h3 class=""fwh"">$(& $e (Get-FrameworkName $fw))</h3>")
        if ($compared -eq 0) { [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.noCompare' 'Nothing to compare yet')).</p></div>"); continue }
        if ($list.Count -eq 0) { [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.nothingWorsened' 'Nothing got worse over the period.'))</p></div>"); continue }
        [void]$sb.Append('<ul class="rows fwr">')
        foreach ($it in $list) {
            $cnt = (L 'fleetDrift.html.worseOn' 'Worse on {n} {n|workstation|workstations}' @{ n = [int]$it.worsened })
            [void]$sb.Append("<li><span class=""rid"">$(& $e (Get-ItemLabel $it.item))</span><h3>$(& $e (Format-FleetTypography $it.title))</h3><div class=""cnt""><b>$(& $e $cnt)</b><p>$(Format-MachineNames $it.machines)</p></div></li>")
        }
        [void]$sb.Append('</ul>')
        $hid = @($Model.worsenedItems.$fw).Count - $list.Count
        if ($hid -gt 0) { [void]$sb.Append("<p class=""note"">$(& $e (L 'fleetDrift.html.restWorse' 'And {n} more, on fewer workstations.' @{ n = $hid }))</p>") }
        # On paper there is no switch: the two other readings of the same
        # changes, in one line each.
        [void]$sb.Append('<dl class="also">')
        foreach ($o in $fws) {
            if ($o -eq $fw) { continue }
            $ol = @($Model.worsenedItems.$o)
            $txt = L 'fleetDrift.html.nothingWorsened' 'Nothing got worse over the period.'
            if ($ol.Count -gt 0) {
                $txt = (@($ol | ForEach-Object { Get-ItemLabel $_ }) -join ', ')
            }
            [void]$sb.Append("<div><dt>$(& $e (L 'fleetDrift.html.alsoIn' 'Also worse under {name}' @{ name = (Get-FrameworkName $o) }))</dt><dd>$(& $e $txt)</dd></div>")
        }
        [void]$sb.Append('</dl></div>')
    }
    [void]$sb.Append('</div></section>')

    }

    # --- method ---
    [void]$sb.Append("<section id=""method""><h2>$(& $e (L 'fleetDrift.html.h.method' 'How to read this page'))</h2><div class=""how"">")
    foreach ($t in @(
        @((L 'fleetDrift.html.method.scoresTitle' 'The scores'), (L 'fleetDrift.html.method.scores' 'ANSSI: the share of the rules readable on a workstation that were found verified. NIS2 and ISO: the share of the points covered where nothing was found, through the Kivigi cross-reference. What could not be read is left out of the score, never counted as a failure.')),
        @((L 'fleetDrift.html.method.baselineTitle' 'The comparison'), (L 'fleetDrift.html.method.baseline' 'The last scan of each workstation is compared with its last scan before the period, or with its first scan in the period.')),
        @((L 'fleetDrift.html.method.statesTitle' 'The states'), (L 'fleetDrift.html.method.states' 'Getting worse: at least one finding is new or more serious, even if others improved. Silent: no scan for more than {days} days. Paused and retired workstations are listed but count in no score.' @{ days = [int]$Model.window.silentDays })),
        @((L 'fleetDrift.html.method.disclaimerTitle' 'The limits'), (L 'fleetDrift.html.method.disclaimer' 'This page shows a technical posture, read on each workstation. It is not a statement of compliance with NIS2 or ISO/IEC 27001, which also cover organisation, processes and evidence that a workstation does not show.')))) {
        [void]$sb.Append("<div><h3>$(& $e $t[0])</h3><p>$(& $e $t[1])</p></div>")
    }
    [void]$sb.Append('</div></section></main>')
    $made = ''; if ($Model.generatedAt) { $made = L 'fleetDrift.html.generated' 'Generated on {date}' @{ date = (Format-Day $Model.generatedAt) } }
    $foot = (ConvertTo-HtmlText "$($Model.productVersion)")
    [void]$sb.Append("<footer><div class=""w"">$(Get-BrandMark -Brand $brand -Size 28 -Inverse $true)<span><b>$brandName</b> $foot</span><span>$(& $e $made)</span></div></footer>")

    # --- into the template ---
    $tpl = [System.IO.File]::ReadAllText((Join-Path $ProjectRoot 'SCRIPTS\Templates\fleet-dashboard.html'))
    # The policy pins the script by its hash, which a browser computes on LF.
    $tpl = $tpl.Replace("`r`n", "`n")
    $left = (@("$($brand.ProductName) $($Model.productVersion)".Trim(), $title, "$($Model.client)") | Where-Object { $_ }) -join (' ' + [string][char]0x00B7 + ' ')
    # Inside a CSS string, every character that is not plain is escaped.
    $left = [regex]::Replace($left, '[^A-Za-z0-9 .]', { param($m) '\' + ([int][char]$m.Value).ToString('X6') + ' ' })
    $mark = Get-BrandMark -Brand $brand -Size 32
    $icon = 'data:,'
    if ($mark) { $icon = 'data:image/svg+xml,' + [uri]::EscapeDataString($mark.Replace('<svg ', '<svg xmlns="http://www.w3.org/2000/svg" ')) }
    $tokens = [ordered]@{
        LANG = $script:PageLanguage; TITLE = (& $e ((@($title, "$($Model.client)") | Where-Object { $_ }) -join ', ')); FAVICON = $icon
        SEAL = $brand.SealColor; ON = $tones.On; ACCENT = $tones.Accent; SOFT = $soft; LINK = $tones.Link; LINE_ON = $lineOn
        PRINT_LEFT = $left; FONTS = (Get-FontFaceCss -FontDir (Join-Path $ProjectRoot 'ASSETS\fonts') -Only @('inter-400-normal', 'inter-500-normal', 'inter-600-normal'))
    }
    foreach ($k in $tokens.Keys) { $tpl = $tpl.Replace('{{' + $k + '}}', [string]$tokens[$k]) }
    # The body goes in last: a name that looks like a token stays a name.
    return (Set-ContentPolicy $tpl).Replace('{{BODY}}', $sb.ToString())
}

function ConvertTo-FleetDriftPdf {
    <#
    .SYNOPSIS
        Prints the page with the browser of the workstation.
    .OUTPUTS
        PSCustomObject: Ok, Path, Warnings.
    #>
    param([Parameter(Mandatory)][string]$HtmlPath, [Parameter(Mandatory)][string]$PdfPath, [string]$Title = '', [string]$Creator = '')
    $script:KitWarnings = @()
    $r = ConvertTo-ReportPdf -HtmlPath $HtmlPath -PdfPath $PdfPath -Engine 'Auto'
    if ($r.Ok) { [void](Add-PdfMetadataAndOutline -PdfPath $r.Path -Info @{ Title = $Title; Creator = $Creator } -Bookmarks @()) }
    return [PSCustomObject]@{ Ok = [bool]$r.Ok; Path = $r.Path; Warnings = @($script:KitWarnings) }
}

Export-ModuleMember -Function Set-FleetDashboardLookup, Get-FleetTextFault, New-FleetDriftModel, ConvertTo-FleetDriftHtml, ConvertTo-FleetDriftPdf,
    New-FleetLineSvg, New-FleetMatrixHtml, Get-FleetLocalSummary, Get-FleetSeverityLevel,
    Get-AnonLabel
