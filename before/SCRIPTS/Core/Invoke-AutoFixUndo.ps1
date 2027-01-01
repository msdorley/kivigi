#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - Undo AutoFix changes on this PC.
.DESCRIPTION
    AutoFix and AutoFix Plan write the previous state of each setting to
    REPORTS\Undo before they change it. This tool puts that state back,
    including "the setting did not exist", and reads the PC again to confirm.

    It changes nothing, and says why, when:
      - there is no record, or the record is damaged or was modified;
      - the record belongs to another PC;
      - a setting was changed again after AutoFix.

.PARAMETER Record
    The record to use. Default: the newest record of this PC that still has
    something to undo.
.PARAMETER FixId
    Undo only these fixes (for example SEC-005). Default: all of the record.
.PARAMETER List
    Show what would be undone, and change nothing.

.EXAMPLE
    PS> .\Invoke-AutoFixUndo.ps1 -List
    Show the last AutoFix session of this PC and what undoing it would do.
.EXAMPLE
    PS> .\Invoke-AutoFixUndo.ps1 -FixId SEC-005
    Undo one fix, after a confirmation.

.NOTES
    Exit code: 0 everything asked for is back as it was (or only listed),
    1 something could not be undone or confirmed, 2 refused, nothing changed.
#>
[CmdletBinding()]
param(
    [string]$Record = '',
    [string[]]$FixId = @(),
    [switch]$List
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Continue'

$ScriptRoot  = $PSScriptRoot
$ProjectRoot = Split-Path (Split-Path $ScriptRoot -Parent) -Parent
$ConfigPath  = Join-Path $ProjectRoot 'CONFIG'
$UndoPath    = Join-Path (Join-Path $ProjectRoot 'REPORTS') 'Undo'

# Run from the launcher, the locale module is already loaded with the
# operator's language, so a loaded module is used as it stands.
try {
    if (-not (Get-Module -Name 'Kivigi-Locale')) {
        Import-Module (Join-Path $ScriptRoot 'Kivigi-Locale.psm1') -DisableNameChecking -ErrorAction Stop
        $null = Initialize-Locale -ConfigDir $ConfigPath
    }
} catch {
    Write-Host "  [WARN] Locale module unavailable, using English: $_" -ForegroundColor Yellow
}
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

Import-Module (Join-Path $ScriptRoot 'Kivigi-ChangeJournal.psm1') -Force -DisableNameChecking -ErrorAction Stop

function L {
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = $Default
    if (Get-Command Get-LocaleString -ErrorAction SilentlyContinue) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) { foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) } }
    return $text
}

function Write-Refusal {
    param([string]$Text)
    Write-Host ('  [FAIL] ' + $Text) -ForegroundColor Red
    Write-Host ('         ' + (L 'autoFixUndo.nothingChanged' 'Nothing was changed on this PC.')) -ForegroundColor Yellow
    Write-Host ''
}

function Write-EntryPlan {
    param($Plan)
    foreach ($line in $Plan.Lines) {
        if ($line.Action -eq 'None') { continue }
        $name = @($line.Target.Name, $line.Target.Kind | Where-Object { $_ })[0]
        Write-Host ('           ' + (L 'autoFixUndo.beforeNow' '{name}: before AutoFix {before}, now {now}' @{ name = $name; before = $line.BeforeText; now = $line.NowText })) -ForegroundColor Gray
    }
}

Write-Host ''
Write-Host ('=' * 64) -ForegroundColor Cyan
Write-Host ('  ' + (L 'autoFixUndo.title' 'KIVIGI -- UNDO AUTOFIX CHANGES')) -ForegroundColor Cyan
Write-Host ('=' * 64) -ForegroundColor Cyan
Write-Host ''

# ------------------------------------------------------------
# Which PC, which record
# ------------------------------------------------------------
try { $machine = Get-PcIdentity }
catch {
    Write-Refusal (L 'autoFixUndo.noIdentity' 'This PC could not be identified, so no record can be matched to it: {message}' @{ message = $_.Exception.Message })
    exit 2
}

if ($Record) {
    $Record = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Record)
    $info = Get-ChangeRecordInfo -Path $Record -Machine $machine
} else {
    $all  = @(Get-ChangeRecord -Folder $UndoPath -Machine $machine)
    # Nobody can tell which PC a damaged record is from, so it is named, not skipped in silence.
    foreach ($bad in @($all | Where-Object { $_.State -eq 'Damaged' })) { Write-Host ('  [WARN] ' + $bad.Message) -ForegroundColor Yellow }
    $info = @($all | Where-Object { $_.State -eq 'Pending' }) | Select-Object -First 1
    if (-not $info) {
        $done   = @($all | Where-Object { $_.State -eq 'Done' })
        $others = @($all | Where-Object { $_.State -eq 'OtherPC' } | ForEach-Object { $_.Computer } | Sort-Object -Unique)
        if ($done.Count -gt 0) {
            Write-Host ('  [OK] ' + (L 'autoFixUndo.nothingLeft' 'Nothing left to undo on this PC.')) -ForegroundColor Green
            Write-Host ''
            exit 0
        }
        if ($others.Count -gt 0) {
            Write-Refusal (L 'autoFixUndo.onlyOthers' 'This stick has no record for this PC. Its records are for: {computers}' @{ computers = ($others -join ', ') })
        } else {
            Write-Refusal (L 'autoFixUndo.noRecord' 'There is no record of AutoFix changes for this PC in {folder}' @{ folder = $UndoPath })
        }
        exit 2
    }
}

if ($info.State -eq 'Damaged') { Write-Refusal $info.Message; exit 2 }
if ($info.State -eq 'OtherPC') {
    Write-Refusal (L 'autoFixUndo.otherPc' 'This record belongs to another PC: {computer}. This PC is {here}.' @{ computer = $info.Computer; here = [Environment]::MachineName })
    exit 2
}

Write-Host ('  ' + (L 'autoFixUndo.session' 'AutoFix session of {date} on {computer}' @{ date = $info.Started; computer = $info.Computer })) -ForegroundColor White
Write-Host ('  ' + (L 'autoFixUndo.recordFile' 'Record: {path}' @{ path = $info.Path })) -ForegroundColor DarkGray
Write-Host ''

# ------------------------------------------------------------
# What undoing would do now, last fix first
# ------------------------------------------------------------
$rules   = Get-FixRuleTable -Path (Join-Path $ScriptRoot 'Invoke-AutoFix.ps1')
$entries = @($info.Record.Entries)
[array]::Reverse($entries)
$FixId = @($FixId | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ })
if ($FixId.Count -gt 0) {
    $unknown = @($FixId | Where-Object { @($entries | ForEach-Object { $_.Id }) -notcontains $_ })
    if ($unknown.Count -gt 0) {
        Write-Refusal (L 'autoFixUndo.notInRecord' 'Not in this record: {ids}' @{ ids = ($unknown -join ', ') })
        exit 2
    }
    $entries = @($entries | Where-Object { $FixId -contains $_.Id })
}

$ready = @(); $problems = 0
foreach ($e in $entries) {
    Write-Host ("  {0}  {1}" -f $e.Id, $e.Name) -ForegroundColor White
    if ($e.Status -eq 'Undone') {
        Write-Host ('    [INFO] ' + (L 'autoFixUndo.alreadyUndone' 'Already undone on {date}.' @{ date = $e.UndoneAt })) -ForegroundColor DarkGray
        continue
    }
    $plan = Get-EntryPlan -Entry $e -Rule $rules[$e.Id]
    switch ($plan.Result) {
        'Ready' {
            Write-Host ('    [INFO] ' + (L 'autoFixUndo.canUndo' 'Can be undone:')) -ForegroundColor Cyan
            Write-EntryPlan $plan
            if ($e.Status -ne 'Applied') { Write-Host ('           ' + (L 'autoFixUndo.unconfirmedFix' 'AutoFix could not confirm this fix, so check that nobody changed this setting since.')) -ForegroundColor Yellow }
            $ready += $e
        }
        'AlreadyBack'  {
            Write-Host ('    [OK] ' + (L 'autoFixUndo.alreadyBack' 'Already as it was before AutoFix.')) -ForegroundColor Green
            $ready += $e
        }
        'ChangedSince' {
            $problems++
            Write-Host ('    [WARN] ' + (L 'autoFixUndo.changedSince' 'Changed again after AutoFix, so Kivigi leaves it alone:')) -ForegroundColor Yellow
            Write-EntryPlan $plan
        }
        'NotUndoable'  {
            if ($FixId.Count -gt 0) { $problems++ }
            Write-Host ('    [INFO] ' + (L 'autoFixUndo.cannotUndo' 'Cannot be undone.') + ' ' + $plan.Message) -ForegroundColor DarkGray
        }
        default {
            $problems++
            Write-Host ('    [FAIL] ' + (L 'autoFixUndo.skipped' 'Left as it is.') + ' ' + $plan.Message) -ForegroundColor Red
        }
    }
}
Write-Host ''
if ($List) { exit 0 }

$toRestore = @($ready | Where-Object { (Get-EntryPlan -Entry $_ -Rule $rules[$_.Id]).Result -eq 'Ready' })
if ($toRestore.Count -eq 0) {
    foreach ($e in $ready) { Set-EntryUndone -Info $info -Entry $e }
    Write-Host ('  [INFO] ' + (L 'autoFixUndo.nothingToDo' 'There is nothing to put back.')) -ForegroundColor Gray
    Write-Host ''
    exit $(if ($problems) { 1 } else { 0 })
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Refusal (L 'autoFixUndo.needAdmin' 'Administrator rights are needed to undo. Open Kivigi as administrator.')
    exit 2
}

Write-Host ('  ' + (L 'autoFixUndo.confirm' 'Put {count} fix(es) back as they were? This removes the protection they added. (Y/N)' @{ count = $toRestore.Count })) -ForegroundColor Yellow
if ("$(Read-Host '  ')".Trim() -notmatch '^[YyOo]') {
    Write-Host ('  ' + (L 'autoFixUndo.nothingChanged' 'Nothing was changed on this PC.')) -ForegroundColor Gray
    Write-Host ''
    exit 0
}
Write-Host ''

# ------------------------------------------------------------
# Undo, then read the PC again
# ------------------------------------------------------------
$restored = 0; $reboot = $false
foreach ($e in $ready) {
    $rule = $rules[$e.Id]
    Write-Host ("  {0}  {1}" -f $e.Id, $e.Name) -ForegroundColor White
    $r = Undo-JournalEntry -Entry $e -Rule $rule
    if ($r.Result -in @('Restored', 'AlreadyBack')) {
        $restored++
        if ($rule.Reboot) { $reboot = $true }
        Write-Host ('    [OK] ' + (L 'autoFixUndo.restored' 'Back as it was before AutoFix. Checked on the PC.')) -ForegroundColor Green
        if ($rule.UndoNote -eq 'Firmware') {
            Write-Host ('    [WARN] ' + (L 'autoFixUndo.firmware' 'Windows may have locked this protection in the firmware (UEFI). If it is still on after the restart, only the Microsoft LSA Protected Process Opt-out tool removes it.')) -ForegroundColor Yellow
        }
        try { Set-EntryUndone -Info $info -Entry $e }
        catch { Write-Host ('    [WARN] ' + (L 'autoFixUndo.notNoted' 'The undo worked but could not be noted in the record: {message}' @{ message = $_.Exception.Message })) -ForegroundColor Yellow }
    } else {
        $problems++
        Write-Host ('    [FAIL] ' + (L 'autoFixUndo.notConfirmed' 'Not confirmed: the PC does not read back as it was.') + ' ' + $r.Message) -ForegroundColor Red
        Write-EntryPlan $r
    }
}

Write-Host ''
Write-Host ('  ' + (L 'autoFixUndo.summary' 'Put back: {restored} | Not put back: {problems}' @{ restored = $restored; problems = $problems })) -ForegroundColor $(if ($problems) { 'Yellow' } else { 'Green' })
if ($reboot) { Write-Host ('  ' + (L 'autoFixUndo.reboot' 'Restart this PC to finish.')) -ForegroundColor Yellow }
Write-Host ''
exit $(if ($problems) { 1 } else { 0 })
