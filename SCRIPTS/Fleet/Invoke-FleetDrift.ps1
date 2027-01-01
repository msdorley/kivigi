#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi -- fleet drift dashboard (Phase 8.2b, design 6.3).
.DESCRIPTION
    Reads the fleet scan history (REPORTS\Fleet, filled by every ANSSI
    diagnostic), compares each machine's scans over a window, and writes one
    self-contained HTML dashboard and its JSON model:

        REPORTS\Fleet\dashboards\<yyyy-MM-ddTHH-mm-ssZ>\
            fleet-drift.html
            fleet-drift.pdf            the same page, printed; see -NoPdf
            fleet-drift.json
            anonymization-map.json     only with -Anonymize; keep it private

    Scans from other sticks are brought in with -Import. A machine's status
    (active, paused, decommissioned) is set with -Machine and -SetStatus.
.PARAMETER Client
    Customer: reads REPORTS\Fleet-<Client>, where the ANSSI report files that
    customer's scans, and prints the name on the page.
.PARAMETER AskClient
    When several histories hold machines, list them and ask which one. Used
    by the launcher.
.PARAMETER Store
    Fleet history folder. Default <root>\REPORTS\Fleet, or the one of
    -Client.
.PARAMETER Import
    report-data.json files, or folders searched for them, to file into the
    store before building. Files that are not report data are skipped.
.PARAMETER Days
    Window length in days, ending at -AsOf. Default 90.
.PARAMETER AsOf
    End of the window. Default now. Used to rebuild a past dashboard. A date
    without a time covers that whole day, on the clock of this PC.
.PARAMETER SilentDays
    A machine with no scan for longer than this is silent. Default 30.
.PARAMETER Anonymize
    Label machines Machine-A, Machine-B, ... and leave hostnames and ids out
    of the HTML and the JSON, for sharing outside the IT team.
.PARAMETER Machine
    With -SetStatus: hostname, id or id prefix (8+ characters).
.PARAMETER SetStatus
    active, paused or decommissioned. Sets the status and builds nothing.
.PARAMETER OutputDir
    Where to write. Default a new timestamped folder under <Store>\dashboards.
.PARAMETER Language
    'en' or 'fr'. Empty inherits the launcher's language, or detects it.
.PARAMETER Narrate
    Also ask the AI client (Narration tier) for a 200-400 word narrative.
    Off by default: the dashboard's own summary needs no network and costs
    nothing. Only aggregate figures are sent, never a machine name or id;
    a privacy check refuses the prompt otherwise.
.PARAMETER AIBudgetUSD
    Ceiling for that one call. Default 1.00.
.PARAMETER SummaryFile
    A text file with the narrative as the operator wants it (for example
    the AI text, edited). It is shown on the page; with -Narrate the AI's
    original is kept beside it as ai-summary-original.txt.
.PARAMETER NoPdf
    Write the HTML and the JSON only.
.PARAMETER OpenReport
    Open the dashboard when it is written.
.PARAMETER Live
    Keep one page current while this window stays open: it is drawn again each
    time a scan is filed in the history, and shows what that scan changed. The
    workstations themselves are not watched. Writes <Store>\dashboards\live, no
    PDF and no JSON. Not with -Anonymize, -Narrate or -SummaryFile.
.PARAMETER AskLive
    Ask whether to follow the fleet live. Used by the launcher.
.PARAMETER LiveSeconds
    Stop the live view by itself after this long. Default 0: until Q is pressed.
.EXAMPLE
    .\Invoke-FleetDrift.ps1
    .\Invoke-FleetDrift.ps1 -Client 'Cabinet Exemple' -OpenReport
    .\Invoke-FleetDrift.ps1 -Import E:\collected -Days 180 -OpenReport
    .\Invoke-FleetDrift.ps1 -Client 'Cabinet Exemple' -Live -OpenReport
    .\Invoke-FleetDrift.ps1 -Anonymize -Language fr
    .\Invoke-FleetDrift.ps1 -Machine WS-0142 -SetStatus decommissioned
#>
[CmdletBinding()]
param(
    [string]$Store = '',
    [string]$Client = '',
    [switch]$AskClient,
    [string[]]$Import = @(),
    [ValidateRange(1, 3660)][int]$Days = 90,
    [datetime]$AsOf,
    [ValidateRange(1, 3660)][int]$SilentDays = 30,
    [switch]$Anonymize,
    [string]$Machine = '',
    [ValidateSet('', 'active', 'paused', 'decommissioned')][string]$SetStatus = '',
    [string]$OutputDir = '',
    [ValidateSet('', 'en', 'fr')][string]$Language = '',
    [switch]$Narrate,
    [ValidateRange(0.01, 25)][double]$AIBudgetUSD = 1.00,
    [string]$SummaryFile = '',
    [switch]$NoPdf,
    [switch]$OpenReport,
    [switch]$PassThru,
    [switch]$Live,
    [switch]$AskLive,
    [ValidateRange(0, 86400)][int]$LiveSeconds = 0
)

$ErrorActionPreference = 'Stop'

# ==============================================================
# PATHS -- SCRIPTS\Fleet -> SCRIPTS -> root
# ==============================================================
$scriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$scriptsDir = Split-Path -Parent $scriptDir
$usbRoot    = Split-Path -Parent $scriptsDir
$configDir  = Join-Path $usbRoot 'CONFIG'
$reportsDir = Join-Path $usbRoot 'REPORTS'

# ==============================================================
# CONSOLE LANGUAGE
# ==============================================================
# Launched from the menu, the launcher has already chosen the language: it is
# kept unless -Language overrides it. The module itself is always read again. A
# PowerShell window outlives an update, and one opened before it still held the
# old module and its old texts: French, English and bare {names} on one page.
$script:FdLocaleReady = $false
try {
    $keep = $Language
    if ($keep -eq '' -and (Get-Module -Name 'Kivigi-Locale')) { try { $keep = "$(Get-CurrentLocale)" } catch { $keep = '' } }
    $localeModPath = Join-Path (Join-Path $scriptsDir 'Core') 'Kivigi-Locale.psm1'
    if (Test-Path -LiteralPath $localeModPath) {
        Import-Module $localeModPath -Force -DisableNameChecking -ErrorAction Stop
        $null = Initialize-Locale -Language $keep -ConfigDir $configDir
        $script:FdLocaleReady = $true
    }
} catch {
    Write-Host "  [WARN] Locale module unavailable, using English: $_" -ForegroundColor Yellow
}
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function L {
    # Bundle lookup with an English default; {name} tokens substituted
    # literally (a '$' in a path is not a regex group here).
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = $Default
    if ((Test-Path variable:script:FdLocaleReady) -and $script:FdLocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}

function Use-EnglishOnly {
    # One language or the other, never both on a page.
    param([string[]]$Keys)
    $script:FdLocaleReady = $false
    $script:reportLanguage = 'en'
    Set-FleetDashboardLookup -Lookup $null
    Write-Host ('  [WARN] ' + (L 'fleetDrift.textsIncomplete' 'The texts in CONFIG\lang do not match this version: the dashboard is in English. Copy the whole Kivigi folder again.')) -ForegroundColor Yellow
    Write-Verbose ('Texts missing or out of date: ' + ($Keys -join ', '))
}

$script:reportLanguage = 'en'
if ($script:FdLocaleReady) {
    try { $cur = "$(Get-CurrentLocale)"; if ($cur -like 'fr*') { $reportLanguage = 'fr' } } catch { }
}

Import-Module (Join-Path $scriptDir 'Kivigi-FleetStore.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $scriptDir 'Kivigi-FleetDrift.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $scriptDir 'Kivigi-FleetDashboard.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $scriptDir 'Kivigi-FleetNarration.psm1') -Force -DisableNameChecking

# The page reads the same bundle as the console. The block is created here,
# so it resolves Get-LocaleString in this script's session.
if ($script:FdLocaleReady) {
    Set-FleetDashboardLookup -Lookup {
        param($k, $d)
        Get-LocaleString -Key $k -Default $d
    }
} else {
    Set-FleetDashboardLookup -Lookup $null
}
if ($script:FdLocaleReady) {
    $gap = @(Get-LocaleGap -Prefix 'fleetDrift.')
    if ($gap.Count -gt 0) { Use-EnglishOnly -Keys $gap }
}

$W = 72
Write-Host ''
Write-Host ('=' * $W) -ForegroundColor Cyan
Write-Host ('  ' + (L 'fleetDrift.banner' 'KIVIGI -- FLEET DASHBOARD')) -ForegroundColor White
Write-Host ('=' * $W) -ForegroundColor Cyan

if ($Live -and ($Anonymize -or $Narrate -or $SummaryFile)) {
    Write-Host ('  [X] ' + (L 'fleetDrift.live.alone' '-Live does not go with -Anonymize, -Narrate or -SummaryFile. Nothing was built.')) -ForegroundColor Red
    exit 2
}

# ==============================================================
# WHICH FLEET -- one history per customer
# ==============================================================
if (-not $Store) {
    $Store = Join-Path $reportsDir (Get-FleetStoreFolderName -Client $Client)
    if (-not $Client) {
        $stores = @(Get-FleetStoreList -ReportsDir $reportsDir)
        $pick = $null
        if ($stores.Count -eq 1) { $pick = $stores[0] }
        elseif ($AskClient -and $stores.Count -gt 1) {
            Write-Host ('  ' + (L 'fleetDrift.ask.title' 'Which fleet?')) -ForegroundColor White
            for ($i = 0; $i -lt $stores.Count; $i++) {
                $name = $stores[$i].Name
                if (-not $name) { $name = L 'fleetDrift.ask.shared' '(no customer named)' }
                Write-Host ('   {0}. {1}  ' -f ($i + 1), $name) -NoNewline
                Write-Host (L 'fleetDrift.ask.detail' '{n} workstation(s), last scan {date}' @{ n = $stores[$i].Machines; date = (Get-PageDay $stores[$i].LastSeen) }) -ForegroundColor DarkGray
            }
            $pick = $stores[0]
            try {
                $answer = "$(Read-Host ('  ' + (L 'fleetDrift.ask.prompt' 'Number (Enter for 1)')))".Trim()
                $k = 0
                if ([int]::TryParse($answer, [ref]$k) -and $k -ge 1 -and $k -le $stores.Count) { $pick = $stores[$k - 1] }
                elseif ($answer) {
                    Write-Host ('  [X] ' + (L 'fleetDrift.ask.invalid' 'No fleet has this number. Nothing was built.')) -ForegroundColor Red
                    exit 2
                }
            } catch { $pick = $stores[0] }
            Write-Host ''
        }
        if ($pick) { $Store = $pick.Path }
    }
}
$Store = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Store)
Write-Host ('  ' + (L 'fleetDrift.store' 'Fleet history : {path}' @{ path = $Store }))

# ==============================================================
# STATUS CHANGE
# ==============================================================
if ($SetStatus) {
    if (-not $Machine) {
        Write-Host ('  [X] ' + (L 'fleetDrift.status.needMachine' '-SetStatus needs -Machine (hostname or id).')) -ForegroundColor Red
        exit 2
    }
    try {
        $m = Set-FleetMachineStatus -Root $Store -Machine $Machine -Status $SetStatus
        Write-Host ('  [OK] ' + (L 'fleetDrift.status.set' '{hostname} is now {status}.' @{ hostname = $m.hostname; status = $SetStatus })) -ForegroundColor Green
        exit 0
    } catch {
        Write-Host ('  [X] ' + (L 'fleetDrift.status.failed' 'Status not changed: {error}' @{ error = $_.Exception.Message })) -ForegroundColor Red
        exit 1
    }
}

# ==============================================================
# IMPORT
# ==============================================================
if ($Import.Count -gt 0) {
    $files = @()
    foreach ($p in $Import) {
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p)
        if (Test-Path -LiteralPath $full -PathType Container) {
            $files += @(Get-ChildItem -LiteralPath $full -Recurse -File -Filter '*.json' | Where-Object { $_.FullName -notlike (Join-Path $Store '*') } | ForEach-Object { $_.FullName })
        } elseif (Test-Path -LiteralPath $full) {
            $files += $full
        } else {
            Write-Host ('  [WARN] ' + (L 'fleetDrift.import.notFound' 'Not found: {path}' @{ path = $full })) -ForegroundColor Yellow
        }
    }
    $added = 0; $known = 0; $skipped = 0
    foreach ($f in $files) {
        try {
            $r = Add-FleetScan -Root $Store -Path $f
            if ($r.Added) { $added++ } else { $known++ }
        } catch {
            $skipped++
            Write-Verbose "Skipped $f : $($_.Exception.Message)"
        }
    }
    Write-Host ('  [OK] ' + (L 'fleetDrift.import.done' 'Import: {added} new scan(s), {known} already filed, {skipped} file(s) skipped (not report data).' @{ added = $added; known = $known; skipped = $skipped })) -ForegroundColor Green
}

if ($AskLive -and -not $Live) {
    Write-Host ('  ' + (L 'fleetDrift.live.ask' 'Follow this fleet live? The page then updates by itself when a scan is filed, while this window stays open.')) -ForegroundColor White
    try { $answer = "$(Read-Host ('  ' + (L 'fleetDrift.live.prompt' 'Live view [y/N]')))".Trim() } catch { $answer = '' }
    if ($answer -match '^(y|yes|o|oui)$') { $Live = $true }
    Write-Host ''
}

# ==============================================================
# LOAD AND AGGREGATE
# ==============================================================
$null = Initialize-FleetStore -Root $Store
$set = Import-FleetFrameworkSet -ConfigDir $configDir
$windowEnd = [datetime]::UtcNow
if ($PSBoundParameters.ContainsKey('AsOf')) {
    # A date alone is the whole day, on this PC's clock.
    $last = $AsOf; if ($AsOf.TimeOfDay.Ticks -eq 0) { $last = $AsOf.AddDays(1).AddSeconds(-1) }
    $windowEnd = $last.ToUniversalTime()
}
$windowStart = $windowEnd.AddDays(-$Days)

function Read-FleetMachineSet {
    # Every machine of the history with its scans, as the aggregation wants them.
    $list = @()
    foreach ($m in @((Get-FleetManifest -Root $Store).machines)) {
        $scans = @()
        foreach ($s in @(Get-FleetScans -Root $Store -MachineId $m.id)) {
            try {
                $scans += [PSCustomObject]@{ ScanUtc = $s.ScanUtc; Snapshot = (Get-ScanSnapshot -ReportData $s.Data -Set $set) }
            } catch {
                Write-Host ('  [WARN] ' + (L 'fleetDrift.scanUnreadable' 'Scan not readable, left out: {path}' @{ path = $s.Path })) -ForegroundColor Yellow
            }
        }
        $list += [PSCustomObject]@{ Id = "$($m.id)"; Label = "$($m.hostname)"; Status = "$($m.status)"; Scans = $scans }
    }
    return $list
}

function New-FleetPage {
    # The model and the page drawn from it. Above 0, -Revision draws the live view.
    param([object[]]$Machines, [datetime]$End, [int]$Revision = 0)
    $agg = New-FleetAggregation -Machines $Machines -WindowStart $End.AddDays(-$Days) -WindowEnd $End -SilentDays $SilentDays
    $generated = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
    for ($try = 1; $try -le 2; $try++) {
        $built = New-FleetDriftModel -Client $Client -Aggregation $agg -Set $set -Anonymize:$Anonymize -GeneratedAtUtc $generated -ProductVersion $productVersion
        $page = ConvertTo-FleetDriftHtml -Model $built.Model -Language $script:reportLanguage -ConfigDir $configDir -LiveRevision $Revision
        # Both bundles can be older than the program. Then the page just drawn is
        # discarded, and drawn again in English only.
        $faults = @(Get-FleetTextFault)
        if ($faults.Count -eq 0 -or $try -eq 2) { break }
        Use-EnglishOnly -Keys $faults
    }
    return [PSCustomObject]@{ Model = $built.Model; Mapping = $built.Mapping; Html = $page }
}

$productVersion = ''
try { $productVersion = 'v' + (Get-Content (Join-Path $configDir 'version.json') -Raw -Encoding UTF8 | ConvertFrom-Json).product } catch { }
$stamp = Get-FleetStoreStamp -Root $Store
$machines = @(Read-FleetMachineSet)
$scanTotal = 0; foreach ($m in $machines) { $scanTotal += @($m.Scans).Count }
Write-Host ('  ' + (L 'fleetDrift.loaded' 'Machines      : {machines} ({scans} scan(s) on file)' @{ machines = $machines.Count; scans = $scanTotal }))
Write-Host ('  ' + (L 'fleetDrift.window' 'Window        : {start} to {end}' @{
    start = $windowStart.ToLocalTime().ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
    end = $windowEnd.ToLocalTime().ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) }))
Write-Host ('-' * $W) -ForegroundColor DarkGray

if (-not $Client) {
    $clients = @(Get-FleetClientNames -Root $Store)
    if ($clients.Count -eq 1) { $Client = $clients[0] }
    elseif ($clients.Count -gt 1) {
        Write-Host ('  [WARN] ' + (L 'fleetDrift.severalClients' 'This history holds scans of {n} customers. Use -Client to keep each one on its own dashboard.' @{ n = $clients.Count })) -ForegroundColor Yellow
    }
}

# ==============================================================
# LIVE VIEW -- one page, drawn again when a scan is filed
# ==============================================================
# Two files in <Store>\dashboards\live: the page, and a small one that says which
# drawing is the last. The page looks at it every few seconds. No server, no
# port: both stay in the folder, and so does everything they say.
if ($Live) {
    $liveDir = Join-Path (Join-Path $Store 'dashboards') 'live'
    if ($OutputDir) { $liveDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir) }
    if (-not (Test-Path -LiteralPath $liveDir)) { New-Item -ItemType Directory -Path $liveDir -Force | Out-Null }
    $livePage = Join-Path $liveDir 'fleet-drift.html'
    $liveState = Join-Path $liveDir 'fleet-live.html'
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    if ((Test-Path -LiteralPath $liveState) -and ([datetime]::UtcNow - (Get-Item -LiteralPath $liveState).LastWriteTimeUtc).TotalSeconds -lt 20 -and [System.IO.File]::ReadAllText($liveState) -match 'data-v="[^"]*\|1"') {
        Write-Host ('  [!] ' + (L 'fleetDrift.live.already' 'Another Kivigi window already follows this fleet: its page is opened, nothing else is started.')) -ForegroundColor Yellow
        if ($OpenReport) { try { Start-Process -FilePath $livePage } catch { } }
        exit 0
    }
    # Numbered by the clock, so that a page left open also notices a restart.
    $revision = { [int]([datetime]::UtcNow - [datetime]::new(2026, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)).TotalSeconds }
    $say = { param([switch]$Off) try { [System.IO.File]::WriteAllText($liveState, (Get-FleetLiveState -Revision $rev -ReadUtc $read -Stopped:$Off), $utf8) } catch { Write-Verbose "State not written: $($_.Exception.Message)" } }
    $rev = & $revision; $read = [datetime]::UtcNow; $day = (Get-Date).Date
    $page = New-FleetPage -Machines $machines -End $windowEnd -Revision $rev
    [System.IO.File]::WriteAllText($livePage, $page.Html, $utf8)
    & $say
    Write-Host ('  [OK] ' + (L 'fleetDrift.live.on' 'Live view: {path}' @{ path = $livePage })) -ForegroundColor Green
    Write-Host ('  ' + (L 'fleetDrift.live.how' 'The page follows this history: it changes when the scan of a workstation is filed. Nothing watches the workstations.'))
    Write-Host ('  ' + (L 'fleetDrift.live.stop' 'Keep this window open. Press Q to stop.')) -ForegroundColor White
    if ($OpenReport) { try { Start-Process -FilePath $livePage } catch { } }
    $started = [datetime]::UtcNow; $seen = $stamp; $told = $started
    try {
        while ($LiveSeconds -eq 0 -or ([datetime]::UtcNow - $started).TotalSeconds -lt $LiveSeconds) {
            Start-Sleep -Milliseconds 1500
            $key = ''; try { while ([Console]::KeyAvailable) { $key = [Console]::ReadKey($true).Key } } catch { $key = '' }
            if ("$key" -eq 'Q') { break }
            try { $now = Get-FleetStoreStamp -Root $Store; $read = [datetime]::UtcNow } catch { continue }
            # Drawn once the files have stopped moving: a scan is two files. Also
            # at midnight, since the age of the scans is part of the page.
            $moved = ($now -ne $stamp) -or ((Get-Date).Date -ne $day)
            if ($moved -and $now -eq $seen) {
                try {
                    $machines = @(Read-FleetMachineSet)
                    $end = $windowEnd; if (-not $PSBoundParameters.ContainsKey('AsOf')) { $end = [datetime]::UtcNow }
                    $next = & $revision
                    $page = New-FleetPage -Machines $machines -End $end -Revision $next
                    [System.IO.File]::WriteAllText($livePage, $page.Html, $utf8)
                    $rev = $next; $stamp = $now; $day = (Get-Date).Date; $told = [datetime]::MinValue
                    Write-Host ('  [OK] ' + (L 'fleetDrift.live.drawn' '{time}  The history changed: page updated.' @{ time = (Get-Date).ToString('HH:mm:ss') })) -ForegroundColor Green
                } catch { Write-Host ('  [WARN] ' + (L 'fleetDrift.live.failed' 'Page not updated, tried again shortly: {error}' @{ error = $_.Exception.Message })) -ForegroundColor Yellow }
            }
            $seen = $now
            if (([datetime]::UtcNow - $told).TotalSeconds -ge 6) { & $say; $told = [datetime]::UtcNow }
        }
    } finally { & $say -Off }
    Write-Host ('  ' + (L 'fleetDrift.live.off' 'Live view stopped. The page stays as it was last drawn.'))
    if ($PassThru) { return [PSCustomObject]@{ HtmlPath = $livePage; StatePath = $liveState; Model = $page.Model } }
    exit 0
}

$built = New-FleetPage -Machines $machines -End $windowEnd
$model = $built.Model
$html = $built.Html

# ==============================================================
# NARRATIVE (opt-in, 8.2c)
# ==============================================================
$aiText = ''; $aiNote = ''; $aiOriginal = ''; $finalText = ''
$narration = [PSCustomObject]@{ requested = [bool]$Narrate; success = $false; model = ''; costUSD = 0.0; failureReason = ''; edited = $false; operatorText = $false }
if ($Narrate) {
    Write-Host ('  ' + (L 'fleetDrift.narration.asking' 'Narrative summary: asking the AI client (ceiling {ceiling} USD)...' @{ ceiling = $AIBudgetUSD.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture) }))
    $ids = Get-FleetIdentifiers -Manifest (Get-FleetManifest -Root $Store) -Model $model
    $n = Invoke-FleetNarration -Model $model -Identifiers $ids -Language $reportLanguage -MaxCostUSD $AIBudgetUSD -ConfigDir $configDir -LogsDir (Join-Path $usbRoot 'LOGS')
    $narration.success = $n.Success; $narration.model = $n.Model; $narration.costUSD = $n.CostUSD; $narration.failureReason = $n.FailureReason
    $cost = $n.CostUSD.ToString('0.0000', [System.Globalization.CultureInfo]::InvariantCulture)
    if ($n.Success) {
        $aiOriginal = $n.Text
        $aiText = $n.Text
        $aiNote = L 'fleetDrift.html.ai.note' 'Written by {model} from the aggregate figures on this page; no machine name or id was sent. Cost {cost} USD.' @{ model = $n.Model; cost = $cost }
        Write-Host ('  [OK] ' + (L 'fleetDrift.narration.done' 'Narrative summary written ({cost} USD).' @{ cost = $cost })) -ForegroundColor Green
    } elseif ($n.FailureReason -eq 'PrivacyCheck') {
        $aiNote = L 'fleetDrift.html.ai.unavailable' 'Narrative summary unavailable: {reason}.' @{ reason = $n.FailureReason }
        Write-Host ('  [!] ' + (L 'fleetDrift.narration.blocked' 'Narrative summary blocked by the privacy check: a machine identifier would have been sent. Nothing was sent.')) -ForegroundColor Yellow
    } elseif ($n.FailureReason -eq 'NoScansInWindow') {
        Write-Host ('  ' + (L 'fleetDrift.narration.skipped' 'Narrative summary skipped: no scans in this window (no cost).'))
    } else {
        $aiNote = L 'fleetDrift.html.ai.unavailable' 'Narrative summary unavailable: {reason}.' @{ reason = $n.FailureReason }
        Write-Host ('  [!] ' + (L 'fleetDrift.narration.failed' 'Narrative summary not written: {reason}. The dashboard is complete without it.' @{ reason = $n.FailureReason })) -ForegroundColor Yellow
    }
}
if ($SummaryFile) {
    $sf = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($SummaryFile)
    if (Test-Path -LiteralPath $sf) {
        $finalText = ([System.IO.File]::ReadAllText($sf)).Trim()
        $aiText = $finalText
        if ($aiOriginal) {
            $narration.edited = $true
            $aiNote = L 'fleetDrift.html.ai.edited' 'Edited by the operator from the AI text; the original is kept in ai-summary-original.txt.'
        } else {
            $narration.operatorText = $true
            $aiNote = L 'fleetDrift.html.ai.operator' 'Written by the operator.'
        }
    } else {
        Write-Host ('  [WARN] ' + (L 'fleetDrift.summaryFile.missing' 'Summary file not found, not used: {path}' @{ path = $sf })) -ForegroundColor Yellow
    }
}
$model | Add-Member -NotePropertyName narration -NotePropertyValue $narration -Force
if ($aiText -or $aiNote) { $html = ConvertTo-FleetDriftHtml -Model $model -Language $reportLanguage -AiSummary $aiText -AiNote $aiNote -ConfigDir $configDir }

# ==============================================================
# WRITE
# ==============================================================
if (-not $OutputDir) {
    $OutputDir = Join-Path (Join-Path $Store 'dashboards') ([datetime]::UtcNow.ToString('yyyy-MM-ddTHH-mm-ssZ', [System.Globalization.CultureInfo]::InvariantCulture))
}
$OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }

$utf8 = New-Object System.Text.UTF8Encoding($false)
$htmlPath = Join-Path $OutputDir 'fleet-drift.html'
$jsonPath = Join-Path $OutputDir 'fleet-drift.json'
[System.IO.File]::WriteAllText($htmlPath, $html, $utf8)
[System.IO.File]::WriteAllText($jsonPath, ($model | ConvertTo-Json -Depth 12), $utf8)
$pdfPath = $null
if (-not $NoPdf) {
    Write-Host ('  ' + (L 'fleetDrift.pdf.writing' 'Printing the PDF...'))
    $docTitle = L 'fleetDrift.html.title' 'Fleet dashboard'
    if ($model.client) { $docTitle += ', ' + $model.client }
    $pdf = ConvertTo-FleetDriftPdf -HtmlPath $htmlPath -PdfPath (Join-Path $OutputDir 'fleet-drift.pdf') -Title $docTitle -Creator ("Kivigi $productVersion".Trim())
    if ($pdf.Ok) { $pdfPath = $pdf.Path }
    foreach ($warning in @($pdf.Warnings)) { Write-Verbose $warning }
}
# Both versions are kept (6.3-R9): what the model wrote, and what was shown.
if ($aiOriginal) { [System.IO.File]::WriteAllText((Join-Path $OutputDir 'ai-summary-original.txt'), $aiOriginal, $utf8) }
if ($aiText)     { [System.IO.File]::WriteAllText((Join-Path $OutputDir 'ai-summary-final.txt'), $aiText, $utf8) }
$mapPath = $null
if ($Anonymize) {
    $mapPath = Join-Path $OutputDir 'anonymization-map.json'
    [System.IO.File]::WriteAllText($mapPath, (@($built.Mapping) | ConvertTo-Json -Depth 4), $utf8)
}

# ==============================================================
# CONSOLE SUMMARY
# ==============================================================
$st = $model.fleet.states
Write-Host ('  ' + (L 'fleetDrift.states' 'States        : {regressing} regressing, {improving} improving, {stable} stable, {baseline} first scan only, {silent} silent' @{
    regressing = $st.regressing; improving = $st.improving; stable = $st.stable; baseline = $st.baseline; silent = $st.silent }))
# Framework names are product names, the same in every language; padded
# so the colons line up with the lines above.
$fwLabel = @{ anssi = 'ANSSI    '; nis2 = 'NIS2     '; iso27001 = 'ISO 27001' }
foreach ($fw in @('anssi', 'nis2', 'iso27001')) {
    $p = $model.posture.$fw
    $end = '-'; $delta = ''
    if ($null -ne $p.end) { $end = ([int][math]::Round($p.end * 100)).ToString([System.Globalization.CultureInfo]::InvariantCulture) + '%' }
    if ($null -ne $p.delta) {
        $d = [int][math]::Round($p.delta * 100)
        $delta = $d.ToString([System.Globalization.CultureInfo]::InvariantCulture); if ($d -gt 0) { $delta = '+' + $delta }
    }
    $max = '-'
    if ($null -ne $model.outlook.$fw.highest) { $max = ([int][math]::Round($model.outlook.$fw.highest * 100)).ToString([System.Globalization.CultureInfo]::InvariantCulture) + '%' }
    Write-Host ('  ' + (L 'fleetDrift.posture' 'Posture {framework}: {end} of a possible {max} ({delta} pts on the same machines)' @{ framework = ($fwLabel[$fw]); end = $end; max = $max; delta = $delta }))
}
Write-Host ('-' * $W) -ForegroundColor DarkGray
Write-Host ('  [OK] ' + (L 'fleetDrift.written' 'Dashboard written: {path}' @{ path = $htmlPath })) -ForegroundColor Green
if ($pdfPath) { Write-Host ('  [OK] ' + (L 'fleetDrift.pdf.written' 'PDF written: {path}' @{ path = $pdfPath })) -ForegroundColor Green }
elseif (-not $NoPdf) { Write-Host ('  [WARN] ' + (L 'fleetDrift.pdf.failed' 'No PDF: neither Edge nor Chrome could print it. Open the page and use its Print button.')) -ForegroundColor Yellow }
if ($mapPath) {
    Write-Host ('  [!] ' + (L 'fleetDrift.mapWarning' 'The anonymisation map is in {path}. It names every machine: do not send it with the dashboard.' @{ path = $mapPath })) -ForegroundColor Yellow
}
Write-Host ''

if ($OpenReport) { try { Start-Process -FilePath $htmlPath } catch { } }
if ($PassThru) {
    return [PSCustomObject]@{ HtmlPath = $htmlPath; PdfPath = $pdfPath; JsonPath = $jsonPath; MapPath = $mapPath; Model = $model }
}
