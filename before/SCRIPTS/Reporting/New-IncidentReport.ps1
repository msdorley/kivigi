# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - Incident Report Generator v1.0
.DESCRIPTION
    Generates a professional incident report by collecting results from all
    diagnostic engines, session logs, and technician identity. Produces a
    print-ready HTML document suitable for management review, ticket attachment,
    or compliance audit. Optionally exports a complete session package (ZIP).
.PARAMETER IncidentId
    Ticket or incident reference number.
.PARAMETER Category
    Incident category: Deployment, Maintenance, Troubleshooting, Security, Audit.
.PARAMETER Summary
    Brief description of why the technician visited this machine.
.PARAMETER Actions
    Description of actions taken during the visit.
.PARAMETER Recommendations
    Follow-up recommendations for the machine or user.
.PARAMETER ExportZip
    Create a ZIP package containing all reports, logs, and session data.
.PARAMETER Since
    Only include reports generated after this datetime. Default: last 24 hours.
.NOTES
    Author  : Kivigi
    Version : 1.0
    Location: E:\SCRIPTS\Core\New-IncidentReport.ps1
#>

[CmdletBinding()]
param(
    [string]$IncidentId = '',
    [string]$Category = 'Maintenance',
    [string]$Summary = '',
    [string]$Actions = '',
    [string]$Recommendations = '',
    [switch]$ExportZip,
    [datetime]$Since = (Get-Date).AddHours(-24)
)

#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

# ============================================================
# PATH SETUP
# ============================================================
$ScriptRoot  = $PSScriptRoot
$ProjectRoot = Split-Path (Split-Path $ScriptRoot -Parent) -Parent
$ReportsPath = Join-Path $ProjectRoot 'REPORTS'
$LogsPath    = Join-Path $ProjectRoot 'LOGS'
$ConfigPath  = Join-Path $ProjectRoot 'CONFIG'

# ============================================================
# CONSOLE LANGUAGE (7.2d)
# ============================================================
# Console text comes from CONFIG\lang through L. Check names, values and
# findings stay English on purpose: they feed the HTML report and the JSON
# sidecar. Run from the launcher, the locale module is already loaded with
# the operator's language; re-importing it with -Force would detect the
# language again, so a loaded module is used as it stands.
$script:IrLocaleReady = $false
try {
    if (Get-Module -Name 'Kivigi-Locale') {
        $script:IrLocaleReady = $true
    } else {
        $localeModPath = Join-Path $ProjectRoot 'SCRIPTS\Core\Kivigi-Locale.psm1'
        if (Test-Path $localeModPath) {
            Import-Module $localeModPath -DisableNameChecking -ErrorAction Stop
            $null = Initialize-Locale -ConfigDir $ConfigPath
            $script:IrLocaleReady = $true
        }
    }
} catch {
    Write-Host "  [WARN] Locale module unavailable, using English: $_" -ForegroundColor Yellow
}
# French needs UTF-8 output when this runs on its own rather than from the
# launcher, which sets the same thing.
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function L {
    # Bundle lookup with an English default. {name} tokens are substituted
    # here, literally, rather than by Get-LocaleString: its -replace treats a
    # '$' in a value (a path, an error message) as a regex group reference.
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = $Default
    if ((Test-Path variable:script:IrLocaleReady) -and $script:IrLocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}
$HistoryDir  = Join-Path $ReportsPath 'History'

@($ReportsPath, $LogsPath) | ForEach-Object {
    if (-not (Test-Path $_)) { New-Item $_ -ItemType Directory -Force | Out-Null }
}

$Hostname  = $env:COMPUTERNAME
$Timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$DateHuman = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$DateShort = Get-Date -Format 'yyyy-MM-dd'
$IsAdmin   = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# ============================================================
# TECHNICIAN IDENTITY
# ============================================================
$tech = @{Name="$env:USERDOMAIN\$env:USERNAME"; Email=''; EmployeeId=''; Region=''; Role=''}
try {
    $techJson = Join-Path $ConfigPath 'technician.json'
    if (Test-Path $techJson) {
        $td = Get-Content $techJson -Raw -Encoding UTF8 | ConvertFrom-Json
        # Schema 2.0 (the shipped template) nests these fields; the flat names
        # alone left the incident report signed by the Windows account.
        $techPaths = [ordered]@{
            Name       = @('operator.name', 'Name')
            Email      = @('operator.email', 'Email')
            EmployeeId = @('operator.employeeId', 'EmployeeId')
            Region     = @('deployment.region', 'Region')
            Role       = @('deployment.role', 'Role')
        }
        foreach ($k in $techPaths.Keys) {
            $v = if (Get-Command Get-TechnicianValue -ErrorAction SilentlyContinue) { Get-TechnicianValue -Object $td -Paths $techPaths[$k] } else { "$($td.$k)" }
            if ($v) { $tech[$k] = $v }
        }
    }
} catch {}

# ============================================================
# SYSTEM IDENTITY
# ============================================================
$machine = @{Manufacturer='Unknown';Model='Unknown';Serial='Unknown';OS='Unknown';Build='';RAM='';CPU='';Domain=''}
try {
    $os   = Get-CimInstance Win32_OperatingSystem -EA Stop
    $cs   = Get-CimInstance Win32_ComputerSystem -EA Stop
    $bios = Get-CimInstance Win32_BIOS -EA Stop
    $cpu  = Get-CimInstance Win32_Processor -EA Stop | Select-Object -First 1
    $machine.Manufacturer = $cs.Manufacturer
    $machine.Model        = $cs.Model
    $machine.Serial       = $bios.SerialNumber
    $machine.OS           = "$($os.Caption) ($($os.Version))"
    $machine.Build        = $os.BuildNumber
    $machine.RAM          = "$([math]::Round($cs.TotalPhysicalMemory / 1GB, 1)) GB"
    $machine.CPU          = $cpu.Name
    $machine.Domain       = $cs.Domain
} catch {}

# ============================================================
# BANNER
# ============================================================
Write-Host ''
Write-Host '============================================================' -ForegroundColor White
Write-Host ('  ' + (L 'incidentReport.kivigiIncidentReport' 'Kivigi - Incident Report Generator')) -ForegroundColor White
Write-Host '============================================================' -ForegroundColor White
Write-Host ''
Write-Host ('  ' + (L 'incidentReport.technician' 'Technician : {name}' @{ name = $tech.Name }) + $(if($tech.EmployeeId){" | $($tech.EmployeeId)"})) -ForegroundColor Cyan
Write-Host ('  ' + (L 'incidentReport.machine' 'Machine    : {hostname} ({manufacturer} {model})' @{ hostname = $Hostname; manufacturer = $machine.Manufacturer; model = $machine.Model })) -ForegroundColor Cyan
Write-Host ('  ' + (L 'incidentReport.date' 'Date       : {dateHuman}' @{ dateHuman = $DateHuman })) -ForegroundColor Gray
if ($IncidentId) { Write-Host ('  ' + (L 'incidentReport.incident' 'Incident   : {incidentId}' @{ incidentId = $IncidentId })) -ForegroundColor Yellow }
if ($Category)   { Write-Host ('  ' + (L 'incidentReport.category' 'Category   : {category}' @{ category = $Category })) -ForegroundColor Gray }
Write-Host ''

# ============================================================
# DISCOVER ENGINE REPORTS
# ============================================================
Write-Host ('  ' + (L 'incidentReport.discoveringEngineReports' 'Discovering engine reports...')) -ForegroundColor Gray

$enginePatterns = @(
    @{Name='PCHealth';      Pattern="PCHealth_${Hostname}_*";     Domain='Hardware';  Color='#2196f3'; Weight=1.0}
    @{Name='DiskAnalysis';  Pattern="DiskAnalysis_${Hostname}_*"; Domain='Storage';   Color='#ff9800'; Weight=0.8}
    @{Name='NetRepair';     Pattern="NetRepair_${Hostname}_*";    Domain='Network';   Color='#4caf50'; Weight=1.2}
    @{Name='SecurityScan';  Pattern="SecurityScan_${Hostname}_*"; Domain='Security';  Color='#9c27b0'; Weight=1.5}
    @{Name='AzureADJoin';   Pattern="AzureADJoin_${Hostname}_*";  Domain='Identity';  Color='#00bcd4'; Weight=1.0}
    @{Name='Kivigi_Master'; Pattern="Kivigi_Master_${Hostname}_*"; Domain='Master'; Color='#fff'; Weight=0}
)

$discoveredReports = [System.Collections.ArrayList]::new()

foreach ($ep in $enginePatterns) {
    $found = Get-ChildItem $ReportsPath -Filter "$($ep.Pattern).html" -EA SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $Since } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1

    if ($found) {
        $reportData = @{
            Name    = $ep.Name
            Domain  = $ep.Domain
            Color   = $ep.Color
            Weight  = $ep.Weight
            File    = $found.FullName
            FileName = $found.Name
            Time    = $found.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
            Size    = "$([math]::Round($found.Length / 1KB, 1)) KB"
            Grade   = 'N/A'
            Pct     = 0
            Pass    = 0; Warn = 0; Fail = 0; Info = 0; Checks = 0
            Findings = [System.Collections.ArrayList]::new()
        }

        # Parse the HTML report for key metrics
        try {
            $htmlContent = Get-Content $found.FullName -Raw -Encoding UTF8 -EA Stop

            # v0.10.1 reports carry their numbers in a JSON block, because the
            # visible text follows the console language. Older reports are
            # scraped as before.
            $rdFound = $false
            $rdMatch = [regex]::Match($htmlContent, '<script type="application/json" id="kivigi-report-data">(.*?)</script>', [System.Text.RegularExpressions.RegexOptions]::Singleline)
            if ($rdMatch.Success) {
                try {
                    $rd = ($rdMatch.Groups[1].Value -replace '<\\/', '</') | ConvertFrom-Json
                    $reportData.Grade  = [string]$rd.grade
                    $reportData.Pct    = [int]$rd.pct
                    $reportData.Pass   = [int]$rd.pass
                    $reportData.Warn   = [int]$rd.warn
                    $reportData.Fail   = [int]$rd.fail
                    $reportData.Checks = [int]$rd.checks
                    foreach ($rf in @($rd.findings)) {
                        if ($rf -and $reportData.Findings.Count -lt 20) { $null = $reportData.Findings.Add(@{Check=[string]$rf.check; Value=[string]$rf.value}) }
                    }
                    $rdFound = $true
                } catch { }
            }
            if (-not $rdFound) {
            # Extract grade
            if ($htmlContent -match 'Grade:\s*([A-F][+-]?)\s*\((\d+)%\)' -or
                $htmlContent -match '>([A-F][+-]?)</text>' -or
                $htmlContent -match '>([A-F][+-]?)</div>') {
                $reportData.Grade = $Matches[1]
            }
            if ($htmlContent -match '(\d+)%') {
                # Find percentage near grade context
                $pctMatches = [regex]::Matches($htmlContent, '(\d+)%')
                foreach ($pm in $pctMatches) {
                    $v = [int]$pm.Groups[1].Value
                    if ($v -ge 40 -and $v -le 100 -and $reportData.Pct -eq 0) { $reportData.Pct = $v; break }
                }
            }

            # Extract pass/warn/fail from stats
            if ($htmlContent -match '(\d+)\s*Pass.*?(\d+)\s*Warn.*?(\d+)\s*Fail') {
                $reportData.Pass = [int]$Matches[1]; $reportData.Warn = [int]$Matches[2]; $reportData.Fail = [int]$Matches[3]
                $reportData.Checks = $reportData.Pass + $reportData.Warn + $reportData.Fail
            }

            # Extract findings (Warning/Fail rows from the checks table)
            $findingMatches = [regex]::Matches($htmlContent, 'status-(?:warn|fail)[^>]*>[^<]*(?:Warning|Fail)[^<]*</td>\s*<td>([^<]+)</td>\s*<td>([^<]+)</td>')
            foreach ($fm in $findingMatches) {
                if ($reportData.Findings.Count -lt 20) {
                    $null = $reportData.Findings.Add(@{Check=$fm.Groups[1].Value; Value=$fm.Groups[2].Value})
                }
            }
            }
        } catch {}

        $null = $discoveredReports.Add([PSCustomObject]$reportData)
        Write-Host "  [FOUND] $($ep.Name) : $($reportData.Grade) ($($reportData.Pct)%) | $($reportData.Time)" -ForegroundColor Green
    } else {
        Write-Host ('  [----] ' + (L 'incidentReport.noRecentReportSince' '{name} : No recent report (since {mm})' @{ name = $ep.Name; mm = ($Since.ToString('yyyy-MM-dd HH:mm')) })) -ForegroundColor DarkGray
    }
}

$engineReports = @($discoveredReports | Where-Object { $_.Domain -ne 'Master' })
$masterReport  = $discoveredReports | Where-Object { $_.Domain -eq 'Master' } | Select-Object -First 1

Write-Host ''
Write-Host ('  ' + $(if($masterReport){L 'incidentReport.foundWithMaster' 'Found {count} engine report(s) and 1 master report' @{ count = $engineReports.Count }}else{L 'incidentReport.foundNoMaster' 'Found {count} engine report(s) and no master report' @{ count = $engineReports.Count }})) -ForegroundColor White

# ============================================================
# DISCOVER SESSION LOGS
# ============================================================
Write-Host ('  ' + (L 'incidentReport.discoveringSessionData' 'Discovering session data...')) -ForegroundColor Gray

$sessionFiles = @(Get-ChildItem $LogsPath -Filter "*.json" -EA SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $Since -and $_.Name -match $Hostname } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 5)

$historyFiles = @(Get-ChildItem $HistoryDir -Filter "${Hostname}_*.json" -EA SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 2)

# Load latest history for unified grade
$latestHistory = $null
if ($historyFiles.Count -gt 0) {
    try { $latestHistory = Get-Content $historyFiles[0].FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
}

$unifiedGrade = if ($latestHistory -and $latestHistory.Grade) { $latestHistory.Grade } else { 'N/A' }
$unifiedPct   = if ($latestHistory -and $latestHistory.Pct)   { $latestHistory.Pct } else { 0 }
$riskLevel    = if ($latestHistory -and $latestHistory.Risk)   { $latestHistory.Risk } else { 'Unknown' }

Write-Host ('  ' + (L 'incidentReport.latestUnifiedRisk' 'Latest unified: {unifiedGrade} ({unifiedPct}%) | Risk: {riskLevel}' @{ unifiedGrade = $unifiedGrade; unifiedPct = $unifiedPct; riskLevel = $riskLevel })) -ForegroundColor $(if($unifiedPct -ge 80){'Green'}elseif($unifiedPct -ge 60){'Yellow'}else{'Red'})

# ============================================================
# COMPUTE INCIDENT METRICS
# ============================================================
$totalChecks   = 0; $totalPass = 0; $totalWarn = 0; $totalFail = 0
$allFindings   = [System.Collections.ArrayList]::new()
$engineSummary = [System.Collections.ArrayList]::new()

foreach ($rpt in $engineReports) {
    $totalChecks += $rpt.Checks
    $totalPass   += $rpt.Pass
    $totalWarn   += $rpt.Warn
    $totalFail   += $rpt.Fail
    foreach ($f in $rpt.Findings) { $null = $allFindings.Add([PSCustomObject]@{Engine=$rpt.Name;Domain=$rpt.Domain;Check=$f.Check;Value=$f.Value}) }
    $null = $engineSummary.Add([PSCustomObject]@{Name=$rpt.Name;Domain=$rpt.Domain;Grade=$rpt.Grade;Pct=$rpt.Pct;Pass=$rpt.Pass;Warn=$rpt.Warn;Fail=$rpt.Fail;Checks=$rpt.Checks;Color=$rpt.Color;Time=$rpt.Time})
}

function Get-IrDomainText([string]$Value) {
    # Literal keys, so the routing audit can check every one.
    switch ($Value) {
        'Hardware' { L 'incidentReport.html.domain.Hardware' 'Hardware' }
        'Storage' { L 'incidentReport.html.domain.Storage' 'Storage' }
        'Network' { L 'incidentReport.html.domain.Network' 'Network' }
        'Security' { L 'incidentReport.html.domain.Security' 'Security' }
        'Identity' { L 'incidentReport.html.domain.Identity' 'Identity' }
        'Master' { L 'incidentReport.html.domain.Master' 'Master' }
        default { $Value }
    }
}
function Get-IrMachineLabel([string]$Value) {
    # Literal keys, so the routing audit can check every one.
    switch ($Value) {
        'Manufacturer' { L 'incidentReport.html.machine.Manufacturer' 'Manufacturer' }
        'Model' { L 'incidentReport.html.machine.Model' 'Model' }
        'Serial' { L 'incidentReport.html.machine.Serial' 'Serial' }
        'OS' { L 'incidentReport.html.machine.OS' 'OS' }
        'Build' { L 'incidentReport.html.machine.Build' 'Build' }
        'RAM' { L 'incidentReport.html.machine.RAM' 'RAM' }
        'CPU' { L 'incidentReport.html.machine.CPU' 'CPU' }
        'Domain' { L 'incidentReport.html.machine.Domain' 'Domain' }
        'Hostname' { L 'incidentReport.html.machine.Hostname' 'Hostname' }
        'User' { L 'incidentReport.html.machine.User' 'User' }
        'Admin' { L 'incidentReport.html.machine.Admin' 'Admin' }
        default { $Value }
    }
}
function Get-IrCategoryText([string]$Value) {
    # Literal keys, so the routing audit can check every one.
    switch ($Value) {
        'maintenance' { L 'incidentReport.html.category.maintenance' 'Maintenance' }
        'incident' { L 'incidentReport.html.category.incident' 'Incident' }
        'deployment' { L 'incidentReport.html.category.deployment' 'Deployment' }
        'audit' { L 'incidentReport.html.category.audit' 'Audit' }
        'repair' { L 'incidentReport.html.category.repair' 'Repair' }
        default { $Value }
    }
}
function Get-IrRiskText([string]$Value) {
    # Literal keys, so the routing audit can check every one.
    switch ($Value) {
        'CRITICAL' { L 'incidentReport.html.risk.CRITICAL' 'CRITICAL' }
        'HIGH' { L 'incidentReport.html.risk.HIGH' 'HIGH' }
        'MEDIUM' { L 'incidentReport.html.risk.MEDIUM' 'MEDIUM' }
        'LOW' { L 'incidentReport.html.risk.LOW' 'LOW' }
        'MINIMAL' { L 'incidentReport.html.risk.MINIMAL' 'MINIMAL' }
        'Unknown' { L 'incidentReport.html.risk.Unknown' 'UNKNOWN' }
        default { $Value }
    }
}
# Report text follows the console language (v0.10.1). Category, domain and
# risk identifiers stay English in the data; only their display is mapped.
$categoryText = Get-IrCategoryText $Category
$riskText = Get-IrRiskText $riskLevel
# Auto-generate summary if not provided
if (-not $Summary) {
    $Summary = L 'incidentReport.html.summary.auto' 'Routine {category} assessment of {host} ({make} {model}). {engines} diagnostic engine(s) executed with {checks} total checks. Unified grade: {grade} ({pct}%). Risk level: {risk}.' @{
        category = $categoryText.ToLower(); host = $Hostname; make = $machine.Manufacturer; model = $machine.Model
        engines = $engineReports.Count; checks = $totalChecks; grade = $unifiedGrade; pct = $unifiedPct; risk = $riskText }
}

# Auto-generate recommendations if not provided
if (-not $Recommendations -and $allFindings.Count -gt 0) {
    $recParts = [System.Collections.ArrayList]::new()
    if ($totalFail -gt 0) { $null = $recParts.Add((L 'incidentReport.html.recs.fail' 'Address {count} critical failure(s) immediately.' @{ count = $totalFail })) }
    if ($totalWarn -gt 5) { $null = $recParts.Add((L 'incidentReport.html.recs.warn' 'Review {count} warning(s) and remediate within 1 week.' @{ count = $totalWarn })) }

    # Domain-specific recs
    $secFindings = @($allFindings | Where-Object {$_.Domain -eq 'Security'}).Count
    $idFindings  = @($allFindings | Where-Object {$_.Domain -eq 'Identity'}).Count
    if ($secFindings -gt 5)  { $null = $recParts.Add((L 'incidentReport.html.recs.security' 'Security posture needs hardening - run SecurityScan with AutoFix.')) }
    if ($idFindings -gt 0)   { $null = $recParts.Add((L 'incidentReport.html.recs.identity' 'Complete Azure AD enrollment for central management.')) }

    $null = $recParts.Add((L 'incidentReport.html.recs.followUp' 'Schedule follow-up assessment in 2 weeks.'))
    $Recommendations = $recParts -join ' '
}
if (-not $Recommendations) {
    # The section was printed empty when no engine reported a finding.
    $Recommendations = if ($engineReports.Count -gt 0) { L 'incidentReport.html.recs.nothing' 'No warning or failure to act on. Schedule the next routine assessment.' } else { L 'incidentReport.html.recs.noEngines' 'Run the diagnostic engines, then generate this report again.' }
}

# ============================================================
# INTERACTIVE PROMPTS (if fields missing)
# ============================================================
if (-not $IncidentId) {
    $IncidentId = Read-Host ('  ' + (L 'incidentReport.incidentTicketIdOr' 'Incident/Ticket ID (or press Enter to skip)'))
    if (-not $IncidentId) { $IncidentId = "FR-$($Timestamp.Substring(0,8))-$($Hostname)" }
}

if (-not $Actions) {
    Write-Host ''
    Write-Host ('  ' + (L 'incidentReport.describeActionsTakenOr' 'Describe actions taken (or press Enter for auto-summary):')) -ForegroundColor Yellow
    $Actions = Read-Host '  '
    if (-not $Actions) {
        $actionParts = [System.Collections.ArrayList]::new()
        foreach ($rpt in $engineReports) {
            $null = $actionParts.Add((L 'incidentReport.html.actions.ran' 'Ran {name} diagnostic ({grade} {pct}%)' @{ name = $rpt.Name; grade = $rpt.Grade; pct = $rpt.Pct }))
        }
        # With no engine report in the window the summary was a lone '.'.
        $Actions = if ($actionParts.Count -gt 0) { ($actionParts -join '. ') + '.' } else { L 'incidentReport.html.actions.none' 'No diagnostic engine report found in the selected window.' }
    }
}

# ============================================================
# GENERATE HTML INCIDENT REPORT
# ============================================================
Write-Host ''
Write-Host ('  ' + (L 'incidentReport.generatingIncidentReport' 'Generating incident report...')) -ForegroundColor Gray

$ReportFile = Join-Path $ReportsPath "IncidentReport_${Hostname}_${Timestamp}.html"

# Severity color helper
# No master history: there is no unified score to show. It used to print
# "0%" in red next to a green "Unknown RISK" badge.
$hasUnified   = [bool]$latestHistory
$unifiedLabel = if ($hasUnified) { "$unifiedPct%" } else { 'N/A' }
$overallColor = if (-not $hasUnified) {'#9e9e9e'} elseif ($unifiedPct -ge 80) {'#4caf50'} elseif ($unifiedPct -ge 60) {'#ff9800'} else {'#f44336'}
$riskBadgeColor = switch ($riskLevel) {'CRITICAL'{'#f44336'}'HIGH'{'#ff5722'}'MEDIUM'{'#ff9800'}'LOW'{'#ffca28'}'MINIMAL'{'#4caf50'}default{'#9e9e9e'}}

# Engine summary table rows
$engineTableRows = ''
foreach ($es in $engineSummary) {
    $gc = if ($es.Pct -ge 80) {'#4caf50'} elseif ($es.Pct -ge 60) {'#ff9800'} else {'#f44336'}
    $barW = [math]::Max($es.Pct, 0)
    $engineTableRows += @"
<tr>
  <td style="font-weight:700;color:$($es.Color)">$($es.Name)</td>
  <td>$(Get-IrDomainText $es.Domain)</td>
  <td style="font-weight:700;color:$gc">$($es.Grade)</td>
  <td><div class="bar-track"><div class="bar-fill" style="width:${barW}%;background:$gc"></div></div></td>
  <td style="text-align:center">$($es.Pct)%</td>
  <td class="sp">$($es.Pass)</td>
  <td class="sw">$($es.Warn)</td>
  <td class="sf">$($es.Fail)</td>
  <td>$($es.Checks)</td>
  <td style="font-size:0.8em;color:#888">$($es.Time)</td>
</tr>
"@
}

# Findings table rows
$findingsTableRows = ''
$fi = 0
foreach ($af in $allFindings) {
    $fi++
    if ($fi -gt 30) { $findingsTableRows += "<tr><td colspan='4' style='color:#888;font-style:italic'>$(L 'incidentReport.html.moreFindings' '... and {count} more findings' @{ count = ($allFindings.Count - 30) })</td></tr>"; break }
    $findingsTableRows += "<tr><td>$($af.Engine)</td><td>$(Get-IrDomainText $af.Domain)</td><td>$($af.Check)</td><td>$($af.Value)</td></tr>"
}

# Linked reports
$linkedReportsHtml = ''
foreach ($rpt in $discoveredReports) {
    $linkedReportsHtml += "<a href='$($rpt.FileName)' class='rpt-link'>$($rpt.Name) ($($rpt.Grade)) - $($rpt.Size)</a> "
}

# Machine info rows
$machineRows = ''
foreach ($mk in @('Manufacturer','Model','Serial','OS','Build','RAM','CPU','Domain')) {
    $machineRows += "<tr><td class='mi-label'>$(Get-IrMachineLabel $mk)</td><td>$($machine[$mk])</td></tr>"
}
$machineRows += "<tr><td class='mi-label'>$(L 'incidentReport.html.machine.Hostname' 'Hostname')</td><td>$Hostname</td></tr>"
$machineRows += "<tr><td class='mi-label'>$(L 'incidentReport.html.machine.User' 'User')</td><td>$env:USERNAME</td></tr>"
$machineRows += "<tr><td class='mi-label'>$(L 'incidentReport.html.machine.Admin' 'Admin')</td><td>$(if ($IsAdmin) { L 'incidentReport.html.yes' 'True' } else { L 'incidentReport.html.no' 'False' })</td></tr>"

# Build the report
# One version for the product, read from CONFIG\version.json (7.0-D2).
# Engine-specific numbers (v1.0, v2.0, ...) printed here disagreed with
# the product and with each other.
$ProductVersion = ''
try { $ProductVersion = 'v' + [string](Get-Content -LiteralPath (Join-Path $ConfigPath 'version.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).product } catch { }
if ($ProductVersion -eq 'v') { $ProductVersion = '' }
$reportLang = 'en'
if ($script:IrLocaleReady) { try { $reportLang = Get-CurrentLocale } catch { } }
$Html = @"
<!DOCTYPE html><html lang="$reportLang"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1.0">
<title>$(L 'incidentReport.html.title' 'Incident Report') $IncidentId | $Hostname</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}
body{font-family:'Segoe UI',Tahoma,sans-serif;background:#fff;color:#222;padding:0;line-height:1.6;font-size:11pt}
.page{max-width:900px;margin:0 auto;padding:32px 40px}

/* Header band */
.header-band{background:linear-gradient(135deg,#1a237e,#283593);color:#fff;padding:28px 40px;margin:-32px -40px 28px;border-radius:0 0 8px 8px}
.header-band h1{font-size:1.5em;font-weight:800;letter-spacing:0.5px;margin-bottom:2px}
.header-band .subtitle{font-size:0.88em;opacity:0.8}
.header-meta{display:flex;flex-wrap:wrap;gap:24px;margin-top:16px;padding-top:14px;border-top:1px solid rgba(255,255,255,0.2)}
.header-meta .item{font-size:0.82em}
.header-meta .label{opacity:0.6;display:block;font-size:0.88em;text-transform:uppercase;letter-spacing:0.5px}
.header-meta .value{font-weight:700}

/* Grade badge */
.grade-section{display:flex;align-items:center;gap:28px;background:#f5f7ff;border:1px solid #e0e4f0;border-radius:10px;padding:20px 28px;margin-bottom:24px}
.grade-circle{width:80px;height:80px;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:1.8em;font-weight:900;flex-shrink:0;border:4px solid;color:#fff}
.grade-info{flex:1}
.grade-info h2{font-size:1.1em;font-weight:700;color:#333;margin-bottom:4px}
.grade-bar{width:100%;height:12px;background:#e0e4f0;border-radius:6px;overflow:hidden;margin:6px 0}
.grade-bar-fill{height:100%;border-radius:6px}
.grade-stats{display:flex;gap:16px;font-size:0.85em;color:#666}
.risk-badge{display:inline-block;padding:3px 12px;border-radius:16px;font-weight:700;font-size:0.8em;margin-left:10px;color:#fff}

/* Sections */
.section{margin-bottom:24px}
.section h3{font-size:1em;font-weight:700;color:#1a237e;border-bottom:2px solid #e0e4f0;padding-bottom:6px;margin-bottom:12px}
.section p{font-size:0.92em;color:#444;line-height:1.7;margin-bottom:8px}

/* Tables */
table{width:100%;border-collapse:collapse;font-size:0.88em;margin-bottom:16px}
th{background:#f0f2f8;color:#333;padding:8px 10px;text-align:left;font-weight:600;border-bottom:2px solid #dde}
td{padding:7px 10px;border-bottom:1px solid #eee;vertical-align:top}
tr:hover{background:#f8f9ff}
.mi-label{color:#666;font-weight:600;width:120px}
.sp{color:#2e7d32;font-weight:600;text-align:center}
.sw{color:#e65100;font-weight:600;text-align:center}
.sf{color:#c62828;font-weight:600;text-align:center}

/* Bars */
.bar-track{width:100%;height:10px;background:#e8eaf0;border-radius:5px;overflow:hidden;min-width:80px}
.bar-fill{height:100%;border-radius:5px}

/* Links */
.rpt-link{display:inline-block;margin:4px 6px 4px 0;padding:6px 14px;background:#f0f2f8;border:1px solid #dde;border-radius:6px;color:#1a237e;text-decoration:none;font-weight:600;font-size:0.85em}
.rpt-link:hover{background:#e0e4f0}

/* Signature */
.signature{margin-top:40px;padding-top:20px;border-top:2px solid #dde}
.sig-grid{display:flex;gap:40px;flex-wrap:wrap}
.sig-box{flex:1;min-width:200px}
.sig-label{font-size:0.82em;color:#888;text-transform:uppercase;letter-spacing:0.5px}
.sig-value{font-size:0.95em;font-weight:600;color:#222;margin-top:2px}
.sig-line{border-bottom:1px solid #333;margin-top:40px;margin-bottom:4px}

/* Footer */
.footer{text-align:center;padding:20px 0;color:#aaa;font-size:0.78em;border-top:1px solid #eee;margin-top:32px}

/* Print */
@media print{
  body{font-size:10pt}
  .page{padding:20px 24px;max-width:100%}
  .header-band{margin:-20px -24px 20px;-webkit-print-color-adjust:exact;print-color-adjust:exact}
  .grade-circle{-webkit-print-color-adjust:exact;print-color-adjust:exact}
  .grade-bar-fill,.bar-fill{-webkit-print-color-adjust:exact;print-color-adjust:exact}
  .risk-badge{-webkit-print-color-adjust:exact;print-color-adjust:exact}
  .rpt-link{display:none}
  .no-print{display:none}
}
</style></head><body>
<div class="page">

<!-- HEADER -->
<div class="header-band">
  <h1>$(L 'incidentReport.html.heading' 'KIVIGI -- INCIDENT REPORT')</h1>
  <div class="subtitle">$(L 'incidentReport.html.subtitle' 'Field Operations Diagnostic Assessment')</div>
  <div class="header-meta">
    <div class="item"><span class="label">$(L 'incidentReport.html.meta.incidentId' 'Incident ID')</span><span class="value">$IncidentId</span></div>
    <div class="item"><span class="label">$(L 'incidentReport.html.meta.category' 'Category')</span><span class="value">$categoryText</span></div>
    <div class="item"><span class="label">$(L 'incidentReport.html.meta.date' 'Date')</span><span class="value">$DateHuman</span></div>
    <div class="item"><span class="label">$(L 'incidentReport.html.meta.hostname' 'Hostname')</span><span class="value">$Hostname</span></div>
    <div class="item"><span class="label">$(L 'incidentReport.html.meta.technician' 'Technician')</span><span class="value">$($tech.Name)$(if($tech.EmployeeId){" ($($tech.EmployeeId))"})</span></div>
    $(if($tech.Region){"<div class='item'><span class='label'>$(L 'incidentReport.html.meta.region' 'Region')</span><span class='value'>$($tech.Region)</span></div>"})
  </div>
</div>

<!-- UNIFIED GRADE -->
<div class="grade-section">
  <div class="grade-circle" style="background:$overallColor;border-color:$overallColor">$unifiedGrade</div>
  <div class="grade-info">
    <h2>$(L 'incidentReport.html.unified' 'Unified Health Score: {label}' @{ label = $unifiedLabel })
      <span class="risk-badge" style="background:$riskBadgeColor">$(L 'incidentReport.html.riskBadge' '{risk} RISK' @{ risk = $riskText })</span>
    </h2>
    <div class="grade-bar"><div class="grade-bar-fill" style="width:${unifiedPct}%;background:$overallColor"></div></div>
    <div class="grade-stats">
      <span class="sp">$(L 'incidentReport.html.stats.passed' '{count} Passed' @{ count = $totalPass })</span>
      <span class="sw">$(L 'incidentReport.html.stats.warnings' '{count} Warnings' @{ count = $totalWarn })</span>
      <span class="sf">$(L 'incidentReport.html.stats.failures' '{count} Failures' @{ count = $totalFail })</span>
      <span style="color:#888">$(L 'incidentReport.html.stats.checks' '{count} Total Checks' @{ count = $totalChecks })</span>
      <span style="color:#888">$(L 'incidentReport.html.stats.engines' '{count} Engines' @{ count = $engineReports.Count })</span>
    </div>
  </div>
</div>

<!-- EXECUTIVE SUMMARY -->
<div class="section">
  <h3>$(L 'incidentReport.html.s1' '1. Executive Summary')</h3>
  <p>$Summary</p>
</div>

<!-- MACHINE IDENTITY -->
<div class="section">
  <h3>$(L 'incidentReport.html.s2' '2. Machine Identity')</h3>
  <table>$machineRows</table>
</div>

<!-- ENGINE RESULTS -->
<div class="section">
  <h3>$(L 'incidentReport.html.s3' '3. Diagnostic Engine Results')</h3>
  <table>
    <tr><th>$(L 'incidentReport.html.col.engine' 'Engine')</th><th>$(L 'incidentReport.html.col.domain' 'Domain')</th><th>$(L 'incidentReport.html.col.grade' 'Grade')</th><th>$(L 'incidentReport.html.col.score' 'Score')</th><th>%</th><th>$(L 'incidentReport.html.col.pass' 'Pass')</th><th>$(L 'incidentReport.html.col.warn' 'Warn')</th><th>$(L 'incidentReport.html.col.fail' 'Fail')</th><th>$(L 'incidentReport.html.col.checks' 'Checks')</th><th>$(L 'incidentReport.html.col.scanTime' 'Scan Time')</th></tr>
    $engineTableRows
  </table>
</div>

<!-- FINDINGS -->
$(if($allFindings.Count -gt 0){@"
<div class="section">
  <h3>$(L 'incidentReport.html.s4count' '4. Findings ({count} total)' @{ count = $allFindings.Count })</h3>
  <table>
    <tr><th>$(L 'incidentReport.html.col.engine' 'Engine')</th><th>$(L 'incidentReport.html.col.domain' 'Domain')</th><th>$(L 'incidentReport.html.col.check' 'Check')</th><th>$(L 'incidentReport.html.col.finding' 'Finding')</th></tr>
    $findingsTableRows
  </table>
</div>
"@} else {
"<div class='section'><h3>$(L 'incidentReport.html.s4' '4. Findings')</h3><p>$(L 'incidentReport.html.s4none' 'No warnings or failures detected across all engines.')</p></div>"
})

<!-- ACTIONS TAKEN -->
<div class="section">
  <h3>$(L 'incidentReport.html.s5' '5. Actions Taken')</h3>
  <p>$Actions</p>
</div>

<!-- RECOMMENDATIONS -->
<div class="section">
  <h3>$(L 'incidentReport.html.s6' '6. Recommendations')</h3>
  <p>$Recommendations</p>
</div>

<!-- LINKED REPORTS -->
$(if($linkedReportsHtml){@"
<div class="section no-print">
  <h3>$(L 'incidentReport.html.s7' '7. Linked Reports')</h3>
  <p>$linkedReportsHtml</p>
</div>
"@})

<!-- SIGNATURE -->
<div class="signature">
  <div class="sig-grid">
    <div class="sig-box">
      <div class="sig-label">$(L 'incidentReport.html.sig.technician' 'Technician')</div>
      <div class="sig-value">$($tech.Name)</div>
      $(if($tech.EmployeeId){"<div class='sig-value' style='font-size:0.82em;color:#666'>$($tech.EmployeeId)</div>"})
      $(if($tech.Region){"<div class='sig-value' style='font-size:0.82em;color:#666'>$($tech.Region)</div>"})
      <div class="sig-line"></div>
      <div class="sig-label" style="margin-top:4px">$(L 'incidentReport.html.sig.signature' 'Signature')</div>
    </div>
    <div class="sig-box">
      <div class="sig-label">$(L 'incidentReport.html.sig.date' 'Date')</div>
      <div class="sig-value">$DateShort</div>
      <div class="sig-label" style="margin-top:16px">$(L 'incidentReport.html.sig.reference' 'Incident Reference')</div>
      <div class="sig-value">$IncidentId</div>
    </div>
    <div class="sig-box">
      <div class="sig-label">$(L 'incidentReport.html.sig.machine' 'Machine')</div>
      <div class="sig-value">$Hostname</div>
      <div class="sig-label" style="margin-top:16px">$(L 'incidentReport.html.sig.serial' 'Serial')</div>
      <div class="sig-value">$($machine.Serial)</div>
    </div>
  </div>
</div>

<div class="footer">
  Kivigi $ProductVersion -- $(L 'incidentReport.html.footer' 'Incident Report') | $DateHuman | $IncidentId | $Hostname | $($tech.Name)
</div>

</div></body></html>
"@

$Html | Out-File -FilePath $ReportFile -Encoding UTF8 -Force
Write-Host ('  ' + (L 'incidentReport.report' 'Report: {reportFile}' @{ reportFile = $ReportFile })) -ForegroundColor Green

# ============================================================
# EXPORT SESSION PACKAGE (ZIP)
# ============================================================
if ($ExportZip) {
    Write-Host ''
    Write-Host ('  ' + (L 'incidentReport.creatingSessionPackage' 'Creating session package...')) -ForegroundColor Gray

    $zipName = "Kivigi_${Hostname}_${Timestamp}.zip"
    $zipPath = Join-Path $ReportsPath $zipName
    $tempStaging = Join-Path $env:TEMP "Kivigi_Export_${Timestamp}"

    try {
        # Create staging folder
        New-Item $tempStaging -ItemType Directory -Force | Out-Null

        # Copy incident report
        Copy-Item $ReportFile $tempStaging -Force

        # Copy all discovered engine reports
        foreach ($rpt in $discoveredReports) {
            if (Test-Path $rpt.File) {
                Copy-Item $rpt.File $tempStaging -Force
            }
        }

        # Copy session/history JSON files
        foreach ($sf in $sessionFiles) { Copy-Item $sf.FullName $tempStaging -Force -EA SilentlyContinue }
        foreach ($hf in $historyFiles) { Copy-Item $hf.FullName $tempStaging -Force -EA SilentlyContinue }

        # Copy Autopilot hash if exists
        $apHash = Get-ChildItem $ReportsPath -Filter "AutopilotHash_${Hostname}*" -EA SilentlyContinue | Select-Object -First 1
        if ($apHash) { Copy-Item $apHash.FullName $tempStaging -Force }

        # Copy snapshot files
        $snapDir = Join-Path $ReportsPath 'Snapshots'
        if (Test-Path $snapDir) {
            $snaps = Get-ChildItem $snapDir -Filter "*${Hostname}*" -EA SilentlyContinue | Where-Object { $_.LastWriteTime -ge $Since }
            foreach ($s in $snaps) { Copy-Item $s.FullName $tempStaging -Force -EA SilentlyContinue }
        }

        # Create manifest
        $manifest = [PSCustomObject]@{
            GeneratedAt = $DateHuman
            IncidentId  = $IncidentId
            Hostname    = $Hostname
            Technician  = $tech.Name
            Category    = $Category
            UnifiedGrade = $unifiedGrade
            RiskLevel   = $riskLevel
            Files       = @(Get-ChildItem $tempStaging -File | ForEach-Object { $_.Name })
        }
        $manifest | ConvertTo-Json -Depth 3 | Out-File (Join-Path $tempStaging 'manifest.json') -Encoding UTF8 -Force

        # Compress
        Compress-Archive -Path "$tempStaging\*" -DestinationPath $zipPath -Force
        $zipSize = [math]::Round((Get-Item $zipPath).Length / 1KB, 1)

        Write-Host ('  ' + (L 'incidentReport.packageKb' 'Package: {zipPath} ({zipSize} KB)' @{ zipPath = $zipPath; zipSize = $zipSize })) -ForegroundColor Green
        Write-Host ('  ' + (L 'incidentReport.containsFiles' 'Contains {count} files' @{ count = (@(Get-ChildItem $tempStaging -File).Count) })) -ForegroundColor Gray

        # Cleanup staging
        Remove-Item $tempStaging -Recurse -Force -EA SilentlyContinue
    } catch {
        Write-Host ('  ' + (L 'incidentReport.zipExportFailed' 'ZIP export failed: {message}' @{ message = $_.Exception.Message })) -ForegroundColor Red
    }
}

# ============================================================
# FINAL SUMMARY
# ============================================================
Write-Host ''
Write-Host '============================================================' -ForegroundColor White
Write-Host ('  ' + (L 'incidentReport.incidentReportComplete' 'INCIDENT REPORT COMPLETE')) -ForegroundColor White
Write-Host '============================================================' -ForegroundColor White
Write-Host ''
Write-Host ('  ' + (L 'incidentReport.incident2' 'Incident  : {incidentId}' @{ incidentId = $IncidentId })) -ForegroundColor Yellow
Write-Host ('  ' + (L 'incidentReport.gradeRisk' 'Grade     : {unifiedGrade} ({unifiedPct}%) | Risk: {riskLevel}' @{ unifiedGrade = $unifiedGrade; unifiedPct = $unifiedPct; riskLevel = $riskLevel })) -ForegroundColor $(if($unifiedPct -ge 80){'Green'}elseif($unifiedPct -ge 60){'Yellow'}else{'Red'})
Write-Host ('  ' + (L 'incidentReport.enginesChecksFindings' 'Engines   : {count} | Checks: {totalChecks} | Findings: {count2}' @{ count = $engineReports.Count; totalChecks = $totalChecks; count2 = $allFindings.Count })) -ForegroundColor Gray
Write-Host ('  ' + (L 'incidentReport.report2' 'Report    : {reportFile}' @{ reportFile = $ReportFile })) -ForegroundColor Cyan
if ($ExportZip) { Write-Host ('  ' + (L 'incidentReport.package' 'Package   : {zipPath}' @{ zipPath = $zipPath })) -ForegroundColor Cyan }
Write-Host ''
Write-Host "  Start-Process `"$ReportFile`"" -ForegroundColor DarkGray
Write-Host ''
