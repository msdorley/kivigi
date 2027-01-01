# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
================================================================================
New-DemoFleet.ps1 -- Kivigi Phase 6, Stream 6.4 (6.4-D15)
================================================================================
Generates a synthetic fleet of compliance report data for demonstration,
documentation screenshots, and fleet-report development.

WHY THIS EXISTS

    Showing the product requires data. Showing it with real customer data is
    not an option, and showing it with the developer's own machine leaks a
    hostname, a username and a disk serial into every screenshot and every
    committed artifact.

WHY IT DERIVES FROM THE SHIPPED SAMPLE

    The 42-rule / 10-module structure is a contract enforced by audits A4 and
    A6. Hand-rolling that mapping here would create a second source of truth
    that drifts the first time a module title changes. Instead this script
    loads SCRIPTS\Compliance\report-data.sample.json as a structural skeleton
    and varies only what a demo needs to vary: identity and verdicts.

    Schema conformance therefore holds by construction, not by vigilance.

WHY THE SEED IS FIXED BY DEFAULT

    A demo that differs on every run cannot be screenshotted for
    documentation, and a fleet report that changes underneath you cannot be
    used to develop against. Same seed, same fleet, always.

IDENTITY IS SYNTHETIC BY CONSTRUCTION

    Every hostname, serial and technician name is generated from a fixed
    vocabulary with a DEMO- prefix. Nothing is read from the environment --
    not $env:COMPUTERNAME, not $env:USERNAME, not the real disk serial.

    Audit-DemoFleet.Tests.ps1 asserts this against the LIVE environment values
    at test time rather than against a blocklist, because a blocklist only
    catches the leaks somebody already thought of.

USAGE

    .\TOOLS\New-DemoFleet.ps1
    .\TOOLS\New-DemoFleet.ps1 -Count 10 -Seed 42
    .\TOOLS\New-DemoFleet.ps1 -OutputDir C:\Temp\fleet -Render

Changes nothing outside -OutputDir. Needs no elevation and no network.
================================================================================
#>

[CmdletBinding()]
param(
    # Number of machines to generate. The six profiles cycle if Count exceeds
    # six, so a larger fleet stays representative rather than repetitive.
    [ValidateRange(1, 200)]
    [int]$Count = 6,

    # Fixed by default so demos and screenshots are reproducible.
    [int]$Seed = 20260601,

    [string]$OutputDir,

    # Also render each machine to HTML. Slower; needs the renderer.
    [switch]$Render,

    # Emit the fleet objects for scripting. Off by default: an interactive run
    # already prints a summary, and dumping six objects underneath it buries
    # the summary rather than adding to it.
    [switch]$PassThru,

    [ValidateSet('fr', 'en')]
    [string]$Language = 'fr',

    # Scans per machine (8.2a). 1 keeps the single-scan fleet. Above 1, each
    # machine is scanned every IntervalDays and its profile's drift story
    # plays out across the scans, which is what the fleet drift dashboard
    # and its tests are built against.
    [ValidateRange(1, 26)]
    [int]$History = 1,

    [ValidateRange(1, 90)]
    [int]$IntervalDays = 14
)

$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $OutputDir) { $OutputDir = Join-Path $RepoRoot 'REPORTS\demo-fleet' }

$SamplePath = Join-Path $RepoRoot 'SCRIPTS\Compliance\report-data.sample.json'
$Renderer   = Join-Path $RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'

# ------------------------------------------------------------------ vocabulary
# Fixed, synthetic, and deliberately obvious. A reader glancing at a demo
# report should be able to tell at once that it is not a real machine.

# French text is written with \u escapes so this file stays ASCII; the
# generated JSON carries the real accents.
$DemoTechnician = @{ fr = [regex]::Unescape('Technicien de d\u00e9monstration'); en = 'Demo Technician' }
$DemoCustomer   = @{ fr = [regex]::Unescape('Client de d\u00e9monstration');     en = 'Demo Customer'   }

# Invented models. Deliberately not real product names, to avoid implying that
# any vendor's hardware was tested and produced these results.
$DemoModels = @(
    'DemoCorp Workstation W-100',
    'DemoCorp Notebook N-220',
    'DemoCorp Compact C-40',
    'DemoCorp Tower T-800',
    'DemoCorp Convertible X-15',
    'Generic Virtual Machine'
)

$DemoOs = @(
    'Windows 11 Professionnel (build 26100, 24H2)',
    'Windows 11 Entreprise (build 26100, 24H2)',
    'Windows 10 Professionnel (build 19045, 22H2)'
)

# --------------------------------------------------------------------- profiles
# Each profile is a story a buyer needs to see. The middle two matter most:
# they are what makes the three-state vocabulary legible.
#
# Drift (8.2a) is the same idea over time, used when -History is above 1:
# stable, improving (one fix per scan), regressing (two controls break per
# scan), silent (scanned once, never again), mixed (one fix and one break per
# scan) and hardening (three fixes per scan, a newly imaged machine).

# TargetCv is an exact count, not a probability. A first version used a bias
# and let the draw decide; on the default seed it gave 'no-tpm' and
# 'regressed' identical scores, which collapsed two of the six stories the
# fleet exists to tell. The demo's central point is not something to leave to
# chance -- the same reasoning that forces pv on the hardware-dependent rules.
#
# 42 rules, 16 of which are hp on every machine, leaves 26. A scan can find 16
# of those verified ($CanVerify below): R38 always is, and the count says how
# many of the other 15. The remaining ten are never verified by a scan alone.

$Profiles = @(
    @{
        Key      = 'healthy'
        Drift    = 'stable'
        Label    = 'Well-managed domain workstation'
        # Deliberately not 15: even a well-kept machine has something left.
        TargetCv = 13
        NoTpm    = $false
        ModelIdx = 0
    },
    @{
        Key      = 'no-tpm'
        Drift    = 'improving'
        Label    = 'Older machine with no TPM'
        # The profile that demonstrates why pv exists. This machine is not
        # misconfigured; it physically cannot answer the question.
        TargetCv = 8
        NoTpm    = $true
        ModelIdx = 2
    },
    @{
        Key      = 'regressed'
        Drift    = 'regressing'
        Label    = 'Machine with genuine findings'
        TargetCv = 9
        NoTpm    = $false
        ModelIdx = 1
    },
    @{
        Key      = 'vm'
        Drift    = 'silent'
        Label    = 'Virtual machine, no SMART or firmware data'
        TargetCv = 6
        NoTpm    = $true
        ModelIdx = 5
    },
    @{
        Key      = 'laptop'
        Drift    = 'mixed'
        Label    = 'Mobile user, Wi-Fi and VPN in scope'
        TargetCv = 11
        NoTpm    = $false
        ModelIdx = 4
    },
    @{
        Key      = 'fresh'
        Drift    = 'hardening'
        Label    = 'Newly imaged, not yet hardened'
        TargetCv = 4
        NoTpm    = $false
        ModelIdx = 3
    }
)

# ---------------------------------------------------------------------- helpers

function Get-DemoHostname {
    param([int]$Index, [string]$ProfileKey)
    # DEMO- prefix is load-bearing: it makes a leaked real hostname visible on
    # sight, not merely detectable by test.
    return ('DEMO-{0}-{1:D3}' -f $ProfileKey.ToUpper().Replace('-', ''), $Index)
}

function Get-DemoSerial {
    param([int]$Index)
    return ('DEMOSN{0:D10}' -f $Index)
}

function Copy-JsonObject {
    param($Object)
    # PowerShell 5.1 has no deep-clone for PSCustomObject. Round-tripping
    # through JSON is slower but correct, and this runs once per machine.
    return ($Object | ConvertTo-Json -Depth 12 | ConvertFrom-Json)
}

function Get-DemoSources {
    # The log files a real report of this machine would cite. The sample's own
    # block used to be copied as it stood, so every machine of the fleet named
    # SAMPLE-WS01's logs, dated weeks before its report: the mix-up of two
    # machines the product exists to rule out, on its provenance page.
    param([string]$Hostname, [datetime]$ReportedAt)
    $ci = [System.Globalization.CultureInfo]::InvariantCulture
    $out = @()
    $before = 12
    foreach ($engine in @('SecurityScan', 'PCHealth', 'NetRepair')) {
        $at = $ReportedAt.AddMinutes(-$before)
        $before -= 4
        $file = '{0}_{1}_{2}.json' -f $engine, $Hostname, $at.ToString('yyyyMMdd_HHmmss', $ci)
        # No log exists behind a fictional machine, so the digest is that of
        # the file name: well formed, stable for a seed, different per file.
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $hex = ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($file))) -replace '-', '').ToLowerInvariant()
        $sha.Dispose()
        $out += [PSCustomObject]@{
            Engine          = $engine
            File            = $file
            Sha256          = $hex
            ObservedAt      = $at.ToString('yyyy-MM-ddTHH:mm:ss+02:00', $ci)
            ObservedAtHuman = $at.ToString('dd/MM/yyyy HH:mm', $ci)
            AgeDays         = 0
        }
    }
    return $out
}

function Get-DemoVerdictDigest {
    # Build-ANSSIData's canonical digest, over this machine's own verdicts. The
    # sample's was copied too, so ten different machines shared one fingerprint.
    param($ModuleDetails)
    $rules = @($ModuleDetails | ForEach-Object { $_.Rules } | Sort-Object { [int]($_.Id -replace '\D', '') })
    $sb = New-Object System.Text.StringBuilder
    foreach ($r in $rules) { [void]$sb.Append("$($r.Id)|$($r.Status)|$($r.FindingClass)|$($r.Severity)|$($r.Evidence)").Append("`n") }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hex = ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($sb.ToString()))) -replace '-', '').ToLowerInvariant()
    $sha.Dispose()
    return $hex
}

function Get-DemoTopFindings {
    param($ModuleDetails)
    $rank = @{ 'defect' = 0; 'blind' = 1; 'gap' = 2; 'partial' = 3 }
    $worst = @($ModuleDetails | ForEach-Object { $_.Rules } |
        Where-Object { $_.Status -eq 'pv' -and $rank.ContainsKey("$($_.FindingClass)") } |
        Sort-Object @{ Expression = { $rank["$($_.FindingClass)"] } }, @{ Expression = { [int]($_.Id -replace '\D', '') } } |
        Select-Object -First 3)
    return @($worst | ForEach-Object {
        $n = $_.Id -replace '\D', ''
        $fr = "$($_.Meta)"; $en = "$($_.Meta)"
        if ($_.Meta -isnot [string]) { $fr = "$($_.Meta.fr)"; $en = "$($_.Meta.en)" }
        [PSCustomObject]@{
            Title    = $_.Name
            RuleNote = [PSCustomObject]@{ fr = ([regex]::Unescape('R\u00e8gle ') + "$n - $fr"); en = "Rule $n - $en" }
            RuleId   = $_.Id
            Status   = $_.Status
        }
    })
}

function Set-DemoEvidence {
    param($Rule, [string]$NewStatus, [string]$OriginalStatus, [string]$Language, [string]$FindingClass = '')

    # A rule whose verdict changed can no longer carry the sample's evidence.
    # The sample's R34 Meta describes three specific failed updates; leaving
    # that text under a cv verdict produces a report that contradicts itself,
    # which is precisely what an evaluator reads a demo looking for.
    #
    # Rules whose verdict did NOT change keep their original prose, so the
    # fleet still shows what real evidence text looks like.
    # A scripted break (8.2a) keeps Status pv but changes the class, which is
    # a change of verdict too; a rule whose class is unchanged keeps its text.
    $origClass = ''
    if (@($Rule.PSObject.Properties.Name) -contains 'FindingClass') { $origClass = "$($Rule.FindingClass)" }
    if ($NewStatus -eq $OriginalStatus -and (-not $FindingClass -or $FindingClass -eq $origClass)) { return }

    $en = switch ($NewStatus) {
        'cv' { 'Control observed in place on this demonstration machine.' }
        'pv' { 'Evidence incomplete on this demonstration machine: the probe could not confirm the control, or the hardware required to demonstrate it is absent.' }
        default { '' }
    }
    $fr = switch ($NewStatus) {
        'cv' { [regex]::Unescape('Contr\u00f4le observ\u00e9 en place sur cette machine de d\u00e9monstration.') }
        'pv' { [regex]::Unescape('Preuve incompl\u00e8te sur cette machine de d\u00e9monstration : le relev\u00e9 n''a pas pu confirmer le contr\u00f4le, ou le mat\u00e9riel n\u00e9cessaire est absent.') }
        default { '' }
    }
    if ($FindingClass -eq 'defect') {
        $en = 'Control found failing on this demonstration machine at this scan.'
        $fr = [regex]::Unescape('Contr\u00f4le trouv\u00e9 en \u00e9chec sur cette machine de d\u00e9monstration lors de ce relev\u00e9.')
    }
    $text = $fr
    if ($Language -eq 'en') { $text = $en }

    $names = @($Rule.PSObject.Properties.Name)
    # Meta is per-language since 7.1. Writing a single string here would put
    # French into an English demo render -- the same defect the 7.1 guard
    # exists to catch, reintroduced through the demo path. Older skeletons
    # still carry a plain string, so both shapes are handled.
    if ($names -contains 'Meta') {
        if ($Rule.Meta -is [string]) { $Rule.Meta = $text }
        else { $Rule.Meta = [PSCustomObject]@{ fr = $fr; en = $en } }
    }
    if ($names -contains 'Detail')   { $Rule.Detail   = '' }
    if ($names -contains 'Evidence') { $Rule.Evidence = '' }
}

# Rules whose verdict depends on hardware the machine does not have. On a
# no-TPM profile these can only ever be pv -- the machine is not
# misconfigured, it physically cannot answer.
$script:TpmDependentRules = @('R13', 'R14', 'R31')

# What a scan can say, so that the demo promises nothing else. CanVerify: the
# rules Build-ANSSIData can report as verified. Unmet: what it says of a rule
# that the sample shows verified and this machine does not.
# Audit-DemoFleet.Tests.ps1 holds both against the collector.
Import-Module (Join-Path $RepoRoot 'SCRIPTS\Compliance\Kivigi-CrossReference.psm1') -DisableNameChecking
$script:CanVerify = @(Get-ConfirmableRule)
$script:Unmet = @{ R14 = 'gap'; R16 = 'gap'; R20 = 'partial'; R31 = 'blind'; R34 = 'gap'; R35 = 'gap' }

function Get-DemoCvSelection {
    param(
        [System.Random]$Rng,
        $Skeleton,
        [int]$TargetCv,
        [bool]$NoTpm
    )

    # Build the pool of rules eligible to be cv, then choose exactly TargetCv
    # of them. Selecting an exact set rather than rolling per rule is what
    # makes each profile's score a property of the profile instead of an
    # accident of the seed.
    $eligible = @()
    foreach ($module in $Skeleton.ModuleDetails) {
        foreach ($rule in $module.Rules) {
            # hp is a property of the rule, not of the machine. R1 is out of
            # scope on every machine ever built.
            if ($rule.Status -eq 'hp') { continue }
            if ($script:CanVerify -notcontains $rule.Id -or $rule.Id -eq 'R38') { continue }
            if ($NoTpm -and ($script:TpmDependentRules -contains $rule.Id)) { continue }
            $eligible += $rule.Id
        }
    }

    # Deterministic Fisher-Yates. Sort-Object {Get-Random} would ignore the
    # seeded generator and make the fleet irreproducible.
    for ($i = $eligible.Count - 1; $i -gt 0; $i--) {
        $j = $Rng.Next(0, $i + 1)
        $tmp = $eligible[$i]; $eligible[$i] = $eligible[$j]; $eligible[$j] = $tmp
    }

    $take = [Math]::Min($TargetCv, $eligible.Count)
    # Running the report is itself the control R38 asks for.
    return @{ Cv = @('R38') + @($eligible | Select-Object -First $take) }
}

function Set-DemoFindingClass {
    param($Rule, [string]$Class)

    # FindingClass and Severity must agree with Status. The first version of
    # this generator changed Status only, so a rule turned pv kept the
    # sample's 'ok' class and the drift engine, which reads FindingClass, saw
    # nothing change. The severity scale is Build-ANSSIData's.
    $names = @($Rule.PSObject.Properties.Name)
    $sev = switch ($Class) { 'defect' { 3 } 'blind' { 3 } 'gap' { 2 } 'partial' { 1 } default { 0 } }
    if ($names -contains 'FindingClass') { $Rule.FindingClass = $Class }
    else { $Rule | Add-Member -NotePropertyName FindingClass -NotePropertyValue $Class }
    if ($names -contains 'Severity') { $Rule.Severity = $sev }
    else { $Rule | Add-Member -NotePropertyName Severity -NotePropertyValue $sev }
}

function Get-DemoDriftPlan {
    param(
        [int]$Seed,
        $Skeleton,
        [string[]]$CvSet,
        [bool]$NoTpm,
        [string]$Drift,
        [int]$Scans
    )

    # First-scan verdicts. A rule whose verdict the profile leaves as the
    # sample had it keeps the sample's class and evidence: that is real
    # evidence text. A rule the profile moves becomes plain 'ok', or what a
    # scan says when it cannot verify it.
    $base = @{}
    $pvPool = @()
    foreach ($module in $Skeleton.ModuleDetails) {
        foreach ($rule in $module.Rules) {
            $orig = "$($rule.Status)"
            $origClass = ''
            if (@($rule.PSObject.Properties.Name) -contains 'FindingClass') { $origClass = "$($rule.FindingClass)" }
            if ($orig -eq 'hp') { $base[$rule.Id] = @{ Status = 'hp'; Class = 'hp' }; continue }
            # R17: the three profiles are on, and the filtering is not assessed.
            if ($rule.Id -eq 'R17') { $base['R17'] = @{ Status = 'cv'; Class = 'gap' }; continue }
            if ($CvSet -contains $rule.Id) {
                # Unchanged verdict, unchanged class: the sample has cv rules
                # with a noted defect (R34) and they keep it.
                $cls = 'ok'
                if ($orig -eq 'cv' -and $origClass) { $cls = $origClass }
                $base[$rule.Id] = @{ Status = 'cv'; Class = $cls }
                continue
            }
            $cls = 'partial'
            if ($orig -eq 'pv' -and $origClass) { $cls = $origClass }
            elseif ($script:Unmet.ContainsKey($rule.Id)) { $cls = $script:Unmet[$rule.Id] }
            $base[$rule.Id] = @{ Status = 'pv'; Class = $cls }
            # Blind rules stay blind: the probe cannot look, so no story can
            # pretend it later saw them. Hardware-bound rules on a machine
            # without the hardware stay out too, and so do the rules no scan
            # verifies.
            if ($cls -ne 'blind' -and $script:CanVerify -contains $rule.Id -and -not ($NoTpm -and ($script:TpmDependentRules -contains $rule.Id))) { $pvPool += $rule.Id }
        }
    }

    $drng = New-Object System.Random($Seed)
    $shuffle = {
        param([string[]]$a)
        $a = @($a)
        for ($x = $a.Count - 1; $x -gt 0; $x--) {
            $y = $drng.Next(0, $x + 1)
            $t = $a[$x]; $a[$x] = $a[$y]; $a[$y] = $t
        }
        return ,$a
    }
    # Only a rule without a defect can break into a new finding: a verified
    # one, or one of those a scan leaves to complete (R9, R11, R12, R17). A cv
    # rule that already carries a noted defect (R34 in the sample) would not
    # move.
    # Nor can a rule break into a defect Build-ANSSIData never reports: no scan
    # of a real workstation finds R4 or R19 in defect.
    $canFail = @('R8', 'R9', 'R10', 'R11', 'R12', 'R14', 'R15', 'R17', 'R20', 'R21', 'R29', 'R31', 'R34', 'R35', 'R36')
    $cvClean = @($CvSet | Where-Object { $base[$_].Class -eq 'ok' -and $canFail -contains $_ }) + @('R9', 'R11', 'R12', 'R17')
    $cvOrder = & $shuffle (@($cvClean | Sort-Object { [int]($_.Substring(1)) }))
    $pvOrder = & $shuffle (@($pvPool | Sort-Object { [int]($_.Substring(1)) }))

    # Per scan after the first: which rules get fixed and which break.
    # Changes are cumulative: scan k carries every step up to k.
    $steps = @()
    $ci = 0; $pi = 0
    for ($k = 1; $k -lt $Scans; $k++) {
        $fix = @(); $break = @()
        switch ($Drift) {
            'improving'  { $fix = @($pvOrder | Select-Object -Skip $pi -First 1); $pi += 1 }
            'hardening'  { $fix = @($pvOrder | Select-Object -Skip $pi -First 3); $pi += 3 }
            'regressing' { $break = @($cvOrder | Select-Object -Skip $ci -First 2); $ci += 2 }
            'mixed'      {
                $break = @($cvOrder | Select-Object -Skip $ci -First 1); $ci += 1
                $fix   = @($pvOrder | Select-Object -Skip $pi -First 1); $pi += 1
            }
            default { }
        }
        $steps += ,@{ Fix = $fix; Break = $break }
    }
    return @{ Base = $base; Steps = $steps }
}

function Get-DemoVerdicts {
    param([hashtable]$Plan, [int]$Scan)
    $v = @{}
    foreach ($id in $Plan.Base.Keys) { $v[$id] = @{ Status = $Plan.Base[$id].Status; Class = $Plan.Base[$id].Class } }
    for ($k = 0; $k -lt $Scan -and $k -lt $Plan.Steps.Count; $k++) {
        foreach ($id in $Plan.Steps[$k].Fix)   { $v[$id] = @{ Status = 'cv'; Class = 'ok' } }
        # A broken control is a defect the probe observed: pv with class
        # 'defect', as Build-ANSSIData writes a failed check.
        foreach ($id in $Plan.Steps[$k].Break) { $v[$id] = @{ Status = 'pv'; Class = 'defect' } }
    }
    return $v
}

# ------------------------------------------------------------------------- main

if (-not (Test-Path -LiteralPath $SamplePath)) {
    throw "Structural sample not found: $SamplePath"
}

Write-Host ''
Write-Host '=========================================================================='
Write-Host '  KIVIGI -- DEMO FLEET GENERATOR'
Write-Host '=========================================================================='
Write-Host ("  Count    : {0}" -f $Count)
Write-Host ("  Seed     : {0}" -f $Seed)
Write-Host ("  Output   : {0}" -f $OutputDir)
Write-Host ''

$sampleRaw = Get-Content -LiteralPath $SamplePath -Raw -Encoding UTF8
$skeleton  = $sampleRaw | ConvertFrom-Json

if (-not (Test-Path -LiteralPath $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$rng       = New-Object System.Random($Seed)
$generated = @()

# A fixed base date, not Get-Date. A regenerated fleet must be byte-identical
# to the committed one, or the leak test cannot tell a real change from a
# timestamp.
$baseDate = [datetime]'2026-06-01T09:00:00'

for ($i = 1; $i -le $Count; $i++) {

    $prof     = $Profiles[($i - 1) % $Profiles.Count]
    $hostname = Get-DemoHostname -Index $i -ProfileKey $prof.Key
    $osName   = $DemoOs[$rng.Next(0, $DemoOs.Count)]

    # --- verdicts: exact per profile ---
    $selection = Get-DemoCvSelection -Rng $rng -Skeleton $skeleton `
        -TargetCv $prof.TargetCv -NoTpm $prof.NoTpm
    $cvSet = $selection.Cv

    # The drift story is drawn from its own generator, seeded per machine, so
    # asking for history does not shift the draws the single-scan fleet
    # makes: -History 1 gives the same machines with or without this block.
    $plan = Get-DemoDriftPlan -Seed ($Seed + $i * 7919) -Skeleton $skeleton `
        -CvSet $cvSet -NoTpm $prof.NoTpm -Drift $prof.Drift -Scans $History
    $scanCount = $History
    if ($prof.Drift -eq 'silent' -and $History -gt 1) {
        # The silent machine was scanned once and never again: the case a
        # fleet view exists to make visible.
        $scanCount = 1
    }

    for ($k = 0; $k -lt $scanCount; $k++) {

        $machine = Copy-JsonObject $skeleton
        $stamp   = $baseDate.AddDays($k * $IntervalDays).AddHours($i * 3)

        # --- identity: entirely synthetic, nothing read from the environment ---
        $machine.Report.Id               = ('KVG-DEMO-{0:D3}-{1}' -f $i, $prof.Key.ToUpper())
        if ($History -gt 1) { $machine.Report.Id += ('-S{0:D2}' -f ($k + 1)) }
        $machine.Report.GeneratedAt      = $stamp.ToString('yyyy-MM-ddTHH:mm:ss+02:00', [System.Globalization.CultureInfo]::InvariantCulture)
        $machine.Report.GeneratedAtHuman = $stamp.ToString('dd/MM/yyyy HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
        $machine.Report.Technician       = $DemoTechnician[$Language]
        $machine.Report.CustomerContact  = $DemoCustomer[$Language]
        $machine.Report.Sources          = @(Get-DemoSources -Hostname $hostname -ReportedAt $stamp)

        $machine.Machine.Hostname  = $hostname
        $machine.Machine.MakeModel = $DemoModels[$prof.ModelIdx]
        $machine.Machine.Serial    = Get-DemoSerial -Index $i
        $machine.Machine.Os        = $osName
        $machine.Machine.Directory = if ($prof.Key -eq 'fresh') { 'Not joined' } else { 'Workplace Joined' }

        $verdicts = Get-DemoVerdicts -Plan $plan -Scan $k
        $cv = 0; $pv = 0; $hp = 0

        foreach ($module in $machine.ModuleDetails) {
            $mCv = 0; $mPv = 0; $mHp = 0

            foreach ($rule in $module.Rules) {
                $originalStatus = $rule.Status
                $v = $verdicts[$rule.Id]

                $rule.Status = $v.Status
                Set-DemoEvidence -Rule $rule -NewStatus $rule.Status `
                    -OriginalStatus $originalStatus -Language $Language -FindingClass $v.Class
                Set-DemoFindingClass -Rule $rule -Class $v.Class

                switch ($rule.Status) {
                    'cv' { $cv++; $mCv++ }
                    'pv' { $pv++; $mPv++ }
                    'hp' { $hp++; $mHp++ }
                }
            }

            # Per-module counts are recomputed from the rules just assigned rather
            # than adjusted incrementally, so they cannot drift from the detail.
            $summaryModule = $machine.Modules | Where-Object { $_.Number -eq $module.Number }
            if ($summaryModule) {
                $summaryModule.Counts.Cv = $mCv
                $summaryModule.Counts.Pv = $mPv
                $summaryModule.Counts.Hp = $mHp
            }
        }

        $machine.Summary.CountCV = $cv
        $machine.Summary.CountPV = $pv
        $machine.Summary.CountHP = $hp
        $machine.Summary.Total   = $cv + $pv + $hp
        $machine.Report.VerdictDigest = Get-DemoVerdictDigest -ModuleDetails $machine.ModuleDetails
        $machine.TopFindings          = @(Get-DemoTopFindings -ModuleDetails $machine.ModuleDetails)

        $name = 'report-data.{0}.json' -f $hostname.ToLower()
        if ($History -gt 1) { $name = 'report-data.{0}.{1}.json' -f $hostname.ToLower(), $stamp.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture) }
        $outFile = Join-Path $OutputDir $name
        $json    = $machine | ConvertTo-Json -Depth 12

        # ASCII-safe write. The sample carries accented French, so this file is
        # UTF-8; it is data, not source, and A1 does not apply to it.
        [System.IO.File]::WriteAllText($outFile, $json, (New-Object System.Text.UTF8Encoding($false)))

        $generated += [PSCustomObject]@{
            Hostname = $hostname
            Profile  = $prof.Label
            Scan     = $k + 1
            Cv       = $cv
            Pv       = $pv
            Hp       = $hp
            Path     = $outFile
        }

        Write-Host ("  [OK  ] {0,-22} {1,-38} cv:{2,2} pv:{3,2} hp:{4,2}" -f `
            $hostname, $prof.Label, $cv, $pv, $hp)
    }
}

# ------------------------------------------------------------------- rendering

if ($Render) {
    Write-Host ''
    Write-Host '  Rendering reports...'

    if (-not (Test-Path -LiteralPath $Renderer)) {
        Write-Warning "  Renderer not found: $Renderer -- data written, nothing rendered."
    }
    else {
        foreach ($m in $generated) {
            try {
                & $Renderer -DataFile $m.Path -OutputDir $OutputDir `
                    -Language $Language -NoPdf -NoOpen *>&1 | Out-Null
                Write-Host ("  [OK  ] rendered {0}" -f $m.Hostname)
            }
            catch {
                # One bad render must not abandon the rest of the fleet.
                Write-Warning ("  render failed for {0}: {1}" -f $m.Hostname, $_.Exception.Message)
            }
        }
    }
}

Write-Host ''
Write-Host '--------------------------------------------------------------------------'
$hostCount = @($generated | ForEach-Object { $_.Hostname } | Sort-Object -Unique).Count
if ($History -gt 1) {
    Write-Host ("  {0} machine(s), {1} scan(s) written to {2}" -f $hostCount, $generated.Count, $OutputDir)
} else {
    Write-Host ("  {0} machine(s) written to {1}" -f $generated.Count, $OutputDir)
}
Write-Host '--------------------------------------------------------------------------'
Write-Host ''

if ($PassThru) { return $generated }
