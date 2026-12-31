# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - ANSSI Hygiene Diagnostic Report Builder
.DESCRIPTION
    Reads report-data.json and the premium HTML template, generates the
    compliance spectrum, module bars, module detail pages and findings,
    writes a rendered HTML file, then converts to PDF via headless Edge
    (primary), Chrome, then wkhtmltopdf.

    Opens the resulting PDF by default. -NoOpen for batch runs.

    The product version is CONFIG\version.json and is displayed by the
    launcher alone. This header carried "v0.4" while that file said 0.6.1,
    which is the defect audit A8 exists to catch.

    This revision:
      - Block generators emit the markup of the 17/08 A4 prototype
        (REPORTS/Kivigi-Rapport-A4.html): cover, contents, management
        summary, action plan, spectrum, findings, module detail, out of
        scope, conclusion, attestation. Pagination is measured, not assumed.
      - Carries the v0.3 fixes: --headless=new, call-operator invocation,
        Set-StrictMode 1.0, reports auto-open by default.
.PARAMETER DataFile      JSON data file. Default: REPORTS\report-data.json, the last
                         collection; the bundled sample, said as such, when
                         nothing has been collected.
.PARAMETER TemplateFile  HTML template. Default: SCRIPTS\Templates\anssi-diagnostic.html
.PARAMETER OutputDir     Output directory. Default: REPORTS\
.PARAMETER NoOpen        Do not open the resulting PDF.
.PARAMETER PdfEngine     'Auto' (default), 'Edge', 'Chrome', 'Wkhtmltopdf'.
                         KIVIGI_PDF_BROWSER names a portable Chromium browser
                         to use before any installed one.
.PARAMETER NoPdf         Generate only the rendered HTML.
.PARAMETER Anonymize     Write the version that can be shared: no name of the
                         machine, its domain, its owner, people, shares or
                         connections, no serial number, no command guide.
                         Default folder: REPORTS\Anonymised\.
.PARAMETER LabelFile     Which machine is "Workstation A". Default:
                         report-labels.json next to the data file. It names the
                         machines: never send it.
.NOTES
    Author : Kivigi
    Version: 0.4
    Requires: PowerShell 5.1
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$DataFile,
    [string]$TemplateFile,
    [string]$OutputDir,
    [switch]$NoOpen,
    [ValidateSet('Auto','Edge','Chrome','Wkhtmltopdf')]
    [string]$PdfEngine = 'Auto',
    [switch]$NoPdf,
    [string]$Language = 'fr',
    # Phase 8.1: the frameworks the ANSSI findings are also read against.
    # 'none' leaves the report ANSSI-only, as it was before v0.9.0.
    [ValidateSet('nis2', 'iso27001', 'none')]
    [string[]]$Frameworks = @('nis2', 'iso27001'),
    # v0.11: scan history used to say what changed since this machine's last
    # diagnostic. Default: the Fleet folder next to the data file, which is
    # where Build-ANSSIData files every scan. Read only; never created here.
    [string]$FleetStore = '',
    # v0.11: the report lists a named machine's weaknesses, so its files are
    # readable only by the current user, SYSTEM and local administrators.
    # This switch leaves the folder's inherited permissions in place.
    [switch]$NoFileProtection,
    # v0.15: the same report without its names, to share outside the customer.
    [switch]$Anonymize,
    [string]$LabelFile = ''
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

# ===========================================================================
# PATHS
# ===========================================================================
$ScriptRoot  = $PSScriptRoot
if (-not $ScriptRoot) { $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path }
$ProjectRoot = Split-Path (Split-Path $ScriptRoot -Parent) -Parent

# Without -DataFile the script used to render the bundled sample without a
# word: a fictional machine, in a file that looks like the real report.
$script:UsingSample = $false
if (-not $DataFile) {
    $DataFile = Join-Path $ProjectRoot 'REPORTS\report-data.json'
    if (-not (Test-Path -LiteralPath $DataFile)) {
        $DataFile = Join-Path $ScriptRoot 'report-data.sample.json'
        $script:UsingSample = $true
    }
}
if (-not $TemplateFile) { $TemplateFile = Join-Path $ProjectRoot 'SCRIPTS\Templates\anssi-diagnostic.html' }
if (-not $OutputDir) {
    $OutputDir = Join-Path $ProjectRoot 'REPORTS'
    if ($Anonymize) { $OutputDir = Join-Path $OutputDir 'Anonymised' }
}

if (-not (Test-Path $DataFile))     { throw "Data file not found: $DataFile" }
# The scan history and the labels sit next to it: a bare file name has no folder.
$DataFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DataFile)
if (-not (Test-Path $TemplateFile)) { throw "Template not found: $TemplateFile" }
if (-not (Test-Path $OutputDir))    { New-Item -Path $OutputDir -ItemType Directory -Force | Out-Null }
# Browsers and .NET ignore PowerShell's current folder: a relative -OutputDir
# produced the HTML and then no PDF.
$OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)

# ===========================================================================
# HELPERS
# ===========================================================================
function Write-Step { param([string]$m) Write-Host "  [+] $m" -ForegroundColor Cyan }
function Write-OK   { param([string]$m) Write-Host "  [OK] $m" -ForegroundColor Green }
function Write-Warn { param([string]$m) Write-Host "  [WARN] $m" -ForegroundColor Yellow }

function ConvertTo-HtmlSafe {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return ($Text -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;')
}

function Get-StatusClass {
    param([string]$Status)
    if ($Status -match '^(cv|pv|hp)$') { return $Status }
    return 'hp'
}

# The state a reader sees. "Partial" covered two opposite situations: a guest
# account left enabled, and a network diagram nobody can read from here. The
# finding class tells them apart, so the page does too: df is a defect that was
# observed, pv is something that remains to be completed.
function Get-RuleState {
    param($Rule)
    $st = Get-StatusClass "$($Rule.Status)"
    if ($st -eq 'pv' -and (@($Rule.PSObject.Properties.Name) -contains 'FindingClass') -and "$($Rule.FindingClass)" -eq 'defect') { return 'df' }
    return $st
}

function Get-StatePill {
    param([string]$State, [string]$Form = 'Abbrev')
    return "<span class=`"pl $State`"><u></u>$(ConvertTo-HtmlSafe (TX ('status.' + $State + $Form)))</span>"
}

# The number of a rule, in the colour of its state.
function Get-RuleBadge {
    param([string]$Id, [string]$State)
    return "<span class=`"rb $State`">$(ConvertTo-HtmlSafe $Id)</span>"
}

# The 42 rules as a ring, one arc a state, in the order of the figures. Colours
# are in the template, so that the cover can carry lighter ones.
function Get-RingHtml {
    param([hashtable]$Counts)
    $round = 2 * [math]::PI * 42
    $sum = 0
    foreach ($k in @('df', 'pv', 'cv', 'hp')) { $sum += [int]$Counts[$k] }
    if ($sum -le 0) { return '' }
    $arcs = ''
    $done = 0.0
    foreach ($k in @('df', 'pv', 'cv', 'hp')) {
        $n = [int]$Counts[$k]
        if ($n -le 0) { continue }
        $len = $round * $n / $sum
        $ink = $len
        if ($n -lt $sum) { $ink = $len - 1.6 }
        $arcs += "<circle class=`"$k`" cx=`"50`" cy=`"50`" r=`"42`" transform=`"rotate(-90 50 50)`" stroke-dasharray=`"$(Format-Invariant $ink) $(Format-Invariant ($round - $ink))`" stroke-dashoffset=`"$(Format-Invariant (-1 * $done))`"/>"
        $done += $len
    }
    return "<div class=`"rg`"><svg class=`"ring`" viewBox=`"0 0 100 100`" aria-hidden=`"true`">$arcs</svg><div class=`"rgc`"><b>$sum</b><span>$(ConvertTo-HtmlSafe (TX 'summary.rulesUnit'))</span></div></div>"
}

# The four figures, in the order they call for attention. They add up to 42 and
# are the same on the cover, in the summary and in the overview.
function Get-StateCounts {
    param($ModuleDetails)
    $c = @{ df = 0; pv = 0; cv = 0; hp = 0 }
    foreach ($m in $ModuleDetails) { foreach ($r in @($m.Rules)) { $c[(Get-RuleState $r)]++ } }
    return $c
}

# The seal of the attestation page: what the fingerprint stands for. One segment a
# rule, clockwise from the top in the order of the guide, in the colour of its
# state; a wider gap parts two modules. The fine lines around the mark are the same
# on every report: nothing here is drawn from the hash, and nothing looks like a
# code to scan. Every stroke is opaque, because Acrobat has dropped drawings laid on
# a gradient or on a transparent frame.
function Get-SealHtml {
    param($ModuleDetails)
    $n = 0; $groups = 0
    foreach ($m in @($ModuleDetails)) { $k = @($m.Rules).Count; if ($k -gt 0) { $n += $k; $groups++ } }
    if ($n -eq 0) { return '' }
    $between = 2.6
    $pitch = (360.0 - $groups * $between) / $n
    $at = -90.0 + $between / 2
    $point = {
        param([double]$R, [double]$Deg)
        $a = $Deg * [math]::PI / 180
        (Format-Invariant (100 + $R * [math]::Cos($a))) + ' ' + (Format-Invariant (100 + $R * [math]::Sin($a)))
    }
    $seg = ''
    foreach ($m in @($ModuleDetails)) {
        $rules = @($m.Rules)
        if ($rules.Count -eq 0) { continue }
        foreach ($r in $rules) {
            $a = $at + 0.75; $b = $at + $pitch - 0.75
            $seg += "<path class=`"$(Get-RuleState $r)`" d=`"M$(& $point 91 $a)A91 91 0 0 1 $(& $point 91 $b)L$(& $point 76 $b)A76 76 0 0 0 $(& $point 76 $a)Z`"/>"
            $at += $pitch
        }
        $at += $between
    }
    # One wave, turned five times.
    $d = ''
    for ($i = 0; $i -lt 180; $i++) {
        $deg = 2.0 * $i
        $d += $(if ($i -eq 0) { 'M' } else { 'L' }) + (& $point (57.5 + 12.5 * [math]::Sin(12 * $deg * [math]::PI / 180)) $deg)
    }
    $w = ''
    for ($i = 0; $i -lt 5; $i++) { $w += "<path d=`"${d}Z`" transform=`"rotate($(6 * $i) 100 100)`"/>" }
    return '<div class="sea"><svg class="seal" viewBox="0 0 200 200" aria-hidden="true"><circle class="s0" cx="100" cy="100" r="99"/><circle class="s1" cx="100" cy="100" r="95.6"/>' +
           $seg + '<circle class="s1" cx="100" cy="100" r="72.4"/><g class="s2">' + $w + '</g><circle class="s0" cx="100" cy="100" r="43"/><circle class="s1" cx="100" cy="100" r="43"/></svg>' + $script:MarkSeal + '</div>'
}

function Get-FiguresHtml {
    param([hashtable]$Counts, [bool]$WithNotes = $false)
    $h = '<div class="fig">'
    foreach ($k in @('df', 'pv', 'cv', 'hp')) {
        $icon = ''
        if ($WithNotes) { $icon = Get-IconHtml @{ df = 'triangle-alert'; pv = 'search'; cv = 'shield-check'; hp = 'building-2' }[$k] 24 '1.7' }
        $h += "<div class=`"$k`"><b>$($Counts[$k])$icon</b><span>$(ConvertTo-HtmlSafe (TX ('figures.' + $k) @{ count = $Counts[$k] }))</span>"
        if ($WithNotes) { $h += "<em>$(ConvertTo-HtmlSafe (TX ('figures.' + $k + 'Note')))</em>" }
        $h += '</div>'
    }
    return ($h + '</div>')
}

function Get-FiguresMm {
    # With its notes: the tallest of the four cards.
    $max = 0.0
    foreach ($k in @('df', 'pv', 'cv', 'hp')) {
        $n = Get-TextMm -Text (TX ('figures.' + $k + 'Note')) -Pt 8.4 -Lh 1.45 -Cpl (Get-Cpl 32.0 8.4)
        if ($n -gt $max) { $max = $n }
    }
    return (22.6 + $max)
}

# report-data.json now carries the localised fields as { fr = ..., en = ... },
# because the evaluators resolve their prose when they run and a single pass
# froze the whole report to one language.
#
# Older data files and all 20 test fixtures carry a plain string. Those must
# still render, so a string is returned unchanged rather than being treated as
# a missing translation -- and a missing language falls back to French rather
# than to empty, so an untranslated field reads as untranslated instead of
# vanishing from the report.
function Format-Typography {
    # French sets a no-break space before : ; ? ! and inside guillemets, and a
    # curved apostrophe. The bundles keep the plain characters a translator
    # types; the page gets the right ones. Commands never pass through here.
    param([string]$Text)
    if (-not $Text) { return $Text }
    $s = $Text.Replace("'", [string][char]0x2019)
    if ($Language -ne 'fr') { return [regex]::Replace($s, '"([^"]*)"', ([string][char]0x201C + '$1' + [string][char]0x201D)) }
    $nb = [string][char]0x00A0
    $s = [regex]::Replace($s, ' ([:;?!\u00BB])', ($nb + '$1'))
    return $s.Replace(([string][char]0x00AB + ' '), ([string][char]0x00AB + $nb))
}

# 03/02/2026 is not the same day for every English reader: English names the
# month. French keeps the figures.
function Format-ReportDate {
    param([string]$Text, [string]$Month = 'MMMM')
    if ($Language -eq 'fr') { return $Text }
    $m = [regex]::Match("$Text", '^(\d\d/\d\d/\d{4})')
    if (-not $m.Success) { return $Text }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $d = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($m.Value, 'dd/MM/yyyy', $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $Text }
    return ($d.ToString("d $Month yyyy", $inv) + $Text.Substring(10))
}

function Get-LocalizedValue {
    param($Value, [string]$Language)
    if ($null -eq $Value) { return '' }
    if ($Value -is [string]) { return (Format-Typography $Value) }
    $names = @($Value.PSObject.Properties.Name)
    if ($names -contains $Language) {
        $v = "$($Value.$Language)"
        if ($v) { return (Format-Typography $v) }
    }
    if ($names -contains 'fr') { return (Format-Typography "$($Value.fr)") }
    return "$Value"
}

function Get-BrowserPath {
    param([ValidateSet('Portable', 'Edge', 'Chrome')] [string]$Name)
    if ($Name -eq 'Portable') {
        if ($env:KIVIGI_PDF_BROWSER -and (Test-Path -LiteralPath $env:KIVIGI_PDF_BROWSER)) { return "$env:KIVIGI_PDF_BROWSER" }
        return $null
    }
    $rel = 'Microsoft\Edge\Application\msedge.exe'
    if ($Name -eq 'Chrome') { $rel = 'Google\Chrome\Application\chrome.exe' }
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LocalAppData)) {
        if (-not $base) { continue }
        $c = Join-Path $base $rel
        if (Test-Path -LiteralPath $c) { return $c }
    }
    # Installed somewhere else: Windows keeps the path under App Paths.
    foreach ($hive in @('HKLM:', 'HKCU:')) {
        try {
            $k = Get-ItemProperty -LiteralPath "$hive\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$(Split-Path $rel -Leaf)" -ErrorAction Stop
            $p = "$($k.'(default)')".Trim('"')
            if ($p -and (Test-Path -LiteralPath $p)) { return $p }
        } catch { }
    }
    return $null
}

function Get-WkhtmltopdfPath {
    $bundled = Join-Path $ProjectRoot 'TOOLS\wkhtmltopdf\wkhtmltopdf.exe'
    if (Test-Path $bundled) { return $bundled }
    $cmd = Get-Command 'wkhtmltopdf.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        "${env:ProgramFiles}\wkhtmltopdf\bin\wkhtmltopdf.exe",
        "${env:ProgramFiles(x86)}\wkhtmltopdf\bin\wkhtmltopdf.exe"
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    return $null
}

# ===========================================================================
# BLOCK GENERATORS -- vocabulaire du prototype A4 (REPORTS/Kivigi-Rapport-A4.html)
# ===========================================================================
# Aucune mise en page n'est inventee ici. Les classes (.pg .rh .bd .fo .big .kf
# .tbl .spr .fd .tk .colo) et leurs regles sont celles du prototype du 17/08.
#
# CE QUI A CHANGE, ET POURQUOI
#   Le premier portage estimait la hauteur des blocs a 88 caracteres par ligne,
#   chiffre repris d'un prototype dont les colonnes n'avaient pas cette largeur.
#   Resultat : 22 pages annoncees, 37 feuilles imprimees, chaque section
#   debordant sur une deuxieme feuille sans folio. Le modele ci-dessous est
#   derive des boites CSS reelles (police, interligne, largeur utile) et a ete
#   valide contre le PDF produit : il predit correctement les 14 debordements
#   observes. Toute section est desormais paginee par le meme empaqueteur --
#   plus seulement les constats -- de sorte qu'aucune ne peut deborder.

# La hauteur utile reelle est de 254 mm (297 - 26 en tete - 17 en pied). Le budget est volontairement fixe plus bas : une sous-estimation
# de quelques pour cent fait deborder la feuille et casse le contrat des folios,
# alors qu'une surestimation ne coute qu'un peu de blanc en pied de page. Les
# deux erreurs ne sont pas symetriques, le budget penche donc du bon cote.
$script:UsablePageMm = 253.0
$script:PtMm         = 0.3528  # 1 pt = 0.3528 mm


# --------------------------------------------------------------------------
# Acces au bundle de langue
# --------------------------------------------------------------------------
# Les generateurs emettent le texte deja resolu plutot que des jetons {{t:}}.
# Ce n'est pas un raccourci : la hauteur d'un bloc depend de la LONGUEUR de sa
# prose, et un jeton non resolu n'a pas de longueur. Mesurer suppose de lire.
function Get-BundleValue {
    param($Root, [string]$Path)
    $node = $Root
    foreach ($p in $Path.Split('.')) {
        if ($null -eq $node) { return '' }
        $names = @($node.PSObject.Properties.Name)
        if ($names -notcontains $p) { return '' }
        $node = $node.$p
    }
    if ($null -eq $node) { return '' }
    return "$node"
}

function Get-MachineFieldText {
    # The collector records a machine field it could not read as the literal
    # 'Non determine' (kept as data: the serial feeds the fleet machine id).
    # Shown as is, an English report printed unaccented French on its cover.
    param($Value)
    $v = "$Value".Trim()
    if ($v -eq '' -or $v -eq 'Non determine') {
        $t = TX 'machineFields.undetermined'
        if ($t) { return $t }
    }
    return $v
}

function TX {
    param([string]$Path, $Vars)
    $s = Get-BundleValue -Root $script:Bundle -Path $Path
    if (-not $s) {
        Write-Warn "Locale key missing: report.anssi.$Path"
        return ''
    }
    $s = Format-Typography $s
    if ($Vars) {
        $s = Resolve-PluralForms -Text $s -Vars $Vars -Language $Language
        foreach ($k in @($Vars.Keys)) { $s = $s.Replace(('{' + $k + '}'), [string]$Vars[$k]) }
    }
    return $s
}

# One field of a measure. 'see', 'cmd' and 'undo' are commands to copy: they are returned
# as they are. A PDF reader can drop the line breaks when text is copied, so every
# line but the last ends with ; | { or a comma, and none is long enough to wrap.
function Get-MeasureText {
    param($Measure, [string]$Field)
    if (-not $Measure) { return '' }
    if (@($Measure.PSObject.Properties.Name) -notcontains $Field) { return '' }
    $v = "$($Measure.$Field)"
    if ($Field -in @('see', 'cmd', 'undo')) { return $v }
    return (Format-Typography $v)
}

# Puts the names the scan read into the commands of a measure. A name comes from
# the machine: it is quoted as a literal, so it can never run. Without a name
# (older data file), the command asks for it.
function Set-CommandTargets {
    param($Measure, $Targets)
    if (-not $Measure -or @($Measure.PSObject.Properties.Name) -notcontains 'cmd') { return $Measure }
    if (-not "$($Measure.cmd)".Contains('{targets}')) { return $Measure }
    $q = @($Targets | Where-Object { "$_" } | ForEach-Object {
        "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent("$_") + "'" })
    $list = "(Read-Host 'SMB')"
    if ($q.Count -gt 0) {
        $list = ''
        $used = 15
        foreach ($n in $q) {
            if ($list) {
                if (($used + $n.Length + 5) -gt 84) { $list += ",`n  "; $used = 2 } else { $list += ', '; $used += 2 }
            }
            $list += $n
            $used += $n.Length
        }
    }
    $copy = $Measure | Select-Object -Property *
    $copy.cmd = "$($Measure.cmd)".Replace('{targets}', $list)
    return $copy
}

# The evidence string is data (English, part of the findings digest). The
# reader gets the probe names and what they read, in the report's language.
function Get-SourceText {
    param($Rule)
    $ev = "$($Rule.Evidence)"
    if (-not $ev) { return '' }
    $eng = @([regex]::Matches($ev, 'SecurityScan|PCHealth|NetRepair|ComplianceDiff') | ForEach-Object { $_.Value } | Select-Object -Unique)
    $what = Format-Typography (Get-BundleValue -Root $script:Bundle -Path ('sources.' + $Rule.Id))
    if (-not $what) { return (Format-Typography $ev) }
    if ($eng.Count -gt 0) { $what = ($eng -join ', ') + ', ' + $what }
    $sep = ': '
    if ($Language -eq 'fr') { $sep = [string][char]0x00A0 + ': ' }
    return ((TX 'sources.label') + $sep + $what)
}

function Get-DirectoryText {
    param([string]$Value)
    switch ($Value) {
        'Azure AD Joined'             { return (TX 'directoryStates.azureAD') }
        'Workplace Joined'            { return (TX 'directoryStates.workplace') }
        'Domain Joined'               { return (TX 'directoryStates.domain') }
        'Non rattache a un annuaire'  { return (TX 'directoryStates.none') }
    }
    return (Get-MachineFieldText $Value)
}

# Les nombres partent dans du HTML et du SVG : ils doivent etre ecrits en
# culture invariante. Sur un Windows francais, [string]0.85 vaut "0,85", ce qui
# produit un attribut SVG invalide et une empreinte qui ne s'affiche pas.
function Format-Invariant {
    param([double]$Value, [string]$Format = '0.##')
    return $Value.ToString($Format, [System.Globalization.CultureInfo]::InvariantCulture)
}

# --------------------------------------------------------------------------
# Mesure
# --------------------------------------------------------------------------
# Advance widths of Inter Regular in thousandths of an em, for the characters 32
# to 255. Counting characters was one line out in four cells out of ten, and
# every wrong line is white space at the foot of a page or an overflow.
$script:Adv = @((@(
    '281 288 466 633 642 982 644 300 365 365 501 662 288 460 288 360 631 407 610 618 646 593 620 566 619 620 288 302 662 662 662 511'
    '966 690 654 730 722 601 590 746 743 269 571 672 565 903 753 765 639 765 644 642 646 744 690 985 682 679 629 365 360 365 471 456'
    '323 562 612 571 612 583 370 613 591 242 242 549 242 876 591 600 612 612 376 528 327 591 562 818 546 562 552 426 333 426 662 600'
    '600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600 600'
    '281 288 571 611 725 550 270 568 591 914 454 583 662 600 666 478 456 662 442 446 323 586 603 288 268 304 482 583 802 847 882 511'
    '690 690 690 690 690 690 994 730 601 601 601 601 269 269 269 269 735 753 765 765 765 765 765 662 765 744 744 744 744 679 636 616'
    '562 562 562 562 562 562 917 571 583 583 583 583 242 242 242 242 583 591 600 600 600 600 600 662 600 591 591 591 591 562 612 562'
) -join ' ').Split(' ') | ForEach-Object { [int]$_ })

function Get-TextEm {
    param([string]$Text)
    $sum = 0
    foreach ($c in $Text.ToCharArray()) {
        $k = [int]$c
        if ($k -ge 32 -and $k -le 255) { $sum += $script:Adv[$k - 32] }
        elseif ($k -eq 0x2019 -or $k -eq 0x203A) { $sum += 330 }
        else { $sum += 900 }
    }
    return ($sum / 1000.0)
}

# Lines a text takes on a given measure, in em. Breaks at spaces, as the browser does.
function Get-Lines {
    param([string]$Text, [double]$Cpl)
    if (-not $Text) { return 0 }
    $space = $script:Adv[0] / 1000.0
    $lines = 0
    foreach ($para in (($Text -replace '<[^>]+>', '') -split "`n")) {
        $lines++
        $used = 0.0
        foreach ($w in $para.Split(' ')) {
            $len = Get-TextEm $w
            if ($used -eq 0) { $used = $len }
            elseif (($used + $space + $len) -le $Cpl) { $used += $space + $len }
            else { $lines++; $used = $len }
            while ($used -gt $Cpl) { $lines++; $used -= $Cpl }
        }
    }
    return $lines
}
# The measure of a column, in em. Semi-bold runs a little over two per
# cent wider than regular.
function Get-Cpl {
    param([double]$WidthMm, [double]$Pt, [bool]$Bold = $false)
    $em = 1.0
    if ($Bold) { $em = 1.025 }
    return ($WidthMm / ($Pt * $script:PtMm * $em))
}
function Get-TextMm {
    param([string]$Text, [double]$Pt, [double]$Lh, [double]$Cpl)
    return ((Get-Lines -Text $Text -Cpl $Cpl) * $Pt * $Lh * $script:PtMm)
}

# Un bloc : le HTML et la place qu'il prend. Rien d'autre ne circule entre les
# generateurs et l'empaqueteur.
function New-Block {
    param([string]$Html, [double]$HeightMm, [string]$Wrap = '', [string]$Tag = '', [bool]$IsHead = $false, $Again = $null, [string]$NextHtml = '')
    # Again: what a block prints first when it opens a page, cut from the one before.
    # NextHtml: what the head of a group prints on the pages the group runs on to.
    return [PSCustomObject]@{ Html = $Html; HeightMm = $HeightMm; Wrap = $Wrap; Tag = $Tag; IsHead = $IsHead; Again = $Again; NextHtml = $NextHtml }
}

# Regroupe en pages sans depasser le budget. Un bloc plus grand qu'une feuille
# entiere ne peut pas etre coupe : il obtient sa propre feuille.
function Split-IntoPages {
    param($Items, [double]$Budget)
    $pages   = @()
    $current = @()
    $used    = 0.0
    $group   = $null
    $list = @($Items)
    for ($ix = 0; $ix -lt $list.Count; $ix++) {
        $item = $list[$ix]
        $h = [double]$item.HeightMm
        # A table prints its column heads again on every page it opens on.
        $head = 0.0
        if ($item.Wrap -and $script:WrapHead -and $script:WrapHead.ContainsKey($item.Wrap)) { $head = [double]$script:WrapHead[$item.Wrap] }
        if ($head -gt 0 -and @($current).Count -gt 0 -and $current[-1].Wrap -eq $item.Wrap) { $h0 = $h } else { $h0 = $h + $head }
        # A heading travels with the block it introduces: a module title alone
        # at the foot of a page, its first rule overleaf, reads as an error.
        $need = $h0
        if ($item.IsHead -and ($ix + 1) -lt $list.Count) { $need = $h0 + [double]$list[$ix + 1].HeightMm }
        if ($item.IsHead -or -not $item.Wrap) { $group = $null }
        if ((($used + $need) -gt $Budget) -and (@($current).Count -gt 0)) {
            $pages += ,@($current)
            $current = @()
            $used = 0.0
            $h0 = $h + $head
            # A group cut by the end of a page says its name again on the next.
            if ($null -ne $item.Again) { $current += $item.Again; $used += [double]$item.Again.HeightMm }
            if ($null -ne $group) {
                $more = $group
                if ($group.NextHtml) { $more = New-Block -Html $group.NextHtml -HeightMm $group.HeightMm -Wrap $group.Wrap -Tag $group.Tag -IsHead $true }
                $current += $more
                $used += [double]$group.HeightMm
            }
        }
        if ($item.IsHead -and $item.Wrap) { $group = $item }
        $current += $item
        $used += $h0
    }
    if (@($current).Count -gt 0) { $pages += ,@($current) }
    # A single row overleaf, under column heads of its own, reads as a mistake:
    # the row before goes with it.
    for ($p = 1; $p -lt @($pages).Count; $p++) {
        $prev = @($pages[$p - 1]); $next = @($pages[$p])
        $w = $next[0].Wrap
        if (-not $w -or $next[0].IsHead -or ($next.Count -gt 1 -and $next[1].Wrap -eq $w)) { continue }
        if ($prev.Count -lt 4 -or @($prev[-3..-1] | Where-Object { $_.Wrap -ne $w -or $_.IsHead }).Count -gt 0) { continue }
        $room = [double]$prev[-1].HeightMm
        if ($script:WrapHead -and $script:WrapHead.ContainsKey($w)) { $room += [double]$script:WrapHead[$w] }
        foreach ($x in $next) { $room += [double]$x.HeightMm }
        if ($room -gt $Budget) { continue }
        $pages[$p]     = @($prev[-1]) + $next
        $pages[$p - 1] = @($prev[0..($prev.Count - 2)])
    }
    return ,@($pages)
}

# En-tete courant et folio, identiques sur chaque feuille.
function New-RunningHead {
    param([string]$RhKey, [string]$Suffix = '', [bool]$OnBand = $false)
    $mark = $script:Mark
    if ($OnBand) { $mark = $script:MarkInverse }
    $line = $script:DocLine
    if (-not $line) { $line = TX 'brand.docLine' }
    $right = ConvertTo-HtmlSafe (TX "rh.$RhKey")
    if ($Suffix) { $right = $right + ' &middot; ' + $Suffix }
    return ('<div class="rh"><span class="rhl">' + $mark +
            '<b>' + $script:BrandNameHtml + '</b><i>' + (ConvertTo-HtmlSafe $line) + '</i></span>' +
            "<span class=`"rhr`">$right</span></div>")
}

function New-Folio {
    param([int]$Page, [int]$Total)
    # Le marquage de diffusion figure sur CHAQUE feuille, pas seulement en
    # couverture : une page detachee d'un rapport doit porter sa propre
    # restriction, sinon la restriction ne protege que la reliure.
    $cls = ConvertTo-HtmlSafe $script:Classification
    return ("<div class=`"fo`"><span>{{REPORT_ID}}</span><span class=`"cls`">$cls</span>" +
            "<span>Page $Page / $Total</span></div>")
}

# Emet une section : une feuille par page empaquetee, en-tete et folio sur
# chacune. Les blocs consecutifs partageant un Wrap (une table) sont
# re-enveloppes a chaque page, de sorte qu'une table qui traverse une feuille
# emporte son en-tete de colonnes avec elle.
function Out-Section {
    param([string]$RhKey, [string]$Anchor, $Pages, [int]$PageStart, [int]$Total, [bool]$UseTags = $false, [bool]$Plain = $false)
    $sb = New-Object System.Text.StringBuilder
    $pn = $PageStart
    $i  = 1
    $n  = @($Pages).Count
    foreach ($page in $Pages) {
        $id = ''
        if ($i -eq 1) { $id = " id=`"$Anchor`"" }
        $suffix = ''
        if ($n -gt 1) { $suffix = "$i/$n" }
        if ($UseTags) {
            $tags = @()
            foreach ($b in $page) { if ($b.Tag -and ($tags -notcontains $b.Tag)) { $tags += $b.Tag } }
            if (@($tags).Count -eq 1)      { $suffix = $tags[0] }
            elseif (@($tags).Count -gt 1)  { $suffix = $tags[0] + [char]0x2013 + $tags[-1] }
        }
        # A section opens on a banner, and the page header sits on it.
        $cls = 'pg'
        $onBand = ($i -eq 1 -and -not $Plain)
        if ($onBand) { $cls = 'pg op' }
        [void]$sb.AppendLine("<section class=`"$cls`"$id>$(New-RunningHead -RhKey $RhKey -Suffix $suffix -OnBand $onBand)<div class=`"bd`">")
        $openWrap = ''
        foreach ($b in $page) {
            if ($b.Wrap -ne $openWrap) {
                if ($openWrap) { [void]$sb.AppendLine($script:WrapClose[$openWrap]) }
                if ($b.Wrap)   { [void]$sb.AppendLine($script:WrapOpen[$b.Wrap]) }
                $openWrap = $b.Wrap
            }
            [void]$sb.AppendLine($b.Html)
        }
        if ($openWrap) { [void]$sb.AppendLine($script:WrapClose[$openWrap]) }
        [void]$sb.AppendLine("</div>$(New-Folio -Page $pn -Total $Total)</section>")
        $pn++
        $i++
    }
    return $sb.ToString()
}

# Bandeau de tete d'une section : sur-titre, titre, chapeau. Sa hauteur est
# comptee comme celle de n'importe quel bloc, donc il ne fait pas deborder la
# premiere feuille.
function New-IntroBlock {
    param([string]$Eyebrow, [string]$Title, [string]$Lead = '', [string]$Section = '')
    # The section carries the number the contents page gives it. The number is
    # filled in once the list of sections is final. The banner starts at the top
    # edge of the sheet: 26 mm of it are the page's own top margin.
    $wide = 152.0
    $num = ''
    $cls = 'band'
    if ($Section) { $num = "<div class=`"bn`">{{SEC_$Section}}</div>" } else { $cls = 'band nn'; $wide = 174.0 }
    $h = 3.4 + (8.8 * $script:PtMm) + (Get-TextMm -Text $Title -Pt 21 -Lh 1.15 -Cpl (Get-Cpl $wide 21 $true))
    $html = "<div class=`"$cls`">$num<div><p class=`"eb`">$(ConvertTo-HtmlSafe $Eyebrow)</p><h2>$(ConvertTo-HtmlSafe $Title)</h2>"
    if ($Lead) {
        $h += 2.2 + (Get-TextMm -Text $Lead -Pt 9.6 -Lh 1.5 -Cpl (Get-Cpl $wide 9.6))
        $html += '<p class="lead">' + ((ConvertTo-HtmlSafe $Lead) -replace '(\S+\.(?:txt|pdf))', '<span class="nw">$1</span>') + '</p>'
    }
    if ($h -lt 14.2) { $h = 14.2 }
    return (New-Block -Html ($html + '</div></div>') -HeightMm ($h + 14.0))
}

# Hauteur d'un constat, derivee des boites CSS reelles et validee contre le PDF.
function Get-CommandLines {
    # One advance for every character: here counting them is exact.
    param([string]$Cmd, [int]$Cpl = 90)
    $n = 0
    foreach ($l in ($Cmd -split "`n")) {
        $n++
        $used = 0
        foreach ($w in $l.Split(' ')) {
            if ($used -eq 0) { $used = $w.Length }
            elseif (($used + 1 + $w.Length) -le $Cpl) { $used += 1 + $w.Length }
            else { $n++; $used = $w.Length }
            while ($used -gt $Cpl) { $n++; $used -= $Cpl }
        }
    }
    return $n
}
# One paragraph per line, and nothing inside it but the text. A reader puts a line
# break between two pieces of a PDF: preformatted text is one piece, and five lines
# are copied as one; a coloured word is a piece of its own, and one line is copied
# as nine. The colours PowerShell's own parser gives the words travel beside the
# text, as class:start:end, and only a screen applies them.
function Get-CommandHtml {
    param([string]$Cmd)
    $code = $Cmd -replace "`r", ''
    $tok = $null; $err = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$tok, [ref]$err)
    $marks = @()
    foreach ($t in @($tok)) {
        $text  = "$($t.Text)"
        if (-not $text -or $text.Contains("`n")) { continue }
        $kind  = "$($t.Kind)"
        $flags = "$($t.TokenFlags)"
        $cls = ''
        if     ($flags -match 'CommandName')                   { $cls = 'c' }
        elseif ($kind -match '^(String|HereString)')           { $cls = 's' }
        elseif ($kind -match 'Variable$')                      { $cls = 'v' }
        elseif ($kind -eq 'Number')                            { $cls = 'm' }
        elseif ($flags -match '\bKeyword')                     { $cls = 'k' }
        elseif ($kind -eq 'Parameter' -or $text -match '^[-/][A-Za-z]') { $cls = 'p' }
        elseif ($text -match '^[|{}()\[\];,=.]+$')             { $cls = 'o' }
        if ($cls) { $marks += [PSCustomObject]@{ C = $cls; From = $t.Extent.StartOffset; To = $t.Extent.EndOffset } }
    }
    $out = @()
    $at = 0
    foreach ($l in ($code -split "`n")) {
        $m = @($marks | Where-Object { $_.From -ge $at -and $_.To -le ($at + $l.Length) } |
            ForEach-Object { '{0}:{1}:{2}' -f $_.C, ($_.From - $at), ($_.To - $at) })
        $out += "<p data-c=`"$($m -join ' ')`">$(ConvertTo-HtmlSafe $l)</p>"
        $at += $l.Length + 1
    }
    return ,$out
}

# One command, ready to copy.
function New-CommandHtml {
    param([string]$Cmd, [string]$Label, [string]$Note, [string]$Shell, [string]$Kind = 'see')
    return "<div class=`"tm $Kind`"><div class=`"th`"><b>$(ConvertTo-HtmlSafe $Label)</b><span>$(ConvertTo-HtmlSafe $Note)</span><em>$(ConvertTo-HtmlSafe $Shell)</em>" +
           "<button type=`"button`" data-ok=`"$(ConvertTo-HtmlSafe (TX 'terminal.copied'))`">$(ConvertTo-HtmlSafe (TX 'terminal.copy'))</button></div><div class=`"tc`">$((Get-CommandHtml $Cmd) -join '')</div></div>"
}

function ConvertTo-PlainMarks {
    # An editor frames the characters it finds unusual: curved apostrophes, no-break
    # spaces, guillemets. In a file to copy from, the plain ones do. Comments only: a
    # share can carry a curved apostrophe in its name.
    param([string]$Text)
    $t = $Text
    foreach ($p in @(@(0x2019, "'"), @(0x2018, "'"), @(0x201C, '"'), @(0x201D, '"'), @(0x203A, '>'), @(0x2013, '-'), @(0x2014, '-'), @(0x2026, '...'), @(0x00B7, '-'))) {
        $t = $t.Replace([string][char]$p[0], $p[1])
    }
    $t = [regex]::Replace($t, '\u00AB[\u00A0\u202F ]*', '"')
    $t = [regex]::Replace($t, '[\u00A0\u202F ]*\u00BB', '"')
    return [regex]::Replace($t, '[\u00A0\u202F\u2009]', ' ')
}
# The same commands as plain text, for whoever copies from neither the PDF nor the
# HTML. Every line that is not a command is a comment: a selection that takes a
# title along still runs.
function Get-CommandFileText {
    param($Ranked, [string]$ReportId, [string]$Verify, [string]$Language)
    $sep = ': '
    if ($Language -eq 'fr') { $sep = ' : ' }
    $rule = '# ' + ('-' * 76)
    $o = @("# $ReportId", "# $(TX 'commandFile.lead')")
    if ($script:IsSample) { $o += "# $(TX 'commandFile.sample')" }
    $n = 0
    $any = $false
    foreach ($f in @($Ranked)) {
        $n++
        if (-not $f.Measure) { continue }
        $see = Get-MeasureText $f.Measure 'see'
        $cmd = Get-MeasureText $f.Measure 'cmd'
        if (-not $see -and -not $cmd) { continue }
        $any = $true
        $o += @('', $rule, "# $($f.Rule.Id)  $($f.Name) ($(TX 'findings.number' @{ n = ('{0:D2}' -f $n) }))", $rule)
        if ($see) { $o += @('', "# $(TX 'actionPlan.inspectLabel') ($(TX 'terminal.readOnly'))") + @($see -split "\r?\n") }
        if ($cmd) {
            $o += ''
            $pre = Get-MeasureText $f.Measure 'pre'
            if ($pre) { $o += "# $(TX 'actionPlan.cautionLabel')$sep$($pre -replace '\s*\r?\n\s*', ' ')" }
            $o += @("# $(TX 'actionPlan.commandLabel') ($(TX 'terminal.changes'))") + @($cmd -split "\r?\n")
        }
        $undo = Get-MeasureText $f.Measure 'undo'
        $chk = Get-MeasureText $f.Measure 'chk'
        if ($chk) { $o += "# $(TX 'actionPlan.checkLabel')$sep$($chk -replace '\s*\r?\n\s*', ' ')" }
        if ($undo) { $o += @('', "# $(TX 'guide.undo') ($(TX 'terminal.changes'))") + @($undo -split "\r?\n") }
    }
    if (-not $any) { return '' }
    $o += @('', $rule, "# $(TX 'terminal.verify') $ReportId.html ($(TX 'terminal.readOnly'))", $rule, '') + @($Verify -split "`n")
    return ((@($o | ForEach-Object { if ("$_".StartsWith('#')) { ConvertTo-PlainMarks $_ } else { $_ } }) -join "`r`n") + "`r`n")
}
function Get-CommandMm {
    param([string]$Cmd)
    return (7.6 + 4.4 + ((Get-CommandLines $Cmd) * 8.2 * 1.6 * $script:PtMm))
}

# Hauteur d'une ligne de table : la cellule la plus haute commande.
function Get-RowHeightMm {
    param([string[]]$Cells, [double[]]$WidthsMm, [double]$Pad = 3.5, [double]$Gutter = 5.0, [double]$Pt = 9.0, [double]$Lh = 1.45)
    $max = 1
    for ($i = 0; $i -lt $Cells.Length; $i++) {
        $l = Get-Lines -Text $Cells[$i] -Cpl (Get-Cpl ($WidthsMm[$i] - $Gutter) $Pt)
        if ($l -gt $max) { $max = $l }
    }
    return (($max * $Pt * $Lh * $script:PtMm) + $Pad)
}
$script:TableHeadMm = 7.7


# --------------------------------------------------------------------------
# Identite de marque : une configuration, pas un litteral
# --------------------------------------------------------------------------
# Le nom du produit etait ecrit en dur dans le modele, dans l'en-tete courant,
# dans les metadonnees PDF et dans cinq chaines traduites par langue. Une
# livraison en marque blanche aurait affiche "Acme Audit" partout et
# "Kivigi" au detour de la regle R38 -- le genre d'incoherence qu'un
# client remarque avant tout le reste.
#
# CONFIG\brand.json porte ce qui ne se traduit pas : un nom, une couleur, une
# marque. Les bundles portent la prose et y renvoient par {product}. Le nom
# n'existe donc qu'a un seul endroit.
function Get-BrandProfile {
    param([string]$ConfigDir)
    # Valeurs de repli : le rapport doit sortir meme si le fichier manque.
    $brand = [PSCustomObject]@{
        ProductName = 'Kivigi'
        SealColor   = '#17365D'
        MarkSvg     = ''
    }
    $path = Join-Path $ConfigDir 'brand.json'
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Warn 'CONFIG\brand.json not found: the report carries the built-in identity.'
        return $brand
    }
    try {
        $j = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $names = @($j.PSObject.Properties.Name)
        if ($names -contains 'productName' -and $j.productName) { $brand.ProductName = "$($j.productName)" }
        if ($names -contains 'sealColor'   -and $j.sealColor)   { $brand.SealColor   = "$($j.sealColor)" }
        if ($names -contains 'markSvg'     -and $j.markSvg)     { $brand.MarkSvg     = "$($j.markSvg)" }
        if ($brand.SealColor -notmatch '^#[0-9A-Fa-f]{6}$') {
            Write-Warn "brand.json: sealColor '$($brand.SealColor)' is not a #rrggbb colour; the built-in one is used."
            $brand.SealColor = '#17365D'
        }
        Write-OK "Brand profile: $($brand.ProductName)"
    } catch {
        Write-Warn "brand.json could not be read ($($_.Exception.Message)): the built-in identity is used."
    }
    return $brand
}

# La marque, a la taille demandee. Un nom compose ne doit pas se couper en fin
# de ligne : l'espace interne devient insecable dans le HTML.
function Get-BrandMark {
    # -Inverse is the mark on a panel of the seal colour: the two colours swap.
    param($Brand, [int]$Size, [bool]$Inverse = $false)
    if (-not $Brand.MarkSvg) { return '' }
    $tile = $Brand.SealColor; $glyph = Get-OnColor $Brand.SealColor
    if ($Inverse) { $tile, $glyph = $glyph, $tile }
    return $Brand.MarkSvg.Replace('{size}', [string]$Size).Replace('{seal}', $tile).Replace('{on}', $glyph)
}
# What reads on the seal colour: white, or ink when a customer's colour is too
# light for white text (WCAG contrast below 4.5).
function Get-Luminance {
    param([string]$Hex)
    $lum = 0.0
    $w = @(0.2126, 0.7152, 0.0722)
    for ($i = 0; $i -lt 3; $i++) {
        $c = [Convert]::ToInt32($Hex.Substring(1 + 2 * $i, 2), 16) / 255.0
        if ($c -le 0.03928) { $c = $c / 12.92 } else { $c = [math]::Pow(($c + 0.055) / 1.055, 2.4) }
        $lum += $w[$i] * $c
    }
    return $lum
}
function Get-Contrast {
    param([string]$A, [string]$B)
    $x = Get-Luminance $A
    $y = Get-Luminance $B
    return (([math]::Max($x, $y) + 0.05) / ([math]::Min($x, $y) + 0.05))
}
function Get-OnColor {
    param([string]$Hex)
    if ((Get-Contrast $Hex '#FFFFFF') -ge 4.5) { return '#FFFFFF' }
    return '#141C28'
}
# The same hue at another lightness (0 to 1), a little more saturated.
function Get-Tone {
    param([string]$Hex, [double]$Light, [double]$Boost = 1.15)
    $c = @(1, 3, 5 | ForEach-Object { [Convert]::ToInt32($Hex.Substring($_, 2), 16) / 255.0 })
    $max = [math]::Max($c[0], [math]::Max($c[1], $c[2]))
    $min = [math]::Min($c[0], [math]::Min($c[1], $c[2]))
    $d = $max - $min
    $hue = 0.0; $sat = 0.0
    if ($d -gt 0) {
        $sat = $d / (1 - [math]::Abs($max + $min - 1))
        if     ($max -eq $c[0]) { $hue = (($c[1] - $c[2]) / $d) }
        elseif ($max -eq $c[1]) { $hue = (($c[2] - $c[0]) / $d) + 2 }
        else                    { $hue = (($c[0] - $c[1]) / $d) + 4 }
        if ($hue -lt 0) { $hue += 6 }
    }
    $sat = [math]::Min(1.0, $sat * $Boost)
    $out = '#'
    foreach ($n in @(0, 8, 4)) {
        $k = ($n + $hue * 2) % 12
        $v = $Light - ($sat * [math]::Min($Light, 1 - $Light)) * [math]::Max(-1, [math]::Min($k - 3, [math]::Min(9 - $k, 1)))
        $out += ([int][math]::Round(255 * $v)).ToString('X2')
    }
    return $out
}
# The tones of a report, all taken from the one brand colour. A tone on which
# the text would no longer read is dropped for the colour itself.
function Get-BrandTones {
    param([string]$Seal)
    $on = Get-OnColor $Seal
    if ($on -ne '#FFFFFF') {
        # A light colour stays flat, and what is written on white is written in ink.
        return @{ On = $on; Hi = $Seal; Mid = $Seal; Deep = $Seal; Accent = $on; Link = $on; Dark = $false }
    }
    $c = @(1, 3, 5 | ForEach-Object { [Convert]::ToInt32($Seal.Substring($_, 2), 16) / 255.0 })
    $l = ([math]::Max($c[0], [math]::Max($c[1], $c[2])) + [math]::Min($c[0], [math]::Min($c[1], $c[2]))) / 2
    $t = @{ On = $on; Hi = (Get-Tone $Seal ($l * 1.22)); Mid = (Get-Tone $Seal ($l * 0.76)); Deep = (Get-Tone $Seal ($l * 0.53)); Dark = $true }
    if ((Get-Contrast $t.Hi '#FFFFFF') -lt 7) { $t.Hi = Get-Tone $Seal ($l * 0.9) }
    $t.Accent = Get-Tone $Seal 0.73 1.7
    if ((Get-Contrast $t.Accent $t.Hi) -lt 4.5) { $t.Accent = $on }
    $t.Link = Get-Tone $Seal 0.42 1.25
    if ((Get-Contrast $t.Link '#FFFFFF') -lt 5) { $t.Link = $Seal }
    return $t
}
function Get-BrandNameHtml {
    param($Brand)
    return (ConvertTo-HtmlSafe $Brand.ProductName).Replace(' ', '&nbsp;')
}

# --------------------------------------------------------------------------
# Fontes : l'identite typographique doit VOYAGER avec le rapport
# --------------------------------------------------------------------------
# Le modele demande Inter et JetBrains Mono. Aucune n'est installee
# sur un poste Windows courant, et aucune ne peut etre chargee depuis un CDN :
# l'outil travaille hors ligne. Sans embarquement, le navigateur retombait
# silencieusement sur Cambria, Segoe UI et Consolas -- verifie au pdffonts sur
# le tirage du 24/08, ou pas un seul glyphe n'etait celui du modele.
#
# Deux consequences, la seconde pire que la premiere : le document ne
# ressemblait pas a la maquette, et il ne ressemblait PAS AU MEME DOCUMENT d'un
# poste a l'autre, selon les fontes qui s'y trouvaient. Pour une piece signee
# dont deux exemplaires doivent etre comparables, c'est un defaut.
#
# Les fontes sont donc des ressources versionnees (ASSETS\fonts), sous-ensemble
# aux glyphes utiles, encodees en base64 dans le document. Le rapport devient
# identique partout et reste hors ligne. Leur absence est SIGNALEE, jamais
# subie : une degradation silencieuse est ce qui a permis au defaut de durer.
$script:ExpectedFaces = @(
    'inter-400-normal','inter-500-normal','inter-600-normal',
    'jetbrains-mono-400-normal','jetbrains-mono-700-normal'
)
$script:FontFamilyNames = @{
    'inter'          = 'Inter'
    'jetbrains-mono' = 'JetBrains Mono'
}

function Get-FontFaceCss {
    param([string]$FontDir)
    if (-not (Test-Path -LiteralPath $FontDir)) {
        Write-Warn "Font directory not found: $FontDir"
        Write-Warn 'The report will render in system fallback fonts and will NOT look the same on another machine.'
        return ''
    }
    $sb = New-Object System.Text.StringBuilder
    $found = 0
    $bytes = 0
    foreach ($face in $script:ExpectedFaces) {
        $path = Join-Path $FontDir ($face + '.woff2')
        if (-not (Test-Path -LiteralPath $path)) {
            Write-Warn "Missing font face: $face.woff2 (this weight will fall back to a system font)"
            continue
        }
        # inter-600-normal -> famille 'inter', graisse 600, style normal
        if ($face -notmatch '^(.+)-(\d{3})-(normal|italic)$') {
            Write-Warn "Font file name not understood, skipped: $face.woff2"
            continue
        }
        $famKey = $Matches[1]; $weight = $Matches[2]; $style = $Matches[3]
        $family = $famKey
        if ($script:FontFamilyNames.ContainsKey($famKey)) { $family = $script:FontFamilyNames[$famKey] }
        $raw = [System.IO.File]::ReadAllBytes($path)
        $bytes += $raw.Length
        $b64 = [Convert]::ToBase64String($raw)
        [void]$sb.Append("@font-face{font-family:'$family';font-style:$style;font-weight:$weight;")
        # font-display:block -- l'impression sans interface ne doit jamais partir
        # sur une fonte de substitution en attendant la bonne.
        [void]$sb.Append("font-display:block;src:url(data:font/woff2;base64,$b64) format('woff2')}")
        [void]$sb.AppendLine()
        $found++
    }
    if ($found -eq 0) {
        Write-Warn 'No font embedded: the report falls back to system fonts.'
        return ''
    }
    Write-OK ("Fonts embedded: {0}/{1} faces, {2} KB" -f $found, @($script:ExpectedFaces).Count, [math]::Round($bytes / 1024))
    if ($found -lt @($script:ExpectedFaces).Count) {
        Write-Warn 'Some faces are missing: the document will not be typographically identical elsewhere.'
    }
    return $sb.ToString()
}

# --------------------------------------------------------------------------
# Empreinte des constats
# --------------------------------------------------------------------------
# Un seul texte, sans element dedans : un debut colore a part se copie a part.
# Un trait sous les huit premiers caracteres, ceux que les signataires recopient,
# est dessine par la feuille de style. Aucun motif tire de l'empreinte : il
# passait pour un logo.
function Format-Digest {
    param([string]$Hash)
    return '<p class="dg">' + (ConvertTo-HtmlSafe $Hash) + '</p>'
}

# --------------------------------------------------------------------------
# Mesures : cherchees par regle ET par classe de constat
# --------------------------------------------------------------------------
function Get-MeasureNode {
    param($Measures, [string]$RuleId, [string]$Class, [string]$Key = '')
    if (-not $Measures -or -not $Class) { return $null }
    $names = @($Measures.PSObject.Properties.Name)
    if ($names -contains $RuleId) {
        $forRule = $Measures.$RuleId
        # Two findings of one class can call for different work: the evaluator
        # then names the measure it means.
        if ($Key -and (@($forRule.PSObject.Properties.Name) -contains $Key)) { return $forRule.$Key }
        if (@($forRule.PSObject.Properties.Name) -contains $Class) { return $forRule.$Class }
    }
    if ($names -contains 'generic') {
        $generic = $Measures.generic
        if (@($generic.PSObject.Properties.Name) -contains $Class) { return $generic.$Class }
    }
    return $null
}

# Les paliers de charge sont un vocabulaire ferme, donc totalisables. Si un
# palier ne se lit pas, le total est omis plutot que devine.
function ConvertTo-EffortMinutes {
    param([string]$Effort)
    if (-not $Effort -or $Effort -eq '-') { return 0 }
    $e = $Effort.Trim().ToLowerInvariant()
    if ($e -match '^(\d+)\s*min') { return [int]$Matches[1] }
    if ($e -match '^(\d+)\s*h')   { return ([int]$Matches[1]) * 60 }
    if ($e -match '^1/2\s*[jd]')  { return 240 }
    if ($e -match '^(\d+)\s*[jd]'){ return ([int]$Matches[1]) * 480 }
    return -1
}

function Format-EffortTotal {
    param([int]$Minutes, [string]$Language)
    if ($Minutes -le 0) { return '-' }
    if ($Minutes -lt 60) { return "$Minutes min" }
    if ($Minutes -ge 480) {
        # Half a day is as fine as an estimate of several days can claim.
        $txt = Format-Invariant ([math]::Round($Minutes / 240.0) / 2.0) '0.#'
        if ($Language -eq 'fr') { return ($txt.Replace('.', ',') + ' j') }
        return "$txt d"
    }
    $h = [math]::Floor($Minutes / 60)
    $m = $Minutes % 60
    if ($m -eq 0) { return "$h h" }
    return ('{0} h {1:D2}' -f $h, [int]$m)
}

# --------------------------------------------------------------------------
# Constats : la severite est LUE dans report-data.json, jamais rededuite
# --------------------------------------------------------------------------
function Get-FindingItems {
    param($ModuleDetails, $Measures, [string]$Language)
    $items = @()
    $sawSeverity = $false
    foreach ($m in $ModuleDetails) {
        foreach ($r in @($m.Rules)) {
            $props = @($r.PSObject.Properties.Name)
            $sv = 0
            if ($props -contains 'Severity') { $sawSeverity = $true; $sv = [int]$r.Severity }
            # Same rule as the collector (v0.11), applied to older data files:
            # a verified rule with a leftover task is never an emergency.
            if ("$($r.Status)" -eq 'cv' -and $sv -gt 2) { $sv = 2 }
            $fcls = ''
            if ($props -contains 'FindingClass') { $fcls = [string]$r.FindingClass }
            $mkey = ''
            if ($props -contains 'MeasureKey') { $mkey = [string]$r.MeasureKey }
            $node = Get-MeasureNode -Measures $Measures -RuleId $r.Id -Class $fcls -Key $mkey
            if ($props -contains 'Targets') { $node = Set-CommandTargets $node $r.Targets } else { $node = Set-CommandTargets $node @() }
            $act  = Get-MeasureText $node 'act'
            $body = Get-LocalizedValue $r.Meta $Language
            if ($body) { $body = $body.Substring(0, 1).ToUpperInvariant() + $body.Substring(1) }
            $items += [PSCustomObject]@{
                Rule = $r; Severity = $sv; FindingClass = $fcls; Measure = $node
                ModuleNumber = $m.Number; ModuleTitle = $m.Title
                Order = [int]($r.Id -replace '\D','')
                Name = (Get-LocalizedValue $r.Name $Language)
                Body = $body
                Act  = $act; MeasureKey = $mkey
            }
        }
    }
    if (-not $sawSeverity) {
        Write-Warn 'report-data.json carries no Severity field: findings cannot be ranked. Rebuild it with Build-ANSSIData.ps1.'
    }
    return ,@($items)
}

# Plusieurs constats peuvent partager un seul geste. Le cas type : trois regles
# illisibles faute de droits d'administrateur, que leve une seule relance en
# session administrateur. Les compter trois fois gonfle la charge et laisse
# croire a trois chantiers. Le premier constat du groupe porte la charge, les
# suivants renvoient a lui. Les mesures du bundle sont partagees entre regles :
# on annote l'item, jamais la mesure.
function Test-ElevationBlind {
    param($F)
    if ("$($F.FindingClass)" -ne 'blind') { return $false }
    $txt = (Get-LocalizedValue $F.Rule.Meta 'fr') + ' ' + (Get-LocalizedValue $F.Rule.Meta 'en')
    return ($txt -match 'acc(e|\u00e8)s refus|access denied')
}

function Set-SharedActions {
    param($Ranked)
    $first = @{}
    foreach ($f in $Ranked) {
        $f | Add-Member -NotePropertyName SameAs -NotePropertyValue '' -Force
        if (-not $f.Measure) { continue }
        $key = 'act:' + "$($f.Measure.act)"
        if (Test-ElevationBlind $f) { $key = 'elevation' }
        if ($first.ContainsKey($key)) { $f.SameAs = $first[$key] }
        else { $first[$key] = "$($f.Rule.Id)" }
    }
}

function Get-EffortText {
    param($F)
    if (@($F.PSObject.Properties.Name) -contains 'SameAs' -and $F.SameAs) {
        return (TX 'actionPlan.sameAs' @{ rule = $F.SameAs })
    }
    if ($F.Measure) { return "$($F.Measure.eff)" }
    return '-'
}

function Get-EffortMinutesOf {
    param($F)
    if (-not $F.Measure) { return 0 }
    if (@($F.PSObject.Properties.Name) -contains 'SameAs' -and $F.SameAs) { return 0 }
    return (ConvertTo-EffortMinutes ("$($F.Measure.eff)"))
}

# Le verdict d'ensemble : une phrase, deduite des classes de constat, jamais un
# score. Trois cas seulement, dans cet ordre : le diagnostic ne peut pas
# conclure tant que des regles restent illisibles faute de droits ; sinon des
# ecarts avres sont a corriger ; sinon rien d'avere n'a ete observe.
function Get-PostureVerdict {
    param($Ranked)
    $elev    = @($Ranked | Where-Object { Test-ElevationBlind $_ })
    # Only a rule that is not compliant counts as a confirmed gap. A verified
    # rule with a leftover task (one failed update) stays in the plan but does
    # not make the verdict.
    $defects = @($Ranked | Where-Object { "$($_.FindingClass)" -eq 'defect' -and "$($_.Rule.Status)" -ne 'cv' })
    $elevIds = (@($elev | ForEach-Object { "$($_.Rule.Id)" }) -join ', ')
    $defIds  = (@($defects | ForEach-Object { "$($_.Rule.Id)" }) -join ', ')
    $level = 'clear'
    if ($elev.Count -gt 0) { $level = 'incomplete' }
    elseif ($defects.Count -gt 0) { $level = 'defects' }
    $body = ''
    switch ($level) {
        'incomplete' {
            $body = TX 'summary.verdict.incompleteBody' @{ count = $elev.Count; rules = $elevIds }
            if ($defects.Count -gt 0) { $body += ' ' + (TX 'summary.verdict.alsoDefects' @{ count = $defects.Count; rules = $defIds }) }
        }
        'defects' { $body = TX 'summary.verdict.defectsBody' @{ count = $defects.Count; rules = $defIds } }
        default   { $body = TX 'summary.verdict.clearBody' }
    }
    return [PSCustomObject]@{ Level = $level; Title = (TX ('summary.verdict.' + $level)); Body = $body }
}

# --------------------------------------------------------------------------
# Evolution : ce qui a change depuis le diagnostic precedent du meme poste
# --------------------------------------------------------------------------
# L'historique est celui que Build-ANSSIData remplit a chaque collecte. Il est
# lu, jamais cree ni modifie ici. Sans historique, ou sans diagnostic anterieur
# du poste, la section le dit en une ligne ; une erreur de lecture l'omet.
function Get-ReportUtc {
    param($Value)
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    return ([datetime]::Parse("$Value", [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime()
}

function Get-Evolution {
    param($Data, [string]$Store, [string]$ConfigDir)
    if (-not $Store -or -not (Test-Path -LiteralPath (Join-Path $Store 'machines'))) { return $null }
    $fleetDir = Join-Path (Split-Path $script:ScriptRoot -Parent) 'Fleet'
    Import-Module (Join-Path $script:ScriptRoot 'Kivigi-CrossReference.psm1') -Force -DisableNameChecking -ErrorAction Stop
    Import-Module (Join-Path $fleetDir 'Kivigi-FleetStore.psm1') -Force -DisableNameChecking -ErrorAction Stop
    Import-Module (Join-Path $fleetDir 'Kivigi-FleetDrift.psm1') -Force -DisableNameChecking -ErrorAction Stop
    $salt   = Get-FleetSalt -Root $Store
    $serial = ''
    if (@($Data.Machine.PSObject.Properties.Name) -contains 'Serial') { $serial = "$($Data.Machine.Serial)" }
    $id  = Get-MachineIdHash -Salt $salt -Hostname "$($Data.Machine.Hostname)" -Serial $serial
    $now = Get-ReportUtc $Data.Report.GeneratedAt
    $prior = @(Get-FleetScans -Root $Store -MachineId $id | Where-Object { $_.ScanUtc -lt $now.AddSeconds(-1) })
    if ($prior.Count -eq 0) { return [PSCustomObject]@{ HasPrior = $false } }
    $prev = $prior[$prior.Count - 1]
    $set  = Import-FrameworkSet -ConfigDir $ConfigDir
    $cmp  = Compare-MachineScans -Prior (Get-ScanSnapshot -ReportData $prev.Data -Set $set) `
                                 -Current (Get-ScanSnapshot -ReportData $Data -Set $set)
    $by = @{}
    foreach ($k in @('resolved', 'improved', 'regressed', 'new', 'lostVisibility', 'gainedVisibility')) { $by[$k] = @() }
    foreach ($c in @($cmp.Changes | Where-Object { $_.Framework -eq 'anssi' })) { $by["$($c.Kind)"] += "$($c.Item)" }
    $human = ''
    if (@($prev.Data.Report.PSObject.Properties.Name) -contains 'GeneratedAtHuman') { $human = "$($prev.Data.Report.GeneratedAtHuman)" }
    if (-not $human) { $human = $prev.ScanUtc.ToString('dd/MM/yyyy HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) + ' UTC' }
    $sortIds = { param($a) @($a | Sort-Object { [int]("$_" -replace '\D', '') }) }
    $out = [ordered]@{ HasPrior = $true; PreviousHuman = (Format-ReportDate $human); PreviousCount = $prior.Count }
    foreach ($k in $by.Keys) { $out[$k] = (& $sortIds $by[$k]) }
    return [PSCustomObject]$out
}

function Set-ContentPolicy {
    param([string]$Html)
    $cspScripts = @()
    foreach ($mm in [regex]::Matches($Html, '<script>([\s\S]*?)</script>')) {
        $sh = [System.Security.Cryptography.SHA256]::Create()
        $cspScripts += ("'sha256-" + [Convert]::ToBase64String($sh.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($mm.Groups[1].Value))) + "'")
    }
    $scriptSrc = "'none'"
    if ($cspScripts.Count -gt 0) { $scriptSrc = ($cspScripts -join ' ') }
    $csp = "default-src 'none'; style-src 'unsafe-inline'; font-src data:; img-src data:; script-src $scriptSrc; base-uri 'none'; form-action 'none'; connect-src 'none'"
    return $Html.Replace('{{CSP}}', $csp)
}

function Protect-ReportFile {
    param([string]$Path)
    $state = 'skipped'
    if (Get-Command Protect-SensitiveFile -ErrorAction SilentlyContinue) { $state = Protect-SensitiveFile -Path $Path }
    switch ($state) {
        'protected'   { Write-OK "Access restricted to this account, SYSTEM and Administrators: $(Split-Path -Leaf $Path)" }
        'unsupported' { Write-Warn "This drive keeps no file permissions (FAT32/exFAT): $(Split-Path -Leaf $Path) is readable by anyone who holds the drive. Encrypt the drive (BitLocker To Go) or move the report to an NTFS folder." }
    }
}

function Get-EvolutionBlocks {
    param($Evolution)
    $b = @()
    if ($null -eq $Evolution) { return ,@($b) }
    $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'summary.evolution.title')) + '</h3>') -HeightMm 12.6 -IsHead $true
    if (-not $Evolution.HasPrior) {
        $t = TX 'summary.evolution.first'
        $b += New-Block -Html ('<p class="sm">' + (ConvertTo-HtmlSafe $t) + '</p>') -HeightMm (Get-TextMm -Text $t -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9))
        return ,@($b)
    }
    $lead = TX 'summary.evolution.lead' @{ date = $Evolution.PreviousHuman }
    $rows = ''
    $lines = 0
    foreach ($k in @('resolved', 'improved', 'regressed', 'new', 'lostVisibility', 'gainedVisibility')) {
        $ids = @($Evolution.$k)
        if ($ids.Count -eq 0) { continue }
        $cls = 'up'
        if ($k -in @('regressed', 'new')) { $cls = 'dn' }
        if ($k -in @('lostVisibility', 'gainedVisibility')) { $cls = 'nt' }
        $rows += "<div class=`"ev-r $cls`"><b>$($ids.Count)</b><span>$(ConvertTo-HtmlSafe (TX ('summary.evolution.' + $k) @{ count = $ids.Count }))</span><em>$(ConvertTo-HtmlSafe ($ids -join ', '))</em></div>"
        $lines++
    }
    if ($lines -eq 0) {
        $t = TX 'summary.evolution.unchanged' @{ date = $Evolution.PreviousHuman }
        $b += New-Block -Html ('<p class="sm">' + (ConvertTo-HtmlSafe $t) + '</p>') -HeightMm (Get-TextMm -Text $t -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9))
        return ,@($b)
    }
    $html = '<div class="evo"><p class="sm">' + (ConvertTo-HtmlSafe $lead) + '</p>' + $rows + '</div>'
    $b += New-Block -Html $html -HeightMm (6.0 + 7.2 * $lines)
    return ,@($b)
}

function Get-RankedFindings {
    param($Items)
    # A rule whose measure names nobody asks for nothing: it stays in the full
    # record and is not counted as a finding that calls for action.
    return ,@($Items | Where-Object { [int]$_.Severity -ge 1 -and (-not $_.Measure -or "$($_.Measure.who)" -ne '-') } | Sort-Object -Property `
        @{ Expression = 'Severity'; Descending = $true }, `
        @{ Expression = 'Order';    Descending = $false })
}

# Verified rules that still carry a task (keep the BitLocker recovery key, set
# the date of the next diagnostic). They used to be printed only deep in the
# module pages, so nobody was assigned them.
function Get-FollowUps {
    param($Items)
    $f = @($Items | Where-Object { [int]$_.Severity -eq 0 -and "$($_.Rule.Status)" -eq 'cv' -and $_.Measure -and "$($_.Measure.who)" -notin @('', '-') })
    foreach ($x in $f) { $x | Add-Member -NotePropertyName SameAs -NotePropertyValue '' -Force }
    return ,@($f)
}

# --------------------------------------------------------------------------
# Les sections, chacune rendue comme une liste de blocs mesures
# --------------------------------------------------------------------------
$script:WrapOpen = @{}
$script:WrapClose = @{}
$script:WrapHead = @{}

function Register-TableWrap {
    param([string]$Name, [string]$Class, [string[]]$Headers)
    if (-not $Headers) {
        # No column heads: the group lines say enough.
        $script:WrapOpen[$Name]  = "<table class=`"$Class`"><colgroup>$('<col>' * 5)</colgroup><tbody>"
        $script:WrapClose[$Name] = '</tbody></table>'
        $script:WrapHead[$Name]  = 0.0
        return
    }
    $th = ''
    foreach ($h in $Headers) { $th += '<th>' + (ConvertTo-HtmlSafe $h) + '</th>' }
    $script:WrapOpen[$Name]  = "<table class=`"$Class`"><thead><tr>$th</tr></thead><tbody>"
    $script:WrapClose[$Name] = '</tbody></table>'
    $script:WrapHead[$Name]  = $script:TableHeadMm
}

function Get-SummaryBlocks {
    param($Counts, $Ranked, [int]$Evaluable, [int]$BlindCount,
          [string]$EffortTotal, $Sources, [string]$Language, $Verdict = $null, $Evolution = $null)
    $b = @()
    $b += New-IntroBlock -Section 'summary' -Eyebrow (TX 'summary.eyebrow') -Title (TX 'summary.title')

    if ($Verdict) {
        $vh = '<div class="vd ' + $Verdict.Level + '">' + (Get-RingHtml -Counts $Counts) + '<div><span class="lb">' + (ConvertTo-HtmlSafe (TX 'summary.verdict.label')) +
              '</span><h3>' + (ConvertTo-HtmlSafe $Verdict.Title) + '</h3><p>' + (ConvertTo-HtmlSafe $Verdict.Body) + '</p></div></div>'
        $b += New-Block -Html $vh -HeightMm (6.0 + [math]::Max(38.0, 14.5 + (Get-TextMm -Text $Verdict.Body -Pt 10 -Lh 1.5 -Cpl (Get-Cpl 126 10))))
    }
    $b += New-Block -Html (Get-FiguresHtml -Counts $Counts -WithNotes $true) -HeightMm (Get-FiguresMm)

    $kfKey = 'summary.keyFigureBody'
    if ($BlindCount -eq 0) { $kfKey = 'summary.keyFigureBodyFull' }
    $kfBody = TX $kfKey @{ evaluable = $Evaluable; blindCount = $BlindCount }
    $kfEff  = TX 'summary.effortLine' @{ effortTotal = $EffortTotal }

    # LA PAGE QUE LIT UN DIRIGEANT DOIT DIRE L'AGE DE CE QU'ELLE RESUME.
    # "7 conformes" sans "observe il y a 99 jours" surestime la confiance, et
    # la page de provenance arrive trente feuilles trop tard pour corriger.
    $fresh = ''
    $staleHtml = ''
    if ($Sources -and @($Sources).Count -gt 0) {
        # Trier par age en jours laisse les ex aequo se departager au hasard :
        # l'horodatage complet ne connait pas d'ex aequo.
        $oldest = @($Sources | Sort-Object { [datetime]$_.ObservedAt })[0]
        $age = [int]$oldest.AgeDays
        if ($age -ge 30) {
            $staleTxt  = TX 'summary.freshnessBody' @{ oldestDate = (Format-ReportDate "$($oldest.ObservedAtHuman)"); oldestAge = $age; page = '{{PROV_PAGE}}' }
            $staleHtml = '<p class="kf stale"><b>' + (ConvertTo-HtmlSafe (TX 'summary.freshnessLead')) + '</b> ' + (ConvertTo-HtmlSafe $staleTxt) + '</p>'
        } else {
            $fresh = ' ' + (TX 'summary.freshnessFresh' @{ page = '{{PROV_PAGE}}' })
        }
    }
    $kf = '<p class="kf"><b>' + (ConvertTo-HtmlSafe $kfEff) + '</b> ' + (ConvertTo-HtmlSafe ($kfBody + $fresh)) + '</p>'
    $b += New-Block -Html $kf -HeightMm ((Get-TextMm -Text ($kfEff + ' ' + $kfBody + $fresh) -Pt 9.4 -Lh 1.5 -Cpl (Get-Cpl 174 9.4)) + 4.0)
    if ($staleHtml) { $b += New-Block -Html $staleHtml -HeightMm ((Get-TextMm -Text $staleHtml -Pt 9.4 -Lh 1.5 -Cpl (Get-Cpl 174 9.4)) + 4.0) }

    $b += Get-EvolutionBlocks -Evolution $Evolution

    # What comes first: every defect, and what was judged urgent for another reason.
    # One line each, here to say what fits in one visit. The measure is in the plan.
    $first = @($Ranked | Where-Object { [int]$_.Severity -ge 3 -or (Get-RuleState $_.Rule) -eq 'df' })
    $lead = TX 'summary.path.lead'
    $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'summary.path.title')) + '</h3><p class="sm pth">' + (ConvertTo-HtmlSafe $lead) + '</p>') -HeightMm (15.6 + (Get-TextMm -Text $lead -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9))) -IsHead $true
    if ($first.Count -eq 0) {
        $b += New-Block -Html ('<p class="none">' + (ConvertTo-HtmlSafe (TX 'summary.noUrgent')) + '</p>') -HeightMm 8.0
        return ,@($b)
    }
    $used = 0.0
    foreach ($x in $b) { $used += $x.HeightMm }
    $b += Get-PathBlock -Items $first -RoomMm ($script:UsablePageMm - $used - 2.0)
    return ,@($b)
}

function Get-ActionPlanBlocks {
    param($Ranked, [string]$Language, $FollowUps = @())
    $groups = @{}
    $order  = @()
    $refs   = @{}
    $n = 1
    foreach ($f in $Ranked) { $refs["$($f.Rule.Id)"] = ('{0:D2}' -f $n); $n++ }
    foreach ($f in (@($Ranked) + @($FollowUps))) {
        if (-not $f.Measure) { continue }
        $who = "$($f.Measure.who)"
        if (-not $who -or $who -eq '-') { continue }
        if (-not $groups.ContainsKey($who)) { $groups[$who] = @(); $order += $who }
        $groups[$who] += $f
    }
    $b = @()
    $b += New-IntroBlock -Section 'actionPlan' -Eyebrow (TX 'rh.plan') -Title (TX 'actionPlan.title') -Lead (TX 'actionPlan.lead')
    Register-TableWrap -Name 'plan' -Class 'tbl pla' -Headers @()
    foreach ($who in $order) {
        $mins = 0
        $unknown = $false
        foreach ($f in $groups[$who]) {
            $m = Get-EffortMinutesOf $f
            if ($m -lt 0) { $unknown = $true } else { $mins += $m }
        }
        $tot = '-'
        if (-not $unknown) { $tot = Format-EffortTotal -Minutes $mins -Language $Language }
        $count = @($groups[$who]).Count
        $head = "<tr class=`"mrow`"><td colspan=`"5`"><span>$count $(ConvertTo-HtmlSafe (TX 'actionPlan.unit' @{ count = $count })) &middot; $tot</span>$(ConvertTo-HtmlSafe $who)</td></tr>"
        $next = "<tr class=`"mrow`"><td colspan=`"5`">$(ConvertTo-HtmlSafe (TX 'continued' @{ name = $who }))</td></tr>"
        if ($b.Count -gt 1) { $b += New-Block -Html '<tr class="gap"><td colspan="5"></td></tr>' -HeightMm 4.0 -Wrap 'plan' }
        $b += New-Block -Html $head -HeightMm 8.9 -Wrap 'plan' -IsHead $true -NextHtml $next
        foreach ($f in $groups[$who]) {
            $eff  = Get-EffortText $f
            $num  = $refs["$($f.Rule.Id)"]
            $ref  = ConvertTo-HtmlSafe (TX 'actionPlan.followUp')
            if ($num) { $ref = "<a href=`"#f$num`">$(ConvertTo-HtmlSafe (TX 'actionPlan.findingRef' @{ n = $num }))</a>" }
            $row = "<tr><td><i></i></td><td>$(Get-RuleBadge "$($f.Rule.Id)" (Get-RuleState $f.Rule))</td><td>$(ConvertTo-HtmlSafe $f.Act)</td><td>$(ConvertTo-HtmlSafe $eff)</td><td>$ref</td></tr>"
            $b += New-Block -Html $row -HeightMm (Get-RowHeightMm -Cells @($f.Act, $eff) -WidthsMm @(108, 20)) -Wrap 'plan'
        }
    }
    return ,@($b)
}

function Get-SpectrumBlocks {
    param($ModuleDetails, $Counts, [string]$Language)
    $b = @()
    $b += New-IntroBlock -Section 'spectrum' -Eyebrow (TX 'overview.sectionTitle') -Title (TX 'spectrum.title') -Lead (TX 'spectrum.lead')
    $states = @('df', 'pv', 'cv', 'hp')
    $hd = "<div class=`"spr hd`"><span class=`"spn`">$(ConvertTo-HtmlSafe (TX 'outOfScope.thModule'))</span><span>$(ConvertTo-HtmlSafe (TX 'spectrum.thRules'))</span><span class=`"spt`">$(ConvertTo-HtmlSafe (TX 'spectrum.thTheme'))</span><span class=`"spc`">"
    foreach ($k in $states) { $hd += "<span title=`"$(ConvertTo-HtmlSafe (TX ('status.' + $k + 'Long')))`"><u class=`"$k`"></u></span>" }
    $b += New-Block -Html ($hd + '</span></div>') -HeightMm 9.0
    foreach ($m in $ModuleDetails) {
        $title = ConvertTo-HtmlSafe (Get-LocalizedValue $m.Title $Language)
        $c = @{ df = 0; pv = 0; cv = 0; hp = 0 }
        $row = "<div class=`"spr`"><span class=`"spn`">$(ConvertTo-HtmlSafe $m.Number)</span><span class=`"spq`">"
        foreach ($r in @($m.Rules)) {
            $st   = Get-RuleState $r
            $c[$st]++
            $rid  = ConvertTo-HtmlSafe $r.Id
            $name = ConvertTo-HtmlSafe (Get-LocalizedValue $r.Name $Language)
            $row += "<i class=`"sq $st`" title=`"$rid - $name`">$($rid.Substring(1))</i>"
        }
        $row += "</span><span class=`"spt`">$title</span><span class=`"spc`">"
        foreach ($k in $states) {
            $cls = $k
            if ($c[$k] -eq 0) { $cls = 'z' }
            $row += "<b class=`"$cls`">$($c[$k])</b>"
        }
        $b += New-Block -Html ($row + '</span></div>') -HeightMm 10.6
    }
    $b += New-Block -Html ('<div style="margin-top:8mm">' + (Get-FiguresHtml -Counts $Counts -WithNotes $true) + '</div>') -HeightMm (8.0 + (Get-FiguresMm))
    $why = (TX 'spectrum.whyLead') + ' ' + (TX 'spectrum.whyBody')
    $b += New-Block -Html ('<div class="nb" style="margin-top:7mm"><b>' + (ConvertTo-HtmlSafe (TX 'spectrum.whyLead')) + '</b> ' + (ConvertTo-HtmlSafe (TX 'spectrum.whyBody')) + '</div>') `
                    -HeightMm (14.0 + (Get-TextMm -Text $why -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 165 9)))
    return ,@($b)
}

function Get-ModuleBlocks {
    # The record: what the probes read, rule by rule, without repeating the
    # measures the findings carry. Fifteen pages of repeated blocks became a
    # table one can scan.
    param($Items, [string]$Language)
    $b = @()
    $b += New-IntroBlock -Section 'moduleDetail' -Eyebrow (TX 'moduleRecord.eyebrow') -Title (TX 'moduleRecord.title') -Lead (TX 'moduleRecord.lead')
    Register-TableWrap -Name 'rec' -Class 'tbl rec' -Headers @(
        (TX 'outOfScope.thRule'), (TX 'moduleRecord.thObserved'), (TX 'moduleRecord.thState'))
    $mods = @()
    foreach ($f in $Items) { if ($mods -notcontains "$($f.ModuleNumber)") { $mods += "$($f.ModuleNumber)" } }
    foreach ($mod in $mods) {
        $own  = @($Items | Where-Object { "$($_.ModuleNumber)" -eq $mod })
        $mnum = ConvertTo-HtmlSafe $mod
        $mtit = Get-LocalizedValue $own[0].ModuleTitle $Language
        # The rules a workstation cannot answer are named on the module's own
        # line, so that no page starts with a leftover sentence about them.
        $hpIds = @($own | Where-Object { (Get-StatusClass $_.Rule.Status) -eq 'hp' } | ForEach-Object { "$($_.Rule.Id)" })
        $hpTxt = ''
        if ($hpIds.Count -gt 0) {
            $hpTxt = '<span>' + (ConvertTo-HtmlSafe (TX 'moduleRecord.hpOnly' @{ rules = ($hpIds -join ', '); page = '{{OOS_PAGE}}' })) + '</span>'
        }
        $mh = "<tr class=`"mrow`"><td colspan=`"3`">$hpTxt$(ConvertTo-HtmlSafe (TX 'modulePage.label')) $mnum &middot; $(ConvertTo-HtmlSafe $mtit)</td></tr>"
        $next = "<tr class=`"mrow`"><td colspan=`"3`">$(ConvertTo-HtmlSafe (TX 'continued' @{ name = ((TX 'modulePage.label') + ' ' + $mod + ' ' + [char]0x00B7 + ' ' + $mtit) }))</td></tr>"
        $hasRows = ($hpIds.Count -lt @($own).Count)
        $b += New-Block -Html $mh -HeightMm 8.0 -Wrap 'rec' -Tag $mnum -IsHead $hasRows -NextHtml $next
        foreach ($f in $own) {
            $r    = $f.Rule
            $st   = Get-StatusClass $r.Status
            $rid  = ConvertTo-HtmlSafe $r.Id
            if ($st -eq 'hp') { continue }
            $src  = Get-SourceText $r
            $cell = "<b>$(ConvertTo-HtmlSafe $f.Name)</b>"
            if ($f.Body -or $src) { $cell += "<span class=`"ro`">$(ConvertTo-HtmlSafe $f.Body) <span class=`"rs`">$((ConvertTo-HtmlSafe $src) -replace '^(\S+\s?:\s\S+)', '<span class="nw">$1</span>')</span></span>" }
            $html = "<tr id=`"$rid`"><td>$(Get-RuleBadge "$($r.Id)" (Get-RuleState $r))</td><td>$cell</td><td>$(Get-StatePill (Get-RuleState $r))</td></tr>"
            $h = 2.5 + (Get-TextMm -Text $f.Name -Pt 9 -Lh 1.45 -Cpl (Get-Cpl 123.5 9 $true))
            if ($f.Body -or $src) { $h += 0.4 + (Get-TextMm -Text "$($f.Body) $src" -Pt 9 -Lh 1.45 -Cpl (Get-Cpl 123.5 9)) }
            $b += New-Block -Html $html -HeightMm $h -Wrap 'rec' -Tag $mnum
        }
    }
    return ,@($b)
}

function Get-OutOfScopeBlocks {
    param($ModuleDetails, [int]$HpCount, [string]$Language)
    $b = @()
    $b += New-IntroBlock -Section 'outOfScope' -Eyebrow (TX 'rh.outOfScope') -Title (TX 'outOfScope.title' @{ hpCount = $HpCount }) -Lead (TX 'outOfScope.lead')
    Register-TableWrap -Name 'oos' -Class 'tbl oos' -Headers @(
        (TX 'outOfScope.thRule'), (TX 'outOfScope.thTitle'),
        (TX 'outOfScope.thModule'), (TX 'outOfScope.thReason'))
    foreach ($m in $ModuleDetails) {
        foreach ($r in @($m.Rules)) {
            if ($r.Status -ne 'hp') { continue }
            $rid  = ConvertTo-HtmlSafe $r.Id
            $name = Get-LocalizedValue $r.Name $Language
            $mnum = ConvertTo-HtmlSafe $m.Number
            $why  = Get-LocalizedValue $r.Meta $Language
            $row = "<tr><td>$(Get-RuleBadge "$($r.Id)" 'hp')</td><td>$(ConvertTo-HtmlSafe $name)</td><td class=`"n`">$mnum</td><td>$(ConvertTo-HtmlSafe $why)</td></tr>"
            $b += New-Block -Html $row -HeightMm (Get-RowHeightMm -Cells @($name, $why) -WidthsMm @(80, 62) -Pad 2.8) -Wrap 'oos'
        }
    }
    return ,@($b)
}

# --------------------------------------------------------------------------
# NIS2 et ISO/IEC 27001 (Phase 8.1)
# --------------------------------------------------------------------------
# Les memes constats, relus contre deux autres referentiels. La table de
# correspondance (CONFIG\frameworks) dit quelle regle ANSSI parle a quel
# controle, et avec quelle assurance ; Kivigi-CrossReference en tire une
# posture par controle. Cette section l'imprime -- et imprime aussi ce que le
# scan ne couvre pas, parce qu'une liste de controles "rien a signaler" sans
# la liste de ceux qu'on n'a pas regardes se lit comme une conformite.
$script:FwStateClass = @{ 'issue' = 'df'; 'partial' = 'pv'; 'clear' = 'cv'; 'notAssessed' = 'hp' }

function TFW {
    param([string]$Key)
    return (Format-Typography (Get-BundleValue -Root $script:BundleRoot -Path $Key))
}

function Get-FwRulesHtml {
    param($Control)
    $parts = @()
    foreach ($r in @($Control.Rules)) {
        $t = ConvertTo-HtmlSafe $r
        if (@($Control.JudgedRules) -contains $r) { $t = "<b>$t</b>" }
        $parts += $t
    }
    return ($parts -join ', ')
}

function Get-FwPill {
    param([string]$State)
    $cls = $script:FwStateClass[$State]
    return "<span class=`"pl $cls`"><u></u>$(ConvertTo-HtmlSafe (TX ('frameworksPage.state.' + $State)))</span>"
}

function Get-FwCountsText {
    param($Controls)
    $c = @{ issue = 0; partial = 0; clear = 0; notAssessed = 0 }
    foreach ($x in @($Controls)) { $c[$x.State]++ }
    return (TX 'frameworksPage.counts' @{ issue = $c.issue; partial = $c.partial; clear = $c.clear; notAssessed = $c.notAssessed })
}

function Get-FrameworkBlocks {
    param([hashtable]$Set, [hashtable]$Verdicts, [string[]]$Active)
    $b = @()
    $b += New-IntroBlock -Section 'frameworks' -Eyebrow (TX 'rh.frameworks') -Title (TX 'frameworksPage.title') -Lead (TX 'frameworksPage.lead')

    $dl = TX 'frameworksPage.disclaimerLead'
    $db = TX 'frameworksPage.disclaimerBody'
    $b += New-Block -Html ('<div class="nb"><b>' + (ConvertTo-HtmlSafe $dl) + '</b> ' + (ConvertTo-HtmlSafe $db) + '</div>') `
                    -HeightMm (7.0 + (Get-TextMm -Text ($dl + ' ' + $db) -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 165 9)))

    if ($Active -contains 'nis2') {
        $p = Get-FrameworkPosture -Verdicts $Verdicts -FrameworkId 'nis2' -Set $Set
        $v = TX 'frameworksPage.nis2Version'
        $s = TX 'frameworksPage.nis2Scope'
        $n = Get-FwCountsText $p.Controls
        $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'frameworksPage.nis2Title')) + '</h3>' +
                               '<p class="sm">' + (ConvertTo-HtmlSafe $v) + ' ' + (ConvertTo-HtmlSafe $s) + '</p>' +
                               '<p class="sm" style="margin:1.6mm 0 3mm"><b>' + (ConvertTo-HtmlSafe $n) + '</b></p>') `
                        -HeightMm (17.0 + (Get-TextMm -Text ($v + ' ' + $s) -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)) + (Get-TextMm -Text $n -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))
        Register-TableWrap -Name 'fwn' -Class 'tbl fwn' -Headers @(
            (TX 'frameworksPage.thPoint'), (TX 'frameworksPage.thRequirement'), (TX 'frameworksPage.thState'),
            (TX 'frameworksPage.thRules'), (TX 'frameworksPage.thIr'), (TX 'frameworksPage.thConfidence'))
        foreach ($c in $p.Controls) {
            $title = TFW $c.TitleKey
            $point = $c.Id.Substring($c.Id.Length - 1)
            $ir    = (@($c.IrSections) -join ', ')
            $conf  = [string][char]0x2013
            if ($c.Confidence) { $conf = TX ('frameworksPage.confidence.' + $c.Confidence) }
            $rulesTxt = (@($c.Rules) -join ', ')
            $row = "<tr><td class=`"n`">$(ConvertTo-HtmlSafe $point)</td><td>$(ConvertTo-HtmlSafe $title)</td>" +
                   "<td>$(Get-FwPill $c.State)</td><td>$(Get-FwRulesHtml $c)</td><td>$(ConvertTo-HtmlSafe $ir)</td><td>$(ConvertTo-HtmlSafe $conf)</td></tr>"
            $b += New-Block -Html $row -HeightMm ([math]::Max(6.9, (Get-RowHeightMm -Cells @($title, $rulesTxt, $ir) -WidthsMm @(50, 36, 26) -Pad 1.8 -Gutter 4.0 -Pt 8.6 -Lh 1.4))) -Wrap 'fwn'
        }
    }

    if ($Active -contains 'iso27001') {
        $p = Get-FrameworkPosture -Verdicts $Verdicts -FrameworkId 'iso27001' -Set $Set
        $mapped = @($p.Controls | Where-Object { $_.Mapped })
        $v = TX 'frameworksPage.isoVersion'
        $m = TX 'frameworksPage.isoMapped' @{ mapped = $mapped.Count; total = $p.Summary.Total }
        $n = Get-FwCountsText $mapped
        $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'frameworksPage.isoTitle')) + '</h3>' +
                               '<p class="sm">' + (ConvertTo-HtmlSafe $v) + ' ' + (ConvertTo-HtmlSafe $m) + '</p>' +
                               '<p class="sm" style="margin:1.6mm 0 3mm"><b>' + (ConvertTo-HtmlSafe $n) + '</b></p>') `
                        -HeightMm (17.0 + (Get-TextMm -Text ($v + ' ' + $m) -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)) + (Get-TextMm -Text $n -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))
        Register-TableWrap -Name 'fwi' -Class 'tbl fwi' -Headers @(
            (TX 'frameworksPage.thControl'), (TX 'frameworksPage.thRequirement'), (TX 'frameworksPage.thState'),
            (TX 'frameworksPage.thRules'), (TX 'frameworksPage.thConfidence'))
        foreach ($c in $mapped) {
            $title = TFW $c.TitleKey
            $conf  = [string][char]0x2013
            if ($c.Confidence) { $conf = TX ('frameworksPage.confidence.' + $c.Confidence) }
            $rulesTxt = (@($c.Rules) -join ', ')
            $row = "<tr><td class=`"n`">$(ConvertTo-HtmlSafe $c.Id)</td><td>$(ConvertTo-HtmlSafe $title)</td>" +
                   "<td>$(Get-FwPill $c.State)</td><td>$(Get-FwRulesHtml $c)</td><td>$(ConvertTo-HtmlSafe $conf)</td></tr>"
            $b += New-Block -Html $row -HeightMm ([math]::Max(7.4, (Get-RowHeightMm -Cells @($title, $rulesTxt) -WidthsMm @(69, 36) -Pad 2.2))) -Wrap 'fwi'
        }

        # Ce que le scan ne couvre pas : nomme, pas seulement compte.
        $unmapped = @($p.Controls | Where-Object { -not $_.Mapped })
        if ($unmapped.Count -gt 0) {
            $gl = TX 'frameworksPage.gapsLead' @{ count = $unmapped.Count }
            $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'frameworksPage.gapsTitle')) + '</h3><p class="sm">' + (ConvertTo-HtmlSafe $gl) + '</p>') `
                            -HeightMm (12.6 + (Get-TextMm -Text $gl -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9))) -IsHead $true
            foreach ($g in @('org', 'phys', 'dev', 'obs')) {
                $ids = @($unmapped | Where-Object { $_.GapCategory -eq $g } | ForEach-Object { $_.Id })
                if ($ids.Count -eq 0) { continue }
                $line = TX 'frameworksPage.gapLine' @{ label = (TX ('frameworksPage.gap.' + $g)); count = $ids.Count }
                $b += New-Block -Html ('<p class="sm" style="margin-top:1.4mm"><b>' + (ConvertTo-HtmlSafe $line) + '</b>' + (ConvertTo-HtmlSafe ($ids -join ', ')) + '</p>') `
                                -HeightMm (1.4 + (Get-TextMm -Text ($line + ($ids -join ', ')) -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))
            }
        }
    }

    $lg = TX 'frameworksPage.legend'
    $b += New-Block -Html ('<p class="sm" style="margin-top:3.4mm">' + (ConvertTo-HtmlSafe $lg) + '</p>') `
                    -HeightMm (3.4 + (Get-TextMm -Text $lg -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))
    return ,@($b)
}

# --------------------------------------------------------------------------
# Provenance et integrite
# --------------------------------------------------------------------------
# La section que ce rapport n'avait pas et qu'un auditeur reclame en premier :
# d'ou viennent les constats, quand ont-ils ete OBSERVES, et comment verifier
# que le document n'a pas bouge depuis.
#
# La date d'observation n'est pas la date d'emission. Un rapport emis
# aujourd'hui a partir d'un scan de mai decrit l'etat du poste en mai. Le
# taire serait une faute : la fraicheur de chaque source est imprimee, et
# l'ecart en jours avec l'emission avec elle.
function Get-VerifyCommand {
    # The printed check has to succeed on the delivered file. It used to be a
    # bare certutil, which can never match: the hash is computed with its own
    # 64 characters set to zero, and the file then carries it.
    # It runs in its own scope and checks that a hash was found: a missing file
    # must print False, never the True of a previous run.
    return (@(
        '& { $e = [Text.Encoding]::GetEncoding(28591);'
        '$f = Join-Path $PWD ''{{REPORT_ID}}.html'';'
        '$t = $e.GetString([IO.File]::ReadAllBytes($f));'
        '$h = [regex]::Match($t, ''hash-block">([0-9a-f]{64})<'').Groups[1].Value;'
        '$s = [Security.Cryptography.SHA256]::Create();'
        '$s = $s.ComputeHash($e.GetBytes($t.Replace($h, "0" * 64)));'
        '$h.Length -eq 64 -and (-join ($s | ForEach-Object { $_.ToString("x2") })) -eq $h }'
    ) -join "`n")
}

function Get-ProvenanceBlocks {
    param($Sources, [string]$VerdictDigest, [string]$Language, $Missing = @())
    $b = @()
    $b += New-IntroBlock -Section 'provenance' -Eyebrow (TX 'rh.provenance') -Title (TX 'provenance.title') -Lead (TX 'provenance.lead')

    if (-not $Sources -or @($Sources).Count -eq 0) {
        $b += New-Block -Html ('<p class="none">' + (ConvertTo-HtmlSafe (TX 'provenance.noSources')) + '</p>') -HeightMm 8.0
    } else {
        Register-TableWrap -Name 'prov' -Class 'tbl prv' -Headers @(
            (TX 'provenance.thEngine'), (TX 'provenance.thObserved'),
            (TX 'provenance.thAge'), (TX 'provenance.thHash'))
        foreach ($s in $Sources) {
            $eng  = ConvertTo-HtmlSafe "$($s.Engine)"
            $file = ConvertTo-HtmlSafe "$($s.File)"
            $obs  = ConvertTo-HtmlSafe (Format-ReportDate "$($s.ObservedAtHuman)" 'MMM')
            $age  = [int]$s.AgeDays
            $ageTxt = TX 'provenance.ageDays' @{ days = $age }
            $cls = 'n'
            if ($age -ge 30) { $cls = 'n stale' }
            $hash = ConvertTo-HtmlSafe "$($s.Sha256)"
            $short = $hash
            if ($short.Length -gt 20) { $short = $short.Substring(0, 20) + [char]0x2026 }
            $row = "<tr><td><b>$eng</b><span class=`"fnm`">$file</span></td><td class=`"n`">$obs</td><td class=`"$cls`">$(ConvertTo-HtmlSafe $ageTxt)</td><td class=`"hsh`">$short</td></tr>"
            $b += New-Block -Html $row -HeightMm (8.2 + (Get-CommandLines "$($s.File)" 46) * 4.0) -Wrap 'prov'
        }
        $b += New-Block -Html ('<p class="sm" style="margin-top:2.4mm">' + (ConvertTo-HtmlSafe (TX 'provenance.staleNote')) + '</p>') -HeightMm (2.6 + (Get-TextMm -Text (TX 'provenance.staleNote') -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))
    }

    # v0.9.1 : une sonde absente pour CE poste est dite, pas comblee.
    $miss = @($Missing | Where-Object { $_ })
    if ($miss.Count -gt 0) {
        $mt = TX 'provenance.missingSources' @{ engines = ($miss -join ', ') }
        $b += New-Block -Html ('<p class="sm" style="margin-top:1.6mm;color:var(--pv)"><b>' + (ConvertTo-HtmlSafe $mt) + '</b></p>') `
                        -HeightMm (6.0 + (Get-TextMm -Text $mt -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))
    }

    # Empreinte des constats : independante de la langue et de la mise en page.
    $vd = '<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'provenance.verdictTitle')) + '</h3>' +
          '<p class="sm">' + (ConvertTo-HtmlSafe (TX 'provenance.verdictBody')) + '</p>' +
          '<div class="digest-block">' + (Format-Digest $VerdictDigest) + '</div>'
    $b += New-Block -Html $vd -HeightMm (23.5 + (Get-TextMm -Text (TX 'provenance.verdictBody') -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))

    $eng = TX 'provenance.engineBody' @{ version = $script:ProductVersion }
    # 7.3-D3 : une marque blanche change le nom, jamais l'origine. Sous un autre
    # nom, le moteur dit encore sur quoi il est construit (Apache 2.0, NOTICE).
    # La cle porte le nom en clair, pas {product} : la substitution ne la touche pas.
    if ($script:IsRebranded) { $eng = $eng + ' ' + (TX 'provenance.attribution') }
    $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'provenance.engineTitle')) + '</h3>' +
                           '<p class="sm">' + (ConvertTo-HtmlSafe $eng) + '</p>') `
                    -HeightMm (12.0 + (Get-TextMm -Text $eng -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)) + 0.6)

    $verify = Get-VerifyCommand
    $doc = '<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'provenance.documentTitle')) + '</h3>' +
           '<p class="sm" style="margin-bottom:2mm">' + (ConvertTo-HtmlSafe (TX 'provenance.documentBody')) + '</p>' +
           (New-CommandHtml -Cmd $verify -Label (TX 'terminal.verify') -Note (TX 'terminal.readOnly') -Shell 'PowerShell') +
           '<p class="sm" style="margin:2.4mm 0 1.6mm">' + (ConvertTo-HtmlSafe (TX 'provenance.verifyLead')) + '</p>' +
           '<div class="hash-block">{{REPORT_HASH}}</div>'
    $b += New-Block -Html $doc -HeightMm (32.6 + (Get-CommandMm $verify) + (Get-TextMm -Text (TX 'provenance.documentBody') -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))

    if ($Anonymize) { return ,@($b) }
    # Un rapport qu'on peut signer et une empreinte qui tient : les deux ne se
    # contredisent que si l'on ne dit pas sur quoi chaque empreinte porte.
    $sc = TX 'provenance.signedCopyBody'
    $b += New-Block -Html ('<p class="sm" style="margin-top:4mm"><b>' + (ConvertTo-HtmlSafe (TX 'provenance.signedCopyTitle')) + '.</b> ' + (ConvertTo-HtmlSafe $sc) + '</p>') `
                    -HeightMm (4.0 + (Get-TextMm -Text ((TX 'provenance.signedCopyTitle') + '. ' + $sc) -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)))
    return ,@($b)
}

# --------------------------------------------------------------------------
# Sommaire
# --------------------------------------------------------------------------
# Derive de la meme liste de sections qui place les pages : il ne peut donc pas
# les contredire.
function Get-TocBlocks {
    param($Sections)
    $b = @()
    $b += New-IntroBlock -Eyebrow (TX 'toc.eyebrow') -Title (TX 'toc.title')
    $n = 1
    $pg = @{}
    foreach ($s in $Sections) {
        $anchor = ConvertTo-HtmlSafe $s.Anchor
        $label  = ConvertTo-HtmlSafe (TX ('toc.sections.' + $s.Key))
        $pg[$s.Key] = [int]$s.Page
        $b += New-Block -Html "<a href=`"#$anchor`"><span class=`"tn`">$n</span><span>$label</span><span>$([int]$s.Page)</span></a>" `
                        -HeightMm 9.2 -Wrap 'toc'
        $n++
    }
    # Where each reader starts, and what each state means: a report of this
    # length is not read from the first page to the last.
    $rows = ''
    $h = 15.5
    foreach ($k in @('management', 'operator', 'auditor')) {
        $txt = TX ('toc.guide.' + $k) @{ summaryPage = $pg['summary']; planPage = $pg['actionPlan']; findingsPage = $pg['findings']; recordPage = $pg['moduleDetail']; provenancePage = $pg['provenance'] }
        $rows += '<b>' + (ConvertTo-HtmlSafe (TX ('toc.guide.' + $k + 'Label'))) + '</b><span>' + (ConvertTo-HtmlSafe $txt) + '</span>'
        $h += 4.2 + (Get-TextMm -Text $txt -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 137 9))
    }
    $b += New-Block -Html ('<h3 style="margin-top:8mm">' + (ConvertTo-HtmlSafe (TX 'toc.guide.title')) + '</h3><div class="gd">' + $rows + '</div>') -HeightMm $h
    $rows = ''
    $h = 15.5
    foreach ($k in @('df', 'pv', 'cv', 'hp')) {
        $txt = TX ('toc.states.' + $k)
        $rows += '<b>' + (Get-StatePill $k 'Long') + '</b><span>' + (ConvertTo-HtmlSafe $txt) + '</span>'
        $h += 5.4 + (Get-TextMm -Text $txt -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 137 9))
    }
    $b += New-Block -Html ('<h3 style="margin-top:8mm">' + (ConvertTo-HtmlSafe (TX 'toc.states.title')) + '</h3><div class="gd">' + $rows + '</div>') -HeightMm $h
    return ,@($b)
}


# --------------------------------------------------------------------------
# Conclusion et attestation
# --------------------------------------------------------------------------
# Ces deux pages vivaient dans le modele, hors de l'empaqueteur, et etaient
# donc les deux seules du document dont personne ne mesurait la hauteur. Une
# traduction plus longue ou un nom d'organisation etendu les faisait deborder
# en silence -- exactement le defaut que le reste de cette refonte elimine.
# Elles sont dimensionnees pour tenir sur une feuille chacune ; si un jour
# elles n'y tiennent plus, elles se paginent et le disent.
function Get-ConclusionBlocks {
    param($Counts, [int]$BlindCount, [string]$Language)
    $v = @{ cvCount = $Counts.cv; pvCount = $Counts.pv; dfCount = $Counts.df; hpCount = $Counts.hp; blindCount = $BlindCount; planPage = '{{PLAN_PAGE}}'; findingsPage = '{{FIND_PAGE}}' }
    $b = @()
    $b += New-IntroBlock -Section 'conclusion' -Eyebrow (TX 'rh.conclusion') -Title (TX 'conclusion.title') -Lead (TX 'conclusion.lead' $v)
    $w = Get-Cpl 115 9.2
    $notSays = 'conclusion.notSaysBody'
    if ($BlindCount -eq 0) { $notSays = 'conclusion.notSaysBodyFull' }
    foreach ($pair in @(
        @('conclusion.saysTitle',    'conclusion.saysBody'),
        @('conclusion.notSaysTitle', $notSays),
        @('conclusion.otherTitle',   'conclusion.otherBody'))) {
        $body = TX $pair[1] $v
        $side = Get-TextMm -Text (TX $pair[0]) -Pt 10.4 -Lh 1.3 -Cpl (Get-Cpl 43 10.4 $true)
        $b += New-Block -Html ('<div class="cx"><h3>' + (ConvertTo-HtmlSafe (TX $pair[0])) + '</h3><p>' + (ConvertTo-HtmlSafe $body) + '</p></div>') `
                        -HeightMm (10.2 + [math]::Max($side, (Get-TextMm -Text $body -Pt 9.2 -Lh 1.5 -Cpl $w)))
    }
    # What to do with the report once it is read. A defect to correct comes
    # first only when there is one.
    $steps = @()
    if ($Counts.df -gt 0) { $steps += 'conclusion.step1' }
    if ($Counts.pv -gt 0) { $steps += 'conclusion.step2' }
    $steps += @('conclusion.step3', 'conclusion.step4')
    foreach ($list in @(
        @('conclusion.stepsTitle',  'ol', $steps),
        @('conclusion.limitsLabel', 'ul', @('conclusion.limit1','conclusion.limit2','conclusion.limit3','conclusion.limit4','conclusion.limit5')))) {
        $li = ''
        $h = 14.0
        foreach ($k in $list[2]) {
            $txt = TX $k $v
            $li += '<li>' + (ConvertTo-HtmlSafe $txt) + '</li>'
            $h += (Get-TextMm -Text $txt -Pt 9.2 -Lh 1.5 -Cpl (Get-Cpl 164 9.2)) + 3.9
        }
        $b += New-Block -Html ('<h3 style="margin-top:7mm">' + (ConvertTo-HtmlSafe (TX $list[0])) + '</h3><' + $list[1] + ' class="li">' + $li + '</' + $list[1] + '>') -HeightMm $h
    }
    return ,@($b)
}

function Get-AttestationBlocks {
    param($VerdictDigest, $ModuleDetails, [hashtable]$Counts, [int]$PageTotal, [int]$ProvenancePage, [string]$Hostname,
          [string]$DateHuman, [string]$Technician, [string]$Contact, [string]$Language)
    $b = @()
    $b += New-IntroBlock -Section 'attestation' -Eyebrow (TX 'rh.attestation') -Title (TX 'attestation.title')

    # Ce que le signataire atteste, et sur quelle etendue. Une page de
    # signatures qui ne dit pas de combien de pages elle repond n'atteste rien :
    # il suffit d'en retirer une.
    $decl = TX 'attestation.declarationBody' @{ hostname = $Hostname; dateHuman = $DateHuman }
    $ext  = TX 'attestation.extent' @{ pages = $PageTotal }
    $html = '<p>' + (ConvertTo-HtmlSafe $decl) + '</p><p style="margin-top:2mm"><b style="font-weight:600">' + (ConvertTo-HtmlSafe $ext) + '</b></p>'
    $b += New-Block -Html $html -HeightMm ((Get-TextMm -Text ($decl + "`n" + $ext) -Pt 9.6 -Lh 1.5 -Cpl (Get-Cpl 172 9.6)) + 2.0)

    # L'empreinte des constats. C'est elle que les signatures
    # engagent, pas celle du fichier : une correction de mise en page ne doit
    # pas rendre une signature caduque.
    $total = 0
    $key = ''
    foreach ($k in @('df', 'pv', 'cv', 'hp')) {
        $total += [int]$Counts[$k]
        $key += "<li class=`"$k`"><u></u><b>$($Counts[$k])</b> $(ConvertTo-HtmlSafe (TX ('figures.' + $k) @{ count = $Counts[$k] }))</li>"
    }
    $eight = ''
    if ("$VerdictDigest".Length -ge 8) {
        $eight = '<p class="fk8">' + (ConvertTo-HtmlSafe (TX 'attestation.digestCopy')) + '</p><p class="f8">' + "$VerdictDigest".Substring(0, 8) + '</p>'
    }
    $html = '<div class="fpp"><div class="fpt">' + (Get-SealHtml $ModuleDetails) +
            '<div class="fpx"><h3>' + (ConvertTo-HtmlSafe (TX 'attestation.verdictLabel')) + '</h3>' +
            '<p class="fph">' + (ConvertTo-HtmlSafe (TX 'attestation.verdictLead' @{ total = $total })) + '</p>' + $eight +
            '<ul class="fpk">' + $key + '</ul></div></div>' +
            '<div class="fpv"><div class="fpl"><b>' + (ConvertTo-HtmlSafe (TX 'attestation.digestFull')) + '</b><span>' +
            (ConvertTo-HtmlSafe (TX 'attestation.verdictHint' @{ page = $ProvenancePage })) + '</span></div>' + (Format-Digest $VerdictDigest) + '</div></div>'
    $b += New-Block -Html $html -HeightMm 72.4

    # The version to share is not signed: a signature is a name. It says what was
    # taken out, what can still be recognised, and how it ties to the original.
    if ($Anonymize) {
        foreach ($k in @('kept', 'original')) {
            $t = TX "anonymised.${k}Body"
            $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX "anonymised.${k}Title")) + '</h3><p>' + (ConvertTo-HtmlSafe $t) + '</p>') `
                            -HeightMm (12.6 + (Get-TextMm -Text $t -Pt 9.6 -Lh 1.5 -Cpl (Get-Cpl 172 9.6)))
        }
        return ,@($b)
    }

    # Ce que le lecteur doit pouvoir constater sans nous croire sur parole :
    # ou s'arrete l'inscriptible et ou commence le fige.
    $wn = TX 'attestation.writableNote' @{ count = 12 }
    $b += New-Block -Html ('<h3 class="sec">' + (ConvertTo-HtmlSafe (TX 'attestation.signaturesTitle')) + '</h3>' +
                           '<p class="sm">' + (ConvertTo-HtmlSafe $wn) + '</p>') `
                    -HeightMm (12.0 + (Get-TextMm -Text $wn -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)) + 0.6)

    # SMART, MAIS SANS TOUCHER A L'AUTHENTIFICATION
    # Trois regles tenues ici :
    #   1. l'outil ne pre-remplit que ce qu'il a observe. Le nom du technicien
    #      vient de l'execution ; le destinataire, l'outil ne le connait pas,
    #      donc le champ reste VIDE. Ecrire "A completer" dans une valeur en
    #      fait une donnee du document, imprimee puis signee comme si c'en
    #      etait une. Un filigrane n'est pas un nom.
    #   2. rien de ce que l'outil pre-remplit n'entre dans le lien de signature.
    #      Le champ d'empreinte reste vide par construction : c'est la main du
    #      signataire qui lie la page a ce rapport-ci, et une machine ne peut
    #      pas produire cette main.
    #   3. chaque bloc dit ce que signer y engage. Une contre-signature muette
    #      se lit comme un aval sur le fond ; le destinataire accuse reception,
    #      il n'atteste pas les constats.
    $fName = ConvertTo-HtmlSafe (TX 'attestation.nameLabel')
    $fOrg  = ConvertTo-HtmlSafe (TX 'attestation.orgLabel')
    $fOrgP = ConvertTo-HtmlSafe (TX 'attestation.orgPlaceholder')
    $fRole = ConvertTo-HtmlSafe (TX 'attestation.roleLabel')
    $fRoleP= ConvertTo-HtmlSafe (TX 'attestation.rolePlaceholder')
    $fDig  = ConvertTo-HtmlSafe (TX 'attestation.digestFieldLabel')
    $d8    = ''
    if ($VerdictDigest -and $VerdictDigest.Length -ge 8) { $d8 = $VerdictDigest.Substring(0,8) }
    $fDigP = ConvertTo-HtmlSafe (TX 'attestation.digestFieldHint' @{ digest8 = $d8 })
    $fPl   = ConvertTo-HtmlSafe (TX 'attestation.placeLabel')
    $fPlP  = ConvertTo-HtmlSafe (TX 'attestation.placePlaceholder')
    $fDt   = ConvertTo-HtmlSafe (TX 'attestation.dateLabel')
    $fDtP  = ConvertTo-HtmlSafe (TX 'attestation.datePlaceholder')
    $fSg   = ConvertTo-HtmlSafe (TX 'attestation.signLabel')
    $atr   = 'data-sig="1" autocomplete="off" spellcheck="false"'
    $datr  = $atr + ' maxlength="8" pattern="[0-9a-f]{8}" inputmode="latin" autocapitalize="off"'

    # Une valeur connue est ecrite ; une valeur inconnue laisse parler le
    # placeholder, qui ne s'imprime pas comme une donnee.
    $techVal = " placeholder=`"$(ConvertTo-HtmlSafe (TX 'conclusion.contactPlaceholder'))`""
    if ($Technician) { $techVal = " value=`"$(ConvertTo-HtmlSafe $Technician)`"" }
    $contactVal = ''
    if ($Contact -and ($Contact -notmatch '^(A completer|A compl.ter|To be completed|-)$')) {
        $contactVal = " value=`"$(ConvertTo-HtmlSafe $Contact)`""
    }
    $contactP = ConvertTo-HtmlSafe (TX 'conclusion.contactPlaceholder')

    $sig = '<div class="sig">' +
      '<div class="sgb"><p class="l">' + (ConvertTo-HtmlSafe (TX 'conclusion.technicianLabel')) +
        '<span class="rl">' + (ConvertTo-HtmlSafe (TX 'attestation.technicianRole')) + '</span></p>' +
      "<label class=`"fk`" for=`"t1`">$fName</label><input class=`"fi`" id=`"t1`" name=`"tech.name`" $atr$techVal>" +
      "<label class=`"fk`" for=`"t2`">$fOrg</label><input class=`"fi`" id=`"t2`" name=`"tech.org`" $atr placeholder=`"$fOrgP`">" +
      "<label class=`"fk`" for=`"t4`">$fDig</label><input class=`"fi mono8`" id=`"t4`" name=`"tech.digest8`" $datr placeholder=`"$fDigP`">" +
      '<div class="pd">' +
        "<div><label class=`"fk`" for=`"t5`">$fPl</label><input class=`"fi`" id=`"t5`" name=`"tech.place`" $atr placeholder=`"$fPlP`"></div>" +
        "<div><label class=`"fk`" for=`"t6`">$fDt</label><input class=`"fi`" id=`"t6`" name=`"tech.date`" $atr placeholder=`"$fDtP`"></div></div>" +
      "<label class=`"fk`" for=`"t3`">$fSg</label><input class=`"fi sg`" id=`"t3`" name=`"tech.sign`" $atr></div>" +
      '<div class="sgb"><p class="l">' + (ConvertTo-HtmlSafe (TX 'conclusion.contactLabel')) +
        '<span class="rl">' + (ConvertTo-HtmlSafe (TX 'attestation.recipientRole')) + '</span></p>' +
      "<label class=`"fk`" for=`"d1`">$fName</label><input class=`"fi`" id=`"d1`" name=`"recip.name`" $atr$contactVal placeholder=`"$contactP`">" +
      "<label class=`"fk`" for=`"d2`">$fRole</label><input class=`"fi`" id=`"d2`" name=`"recip.role`" $atr placeholder=`"$fRoleP`">" +
      "<label class=`"fk`" for=`"d4`">$fDig</label><input class=`"fi mono8`" id=`"d4`" name=`"recip.digest8`" $datr placeholder=`"$fDigP`">" +
      '<div class="pd">' +
        "<div><label class=`"fk`" for=`"d5`">$fPl</label><input class=`"fi`" id=`"d5`" name=`"recip.place`" $atr placeholder=`"$fPlP`"></div>" +
        "<div><label class=`"fk`" for=`"d6`">$fDt</label><input class=`"fi`" id=`"d6`" name=`"recip.date`" $atr placeholder=`"$fDtP`"></div></div>" +
      "<label class=`"fk`" for=`"d3`">$fSg</label><input class=`"fi sg`" id=`"d3`" name=`"recip.sign`" $atr></div></div>"
    $b += New-Block -Html $sig -HeightMm 93.4

    $colo = '<div class="colo">' +
      '<div><b>' + (ConvertTo-HtmlSafe (TX 'attestation.coloFramework')) + '</b>' + (ConvertTo-HtmlSafe (TX 'attestation.frameworkName')) + '<br>' + (ConvertTo-HtmlSafe (TX 'attestation.frameworkEdition')) + '</div>' +
      '<div><b>' + (ConvertTo-HtmlSafe (TX 'attestation.coloTool')) + '</b>' + (ConvertTo-HtmlSafe (TX 'attestation.toolName' @{ version = $script:ProductVersion })) + '<br>' + (ConvertTo-HtmlSafe (TX 'attestation.toolMode')) + '</div>' +
      '<div><b>' + (ConvertTo-HtmlSafe (TX 'attestation.coloDoc')) + '</b>{{REPORT_ID}}<br>' + (ConvertTo-HtmlSafe $DateHuman) + ', ' + (ConvertTo-HtmlSafe (TX 'attestation.pagesLine' @{ pages = $PageTotal })) + '</div></div>'
    $b += New-Block -Html $colo -HeightMm 18.4
    return ,@($b)
}


# ===========================================================================
# PDF : IDENTITE DU DOCUMENT ET NAVIGATION
# ===========================================================================
# Chrome ecrit un PDF correct mais anonyme : Creator "HeadlessChrome", Producer
# "Skia/PDF", ni auteur, ni objet, ni mots-cles, et aucun signet sur 37 pages.
# Une piece d'audit qui se presente comme produite par un moteur de rendu, et
# qu'on ne peut parcourir qu'en faisant defiler, n'est pas une piece livrable.
#
# Chrome n'expose aucun moyen de renseigner ces champs. Ils sont donc ajoutes
# apres coup, par une MISE A JOUR INCREMENTALE : les octets existants ne sont
# jamais reecrits, on ajoute en fin de fichier une nouvelle version des objets
# concernes, une table xref pour eux seuls, et une bande-annonce qui pointe la
# precedente. C'est l'operation prevue par le format pour cela.
#
# Le procede a ete valide octet a octet sur un tirage reel avant d'etre ecrit
# ici : neuf signets pointant chacun sur la feuille dont le folio imprime
# correspond, et qpdf --check sans erreur. En cas de doute, la fonction ne
# touche a rien : un PDF sans metadonnees vaut infiniment mieux qu'un PDF casse.

$script:Latin1 = [System.Text.Encoding]::GetEncoding('ISO-8859-1')

# Chaine PDF en UTF-16BE avec BOM : sans cela "Conformite" perd ses accents
# dans le panneau Proprietes du lecteur.
function ConvertTo-PdfString {
    param([string]$Text)
    if ($null -eq $Text) { $Text = '' }
    $bytes = [System.Text.Encoding]::BigEndianUnicode.GetBytes($Text)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('(')
    [void]$sb.Append([char]0xFE); [void]$sb.Append([char]0xFF)
    foreach ($b in $bytes) {
        if ($b -eq 0x28 -or $b -eq 0x29 -or $b -eq 0x5C) { [void]$sb.Append('\') }
        [void]$sb.Append([char]$b)
    }
    [void]$sb.Append(')')
    return $sb.ToString()
}

# Derniere definition d'un objet : une mise a jour incrementale peut en contenir
# plusieurs, et c'est la derniere qui fait foi.
function Get-PdfObjectBody {
    param([string]$Doc, [int]$Num)
    $ms = [regex]::Matches($Doc, "(?m)^\s*$Num\s+0\s+obj")
    if ($ms.Count -eq 0) { return $null }
    $m = $ms[$ms.Count - 1]
    $e = $Doc.IndexOf('endobj', $m.Index)
    if ($e -lt 0) { return $null }
    return $Doc.Substring($m.Index, $e - $m.Index)
}

# Numeros des objets Page, dans l'ordre du document.
function Get-PdfPageObjects {
    param([string]$Doc, [int]$PagesRoot)
    $order = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack
    $stack.Push(@{ N = $PagesRoot; D = 0 })
    $seen = @{}
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        if ($cur.D -gt 12) { continue }
        if ($seen.ContainsKey($cur.N)) { continue }
        $seen[$cur.N] = $true
        $body = Get-PdfObjectBody -Doc $Doc -Num $cur.N
        if (-not $body) { continue }
        if ($body -match '/Type\s*/Page[^s]') { [void]$order.Add($cur.N); continue }
        $km = [regex]::Match($body, '/Kids\s*\[(.*?)\]', 'Singleline')
        if (-not $km.Success) { continue }
        $kids = @([regex]::Matches($km.Groups[1].Value, '(\d+)\s+0\s+R') | ForEach-Object { [int]$_.Groups[1].Value })
        [array]::Reverse($kids)
        foreach ($k in $kids) { $stack.Push(@{ N = $k; D = $cur.D + 1 }) }
    }
    return ,@($order.ToArray())
}

function Add-PdfMetadataAndOutline {
    param([string]$PdfPath, $Info, $Bookmarks)
    if (-not (Test-Path -LiteralPath $PdfPath)) { return $false }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($PdfPath)
        $doc   = $script:Latin1.GetString($bytes)

        $sx = [regex]::Match($doc, 'startxref\s+(\d+)\s*%%EOF\s*$')
        if (-not $sx.Success) { Write-Warn 'PDF: no final startxref; metadata left untouched.'; return $false }
        $prev = [int]$sx.Groups[1].Value
        if ($doc.Substring($prev, 4) -ne 'xref') {
            Write-Warn 'PDF: cross-reference stream (not a classic table); metadata left untouched.'
            return $false
        }
        $ti = $doc.LastIndexOf('trailer')
        if ($ti -lt 0) { Write-Warn 'PDF: no trailer; metadata left untouched.'; return $false }
        $tail = $doc.Substring($ti)
        $mInfo = [regex]::Match($tail, '/Info\s+(\d+)\s+0\s+R')
        $mRoot = [regex]::Match($tail, '/Root\s+(\d+)\s+0\s+R')
        $mSize = [regex]::Match($tail, '/Size\s+(\d+)')
        if (-not ($mInfo.Success -and $mRoot.Success -and $mSize.Success)) {
            Write-Warn 'PDF: trailer incomplete; metadata left untouched.'; return $false
        }
        $infoNo = [int]$mInfo.Groups[1].Value
        $rootNo = [int]$mRoot.Groups[1].Value
        $size   = [int]$mSize.Groups[1].Value

        $cat = Get-PdfObjectBody -Doc $doc -Num $rootNo
        if (-not $cat) { Write-Warn 'PDF: catalog not found; metadata left untouched.'; return $false }
        $mPages = [regex]::Match($cat, '/Pages\s+(\d+)\s+0\s+R')
        if (-not $mPages.Success) { Write-Warn 'PDF: page tree not found; metadata left untouched.'; return $false }
        $pages = Get-PdfPageObjects -Doc $doc -PagesRoot ([int]$mPages.Groups[1].Value)

        $marks = @($Bookmarks | Where-Object { [int]$_.Page -ge 1 -and [int]$_.Page -le @($pages).Count })
        if (@($marks).Count -ne @($Bookmarks).Count) {
            Write-Warn ('PDF: {0} of {1} bookmarks fall outside the {2} pages found; outline skipped.' -f `
                        (@($Bookmarks).Count - @($marks).Count), @($Bookmarks).Count, @($pages).Count)
            $marks = @()
        }

        $sb = New-Object System.Text.StringBuilder
        $newNums = New-Object System.Collections.ArrayList
        $newBody = @{}

        $infoStr = New-Object System.Text.StringBuilder
        [void]$infoStr.Append('<<')
        foreach ($k in @('Title','Author','Subject','Keywords','Creator','Producer')) {
            if ($Info.ContainsKey($k) -and $Info[$k]) {
                [void]$infoStr.Append('/').Append($k).Append(' ').Append((ConvertTo-PdfString $Info[$k]))
            }
        }
        [void]$infoStr.Append('>>')
        $newBody[$infoNo] = $infoStr.ToString()
        [void]$newNums.Add($infoNo)

        if (@($marks).Count -gt 0) {
            $firstItem = $size
            $outlineNo = $firstItem + @($marks).Count
            for ($i = 0; $i -lt @($marks).Count; $i++) {
                $n = $firstItem + $i
                $s = New-Object System.Text.StringBuilder
                [void]$s.Append('<</Title ').Append((ConvertTo-PdfString $marks[$i].Title))
                [void]$s.Append('/Parent ').Append($outlineNo).Append(' 0 R')
                if ($i -gt 0) { [void]$s.Append('/Prev ').Append($firstItem + $i - 1).Append(' 0 R') }
                if ($i -lt (@($marks).Count - 1)) { [void]$s.Append('/Next ').Append($firstItem + $i + 1).Append(' 0 R') }
                [void]$s.Append('/Dest [').Append($pages[[int]$marks[$i].Page - 1]).Append(' 0 R /XYZ null null null]>>')
                $newBody[$n] = $s.ToString()
                [void]$newNums.Add($n)
            }
            $newBody[$outlineNo] = ('<</Type /Outlines/First {0} 0 R/Last {1} 0 R/Count {2}>>' -f `
                                    $firstItem, ($firstItem + @($marks).Count - 1), @($marks).Count)
            [void]$newNums.Add($outlineNo)

            $inner = [regex]::Match($cat, 'obj\s*(<<.*>>)\s*$', 'Singleline')
            if ($inner.Success) {
                $c = $inner.Groups[1].Value
                $c = $c.Substring(0, $c.Length - 2) + ('/Outlines {0} 0 R/PageMode /UseOutlines>>' -f $outlineNo)
                $newBody[$rootNo] = $c
                [void]$newNums.Add($rootNo)
            } else {
                Write-Warn 'PDF: catalog body not parsed; bookmarks omitted.'
                foreach ($n in @($newNums)) { if ($n -ge $size) { $newBody.Remove($n) } }
                $newNums = New-Object System.Collections.ArrayList
                [void]$newNums.Add($infoNo)
            }
        }

        $out = New-Object System.Text.StringBuilder
        [void]$out.Append($doc)
        if (-not $doc.EndsWith("`n")) { [void]$out.Append("`n") }
        $sorted = @($newNums | Sort-Object)
        $offsets = @{}
        foreach ($n in $sorted) {
            $offsets[$n] = $out.Length
            [void]$out.Append($n).Append(" 0 obj`n").Append($newBody[$n]).Append("`nendobj`n")
        }
        $xrefAt = $out.Length
        [void]$out.Append("xref`n")
        foreach ($n in $sorted) {
            [void]$out.Append($n).Append(" 1`n")
            [void]$out.Append(('{0:D10} 00000 n ' -f $offsets[$n])).Append("`n")
        }
        $maxNo = ($sorted | Measure-Object -Maximum).Maximum
        $newSize = [math]::Max($size, $maxNo + 1)
        [void]$out.Append("trailer`n<</Size ").Append($newSize)
        [void]$out.Append("`n/Root ").Append($rootNo).Append(' 0 R')
        [void]$out.Append("`n/Info ").Append($infoNo).Append(' 0 R')
        [void]$out.Append("`n/Prev ").Append($prev).Append(">>`nstartxref`n").Append($xrefAt).Append("`n%%EOF`n")

        $tmp = $PdfPath + '.tmp'
        [System.IO.File]::WriteAllBytes($tmp, $script:Latin1.GetBytes($out.ToString()))

        # Relire ce qui a ete ecrit plutot que faire confiance a ce qui a ete
        # calcule : un PDF illisible produit en silence serait pire que l'absence
        # de metadonnees.
        $check = $script:Latin1.GetString([System.IO.File]::ReadAllBytes($tmp))
        $cx = [regex]::Match($check, 'startxref\s+(\d+)\s*%%EOF\s*$')
        if (-not $cx.Success -or $check.Substring([int]$cx.Groups[1].Value, 4) -ne 'xref') {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Write-Warn 'PDF: verification of the rewritten file failed; the original is kept as is.'
            return $false
        }
        Move-Item -LiteralPath $tmp -Destination $PdfPath -Force
        if (@($marks).Count -gt 0) {
            Write-OK ("PDF identity set and {0} bookmarks added" -f @($marks).Count)
        } else {
            Write-OK 'PDF identity set (no bookmarks)'
        }
        return $true
    } catch {
        Write-Warn "PDF metadata step skipped: $($_.Exception.Message)"
        return $false
    }
}

# ===========================================================================
# PDF CONVERSION
# ===========================================================================
# Re-running a diagnostic with the previous PDF still open in a viewer is the
# normal case in the field, not an edge case. Deleting the target then throws
# and the run dies after every expensive step has already succeeded. Losing a
# completed diagnostic to a file lock is not an acceptable outcome, so if the
# target cannot be cleared the report is written alongside it and the technician
# is told which file to open.
function Clear-PdfTarget {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $Path }
    try {
        Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        return $Path
    } catch {
        $dir  = Split-Path -Parent $Path
        $base = [System.IO.Path]::GetFileNameWithoutExtension($Path)
        $alt  = Join-Path $dir ("{0}-{1}.pdf" -f $base, (Get-Date -Format 'HHmmss'))
        Write-Warn "The existing PDF is open in another program and cannot be replaced."
        Write-Warn "Writing to $(Split-Path -Leaf $alt) instead. Close the open copy to reuse the original name."
        return $alt
    }
}

# A PDF ends with %%EOF. A file that merely exists may still be being written,
# or be what a killed browser left behind.
function Test-PdfComplete {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -lt 100) { return $false }
            $n = [int][Math]::Min(1024, $fs.Length)
            $buf = New-Object byte[] $n
            [void]$fs.Seek(-$n, 'End')
            $read = $fs.Read($buf, 0, $n)
            return ([System.Text.Encoding]::ASCII.GetString($buf, 0, $read) -match '%%EOF\s*$')
        } finally { $fs.Dispose() }
    } catch { return $false }
}

function ConvertTo-PdfWithBrowser {
    param([string]$Browser, [string]$HtmlPath, [string]$PdfPath, [int]$TimeoutSec = 120)
    if (-not $Browser) { return $false }
    $full = $HtmlPath
    if ($full.StartsWith('/')) { $full = 'file://' + $full }   # PowerShell 7 off Windows
    $uri = ([System.Uri]$full).AbsoluteUri
    # With no address the browser prints its start page, and that is a valid PDF.
    if (-not $uri) { Write-Warn "No file address for $HtmlPath"; return $false }
    Write-Step "Browser: $Browser"

    $tempRoot   = [System.IO.Path]::GetTempPath()
    $stamp      = [guid]::NewGuid().ToString('N').Substring(0,8)
    $profileDir = Join-Path $tempRoot "fo-edge-profile-$stamp"
    $errLog     = Join-Path $tempRoot "fo-edge-$stamp.log"

    # Start-Process joins these with spaces and does not quote them. A Windows
    # account named "Jean Dupont", or a folder with a space, split the path in
    # two and the browser wrote no PDF.
    $browserArgs = @(
        '--headless=new'
        '--disable-gpu'
        '--no-first-run'
        '--no-default-browser-check'
        '--disable-extensions'
        # Started elevated, Edge relaunches itself without the elevation and
        # the process waited on here ends at once.
        '--do-not-de-elevate'
        '--no-pdf-header-footer'
        # A private profile directory is not optional. When headless Edge shares
        # the default profile with a running Edge it attaches to that instance,
        # returns exit code 0 and writes nothing -- a success code and no file,
        # which is precisely the silent failure this function used to report.
        "--user-data-dir=`"$profileDir`""
        # The conclusion page describes a fingerprint that the template draws
        # from the report hash in script. Printing before script has run yields
        # a document whose own text refers to something not on the page.
        '--virtual-time-budget=15000'
        "--print-to-pdf=`"$PdfPath`""
        "`"$uri`""
    )

    $exitCode = 'unknown'
    try {
        $proc = Start-Process -FilePath $Browser -ArgumentList $browserArgs -NoNewWindow -PassThru `
                              -RedirectStandardError $errLog -ErrorAction Stop
        # Without a cached handle, PowerShell 5.1 loses the exit code.
        $null = $proc.Handle
        if ($proc.WaitForExit($TimeoutSec * 1000)) { $exitCode = $proc.ExitCode }
        else {
            Write-Warn "The browser did not finish within $TimeoutSec seconds and was stopped."
            try { $proc.Kill(); [void]$proc.WaitForExit(5000) } catch { }
        }
    } catch {
        Write-Warn "The browser could not be started: $($_.Exception.Message)"
        Remove-Item -LiteralPath $profileDir -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }

    # Edge can return before the write has landed, so completion is read from
    # the file. Thirty seconds at most after the process ends.
    $limit = (Get-Date).AddSeconds(30)
    if ($exitCode -eq 'unknown') { $limit = (Get-Date).AddSeconds(2) }
    while (-not ($ok = Test-PdfComplete -Path $PdfPath) -and ((Get-Date) -lt $limit)) { Start-Sleep -Milliseconds 250 }

    if (-not $ok) {
        Write-Warn "The browser exited with code $exitCode and wrote no complete PDF."
        Remove-Item -LiteralPath $PdfPath -Force -ErrorAction SilentlyContinue
        # Report what the browser said. An earlier version piped stderr to
        # Out-Null, so every failure looked identical and none could be diagnosed.
        if (Test-Path -LiteralPath $errLog) {
            $text = Get-Content -LiteralPath $errLog -Raw -ErrorAction SilentlyContinue
            if ($text) {
                $lines = @($text -split "`r?`n" | Where-Object { $_ -match '\S' })
                if ($lines.Count -gt 0) {
                    $tail = ($lines | Select-Object -Last 4) -join ' | '
                    Write-Warn "The browser reported: $tail"
                }
            }
        }
    }

    Remove-Item -LiteralPath $profileDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $errLog -Force -ErrorAction SilentlyContinue
    return $ok
}

function ConvertTo-ReportPdf {
    # The first engine that writes a complete PDF. The path can change: a PDF that is
    # open in a reader is left alone, and the new one takes a suffix.
    param([string]$HtmlPath, [string]$PdfPath, [string]$Engine)
    foreach ($b in @('Portable', 'Edge', 'Chrome')) {
        if ($Engine -ne 'Auto' -and $Engine -ne $b) { continue }
        $browser = Get-BrowserPath -Name $b
        if (-not $browser) { continue }
        $PdfPath = Clear-PdfTarget -Path $PdfPath
        if (ConvertTo-PdfWithBrowser -Browser $browser -HtmlPath $HtmlPath -PdfPath $PdfPath) {
            return [PSCustomObject]@{ Ok = $true; Engine = "$b headless"; Path = $PdfPath }
        }
    }
    if ($Engine -eq 'Wkhtmltopdf' -or $Engine -eq 'Auto') {
        Write-Warn 'No browser produced the PDF, trying wkhtmltopdf...'
        $PdfPath = Clear-PdfTarget -Path $PdfPath
        if (ConvertTo-PdfWithWkhtmltopdf -HtmlPath $HtmlPath -PdfPath $PdfPath) {
            return [PSCustomObject]@{ Ok = $true; Engine = 'wkhtmltopdf'; Path = $PdfPath }
        }
    }
    return [PSCustomObject]@{ Ok = $false; Engine = ''; Path = $PdfPath }
}

function ConvertTo-PdfWithWkhtmltopdf {
    param([string]$HtmlPath, [string]$PdfPath)
    $wk = Get-WkhtmltopdfPath
    if (-not $wk) { return $false }
    Write-Step "wkhtmltopdf: $wk"
    & $wk --enable-local-file-access `
          --page-size A4 `
          --margin-top 14mm --margin-bottom 14mm --margin-left 14mm --margin-right 14mm `
          --print-media-type --encoding UTF-8 `
          $HtmlPath $PdfPath 2>&1 | Out-Null
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0 -and $exitCode -ne 1) {
        Write-Warn "wkhtmltopdf exited with code $exitCode"
        if (-not (Test-Path $PdfPath)) { return $false }
    }
    return (Test-Path $PdfPath)
}

# ===========================================================================
# MAIN PIPELINE
# ===========================================================================
Write-Host ''
Write-Host '  +----------------------------------------------------------------+' -ForegroundColor White
Write-Host '  |            KIVIGI - ANSSI Diagnostic Report Builder            |' -ForegroundColor White
Write-Host '  +----------------------------------------------------------------+' -ForegroundColor White
Write-Host ''
Write-Step "Data    : $DataFile"
if ($script:UsingSample) {
    Write-Warn 'SAMPLE DATA. Nothing has been collected yet: this report describes a fictional machine.'
    Write-Warn 'Run Build-ANSSIData.ps1 first, or use the ANSSI report option of the launcher.'
}
Write-Step "Template: $TemplateFile"
Write-Step "Output  : $OutputDir"
Write-Host ''

Write-Step 'Loading JSON data...'
try {
    $data = Get-Content -LiteralPath $DataFile -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
    throw "Cannot parse data file '$DataFile': $($_.Exception.Message)"
}
Write-OK "Loaded report '$($data.Report.Id)' for host '$($data.Machine.Hostname)'"

Write-Step 'Loading HTML template...'
$template = Get-Content -LiteralPath $TemplateFile -Raw -Encoding UTF8
Write-OK "Template loaded ($($template.Length) chars)"

$guideTemplate = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $TemplateFile) 'anssi-commands.html') -Raw -Encoding UTF8
. (Join-Path $PSScriptRoot 'Kivigi-CommandCards.ps1')
$script:CardData = Get-Content -LiteralPath (Join-Path $ProjectRoot 'CONFIG\command-cards.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$script:DocLine = ''

. (Join-Path $PSScriptRoot 'Resolve-LocaleTokens.ps1')
# Borrow one function from the locale module and unload the module again: two
# copies loaded from two paths would break whoever imports it next.
if (-not (Get-Command Resolve-PluralForms -ErrorAction SilentlyContinue)) {
    $localeModule = Import-Module (Join-Path $ProjectRoot 'SCRIPTS\Core\Kivigi-Locale.psm1') -DisableNameChecking -PassThru -ErrorAction Stop
    $pluralFn = ${function:Resolve-PluralForms}
    Remove-Module -ModuleInfo $localeModule -Force
    Set-Item -Path function:Resolve-PluralForms -Value $pluralFn
}
$localeBundleDir = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'CONFIG\lang'

# Le bundle entier, pas seulement les mesures : les generateurs emettent du
# texte resolu parce qu'une hauteur se mesure sur une prose, pas sur un jeton.
$script:Bundle = $null
$measures = $null
try {
    $bundleFile = Join-Path $localeBundleDir "$Language.json"
    $script:BundleRoot = Get-Content -LiteralPath $bundleFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:Bundle = $script:BundleRoot.report.anssi
    $measures = $script:Bundle.measures
    Write-OK "Locale bundle loaded ($Language)"
} catch {
    throw "Locale bundle could not be loaded: $($_.Exception.Message)"
}
if (-not $measures) { Write-Warn 'No measures in the locale bundle: findings will carry no action.' }

# LA VERSION QUI A PRODUIT LES VERDICTS
# Un rapport de conformite sans numero de build n'est pas verifiable dans le
# temps : l'evaluation d'une regle change d'une version a l'autre, donc un
# "conforme" ne veut rien dire tant qu'on ignore sous quelles regles il a ete
# prononce. Le numero vient de CONFIG\version.json -- source unique -- via le
# mecanisme deja prevu pour cela, jamais d'un litteral tape dans un modele.
$productVersion = ''
try {
    # -DisableNameChecking: Utils exports Render-RichTextValue, and 'Render' is
    # not an approved verb. Without this, PowerShell prints a wall of warning
    # text mid-run in a tool a technician is watching, where it reads as an
    # error. Every other call site in the tree already passes this.
    Import-Module (Join-Path $ProjectRoot 'SCRIPTS\Core\Utils.psm1') -Force -DisableNameChecking -ErrorAction Stop
    $v = Get-KivigiVersion -From $PSScriptRoot
    if ($v) { $productVersion = 'v' + $v }
} catch {
    Write-Warn "Product version unavailable: $($_.Exception.Message)"
}
$script:ProductVersion = $productVersion

# --- Version a partager ---------------------------------------------------
# From here on $data holds no name. $sourceData keeps the original for the two
# questions that need it: is it a sample, and what did the last scan say.
$sourceData = $data
$privateNames = @()
if ($Anonymize) {
    Import-Module (Join-Path $PSScriptRoot 'Kivigi-Anonymise.psm1') -Force -DisableNameChecking -ErrorAction Stop
    if (-not $LabelFile) { $LabelFile = Join-Path (Split-Path -Parent $DataFile) 'report-labels.json' }
    $LabelFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LabelFile)
    $letter = Get-ReportLetter -Path $LabelFile -Hostname "$($data.Machine.Hostname)" -Serial "$($data.Machine.Serial)"
    if (-not $NoFileProtection) { Protect-ReportFile -Path $LabelFile }
    $extra = @()
    if ("$($data.Machine.Hostname)" -ieq "$env:COMPUTERNAME") { $extra = @("$env:USERNAME", "$env:USERDOMAIN") }
    $productText = @((Get-Content -LiteralPath $bundleFile -Raw -Encoding UTF8), $template,
        (Get-ChildItem -LiteralPath (Join-Path $ProjectRoot 'CONFIG\frameworks') -Filter '*.json' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 })) -join "`n"
    $anon = ConvertTo-AnonymisedReport -Data $data -Letter $letter -Texts $script:Bundle.anonymised -ProductText $productText -ExtraNames $extra
    $data = $anon.Data
    $privateNames = @($anon.Names)
    # The few sentences that speak of a named machine or of signatures.
    foreach ($o in @(
        @('toc.sections', 'attestation', 'section'), @('rh', 'attestation', 'section'), @('attestation', 'title', 'title'),
        @('attestation', 'declarationBody', 'body'), @('attestation', 'extent', 'extent'), @('attestation', 'digestCopy', 'digest'),
        @('classification', 'default', 'classification'), @('classification', 'coverNote', 'coverNote'))) {
        $node = $script:Bundle
        foreach ($seg in $o[0].Split('.')) { $node = $node.$seg }
        $node.($o[1]) = $script:Bundle.anonymised.($o[2])
    }
    $template = $template -replace '<button class="g" id="sv">.*?</button>', ''
    Write-OK "Anonymised as '$($anon.Label)'. Which machine it is: $LabelFile (do not send this file)"
    if (@($anon.Unchecked).Count -gt 0) {
        Write-Warn "Too short or too common to be searched for on the pages: $(@($anon.Unchecked) -join ', '). They were removed from the fields that hold them."
    }
}

$brand = Get-BrandProfile -ConfigDir (Join-Path $ProjectRoot 'CONFIG')
$script:SealColor     = $brand.SealColor
$script:Mark          = Get-BrandMark -Brand $brand -Size 16
$script:MarkInverse   = Get-BrandMark -Brand $brand -Size 16 -Inverse $true
# Beside the fingerprint that the signatures commit to, on the last page.
$script:MarkSeal      = Get-BrandMark -Brand $brand -Size 38
$script:BrandNameHtml = Get-BrandNameHtml -Brand $brand
$script:IsRebranded   = ($brand.ProductName -ne 'Kivigi')

# Marquage de diffusion : celui demande a la collecte, sinon celui du bundle.
$script:Classification = ''
if (@($data.Report.PSObject.Properties.Name) -contains 'Classification') {
    $script:Classification = "$($data.Report.Classification)"
}
# A sample names shares and accounts that exist nowhere: it says so on the cover,
# in the footer and above every command. The demo fleet and the bundled sample
# carry serial numbers that no real machine has.
$script:IsSample = $script:UsingSample -or ("$($sourceData.Machine.Serial)" -match '^(DEMOSN\d+|SAMPLE0+)$')
$classNote = TX 'classification.coverNote'
if ($script:IsSample) { $classNote = TX 'classification.sampleNote' }
if ($script:IsSample -and $Anonymize) { $classNote = (TX 'classification.coverNote') + ' ' + (TX 'classification.sample') + '.' }
if (-not $script:Classification) {
    $script:Classification = TX 'classification.default'
    if ($script:IsSample -and -not $Anonymize) { $script:Classification = TX 'classification.sample' }
}

# Commanditaire : affiche s'il est connu, omis sinon. Jamais un texte de
# remplissage -- la meme regle que pour le destinataire de la signature.
# The technician is left out the same way: an empty line on a cover looks
# like a mistake.
$clientName = ''
if (@($data.Report.PSObject.Properties.Name) -contains 'Client') { $clientName = "$($data.Report.Client)" }
if (-not $clientName -and -not $Anonymize) {
    Write-Warn 'No commissioning organisation was given (-ClientOrganisation): the cover will not name one.'
}
$serialText = Get-MachineFieldText $data.Machine.Serial
if ($Anonymize) { $serialText = '' }
$domainName = ''; $tenantName = ''
if (@($data.Machine.PSObject.Properties.Name) -contains 'Domain') { $domainName = "$($data.Machine.Domain)" }
if (@($data.Machine.PSObject.Properties.Name) -contains 'Tenant') { $tenantName = "$($data.Machine.Tenant)" }
$coverMeta = ''
foreach ($p in @(
    @('cover.clientLabel',        $clientName),
    @('cover.machineLabel',       "$($data.Machine.Hostname)"),
    @('cover.osLabel',            (Get-MachineFieldText $data.Machine.Os)),
    @('cover.issuedLabel',        (Format-ReportDate "$($data.Report.GeneratedAtHuman)" 'MMM')),
    @('cover.modelLabel',         (Get-MachineFieldText $data.Machine.MakeModel)),
    @('cover.serialLabel',        $serialText),
    @('machineFields.directory',  (Get-DirectoryText "$($data.Machine.Directory)")),
    @('cover.referenceLabel',     "$($data.Report.Id)"),
    @('cover.domainLabel',        $domainName),
    @('cover.tenantLabel',        $tenantName),
    @('machineFields.technician', "$($data.Report.Technician)".Trim()))) {
    if (-not $p[1]) { continue }
    # The reference is the longest value: it always takes the wide column.
    $cell = '<div>'
    if ($p[0] -eq 'cover.referenceLabel') { $cell = '<div class="rf">' }
    # Without an organisation the columns shift: the template widens the second.
    elseif ($p[0] -eq 'cover.clientLabel') { $cell = '<div class="cl">' }
    $val = ConvertTo-HtmlSafe $p[1]
    # A long domain name breaks at a dot or a hyphen; the others stay in one piece.
    if ($p[0] -eq 'cover.domainLabel') { $val = $val -replace '([.-])', '$1<wbr>' }
    elseif ($p[0] -ne 'cover.tenantLabel') { $val = $val -replace '(?<=^| )([^ ]*-[^ ]*)(?= |$)', '<span class="nw">$1</span>' }
    $coverMeta += $cell + '<dt>' + (ConvertTo-HtmlSafe (TX $p[0])) + '</dt><dd>' + $val + '</dd></div>'
}
if ($productVersion) { Write-OK "Engine version: $productVersion" }
else { Write-Warn 'The report will not name the build that produced it.' }


$script:WrapOpen['toc']  = '<div class="toc">'
$script:WrapClose['toc'] = '</div>'

# --- Provenance et empreinte des constats ---------------------------------
$sources = @()
if (@($data.Report.PSObject.Properties.Name) -contains 'Sources') { $sources = @($data.Report.Sources) }
$missingSources = @()
if (@($data.Report.PSObject.Properties.Name) -contains 'MissingSources') { $missingSources = @($data.Report.MissingSources) }
$verdictDigest = ''
if (@($data.Report.PSObject.Properties.Name) -contains 'VerdictDigest') { $verdictDigest = "$($data.Report.VerdictDigest)" }
if (-not $verdictDigest) {
    Write-Warn 'report-data.json carries no VerdictDigest: rebuild it with Build-ANSSIData.ps1 to get a language-independent findings fingerprint.'
}

# --- Chiffres, calcules une seule fois ------------------------------------
$allItems = Get-FindingItems -ModuleDetails $data.ModuleDetails -Measures $measures -Language $Language
$ranked   = Get-RankedFindings -Items $allItems
Set-SharedActions -Ranked $ranked
$verdict  = Get-PostureVerdict -Ranked $ranked
Write-OK "Verdict: $($verdict.Level)"
$evolution = $null
try {
    if (-not $FleetStore) { $FleetStore = Join-Path (Split-Path -Parent $DataFile) 'Fleet' }
    $evolution = Get-Evolution -Data $sourceData -Store $FleetStore -ConfigDir (Join-Path $ProjectRoot 'CONFIG')
    if ($null -eq $evolution) { Write-Step "No scan history at $FleetStore : no comparison with a previous diagnostic." }
    elseif (-not $evolution.HasPrior) { Write-OK 'Evolution: first diagnostic of this machine in the history.' }
    else { Write-OK "Evolution: compared with the diagnostic of $($evolution.PreviousHuman)" }
} catch {
    Write-Warn "Scan history unreadable ($($_.Exception.Message)): the evolution block is omitted."
    $evolution = $null
}
$counts     = Get-StateCounts $data.ModuleDetails
$evaluable  = [int]$data.Summary.CountCV + [int]$data.Summary.CountPV
$blindCount = @($ranked | Where-Object { $_.FindingClass -eq 'blind' }).Count
$effortMins = 0
$effortKnown = $true
$followUps = Get-FollowUps -Items $allItems
foreach ($f in (@($ranked) + @($followUps))) {
    if (-not $f.Measure) { continue }
    $m = Get-EffortMinutesOf $f
    if ($m -lt 0) { $effortKnown = $false } else { $effortMins += $m }
}
$effortTotal = '-'
if ($effortKnown) { $effortTotal = Format-EffortTotal -Minutes $effortMins -Language $Language }

# --- Blocs, puis pagination mesuree ---------------------------------------
Write-Step 'Measuring sections...'
$summaryBlocks = Get-SummaryBlocks   -Counts $counts -Ranked $ranked `
                                     -Evaluable $evaluable -BlindCount $blindCount -EffortTotal $effortTotal `
                                     -Sources $sources -Language $Language -Verdict $verdict -Evolution $evolution
$planBlocks    = Get-ActionPlanBlocks -Ranked $ranked -FollowUps $followUps -Language $Language
$specBlocks    = Get-SpectrumBlocks  -ModuleDetails $data.ModuleDetails -Counts $counts -Language $Language

# The commands also travel as plain text, next to the report. The version to
# share has neither file: corrections are made with the one that has the names.
$commandText = (Get-CommandFileText -Ranked $ranked -ReportId $data.Report.Id -Verify (Get-VerifyCommand) -Language $Language).Replace('{{REPORT_ID}}', $data.Report.Id)
if ($Anonymize) { $commandText = '' }
$commandFile = "$($data.Report.Id)-$(TX 'commandFile.suffix').txt"
$findLead = TX 'findings.lead' @{ findingCount = @($ranked).Count; evaluable = $evaluable }
$guideName = "$($data.Report.Id)-$(TX 'guide.suffix')"
if ($commandText) {
    # Without a command that changes something there is no guide to name.
    $hasGuide = @($ranked | Where-Object { $_.Measure -and (Get-CardScene $_) -and (Get-MeasureText $_.Measure 'cmd') }).Count -gt 0
    if ($hasGuide) { $findLead += ' ' + (TX 'findings.commandFile' @{ file = $commandFile; guide = "$guideName.pdf" }) }
    else { $findLead += ' ' + (TX 'findings.commandFileOnly' @{ file = $commandFile }) }
}

$findBlocks = @()
$findBlocks += New-IntroBlock -Section 'findings' -Eyebrow (TX 'rh.findings') -Title (TX 'findings.title') `
                              -Lead $findLead
$i = 1
foreach ($f in $ranked) { $findBlocks += New-CardBlock -F $f -Index $i; $i++ }

$modBlocks  = Get-ModuleBlocks     -Items $allItems -Language $Language
$oosBlocks  = Get-OutOfScopeBlocks -ModuleDetails $data.ModuleDetails -HpCount ([int]$data.Summary.CountHP) -Language $Language
$provBlocks = Get-ProvenanceBlocks -Sources $sources -VerdictDigest $verdictDigest -Language $Language -Missing $missingSources

# NIS2 / ISO 27001 : omis, et dit, si la table ne se lit pas. Le rapport ANSSI
# ne doit jamais tomber parce qu'une section additionnelle est cassee.
$fwBlocks = @()
$fwActive = @($Frameworks | Where-Object { $_ -and $_ -ne 'none' })
if ($fwActive.Count -gt 0) {
    try {
        Import-Module (Join-Path $ScriptRoot 'Kivigi-CrossReference.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $fwSet      = Import-FrameworkSet -ConfigDir (Join-Path $ProjectRoot 'CONFIG')
        $fwVerdicts = Get-RuleVerdicts -ReportData $data
        $fwBlocks   = Get-FrameworkBlocks -Set $fwSet -Verdicts $fwVerdicts -Active $fwActive
        Write-OK ("Frameworks: " + ($fwActive -join ', '))
    } catch {
        Write-Warn "Framework mapping unavailable ($($_.Exception.Message)): the NIS2 / ISO 27001 section is omitted."
        $fwBlocks = @()
    }
}

$summaryPages = Split-IntoPages -Items $summaryBlocks -Budget $script:UsablePageMm
$planPages    = Split-IntoPages -Items $planBlocks    -Budget $script:UsablePageMm
# Le spectre est la seule section dont la taille ne depend pas du poste :
# 10 modules, 42 carres, toujours. Il recoit la hauteur utile pleine pour que
# "d'un seul regard" reste litteralement vrai -- un regard sur deux feuilles
# n'en est pas un.
$specPages    = Split-IntoPages -Items $specBlocks    -Budget $script:UsablePageMm
$findPages    = Split-IntoPages -Items $findBlocks    -Budget $script:UsablePageMm
# One finding alone on the last page reads as a leftover: the page before gives
# it company when it can spare one.
$fl = @($findPages).Count
if ($fl -ge 2 -and @($findPages[$fl - 1]).Count -eq 1 -and @($findPages[$fl - 2]).Count -ge 3 -and $null -eq @($findPages[$fl - 2])[-1].Again) {
    $keep = @($findPages[$fl - 2])
    $findPages[$fl - 1] = @($keep[-1]) + @($findPages[$fl - 1])
    $findPages[$fl - 2] = @($keep[0..($keep.Count - 2)])
}
$modPages     = Split-IntoPages -Items $modBlocks     -Budget $script:UsablePageMm
$oosPages     = Split-IntoPages -Items $oosBlocks     -Budget $script:UsablePageMm
$provPages    = Split-IntoPages -Items $provBlocks    -Budget $script:UsablePageMm
$fwPages      = @()
if (@($fwBlocks).Count -gt 0) { $fwPages = Split-IntoPages -Items $fwBlocks -Budget $script:UsablePageMm }

# Le sommaire tient sur une feuille par construction (une ligne par section) ;
# il est neanmoins empaquete comme les autres, pour que personne n'ait a le
# supposer.
# Une ligne par section : le sommaire tient sur une feuille. Le controle plus
# bas verifie cette affirmation au lieu de la supposer.
$tocCount = 1

$nSummary = @($summaryPages).Count
$nPlan    = @($planPages).Count
$nSpec    = @($specPages).Count
$nFind    = @($findPages).Count
$nMod     = @($modPages).Count
$nOos     = @($oosPages).Count
$nProv    = @($provPages).Count
$nFw      = @($fwPages).Count

$tocPage        = 2
$summaryPage    = $tocPage + $tocCount
$planPage       = $summaryPage + $nSummary
$spectrumPage   = $planPage + $nPlan
$findingsPage   = $spectrumPage + $nSpec
$modulePage     = $findingsPage + $nFind
$outOfScopePage = $modulePage + $nMod
$frameworksPage = $outOfScopePage + $nOos
$provenancePage = $frameworksPage + $nFw
$conclusionBlocks = Get-ConclusionBlocks -Counts $counts -BlindCount $blindCount -Language $Language
$conclusionPages  = Split-IntoPages -Items $conclusionBlocks -Budget $script:UsablePageMm
$nConc = @($conclusionPages).Count
$conclusionPage = $provenancePage + $nProv
# L'attestation cite le nombre total de pages, qui depend de sa propre etendue.
# Elle est donc mesuree une premiere fois pour connaitre ce nombre, puis
# reconstruite avec lui. Une seule iteration suffit : seuls des chiffres
# changent, jamais la structure -- et le controle plus bas le verifie.
$attProbe  = Get-AttestationBlocks -VerdictDigest $verdictDigest -ModuleDetails $data.ModuleDetails -Counts $counts -PageTotal 0 -ProvenancePage $provenancePage `
                                   -Hostname "$($data.Machine.Hostname)" -DateHuman "$(Format-ReportDate $data.Report.GeneratedAtHuman)" `
                                   -Technician "$($data.Report.Technician)" -Contact "$($data.Report.CustomerContact)" -Language $Language
$nAtt      = @(Split-IntoPages -Items $attProbe -Budget $script:UsablePageMm).Count
$attestationPage = $conclusionPage + $nConc
$pageTotal       = $attestationPage + $nAtt - 1
$attBlocks = Get-AttestationBlocks -VerdictDigest $verdictDigest -ModuleDetails $data.ModuleDetails -Counts $counts -PageTotal $pageTotal -ProvenancePage $provenancePage `
                                   -Hostname "$($data.Machine.Hostname)" -DateHuman "$(Format-ReportDate $data.Report.GeneratedAtHuman)" `
                                   -Technician "$($data.Report.Technician)" -Contact "$($data.Report.CustomerContact)" -Language $Language
# Comme le spectre, l'attestation a une taille qui ne depend pas du poste :
# prose fixe, nombre de champs fixe. Elle recoit la hauteur utile pleine pour
# rester une feuille unique, et le controle ci-dessous avertit si elle cesse
# de l'etre.
$attPages  = Split-IntoPages -Items $attBlocks -Budget $script:UsablePageMm
if (@($attPages).Count -ne $nAtt) {
    Write-Warn ("Attestation span changed after numbering ({0} -> {1}); folios would drift." -f $nAtt, @($attPages).Count)
}
# Une page de signatures repartie sur deux feuilles n'atteste plus rien de sur :
# il suffit d'en retirer une. La declaration d'etendue le dit, ce controle le
# verifie.
if (@($attPages).Count -gt 1) {
    Write-Warn ("The signature sheet spans {0} pages. A signature page split across sheets weakens the extent statement -- shorten the attestation copy." -f @($attPages).Count)
}

Write-Step "Pages   : $pageTotal"
Write-OK   ("Mesure : sommaire {0} | synthese {1} | plan {2} | spectre {3} | constats {4} | modules {5} | hors perimetre {6} | referentiels {8} | provenance {7} | conclusion 1 | attestation 1" -f `
            $tocCount, $nSummary, $nPlan, $nSpec, $nFind, $nMod, $nOos, $nProv, $nFw)

$tocSections = @(
    [PSCustomObject]@{ Key = 'summary';      Anchor = 'summary';     Page = $summaryPage }
    [PSCustomObject]@{ Key = 'actionPlan';   Anchor = 'plan';        Page = $planPage }
    [PSCustomObject]@{ Key = 'spectrum';     Anchor = 'spectrum';    Page = $spectrumPage }
    [PSCustomObject]@{ Key = 'findings';     Anchor = 'findings';    Page = $findingsPage }
    [PSCustomObject]@{ Key = 'moduleDetail'; Anchor = 'modules';     Page = $modulePage }
    [PSCustomObject]@{ Key = 'outOfScope';   Anchor = 'outofscope';  Page = $outOfScopePage }
    [PSCustomObject]@{ Key = 'frameworks';   Anchor = 'frameworks';  Page = $frameworksPage }
    [PSCustomObject]@{ Key = 'provenance';   Anchor = 'provenance';  Page = $provenancePage }
    [PSCustomObject]@{ Key = 'conclusion';   Anchor = 'conclusion';  Page = $conclusionPage }
    [PSCustomObject]@{ Key = 'attestation';  Anchor = 'attestation'; Page = $attestationPage }
)
$tocSections = @($tocSections | Where-Object { $_.Key -ne 'frameworks' -or $nFw -gt 0 })
$tocBlocks = Get-TocBlocks -Sections $tocSections
$tocPages = Split-IntoPages -Items $tocBlocks -Budget $script:UsablePageMm
if (@($tocPages).Count -ne $tocCount) {
    Write-Warn ("Contents page span changed after numbering ({0} -> {1}); folios would drift. Reduce the section list." -f $tocCount, @($tocPages).Count)
}

Write-Step 'Emitting sections...'
$tocBlock        = Out-Section -RhKey 'toc'        -Anchor 'toc'        -Pages $tocPages     -PageStart $tocPage        -Total $pageTotal
$summaryBlock    = Out-Section -RhKey 'summary'    -Anchor 'summary'    -Pages $summaryPages -PageStart $summaryPage    -Total $pageTotal
$planBlock       = Out-Section -RhKey 'plan'       -Anchor 'plan'       -Pages $planPages    -PageStart $planPage       -Total $pageTotal
$spectrumBlock   = Out-Section -RhKey 'spectrum'   -Anchor 'spectrum'   -Pages $specPages    -PageStart $spectrumPage   -Total $pageTotal
$findingsBlock   = Out-Section -RhKey 'findings'   -Anchor 'findings'   -Pages $findPages    -PageStart $findingsPage   -Total $pageTotal
$moduleBlock     = Out-Section -RhKey 'module'     -Anchor 'modules'    -Pages $modPages     -PageStart $modulePage     -Total $pageTotal -UseTags $true
$outOfScopeBlock = Out-Section -RhKey 'outOfScope' -Anchor 'outofscope' -Pages $oosPages     -PageStart $outOfScopePage -Total $pageTotal
$frameworksBlock = ''
if ($nFw -gt 0) { $frameworksBlock = Out-Section -RhKey 'frameworks' -Anchor 'frameworks' -Pages $fwPages -PageStart $frameworksPage -Total $pageTotal }
$provenanceBlock = Out-Section -RhKey 'provenance' -Anchor 'provenance' -Pages $provPages    -PageStart $provenancePage -Total $pageTotal
$conclusionBlock = Out-Section -RhKey 'conclusion' -Anchor 'conclusion' -Pages $conclusionPages -PageStart $conclusionPage  -Total $pageTotal
$attestationBlock= Out-Section -RhKey 'attestation' -Anchor 'attestation' -Pages $attPages     -PageStart $attestationPage -Total $pageTotal

$fontDir   = Join-Path $ProjectRoot 'ASSETS\fonts'
$fontFaces = Get-FontFaceCss -FontDir $fontDir

# Les signets sont la meme liste que le sommaire. Deux listes finiraient par se
# contredire, et c'est le sommaire qui a raison puisque les folios en decoulent.
$pdfBookmarks = @($tocSections | ForEach-Object {
    [PSCustomObject]@{ Title = (TX ('toc.sections.' + $_.Key)); Page = [int]$_.Page }
})
$pdfInfo = @{
    Title    = "$($data.Report.Id) - " + (TX 'brand.docLine')
    Author   = "$($data.Report.Technician)"
    Subject  = TX 'cover.subtitle'
    Keywords = ((@('ANSSI', (TX 'brand.docLine'), "$($data.Machine.Hostname)", $script:Classification) |
                 Where-Object { $_ }) -join ', ')
    Creator  = ($brand.ProductName + ' ' + $script:ProductVersion).Trim()
    Producer = (($brand.ProductName + ' ' + $script:ProductVersion).Trim() + ' - ' + (TX 'attestation.toolMode'))
}



Write-Step 'Performing token replacement...'
$html = $template

# === Phase 6.1-R4b: resolve locale tokens IN MEMORY, before hashing =====
# The bundle text must be present in $html before the SHA-256 is computed,
# or the embedded signature covers content that never reaches disk. This
# ordering also lets bundle placeholders such as {cvCount} flow through the
# normal replacement pass below, so no separate substitution pass is needed.
try {
    . (Join-Path $PSScriptRoot 'Resolve-LocaleTokens.ps1')
    $localeBundleDir = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'CONFIG\lang'
    # Plain texts go through TX first, for the French typography; the resolver
    # then handles what is left (the rich-text title).
    foreach ($mm in @([regex]::Matches($html, '\{\{t:report\.anssi\.([\w.]+)\}\}'))) {
        $path = $mm.Groups[1].Value
        $node = $script:Bundle
        foreach ($seg in $path.Split('.')) { if ($null -ne $node) { $node = $node.$seg } }
        if ($node -is [string]) { $html = $html.Replace($mm.Value, (ConvertTo-HtmlSafe (TX $path))) }
    }
    $html = Resolve-LocaleTokensInString -Content $html -BundleDir $localeBundleDir -Lang $Language
    Write-OK "Locale tokens resolved ($Language)"
} catch {
    Write-Warn "Locale token resolution failed: $($_.Exception.Message)"
}
$hashPlaceholder = '0' * 64
$tones = Get-BrandTones $brand.SealColor
$coverTone = 'lt'
if ($tones.Dark) { $coverTone = 'dk' }
$replacements = @{
    '{{LANG}}'              = $Language
    '{{FONT_FACES}}'        = $fontFaces
    '{{BRAND_NAME}}'        = $script:BrandNameHtml
    '{{BRAND_MARK_LARGE}}'  = (Get-BrandMark -Brand $brand -Size 57 -Inverse $true)
    '{{BRAND_SEAL}}'        = $brand.SealColor
    '{{BRAND_ON}}'          = $tones.On
    '{{BRAND_HI}}'          = $tones.Hi
    '{{BRAND_MID}}'         = $tones.Mid
    '{{BRAND_DEEP}}'        = $tones.Deep
    '{{BRAND_ACCENT}}'      = $tones.Accent
    '{{BRAND_LINK}}'        = $tones.Link
    '{{COVER_TONE}}'        = $coverTone
    '{{COVER_RING}}'        = (Get-RingHtml -Counts $counts)
    '{{COVER_META}}'        = $coverMeta
    '{product}'             = (ConvertTo-HtmlSafe $brand.ProductName)
    '{{CLASSIFICATION}}'    = (ConvertTo-HtmlSafe $script:Classification)
    '{{CLASSIFICATION_NOTE}}' = (ConvertTo-HtmlSafe $classNote)
    '{{REPORT_ID}}'         = (ConvertTo-HtmlSafe $data.Report.Id)
    '{{REPORT_DATE_HUMAN}}' = (ConvertTo-HtmlSafe (Format-ReportDate $data.Report.GeneratedAtHuman))
    '{{TECHNICIAN}}'        = (ConvertTo-HtmlSafe $data.Report.Technician)
    '{{CUSTOMER_CONTACT}}'  = (ConvertTo-HtmlSafe $data.Report.CustomerContact)
    '{{HOSTNAME}}'          = (ConvertTo-HtmlSafe $data.Machine.Hostname)
    '{{MAKE_MODEL}}'        = (ConvertTo-HtmlSafe (Get-MachineFieldText $data.Machine.MakeModel))
    '{{SERIAL}}'            = (ConvertTo-HtmlSafe (Get-MachineFieldText $data.Machine.Serial))
    '{{OS}}'                = (ConvertTo-HtmlSafe (Get-MachineFieldText $data.Machine.Os))
    '{{DIRECTORY}}'         = (ConvertTo-HtmlSafe (Get-DirectoryText "$($data.Machine.Directory)"))
    '{{VERDICT_TITLE}}'     = (ConvertTo-HtmlSafe $verdict.Title)
    '{{COVER_FIGURES}}'     = (Get-FiguresHtml -Counts $counts)
    '{{FAVICON}}'           = ('data:image/svg+xml,' + [uri]::EscapeDataString((Get-BrandMark -Brand $brand -Size 32).Replace('<svg ', '<svg xmlns="http://www.w3.org/2000/svg" ')))
    '{{COUNT_CV}}'          = [string]$data.Summary.CountCV
    '{{COUNT_PV}}'          = [string]$data.Summary.CountPV
    '{{COUNT_HP}}'          = [string]$data.Summary.CountHP
    '{{PAGE_TOTAL}}'        = [string]$pageTotal
    '{{VERDICT_DIGEST}}'    = (ConvertTo-HtmlSafe $verdictDigest)
    '{{TOC_PAGE}}'          = $tocBlock
    '{{SUMMARY_PAGE}}'      = $summaryBlock
    '{{ACTION_PLAN_PAGE}}'  = $planBlock
    '{{SPECTRUM_PAGE}}'     = $spectrumBlock
    '{{TOP_FINDINGS}}'      = $findingsBlock
    '{{MODULE_DETAILS}}'    = $moduleBlock
    '{{OUT_OF_SCOPE_PAGE}}' = $outOfScopeBlock
    '{{FRAMEWORKS_PAGE}}'   = $frameworksBlock
    '{{PROVENANCE_PAGE}}'   = $provenanceBlock
    '{{PROV_PAGE}}'         = [string]$provenancePage
    '{{OOS_PAGE}}'          = [string]$outOfScopePage
    '{{PLAN_PAGE}}'         = [string]$planPage
    '{{FIND_PAGE}}'         = [string]$findingsPage
    '{{CONCLUSION_SECTION}}'= $conclusionBlock
    '{{ATTESTATION_PAGE}}'  = $attestationBlock
    '{{REPORT_HASH}}'       = $hashPlaceholder
    # Placeholders a accolade simple apportes par le texte du bundle.
    '{cvCount}'             = ('<strong>' + [string]$data.Summary.CountCV + '</strong>')
    '{pvCount}'             = ('<strong>' + [string]$data.Summary.CountPV + '</strong>')
    '{hpCount}'             = ('<strong>' + [string]$data.Summary.CountHP + '</strong>')
    '{blindCount}'          = ('<strong>' + [string]$blindCount + '</strong>')
    '{evaluable}'           = ('<strong>' + [string]$evaluable + '</strong>')
    '{effortTotal}'         = (ConvertTo-HtmlSafe $effortTotal)
    '{findingCount}'        = [string](@($ranked).Count)
    '{reportId}'            = (ConvertTo-HtmlSafe $data.Report.Id)
    '{dateHuman}'           = (ConvertTo-HtmlSafe (Format-ReportDate $data.Report.GeneratedAtHuman))
    '{pages}'               = [string]$pageTotal
    '{page}'                = [string]$provenancePage
    '{hostname}'            = (ConvertTo-HtmlSafe $data.Machine.Hostname)
}
$secNo = 1
foreach ($s in $tocSections) { $replacements['{{SEC_' + $s.Key + '}}'] = [string]$secNo; $secNo++ }
foreach ($key in $replacements.Keys) { $html = $html.Replace($key, $replacements[$key]) }
# second pass: blocks may contain nested tokens (e.g. {{REPORT_ID}} in module footers)
foreach ($key in $replacements.Keys) {
    if ($key -in @('{{TOC_PAGE}}','{{SUMMARY_PAGE}}','{{ACTION_PLAN_PAGE}}','{{SPECTRUM_PAGE}}','{{TOP_FINDINGS}}','{{MODULE_DETAILS}}','{{OUT_OF_SCOPE_PAGE}}','{{FRAMEWORKS_PAGE}}','{{PROVENANCE_PAGE}}','{{CONCLUSION_SECTION}}','{{ATTESTATION_PAGE}}','{{FONT_FACES}}')) { continue }
    $html = $html.Replace($key, $replacements[$key])
}

# The collector writes its dates once, with a French suffix, for both languages
# and into the history: say it in the language of this report.
$html = $html.Replace('(heure locale)', (ConvertTo-HtmlSafe (TX 'machineFields.dateSuffix')))

# Content-Security-Policy: the report loads nothing from anywhere and runs only
# its own inline script (print, save signed copy), allowed by its SHA-256. A
# script or a remote resource slipped into probe text cannot run or call out,
# even if escaping were ever missed. Computed here, after every replacement,
# because the script carries the report id.
$html = Set-ContentPolicy $html

# real SHA-256 over the fully-rendered content
$sha   = [System.Security.Cryptography.SHA256]::Create()
# Hash the exact byte sequence that will be written: UTF-8 WITH BOM, matching
# the write below. Hashing BOM-less bytes while writing BOM-prefixed bytes
# would leave the signature unverifiable against the delivered file.
$utf8BomEnc = New-Object System.Text.UTF8Encoding($true)
$bytes = $utf8BomEnc.GetPreamble() + [System.Text.Encoding]::UTF8.GetBytes($html)
$hash  = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-','').ToLower()
$html  = $html.Replace($hashPlaceholder, $hash)
Write-OK "Token replacement complete - hash $($hash.Substring(0,16))..."

# Nothing is written while an original name is on a page, in the PDF properties
# or in a file name.
if ($Anonymize) {
    $left = @(Find-IdentifierLeak -Text ($html + "`n" + (@($pdfInfo.Values) -join "`n") + "`n" + $data.Report.Id) -Names $privateNames)
    if ($left.Count -gt 0) { throw "The anonymised report was not written: $($left.Count) original name(s) still on its pages ($($left -join ', '))." }
    Write-OK "No original name on the pages ($($privateNames.Count) searched)"
}

$reportId    = $data.Report.Id
$htmlOutPath = Join-Path $OutputDir "$reportId.html"
$pdfOutPath  = Join-Path $OutputDir "$reportId.pdf"

Write-Step "Writing HTML: $htmlOutPath"
# Single write, explicit UTF-8 with BOM -- the exact bytes hashed above.
# Nothing may modify this file afterwards or the signature is invalidated.
# [System.IO.File] static methods ignore the PowerShell location and resolve
# relative paths against the process working directory, so -OutputDir '.\REPORTS'
# would land in the wrong place. Convert to a full filesystem path first.
$htmlOutFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($htmlOutPath)
[System.IO.File]::WriteAllText($htmlOutFull, $html, $utf8BomEnc)
Write-OK "HTML written ($((Get-Item $htmlOutPath).Length) bytes)"
if (-not $NoFileProtection) { Protect-ReportFile -Path $htmlOutFull }

# The command guide: the same commands, one card each, as a document of its own.
$guide = $null
if ($commandText) {
    try {
        $guide = Get-GuideHtml -Ranked $ranked -Template $guideTemplate -ReportTemplate $template -Tokens $replacements `
                               -ReportId $data.Report.Id -Hostname "$($data.Machine.Hostname)" -Os (Get-MachineFieldText $data.Machine.Os) `
                               -Verify (Get-VerifyCommand) -Language $Language
    } catch { Write-Warn "The command guide could not be written ($($_.Exception.Message)). The report and the text file carry the same commands." }
}
$guideHtmlPath = Join-Path (Split-Path -Parent $htmlOutFull) "$guideName.html"
if ($guide) {
    [System.IO.File]::WriteAllText($guideHtmlPath, (Set-ContentPolicy $guide.Html), $utf8BomEnc)
    Write-OK "Command guide written: $guideName.html ($($guide.Pages) pages)"
    if (-not $NoFileProtection) { Protect-ReportFile -Path $guideHtmlPath }
}

if ($commandText) {
    $commandOutFull = Join-Path (Split-Path -Parent $htmlOutFull) $commandFile
    [System.IO.File]::WriteAllText($commandOutFull, $commandText, $utf8BomEnc)
    Write-OK "Commands written: $commandFile"
    if (-not $NoFileProtection) { Protect-ReportFile -Path $commandOutFull }
}

    # Locale token resolution moved into the in-memory pipeline above
    # (Phase 6.1-R4b) so the integrity hash covers the delivered content.

if ($NoPdf) {
    Write-Host ''
    Write-OK 'HTML-only mode. Skipping PDF conversion.'
    Write-Host "  Output: $htmlOutPath" -ForegroundColor White
    if (-not $NoOpen) { Write-Step 'Opening HTML...'; Start-Process -FilePath $htmlOutPath }
    return
}

Write-Host ''
Write-Step "Converting HTML to PDF (engine: $PdfEngine)..."
$made = ConvertTo-ReportPdf -HtmlPath $htmlOutPath -PdfPath $pdfOutPath -Engine $PdfEngine
$pdfSuccess = $made.Ok
$engineUsed = $made.Engine
$pdfOutPath = $made.Path

if (-not $pdfSuccess) {
    Write-Warn 'PDF generation failed with all available engines.'
    Write-Host "  The rendered HTML is still available at: $htmlOutPath" -ForegroundColor White
    if (-not $NoOpen) { Write-Step 'Opening HTML instead...'; Start-Process -FilePath $htmlOutPath }
    return
}

# Le PDF sort de Chrome anonyme et sans signets : on lui donne son identite et
# sa navigation avant d'annoncer qu'il est pret.
[void](Add-PdfMetadataAndOutline -PdfPath $pdfOutPath -Info $pdfInfo -Bookmarks $pdfBookmarks)

if (-not $NoFileProtection) { Protect-ReportFile -Path $pdfOutPath }

if ($guide) {
    $guidePdf = ConvertTo-ReportPdf -HtmlPath $guideHtmlPath -PdfPath (Join-Path (Split-Path -Parent $htmlOutFull) "$guideName.pdf") -Engine $PdfEngine
    if ($guidePdf.Ok) {
        $guideInfo = $pdfInfo.Clone()
        $guideInfo.Title = "$($data.Report.Id) - " + (TX 'guide.docLine')
        $guideInfo.Subject = TX 'guide.subtitle'
        [void](Add-PdfMetadataAndOutline -PdfPath $guidePdf.Path -Info $guideInfo -Bookmarks $guide.Bookmarks)
        if (-not $NoFileProtection) { Protect-ReportFile -Path $guidePdf.Path }
        Write-OK "Command guide PDF: $(Split-Path -Leaf $guidePdf.Path)"
    } else { Write-Warn 'The command guide has no PDF; its HTML is complete.' }
}
$pdfSize = [math]::Round((Get-Item $pdfOutPath).Length / 1KB, 1)
Write-OK "PDF generated via $engineUsed ($pdfSize KB)"
Write-Host ''
Write-Host '  +----------------------------------------------------------------+' -ForegroundColor Green
Write-Host '  |  PDF READY                                                     |' -ForegroundColor Green
Write-Host '  +----------------------------------------------------------------+' -ForegroundColor Green
Write-Host "     HTML : $htmlOutPath" -ForegroundColor White
Write-Host "     PDF  : $pdfOutPath" -ForegroundColor White
Write-Host "     Hash : $hash" -ForegroundColor DarkGray
Write-Host ''
Write-Host "  Start-Process `"$pdfOutPath`"" -ForegroundColor Yellow
Write-Host ''

if (-not $NoOpen) {
    Write-Step 'Opening PDF...'
    Start-Process -FilePath $pdfOutPath
}
