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
Import-Module (Join-Path (Split-Path -Parent $PSCommandPath) 'Kivigi-FleetInsight.psm1') -DisableNameChecking

$script:LookupBlock = $null
$script:TextFaults  = @{}
# Handed to the lookup in place of the English text, to see that a key is missing.
$script:NoText      = [string][char]1
$script:Invariant   = [System.Globalization.CultureInfo]::InvariantCulture

$script:PageLanguage = 'en'
$script:FleetFrameworks = @('anssi', 'nis2', 'iso27001')
$script:CardPictures = $null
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
            # A value may come written with decimals, in the page's language.
            $n = [double]::Parse(([string]$Vars[$m.Groups[1].Value]).Replace(',', '.'), $script:Invariant)
            $form = $m.Groups[3].Value
            if ($n -eq 1 -or ($n -lt 2 -and $script:PageLanguage -eq 'fr')) { $form = $m.Groups[2].Value }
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

# Dates are kept in UTC, and shown as the day on the technician's own clock.
$script:PageZone = [System.TimeZoneInfo]::Local

function Set-FleetDashboardZone {
    # Another time zone than this PC's, for the tests.
    param([System.TimeZoneInfo]$Zone = [System.TimeZoneInfo]::Local)
    $script:PageZone = $Zone
}

function ConvertTo-PageTime {
    # A model date, or a UTC time, as the clock of the technician showed it.
    param([Parameter(Mandatory)]$Value)
    $d = $Value
    if ($d -isnot [datetime]) { $d = ConvertFrom-ModelDate "$Value" }
    if ($d.Kind -eq [System.DateTimeKind]::Local) { $d = $d.ToUniversalTime() }
    return [System.TimeZoneInfo]::ConvertTimeFromUtc([datetime]::SpecifyKind($d, [System.DateTimeKind]::Utc), $script:PageZone)
}

function Get-PageDay { param([Parameter(Mandatory)]$Value) return (ConvertTo-PageTime $Value).ToString('yyyy-MM-dd', $script:Invariant) }

function Get-PageStamp {
    # For the script of the page, which reads and writes every date as UTC so
    # that it shows the same day on any PC: the technician's clock, marked Z.
    param([Parameter(Mandatory)]$Value)
    return (ConvertTo-PageTime $Value).ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant)
}

function Format-Day {
    # "20 juillet 2026", "20 July 2026"; -Short leaves the year out and cuts
    # the month: "20 juil.", "20 Jul".
    param($Value, [switch]$Short)
    if ($null -eq $Value -or "$Value" -eq '') { return (L 'fleetDrift.html.none' '-') }
    $d = ConvertTo-PageTime $Value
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
    $t = Get-FleetText -Key "report.anssi.measures.$Rule.defect.card.t" -Default $script:NoText
    if ($t -and $t -cne $script:NoText) { return $t }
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

function Get-StateLine {
    # The 42 ANSSI rules of one scan in 42 letters, R1 first: o verified,
    # p to complete, d defect, - out of scope or not read.
    param($States)
    $t = New-Object System.Text.StringBuilder
    for ($i = 1; $i -le 42; $i++) {
        switch ("$($States["R$i"])") {
            'ok' { [void]$t.Append('o') }
            'defect' { [void]$t.Append('d') }
            { $_ -in @('partial', 'gap', 'blind') } { [void]$t.Append('p') }
            default { [void]$t.Append('-') }
        }
    }
    return $t.ToString()
}

function Get-MachineHistory {
    # The scores of each scan the period compares, oldest first.
    param([Parameter(Mandatory)]$Row)
    $d = $Row.Drift
    if ($null -eq $d.Latest) { return @() }
    $from = $d.Latest.ScanUtc; if ($d.Baseline) { $from = $d.Baseline.ScanUtc }
    return @($Row.Scans | Where-Object { $_.ScanUtc -ge $from -and $_.ScanUtc -le $d.Latest.ScanUtc } | Sort-Object ScanUtc | ForEach-Object {
        $h = [ordered]@{ at = $_.ScanUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
        foreach ($fw in $script:FleetFrameworks) { $h[$fw] = (Get-SnapshotScore -Snapshot $_.Snapshot -Framework $fw).Score }
        $h['states'] = Get-StateLine -States $_.Snapshot['anssi']
        [PSCustomObject]$h
    })
}

function Get-MachineRuleStates {
    # The state of every ANSSI rule at the last scan, in the order of the guide.
    param($Drift)
    $h = [ordered]@{}
    if ($null -ne $Drift.Latest) {
        $st = $Drift.Latest.Snapshot['anssi']
        foreach ($k in @($st.Keys | Sort-Object { Get-ItemOrder $_ })) { $h[$k] = "$($st[$k])" }
    }
    return [PSCustomObject]$h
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
            history = @(Get-MachineHistory -Row $r)
            rules = (Get-MachineRuleStates -Drift $d)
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

    # What the scans let one conclude. Each machine of the estimate is given by
    # its counts, so the page can redo the sum when a correction is ticked.
    $look = Get-FleetOutlook -Aggregation $Aggregation -Set $Set
    $outlook = [ordered]@{}
    foreach ($fw in $fws) {
        $f = $look.Frameworks[$fw]
        $outlook[$fw] = [PSCustomObject]@{ verified = $f.Good; toComplete = $f.Todo; defect = $f.Bad; afterAllCorrections = $f.After; highest = $f.Highest }
    }
    $outlook['machines'] = @($look.Machines | ForEach-Object { [PSCustomObject]@{ label = $labels[$_.Id]; verified = [int]$_.Good; counted = [int]$_.Ranked; defects = @($_.Defects); verifiable = @($_.Verifiable); controls = $(
        $c = [ordered]@{}; foreach ($fw in @('nis2', 'iso27001')) { if ($_.Controls.ContainsKey($fw)) { $q = $_.Controls[$fw]; $c[$fw] = [PSCustomObject]@{ verified = [int]$q.Good; counted = [int]$q.Ranked; waiting = @($q.Waiting) } } }
        [PSCustomObject]$c) } } | Sort-Object label)
    $signals = @(Get-FleetSignal -Aggregation $Aggregation | ForEach-Object {
        $f = $null; $t = $null
        if ($_.From) { $f = $_.From.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
        if ($_.To)   { $t = $_.To.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
        [PSCustomObject]@{ kind = $_.Kind; hypothesis = $_.Hypothesis; count = $_.Count; total = $_.Total; from = $f; to = $t
            rules = @($(if ($_.Kind -eq 'chain') { $_.Rules } else { $_.Rules | Sort-Object { Get-ItemOrder $_ } })); machines = @($_.Machines | ForEach-Object { $labels[$_] } | Sort-Object)
            trace = @($_.Trace | ForEach-Object {
                $o = [ordered]@{}
                # A machine is its label here too, never its id.
                foreach ($p in $_.PSObject.Properties) {
                    if ($p.Name -eq 'Id') { $o['machine'] = $labels[$p.Value] }
                    elseif ($p.Value -is [datetime]) { $o[$p.Name.ToLowerInvariant()] = $p.Value.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
                    else { $o[$p.Name.ToLowerInvariant()] = $p.Value }
                }
                [PSCustomObject]$o
            }) }
    })

    $shownClient = ''; if (-not $Anonymize) { $shownClient = $Client }
    $model = [PSCustomObject]@{
        schemaVersion = '1.2'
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
        outlook = [PSCustomObject]$outlook
        signals = $signals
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

function Get-RuleHeading {
    # A defect in plain words, from the command guide; the correction otherwise.
    param([Parameter(Mandatory)][string]$Rule)
    $t = Get-CardText $Rule 'card.b'
    if ($t) { return $t }
    return (Format-FleetTypography (Get-RuleAction $Rule))
}

function Get-DefectCount {
    <#
    .SYNOPSIS
        Defects that appeared, and defects found corrected, by date of the
        trend. A scan counts at the first date drawn on or after it.
    #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][object[]]$Dates)
    $at = @($Dates | ForEach-Object { ConvertFrom-ModelDate $_ })
    $out = @($at | ForEach-Object { [PSCustomObject]@{ New = 0; Fixed = 0 } })
    foreach ($m in @($Model.machines | Where-Object { $_.status -eq 'active' })) {
        $h = @($m.history)
        for ($i = 1; $i -lt $h.Count; $i++) {
            $when = ConvertFrom-ModelDate $h[$i].at; $k = 0
            while ($k -lt $at.Count - 1 -and $at[$k] -lt $when) { $k++ }
            for ($q = 0; $q -lt 42; $q++) {
                $a = "$($h[$i - 1].states)"[$q]; $b = "$($h[$i].states)"[$q]
                if ($b -eq 'd' -and $a -in @('o', 'p')) { $out[$k].New++ } elseif ($a -eq 'd' -and $b -eq 'o') { $out[$k].Fixed++ }
            }
        }
    }
    return $out
}

function New-FleetLineSvg {
    <#
    .SYNOPSIS
        Posture over time: one line per framework, each named at its end, and
        under each date what moved it. The axis fits the values and is
        labelled; it starts at the first scan, not at an empty window.
    #>
    param([Parameter(Mandatory)]$Model)
    $w = 900; $ml = 158; $mr = 142; $mt = 16; $ph = 300
    $h = $mt + $ph + 148; $pw = $w - $ml - $mr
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
    # Tens around the values, thirty points at least, so that a small move
    # does not look like a cliff.
    $vals = @(foreach ($fw in $fws) { $Model.series.$fw | Where-Object { $null -ne $_.score } | ForEach-Object { [double]$_.score } })
    $mm = $vals | Measure-Object -Minimum -Maximum
    $lo = [int][math]::Max(0, [math]::Floor($mm.Minimum * 10 - 0.2)); $hi = [int][math]::Min(10, [math]::Ceiling($mm.Maximum * 10 + 0.2))
    while ($hi - $lo -lt 3) { if ($hi -lt 10) { $hi++ } else { $lo-- } }
    $yOf = { param([double]$v) $mt + $ph - $ph * ($v * 10 - $lo) / ($hi - $lo) }
    $by = 1; if ($hi - $lo -gt 6) { $by = 2 }
    for ($g = $lo; $g -le $hi; $g += $by) {
        $y = Format-Num (& $yOf ($g / 10))
        [void]$sb.Append("<line x1=""$ml"" y1=""$y"" x2=""$($ml + $pw)"" y2=""$y"" class=""grid""/>")
        [void]$sb.Append("<text x=""$($ml - 14)"" y=""$y"" dy="".35em"" text-anchor=""end"">$(ConvertTo-HtmlText (Format-Pct ($g / 10)))</text>")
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
        [void]$sb.Append("<text x=""$(Format-Num $xs[$i])"" y=""$($mt + $ph + 28)"" text-anchor=""middle"">$day</text>")
    }
    # Under each date: what appeared, what was corrected, who was counted.
    $moved = @(Get-DefectCount -Model $Model -Dates @($all | Select-Object -Skip $first | ForEach-Object { $_.at }))
    $lanes = @(
        @((L 'fleetDrift.html.lane.new' 'New defects'), 'rd', @($moved | ForEach-Object { $_.New })),
        @((L 'fleetDrift.html.lane.fixed' 'Defects corrected'), 'ro', @($moved | ForEach-Object { $_.Fixed })),
        @((L 'fleetDrift.html.lane.pcs' 'Workstations counted'), '', @($all | Select-Object -Skip $first | ForEach-Object { [int]$_.machines })))
    $size = [math]::Min(13.0, [math]::Max(7.0, 0.46 * $pw / [math]::Max(1, $n - 1)))
    for ($k = 0; $k -lt 3; $k++) {
        $y = $mt + $ph + 62 + $k * 32
        [void]$sb.Append("<line x1=""$ml"" x2=""$($ml + $pw)"" y1=""$y"" y2=""$y"" class=""grid""/><text class=""lane"" x=""0"" y=""$y"" dy="".35em"">$(ConvertTo-HtmlText $lanes[$k][0])</text>")
        if ($lanes[$k][1]) { [void]$sb.Append("<text class=""lane"" x=""$($ml + $pw + 22)"" y=""$y"" dy="".35em"">$(ConvertTo-HtmlText (L 'fleetDrift.html.lane.all' '{n} in all' @{ n = [int]($lanes[$k][2] | Measure-Object -Sum).Sum }))</text>") }
        for ($i = 0; $i -lt $n; $i++) {
            $v = [int]$lanes[$k][2][$i]; $x = Format-Num $xs[$i]
            if (-not $lanes[$k][1]) { if ($size -ge 10) { [void]$sb.Append("<rect class=""lb"" x=""$(Format-Num ($xs[$i] - 15))"" y=""$($y - 10)"" width=""30"" height=""20""/><text class=""lane"" x=""$x"" y=""$y"" dy="".35em"" text-anchor=""middle"">$v</text>") }; continue }
            if ($v -eq 0) { continue }
            [void]$sb.Append("<circle class=""$($lanes[$k][1])"" cx=""$x"" cy=""$y"" r=""$(Format-Num $size)""/>")
            if ($size -ge 10) { [void]$sb.Append("<text class=""ln1"" x=""$x"" y=""$y"" dy="".35em"" text-anchor=""middle"">$v</text>") }
        }
    }
    $ends = @()
    foreach ($fw in $fws) {
        $line = @($Model.series.$fw)
        [void]$sb.Append("<g class=""l-$fw"">")
        # A gap in the data breaks the line rather than drawing through it.
        $run = @(); $lastPoint = $null; $dots = ''
        for ($i = 0; $i -le $n; $i++) {
            $v = $null; if ($i -lt $n) { $v = $line[$first + $i].score }
            if ($null -ne $v) {
                $lastPoint = @($xs[$i], (& $yOf $v), $v)
                $run += ((Format-Num $lastPoint[0]) + ',' + (Format-Num $lastPoint[1]))
                $dots += "<circle class=""dt1"" cx=""$(Format-Num $lastPoint[0])"" cy=""$(Format-Num $lastPoint[1])"" r=""4""/>"
                continue
            }
            if ($run.Count -gt 1) { [void]$sb.Append("<polyline class=""ln"" points=""$($run -join ' ')""/>") }
            $run = @()
        }
        if ($null -ne $lastPoint) {
            [void]$sb.Append("$dots<circle class=""end"" cx=""$(Format-Num $lastPoint[0])"" cy=""$(Format-Num $lastPoint[1])"" r=""6.5""/>")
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
        if ($moved[$i].New) { $lines += ((L 'fleetDrift.html.lane.new' 'New defects') + ' ' + $moved[$i].New) }
        if ($moved[$i].Fixed) { $lines += ((L 'fleetDrift.html.lane.fixed' 'Defects corrected') + ' ' + $moved[$i].Fixed) }
        $slot = $pw; if ($n -gt 1) { $slot = $pw / ($n - 1) }
        [void]$sb.Append("<rect class=""pt"" data-x=""$(Format-Num $xs[$i])"" x=""$(Format-Num ($xs[$i] - $slot / 2))"" y=""$mt"" width=""$(Format-Num $slot)"" height=""$ph"" fill=""none""><title>$(ConvertTo-HtmlText ($lines -join "`n"))</title></rect>")
    }
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

function New-FleetWhyHtml {
    <#
    .SYNOPSIS
        Why the score moved: the part of each workstation in the change shown at
        the top of the page. That change is an average over the workstations
        seen at both ends, so the parts add up to it.
    #>
    param([Parameter(Mandatory)]$Model, [int]$Max = 6)
    $e = { param($t) ConvertTo-HtmlText $t }
    $culture = $script:Invariant; if ($script:PageLanguage -eq 'fr') { $culture = [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR') }
    $points = { param([double]$v) $t = [math]::Abs($v).ToString('0.#', $culture); $sign = '+'; if ($v -lt 0) { $sign = [string][char]0x2212 }; L 'fleetDrift.html.why.points' '{s}{n} {n|pt|pts}' @{ s = $sign; n = $t } }
    $h = "<div class=""card pad why2""><h3>$(& $e (L 'fleetDrift.html.why.title' 'Why the score moved'))</h3>"
    foreach ($fw in $script:FleetFrameworks) {
        $p = $Model.posture.$fw
        $on = @($Model.machines | Where-Object { $_.status -eq 'active' -and $_.state -ne 'silent' -and $null -ne $_.scores.$fw.delta })
        $h += "<div class=""fw fw-$fw"">"
        if ($null -eq $p.delta -or $on.Count -eq 0) { $h += "<p class=""empty"">$(& $e (L 'fleetDrift.html.noCompare' 'Nothing to compare yet')).</p></div>"; continue }
        $parts = @($on | ForEach-Object { [PSCustomObject]@{ M = $_; V = 100.0 * $_.scores.$fw.delta / $on.Count } } | Sort-Object @{ Expression = { [math]::Abs($_.V) }; Descending = $true }, @{ Expression = { $_.M.label } })
        $move = @($parts | Where-Object { [math]::Abs($_.V) -ge 0.05 })
        $h += "<p class=""note"">$(& $e (L 'fleetDrift.html.why.lead' '{delta} on the {n} {n|workstation|workstations} seen at both ends. The part of each:' @{ delta = (Format-Delta $p.delta); n = $on.Count }))</p>"
        if ($move.Count -gt 0) {
            $top = [math]::Abs($move[0].V); $h += '<ul class="wp">'
            foreach ($x in @($move | Select-Object -First $Max)) {
                # Only the defects that count against it, in plain words.
                $bad = @($x.M.changes | Where-Object { $_.worse -and $_.to -eq 'defect' } | ForEach-Object { Get-RuleHeading $_.item })
                $ok = @($x.M.changes | Where-Object { -not $_.worse }).Count
                $why = @()
                if ($bad.Count -gt 0) { $t = (@($bad | Select-Object -First 2) -join ', '); if ($bad.Count -gt 2) { $t += ' ' + (L 'fleetDrift.html.more' 'and {n} more' @{ n = ($bad.Count - 2) }) }; $why += $t }
                if ($ok -gt 0) { $why += (L 'fleetDrift.html.why.better' '{n} {n|rule|rules} better' @{ n = $ok }) }
                $side = 'up'; if ($x.V -lt 0) { $side = 'dn' }
                $wide = Format-Num ([math]::Max(1.5, 50.0 * [math]::Abs($x.V) / $top)); $n1 = & $e $x.M.label
                $h += "<li class=""$side""><button type=""button"" class=""go"" data-open=""$n1"">$n1</button><b>$(& $e (& $points $x.V))</b><span class=""bx"" aria-hidden=""true""><i style=""width:$wide%""></i></span><small>$(& $e ($why -join ' ; '))</small></li>"
            }
            $h += '</ul>'
        }
        $left = @($move | Select-Object -Skip $Max); $flat = $on.Count - $move.Count; $end = @()
        if ($left.Count -gt 0) { $end += (L 'fleetDrift.html.why.rest' 'The {n} others: {delta}.' @{ n = $left.Count; delta = (& $points ([double]($left | Measure-Object V -Sum).Sum)) }) }
        if ($flat -gt 0) { $end += (L 'fleetDrift.html.why.flat' '{n} {n|workstation has|workstations have} the same score as before.' @{ n = $flat }) }
        if ($end.Count -gt 0) { $h += "<p class=""note"">$(& $e ($end -join ' '))</p>" }
        $h += '</div>'
    }
    return ($h + '</div>')
}

function Get-LossDate {
    # The scan that first showed a rule as it is now on a workstation, and the
    # one before it. $null when its history does not show the change.
    param([Parameter(Mandatory)]$Machine, [Parameter(Mandatory)][string]$Rule)
    $q = [int]$Rule.Substring(1) - 1; $h = @($Machine.history)
    if ($h.Count -lt 2 -or $q -lt 0 -or $q -gt 41) { return $null }
    $now = "$($h[$h.Count - 1].states)"[$q]
    for ($i = $h.Count - 1; $i -gt 0; $i--) {
        if ("$($h[$i - 1].states)"[$q] -ne $now) { return [PSCustomObject]@{ From = (ConvertFrom-ModelDate $h[$i - 1].at); To = (ConvertFrom-ModelDate $h[$i].at); At = $h[$i].at; Defect = ($now -eq 'd') } }
    }
    return $null
}

function New-FleetLossHtml {
    <#
    .SYNOPSIS
        What got worse under ANSSI: the defect in plain words, its risk, on
        whom, and between which scans it appeared.
    #>
    param([Parameter(Mandatory)]$Model)
    $e = { param($t) ConvertTo-HtmlText $t }
    $by = @{}; foreach ($m in @($Model.machines)) { $by[$m.label] = $m }
    $rows = @(foreach ($it in @($Model.worsened.anssi)) {
        $when = @(foreach ($name in @($it.machines)) { [PSCustomObject]@{ Name = $name; D = (Get-LossDate -Machine $by[$name] -Rule $it.item) } })
        $seen = @($when | Where-Object { $null -ne $_.D })
        $last = [datetime]::MinValue; if ($seen.Count) { $last = ($seen | ForEach-Object { $_.D.To } | Measure-Object -Maximum).Maximum }
        $bad = @($when | Where-Object { @($by[$_.Name].defects | ForEach-Object { $_.item }) -contains $it.item }).Count -gt 0
        $risk = 0; if ($bad) { $risk = Get-RuleRisk $it.item }
        [PSCustomObject]@{ It = $it; When = $when; Last = $last; Risk = $risk }
    })
    $rows = @($rows | Sort-Object @{ Expression = { $_.Risk }; Descending = $true }, @{ Expression = { $_.When.Count }; Descending = $true }, @{ Expression = { $_.Last }; Descending = $true }, @{ Expression = { Get-ItemOrder $_.It.item } })
    $dates = @($rows | ForEach-Object { $_.When } | Where-Object { $null -ne $_.D } | ForEach-Object { $_.D.From })
    $z = ConvertFrom-ModelDate $Model.window.end
    $a = $z.AddDays(-1); if ($dates.Count) { $a = ($dates | Measure-Object -Minimum).Minimum }
    $span = [math]::Max(1.0, ($z - $a).TotalDays)
    $at = { param($d) Format-Num ([math]::Min(100.0, [math]::Max(0.0, 100.0 * ($d - $a).TotalDays / $span))) }
    $iso = { param($d) $d.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
    $h = "<div class=""lo lh"" aria-hidden=""true""><span>$(& $e (L 'fleetDrift.html.col.risk' 'Risk'))</span><span>$(& $e (L 'fleetDrift.html.loss.what' 'What the scan shows'))</span><span class=""ax""><span>$(& $e (Format-Day (& $iso $a) -Short))</span><span>$(& $e (L 'fleetDrift.html.loss.when' 'Appeared between two scans'))</span><span>$(& $e (Format-Day (& $iso $z) -Short))</span></span><span>$(& $e (L 'fleetDrift.html.loss.who' 'First seen'))</span></div><ul class=""los"">"
    foreach ($x in $rows) {
        $chip = "<span class=""chip c-nt"">$(& $e (Get-CellName 'partial'))</span>"; $head = Format-FleetTypography $x.It.title; $sub = $x.It.item
        if ($x.Risk) { $chip = "<span class=""chip r$($x.Risk)"" title=""$(& $e (Get-RiskName $x.Risk))"">$(& $e (Get-RiskWord $x.Risk))</span>"; $head = Get-RuleHeading $x.It.item; $sub += ', ' + (Format-FleetTypography $x.It.title) }
        $track = ''; $who = ''
        foreach ($w in @($x.When | Select-Object -First 4)) {
            $n1 = & $e $w.Name; $d = ''
            if ($null -ne $w.D) {
                $p = & $at $w.D.From; $q = & $at $w.D.To; $wide = Format-Num ([math]::Max(0.0, (100.0 * ($w.D.To - $w.D.From).TotalDays / $span)))
                $track += "<i style=""left:$p%;width:$wide%""></i><u style=""left:$q%""></u>"; $d = " $(& $e (Format-Day $w.D.At -Short))"
            }
            $who += "<p><button type=""button"" class=""go"" data-open=""$n1"">$n1</button>$d</p>"
        }
        if ($x.When.Count -gt 4) { $who += "<p>$(& $e (L 'fleetDrift.html.more' 'and {n} more' @{ n = ($x.When.Count - 4) }))</p>" }
        $h += "<li class=""lo k$([math]::Max(1, $x.Risk))"">$chip<div><h3>$(& $e $head)</h3><p>$(& $e $sub)</p></div><div class=""tk"" aria-hidden=""true"">$track</div><div class=""wh"">$who</div></li>"
    }
    return ($h + '</ul>')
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
    $iso = ''; if ($m.lastScan) { $iso = Get-PageDay $m.lastScan }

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
    # The defects first, by risk then by reach; what is left to complete after.
    $rows = @($Model.heatmap.rows | Sort-Object @{ Expression = { if (@($_.cells) -contains 'defect') { Get-RuleRisk $_.item } else { 0 } }; Descending = $true }, @{ Expression = { @($_.cells | Where-Object { $_ -eq 'defect' }).Count }; Descending = $true }, @{ Expression = { Get-ItemOrder $_.item } })
    $calm = @($rows | Where-Object { @($_.cells) -notcontains 'defect' }).Count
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
    if ($calm -gt 0 -and $calm -lt $rows.Count) { [void]$sb.Append("<label class=""js-only""><input type=""checkbox"" id=""rest""> $(ConvertTo-HtmlText (L 'fleetDrift.html.matrix.rest' 'Also show the {n} {n|rule|rules} without a defect' @{ n = $calm }))</label>") }
    [void]$sb.Append('</div>')
    $caption = ConvertTo-HtmlText (L 'fleetDrift.html.chart.heatTitle' 'Latest state of each ANSSI rule on each workstation')
    [void]$sb.Append('<div class="mx">')
    for ($at = 0; $at -lt $cols.Count; $at += $PerTable) {
        $to = [math]::Min($at + $PerTable, $cols.Count) - 1
        # A small fleet gives its spare width to the names of the rules.
        $few = ''; if ($cols.Count -le 14) { $few = ' class="few"' }
        [void]$sb.Append("<table$few><caption class=""vh"">$caption</caption><colgroup><col class=""c0""><col class=""c"" span=""$($to - $at + 1)""><col class=""cn""></colgroup><thead><tr><th class=""c0"" scope=""col"">$(ConvertTo-HtmlText (L 'fleetDrift.html.col.rule' 'Rule'))</th>")
        for ($c = $at; $c -le $to; $c++) { [void]$sb.Append("<th scope=""col""><button type=""button"">$(ConvertTo-HtmlText $cols[$c])</button></th>") }
        [void]$sb.Append("<th scope=""col"" class=""cn"">$(ConvertTo-HtmlText (L 'fleetDrift.html.matrix.count' 'In defect'))</th></tr></thead><tbody>")
        foreach ($row in $rows) {
            $cells = @($row.cells)
            $hd = ''; if ($cells -contains 'defect') { $hd = ' class="hd"' }
            $t = ConvertTo-HtmlText (Format-FleetTypography $row.title)
            # A rule in defect is named by its defect, in plain words.
            $name = $t; $n = @($cells | Where-Object { $_ -eq 'defect' }).Count
            if ($hd) { $head = ConvertTo-HtmlText (Get-RuleHeading $row.item); $name = "<b>$head</b>"; if ($head -ne $t) { $name += "<small>$t</small>" } }
            [void]$sb.Append("<tr$hd><th scope=""row"" title=""$(ConvertTo-HtmlText $row.item) $t""><span class=""rid"">$(ConvertTo-HtmlText $row.item)</span> <span class=""t"">$name</span></th>")
            for ($c = $at; $c -le $to; $c++) {
                $st = 'none'; if ($c -lt $cells.Count -and $word.ContainsKey("$($cells[$c])")) { $st = "$($cells[$c])" }
                [void]$sb.Append("<td class=""$($class[$st])""><span class=""vh"">$($word[$st])</span></td>")
            }
            $cn = ''; if ($n -gt 0) { $cn = "<b>$n</b> / $total<i class=""r$(Get-RuleRisk $row.item)"">$(ConvertTo-HtmlText (Get-RiskWord (Get-RuleRisk $row.item)))</i>" }
            [void]$sb.Append("<td class=""cn"">$cn</td></tr>")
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
# Drawings. Flat colours from the style sheet: no gradient, no transparency,
# which Acrobat may drop from the PDF.
# ----------------------------------------------------------------------------

# Lucide (ISC, see NOTICE).
$script:Icons = @{
    grid   = '<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/>'
    plan   = '<path d="m3 17 2 2 4-4M3 7l2 2 4-4M13 6h8M13 12h8M13 18h8"/>'
    pulse  = '<path d="M22 12h-4l-3 9L9 3l-3 9H2"/>'
    pc     = '<rect x="2" y="3" width="20" height="14" rx="2"/><path d="M8 21h8M12 17v4"/>'
    trend  = '<path d="M3 3v18h18"/><path d="m7 15 4-5 4 3 5-7"/>'
    shield = '<path d="M20 13c0 5-3.5 7.5-8 9-4.5-1.5-8-4-8-9V5l8-3 8 3z"/>'
    down   = '<path d="m22 17-8.5-8.5-5 5L2 7"/><path d="M16 17h6v-6"/>'
    mail   = '<rect x="2" y="4" width="20" height="16" rx="2"/><path d="m22 7-10 6L2 7"/>'
    chev   = '<path d="m6 9 6 6 6-6"/>'
    arrow  = '<path d="M5 12h14m-6-6 6 6-6 6"/>'
    hidden = '<path d="M3 3l18 18M10.6 5.1A10 10 0 0 1 22 12a13 13 0 0 1-2 3M6.5 6.6A13 13 0 0 0 2 12s3.5 7 10 7a10 10 0 0 0 5-1.4"/>'
    check  = '<path d="M4 12l6 6L20 6"/>'
}

function Get-DashIcon {
    param([Parameter(Mandatory)][string]$Name, [int]$Size = 18, [string]$Stroke = '1.8')
    return "<svg class=""ico"" width=""$Size"" height=""$Size"" viewBox=""0 0 24 24"" fill=""none"" stroke=""currentColor"" stroke-width=""$Stroke"" stroke-linecap=""round"" stroke-linejoin=""round"" aria-hidden=""true"">$($script:Icons[$Name])</svg>"
}

# The ring: the 42 rules of the guide, clockwise, with a gap between its ten
# chapters. The same drawing as the seal of the ANSSI report.
$script:ChapterEnds = @(3, 7, 13, 18, 26, 29, 33, 35, 40, 42)
$script:RingClass = @{ ok = 'ro'; partial = 'rp'; gap = 'rp'; blind = 'rp'; defect = 'rd' }

function Get-RingDefs {
    # The 42 shapes, drawn once; every ring of the page points to them.
    $gap = 3.0; $w = (360.0 - 10 * $gap) / 42; $at = $gap / 2
    $pt = {
        param([double]$R, [double]$Deg)
        $a = ($Deg - 90) * [math]::PI / 180
        ([math]::Round(100 + $R * [math]::Cos($a), 2)).ToString($script:Invariant) + ' ' + ([math]::Round(100 + $R * [math]::Sin($a), 2)).ToString($script:Invariant)
    }
    $h = '<svg width="0" height="0" class="defs" aria-hidden="true"><defs>'
    for ($i = 1; $i -le 42; $i++) {
        $a = $at + 0.6; $b = $at + $w - 0.6
        $h += "<path id=""a$i"" d=""M$(& $pt 97 $a)A97 97 0 0 1 $(& $pt 97 $b)L$(& $pt 73 $b)A73 73 0 0 0 $(& $pt 73 $a)Z""/>"
        $at += $w; if ($script:ChapterEnds -contains $i) { $at += $gap }
    }
    return ($h + '</defs></svg>')
}

function New-RingSvg {
    # Rules: an object whose properties are R1..R42, each with its state.
    param([AllowNull()]$Rules, [int]$Size = 82)
    $by = @{ ro = ''; rp = ''; rd = ''; rh = '' }
    $have = @{}; if ($null -ne $Rules) { foreach ($p in $Rules.PSObject.Properties) { $have[$p.Name] = "$($p.Value)" } }
    for ($i = 1; $i -le 42; $i++) {
        $c = 'rh'; if ($have.ContainsKey("R$i") -and $script:RingClass.ContainsKey($have["R$i"])) { $c = $script:RingClass[$have["R$i"]] }
        $by[$c] += "<use href=""#a$i""/>"
    }
    $h = "<svg class=""ring"" width=""$Size"" height=""$Size"" viewBox=""0 0 200 200"" aria-hidden=""true"">"
    foreach ($c in @('rh', 'rp', 'ro', 'rd')) { if ($by[$c]) { $h += "<g class=""$c"">$($by[$c])</g>" } }
    return ($h + '</svg>')
}

function New-SparkSvg {
    # A score over the scans of one workstation, 0 to 100% from bottom to top.
    param([object[]]$Values)
    $v = @($Values | Where-Object { $null -ne $_ } | Select-Object -Last 12)
    if ($v.Count -lt 2) { return '' }
    $pts = @(); for ($i = 0; $i -lt $v.Count; $i++) { $pts += ((Format-Num (4 + 76 * $i / ($v.Count - 1))) + ',' + (Format-Num (27 - 24 * [double]$v[$i]))) }
    $c = $pts[$pts.Count - 1].Split(',')
    return "<svg class=""spark"" width=""84"" height=""30"" viewBox=""0 0 84 30"" aria-hidden=""true""><polyline points=""$($pts -join ' ')""/><circle cx=""$($c[0])"" cy=""$($c[1])"" r=""3.4""/></svg>"
}

function Get-StateChip {
    param([Parameter(Mandatory)][string]$State)
    return "<span class=""chip c-$State"">$(ConvertTo-HtmlText (Get-StateName $State))</span>"
}

function Get-TileOrder {
    # As the list, but the lowest scores first within a state.
    param([Parameter(Mandatory)]$Model)
    $o = @{}; for ($i = 0; $i -lt $script:StateOrder.Count; $i++) { $o[$script:StateOrder[$i]] = $i }
    return @($Model.machines | Where-Object { $_.status -eq 'active' } | Sort-Object @{ Expression = { $o[$_.state] } }, @{ Expression = { if ($null -eq $_.scores.anssi.latest) { 2 } else { $_.scores.anssi.latest } } }, @{ Expression = { $_.label } })
}

function Get-FleetReplayJson {
    <#
    .SYNOPSIS
        The scans of each workstation, for the replay and for the live view to
        tell what changed: date, ANSSI score and the 42 states of each.
    #>
    param([Parameter(Mandatory)]$Model)
    $names = [ordered]@{}
    foreach ($m in @($Model.machines)) {
        foreach ($h in @($m.history)) { for ($i = 0; $i -lt 42; $i++) { if ("$($h.states)"[$i] -eq 'd') { $names["R$($i + 1)"] = '' } } }
    }
    foreach ($k in @($names.Keys)) { $t = Get-CardText $k 'card.b'; if (-not $t) { $t = Format-FleetTypography (Get-RuleAction $k) }; $names[$k] = $t }
    $list = @($Model.machines | Where-Object { $_.status -eq 'active' } | ForEach-Object {
        $v = @($_.history | Select-Object -Last 12 | ForEach-Object { [PSCustomObject]@{ d = (Get-PageStamp $_.at); s = $(if ($null -eq $_.anssi) { $null } else { Get-PointCount $_.anssi }); r = $_.states } })
        [PSCustomObject]@{ n = $_.label; h = $v }
    })
    $days = @($Model.series.anssi | Where-Object { $null -ne $_.score } | ForEach-Object { [PSCustomObject]@{ d = (Get-PageStamp $_.at); s = (Get-PointCount $_.score) } })
    return ([PSCustomObject]@{
        silent = [int]$Model.window.silentDays; rules = [PSCustomObject]$names; pcs = $list; days = $days
        t = [PSCustomObject]@{
            lost = (L 'fleetDrift.html.replay.lost' '{pc}: new defect, {rules}'); fixed = (L 'fleetDrift.html.replay.fixed' '{pc}: corrected, {rules}')
            first = (L 'fleetDrift.html.replay.first' '{pc}: first scan')
            newLost = (L 'fleetDrift.html.live.newLost' 'New defect: {rules}'); newFixed = (L 'fleetDrift.html.live.newFixed' 'Corrected: {rules}')
            newFirst = (L 'fleetDrift.html.live.newFirst' 'First scan'); newSame = (L 'fleetDrift.html.live.newSame' 'No defect appeared or was corrected')
            none = (L 'fleetDrift.html.replay.none' 'Scans with no defect that appears or is corrected.'); score = (L 'fleetDrift.html.replay.score' 'ANSSI score of the fleet {score}')
            moved = (L 'fleetDrift.html.replay.moved' 'from {a} to {b}')
        }
    } | ConvertTo-Json -Depth 6 -Compress)
}

function New-FleetTilesHtml {
    <#
    .SYNOPSIS
        Every workstation at a glance: a tile for the first ones, those getting
        worse first, and a square with its score for each of the others.
    #>
    param([Parameter(Mandatory)]$Model, [int]$Max = 10)
    $e = { param($t) ConvertTo-HtmlText $t }
    $all = @(Get-TileOrder -Model $Model)
    if ($all.Count -eq 0) { return '' }
    $sb = New-Object System.Text.StringBuilder
    $data = & $e (Get-FleetReplayJson -Model $Model)
    [void]$sb.Append("<section class=""card fleet"" id=""fleet"" data-h=""$data""><header><h2>$(& $e (L 'fleetDrift.html.h.fleet' 'The fleet, workstation by workstation'))</h2><div class=""leg"">")
    foreach ($k in @(@('ro', 'ok'), @('rp', 'partial'), @('rd', 'defect'))) { [void]$sb.Append("<span><i class=""$($k[0])""></i>$(& $e (Get-CellName $k[1]))</span>") }
    [void]$sb.Append('</div></header>')
    $dates = @($all | Select-Object -First $Max | ForEach-Object { @($_.history) } | ForEach-Object { Get-PageDay $_.at } | Sort-Object -Unique)
    if ($dates.Count -ge 2) {
        [void]$sb.Append("<div class=""rw js-only""><button type=""button"" class=""btn"" id=""rplay"" data-stop=""$(& $e (L 'fleetDrift.html.replay.stop' 'Back to today'))"">$(& $e (L 'fleetDrift.html.replay.play' 'Replay the period'))</button><input type=""range"" id=""rat"" min=""0"" max=""$($dates.Count - 1)"" value=""$($dates.Count - 1)"" step=""1"" aria-label=""$(& $e (L 'fleetDrift.html.replay.date' 'Date of the scans shown'))""><b id=""rday"">$(& $e (L 'fleetDrift.html.replay.today' 'Today'))</b><p id=""rsay"" aria-live=""polite"">$(& $e (L 'fleetDrift.html.replay.hint' 'See each workstation as it was, scan after scan.'))</p></div>")
    }
    [void]$sb.Append('<ul class="pcs">')
    foreach ($m in @($all | Select-Object -First $Max)) {
        $name = & $e $m.label
        $quiet = $m.state -eq 'silent'
        $in = Get-DashIcon 'hidden' 20
        $spark = ''
        if (-not $quiet) {
            $in = ''
            foreach ($fw in $script:FleetFrameworks) {
                $v = '-'; if ($null -ne $m.scores.$fw.latest) { $v = (Get-PointCount $m.scores.$fw.latest).ToString($script:Invariant) }
                $in += "<span class=""fw fw-$fw"">$v</span>"
                $spark += "<span class=""fw fw-$fw"">$(New-SparkSvg @($m.history | ForEach-Object { $_.$fw }))</span>"
            }
        }
        $n = @($m.defects).Count; $high = @($m.defects | Where-Object { $_.risk -eq 3 }).Count
        $foot = L 'fleetDrift.html.tile.none' 'No defect'
        if ($quiet) { $foot = L 'fleetDrift.html.tile.silent' 'Last scan: {date}' @{ date = (Format-Day $m.lastScan) } }
        elseif ($high -gt 0) { $foot = L 'fleetDrift.html.tile.high' '{n} {n|defect|defects}, {h} high-risk' @{ n = $n; h = $high } }
        elseif ($n -gt 0) { $foot = L 'fleetDrift.html.tile.defects' '{n} {n|defect|defects}' @{ n = $n } }
        [void]$sb.Append("<li class=""pc s-$($m.state)""><h3><button type=""button"" class=""pn"" data-open=""$name"" title=""$name"">$name</button></h3><div class=""rg"">$(New-RingSvg -Rules $m.rules)<b>$in</b></div><div class=""rt"">$(Get-StateChip $m.state)$spark</div><p>$(& $e $foot)</p></li>")
    }
    [void]$sb.Append('</ul>')
    $rest = @($all | Select-Object -Skip $Max)
    if ($rest.Count -gt 0) {
        [void]$sb.Append("<h3 class=""oh"">$(& $e (L 'fleetDrift.html.tile.rest' 'The other workstations'))</h3><div class=""sqs"">")
        foreach ($m in $rest) {
            $name = & $e $m.label; $v = ''
            if ($m.state -eq 'silent') { $v = Get-DashIcon 'hidden' 15 }
            else { foreach ($fw in $script:FleetFrameworks) { $t = '-'; if ($null -ne $m.scores.$fw.latest) { $t = (Get-PointCount $m.scores.$fw.latest).ToString($script:Invariant) }; $v += "<span class=""fw fw-$fw"">$t</span>" } }
            [void]$sb.Append("<button type=""button"" class=""sq s-$($m.state)"" data-open=""$name"" title=""$name, $(& $e (Get-StateName $m.state))"">$v</button>")
        }
        [void]$sb.Append('</div>')
    }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

function New-ScoreTrendSvg {
    <#
    .SYNOPSIS
        The score of one framework over the period, then where the plan leads.
        The axis fits the values and is labelled, since it does not start at 0.
    #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Framework, $Target = $null, [string]$TargetName = '', $Highest = $null)
    $s = @($Model.series.$Framework | Where-Object { $null -ne $_.score })
    if ($s.Count -eq 0) { return '' }
    $w = 470; $h = 236; $x0 = 44; $x1 = 360; $xe = 426; $top = 26; $bot = 202
    $vals = @($s | ForEach-Object { [double]$_.score }); if ($null -ne $Target) { $vals += [double]$Target }; if ($null -ne $Highest) { $vals += [double]$Highest }
    $m = $vals | Measure-Object -Minimum -Maximum
    $lo = [math]::Max(0.0, [math]::Floor(($m.Minimum - 0.04) * 10) / 10); $hi = [math]::Min(1.0, [math]::Ceiling(($m.Maximum + 0.02) * 10) / 10)
    if (($hi - $lo) -lt 0.2) { if ($hi -le 0.9) { $hi = $hi + 0.1 } else { $lo = [math]::Max(0.0, $lo - 0.1) } }
    $y = { param([double]$v) $bot - ($bot - $top) * ($v - $lo) / ($hi - $lo) }
    $by = 0.1; if (($hi - $lo) -gt 0.45) { $by = 0.2 }
    $g = "<svg class=""area"" viewBox=""0 0 $w $h"" aria-hidden=""true"">"
    for ($t = $lo; $t -le ($hi + 0.001); $t += $by) { $q = Format-Num (& $y $t); $g += "<line class=""gl"" x1=""$x0"" x2=""$w"" y1=""$q"" y2=""$q""/><text x=""$($x0 - 9)"" y=""$q"" dy="".35em"" text-anchor=""end"">$(ConvertTo-HtmlText (Format-Pct $t))</text>" }
    $pts = @(); for ($i = 0; $i -lt $s.Count; $i++) { $x = $x1; if ($s.Count -gt 1) { $x = $x0 + ($x1 - $x0) * $i / ($s.Count - 1) }; $pts += ((Format-Num $x) + ',' + (Format-Num (& $y $s[$i].score))) }
    if ($pts.Count -gt 1) { $g += "<polygon class=""fill"" points=""$x0,$bot $($pts -join ' ') $x1,$bot""/>"
        for ($t = $lo + $by; $t -le ($hi + 0.001); $t += $by) { $q = Format-Num (& $y $t); $g += "<line class=""gl"" x1=""$x0"" x2=""$x1"" y1=""$q"" y2=""$q""/>" }
        $g += "<polyline class=""tl"" points=""$($pts -join ' ')""/><text x=""$x0"" y=""$($h - 10)"">$(ConvertTo-HtmlText (Format-Day $s[0].at -Short))</text>" }
    if ($null -ne $Highest) { $q = & $y $Highest; $g += "<line class=""mx"" x1=""$x0"" x2=""$w"" y1=""$(Format-Num $q)"" y2=""$(Format-Num $q)""/><text class=""mxt"" x=""$x0"" y=""$(Format-Num ($q - 8))"">$(ConvertTo-HtmlText (L 'fleetDrift.html.chart.highest' 'Highest a scan can show: {max}' @{ max = (Format-Pct $Highest) }))</text>" }
    $c = $pts[$pts.Count - 1].Split(',')
    if ($null -ne $Target) {
        $q = Format-Num (& $y $Target)
        $g += "<line class=""tg"" x1=""$($c[0])"" y1=""$($c[1])"" x2=""$xe"" y2=""$q""/><circle class=""te"" cx=""$xe"" cy=""$q"" r=""6""/><text class=""tv"" x=""$xe"" y=""$(Format-Num ((& $y $Target) - 15))"" text-anchor=""middle"">$(ConvertTo-HtmlText (Format-Pct $Target))</text><text x=""$w"" y=""$($h - 10)"" text-anchor=""end"">$(ConvertTo-HtmlText $TargetName)</text>"
    }
    $g += "<circle class=""td"" cx=""$($c[0])"" cy=""$($c[1])"" r=""6""/><text x=""$($x1 - 14)"" y=""$($h - 10)"" text-anchor=""middle"">$(ConvertTo-HtmlText (Format-Day $s[$s.Count - 1].at -Short))</text>"
    return ($g + '</svg>')
}

function New-FleetScoreHtml {
    # One score speaks for the page, the chosen framework's; the others follow.
    param([Parameter(Mandatory)]$Model)
    $e = { param($t) ConvertTo-HtmlText $t }
    $fws = $script:FleetFrameworks
    $high = @($Model.priorities | Where-Object { $_.risk -eq 3 } | ForEach-Object { $_.item })
    $h = '<section class="card score">'
    foreach ($fw in $fws) {
        $p = $Model.posture.$fw; $o = $Model.outlook.$fw
        $tone = 'nt'
        $same = L 'fleetDrift.html.noCompare' 'Nothing to compare yet'
        if ($null -ne $p.delta) {
            $n = Get-PointCount $p.delta
            if ($n -eq 0) { $same = L 'fleetDrift.html.sameHeld' 'Unchanged on {n} comparable {n|workstation|workstations}' @{ n = [int]$p.sameMachines } }
            else {
                $tone = 'up'; if ($n -lt 0) { $tone = 'dn' }
                $same = L 'fleetDrift.html.same' '{delta} on {n} comparable {n|workstation|workstations}' @{ delta = (Format-Delta $p.delta); n = [int]$p.sameMachines }
            }
        }
        $mk = ''
        if ($null -ne $o.verified) {
            $w = @((Get-PointCount $o.verified), 0, (Get-PointCount $o.defect)); $w[1] = [math]::Max(0, 100 - $w[0] - $w[2])
            $mk = "<div class=""mk"" aria-hidden=""true""><i class=""ro"" style=""flex:$($w[0])""></i><i class=""rp"" style=""flex:$($w[1])""></i><i class=""rd"" style=""flex:$($w[2])""></i></div>"
            $mk += "<p class=""mkl"">$(& $e (L 'fleetDrift.html.madeOf' '{a}% verified, {b}% to complete, {c}% in defect' @{ a = $w[0]; b = $w[1]; c = $w[2] }))</p>"
        }
        $oth = ''
        foreach ($x in $fws) { if ($x -ne $fw) { $t = ''; if ($null -ne $Model.outlook.$x.highest) { $t = "<small>$(& $e (L 'fleetDrift.html.ofHighest' 'of a possible {max}' @{ max = (Format-Pct $Model.outlook.$x.highest) }))</small>" }; $oth += "<span>$(Get-FrameworkName $x -Short)<b>$(& $e (Format-Pct $Model.posture.$x.end))</b>$t</span>" } }
        $of = ''; $why = ''
        if ($null -ne $o.highest -and $null -ne $p.end) {
            $of = "<span class=""of"">$(& $e (L 'fleetDrift.html.ofHighest' 'of a possible {max}' @{ max = (Format-Pct $o.highest) }))</span>"
            $why = "<p class=""mkl"">$(& $e (L 'fleetDrift.html.whyHighest' 'Beyond {max}, it takes proof that a workstation cannot show.' @{ max = (Format-Pct $o.highest) }))</p>"
        }
        $target = $null; $tn = ''
        if ($fw -eq 'anssi') {
            if ($high.Count -gt 0) { $target = (Get-FleetPlanFigure -Model $Model -Rules $high).Score; $tn = L 'fleetDrift.html.chart.plan' 'With the plan' }
        } elseif (@($Model.priorities).Count -gt 0) { $target = $o.afterAllCorrections; $tn = L 'fleetDrift.html.chart.allDone' 'All corrected' }
        $h += "<div class=""fw fw-$fw""><div class=""sg2""><div><h2>$(& $e (Get-FrameworkName $fw))</h2><div class=""big"">$(& $e (Format-Pct $p.end))$of</div><span class=""chip c-$tone"">$(& $e $same)</span>$mk$why<div class=""oth"">$oth</div></div><div class=""tr2"">$(New-ScoreTrendSvg -Model $Model -Framework $fw -Target $target -TargetName $tn -Highest $o.highest)</div></div></div>"
    }
    return ($h + '</section>')
}

function New-FleetNextHtml {
    # The one thing to do next, and what it would bring.
    param([Parameter(Mandatory)]$Model)
    $e = { param($t) ConvertTo-HtmlText $t }
    $high = @($Model.priorities | Where-Object { $_.risk -eq 3 })
    $recent = [int]$Model.fleet.inScope - [int]$Model.fleet.states.silent
    $go = ''
    if ($recent -le 0) {
        $t = L 'fleetDrift.html.next.scan' 'Scan the workstations again'
        $x = L 'fleetDrift.html.noneRecent' 'No workstation has a recent scan: what to correct today is not known.'
    } elseif ($high.Count -gt 0) {
        $f = Get-FleetPlanFigure -Model $Model -Rules @($high | ForEach-Object { $_.item })
        $t = L 'fleetDrift.html.next.high' '{n} {n|correction|corrections} to leave high risk behind' @{ n = $f.Corrections }
        $x = L 'fleetDrift.html.next.highText' 'On {m} {m|workstation|workstations}. The ANSSI score would reach about {score}, an estimate.' @{ m = $f.Machines; score = (Format-Pct $f.Score) }
        if ((Get-PointCount $f.Score) -le (Get-PointCount (Get-FleetPlanFigure -Model $Model).Score)) { $x = L 'fleetDrift.html.next.highSame' 'On {m} {m|workstation|workstations}. The risk goes down; the ANSSI score stays about the same.' @{ m = $f.Machines } }
    } elseif (@($Model.priorities).Count -gt 0) {
        $t = L 'fleetDrift.html.next.calm' 'No high-risk defect today'
        $x = L 'fleetDrift.html.next.calmText' '{n} {n|rule is|rules are} still in defect, at a lower risk.' @{ n = @($Model.priorities).Count }
    } else {
        $t = L 'fleetDrift.html.next.clean' 'Nothing to correct today'
        $x = L 'fleetDrift.html.noDefects' 'No defect was observed on the workstations scanned recently.'
    }
    if (@($Model.priorities).Count -gt 0) { $go = "<a class=""cta js-only"" href=""#first"">$(& $e (L 'fleetDrift.html.nextLink' 'See the plan')) $(Get-DashIcon 'arrow' 16)</a>" }
    # Each rule at its worst on the workstations scanned recently.
    $rank = @{ defect = 3; partial = 2; gap = 2; blind = 2; ok = 1 }; $worst = @{}
    foreach ($m in @($Model.machines | Where-Object { $_.status -eq 'active' -and $_.state -ne 'silent' })) {
        foreach ($p in $m.rules.PSObject.Properties) { if ([int]$rank["$($p.Value)"] -gt [int]$rank["$($worst[$p.Name])"]) { $worst[$p.Name] = "$($p.Value)" } }
    }
    return "<section class=""card nxt""><h2>$(& $e (L 'fleetDrift.html.nextTitle' 'Next step'))</h2><p class=""nh"">$(& $e $t)</p><p>$(& $e $x)</p>$go<div class=""deco"">$(New-RingSvg -Rules ([PSCustomObject]$worst) -Size 210)</div></section>"
}

# ----------------------------------------------------------------------------
# What the page works out: the plan, the signals, the message
# ----------------------------------------------------------------------------

function Get-FleetPlanFigure {
    # The plan with some corrections ticked: same sum as the script of the page.
    param([Parameter(Mandatory)]$Model, [string[]]$Rules = @())
    $sum = 0.0; $n = 0; $open = 0; $visits = 0; $touched = 0
    foreach ($m in @($Model.outlook.machines)) {
        $fix = @($m.defects | Where-Object { $Rules -contains $_ })
        if ([int]$m.counted -gt 0) { $sum += ([double]$m.verified + @($fix | Where-Object { @($m.verifiable) -contains $_ }).Count) / [double]$m.counted; $n++ }
        if (@($m.defects | Where-Object { $Rules -notcontains $_ -and (Get-RuleRisk $_) -eq 3 }).Count -gt 0) { $open++ }
        $visits += $fix.Count; if ($fix.Count -gt 0) { $touched++ }
    }
    $score = $null; if ($n -gt 0) { $score = $sum / $n }
    # A control of NIS2 or ISO follows when all the rules it waits for are ticked.
    $other = @{}
    foreach ($fw in @('nis2', 'iso27001')) {
        $s = 0.0; $k = 0
        foreach ($m in @($Model.outlook.machines)) {
            if ($m.controls.PSObject.Properties.Name -notcontains $fw) { continue }
            $c = $m.controls.$fw; $k++
            $s += ([double]$c.verified + @($c.waiting | Where-Object { @($_ -split ' ' | Where-Object { $Rules -notcontains $_ }).Count -eq 0 }).Count) / [double]$c.counted
        }
        if ($k -gt 0) { $other[$fw] = $s / $k }
    }
    return [PSCustomObject]@{ Score = $score; Open = $open; Corrections = $visits; Machines = $touched; Other = $other }
}

function Get-CardPictures {
    # The pictures of the command guide, read once.
    if ($null -eq $script:CardPictures) {
        $script:CardPictures = [PSCustomObject]@{ cards = $null; icons = $null }
        $p = Join-Path $ProjectRoot 'CONFIG\command-cards.json'
        if (Test-Path -LiteralPath $p) { $script:CardPictures = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json }
    }
    return $script:CardPictures
}

function Get-CardText {
    # A text of the rule's card in the command guide, '' when it has none.
    param([string]$Rule, [string]$Name)
    $t = Get-FleetText -Key "report.anssi.measures.$Rule.defect.$Name" -Default $script:NoText
    if ($t -ceq $script:NoText) { return '' }
    return (Format-FleetTypography $t)
}

function New-PairHtml {
    # Two things and the link between them, open or cut.
    param($Pair, [bool]$Cut)
    $icons = (Get-CardPictures).icons
    $draw = { param($n, $w) "<svg viewBox=""0 0 24 24"" width=""$w"" height=""$w"" fill=""none"" stroke=""currentColor"" stroke-width=""1.6"" stroke-linecap=""round"" stroke-linejoin=""round"" aria-hidden=""true"">$($icons.$n)</svg>" }
    $x = ''; $c = 'ln'; if ($Cut) { $c = 'ln cut'; $x = "<svg viewBox=""0 0 24 24"" width=""13"" height=""13"" fill=""none"" stroke=""currentColor"" stroke-width=""3.4"" stroke-linecap=""round"" aria-hidden=""true""><path d=""M5 5l14 14M19 5 5 19""/></svg>" }
    return "<div class=""pr""><i class=""nd"">$(& $draw "$($Pair[0])" 30)</i><i class=""$c"">$x</i><i class=""nd"">$(& $draw "$($Pair[1])" 30)</i></div>"
}

function New-CorrectionPicture {
    <#
    .SYNOPSIS
        What a defect exposes and what its correction changes: the picture and
        the words of the command guide. '' for a rule without a card.
    #>
    param([Parameter(Mandatory)][string]$Rule)
    $e = { param($t) ConvertTo-HtmlText $t }
    $all = (Get-CardPictures).cards
    $s = $null; if ($null -ne $all -and $all.PSObject.Properties.Name -contains "$Rule.defect") { $s = $all."$Rule.defect" }
    $b = Get-CardText $Rule 'card.b'; $g = Get-CardText $Rule 'card.g'
    if ($null -eq $s -or -not $b -or -not $g) { return '' }
    $facts = @(Get-CardText $Rule 'who'; Get-CardText $Rule 'eff')
    if ($s.restart) { $facts += (L 'fleetDrift.html.fix.restart' 'Restart needed') } else { $facts += (L 'fleetDrift.html.fix.noRestart' 'No restart') }
    $facts += (Get-CardText $Rule 'card.rev')
    $h = "<div class=""ba""><div class=""be""><h4>$(& $e (L 'fleetDrift.html.fix.before' 'What the defect exposes'))</h4>$(New-PairHtml $s.before $false)<p><b>$(& $e $b)</b>$(& $e (Get-CardText $Rule 'card.bt'))</p></div>"
    $h += "<div class=""af""><h4>$(& $e (L 'fleetDrift.html.fix.after' 'What the correction changes'))</h4>$(New-PairHtml $s.after ([bool]$s.cut))<p><b>$(& $e $g)</b>$(& $e (Get-CardText $Rule 'card.gt'))</p></div></div>"
    return ($h + '<p class="fx">' + ((@($facts | Where-Object { $_ }) | ForEach-Object { '<span>' + (& $e $_) + '</span>' }) -join '') + '</p>')
}

function Get-RiskWord {
    param([int]$Risk)
    switch ($Risk) {
        3 { return (L 'fleetDrift.html.riskWord.high' 'High') }
        2 { return (L 'fleetDrift.html.riskWord.medium' 'Medium') }
        default { return (L 'fleetDrift.html.riskWord.low' 'Limited') }
    }
}

function Get-SharedPrefix {
    # How many characters every name begins with, up to a hyphen: in a narrow
    # column, "PC-" on each one says nothing.
    param([object[]]$Names)
    $n = @($Names | ForEach-Object { "$_" })
    if ($n.Count -lt 2) { return 0 }
    $at = $n[0].IndexOf('-') + 1
    if ($at -le 0) { return 0 }
    $p = $n[0].Substring(0, $at)
    if (@($n | Where-Object { -not $_.StartsWith($p, [System.StringComparison]::Ordinal) -or $_.Length -le $at }).Count -gt 0) { return 0 }
    return $at
}

function New-FleetPlanHtml {
    <#
    .SYNOPSIS
        What to correct, by risk, as a list one ticks; beside it, where the
        ticked ones lead. High risks are ticked to begin with.
    #>
    param([Parameter(Mandatory)]$Model, [int]$Max = 12)
    $e = { param($t) ConvertTo-HtmlText $t }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section id=""first""><h2>$(& $e (L 'fleetDrift.html.h.first' 'The action plan'))</h2>")
    $top = @($Model.priorities | Select-Object -First $Max)
    $recent = [int]$Model.fleet.inScope - [int]$Model.fleet.states.silent
    if ($recent -le 0) {
        [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.noneRecent' 'No workstation has a recent scan: what to correct today is not known.'))</p></section>")
        return $sb.ToString()
    }
    if ($top.Count -eq 0) {
        [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.noDefects' 'No defect was observed on the workstations scanned recently.'))</p></section>")
        return $sb.ToString()
    }
    # Ten in the headline and eight here: say where the two went.
    $quiet = ''; if ([int]$Model.fleet.states.silent -gt 0) { $quiet = ' ' + (L 'fleetDrift.html.sub.notSilent' 'Silent workstations are not counted here.') }
    [void]$sb.Append("<p class=""sub"">$(& $e (L 'fleetDrift.html.sub.first' 'Order set by Kivigi: first what opens a workstation to an attack, then what makes it worse, then traces and organisation. At equal risk, what affects the most workstations.'))$(& $e $quiet)</p>")

    $ticked = @($top | Where-Object { $_.risk -eq 3 } | ForEach-Object { $_.item })
    if ($ticked.Count -eq 0) { $ticked = @($top | ForEach-Object { $_.item }) }
    # Up to twelve workstations, one column each, the most defects first;
    # beyond that, a bar for each correction.
    $cols = @($Model.machines | Where-Object { $_.status -eq 'active' -and $_.state -ne 'silent' } | Sort-Object @{ Expression = { @($_.defects).Count }; Descending = $true }, @{ Expression = { $_.label } } | ForEach-Object { $_.label })
    $grid = $cols.Count -le 12
    $class = 'bars'; if ($grid) { $class = 'grid'; if ($cols.Count -gt 8) { $class = 'grid many' } }
    $tick = Get-DashIcon 'check' 14 '3.6'
    [void]$sb.Append("<div class=""plan""><div class=""card pl""><table class=""$class""><thead><tr><th scope=""col"" class=""c0"">$(& $e (L 'fleetDrift.html.col.fix' 'Correction'))</th><th scope=""col"" class=""c1"">$(& $e (L 'fleetDrift.html.col.risk' 'Risk'))</th>")
    if ($grid) {
        # On two lines without the hyphen, or upright when there are many.
        $cut = Get-SharedPrefix $cols; $split = '<span class="hy">-</span><br>'; if ($cols.Count -gt 8) { $split = '-' }
        foreach ($c in $cols) { [void]$sb.Append("<th scope=""col"" title=""$(& $e $c)""><span>$((& $e $c.Substring($cut)) -replace '-(?=[^-]*$)', $split)</span></th>") }
    } else { [void]$sb.Append("<th scope=""col"" class=""c2"">$(& $e (L 'fleetDrift.html.nav.machines' 'Workstations'))</th>") }
    [void]$sb.Append('</tr></thead><tbody>')
    $span = 3; if ($grid) { $span = 2 + $cols.Count }
    $base = (Get-FleetPlanFigure -Model $Model).Score
    $culture = $script:Invariant; if ($script:PageLanguage -eq 'fr') { $culture = [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR') }
    $pays = @($Model.outlook.machines | ForEach-Object { $_.verifiable })
    $paper = ''; $drawn = 0
    foreach ($it in $top) {
        $n = [int]$it.machinesWithDefect; $all = [int]$it.machinesScanned
        $cnt = L 'fleetDrift.html.onMachines' '{n} of {total} workstations' @{ n = $n; total = $all }
        $new = ''; if ([int]$it.worsened -gt 0) { $new = ', ' + (L 'fleetDrift.html.newOn' '{n} new' @{ n = [int]$it.worsened }) }
        # What this correction alone brings to the score.
        $worth = ''; $gain = ''
        if ($null -ne $base) { $gain = [math]::Round(100 * ((Get-FleetPlanFigure -Model $Model -Rules @($it.item)).Score - $base), 1); if ($gain -ge 0.1) { $worth = ', ' + (L 'fleetDrift.html.worth' '+{n} {n|pt|pts}' @{ n = $gain.ToString('0.#', $culture) }) } elseif ($pays -notcontains $it.item) { $worth = ', ' + (L 'fleetDrift.html.worthNone' '0 pts') } }
        $pic = New-CorrectionPicture -Rule $it.item; $more = ''
        if ($pic) { $more = "<button type=""button"" class=""ey js-only"" aria-expanded=""false"" aria-controls=""why-$($it.item)"" title=""$(& $e (L 'fleetDrift.html.fix.see' 'See what it changes'))""><span class=""vh"">$(& $e (L 'fleetDrift.html.fix.see' 'See what it changes'))</span>$(Get-DashIcon 'chev' 16 '2.2')</button>" }
        $ck = ''; $on = ''; if ($ticked -contains $it.item) { $ck = ' checked'; $on = ' class="on"' }
        $name = & $e (Format-FleetTypography $it.action)
        # The line of this correction in the plan one copies.
        $line = L 'fleetDrift.html.copy.line' '{action} ({rule}, {risk}): {names}' @{ action = (Format-FleetTypography $it.action); rule = $it.item; risk = (Get-RiskName $it.risk).ToLowerInvariant(); names = (@($it.machines) -join ', ') }
        [void]$sb.Append("<tr$on><th scope=""row""><div><input type=""checkbox"" data-line=""$(& $e $line)"" id=""fix-$($it.item)"" data-fix=""$($it.item)"" data-risk=""$($it.risk)""$ck><label for=""fix-$($it.item)"">$name<small>$(& $e $it.item), $(& $e ($cnt + $new + $worth))</small></label>$more</div></th><td class=""c1""><span class=""chip r$($it.risk)"" title=""$(& $e (Get-RiskName $it.risk))"">$(& $e (Get-RiskWord $it.risk))</span></td>")
        if ($grid) {
            foreach ($c in $cols) {
                if (@($it.machines) -contains $c) { [void]$sb.Append("<td><span class=""dt k$($it.risk)"">$tick<span class=""vh"">$(& $e (Get-CellName 'defect'))</span></span></td>") }
                else { [void]$sb.Append('<td><span class="dt"></span></td>') }
            }
        } else {
            [void]$sb.Append("<td class=""c2""><div class=""bar1 k$($it.risk)"" aria-hidden=""true""><i style=""flex:$n""></i><u style=""flex:$($all - $n)""></u></div><p>$(Format-MachineNames $it.machines -Max 4)</p></td>")
        }
        [void]$sb.Append('</tr>')
        if ($pic) {
            [void]$sb.Append("<tr class=""wy"" id=""why-$($it.item)""><td class=""wd"" colspan=""$span"">$pic</td></tr>")
            if ($drawn -lt 4) { $drawn++; $paper += "<article><h3><span class=""rid"">$(& $e $it.item)</span> $name</h3>$pic</article>" }
        }
    }
    [void]$sb.Append('</tbody></table></div>')

    # The estimate. The list of each workstation is in the page, by number and
    # not by name: the script needs the counts, not whose they are.
    $f = Get-FleetPlanFigure -Model $Model -Rules $ticked
    $now = Get-FleetPlanFigure -Model $Model
    $high = @($Model.priorities | Where-Object { $_.risk -eq 3 } | ForEach-Object { $_.item }) -join ' '
    $data = (@($Model.outlook.machines) | ForEach-Object { "$([int]$_.verified)/$([int]$_.counted)/$(@($_.defects) -join ' ')" }) -join '|'
    $a = Get-PointCount $now.Score; $b = Get-PointCount $f.Score
    $pct = ConvertTo-HtmlText (L 'fleetDrift.html.pct' '{n}%')
    $was = ConvertTo-HtmlText (L 'fleetDrift.html.sim.was' 'today {n}')
    $more = ''
    foreach ($fw in @('nis2', 'iso27001')) {
        if (-not $f.Other.ContainsKey($fw)) { continue }
        $more += " data-$fw=""" + ((@($Model.outlook.machines) | Where-Object { $_.controls.PSObject.Properties.Name -contains $fw } | ForEach-Object { $c = $_.controls.$fw; "$([int]$c.verified)/$([int]$c.counted)/$(@($c.waiting) -join ',')" }) -join '|') + '"'
    }
    $who = ''; if ($Model.client) { $who = " - $($Model.client)" }
    $top1 = (L 'fleetDrift.html.h.first' 'The action plan') + $who + ', ' + (Format-Day $Model.window.end)
    $last = L 'fleetDrift.html.copy.score' 'Estimated ANSSI score: {score} (today {now})' @{ now = (Format-Pct $now.Score) }
    $more += " data-head=""$(& $e $top1)"" data-foot=""$(& $e $last)"""
    [void]$sb.Append("<aside class=""card sim""$more data-m=""$data"" data-pays=""$(@($pays | Sort-Object -Unique) -join ' ')"" data-high=""$high"" data-pct=""$pct""><h3>$(& $e (L 'fleetDrift.html.sim.title' 'With the ticked corrections'))</h3>")
    $arc = 'M30.3 156A92 92 0 1 1 189.7 156'; $mxg = ''; $mxs = ''
    if ($null -ne $Model.outlook.anssi.highest) {
        $mxg = "<path class=""g3"" pathLength=""100"" stroke-dasharray=""1 200"" stroke-dashoffset=""-$(Get-PointCount $Model.outlook.anssi.highest)"" d=""$arc""/>"
        $mxs = '<br>' + (& $e (L 'fleetDrift.html.sim.highest' '{max} at most' @{ max = (Format-Pct $Model.outlook.anssi.highest) }))
    }
    [void]$sb.Append("<div class=""gauge""><svg viewBox=""0 0 220 172"" aria-hidden=""true""><path class=""g0"" d=""$arc""/><path class=""g1"" id=""sim-bar"" pathLength=""100"" stroke-dasharray=""$b 200"" d=""$arc""/><path class=""g2"" pathLength=""100"" stroke-dasharray=""$a 200"" d=""$arc""/>$mxg</svg>")
    [void]$sb.Append("<p><b id=""sim-score"" aria-live=""polite"">$(& $e (Format-Pct $f.Score))</b><span>$(& $e (L 'fleetDrift.html.sim.score' 'Estimated ANSSI score'))</span><small>$($was.Replace('{n}', (& $e (Format-Pct $now.Score))))$mxs</small></p></div>")
    if ($f.Other.Count -gt 0) {
        [void]$sb.Append('<div class="fo">')
        foreach ($fw in @('nis2', 'iso27001')) { if ($f.Other.ContainsKey($fw)) { [void]$sb.Append("<p>$(& $e (Get-FrameworkName $fw -Short))<b id=""sim-$fw"">$(& $e (Format-Pct $f.Other[$fw]))</b><small>$($was.Replace('{n}', (& $e (Format-Pct $now.Other[$fw]))))</small></p>") } }
        [void]$sb.Append('</div>')
    }
    [void]$sb.Append("<dl><div><dt>$(& $e (L 'fleetDrift.html.sim.open' 'Workstations with a high-risk defect'))</dt><dd><b id=""sim-open"">$($f.Open)</b><small>$($was.Replace('{n}', "$($now.Open)"))</small></dd></div>")
    [void]$sb.Append("<div><dt>$(& $e (L 'fleetDrift.html.sim.work' 'Corrections to make'))</dt><dd><b id=""sim-work"">$($f.Corrections)</b></dd></div><div><dt>$(& $e (L 'fleetDrift.html.sim.machines' 'Workstations to work on'))</dt><dd><b id=""sim-machines"">$($f.Machines)</b></dd></div></dl>")
    [void]$sb.Append("<div class=""pre js-only"" role=""group"" aria-label=""$(& $e (L 'fleetDrift.html.sim.tick' 'Tick'))""><button type=""button"" data-tick=""3"">$(& $e (L 'fleetDrift.html.sim.high' 'High risks'))</button><button type=""button"" data-tick=""1"">$(& $e (L 'fleetDrift.html.sim.all' 'All'))</button><button type=""button"" data-tick=""9"">$(& $e (L 'fleetDrift.html.sim.none' 'None'))</button></div>")
    [void]$sb.Append("<button type=""button"" class=""btn js-only"" id=""copyplan"" data-done=""$(& $e (L 'fleetDrift.html.msg.copied' 'Copied'))"">$(& $e (L 'fleetDrift.html.copy.plan' 'Copy the plan'))</button>")
    $note = L 'fleetDrift.html.sim.note' 'An estimate: a ticked rule counts as verified if one scan can show it. Otherwise the defect goes, but the rule stays to complete and the score does not move.'
    if ($f.Other.Count -gt 0) { $note += ' ' + (L 'fleetDrift.html.sim.xref' 'NIS2 and ISO 27001 follow through the Kivigi cross-reference.') }
    [void]$sb.Append("<p>$(& $e $note)</p></aside></div>")
    # On paper nothing opens: the first corrections are drawn below the plan.
    if ($paper) { [void]$sb.Append("<div class=""paper""><h3 class=""oh"">$(& $e (L 'fleetDrift.html.fix.paper' 'The first corrections in pictures'))</h3><div class=""pp"">$paper</div></div>") }
    $rest = @($Model.priorities).Count - $top.Count
    if ($rest -gt 0) { [void]$sb.Append("<p class=""note""><a href=""#rules"">$(& $e (L 'fleetDrift.html.restFirst' '{n} other {n|defect is|defects are} in the rule by rule grid.' @{ n = $rest }))</a></p>") }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

function Format-MachineLinks {
    # Names that open the workstation in the list below.
    param([object[]]$Names, [int]$Max = 5)
    # The comma stays with its name: a button is a box, and lines break after one.
    $show = @($Names | Select-Object -First $Max); $n = @()
    for ($i = 0; $i -lt $show.Count; $i++) {
        $t = ConvertTo-HtmlText $show[$i]; $sep = ''; if ($i -lt $show.Count - 1) { $sep = ',' }
        $n += "<span class=""nw""><button type=""button"" class=""go"" data-open=""$t"">$t</button>$sep</span>"
    }
    if (@($Names).Count -le $Max) { return ($n -join ' ') }
    return (($n -join ' ') + ' ' + (L 'fleetDrift.html.more' 'and {n} more' @{ n = (@($Names).Count - $Max) }))
}

function Get-SignalText {
    # Title, what was seen, what to do about it. Dates are those of the scans
    # on either side: the change itself happened somewhere between them.
    param([Parameter(Mandatory)]$Signal, [Parameter(Mandatory)]$Model)
    $s = $Signal
    $what = ''; if (@($s.rules).Count -gt 0) { $what = Get-RuleAction $s.rules[0] }
    $v = @{ n = [int]$s.count; total = [int]$s.total; rule = ''; rules = (@($s.rules) -join ', '); machine = ''; action = $what; from = ''; to = '' }
    if (@($s.rules).Count -gt 0) { $v.rule = $s.rules[0] }
    if (@($s.machines).Count -gt 0) { $v.machine = $s.machines[0] }
    if ($s.from) { $v.from = Format-Day $s.from }
    if ($s.to) { $v.to = Format-Day $s.to }
    switch ($s.kind) {
        'together' { return @(
            (L 'fleetDrift.html.sig.together.t' '{n} workstations lost rule {rule} at the same time' @{ n = $v.n; rule = $v.rule }),
            (L 'fleetDrift.html.sig.together.x' 'Between {from} and {to}.' @{ from = $v.from; to = $v.to }),
            (L 'fleetDrift.html.sig.together.d' 'One cause may explain them all: a policy, an update or a program installed in those days. Look for it before correcting one by one.')) }
        'returned' { return @(
            (L 'fleetDrift.html.sig.returned.t' 'A corrected defect is back: rule {rule}' @{ rule = $v.rule }),
            (L 'fleetDrift.html.sig.returned.x' 'To do again: {action}.' @{ action = $v.action }),
            (L 'fleetDrift.html.sig.returned.d' 'Find what undoes the correction, such as a policy or a program, or it will come back again.')) }
        'slide' { return @(
            (L 'fleetDrift.html.sig.slide.t' '{machine} gets worse at every scan' @{ machine = $v.machine }),
            (L 'fleetDrift.html.sig.slide.x' 'Something new at each of its last {n} scans, since {from}: {rules}.' @{ n = $v.n; from = $v.from; rules = $v.rules }),
            (L 'fleetDrift.html.sig.slide.d' 'See who changes its settings, and how, before correcting: otherwise the next scan may well show one more.')) }
        'burst' { return @(
            (L 'fleetDrift.html.sig.burst.t' '{n} rules fell at once on {machine}' @{ n = $v.n; machine = $v.machine }),
            (L 'fleetDrift.html.sig.burst.x' 'Between {from} and {to}: {rules}.' @{ from = $v.from; to = $v.to; rules = $v.rules }),
            (L 'fleetDrift.html.sig.burst.d' 'One event may explain them: a reinstallation, a support visit or a new program.')) }
        'common' { return @(
            (L 'fleetDrift.html.sig.common.t' '{action}: needed on {n} of {total} workstations' @{ action = $v.action; n = $v.n; total = $v.total }),
            (L 'fleetDrift.html.sig.common.x' 'The same defect, ANSSI rule {rule}:' @{ rule = $v.rule }),
            (L 'fleetDrift.html.sig.common.d' 'So common a defect often comes from a shared setting. Check the policy or the update server first: one correction there may be enough.')) }
        'chain' {
            $said = @($s.rules | ForEach-Object { Get-CardText $_ 'card.b' } | Where-Object { $_ })
            $fix = @($s.rules | ForEach-Object { Get-RuleAction $_ }) | Select-Object -First 1
            return @(
            (L 'fleetDrift.html.sig.chain.t' '{machine}: {n} defects open the way to one another' @{ machine = $v.machine; n = $v.n }),
            (($said -join (', ' + (L 'fleetDrift.html.sig.chain.then' 'then') + ' ')) + '.'),
            (L 'fleetDrift.html.sig.chain.d' 'Nothing shows that it was used. Correcting one link is enough to break the chain. The first: {action}.' @{ action = $fix })) }
        'few' {
            $all = 0; $held = 0
            foreach ($t in @($s.trace)) { $all += [int]$t.defects; if (@($s.machines) -contains $t.machine) { $held += [int]$t.defects } }
            return @(
            (L 'fleetDrift.html.sig.few.t' '{n} {n|workstation holds|workstations hold} {share} of the defects' @{ n = $v.n; share = (Format-Pct ($held / [math]::Max(1, $all))) }),
            (L 'fleetDrift.html.sig.few.x' '{held} defects of {all}, on {n} of the {total} workstations scanned recently:' @{ held = $held; all = $all; n = $v.n; total = $v.total }),
            (L 'fleetDrift.html.sig.few.d' 'Begin with them: that is where one visit corrects the most.')) }
        'unread' {
            return @(
            (L 'fleetDrift.html.sig.unread.t' '{share} of the score waits for evidence, not for a correction' @{ share = (Format-Pct $Model.outlook.anssi.toComplete) }),
            (L 'fleetDrift.html.sig.unread.x' 'No workstation shows enough to settle {n|rule|rules} {rules}.' @{ n = $v.n; rules = $v.rules }),
            (L 'fleetDrift.html.sig.unread.d' 'Run the scans as administrator, then complete by hand what a workstation cannot show. The ANSSI report says what is missing.')) }
        default { return @(
            (L 'fleetDrift.html.sig.silent.t' '{n} {n|workstation is|workstations are} out of sight' @{ n = $v.n }),
            (L 'fleetDrift.html.sig.silent.x' 'No scan for more than {days} days: {n|its|their} state today is not known.' @{ days = [int]$Model.window.silentDays; n = $v.n }),
            (L 'fleetDrift.html.sig.silent.d' 'Scan {n|it|them}, or mark {n|it|them} as retired if {n|it is|they are} no longer used.' @{ n = $v.n })) }
    }
}

function New-SignalSvg {
    <#
    .SYNOPSIS
        What the signal says, drawn from the same scans. It repeats the text,
        so a reader without the picture loses nothing.
    #>
    param([Parameter(Mandatory)]$Signal, [Parameter(Mandatory)]$Model)
    $s = $Signal
    $e = { param($t) ConvertTo-HtmlText $t }
    $cap = { param($x, $y, $t, $at = 'middle', $c = '') "<text class=""$c"" x=""$(Format-Num $x)"" y=""$(Format-Num $y)"" text-anchor=""$at"">$(ConvertTo-HtmlText $t)</text>" }
    $box = { param($x, $y, $w, $h, $c, $rx = 6) "<rect class=""$c"" x=""$(Format-Num $x)"" y=""$(Format-Num $y)"" width=""$(Format-Num $w)"" height=""$(Format-Num $h)"" rx=""$rx""/>" }
    # The end of a name tells workstations apart, so it is the start that goes.
    $clip = { param($t, $n) if ("$t".Length -gt $n) { [string][char]0x2026 + "$t".Substring("$t".Length - $n + 1) } else { "$t" } }
    $g = ''; $tall = 160
    switch ($s.kind) {
        'slide' {
            # One column a scan: what it added on top of what was already there.
            $steps = @(@($s.trace) | Select-Object -Last 5)
            $early = @(); foreach ($t in @(@($s.trace) | Select-Object -First (@($s.trace).Count - $steps.Count))) { $early += @($t.rules) }
            $n = $steps.Count + 1; $cw = 340.0 / $n; $max = @($s.trace | ForEach-Object { @($_.rules) }).Count
            $bh = [math]::Min(34.0, 120.0 / $max); $held = @($early)
            $g += (& $box 4 131 ($cw - 8) 3 'bl' 1) + (& $cap ($cw / 2) 152 (Format-Day $s.from -Short))
            for ($i = 0; $i -lt $steps.Count; $i++) {
                $x = ($i + 1) * $cw + 4; $k = 0
                foreach ($rule in @($held) + @($steps[$i].rules)) {
                    $c = 'dd'; $tc = 'td2'; if ($k -ge $held.Count) { $c = 'rd'; $tc = 'ton' }
                    $y = 128 - ($k + 1) * $bh
                    $g += & $box $x $y ($cw - 8) ($bh - 4) $c
                    if ($bh -ge 17) { $g += & $cap ($x + ($cw - 8) / 2) ($y + $bh / 2 + 3) $rule 'middle' $tc }
                    $k++
                }
                $held = @($held) + @($steps[$i].rules)
                $g += (& $box $x 131 ($cw - 8) 3 'bl' 1) + (& $cap ($x + ($cw - 8) / 2) 152 (Format-Day $steps[$i].at -Short))
            }
        }
        'common' {
            $who = @($s.machines); $names = @($Model.outlook.machines | ForEach-Object { $_.label })
            $names = @($names | Where-Object { $who -contains $_ }) + @($names | Where-Object { $who -notcontains $_ })
            $off = $names.Count - $who.Count
            if ($who.Count -le 7 -and $off -le 7) {
                # Named, those with the defect tied to it, the others beside them.
                $most = [math]::Max($who.Count, $off); $q = [math]::Min(30.0, 200.0 / $most); $tall = [math]::Max(60, $most * $q); $mid = $tall / 2
                $pre = Get-SharedPrefix $names
                foreach ($col in 0, 1) {
                    $set = @($names | Select-Object -First $who.Count); $x = 86; $c = 'rd'; $tc = 'ton'
                    if ($col) { $set = @($names | Select-Object -Skip $who.Count); $x = 218; $c = 'bl0'; $tc = '' }
                    $y0 = $mid - $set.Count * $q / 2
                    for ($i = 0; $i -lt $set.Count; $i++) {
                        $y = $y0 + $i * $q + $q / 2
                        if (-not $col) { $g += "<path class=""l1"" d=""M40 $(Format-Num $mid)C66 $(Format-Num $mid) 60 $(Format-Num $y) 86 $(Format-Num $y)""/>" }
                        $g += (& $box $x ($y - $q / 2 + 2) 122 ($q - 4) $c 6) + (& $cap ($x + 61) ($y + 4.5) (& $clip $set[$i].Substring($pre) 14) 'middle' $tc)
                    }
                }
                $g += "<circle class=""hub"" cx=""24"" cy=""$(Format-Num $mid)"" r=""23""/>" + (& $cap 24 ($mid + 5) $s.rules[0] 'middle' 'thub')
            } else {
                # A square for each workstation, those with the defect first.
                $per = [math]::Ceiling([math]::Sqrt($names.Count * 2.4)); $w = [math]::Min(26.0, 340.0 / $per)
                while ([math]::Ceiling($names.Count / $per) * $w -gt 150) { $per++; $w = [math]::Min(26.0, 340.0 / $per) }
                for ($i = 0; $i -lt $names.Count; $i++) { $c = 'bl0'; if ($i -lt $who.Count) { $c = 'rd' }; $g += & $box (($i % $per) * $w) (4 + [math]::Floor($i / $per) * $w) ($w - 4) ($w - 4) $c 3 }
            }
        }
        'chain' {
            # The links, each with the picture of its card.
            $icons = (Get-CardPictures).icons; $cards = (Get-CardPictures).cards
            $k = $s.rules.Count; $w = 340.0 / $k; $tall = 128
            for ($i = 0; $i -lt $k; $i++) {
                $x = ($i + 0.5) * $w; $icon = 'bug'
                if ($null -ne $cards -and $cards.PSObject.Properties.Name -contains "$($s.rules[$i]).defect") { $icon = $cards."$($s.rules[$i]).defect".icon }
                if ($i -lt $k - 1) { $a = $x + 34; $b = $x + $w - 34; $g += "<path class=""l1 lw"" d=""M$(Format-Num $a) 50H$(Format-Num $b)m-9 -8 9 8-9 8""/>" }
                $g += "<circle class=""bad0"" cx=""$(Format-Num $x)"" cy=""50"" r=""32""/><svg x=""$(Format-Num ($x - 16))"" y=""34"" width=""32"" height=""32"" viewBox=""0 0 24 24"" class=""pi"">$($icons.$icon)</svg>" + (& $cap $x 106 $s.rules[$i] 'middle' 'ink b')
            }
        }
        'few' {
            # A bar for each workstation, as long as its defects: named up to
            # ten, and beyond that a skyline of forty.
            $t = @($s.trace | Select-Object -First 40)
            if ($t.Count -le 10) {
                $pre = Get-SharedPrefix @($t | ForEach-Object { $_.machine }); $max = [math]::Max(1, [int]$t[0].defects)
                $q = [math]::Min(24.0, 200.0 / $t.Count); $tall = $q * $t.Count
                for ($i = 0; $i -lt $t.Count; $i++) {
                    $d = [int]$t[$i].defects; $y = $i * $q; $c = 'bl'; if (@($s.machines) -contains $t[$i].machine) { $c = 'rd' }
                    $wide = [math]::Max(3.0, 192.0 * $d / $max)
                    $g += (& $cap 108 ($y + $q / 2 + 4.5) (& $clip $t[$i].machine.Substring($pre) 14) 'end' 'ink') + (& $box 118 ($y + 3) $wide ($q - 6) $c 4) + (& $cap (118 + $wide + 9) ($y + $q / 2 + 4.5) "$d" 'start' 'ink')
                }
                break
            }
             $w = 340.0 / $t.Count; $max = [math]::Max(1, [int]$t[0].defects)
            for ($i = 0; $i -lt $t.Count; $i++) {
                $d = [int]$t[$i].defects; $q = [math]::Min(34.0, $w * 0.8); $x = ($i + 0.5) * $w; $bar = [math]::Max(3.0, 104.0 * $d / $max)
                $c = 'bl'; if (@($s.machines) -contains $t[$i].machine) { $c = 'rd' }
                $g += & $box ($x - $q / 2) (130 - $bar) $q $bar $c ([math]::Min(6, $q / 4))
            }
        }
        'silent' {
            # Last scan of each, against the days after which one is silent.
            $who = @($s.machines | Select-Object -First 4)
            $end = ConvertFrom-ModelDate $Model.window.end
            $last = @{}; foreach ($m in @($Model.machines)) { if ($who -contains $m.label) { $last[$m.label] = ConvertFrom-ModelDate $m.lastScan } }
            $far = (@($who | ForEach-Object { ($end - $last[$_]).TotalDays }) | Measure-Object -Maximum).Maximum
            $days = [int]$Model.window.silentDays; $far = [math]::Max($far, $days * 1.5)
            $x = { param($d) 334 - 186 * $d / $far }
            $sx = & $x $days; $base = 8 + $who.Count * 31; $tall = $base + 28
            $g += (& $box $sx 2 (340 - $sx) $base 'bl0' 8) + (& $cap 340 ($base + 20) (L 'fleetDrift.html.chart.days' 'last {n} days' @{ n = $days }) 'end')
            for ($i = 0; $i -lt $who.Count; $i++) {
                $y = 20 + $i * 31; $px = Format-Num (& $x ($end - $last[$who[$i]]).TotalDays)
                $g += "<line class=""dot0"" x1=""$px"" x2=""334"" y1=""$y"" y2=""$y""/><circle class=""am"" cx=""$px"" cy=""$y"" r=""6""/>" + (& $cap 0 ($y + 5) (& $clip $who[$i] 16) 'start' 'ink')
            }
        }
        'together' {
            # Between which scans each one lost the rule, and the days they share.
            $rows = @(@($s.trace) | Select-Object -First 4)
            $a = ($rows | ForEach-Object { ConvertFrom-ModelDate $_.from } | Measure-Object -Minimum).Minimum; $b = ($rows | ForEach-Object { ConvertFrom-ModelDate $_.to } | Measure-Object -Maximum).Maximum
            $base = 8 + $rows.Count * 31; $tall = $base + 28
            $span = [math]::Max(1.0, ($b - $a).TotalDays); $x = { param($d) 140 + 196 * ($d - $a).TotalDays / $span }
            $f = & $x (ConvertFrom-ModelDate $s.from); $t = & $x (ConvertFrom-ModelDate $s.to)
            $g += (& $box $f 2 ([math]::Max(4, $t - $f)) $base 'bad0' 4) + (& $cap (($f + $t) / 2) ($base + 20) ((Format-Day $s.from -Short) + ' - ' + (Format-Day $s.to -Short)) $(if (($f + $t) / 2 -gt 270) { 'end' } else { 'middle' }))
            for ($i = 0; $i -lt $rows.Count; $i++) {
                $y = 20 + $i * 31; $p = & $x (ConvertFrom-ModelDate $rows[$i].from); $q = & $x (ConvertFrom-ModelDate $rows[$i].to)
                $g += "<line class=""l1 lw"" x1=""$(Format-Num $p)"" x2=""$(Format-Num $q)"" y1=""$y"" y2=""$y""/><circle class=""ro"" cx=""$(Format-Num $p)"" cy=""$y"" r=""6""/><circle class=""rd"" cx=""$(Format-Num $q)"" cy=""$y"" r=""6""/>" + (& $cap 0 ($y + 5) (& $clip $rows[$i].machine 16) 'start' 'ink')
            }
        }
        'returned' {
            $tall = 124; $tr = @($s.trace); $w = 340.0 / [math]::Max(1, $tr.Count)
            $g += "<line class=""l0 lw"" x1=""$(Format-Num ($w / 2))"" x2=""$(Format-Num (340 - $w / 2))"" y1=""66"" y2=""66""/>"
            for ($i = 0; $i -lt $tr.Count; $i++) {
                $x = ($i + 0.5) * $w; $c = 'bl0'; $m = ''
                if ($tr[$i].state -eq 'ok') { $c = 'ro'; $m = "<path class=""wh"" d=""M$(Format-Num ($x - 8)) 66l6 6 10-11""/>" }
                elseif ($tr[$i].state -eq 'defect') { $c = 'rd'; $m = "<path class=""wh"" d=""M$(Format-Num ($x - 6)) 60l12 12m0-12l-12 12""/>" }
                $g += "<circle class=""$c"" cx=""$(Format-Num $x)"" cy=""66"" r=""21""/>$m" + (& $cap $x 118 (Format-Day $tr[$i].at -Short))
            }
        }
        'burst' {
            $rules = @($s.rules | Select-Object -First 8); $n = $rules.Count; $per = [math]::Ceiling($n / 2)
            foreach ($side in 0, 1) {
                $x0 = $side * 190; $c = 'ro'; if ($side) { $c = 'rd' }
                for ($i = 0; $i -lt $n; $i++) {
                    $x = $x0 + [math]::Floor($i / $per) * 75; $y = 6 + ($i % $per) * 31
                    $g += (& $box $x $y 70 27 $c) + (& $cap ($x + 35) ($y + 18) $rules[$i] 'middle' 'ton')
                }
            }
            $g += "<path class=""ar1"" d=""M156 66h22m-8-8 8 8-8 8""/>" + (& $cap 72 152 (Format-Day $s.from -Short)) + (& $cap 262 152 (Format-Day $s.to -Short))
        }
        'unread' {
            # The score again, with the part that waits for evidence set apart.
            $o = $Model.outlook.anssi; $x = 0.0
            foreach ($p in @(@('ro', $o.verified, 'ok'), @('rp', $o.toComplete, 'partial'), @('rd', $o.defect, 'defect'))) {
                $w = 340 * [double]$p[1]; if ($w -le 0) { continue }
                $y = 20; $h = 44; if ($p[2] -eq 'partial') { $y = 10; $h = 64 }
                $g += & $box $x $y ([math]::Max(2, $w - 3)) $h $p[0] 7
                if ($w -gt 44) { $tc = 'ton'; if ($p[2] -eq 'partial') { $tc = 'ink' }; $g += & $cap ($x + $w / 2 - 1) 48 (Format-Pct $p[1]) 'middle' ($tc + ' b') }
                $x += $w
            }
            $tall = 130; $i = 0; foreach ($rule in @($s.rules | Select-Object -First 7)) { $g += (& $box ($i * 48) 98 43 28 'bl0') + (& $cap ($i * 48 + 21.5) 117 $rule 'middle' 'ink'); $i++ }
        }
    }
    if (-not $g) { return '' }
    return "<svg class=""viz"" viewBox=""0 0 340 $tall"" aria-hidden=""true"">$g</svg>"
}

function New-FleetSignalHtml {
    param([Parameter(Mandatory)]$Model, [int]$Max = 6)
    $e = { param($t) ConvertTo-HtmlText $t }
    $list = @($Model.signals)
    if ($list.Count -eq 0) { return '' }
    # Two of a kind at most, so that one noisy cause does not hide the others,
    # and of the shared defects only the one with the highest risk.
    $shared = @($list | Where-Object { $_.kind -eq 'common' } | Sort-Object @{ Expression = { Get-RuleRisk $_.rules[0] }; Descending = $true }, @{ Expression = { $_.count }; Descending = $true } | Select-Object -First 1)
    $seen = @{}; $pick = @()
    foreach ($s in $list) {
        if ($s.kind -eq 'common' -and $s.rules[0] -ne $shared[0].rules[0]) { continue }
        $seen[$s.kind] = 1 + [int]$seen[$s.kind]; if ($seen[$s.kind] -le 2) { $pick += $s }
    }
    $h = "<section id=""signals"" class=""pg""><h2>$(& $e (L 'fleetDrift.html.h.signals' 'What the scans reveal'))</h2><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.signals' 'Read across the workstations and over time. What was observed comes first; a likely cause is marked as one to check.'))</p>"
    $pick = @($pick | Select-Object -First $Max)
    # Rows that come out full: in pairs with the picture beside the text, in threes, or three then two.
    $fit = 'sigs'; if ($pick.Count -in @(1, 2, 4)) { $fit = 'sigs two' } elseif ($pick.Count -eq 5) { $fit = 'sigs five' }
    $h += "<div class=""$fit"">"
    foreach ($s in $pick) {
        $t = Get-SignalText -Signal $s -Model $Model
        $tag = ''; if ($s.hypothesis) { $tag = "<em>$(& $e (L 'fleetDrift.html.sig.hypothesis' 'To check'))</em> " }
        $who = ''; if (@($s.machines).Count -gt 0 -and $s.kind -notin @('slide', 'burst', 'chain')) { $who = ' ' + (Format-MachineLinks $s.machines) + '.' }
        elseif (@($s.machines).Count -gt 0) { $who = " <button type=""button"" class=""go js-only"" data-open=""$(& $e $s.machines[0])"">$(& $e (L 'fleetDrift.html.sig.open' 'See the workstation'))</button>" }
        $h += "<article class=""card g-$($s.kind)""><h3>$(& $e $t[0])</h3><p>$(& $e $t[1])$who</p><div class=""vz"">$(New-SignalSvg -Signal $s -Model $Model)</div><p class=""do"">$tag$(& $e $t[2])</p></article>"
    }
    return ($h + '</div></section>')
}

function Get-FleetMessage {
    <#
    .SYNOPSIS
        The update for the customer, from the same figures as the page, in
        words that need no explanation. Plain text, ready to edit.
    #>
    param([Parameter(Mandatory)]$Model)
    $nl = "`n"
    $out = @((L 'fleetDrift.html.msg.hello' 'Hello,'), '')
    $out += (L 'fleetDrift.html.msg.intro' 'Here is the security update for your workstations, from {start} to {end}.' @{ start = (Format-Day $Model.window.start); end = (Format-Day $Model.window.end) })
    $p = $Model.posture.anssi
    if ($null -ne $p.end) {
        $t = L 'fleetDrift.html.msg.score' 'Your score against the ANSSI hygiene guide is {score}.' @{ score = (Format-Pct $p.end) }
        if ($null -ne $p.delta) {
            $n = Get-PointCount $p.delta
            $v = @{ n = [math]::Abs($n); m = [int]$p.sameMachines }
            if ($n -gt 0) { $t += ' ' + (L 'fleetDrift.html.msg.up' 'It rose by {n} {n|point|points} on the {m} {m|workstation|workstations} we can compare.' $v) }
            elseif ($n -lt 0) { $t += ' ' + (L 'fleetDrift.html.msg.down' 'It fell by {n} {n|point|points} on the {m} {m|workstation|workstations} we can compare.' $v) }
            else { $t += ' ' + (L 'fleetDrift.html.msg.same' 'It has not changed on the {m} {m|workstation|workstations} we can compare.' @{ m = $v.m }) }
        }
        if ($null -ne $Model.outlook.anssi.highest) { $t += ' ' + (L 'fleetDrift.html.msg.highest' 'Our scans can show {max} at most: some rules need proof that a workstation cannot show.' @{ max = (Format-Pct $Model.outlook.anssi.highest) }) }
        $out += $t
    }
    $top = @($Model.priorities)
    if ($top.Count -gt 0) {
        $high = @($top | Where-Object { $_.risk -eq 3 })
        if ($high.Count -eq 0) { $high = $top }
        $out += ''
        $out += (L 'fleetDrift.html.msg.plan' 'We suggest starting with:')
        foreach ($it in @($high | Select-Object -First 5)) {
            $out += ('- ' + (L 'fleetDrift.html.msg.item' '{action} ({n} {n|workstation|workstations})' @{ action = (Format-FleetTypography $it.action); n = [int]$it.machinesWithDefect }))
        }
        $f = Get-FleetPlanFigure -Model $Model -Rules @($high | Select-Object -First 5 | ForEach-Object { $_.item })
        $now = Get-FleetPlanFigure -Model $Model
        if ($null -ne $f.Score -and (Get-PointCount $f.Score) -gt (Get-PointCount $now.Score)) {
            $out += ''
            $out += (L 'fleetDrift.html.msg.after' 'Once these corrections are made and confirmed by a new scan, we estimate that the score would be about {score}.' @{ score = (Format-Pct $f.Score) })
        }
    } elseif (([int]$Model.fleet.inScope - [int]$Model.fleet.states.silent) -gt 0) {
        $out += (L 'fleetDrift.html.msg.clean' 'No defect was observed on the workstations scanned recently.')
    }
    $quiet = @($Model.machines | Where-Object { $_.state -eq 'silent' } | ForEach-Object { $_.label })
    if ($quiet.Count -gt 0) {
        $names = @($quiet | Select-Object -First 8) -join ', '
        if ($quiet.Count -gt 8) { $names += ' ' + (L 'fleetDrift.html.more' 'and {n} more' @{ n = ($quiet.Count - 8) }) }
        $out += ''
        $out += (L 'fleetDrift.html.msg.silent' '{n} {n|workstation has|workstations have} not been scanned for more than {days} days: {names}. Please tell us when we can reach {n|it|them}, or whether {n|it is|they are} no longer used.' @{ n = $quiet.Count; days = [int]$Model.window.silentDays; names = $names })
    }
    $out += ''
    $out += (L 'fleetDrift.html.msg.bye' 'Kind regards,')
    return ($out -join $nl)
}

function New-FleetMessageHtml {
    <#
    .SYNOPSIS
        The same message as the customer will read it: a header, the score as a
        picture, the corrections as a list. Styles are on the elements, so that
        they survive a paste into an email.
    #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)]$Brand, [Parameter(Mandatory)]$Tones)
    $e = { param($t) ConvertTo-HtmlText $t }
    $p = 'style="margin:0 0 14px"'; $body = ''; $k = 0
    foreach ($block in @((Get-FleetMessage -Model $Model) -split "`n`n")) {
        $k++; $lines = @($block -split "`n"); $items = @($lines | Where-Object { $_.StartsWith('- ') })
        $text = @($lines | Where-Object { -not $_.StartsWith('- ') } | ForEach-Object { & $e $_ }) -join '<br>'
        if ($text) { $body += "<p $p>$text</p>" }
        if ($items.Count -gt 0) { $body += '<ol style="margin:0 0 18px;padding-left:24px">' + ((@($items | ForEach-Object { '<li style="margin:0 0 7px;font-weight:600">' + ((& $e $_.Substring(2)) -replace '\((\d+) ', '($1&nbsp;') + '</li>' })) -join '') + '</ol>' }
        if ($k -eq 2 -and $null -ne $Model.posture.anssi.end) {
            # The two figures the text gives, side by side.
            $high = @($Model.priorities | Where-Object { $_.risk -eq 3 }); if ($high.Count -eq 0) { $high = @($Model.priorities) }
            $now = Get-FleetPlanFigure -Model $Model; $f = Get-FleetPlanFigure -Model $Model -Rules @($high | Select-Object -First 5 | ForEach-Object { $_.item })
            $today = L 'fleetDrift.html.msg.today' 'ANSSI score today'
            if ($null -ne $Model.outlook.anssi.highest) { $today += ', ' + (L 'fleetDrift.html.ofHighest' 'of a possible {max}' @{ max = (Format-Pct $Model.outlook.anssi.highest) }) }
            $cell = { param($bg, $ink, $big, $small) "<td style=""background:$bg;color:$ink;padding:16px 20px;width:50%;vertical-align:top""><span style=""font-size:30px;line-height:36px;font-weight:600"">$(& $e $big)</span><br>$(& $e $small)</td>" }
            $body += '<table role="presentation" cellspacing="0" cellpadding="0" style="width:100%;border-collapse:collapse;margin:0 0 20px;font-size:14px"><tr>' + (& $cell $Brand.SealColor $Tones.On (Format-Pct $Model.posture.anssi.end) $today)
            if ($null -ne $f.Score -and (Get-PointCount $f.Score) -gt (Get-PointCount $now.Score)) { $body += & $cell '#DDF4EC' '#0B5A45' (Format-Pct $f.Score) (L 'fleetDrift.html.msg.then' 'estimated after these corrections') }
            $body += '</tr></table>'
        }
    }
    $to = L 'fleetDrift.html.msg.someone' 'Your customer'; if ($Model.client) { $to = "$($Model.client)" }
    $subject = L 'fleetDrift.html.msg.subject' 'The security of your workstations, as of {date}' @{ date = (Format-Day $Model.window.end) }
    return ("<section id=""send""><div class=""mw""><div class=""mi""><h2>$(& $e (L 'fleetDrift.html.h.send' 'The update for your customer'))</h2><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.send' 'Written from the figures on this page. Read it, change what you like, then copy it into your email. It is left out of the PDF on purpose.'))</p>" +
        "<button type=""button"" class=""btn js-only"" id=""copy"" data-done=""$(& $e (L 'fleetDrift.html.msg.copied' 'Copied'))"">$(& $e (L 'fleetDrift.html.msg.copy' 'Copy the message'))</button><p class=""note"">$(& $e (L 'fleetDrift.html.msg.note' 'Copied with its layout. Nothing is sent from here.'))</p></div>" +
        "<div class=""card mail""><dl><div><dt>$(& $e (L 'fleetDrift.html.msg.to' 'To'))</dt><dd>$(& $e $to)</dd></div><div><dt>$(& $e (L 'fleetDrift.html.msg.re' 'Subject'))</dt><dd><b>$(& $e $subject)</b></dd></div></dl>" +
        "<div id=""msg"" role=""textbox"" aria-multiline=""true"" aria-label=""$(& $e (L 'fleetDrift.html.h.send' 'The update for your customer'))"">$body</div></div></div></section>")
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
        [string]$ConfigDir = '',
        # Above 0: a page of the live view, drawn for the nth time.
        [int]$LiveRevision = 0
    )
    $script:PageLanguage = 'en'; if ($Language -eq 'fr') { $script:PageLanguage = 'fr' }
    if (-not $ConfigDir) { $ConfigDir = Join-Path $ProjectRoot 'CONFIG' }
    $e = { param($t) ConvertTo-HtmlText $t }
    $fws = $script:FleetFrameworks
    $brand = Get-BrandProfile -ConfigDir $ConfigDir
    $tones = Get-BrandTones $brand.SealColor
    # On the brand colour: light text, and the states where it is dark.
    $soft = $tones.On; $badOn = '#C0272D'; $goodOn = '#137547'; $restOn = Get-Tone $brand.SealColor 0.62 0.6; $dimOn = Get-Tone $brand.SealColor 0.82 0.7
    if ($tones.Dark) { $soft = Get-Tone $brand.SealColor 0.86 0.8; $badOn = '#FF8A82'; $goodOn = '#57D9B0'; $restOn = Get-Tone $brand.SealColor 0.46 0.7; $dimOn = Get-Tone $brand.SealColor 0.27 0.8 }
    $title = L 'fleetDrift.html.title' 'Fleet dashboard'
    $brandName = ConvertTo-HtmlText $brand.ProductName
    $empty = ([int]$Model.fleet.machines -eq 0)
    $start = Format-Day $Model.window.start
    $end = Format-Day $Model.window.end
    $sb = New-Object System.Text.StringBuilder

    # --- menu ---
    $links = @(
        @('top', (L 'fleetDrift.html.nav.top' 'Overview'), 'grid'), @('first', (L 'fleetDrift.html.nav.first' 'Action plan'), 'plan'), @('signals', (L 'fleetDrift.html.nav.signals' 'Signals'), 'pulse'), @('trend', (L 'fleetDrift.html.nav.trend' 'Trend'), 'trend'),
        @('machines', (L 'fleetDrift.html.nav.machines' 'Workstations'), 'pc'), @('rules', (L 'fleetDrift.html.nav.rules' 'Rules'), 'shield'), @('changes', (L 'fleetDrift.html.nav.changes' 'Changes'), 'down'), @('send', (L 'fleetDrift.html.nav.send' 'Customer update'), 'mail'))
    if (@($Model.signals).Count -eq 0) { $links = @($links | Where-Object { $_[0] -ne 'signals' }) }
    if ($empty) { $links = @() }
    $who = $brandName; if ($Model.client) { $who = & $e $Model.client } elseif ($Model.anonymized) { $who = & $e (L 'fleetDrift.html.anonymized' 'Anonymised version') }
    $when = L 'fleetDrift.html.window' '{start} to {end}' @{ start = $start; end = $end }
    [void]$sb.Append("$(Get-RingDefs)<div class=""app""><aside class=""side""><div class=""brand"">$(Get-BrandMark -Brand $brand -Size 32)$brandName</div><nav id=""nav"" aria-label=""$(& $e (L 'fleetDrift.html.nav.label' 'Sections'))"">")
    foreach ($a in $links) { [void]$sb.Append("<a href=""#$($a[0])"">$(Get-DashIcon $a[2])<span>$(& $e $a[1])</span></a>") }
    [void]$sb.Append("</nav><div class=""cl""><b>$who</b>")
    if (-not $empty) { [void]$sb.Append("<span>$(& $e (L 'fleetDrift.html.chart.scanned' '{n} {n|workstation|workstations}' @{ n = [int]$Model.fleet.inScope }))</span>") }
    [void]$sb.Append("<span>$(& $e $when)</span></div></aside><main id=""top"">")

    # --- opening ---
    $seg = "<div class=""seg js-only"" role=""group"" aria-label=""$(& $e (L 'fleetDrift.html.fw.label' 'Framework'))"">"
    foreach ($fw in $fws) { $seg += "<button type=""button"" data-setfw=""$fw"" aria-pressed=""$(([string]($fw -eq 'anssi')).ToLowerInvariant())"">$(Get-FrameworkName $fw -Short)</button>" }
    $seg += '</div>'
    [void]$sb.Append("<div class=""pb""><div class=""brand"">$(Get-BrandMark -Brand $brand -Size 30)$brandName</div><span>$who<br>$(& $e $when)</span></div>")
    if ($LiveRevision -gt 0) {
        $say = [ordered]@{
            read = (L 'fleetDrift.html.live.read' 'History read at {time}. A workstation changes here when its next scan arrives.')
            off  = (L 'fleetDrift.html.live.off' 'Last read at {time}. The Kivigi window that feeds this page is closed.')
            lost = (L 'fleetDrift.html.live.lost' 'This browser does not follow the live view: reload the page to see new scans.')
        }
        $attr = ''; foreach ($k in $say.Keys) { $attr += " data-$k=""$(& $e $say[$k])""" }
        [void]$sb.Append("<div class=""lvs js-only"" id=""live"" data-rev=""$LiveRevision""$attr><b><i></i><span data-off=""$(& $e (L 'fleetDrift.html.live.paused' 'Paused'))"">$(& $e (L 'fleetDrift.html.live.on' 'Live'))</span></b><span id=""lsay""></span><button type=""button"" class=""btn"" id=""lgo"" hidden>$(& $e (L 'fleetDrift.html.live.go' 'A new scan has arrived: update the page'))</button></div>")
        [void]$sb.Append("<section class=""card fresh js-only"" id=""fresh"" hidden><h2>$(& $e (L 'fleetDrift.html.live.fresh' 'What just changed'))</h2><ul></ul><button type=""button"" class=""btn"" id=""fok"">$(& $e (L 'fleetDrift.html.live.seen' 'Seen'))</button></section>")
    }
    $worse = ''; if ([int]$Model.fleet.states.regressing -gt 0) { $worse = ' class="bad"' }
    [void]$sb.Append("<header class=""hd""><h1><span$worse>$(& $e (Get-FleetHeadline -Model $Model))</span>")
    $move = $Model.posture.anssi.delta
    if ($null -ne $move) {
        $n = Get-PointCount $move
        if ($n -gt 0) { $also = L 'fleetDrift.html.headline.up' 'The ANSSI score is rising.' } elseif ($n -lt 0) { $also = L 'fleetDrift.html.headline.down' 'The ANSSI score is falling.' } else { $also = L 'fleetDrift.html.headline.held' 'The ANSSI score is holding.' }
        [void]$sb.Append(" $(& $e $also)")
    }
    [void]$sb.Append("</h1>")
    if (-not $empty) { [void]$sb.Append($seg) }
    [void]$sb.Append("<button type=""button"" class=""btn js-only"" id=""print"">$(& $e (L 'fleetDrift.html.print' 'Print'))</button></header>")
    $lead = & $e (@(Get-FleetLocalSummary -Model $Model) -join ' ')
    foreach ($x in @($Model.exposed | Select-Object -First 2)) { $t = & $e $x.label; $lead = $lead.Replace($t, "<span class=""nw"">$t</span>") }
    $reason = Get-LevelReason -Model $Model
    [void]$sb.Append("<p class=""lead"">$lead</p>")
    if ($reason) { [void]$sb.Append("<p class=""why""><b class=""lv $($Model.level)"">$(& $e (Get-LevelName $Model.level))</b> $(& $e $reason)</p>") }
    if (-not $empty) { [void]$sb.Append("<div class=""g1"">$(New-FleetScoreHtml -Model $Model)$(New-FleetNextHtml -Model $Model)</div>$(New-FleetTilesHtml -Model $Model)") }

    if ($AiSummary -or $AiNote) {
        [void]$sb.Append("<section class=""card pad""><h2>$(& $e (L 'fleetDrift.html.h.aiSummary' 'Written summary'))</h2>")
        if ($AiSummary) { [void]$sb.Append("<div class=""ai"">$(& $e $AiSummary)</div>") }
        if ($AiNote) { [void]$sb.Append("<p class=""note"">$(& $e $AiNote)</p>") }
        [void]$sb.Append('</section>')
    }

    # An empty fleet gets the opening, which says what to do, and the method.
    # "No defect" about nobody would be a claim nothing supports.
    if (-not $empty) {
    [void]$sb.Append((New-FleetPlanHtml -Model $Model))
    [void]$sb.Append((New-FleetSignalHtml -Model $Model))

    # --- trend ---
    [void]$sb.Append("<section id=""trend""><div class=""h""><h2>$(& $e (L 'fleetDrift.html.h.posture' 'The fleet over time'))</h2>$seg</div><div class=""tw""><div class=""card pad""><div class=""plot"">$(New-FleetLineSvg -Model $Model)</div>")
    [void]$sb.Append("<p class=""note"">$(& $e (L 'fleetDrift.html.note.posture' 'Average score of the workstations with a recent scan on each date. The line also moves when a workstation joins or goes silent; the change at the top of the page does not.'))</p></div>$(New-FleetWhyHtml -Model $Model)</div></section>")

    # --- workstations ---
    [void]$sb.Append("<section id=""machines"" class=""pg""><div class=""h""><h2>$(& $e (L 'fleetDrift.html.h.machines' 'Workstation by workstation'))</h2>$seg</div>")
    if (@($Model.machines).Count -gt 0) {
        [void]$sb.Append("<p class=""sub"">$(& $e (L 'fleetDrift.html.sub.machines' 'The hollow circle is the score at the start of the period, the solid one the score at the last scan. A workstation is getting worse as soon as one rule does, even if its score holds.'))</p><div class=""card pad"">")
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
        [void]$sb.Append("</div><p class=""empty"" id=""nil"" hidden>$(& $e (L 'fleetDrift.html.noMatch' 'No workstation matches.'))</p></div></div>")
    }
    [void]$sb.Append('</section>')

    # --- rules x workstations ---
    [void]$sb.Append("<section id=""rules"" class=""pg""><h2>$(& $e (L 'fleetDrift.html.h.heatmap' 'Rule by rule, across the fleet'))</h2><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.rules' 'State at the last scan. Rules verified on every workstation, or that no workstation can show, are left out.'))</p><div class=""card pad"">$(New-FleetMatrixHtml -Model $Model)</div></section>")

    # --- what got worse ---
    [void]$sb.Append("<section id=""changes"" class=""pg""><div class=""h""><h2>$(& $e (L 'fleetDrift.html.h.worsened' 'What got worse over the period'))</h2>$seg</div><p class=""sub"">$(& $e (L 'fleetDrift.html.sub.worsened' 'Between the two scans compared on each workstation, silent ones included.'))</p><div class=""card pad"">")
    $compared = @($Model.machines | Where-Object { $null -ne $_.scores.anssi.delta -or $null -ne $_.scores.nis2.delta -or $null -ne $_.scores.iso27001.delta }).Count
    foreach ($fw in $fws) {
        $list = @($Model.worsened.$fw)
        [void]$sb.Append("<div class=""fw fw-$fw""><h3 class=""fwh"">$(& $e (Get-FrameworkName $fw))</h3>")
        if ($compared -eq 0) { [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.noCompare' 'Nothing to compare yet')).</p></div>"); continue }
        if ($list.Count -eq 0) { [void]$sb.Append("<p class=""empty"">$(& $e (L 'fleetDrift.html.nothingWorsened' 'Nothing got worse over the period.'))</p></div>"); continue }
        if ($fw -eq 'anssi') { [void]$sb.Append((New-FleetLossHtml -Model $Model)) } else { [void]$sb.Append('<ul class="rows fwr">') }
        foreach ($it in $list) {
            if ($fw -eq 'anssi') { break }
            $cnt = (L 'fleetDrift.html.worseOn' 'Worse on {n} {n|workstation|workstations}' @{ n = [int]$it.worsened })
            [void]$sb.Append("<li><span class=""rid"">$(& $e (Get-ItemLabel $it.item))</span><h3>$(& $e (Format-FleetTypography $it.title))</h3><div class=""cnt""><b>$(& $e $cnt)</b><p>$(Format-MachineNames $it.machines)</p></div></li>")
        }
        if ($fw -ne 'anssi') { [void]$sb.Append('</ul>') }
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

    if (-not $empty) { [void]$sb.Append((New-FleetMessageHtml -Model $Model -Brand $brand -Tones $tones)) }

    # --- method ---
    [void]$sb.Append("<section id=""method""><h2>$(& $e (L 'fleetDrift.html.h.method' 'How to read this page'))</h2><div class=""card pad how"">")
    foreach ($t in @(
        @((L 'fleetDrift.html.method.scoresTitle' 'The scores'), (L 'fleetDrift.html.method.scores' 'ANSSI: the share of the rules readable on a workstation that were found verified. NIS2 and ISO: the share of the points covered where nothing was found, through the Kivigi cross-reference. What could not be read is left out of the score, never counted as a failure. The highest possible score is what one scan of the same workstations could confirm.')),
        @((L 'fleetDrift.html.method.baselineTitle' 'The comparison'), (L 'fleetDrift.html.method.baseline' 'The last scan of each workstation is compared with its last scan before the period, or with its first scan in the period.')),
        @((L 'fleetDrift.html.method.statesTitle' 'The states'), (L 'fleetDrift.html.method.states' 'Getting worse: at least one finding is new or more serious, even if others improved. Silent: no scan for more than {days} days. Paused and retired workstations are listed but count in no score.' @{ days = [int]$Model.window.silentDays })),
        @((L 'fleetDrift.html.method.disclaimerTitle' 'The limits'), (L 'fleetDrift.html.method.disclaimer' 'This page shows a technical posture, read on each workstation. It is not a statement of compliance with NIS2 or ISO/IEC 27001, which also cover organisation, processes and evidence that a workstation does not show.')))) {
        [void]$sb.Append("<div><h3>$(& $e $t[0])</h3><p>$(& $e $t[1])</p></div>")
    }
    $made = ''; if ($Model.generatedAt) { $made = L 'fleetDrift.html.generated' 'Generated on {date}' @{ date = (Format-Day $Model.generatedAt) } }
    [void]$sb.Append("</div></section><footer><span><b>$brandName</b> $(& $e "$($Model.productVersion)")</span><span>$(& $e $made)</span></footer></main></div>")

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
        SEAL = $brand.SealColor; ON = $tones.On; ACCENT = $tones.Accent; SOFT = $soft; BAD_ON = $badOn; GOOD_ON = $goodOn; REST_ON = $restOn; DIM_ON = $dimOn; LINK = $tones.Link; TINT = (Get-Tone $brand.SealColor 0.945 0.8)
        PRINT_LEFT = $left; FONTS = (Get-FontFaceCss -FontDir (Join-Path $ProjectRoot 'ASSETS\fonts') -Only @('inter-400-normal', 'inter-500-normal', 'inter-600-normal'))
    }
    foreach ($k in $tokens.Keys) { $tpl = $tpl.Replace('{{' + $k + '}}', [string]$tokens[$k]) }
    # The body goes in last: a name that looks like a token stays a name.
    $page = Set-ContentPolicy $tpl
    # The live view looks at one small file beside it, and at nothing else.
    if ($LiveRevision -gt 0) { $page = $page.Replace("default-src 'none'", "default-src 'none'; frame-src 'self' file:") }
    return $page.Replace('{{BODY}}', $sb.ToString())
}

function Get-FleetLiveState {
    <#
    .SYNOPSIS
        The small file the live page looks at: which drawing is the last one,
        and when the history was last read. It names nobody.
    .DESCRIPTION
        A page opened from a folder may not read another file, but it may show
        one in a frame, and that one may speak to it. So there is no server, no
        open port, and nothing leaves the folder.
    #>
    param([Parameter(Mandatory)][int]$Revision, [Parameter(Mandatory)][datetime]$ReadUtc, [switch]$Stopped)
    $on = '1'; if ($Stopped) { $on = '0' }
    $js = "parent.postMessage(document.documentElement.getAttribute('data-v'),'*');"
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($js)))
    $v = "$Revision|$($ReadUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant))|$on"
    return "<!DOCTYPE html><html lang=""en"" data-v=""$v""><head><meta charset=""utf-8""><meta http-equiv=""Content-Security-Policy"" content=""default-src 'none'; script-src 'sha256-$hash'""><title>Kivigi</title></head><body><script>$js</script></body></html>"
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
    New-FleetLineSvg, New-FleetMatrixHtml, New-FleetTilesHtml, Get-FleetLocalSummary, Get-FleetSeverityLevel,
    Get-FleetLiveState, Get-AnonLabel, Set-FleetDashboardZone, Get-PageDay
