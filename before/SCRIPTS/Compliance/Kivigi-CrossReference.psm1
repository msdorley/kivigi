# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - multi-framework cross-reference (Phase 8.1, after design 6.2).
.DESCRIPTION
    One scan, several frameworks. The ANSSI evaluators already give a verdict
    for each of the 42 measures. CONFIG\frameworks\cross-references.json says
    which NIS2 and ISO/IEC 27001 controls each measure speaks to, and how
    closely. This module turns the 42 verdicts into a posture per control.

    It reports technical posture, never compliance. A control is:

      issue        a measure mapped to it found a gap or a defect
      partial      the measures found only partial application
      clear        every assessable measure mapped to it found nothing
      notAssessed  no measure mapped to it could be observed on this machine

    "clear" is not "compliant": a control is wider than what one workstation
    shows, which is why every mapping carries a confidence and every report
    that uses this module must carry the disclaimer.

    Pure functions over parsed data: no registry, no WMI, no network.
#>

Set-StrictMode -Version 1.0

# FindingClass values the ANSSI evaluators write into report-data.json.
# 'blind' means the probe could not observe the measure; 'hp' means the
# measure is organisational. Neither says anything about the control.
$script:Assessable = @('ok', 'partial', 'gap', 'defect')
$script:Rank       = @{ 'high' = 3; 'medium' = 2; 'low' = 1 }

function Read-FrameworkJson {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "Framework file not found: $Path" }
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Import-FrameworkSet {
    <#
    .SYNOPSIS
        Reads CONFIG\frameworks: the framework files and the mapping table.
    .OUTPUTS
        @{ Frameworks = @{ nis2 = <obj>; iso27001 = <obj> }; Mappings = <array> }
    #>
    param([Parameter(Mandatory)][string]$ConfigDir)
    $dir  = Join-Path $ConfigDir 'frameworks'
    $xref = Read-FrameworkJson (Join-Path $dir 'cross-references.json')
    $set  = @{ Frameworks = @{}; Mappings = @($xref.mappings) }
    foreach ($id in @('nis2', 'iso27001')) {
        $set.Frameworks[$id] = Read-FrameworkJson (Join-Path $dir ($id + '.json'))
    }
    return $set
}

function Get-RuleVerdicts {
    <#
    .SYNOPSIS
        Flattens report-data.json's ModuleDetails into Rule id -> FindingClass.
    #>
    param([Parameter(Mandatory)]$ReportData)
    $v = @{}
    foreach ($m in @($ReportData.ModuleDetails)) {
        foreach ($r in @($m.Rules)) { $v["$($r.Id)"] = "$($r.FindingClass)" }
    }
    return $v
}

function Get-FrameworkPosture {
    <#
    .SYNOPSIS
        Posture of every control of one framework, from the 42 ANSSI verdicts.
    .PARAMETER Verdicts
        Hashtable rule id -> FindingClass (Get-RuleVerdicts).
    .OUTPUTS
        PSCustomObject: Framework, Controls (one per control, in the
        framework file's order), Summary (counts).
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Verdicts,
        [Parameter(Mandatory)][ValidateSet('nis2', 'iso27001')][string]$FrameworkId,
        [Parameter(Mandatory)][hashtable]$Set
    )
    $fw = $Set.Frameworks[$FrameworkId]

    # Control id -> the mappings that name it.
    $byControl = @{}
    foreach ($m in $Set.Mappings) {
        $side = $m.$FrameworkId
        if ($null -eq $side) { continue }
        foreach ($c in @($side.controls)) {
            if (-not $byControl.ContainsKey($c)) { $byControl[$c] = @() }
            $irs = @()
            if ($side.PSObject.Properties.Name -contains 'irSections') { $irs = @($side.irSections) }
            $byControl[$c] += [PSCustomObject]@{ Rule = "$($m.rule)"; Confidence = "$($side.confidence)"; IrSections = $irs }
        }
    }

    $controls = @()
    foreach ($c in @($fw.controls)) {
        $links  = @()
        if ($byControl.ContainsKey($c.id)) { $links = @($byControl[$c.id]) }
        $judged = @($links | Where-Object { $script:Assessable -contains $Verdicts[$_.Rule] })
        $classes = @($judged | ForEach-Object { $Verdicts[$_.Rule] })

        $state = 'notAssessed'
        if ($classes.Count -gt 0) {
            # Only an observed defect is an issue. A gap means the control is
            # partly in place, which is what the ANSSI pages call partial.
            if ($classes -contains 'defect') { $state = 'issue' }
            elseif (($classes -contains 'gap') -or ($classes -contains 'partial')) { $state = 'partial' }
            else { $state = 'clear' }
        }

        # The weakest link sets the confidence: a control backed by one
        # high and one medium mapping is only as sure as the medium one.
        $conf = $null
        foreach ($l in $judged) {
            if ($null -eq $conf -or $script:Rank[$l.Confidence] -lt $script:Rank[$conf]) { $conf = $l.Confidence }
        }

        $gap = $null
        if ($c.PSObject.Properties.Name -contains 'gapCategory') { $gap = "$($c.gapCategory)" }
        # Numeric order: 4.2 before 13.2, 6.9 before 6.10.
        $irAll = @($links | ForEach-Object { $_.IrSections } | Sort-Object -Unique |
                   Sort-Object { (@($_.Split('.') | ForEach-Object { $_.PadLeft(3, '0') })) -join '.' })

        $controls += [PSCustomObject]@{
            Id          = "$($c.id)"
            TitleKey    = "$($c.titleKey)"
            State       = $state
            Rules       = @($links | ForEach-Object { $_.Rule } | Sort-Object { [int]($_.Substring(1)) } -Unique)
            JudgedRules = @($judged | ForEach-Object { $_.Rule } | Sort-Object { [int]($_.Substring(1)) } -Unique)
            Confidence  = $conf
            Mapped      = ($links.Count -gt 0)
            GapCategory = $gap
            IrSections  = $irAll
        }
    }

    $count = { param($s) @($controls | Where-Object { $_.State -eq $s }).Count }
    $summary = [PSCustomObject]@{
        Total       = $controls.Count
        Mapped      = @($controls | Where-Object { $_.Mapped }).Count
        Issue       = & $count 'issue'
        Partial     = & $count 'partial'
        Clear       = & $count 'clear'
        NotAssessed = & $count 'notAssessed'
    }
    return [PSCustomObject]@{
        Framework = $FrameworkId
        Version   = "$($fw.framework.version)"
        Controls  = $controls
        Summary   = $summary
    }
}

# The rules one scan can report as verified. The others in scope always leave
# something to complete, whatever the workstation: part of the proof is
# elsewhere. Tests hold this list against Build-ANSSIData.ps1.
$script:Confirmable = @('R5', 'R8', 'R10', 'R13', 'R14', 'R15', 'R16', 'R20', 'R21', 'R29', 'R31', 'R32', 'R34', 'R35', 'R36', 'R38')

function Get-ConfirmableRule { return @($script:Confirmable) }

function Get-HighestVerdicts {
    <#
    .SYNOPSIS
        The best verdicts one scan could give for the same rules: what gives
        the highest score the workstation can show.
    .DESCRIPTION
        A rule a scan can confirm counts as verified, a defect elsewhere as
        corrected and left to complete. What was not read, or is out of scope,
        stays so: it is outside the score, and outside its highest value too.
    #>
    param([Parameter(Mandatory)][hashtable]$Verdicts)
    $best = @{}
    foreach ($k in $Verdicts.Keys) {
        $c = "$($Verdicts[$k])"
        if ($script:Assessable -contains $c) {
            if ($script:Confirmable -contains $k) { $c = 'ok' } elseif ($c -eq 'defect') { $c = 'partial' }
        }
        $best[$k] = $c
    }
    return $best
}

Export-ModuleMember -Function Import-FrameworkSet, Get-RuleVerdicts, Get-FrameworkPosture, Get-ConfirmableRule, Get-HighestVerdicts
