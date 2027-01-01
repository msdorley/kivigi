#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi -- the ANSSI report of this machine, from collection to PDF.
.DESCRIPTION
    One command for what used to take five:

      1. runs Security Scan, PC Health and Network Repair in read-only mode,
         unless this machine already has a recent result for them;
      2. evaluates the 42 rules (Build-ANSSIData.ps1);
      3. writes the HTML report and its PDF (Invoke-ANSSIDiagnostic-POC.ps1).

    Nothing is repaired or changed on the machine: every menu the engines
    offer is answered with SKIP.

    Each step runs in its own process. The collector switches language to
    write both versions of the report, which would otherwise change the
    language of the launcher it was started from.
.PARAMETER Client
    Organisation the report is for. Printed on the report, and used to keep
    that customer's scan history apart (REPORTS\Fleet-<Client>).
.PARAMETER AskClient
    Ask on the console for the organisation, and whether to write the version to
    share. The launcher uses this.
.PARAMETER MaxAgeHours
    A result younger than this is reused. Default 12.
.PARAMETER Refresh
    Collect again whatever the age of the results.
.PARAMETER FleetStore
    Scan history folder. Default REPORTS\Fleet, or the customer's own.
.PARAMETER OutputDir
    Where the report is written. Default REPORTS\.
.PARAMETER Language
    'en' or 'fr'. Empty inherits the launcher's language, or detects it.
.PARAMETER Anonymize
    Also write a version to share, without the names of the machine, its domain,
    its owner, people and shared folders. It goes to an Anonymised folder.
.PARAMETER NoPdf
    HTML only.
.PARAMETER NoOpen
    Do not open the report at the end.
.EXAMPLE
    .\Invoke-ANSSIReport.ps1
    .\Invoke-ANSSIReport.ps1 -Client 'Cabinet Exemple' -Refresh -Language fr
#>
[CmdletBinding()]
param(
    [string]$Client = '',
    [switch]$AskClient,
    [ValidateRange(0, 8760)][int]$MaxAgeHours = 12,
    [switch]$Refresh,
    [string]$FleetStore = '',
    [string]$OutputDir = '',
    [ValidateSet('', 'en', 'fr')][string]$Language = '',
    [switch]$Anonymize,
    [switch]$NoPdf,
    [switch]$NoOpen
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

# ==============================================================
# PATHS -- SCRIPTS\Compliance -> SCRIPTS -> root
# ==============================================================
$scriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$scriptsDir = Split-Path -Parent $scriptDir
$usbRoot    = Split-Path -Parent $scriptsDir
$configDir  = Join-Path $usbRoot 'CONFIG'
$logsDir    = Join-Path $usbRoot 'LOGS'
$reportsDir = Join-Path $usbRoot 'REPORTS'
foreach ($d in @($logsDir, $reportsDir)) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
if (-not $OutputDir) { $OutputDir = $reportsDir }
$OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)

# ==============================================================
# CONSOLE LANGUAGE
# ==============================================================
$script:ArLocaleReady = $false
try {
    if ((Get-Module -Name 'Kivigi-Locale') -and $Language -eq '') {
        $script:ArLocaleReady = $true
    } else {
        $localeModPath = Join-Path (Join-Path $scriptsDir 'Core') 'Kivigi-Locale.psm1'
        if (Test-Path $localeModPath) {
            Import-Module $localeModPath -DisableNameChecking -ErrorAction Stop
            $null = Initialize-Locale -Language $Language -ConfigDir $configDir
            $script:ArLocaleReady = $true
        }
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
    if ((Test-Path variable:script:ArLocaleReady) -and $script:ArLocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}

$reportLanguage = 'en'
if ($script:ArLocaleReady) {
    try { if ("$(Get-CurrentLocale)" -like 'fr*') { $reportLanguage = 'fr' } } catch { }
}

# ==============================================================
# HELPERS
# ==============================================================
$machine = $env:COMPUTERNAME
if (-not $machine) { $machine = [Environment]::MachineName }

function Get-RecentLog {
    # Same file-name rule as Build-ANSSIData: another machine's log on the
    # stick never counts as this machine's.
    param([string]$Prefix)
    $rx = '^' + [regex]::Escape($Prefix) + '_' + [regex]::Escape($machine) + '_\d{8}_\d{6}\.json$'
    return @(Get-ChildItem -LiteralPath $logsDir -Filter "${Prefix}_*.json" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $rx } | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
}

function ConvertTo-Argument {
    # Windows command-line quoting. A trailing backslash would escape the
    # closing quote, and no value here can legitimately contain a quote.
    param([string]$Value)
    return '"' + ($Value -replace '"', '').TrimEnd('\') + '"'
}

function Invoke-Step {
    # Runs a script in its own process and returns its exit code and text.
    param([string]$Path, [string[]]$Arguments = @(), [hashtable]$Environment = @{}, [int]$TimeoutSec = 600)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (ConvertTo-Argument $Path)) + $Arguments) -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    foreach ($k in $Environment.Keys) { $psi.EnvironmentVariables[$k] = "$($Environment[$k])" }
    $p = [System.Diagnostics.Process]::Start($psi)
    # Every menu is answered with SKIP, so no engine changes the machine.
    try { for ($i = 0; $i -lt 10; $i++) { $p.StandardInput.WriteLine('SKIP') }; $p.StandardInput.Close() } catch { }
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        try { $p.Kill() } catch { }
        return [PSCustomObject]@{ ExitCode = -1; TimedOut = $true; Text = '' }
    }
    $text = ''
    if ($out.Wait(10000)) { $text = $out.Result }
    if ($err.Wait(10000) -and $err.Result) { $text += "`r`n" + $err.Result }
    return [PSCustomObject]@{ ExitCode = $p.ExitCode; TimedOut = $false; Text = $text }
}

$traceFile = Join-Path $logsDir ("ANSSIReport_{0}_{1}.log" -f $machine, (Get-Date -Format 'yyyyMMdd_HHmmss'))
function Add-Trace {
    param([string]$Title, [string]$Text)
    try { [System.IO.File]::AppendAllText($traceFile, "===== $Title =====`r`n$Text`r`n", (New-Object System.Text.UTF8Encoding($true))) } catch { }
}

# The Kivigi window names a file and follows the scan there. Without it, nothing
# is written. Whatever happens to that file, the scan goes on.
$progress = [ordered]@{
    schemaVersion = '1.0'; hostname = $machine; process = $PID; startedAt = (Get-Date).ToString('o'); endedAt = ''
    state = 'running'; log = $traceFile
    steps = [object[]]@(foreach ($id in @('security', 'health', 'network', 'rules', 'report')) { [ordered]@{ id = $id; state = 'waiting'; at = ''; seconds = 0 } })
}
function Set-Progress {
    # Step 0 is the scan as a whole.
    param([int]$Step, [ValidateSet('running', 'done', 'failed')][string]$State)
    if (-not $env:KIVIGI_PROGRESS_FILE) { return }
    try {
        $now = Get-Date
        if ($Step -eq 0) { $progress.state = $State; if ($State -ne 'running') { $progress.endedAt = $now.ToString('o') } }
        else {
            $s = $progress.steps[$Step - 1]
            if ($State -eq 'running') { $s.at = $now.ToString('o') } elseif ($s.at) { $s.seconds = [int]($now - [datetime]$s.at).TotalSeconds }
            $s.state = $State
        }
        [System.IO.File]::WriteAllText($env:KIVIGI_PROGRESS_FILE, ($progress | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Verbose "$_" }
}
Set-Progress 0 'running'

# What this PC is made of and what is connected to it, now. It is kept beside the
# scan for the window, and takes no part in the verdicts or the report.
$hardware = $null
try {
    Import-Module (Join-Path $scriptsDir 'Core\Kivigi-Hardware.psm1') -DisableNameChecking -ErrorAction Stop
    $hardware = Get-Hardware -Root $usbRoot
} catch { Write-Verbose "$_" }

# ==============================================================
# BANNER
# ==============================================================
$W = 72
Write-Host ''
Write-Host ('=' * $W) -ForegroundColor Cyan
Write-Host ('  ' + (L 'anssiReport.banner' 'KIVIGI -- ANSSI REPORT')) -ForegroundColor White
Write-Host ('=' * $W) -ForegroundColor Cyan
Write-Host ('  ' + (L 'anssiReport.intro' 'Read-only: nothing is changed on {machine}.' @{ machine = $machine }))

$isAdmin = $false
try { $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { }
if (-not $isAdmin) {
    Write-Host ('  [!] ' + (L 'anssiReport.notAdmin' 'Not running as administrator: encryption, accounts and audit policy cannot be read, and their rules will be reported as not verified.')) -ForegroundColor Yellow
}

if ($AskClient -and -not $Client) {
    Write-Host ''
    try { $Client = "$(Read-Host ('  ' + (L 'anssiReport.askClient' 'Customer organisation (Enter to leave blank)')))".Trim() } catch { $Client = '' }
}
if ($AskClient -and -not $Anonymize) {
    # Enter means no: a file made to leave the customer is asked for, never assumed.
    try { $Anonymize = ("$(Read-Host ('  ' + (L 'anssiReport.askAnonymise' 'Also write an anonymised version to share? [y/N]')))".Trim() -match '^(y|yes|o|oui)$') } catch { $Anonymize = $false }
}
if (-not $FleetStore) {
    # One history per customer, so that a dashboard never shows one customer
    # the machines of another.
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'Fleet\Kivigi-FleetStore.psm1') -DisableNameChecking
    $FleetStore = Join-Path $reportsDir (Get-FleetStoreFolderName -Client $Client)
}
$FleetStore = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($FleetStore)

# ==============================================================
# 1. COLLECTION
# ==============================================================
$steps = @(
    @{ Prefix = 'SecurityScan'; Path = 'Security\Invoke-SecurityScan.ps1';   Name = (L 'anssiReport.engine.security' 'Security Scan') }
    @{ Prefix = 'PCHealth';     Path = 'Diagnostics\Invoke-PCHealth.ps1';    Name = (L 'anssiReport.engine.health' 'PC Health') }
    @{ Prefix = 'NetRepair';    Path = 'Network\Invoke-NetRepair.ps1';       Name = (L 'anssiReport.engine.network' 'Network diagnostic') }
)
Write-Host ''
Write-Host ('  ' + (L 'anssiReport.step.collect' '1/3  Collecting')) -ForegroundColor White
$missing = @(); $at = 0
foreach ($s in $steps) {
    $at++; Set-Progress $at 'running'
    $before = Get-RecentLog -Prefix $s.Prefix
    if ($before -and -not $Refresh) {
        $age = ((Get-Date) - $before.LastWriteTime).TotalHours
        if ($age -le $MaxAgeHours) {
            Write-Host ('  [OK] ' + (L 'anssiReport.reused' '{name}: result of {date} reused' @{ name = $s.Name; date = $before.LastWriteTime.ToString('yyyy-MM-dd HH:mm') })) -ForegroundColor Green
            Set-Progress $at 'done'
            continue
        }
    }
    Write-Host ('  [..] ' + (L 'anssiReport.running' '{name}: running...' @{ name = $s.Name })) -ForegroundColor Cyan
    $started = Get-Date
    $r = Invoke-Step -Path (Join-Path $scriptsDir $s.Path) -Environment @{ KIVIGI_CONSOLE_LANGUAGE = 'en'; KIVIGI_REPORT_LANGUAGE = $reportLanguage }
    Add-Trace -Title $s.Prefix -Text $r.Text
    $after = Get-RecentLog -Prefix $s.Prefix
    $isNew = $after -and ((-not $before) -or ($after.Name -ne $before.Name))
    Set-Progress $at $(if ($isNew) { 'done' } else { 'failed' })
    if ($isNew) {
        Write-Host ('  [OK] ' + (L 'anssiReport.collected' '{name}: done in {sec} s' @{ name = $s.Name; sec = [int]((Get-Date) - $started).TotalSeconds })) -ForegroundColor Green
    } elseif ($after) {
        # The provenance page of the report prints the date of each source.
        Write-Host ('  [!] ' + (L 'anssiReport.stale' '{name}: no new result, the one of {date} is used' @{ name = $s.Name; date = $after.LastWriteTime.ToString('yyyy-MM-dd HH:mm') })) -ForegroundColor Yellow
    } else {
        $missing += $s.Name
        Write-Host ('  [X] ' + (L 'anssiReport.failed' '{name}: no result. Its rules will be reported as not verified.' @{ name = $s.Name })) -ForegroundColor Red
    }
}
if ($missing.Count -eq $steps.Count) {
    Write-Host ''
    Write-Host ('  [X] ' + (L 'anssiReport.nothing' 'No engine produced a result, so no report was written. Details: {path}' @{ path = $traceFile })) -ForegroundColor Red
    Set-Progress 0 'failed'
    exit 1
}

# ==============================================================
# 2. EVALUATION
# ==============================================================
Write-Host ''
Write-Host ('  ' + (L 'anssiReport.step.evaluate' '2/3  Evaluating the 42 rules')) -ForegroundColor White
Set-Progress 4 'running'
$dataFile = Join-Path $reportsDir 'report-data.json'
$stamp = (Get-Date).AddSeconds(-2)
$buildArgs = @('-OutputFile', (ConvertTo-Argument $dataFile), '-FleetStore', (ConvertTo-Argument $FleetStore))
if ($Client) { $buildArgs += @('-ClientOrganisation', (ConvertTo-Argument $Client)) }
$r = Invoke-Step -Path (Join-Path $scriptDir 'Build-ANSSIData.ps1') -Arguments $buildArgs
Add-Trace -Title 'Build-ANSSIData' -Text $r.Text
$data = $null
if ((Test-Path -LiteralPath $dataFile) -and ((Get-Item -LiteralPath $dataFile).LastWriteTime -ge $stamp)) {
    try { $data = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
}
if (-not $data) {
    Write-Host ('  [X] ' + (L 'anssiReport.evalFailed' 'The evaluation failed. Details: {path}' @{ path = $traceFile })) -ForegroundColor Red
    Set-Progress 4 'failed'; Set-Progress 0 'failed'
    exit 1
}
Set-Progress 4 'done'
if ($hardware) {
    try { $null = Save-HardwareRecord -Record $hardware -Store $FleetStore -DataFile $dataFile }
    catch { Add-Trace -Title 'Hardware record' -Text $_.Exception.Message }
}
# The four figures of the report, in its order. The data keeps three: a defect is
# one of its partial rules.
$defects = 0
foreach ($m in @($data.ModuleDetails)) {
    foreach ($rule in @($m.Rules)) { if ("$($rule.Status)" -eq 'pv' -and "$($rule.FindingClass)" -eq 'defect') { $defects++ } }
}
Write-Host ('  [OK] ' + (L 'anssiReport.counts' 'Defects: {df} | To complete: {pv} | Verified: {cv} | Out of scope: {hp}' @{ df = $defects; pv = ([int]$data.Summary.CountPV - $defects); cv = $data.Summary.CountCV; hp = $data.Summary.CountHP })) -ForegroundColor Green

# ==============================================================
# 3. REPORT
# ==============================================================
Write-Host ''
Write-Host ('  ' + (L 'anssiReport.step.render' '3/3  Writing the report')) -ForegroundColor White
Set-Progress 5 'running'
$renderArgs = @('-DataFile', (ConvertTo-Argument $dataFile), '-OutputDir', (ConvertTo-Argument $OutputDir),
    '-FleetStore', (ConvertTo-Argument $FleetStore), '-Language', $reportLanguage, '-NoOpen')
if ($NoPdf) { $renderArgs += '-NoPdf' }
$stamp = (Get-Date).AddSeconds(-2)
$r = Invoke-Step -Path (Join-Path $scriptDir 'Invoke-ANSSIDiagnostic-POC.ps1') -Arguments $renderArgs
Add-Trace -Title 'Invoke-ANSSIDiagnostic-POC' -Text $r.Text

# The PDF takes a suffix when the previous one is open in a reader.
$made = @(Get-ChildItem -LiteralPath $OutputDir -Filter "$($data.Report.Id)*" -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $stamp } | Sort-Object LastWriteTime -Descending)
# The command guide has the name of the report and a suffix of its own.
$guides = @($made | Where-Object { $_.BaseName -match "^$([regex]::Escape("$($data.Report.Id)"))-guide" })
$made = @($made | Where-Object { $guides -notcontains $_ })
$html = @($made | Where-Object { $_.Extension -eq '.html' }) | Select-Object -First 1
$pdf  = @($made | Where-Object { $_.Extension -eq '.pdf' }) | Select-Object -First 1
if (-not $html) {
    Write-Host ('  [X] ' + (L 'anssiReport.renderFailed' 'The report could not be written. Details: {path}' @{ path = $traceFile })) -ForegroundColor Red
    Set-Progress 5 'failed'; Set-Progress 0 'failed'
    exit 1
}
if ($pdf) {
    Write-Host ('  [OK] PDF  : ' + $pdf.FullName) -ForegroundColor Green
} elseif (-not $NoPdf) {
    Write-Host ('  [!] ' + (L 'anssiReport.noPdf' 'No PDF: neither Edge nor Chrome could print it. Open the HTML and print it to PDF. Details: {path}' @{ path = $traceFile })) -ForegroundColor Yellow
}
Write-Host ('  [OK] HTML : ' + $html.FullName) -ForegroundColor Green
foreach ($ext in @('.pdf', '.html')) {
    $g = @($guides | Where-Object { $_.Extension -eq $ext }) | Select-Object -First 1
    if ($g) { Write-Host ('  [OK] ' + (L 'anssiReport.guide' 'Command guide: {path}' @{ path = $g.FullName })) -ForegroundColor Green }
}
$commands = @($made | Where-Object { $_.Extension -eq '.txt' }) | Select-Object -First 1
if ($commands) { Write-Host ('  [OK] ' + (L 'anssiReport.commands' 'Commands as text: {path}' @{ path = $commands.FullName })) -ForegroundColor Green }

# The version to share: drawn from the same data, in a folder of its own.
$shareFailed = $false
if ($Anonymize) {
    $shareDir = Join-Path $OutputDir 'Anonymised'
    $labelFile = Join-Path $reportsDir 'report-labels.json'
    $shareArgs = @('-DataFile', (ConvertTo-Argument $dataFile), '-OutputDir', (ConvertTo-Argument $shareDir),
        '-FleetStore', (ConvertTo-Argument $FleetStore), '-LabelFile', (ConvertTo-Argument $labelFile), '-Language', $reportLanguage, '-NoOpen', '-Anonymize')
    if ($NoPdf) { $shareArgs += '-NoPdf' }
    $stamp = (Get-Date).AddSeconds(-2)
    $r = Invoke-Step -Path (Join-Path $scriptDir 'Invoke-ANSSIDiagnostic-POC.ps1') -Arguments $shareArgs
    Add-Trace -Title 'Invoke-ANSSIDiagnostic-POC -Anonymize' -Text $r.Text
    $shared = @(Get-ChildItem -LiteralPath $shareDir -Filter 'KVG-*-ANON-*' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $stamp } | Sort-Object Extension -Descending)
    Write-Host ''
    if ($shared.Count -gt 0) {
        foreach ($f in $shared) { Write-Host ('  [OK] ' + (L 'anssiReport.anonymised' 'Anonymised version, to share: {path}' @{ path = $f.FullName })) -ForegroundColor Green }
        Write-Host ('  [!] ' + (L 'anssiReport.labels' 'Do not send {path}: it says which workstation is A, B or C.' @{ path = $labelFile })) -ForegroundColor Yellow
    } else {
        $shareFailed = $true
        Write-Host ('  [X] ' + (L 'anssiReport.anonymiseFailed' 'The anonymised version was not written. The full report is complete. Details: {path}' @{ path = $traceFile })) -ForegroundColor Red
    }
}

# The three findings a manager reads first.
$top = @(@($data.TopFindings) | Where-Object { $_.RuleId })
if ($top.Count -gt 0) {
    Write-Host ''
    Write-Host ('  ' + (L 'anssiReport.top' 'To deal with first')) -ForegroundColor White
    foreach ($t in $top) { Write-Host ('   - {0}' -f "$($t.RuleNote.$reportLanguage)") }
}
Write-Host ''
Write-Host ('  ' + (L 'anssiReport.history' 'Scan history: {path}' @{ path = $FleetStore })) -ForegroundColor DarkGray

Set-Progress 5 'done'; Set-Progress 0 'done'
if (-not $NoOpen) {
    $target = $html.FullName
    if ($pdf) { $target = $pdf.FullName }
    try { Start-Process -FilePath $target } catch { Write-Host "  $target" }
}
if ($shareFailed) { exit 2 }
exit 0
