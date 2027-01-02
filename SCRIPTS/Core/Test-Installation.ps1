#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Verify a Kivigi deployment before trusting it in the field (6.4-D17).

.DESCRIPTION
    Checks that this stick is complete and usable: PowerShell version, directory
    layout, required scripts, configuration, execution policy, blocked files and
    file encoding.

    WHY THIS EXISTS

    A USB toolkit gets copied. Technician to technician, folder to folder, and
    through tools that helpfully rewrite text file encodings on the way. A copy
    that lost its CONFIG directory, or had its French locale bundle re-encoded,
    or arrived with every file marked blocked by Windows, looks identical to a
    good one until it fails in front of a customer.

    This turns "it looks fine" into an answer. It changes nothing and needs no
    Administrator rights.

    SEVERITY

      FAIL  the deployment is broken; fix before use
      WARN  usable, but something will surprise you
      OK    verified

    Exit code is 1 if any FAIL, otherwise 0, so it can gate a deployment script.

.PARAMETER Root
    Deployment root. Defaults to two levels above this script.

.PARAMETER Quiet
    Suppress per-check output; print the summary only.

.EXAMPLE
    E:\SCRIPTS\Core\Test-Installation.ps1

.NOTES
    Kivigi - Phase 6, Stream 6.4 - D17
    PS 5.1. ASCII source. Read-only. No elevation required.

    TEST SEAM: when the environment variable KIVIGI_SELFTEST_ASSUME_ELEVATED
    is exactly '1', the Elevation check is not made. Its line then says so and
    names the variable, so the seam cannot hide anything from the reader. It
    exists for tests\audit\Audit-SelfTest.Tests.ps1, whose verdict assertions
    must not depend on whether the developer's shell is elevated. No shipped
    script sets it (audited).
#>

[CmdletBinding()]
param(
    [string]$Root = '',
    [switch]$Quiet
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Continue'

if ($Root -eq '') {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}

# ============================================================
# CONSOLE LANGUAGE (7.2f)
# ============================================================
# The banner and the verdict come from CONFIG\lang through L. Check areas,
# messages and the OK/WARN/FAIL counts stay English on purpose: they are what
# support asks for and what Audit-SelfTest reads. This script also checks
# the bundles; when one is missing or broken, L falls back to English. Run from the launcher, the locale module is already loaded with
# the operator's language; re-importing it with -Force would detect the
# language again, so a loaded module is used as it stands.
$script:TiLocaleReady = $false
try {
    if (Get-Module -Name 'Kivigi-Locale') {
        $script:TiLocaleReady = $true
    } else {
        $localeModPath = Join-Path $PSScriptRoot 'Kivigi-Locale.psm1'
        if (Test-Path $localeModPath) {
            Import-Module $localeModPath -DisableNameChecking -ErrorAction Stop
            # KIVIGI_CONSOLE_LANGUAGE wins over every other source, as in the
            # engines: Audit-SelfTest pins it to English to read the verdict.
            $consoleLang = if ($env:KIVIGI_CONSOLE_LANGUAGE) { $env:KIVIGI_CONSOLE_LANGUAGE } else { '' }
            $null = Initialize-Locale -Language $consoleLang -ConfigDir (Join-Path $Root 'CONFIG')
            $script:TiLocaleReady = $true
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
    if ((Test-Path variable:script:TiLocaleReady) -and $script:TiLocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}

$script:Results = @()

function Add-Check {
    param(
        [Parameter(Mandatory)][string]$Area,
        [Parameter(Mandatory)][ValidateSet('OK','WARN','FAIL')][string]$Status,
        [Parameter(Mandatory)][string]$Message,
        [string]$Fix = ''
    )
    $script:Results += [PSCustomObject]@{
        Area = $Area; Status = $Status; Message = $Message; Fix = $Fix
    }
    if (-not $Quiet) {
        $colour = switch ($Status) { 'OK' {'Green'} 'WARN' {'Yellow'} 'FAIL' {'Red'} }
        Write-Host ("  [{0,-4}] {1,-22} {2}" -f $Status, $Area, $Message) -ForegroundColor $colour
        if ($Fix -and $Status -ne 'OK') {
            Write-Host ("         -> {0}" -f $Fix) -ForegroundColor DarkGray
        }
    }
}

if (-not $Quiet) {
    Write-Host ''
    Write-Host ('=' * 74) -ForegroundColor Cyan
    Write-Host ('  ' + (L 'testInstall.title' 'KIVIGI -- INSTALLATION SELF-TEST')) -ForegroundColor White
    Write-Host ('=' * 74) -ForegroundColor Cyan
    Write-Host ('  ' + (L 'testInstall.root' 'Root : {path}' @{ path = $Root }))
    Write-Host ('  ' + (L 'testInstall.host' 'Host : {hostname}' @{ hostname = $env:COMPUTERNAME }))
    Write-Host ('  ' + (L 'testInstall.date' 'Date : {date}' @{ date = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') }))
    Write-Host ''
}

# --------------------------------------------------------------------------
# 1. Runtime
# --------------------------------------------------------------------------
$psv = $PSVersionTable.PSVersion
if ($psv.Major -ge 5) {
    Add-Check 'PowerShell' 'OK' ("version {0}" -f $psv)
} else {
    Add-Check 'PowerShell' 'FAIL' ("version {0}; 5.1 or later required" -f $psv) `
              'Windows 10 and 11 ship 5.1. This machine predates that or has it disabled.'
}

# 64-bit matters: some probes query providers absent from the 32-bit host.
if ([Environment]::Is64BitProcess) {
    Add-Check 'Process architecture' 'OK' '64-bit'
} else {
    Add-Check 'Process architecture' 'WARN' '32-bit PowerShell on a 64-bit OS' `
              'Some hardware probes return nothing here. Use the 64-bit console.'
}

$policy = Get-ExecutionPolicy
if ($policy -in @('Restricted','AllSigned')) {
    Add-Check 'Execution policy' 'WARN' ("{0} blocks unsigned scripts" -f $policy) `
              'Launch with: powershell.exe -ExecutionPolicy Bypass -File <script>'
} else {
    Add-Check 'Execution policy' 'OK' ("{0}" -f $policy)
}

$isAdmin = $false
$elevationAssumed = ($env:KIVIGI_SELFTEST_ASSUME_ELEVATED -eq '1')
if ($elevationAssumed) {
    # Test harness only; see TEST SEAM in the help block. Reported as checked
    # by nobody, in the line itself, rather than silently passed.
    Add-Check 'Elevation' 'OK' 'not checked: KIVIGI_SELFTEST_ASSUME_ELEVATED=1 (test harness only)'
} else {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $isAdmin = ([Security.Principal.WindowsPrincipal]$id).IsInRole(
                    [Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { $isAdmin = $false }

    if ($isAdmin) {
        Add-Check 'Elevation' 'OK' 'running as Administrator'
    } else {
        # Not a failure: the self-test itself needs nothing. But a technician who
        # runs the diagnostics unelevated gets empty reports and no explanation.
        Add-Check 'Elevation' 'WARN' 'not elevated' `
                  'Diagnostics will return incomplete data. Re-launch as Administrator before use.'
    }
}

if (Test-Path 'X:\Windows\System32\wpeinit.exe') {
    Add-Check 'Environment' 'OK' 'WinPE detected; probes will degrade as designed'
}

# --------------------------------------------------------------------------
# 2. Layout
# --------------------------------------------------------------------------
# Three tiers, because a warning that fires on a healthy deployment teaches the
# reader to ignore warnings -- and then they miss a real one.
#
#   required   absent means the deployment is broken
#   featured   absent means a capability is missing; worth a WARN
#   payload    absent is normal; carrying driver bundles or ISOs is a choice
$required = @('SCRIPTS','CONFIG','DOCS')
$featured = @('TOOLS','PLAYBOOKS')
$payload  = @('DRIVERS','ISOs')
$onDemand = @('REPORTS','LOGS')

foreach ($d in $required) {
    if (Test-Path -LiteralPath (Join-Path $Root $d)) {
        Add-Check 'Layout' 'OK' ("{0}\ present" -f $d)
    } else {
        Add-Check 'Layout' 'FAIL' ("{0}\ missing" -f $d) `
                  'Deployment is incomplete. Re-extract from the release zip.'
    }
}

# Every tier below reports BOTH branches. They previously reported only the
# absent one, which meant the self-test grew quieter as the deployment got more
# complete: a correct stick with DRIVERS, REPORTS and LOGS in place printed
# three fewer lines than a bare one, and TOOLS and PLAYBOOKS -- the two whose
# absence is a warning -- were never confirmed present at all.
#
# An operator reading sixteen OKs has no way to know whether the seventeenth
# check passed or never ran. The roster must be fixed at nine layout lines so
# that a missing line is visible as a missing line.

foreach ($d in $featured) {
    if (Test-Path -LiteralPath (Join-Path $Root $d)) {
        Add-Check 'Layout' 'OK' ("{0}\ present" -f $d)
    } else {
        $why = if ($d -eq 'TOOLS') { 'The portable tools menu will be empty.' }
               else                { 'Workflow and remediation playbooks will be unavailable.' }
        Add-Check 'Layout' 'WARN' ("{0}\ absent" -f $d) $why
    }
}

foreach ($d in $payload) {
    if (Test-Path -LiteralPath (Join-Path $Root $d)) {
        Add-Check 'Layout' 'OK' ("{0}\ present; optional payload" -f $d)
    } else {
        Add-Check 'Layout' 'OK' ("{0}\ absent; optional payload, not required" -f $d)
    }
}

foreach ($d in $onDemand) {
    if (Test-Path -LiteralPath (Join-Path $Root $d)) {
        Add-Check 'Layout' 'OK' ("{0}\ present" -f $d)
    } else {
        Add-Check 'Layout' 'OK' ("{0}\ absent; created on first run" -f $d)
    }
}

# --------------------------------------------------------------------------
# 3. Core scripts
# --------------------------------------------------------------------------
$core = @(
    'SCRIPTS\Kivigi-Launcher.ps1',
    'SCRIPTS\Core\Invoke-ComplianceDiff.ps1',
    'SCRIPTS\Compliance\Build-ANSSIData.ps1',
    'SCRIPTS\Core\Utils.psm1',
    'SCRIPTS\Core\Logger.psm1',
    'SCRIPTS\Core\Kivigi-Locale.psm1',
    'SCRIPTS\Core\Kivigi-Manifest.psm1',
    'SCRIPTS\Core\Kivigi-Window.ps1',
    'SCRIPTS\Core\Kivigi-WindowModel.psm1',
    'SCRIPTS\Core\Kivigi-Hardware.psm1',
    'SCRIPTS\Templates\kivigi-window.xaml',
    'SCRIPTS\Templates\kivigi-machine.xaml',
    'SCRIPTS\Core\Kivigi-WindowScene.ps1',
    'SCRIPTS\Core\Kivigi-WindowPart.ps1',
    'SCRIPTS\Core\Kivigi-WindowScan.ps1',
    'SCRIPTS\Templates\anssi-diagnostic.html',
    'SCRIPTS\Templates\fleet-dashboard.html',
    'SCRIPTS\Compliance\Kivigi-ReportKit.ps1'
)

$missingCore = @()
foreach ($rel in $core) {
    if (-not (Test-Path -LiteralPath (Join-Path $Root $rel))) { $missingCore += $rel }
}
if ($missingCore.Count -eq 0) {
    Add-Check 'Core scripts' 'OK' ("all {0} present" -f $core.Count)
} else {
    Add-Check 'Core scripts' 'FAIL' ("{0} missing" -f $missingCore.Count) `
              ("Missing: " + ($missingCore -join ', '))
}

# --------------------------------------------------------------------------
# 4. Locale bundles
# --------------------------------------------------------------------------
# The bundles are UTF-8 WITH BOM by design and hold literal accented French. A
# copy tool that stripped the BOM or transcoded the file produces a report full
# of mojibake, which is the single most visible way a bad copy shows itself to
# a customer.
foreach ($lang in @('fr','en')) {
    $p = Join-Path $Root ("CONFIG\lang\{0}.json" -f $lang)
    if (-not (Test-Path -LiteralPath $p)) {
        Add-Check 'Locale bundle' 'FAIL' ("{0}.json missing" -f $lang) `
                  'Reports cannot render. Re-extract from the release zip.'
        continue
    }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($p)
        $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        $null = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json

        if ($lang -eq 'fr' -and -not $hasBom) {
            Add-Check 'Locale bundle' 'WARN' 'fr.json has lost its UTF-8 BOM' `
                      'Accented characters may render incorrectly. Re-extract from the release zip.'
        } else {
            Add-Check 'Locale bundle' 'OK' ("{0}.json parses" -f $lang)
        }
    } catch {
        Add-Check 'Locale bundle' 'FAIL' ("{0}.json does not parse" -f $lang) `
                  'The file was corrupted in transit. Re-extract from the release zip.'
    }
}

# --------------------------------------------------------------------------
# 5. Configuration
# --------------------------------------------------------------------------
$cfgCandidates = @('technician.json','Kivigi.config.json','kivigi.json','config.json')
$cfgFound = $null
foreach ($name in $cfgCandidates) {
    $p = Join-Path $Root ("CONFIG\{0}" -f $name)
    if (Test-Path -LiteralPath $p) { $cfgFound = $p; break }
}

$hasKey = $false

if (-not $cfgFound) {
    # Absent is a supported state, not a caveat. INSTALL.md says configuration
    # is optional and the toolkit falls back to defaults, so warning here would
    # downgrade every freshly extracted release to "usable, with caveats" --
    # the same warning-fatigue defect that the tiered directory check exists to
    # avoid. A warning every customer sees on a healthy stick teaches them to
    # ignore warnings, and then they miss a real one.
    Add-Check 'Configuration' 'OK' 'no technician.json; reports will use defaults'
} else {
    try {
        $cfg = Get-Content -LiteralPath $cfgFound -Raw -Encoding UTF8 | ConvertFrom-Json
        Add-Check 'Configuration' 'OK' ("{0} parses" -f (Split-Path $cfgFound -Leaf))

        $names = @($cfg.PSObject.Properties.Name)
        foreach ($a in @('AnthropicApiKey','AnthropicKey','ApiKey','ClaudeApiKey')) {
            if ($names -contains $a -and $cfg.$a) { $hasKey = $true; break }
        }
    } catch {
        Add-Check 'Configuration' 'FAIL' ("{0} does not parse as JSON" -f (Split-Path $cfgFound -Leaf)) `
                  'Fix the syntax, or delete the file to fall back to defaults.'
    }
}

# Reported unconditionally. This check previously sat inside the else branch,
# so a stick with no config file printed no AI line at all -- even with
# ANTHROPIC_API_KEY set, which is an independent source the file does not
# govern. A check that silently does not run is worse than one that reports
# the wrong thing, because nothing on screen says it was skipped.
if ($hasKey -or $env:ANTHROPIC_API_KEY) {
    # Deliberately does not print, log or validate the key itself.
    Add-Check 'AI configuration' 'OK' 'API key present; AI features available'
} else {
    Add-Check 'AI configuration' 'OK' 'no API key; AI features off, local paths used'
}

# --------------------------------------------------------------------------
# 6. Blocked files
# --------------------------------------------------------------------------
# Windows marks files that came from the internet, and the mark survives a copy
# to USB. A stick full of blocked scripts fails with an error that names the
# execution policy, sending the technician down the wrong path entirely.
# The mark is an NTFS alternate data stream. exFAT and FAT32 -- the formats a
# technician's stick is most likely to be -- cannot carry one, so the check is
# not merely inapplicable there, it is unnecessary: a file on exFAT can never
# be blocked in the first place.
#
# This previously reported nothing at all on those filesystems. The catch set
# $blocked to -1 and no branch handled -1, so the line vanished. A check that
# silently does not run is worse than one that reports the wrong thing: the
# operator reads twenty lines, counts twenty OKs, and never learns that the
# twenty-first was skipped. Same defect class as the AI configuration line
# fixed in PR #43.
$fsFormat = ''
try {
    $qualifier = Split-Path -Qualifier $Root -ErrorAction SilentlyContinue
    if ($qualifier) {
        $fsFormat = (New-Object System.IO.DriveInfo($qualifier + '\')).DriveFormat
    }
} catch { $fsFormat = '' }

$supportsStreams = ($fsFormat -eq 'NTFS' -or $fsFormat -eq 'ReFS')

if ($fsFormat -and -not $supportsStreams) {
    Add-Check 'File blocking' 'OK' ("not applicable on {0}; this filesystem cannot mark a file blocked" -f $fsFormat)
} else {
    $blocked = 0
    try {
        $sample = @(Get-ChildItem -LiteralPath (Join-Path $Root 'SCRIPTS') -Recurse -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Extension -eq '.ps1' -or $_.Extension -eq '.psm1' })
        foreach ($f in $sample) {
            if (Get-Item -LiteralPath $f.FullName -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue) {
                $blocked++
            }
        }
    } catch { $blocked = -1 }

    if ($blocked -gt 0) {
        Add-Check 'File blocking' 'FAIL' ("{0} script(s) marked blocked by Windows" -f $blocked) `
                  ("Run: Get-ChildItem -Path '{0}\SCRIPTS' -Recurse | Unblock-File" -f $Root)
    } elseif ($blocked -eq 0) {
        Add-Check 'File blocking' 'OK' 'no blocked scripts'
    } else {
        # Reached only when enumeration itself failed. Report the gap rather
        # than leaving the roster one line short.
        Add-Check 'File blocking' 'WARN' 'could not be determined on this filesystem' `
                  ("Check manually: Get-ChildItem -Path '{0}\SCRIPTS' -Recurse | Unblock-File" -f $Root)
    }
}

# --------------------------------------------------------------------------
# 7. Licensing
# --------------------------------------------------------------------------
foreach ($f in @('LICENSE','NOTICE')) {
    if (Test-Path -LiteralPath (Join-Path $Root $f)) {
        Add-Check 'Licensing' 'OK' ("{0} present" -f $f)
    } else {
        Add-Check 'Licensing' 'WARN' ("{0} missing" -f $f) `
                  'Redistribution requires it. Re-extract from the release zip.'
    }
}

# --------------------------------------------------------------------------
# 8. Writable output
# --------------------------------------------------------------------------
# A read-only stick produces reports nowhere and says little about why.
$probe = Join-Path $Root ('.kivigi-write-probe-' + [Guid]::NewGuid().ToString('N') + '.tmp')
try {
    Set-Content -LiteralPath $probe -Value 'probe' -ErrorAction Stop
    Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
    Add-Check 'Writable media' 'OK' 'deployment root is writable'
} catch {
    Add-Check 'Writable media' 'WARN' 'deployment root is not writable' `
              'Reports and logs cannot be written here. Use -OutputRoot to redirect them.'
}

# --------------------------------------------------------------------------
# 9. Release manifest (7.3-D2)
# --------------------------------------------------------------------------
# A release carries MANIFEST.json, a SHA-256 for every file it ships. Every
# file matching means the stick is complete and unmodified since the build;
# a difference names the file. A development checkout has no manifest and
# says so without a warning; anything else without one is not a release
# build. Files in a code directory that the release does not ship are what
# extracting over an older version leaves behind.
$manifestMod = Join-Path $Root 'SCRIPTS\Core\Kivigi-Manifest.psm1'
if (-not (Test-Path -LiteralPath $manifestMod)) {
    Add-Check 'Release manifest' 'FAIL' 'Kivigi-Manifest.psm1 missing; the stick cannot be verified' `
              'Re-extract from the release zip.'
} else {
    $mf = $null
    try {
        Import-Module $manifestMod -Force -DisableNameChecking -ErrorAction Stop
        $mf = Test-ReleaseManifest -Root $Root
    } catch {
        Add-Check 'Release manifest' 'FAIL' ("verification failed: {0}" -f $_) 'Re-extract from the release zip.'
    }
    if ($mf) {
        switch ($mf.State) {
            'Verified' {
                Add-Check 'Release manifest' 'OK' ("all {0} files match release v{1}" -f $mf.FileCount, $mf.Product)
            }
            'Modified' {
                $named = @($mf.Changed | ForEach-Object { "changed: $_" }) + @($mf.Missing | ForEach-Object { "missing: $_" })
                $shown = @($named | Select-Object -First 5) -join '; '
                if ($named.Count -gt 5) { $shown += ("; and {0} more" -f ($named.Count - 5)) }
                Add-Check 'Release manifest' 'FAIL' ("{0} changed, {1} missing since release v{2}" -f $mf.Changed.Count, $mf.Missing.Count, $mf.Product) `
                          ($shown + '. Re-extract from the release zip.')
            }
            'Unreadable' {
                Add-Check 'Release manifest' 'FAIL' 'MANIFEST.json cannot be read' 'Re-extract from the release zip.'
            }
            default {
                if (Test-Path -LiteralPath (Join-Path $Root '.git')) {
                    Add-Check 'Release manifest' 'OK' 'development checkout; no manifest expected'
                } else {
                    Add-Check 'Release manifest' 'WARN' 'no MANIFEST.json; this is not a release build' `
                              'Files cannot be verified. Deploy from a release zip.'
                }
            }
        }
        if ($mf.State -eq 'Verified' -or $mf.State -eq 'Modified') {
            if ($mf.Customised.Count -gt 0) {
                Add-Check 'Customised files' 'OK' ("{0} edited by the operator: {1}" -f $mf.Customised.Count, (@($mf.Customised) -join ', '))
            }
            if ($mf.Unexpected.Count -gt 0) {
                $shown = @($mf.Unexpected | Select-Object -First 5) -join ', '
                if ($mf.Unexpected.Count -gt 5) { $shown += (", and {0} more" -f ($mf.Unexpected.Count - 5)) }
                Add-Check 'Stale files' 'WARN' ("{0} file(s) the release does not ship" -f $mf.Unexpected.Count) `
                          ("Left by an older version? " + $shown + '. Delete them, or extract to an empty stick.')
            } else {
                Add-Check 'Stale files' 'OK' 'none'
            }
        }
    }
}

# --------------------------------------------------------------------------
# Summary
# --------------------------------------------------------------------------
$fails = @($script:Results | Where-Object Status -eq 'FAIL')
$warns = @($script:Results | Where-Object Status -eq 'WARN')
$oks   = @($script:Results | Where-Object Status -eq 'OK')

Write-Host ''
Write-Host ('-' * 74) -ForegroundColor DarkGray
Write-Host ("  OK: {0}    WARN: {1}    FAIL: {2}" -f $oks.Count, $warns.Count, $fails.Count)
Write-Host ('-' * 74) -ForegroundColor DarkGray

if ($fails.Count -gt 0) {
    Write-Host ''
    Write-Host ('  ' + (L 'testInstall.notReady' 'NOT READY FOR USE')) -ForegroundColor Red
    Write-Host ('  ' + (L 'testInstall.notReadyHint' 'Resolve the FAIL items above before running against a customer machine.')) -ForegroundColor Red
    Write-Host ''
    exit 1
}

if ($warns.Count -gt 0) {
    Write-Host ''
    Write-Host ('  ' + (L 'testInstall.caveats' 'USABLE, WITH CAVEATS')) -ForegroundColor Yellow
    Write-Host ('  ' + (L 'testInstall.caveatsHint' 'The warnings above will change what you get. Read them before proceeding.')) -ForegroundColor Yellow
    Write-Host ''
    exit 0
}

Write-Host ''
Write-Host ('  ' + (L 'testInstall.ready' 'READY')) -ForegroundColor Green
Write-Host ''
exit 0
