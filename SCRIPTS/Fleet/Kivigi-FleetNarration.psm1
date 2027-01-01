# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - opt-in AI narrative for the fleet drift dashboard (Phase
    8.2c, design 6.3-R4, R8, R9, R12).
.DESCRIPTION
    The dashboard is complete without this module: its summary is written
    from the numbers, offline and free. This module adds, on request only,
    a 200-400 word narrative from the Narration tier of the hardened AI
    client, under a per-dashboard ceiling (USD 1.00 by default).

    WHAT LEAVES THE MACHINE (6.3-R12)

    Only aggregates: counts of machines per state, posture per framework at
    the start and end of the window, and the measures and controls that
    worsened, by their public id and title, with a machine COUNT. No machine
    label, hostname, serial, id or date of an individual scan is ever put in
    the prompt.

    That is enforced twice. ConvertTo-FleetNarrationInput is written from the
    model's aggregate fields only, never from its machine list. Then
    Assert-NoMachineIdentifiersInInput refuses the prompt if any identifier
    of the fleet (every hostname, serial, label and id the store knows), an
    IPv4 address, an e-mail address, a hex run or a serial-like token appears
    in it. Refusal is an exception: the narrative is skipped, the dashboard
    is still written, and nothing is sent.
#>

Set-StrictMode -Version 1.0

$script:Invariant = [System.Globalization.CultureInfo]::InvariantCulture

function Format-Share {
    param($Value)
    if ($null -eq $Value) { return 'not measurable' }
    return ([int][math]::Round([double]$Value * 100, [System.MidpointRounding]::AwayFromZero)).ToString($script:Invariant) + '%'
}

function Format-Points {
    param($Value)
    if ($null -eq $Value) { return 'n/a' }
    $n = [int][math]::Round([double]$Value * 100, [System.MidpointRounding]::AwayFromZero)
    $s = $n.ToString($script:Invariant)
    if ($n -gt 0) { $s = '+' + $s }
    return ($s + ' points')
}

function ConvertTo-FleetNarrationInput {
    <#
    .SYNOPSIS
        The user prompt: aggregate figures only (design 6.3.4.6).
    .PARAMETER Model
        New-FleetDriftModel's model. Only its window, fleet, posture,
        totals and worsened sections are read; its machine list and heat map
        are not.
    #>
    param(
        [Parameter(Mandatory)]$Model,
        [ValidateSet('en', 'fr')][string]$Language = 'en',
        [int]$TopItems = 5
    )
    $lines = New-Object System.Collections.Generic.List[string]
    # The days of the page: the technician's own, not those of UTC.
    $day = { param($t) ([datetime]::Parse("$t", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal)).ToLocalTime().ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) }
    $ws = & $day $Model.window.start
    $we = & $day $Model.window.end
    $f = $Model.fleet
    $s = $f.states
    $lines.Add("Fleet drift summary for the period $ws to $we.")
    $lines.Add('')
    $lines.Add("Fleet size: $($f.inScope) active machines in scope ($($s.paused) paused, $($s.decommissioned) decommissioned, ignored).")
    $lines.Add("Machine states: $($s.regressing) regressing, $($s.improving) improving, $($s.stable) stable, $($s.baseline) with a first scan only, $($s.silent) silent (no scan in $($Model.window.silentDays) days).")
    $lines.Add("Overall level computed from the thresholds: $($Model.level).")
    $lines.Add('')
    $lines.Add('Posture per framework (share of observable items found clean), same machines at both ends of the window:')
    $names = @{ anssi = 'ANSSI hygiene (42 measures)'; nis2 = 'NIS2 Article 21(2)'; iso27001 = 'ISO/IEC 27001 Annex A' }
    foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
        $p = $Model.posture.$fw
        $t = $Model.totals.$fw
        $lines.Add("- $($names[$fw]): $(Format-Share $p.sameStart) -> $(Format-Share $p.sameEnd) ($(Format-Points $p.delta), $($p.sameMachines) machines); fleet average today $(Format-Share $p.end); changes across machines: $($t.new) new findings, $($t.regressed) worsened, $($t.improved) improved, $($t.resolved) resolved.")
    }
    foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
        $list = @($Model.worsened.$fw | Select-Object -First $TopItems)
        if ($list.Count -eq 0) { continue }
        $lines.Add('')
        $lines.Add("Items that worsened on the most machines, $($names[$fw]):")
        foreach ($it in $list) {
            $lines.Add("- $($it.item) ($($it.title)): worsened on $($it.worsened) machine(s), better on $($it.bettered); highest severity $($it.maxSeverity) of 3.")
        }
    }
    $lines.Add('')
    if ($Language -eq 'fr') { $lines.Add('Target language: French.') } else { $lines.Add('Target language: English.') }
    return ($lines -join "`n")
}

function Get-FleetIdentifiers {
    <#
    .SYNOPSIS
        Every identifier of the fleet the prompt must not carry: hostnames,
        serials, ids, the first 8 and 12 characters of each id, and the
        dashboard's machine labels.
    #>
    param([Parameter(Mandatory)]$Manifest, $Model)
    $ids = @()
    foreach ($m in @($Manifest.machines)) {
        foreach ($v in @("$($m.hostname)", "$($m.serial)")) { if ($v.Trim().Length -ge 3) { $ids += $v.Trim() } }
        $id = "$($m.id)"
        if ($id.Length -ge 12) { $ids += $id; $ids += $id.Substring(0, 12); $ids += $id.Substring(0, 8) }
    }
    if ($null -ne $Model) {
        foreach ($mm in @($Model.machines)) { if ("$($mm.label)".Trim().Length -ge 3) { $ids += "$($mm.label)".Trim() } }
    }
    return @($ids | Sort-Object -Unique)
}

function Assert-NoMachineIdentifiersInInput {
    <#
    .SYNOPSIS
        Throws when the text carries a machine identifier (design 6.3.4.7).
    .PARAMETER Identifiers
        The fleet's own identifiers (Get-FleetIdentifiers), matched as whole
        tokens, case-insensitively.
    .DESCRIPTION
        Generic patterns catch what no list names: IPv4 addresses, e-mail
        addresses, hex runs of 8 or more, and serial-like tokens of 8 or more
        letters and digits mixed. Dates (2026-07-20) and the framework ids
        used in the prompt (R29, A.8.19, Art21-2-b) match none of them.
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [string[]]$Identifiers = @()
    )
    foreach ($id in @($Identifiers)) {
        if (-not $id) { continue }
        # As a whole token: a host named ADMIN must not block every prompt
        # that says "administration".
        $rx = '(?<![A-Za-z0-9])' + [regex]::Escape($id) + '(?![A-Za-z0-9])'
        if ([regex]::IsMatch($Text, $rx, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
            throw "Privacy check: a machine identifier is in the AI input ($($id.Length) characters, starting '$($id.Substring(0, [math]::Min(3, $id.Length)))')."
        }
    }
    $patterns = [ordered]@{
        ipv4   = '\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b'
        email  = '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
        hex    = '\b[0-9a-fA-F]{8,}\b'
        serial = '\b(?=[A-Za-z0-9]*\d)(?=[A-Za-z0-9]*[A-Za-z])[A-Za-z0-9]{8,}\b'
    }
    foreach ($k in $patterns.Keys) {
        $m = [regex]::Match($Text, $patterns[$k])
        if ($m.Success) { throw "Privacy check: the AI input matches the $k pattern ('$($m.Value)')." }
    }
}

function Invoke-FleetNarration {
    <#
    .SYNOPSIS
        Asks the Narration tier for the executive summary. Never throws.
    .PARAMETER Identifiers
        Get-FleetIdentifiers output; the prompt is checked against it before
        anything is sent.
    .PARAMETER Invoker
        For tests: a scriptblock standing in for Invoke-KivigiAI, given the
        same named arguments. By default the hardened client is called.
    .OUTPUTS
        PSCustomObject: Requested, Success, Text, Model, CostUSD,
        FailureReason, AuditRecordPath, Prompt.
    #>
    param(
        [Parameter(Mandatory)]$Model,
        [string[]]$Identifiers = @(),
        [ValidateSet('en', 'fr')][string]$Language = 'en',
        [double]$MaxCostUSD = 1.00,
        [string]$ConfigDir = '',
        [string]$LogsDir = '',
        [scriptblock]$Invoker
    )
    $res = [PSCustomObject]@{
        Requested = $true; Success = $false; Text = ''; Model = ''; CostUSD = 0.0
        FailureReason = ''; AuditRecordPath = $null; Prompt = ''
    }

    # Nothing to say about a window with no scans: skip, at no cost
    # (design 6.3.4.9).
    $hasData = $false
    foreach ($fw in @('anssi', 'nis2', 'iso27001')) { if ($null -ne $Model.posture.$fw.end) { $hasData = $true } }
    if (-not $hasData) { $res.FailureReason = 'NoScansInWindow'; return $res }

    $prompt = ConvertTo-FleetNarrationInput -Model $Model -Language $Language
    $res.Prompt = $prompt
    try {
        Assert-NoMachineIdentifiersInInput -Text $prompt -Identifiers $Identifiers
    } catch {
        $res.FailureReason = 'PrivacyCheck'
        $res.Text = ''
        $res.Prompt = ''
        return $res
    }

    $sysPath = Join-Path (Join-Path (Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) 'AI') 'prompts') 'FleetDriftSummary.md'
    $system = ''
    if (Test-Path -LiteralPath $sysPath) { $system = [System.IO.File]::ReadAllText($sysPath) }

    $callArgs = @{
        Prompt = $prompt; SystemPrompt = $system
        CallingContext = 'Invoke-FleetDrift/ExecutiveSummary'; TaskTier = 'Narration'
        MaxCostUSD = $MaxCostUSD; OutputMultiplier = 2.5; MaxTokens = 1200
    }
    if ($ConfigDir) { $callArgs['ConfigDir'] = $ConfigDir }
    if ($LogsDir)   { $callArgs['LogsDir'] = $LogsDir }
    try {
        if ($Invoker) {
            $r = & $Invoker @callArgs
        } else {
            $client = Join-Path (Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) 'AI') 'Kivigi-AIClient.psm1'
            Import-Module $client -DisableNameChecking -ErrorAction Stop
            $r = Invoke-KivigiAI @callArgs
        }
    } catch {
        $res.FailureReason = 'ClientUnavailable'
        return $res
    }
    $res.Success = [bool]$r.Success
    $res.Text = "$($r.Response)".Trim()
    $res.Model = "$($r.Model)"
    $res.CostUSD = [double]$r.CostUSD
    $res.FailureReason = "$($r.FailureReason)"
    $res.AuditRecordPath = $r.AuditRecordPath
    if ($res.Success -and -not $res.Text) { $res.Success = $false; $res.FailureReason = 'EmptyResponse' }
    return $res
}

Export-ModuleMember -Function ConvertTo-FleetNarrationInput, Get-FleetIdentifiers,
    Assert-NoMachineIdentifiersInInput, Invoke-FleetNarration
