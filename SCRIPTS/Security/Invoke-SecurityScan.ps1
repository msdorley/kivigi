# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - Enterprise Security Posture Engine v1.0
.DESCRIPTION
    15-section deep security analysis: firmware integrity, Defender deep audit,
    ASR rules, identity & access, privilege escalation vectors, persistence
    mechanisms, attack surface, encryption, patch compliance, network security,
    browser security, PowerShell security, compliance scoring, threat indicators,
    and active defense status. Interactive hardening menu. Visual HTML report
    with attack surface heat map and risk matrix.
.NOTES
    Author  : Kivigi
    Version : 1.0
    Requires: PowerShell 5.1, Administrator STRONGLY recommended
    Location: E:\SCRIPTS\Security\Invoke-SecurityScan.ps1
    Rules   : Pure ASCII. Dynamic paths. PS 5.1 only.
#>

#Requires -Version 5.1
# Not Latest: that mode turns every absent registry value into an error, and
# most of the values read here are absent on an ordinary PC. The checks failed
# there, or left the report without a word.
Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Continue'

# ============================================================
# PATH SETUP & MODULES
# ============================================================
$ScriptRoot  = $PSScriptRoot
$ProjectRoot = Split-Path (Split-Path $ScriptRoot -Parent) -Parent
$CorePath    = Join-Path $ProjectRoot 'SCRIPTS\Core'
$ReportsPath = Join-Path $ProjectRoot 'REPORTS'
$LogsPath    = Join-Path $ProjectRoot 'LOGS'
if (-not (Test-Path $ReportsPath)) { New-Item -Path $ReportsPath -ItemType Directory -Force | Out-Null }
if (-not (Test-Path $LogsPath))    { New-Item -Path $LogsPath -ItemType Directory -Force | Out-Null }

$LoggerPath = Join-Path $CorePath 'Logger.psm1'
if (Test-Path $LoggerPath) { Import-Module $LoggerPath -Force -DisableNameChecking }
else { function Write-Log { param([string]$LogEvent,[string]$Detail,[string]$Level='INFO',[switch]$Quiet); if (-not $Quiet) { Write-Host "[$(Get-Date -Format 'HH:mm:ss')] [$Level] $LogEvent - $Detail" } } }
$UtilsPath = Join-Path $CorePath 'Utils.psm1'
if (Test-Path $UtilsPath) { Import-Module $UtilsPath -Force -DisableNameChecking }
# Probes that read the same on every Windows display language.
Import-Module (Join-Path $CorePath 'Kivigi-WindowsProbes.psm1') -Force -DisableNameChecking -ErrorAction Stop

# ============================================================
# CONSOLE LANGUAGE (7.2c)
# ============================================================
# Console text comes from CONFIG\lang through L. Check names, values and
# findings stay English on purpose: they feed the HTML report, the JSON
# sidecar and the compliance evaluators, which match on their wording.
# Run from the launcher, the locale module is already loaded with the
# operator's language; re-importing it with -Force would detect the language
# again, so a loaded module is used as it stands.
$script:SsLocaleReady = $false
try {
    # Invoke-Kivigi runs this engine headless and reads its console output
    # (Grade:, Pass: | Warn: ...). It pins that run to English through
    # KIVIGI_CONSOLE_LANGUAGE, which wins over every other source.
    $consoleLang = if ($env:KIVIGI_CONSOLE_LANGUAGE) { [string]$env:KIVIGI_CONSOLE_LANGUAGE } else { '' }
    if ((Get-Module -Name 'Kivigi-Locale') -and $consoleLang -eq '') {
        $script:SsLocaleReady = $true
    } else {
        $localeModPath = Join-Path $CorePath 'Kivigi-Locale.psm1'
        if (Test-Path $localeModPath) {
            Import-Module $localeModPath -DisableNameChecking -ErrorAction Stop
            $null = Initialize-Locale -Language $consoleLang -ConfigDir (Join-Path $ProjectRoot 'CONFIG')
            $script:SsLocaleReady = $true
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
    if ((Test-Path variable:script:SsLocaleReady) -and $script:SsLocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}

function Get-SeverityLabel {
    # 'Critical', 'Warning' and 'Info' are identifiers in findings, the report
    # and the remediation script. This is only how the menu displays them.
    param([string]$Severity)
    switch ($Severity) {
        'Critical' { return (L 'securityScan.severity.critical' 'CRITICAL') }
        'Warning'  { return (L 'securityScan.severity.warning' 'WARNING') }
        'Info'     { return (L 'securityScan.severity.info' 'INFO') }
        default    { return $Severity.ToUpper() }
    }
}

# ============================================================
# RESULTS ENGINE
# ============================================================
$script:Results    = [System.Collections.ArrayList]::new()
$script:Findings   = [System.Collections.ArrayList]::new()
$script:SectionScores = [System.Collections.ArrayList]::new()
$script:CheckCount = 0
$script:Stopwatch  = [System.Diagnostics.Stopwatch]::StartNew()
$script:IsAdmin    = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Convert-StatusToLogLevel { param([string]$S); switch ($S) { 'Pass' {'OK'} 'Warning' {'WARN'} 'Fail' {'ERROR'} 'Undetermined' {'WARN'} default {'INFO'} } }

function Add-Check {
    param([string]$Category,[string]$Check,[string]$Status,[string]$Value,[string]$Detail)
    $script:CheckCount++
    $null = $script:Results.Add([PSCustomObject]@{Number=$script:CheckCount;Category=$Category;Check=$Check;Status=$Status;Value=$Value;Detail=$Detail})
    $icon = switch ($Status) {'Pass'{'[PASS]'}'Warning'{'[WARN]'}'Fail'{'[FAIL]'}'Undetermined'{'[ -- ]'}default{'[INFO]'}}
    Write-Host "  $icon $Check : $Value" -ForegroundColor $(switch ($Status) {'Pass'{'Green'}'Warning'{'Yellow'}'Fail'{'Red'}'Undetermined'{'DarkYellow'}default{'Cyan'}})
    # The console line is printed above; the log entry is recorded quietly.
    Write-Log -LogEvent "$icon $Check = $Value" -Detail $Detail -Level (Convert-StatusToLogLevel $Status) -Quiet
}

function Add-Finding {
    param([string]$Severity,[string]$Title,[string]$Detail,[string]$Action,[array]$FixCommands,[int]$FixMinutes=5,[string]$CIS='')
    $null = $script:Findings.Add([PSCustomObject]@{Severity=$Severity;Title=$Title;Detail=$Detail;Action=$Action;FixCommands=$FixCommands;FixMinutes=$FixMinutes;CIS=$CIS})
}

function Save-SectionScore {
    param([string]$Section,[string]$Category)
    $catChecks = @($script:Results | Where-Object {$_.Category -eq $Category -and $_.Status -in @('Pass','Warning','Fail')})
    if ($catChecks.Count -eq 0) { return }
    $p = @($catChecks|Where-Object{$_.Status -eq 'Pass'}).Count
    $w = @($catChecks|Where-Object{$_.Status -eq 'Warning'}).Count
    $score = [math]::Round((($p+($w*0.5))/$catChecks.Count)*100,0)
    $null = $script:SectionScores.Add([PSCustomObject]@{Section=$Section;Score=$score;Checks=$catChecks.Count})
}

# ============================================================
# HEADER
# ============================================================
$Hostname  = $env:COMPUTERNAME
$Timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$DateHuman = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

Write-Host ''
Write-Host '============================================================' -ForegroundColor Magenta
Write-Host ('  ' + (L 'securityScan.banner.title' 'Kivigi - Enterprise Security Posture Engine')) -ForegroundColor Magenta
Write-Host ('  ' + (L 'securityScan.banner.host' 'Host: {host} | {date}' @{ host = $Hostname; date = $DateHuman })) -ForegroundColor Gray
if (-not $script:IsAdmin) { Write-Host ('  ' + (L 'securityScan.banner.notAdmin' 'WARNING: Not running as Administrator. Some checks limited.')) -ForegroundColor Yellow }
Write-Host '============================================================' -ForegroundColor Magenta
Write-Host ''

# ============================================================
# [1/15] FIRMWARE & SYSTEM INTEGRITY
# ============================================================
Write-Host ('[1/15] ' + (L 'securityScan.section.firmware' 'Firmware & System Integrity')) -ForegroundColor White

# Secure Boot
try {
    $sb = Confirm-SecureBootUEFI -ErrorAction Stop
    Add-Check -Category 'Firmware' -Check 'Secure Boot' -Status $(if($sb){'Pass'}else{'Fail'}) `
        -Value $(if($sb){'Enabled'}else{'DISABLED'}) -Detail 'UEFI Secure Boot prevents unsigned bootloaders'
    if (-not $sb) {
        Add-Finding -Severity 'Critical' -Title 'Secure Boot DISABLED' `
            -Detail 'System vulnerable to bootkit/rootkit attacks.' `
            -Action 'Enable Secure Boot in BIOS/UEFI firmware settings.' `
            -FixCommands @(@{Desc='Check current Secure Boot state';Cmd='Confirm-SecureBootUEFI'}) -FixMinutes 10 -CIS 'CIS 1.1.1'
    }
} catch { Add-Check -Category 'Firmware' -Check 'Secure Boot' -Status 'Undetermined' -Value 'Cannot query (non-UEFI or not admin)' -Detail $_.Exception.Message }

# TPM
try {
    $tpm = Get-Tpm -ErrorAction Stop
    $tpmReady = $tpm.TpmReady
    $tpmPresent = $tpm.TpmPresent
    $tpmVersion = ''
    try { $tpmWmi = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction Stop; $tpmVersion = $tpmWmi.SpecVersion.Split(',')[0].Trim() } catch {}
    $st = if ($tpmPresent -and $tpmReady) {'Pass'} elseif ($tpmPresent) {'Warning'} else {'Fail'}
    Add-Check -Category 'Firmware' -Check 'TPM' -Status $st `
        -Value "Present: $tpmPresent | Ready: $tpmReady$(if($tpmVersion){" | v$tpmVersion"})" `
        -Detail 'Required for BitLocker, Windows Hello, Credential Guard'
    if (-not $tpmPresent) {
        Add-Finding -Severity 'Critical' -Title 'No TPM detected' -Detail 'BitLocker and Credential Guard require TPM.' `
            -Action 'Enable TPM in BIOS.' -FixCommands @(@{Desc='Check TPM status';Cmd='Get-Tpm | Format-List *'}) -FixMinutes 10 -CIS 'CIS 1.1.2'
    }
} catch { Add-Check -Category 'Firmware' -Check 'TPM' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Virtualization-Based Security (VBS)
try {
    $dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace 'root\Microsoft\Windows\DeviceGuard' -ErrorAction Stop
    $vbsStatus = $dg.VirtualizationBasedSecurityStatus
    $vbsRunning = ($vbsStatus -eq 2)
    $hvciRunning = ($dg.SecurityServicesRunning -contains 1)
    $credGuard = ($dg.SecurityServicesRunning -contains 2)

    Add-Check -Category 'Firmware' -Check 'VBS (Virtualization-Based Security)' -Status $(if($vbsRunning){'Pass'}else{'Warning'}) `
        -Value $(if($vbsRunning){'Running'}else{'Not running'}) -Detail "Status code: $vbsStatus"
    Add-Check -Category 'Firmware' -Check 'HVCI (Memory Integrity)' -Status $(if($hvciRunning){'Pass'}else{'Warning'}) `
        -Value $(if($hvciRunning){'Enabled'}else{'Disabled'}) -Detail 'Hypervisor-enforced Code Integrity'
    Add-Check -Category 'Firmware' -Check 'Credential Guard' -Status $(if($credGuard){'Pass'}else{'Warning'}) `
        -Value $(if($credGuard){'Running'}else{'Not running'}) -Detail 'Protects NTLM hashes and Kerberos tickets'

    if (-not $hvciRunning) {
        Add-Finding -Severity 'Warning' -Title 'HVCI (Memory Integrity) disabled' `
            -Detail 'Kernel-mode code integrity not enforced by hypervisor.' `
            -Action 'Enable via Windows Security > Device Security > Core Isolation.' `
            -FixCommands @(
                @{Desc='Enable HVCI via registry';Cmd="Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -Name 'Enabled' -Value 1 -Type DWord -Force; Write-Host 'HVCI enabled. REBOOT REQUIRED.'"}
            ) -FixMinutes 5 -CIS 'CIS 18.8.5.1'
    }
    if (-not $credGuard) {
        Add-Finding -Severity 'Warning' -Title 'Credential Guard not running' `
            -Detail 'NTLM hash theft and pass-the-hash attacks possible.' `
            -Action 'Enable Credential Guard via Group Policy or registry.' `
            -FixCommands @(
                @{Desc='Check Credential Guard configuration';Cmd="Get-CimInstance -ClassName Win32_DeviceGuard -Namespace 'root\Microsoft\Windows\DeviceGuard' | Select-Object SecurityServicesConfigured, SecurityServicesRunning | Format-List"}
            ) -FixMinutes 15 -CIS 'CIS 18.8.5.2'
    }
} catch { Add-Check -Category 'Firmware' -Check 'VBS/DeviceGuard' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Kernel DMA Protection
try {
    $dmaReg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Kernel DMA Protection' -ErrorAction SilentlyContinue
    $dmaEnabled = if ($dmaReg -and $dmaReg.DeviceEnumerationPolicy -ne $null) { $dmaReg.DeviceEnumerationPolicy -eq 0 } else { $false }
    # Also check via SystemInfo
    $msinfo = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    Add-Check -Category 'Firmware' -Check 'Kernel DMA Protection' -Status $(if($dmaEnabled){'Pass'}else{'Info'}) `
        -Value $(if($dmaEnabled){'Enabled'}else{'Not configured'}) -Detail 'Protects against Thunderbolt DMA attacks'
} catch {}

Save-SectionScore -Section 'Firmware' -Category 'Firmware'

# ============================================================
# [2/15] WINDOWS DEFENDER DEEP AUDIT
# ============================================================
Write-Host ''
Write-Host ('[2/15] ' + (L 'securityScan.section.defender' 'Windows Defender Deep Audit')) -ForegroundColor White

# Another antivirus switches Defender off by design. Without this, a machine
# protected by a third-party product was reported as having no protection.
$script:OtherAntivirus = @()
try {
    $script:OtherAntivirus = @(Get-ActiveAntivirus)
    Add-Check -Category 'Defender' -Check 'Third-Party Antivirus' -Status $(if($script:OtherAntivirus.Count -gt 0){'Pass'}else{'Info'}) `
        -Value $(if($script:OtherAntivirus.Count -gt 0){$script:OtherAntivirus -join ', '}else{'None'}) -Detail 'Running products registered with Windows Security Center'
} catch { Add-Check -Category 'Defender' -Check 'Third-Party Antivirus' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

try {
    $mpStatus = Get-MpComputerStatus -ErrorAction Stop
    $mpPref   = Get-MpPreference -ErrorAction Stop

    # Real-time protection
    $rtOn = $mpStatus.RealTimeProtectionEnabled
    $rtReplaced = (-not $rtOn) -and ($script:OtherAntivirus.Count -gt 0)
    Add-Check -Category 'Defender' -Check 'Real-Time Protection' -Status $(if($rtOn){'Pass'}elseif($rtReplaced){'Info'}else{'Fail'}) `
        -Value $(if($rtOn){'Active'}elseif($rtReplaced){'Replaced by another antivirus'}else{'DISABLED'}) -Detail 'Core antimalware engine'
    if (-not $rtOn -and -not $rtReplaced) {
        Add-Finding -Severity 'Critical' -Title 'Defender Real-Time Protection DISABLED' `
            -Detail 'System has no active antimalware protection.' `
            -Action 'Enable immediately.' -FixCommands @(
                @{Desc='Enable real-time protection';Cmd='Set-MpPreference -DisableRealtimeMonitoring $false; Write-Host "Enabled"'}
            ) -FixMinutes 1 -CIS 'CIS 18.9.47.4.1'
    }

    # Cloud protection
    $cloudOn = $mpStatus.AntivirusEnabled -and (-not $mpPref.DisableBlockAtFirstSeen)
    Add-Check -Category 'Defender' -Check 'Cloud-Delivered Protection' -Status $(if($cloudOn){'Pass'}else{'Warning'}) `
        -Value $(if($cloudOn){'Enabled'}else{'Disabled'}) -Detail 'Cloud intelligence for zero-day detection'

    # Tamper protection
    $tamperOn = $mpStatus.IsTamperProtected
    Add-Check -Category 'Defender' -Check 'Tamper Protection' -Status $(if($tamperOn){'Pass'}else{'Warning'}) `
        -Value $(if($tamperOn){'Active'}else{'Disabled'}) -Detail 'Prevents malware from disabling Defender'
    if (-not $tamperOn) {
        Add-Finding -Severity 'Warning' -Title 'Tamper Protection disabled' `
            -Detail 'Malware can modify Defender settings.' `
            -Action 'Enable in Windows Security > Virus & Threat Protection > Manage Settings.' `
            -FixCommands @(@{Desc='Check tamper protection';Cmd='Get-MpComputerStatus | Select-Object IsTamperProtected, RealTimeProtectionEnabled | Format-List'}) -CIS 'CIS 18.9.47.12'
    }

    # Definitions age
    $defAge = ((Get-Date) - $mpStatus.AntivirusSignatureLastUpdated).Days
    $defSt = if ($rtReplaced){'Info'} elseif ($defAge -le 1){'Pass'} elseif ($defAge -le 7){'Warning'} else {'Fail'}
    Add-Check -Category 'Defender' -Check 'Definition Age' -Status $defSt `
        -Value "$defAge day(s) old ($($mpStatus.AntivirusSignatureLastUpdated.ToString('yyyy-MM-dd')))" `
        -Detail "Version: $($mpStatus.AntivirusSignatureVersion)"
    if ($defAge -gt 7 -and -not $rtReplaced) {
        Add-Finding -Severity 'Critical' -Title "Defender definitions $defAge days old" `
            -Detail 'Antivirus signatures critically outdated.' -Action 'Update signatures.' `
            -FixCommands @(@{Desc='Update signatures';Cmd='Update-MpSignature; Write-Host "Update triggered"'}) -FixMinutes 3 -CIS 'CIS 18.9.47.9'
    }

    # Network protection
    $netProt = $mpPref.EnableNetworkProtection
    $npSt = switch ($netProt) { 1 {'Enabled'} 2 {'Audit'} default {'Disabled'} }
    Add-Check -Category 'Defender' -Check 'Network Protection' -Status $(if($netProt -eq 1){'Pass'}elseif($netProt -eq 2){'Warning'}else{'Warning'}) `
        -Value $npSt -Detail 'Blocks connections to malicious domains'

    # PUA Protection
    $puaMode = $mpPref.PUAProtection
    Add-Check -Category 'Defender' -Check 'PUA Protection' -Status $(if($puaMode -eq 1){'Pass'}else{'Warning'}) `
        -Value $(switch($puaMode){1{'Block'}2{'Audit'}default{'Disabled'}}) -Detail 'Potentially Unwanted Application blocking'

    # Controlled Folder Access
    $cfaMode = $mpPref.EnableControlledFolderAccess
    Add-Check -Category 'Defender' -Check 'Controlled Folder Access' -Status $(if($cfaMode -eq 1){'Pass'}elseif($cfaMode -eq 2){'Warning'}else{'Info'}) `
        -Value $(switch($cfaMode){1{'Enabled'}2{'Audit'}default{'Disabled'}}) -Detail 'Ransomware protection for user folders'

    # Exclusions audit -- in its own try, because it is the last thing in this
    # block and the most likely to throw. When it did, the outer catch reported
    # 'Windows Defender: Cannot query' after seven Defender sub-checks had
    # already passed, telling the reader that Defender's state was unknown when
    # only its exclusion list was. Observed on real hardware, 30/08.
    try {
    # Without elevation Defender answers with a sentence instead of the list.
    if ("$($mpPref.ExclusionPath)" -match '^N/A') { throw 'Administrator rights required.' }
    $exPaths = @($mpPref.ExclusionPath)
    $exProcs = @($mpPref.ExclusionProcess)
    $exExts  = @($mpPref.ExclusionExtension)
    $totalEx = ($exPaths | Where-Object {$_}).Count + ($exProcs | Where-Object {$_}).Count + ($exExts | Where-Object {$_}).Count
    $exSt = if ($totalEx -eq 0){'Pass'} elseif ($totalEx -le 5){'Info'} else {'Warning'}
    Add-Check -Category 'Defender' -Check 'Exclusions' -Status $exSt `
        -Value "$totalEx exclusion(s)" -Detail "Paths: $(($exPaths|Where-Object{$_}).Count) | Processes: $(($exProcs|Where-Object{$_}).Count) | Extensions: $(($exExts|Where-Object{$_}).Count)"
    if ($totalEx -gt 10) {
        Add-Finding -Severity 'Warning' -Title "Excessive Defender exclusions ($totalEx)" `
            -Detail 'Large exclusion lists increase attack surface.' `
            -Action 'Review and remove unnecessary exclusions.' `
            -FixCommands @(@{Desc='List all exclusions';Cmd='Get-MpPreference | Select-Object ExclusionPath, ExclusionProcess, ExclusionExtension | Format-List'})
    }
    } catch {
        Add-Check -Category 'Defender' -Check 'Exclusions' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message
    }
} catch {
    Add-Check -Category 'Defender' -Check 'Windows Defender' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message
}

Save-SectionScore -Section 'Defender' -Category 'Defender'

# ============================================================
# [3/15] ASR RULES (Attack Surface Reduction)
# ============================================================
Write-Host ''
Write-Host ('[3/15] ' + (L 'securityScan.section.asr' 'Attack Surface Reduction Rules')) -ForegroundColor White

$asrRuleNames = @{
    '56a863a9-875e-4185-98a7-b882c64b5ce5' = 'Block abuse of exploited vulnerable signed drivers'
    '7674ba52-37eb-4a4f-a9a1-f0f9a1619a2c' = 'Block Adobe Reader from creating child processes'
    'd4f940ab-401b-4efc-aadc-ad5f3c50688a' = 'Block all Office applications from creating child processes'
    '9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2' = 'Block credential stealing from lsass.exe'
    'be9ba2d9-53ea-4cdc-84e5-9b1eeee46550' = 'Block executable content from email client/webmail'
    '01443614-cd74-433a-b99e-2ecdc07bfc25' = 'Block executable files unless they meet criteria'
    '5beb7efe-fd9a-4556-801d-275e5ffc04cc' = 'Block execution of potentially obfuscated scripts'
    'd3e037e1-3eb8-44c8-a917-57927947596d' = 'Block JavaScript or VBScript from launching downloaded content'
    '3b576869-a4ec-4529-8536-b80a7769e899' = 'Block Office applications from creating executable content'
    '75668c1f-73b5-4cf0-bb93-3ecf5cb7cc84' = 'Block Office applications from injecting code into other processes'
    '26190899-1602-49e8-8b27-eb1d0a1ce869' = 'Block Office communication apps from creating child processes'
    'e6db77e5-3df2-4cf1-b95a-636979351e5b' = 'Block persistence through WMI event subscription'
    'b2b3f03d-6a65-4f7b-a9c7-1c7ef74a9ba4' = 'Block untrusted/unsigned processes from USB'
    '92e97fa1-2edf-4476-bdd6-9dd0b4dddc7b' = 'Block Win32 API calls from Office macros'
    'c1db55ab-c21a-4637-bb3f-a12568109d35' = 'Use advanced protection against ransomware'
}

try {
    $asrIds = @($mpPref.AttackSurfaceReductionRules_Ids)
    $asrActions = @($mpPref.AttackSurfaceReductionRules_Actions)
    $enabledCount = 0; $auditCount = 0; $disabledCount = 0

    foreach ($ruleId in $asrRuleNames.Keys) {
        $idx = -1
        for ($i = 0; $i -lt $asrIds.Count; $i++) {
            if ($asrIds[$i] -eq $ruleId) { $idx = $i; break }
        }
        $action = if ($idx -ge 0 -and $idx -lt $asrActions.Count) { $asrActions[$idx] } else { 0 }
        $actionStr = switch ([int]$action) { 1 {'Block'} 2 {'Audit'} 6 {'Warn'} default {'Not configured'} }

        switch ([int]$action) { 1 {$enabledCount++} 2 {$auditCount++} default {$disabledCount++} }

        $st = switch ([int]$action) { 1 {'Pass'} 2 {'Info'} default {'Warning'} }
        $ruleName = $asrRuleNames[$ruleId]
        # Shorten for display
        $shortName = if ($ruleName.Length -gt 55) { $ruleName.Substring(0, 52) + '...' } else { $ruleName }
        Add-Check -Category 'ASR' -Check "ASR - $shortName" -Status $st -Value $actionStr -Detail "ID: $ruleId"
    }

    if ($disabledCount -gt 5) {
        Add-Finding -Severity 'Warning' -Title "$disabledCount of $($asrRuleNames.Count) ASR rules not configured" `
            -Detail "Only $enabledCount blocking, $auditCount auditing, $disabledCount unconfigured." `
            -Action 'Enable critical ASR rules.' `
            -FixCommands @(
                @{Desc='Enable LSASS credential theft protection';Cmd="Add-MpPreference -AttackSurfaceReductionRules_Ids '9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2' -AttackSurfaceReductionRules_Actions Enabled; Write-Host 'LSASS protection enabled'"}
                @{Desc='Enable ransomware protection';Cmd="Add-MpPreference -AttackSurfaceReductionRules_Ids 'c1db55ab-c21a-4637-bb3f-a12568109d35' -AttackSurfaceReductionRules_Actions Enabled; Write-Host 'Ransomware ASR enabled'"}
                @{Desc='Block Office child processes';Cmd="Add-MpPreference -AttackSurfaceReductionRules_Ids 'd4f940ab-401b-4efc-aadc-ad5f3c50688a' -AttackSurfaceReductionRules_Actions Enabled; Write-Host 'Office child process blocking enabled'"}
                @{Desc='View all ASR rule status';Cmd='Get-MpPreference | Select-Object AttackSurfaceReductionRules_Ids, AttackSurfaceReductionRules_Actions | Format-List'}
            ) -FixMinutes 3 -CIS 'CIS 18.9.47.5'
    }
} catch { Add-Check -Category 'ASR' -Check 'ASR Rules' -Status 'Undetermined' -Value 'Cannot query (Defender not available?)' -Detail $_.Exception.Message }

# AppLocker (ANSSI R15, v0.11): enforced, audit-only or absent, per rule
# collection, from the policy the GPO / Intune wrote.
try {
    $srp = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\SrpV2'
    $enf = @(); $aud = @()
    foreach ($col in @('Exe', 'Script', 'Msi', 'Dll', 'Appx')) {
        $k = Join-Path $srp $col
        if (-not (Test-Path -LiteralPath $k)) { continue }
        if (@(Get-ChildItem -LiteralPath $k -ErrorAction SilentlyContinue).Count -eq 0) { continue }
        $mode = (Get-ItemProperty -LiteralPath $k -Name 'EnforcementMode' -ErrorAction SilentlyContinue).EnforcementMode
        if ($mode -eq 1) { $enf += $col } else { $aud += $col }
    }
    $alVal = 'None'
    if ($enf.Count -gt 0) { $alVal = 'Enforced (' + ($enf -join ',') + ')' }
    elseif ($aud.Count -gt 0) { $alVal = 'AuditOnly (' + ($aud -join ',') + ')' }
    Add-Check -Category 'ASR' -Check 'AppLocker' -Status $(if($enf.Count -gt 0){'Pass'}else{'Info'}) `
        -Value $alVal -Detail 'SrpV2 rule collections with at least one rule'
} catch { Add-Check -Category 'ASR' -Check 'AppLocker' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

Save-SectionScore -Section 'ASR' -Category 'ASR'

# ============================================================
# [4/15] IDENTITY & ACCESS CONTROL
# ============================================================
Write-Host ''
Write-Host ('[4/15] ' + (L 'securityScan.section.identity' 'Identity & Access Control')) -ForegroundColor White

# Local administrators
try {
    $admins = @(Get-LocalAdministratorMember)
    $adminNames = $admins -join ', '
    $st = if ($admins.Count -le 2) {'Pass'} elseif ($admins.Count -le 4) {'Warning'} else {'Fail'}
    Add-Check -Category 'Identity' -Check 'Local Administrators' -Status $st `
        -Value "$($admins.Count) member(s)" -Detail $adminNames
    if ($admins.Count -gt 3) {
        Add-Finding -Severity 'Warning' -Title "$($admins.Count) local admin accounts" `
            -Detail "Members: $adminNames" -Action 'Review and remove unnecessary admin accounts.' `
            -FixCommands @(@{Desc='List admin group members';Cmd='Get-LocalGroupMember -SID "S-1-5-32-544" | Format-Table Name, ObjectClass, PrincipalSource -AutoSize'}) -CIS 'CIS 2.3.1'
    }
} catch { Add-Check -Category 'Identity' -Check 'Local Administrators' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Guest account
try {
    $guest = Get-GuestAccount
    $guestDisabled = -not $guest.Enabled
    Add-Check -Category 'Identity' -Check 'Guest Account' -Status $(if($guestDisabled){'Pass'}else{'Fail'}) `
        -Value $(if($guestDisabled){'Disabled'}else{'ENABLED'}) -Detail 'CIS requires Guest account disabled'
    if (-not $guestDisabled) {
        Add-Finding -Severity 'Critical' -Title 'Guest account ENABLED' -Detail 'Unauthorized access possible.' `
            -Action 'Disable the Guest account.' `
            -FixCommands @(@{Desc='Disable Guest';Cmd='Get-LocalUser | Where-Object { "$($_.SID)" -like "*-501" } | Disable-LocalUser; Write-Host "Guest disabled"'}) -FixMinutes 1 -CIS 'CIS 2.3.1.1'
    }
} catch { Add-Check -Category 'Identity' -Check 'Guest Account' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Auto-logon check
try {
    $alReg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction SilentlyContinue
    $autoLogon = ($alReg.AutoAdminLogon -eq '1')
    $defaultPw = if ($alReg.DefaultPassword) { $true } else { $false }
    Add-Check -Category 'Identity' -Check 'Auto-Logon' -Status $(if(-not $autoLogon){'Pass'}else{'Fail'}) `
        -Value $(if($autoLogon){"ENABLED (user: $($alReg.DefaultUserName))"}else{'Disabled'}) `
        -Detail $(if($defaultPw){'WARNING: Cleartext password in registry'}else{'No stored password'})
    if ($autoLogon) {
        Add-Finding -Severity 'Critical' -Title 'Auto-logon enabled' `
            -Detail "User: $($alReg.DefaultUserName)$(if($defaultPw){' with cleartext password in registry'})" `
            -Action 'Disable auto-logon.' `
            -FixCommands @(@{Desc='Disable auto-logon';Cmd="Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'AutoAdminLogon' -Value '0'; Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'DefaultPassword' -ErrorAction SilentlyContinue; Write-Host 'Auto-logon disabled'"}) -FixMinutes 1 -CIS 'CIS 18.4.1'
    }
} catch {}

# LSA Protection
try {
    $lsaReg = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue
    # 1 = with a UEFI lock, 2 = without (Windows 11 22H2 and later).
    $lsaPPL = ($lsaReg.RunAsPPL -in @(1, 2))
    Add-Check -Category 'Identity' -Check 'LSA Protection (PPL)' -Status $(if($lsaPPL){'Pass'}else{'Warning'}) `
        -Value $(if($lsaPPL){'Enabled'}else{'Disabled'}) -Detail 'Protects LSASS from credential dumping (Mimikatz)'
    if (-not $lsaPPL) {
        Add-Finding -Severity 'Warning' -Title 'LSA Protection (RunAsPPL) not enabled' `
            -Detail 'LSASS process not protected. Credential dumping tools like Mimikatz can extract hashes.' `
            -Action 'Enable LSA protection.' `
            -FixCommands @(@{Desc='Enable LSA PPL';Cmd="Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'RunAsPPL' -Value 1 -Type DWord -Force; Write-Host 'LSA PPL enabled. REBOOT REQUIRED.'"}) -FixMinutes 2 -CIS 'CIS 18.3.1'
    }
} catch {}

# Stored credentials
try {
    $cmdkey = cmdkey /list 2>$null
    $storedCount = Get-StoredCredentialCount -Lines @($cmdkey)
    $st = if ($storedCount -eq 0) {'Pass'} elseif ($storedCount -le 3) {'Info'} else {'Warning'}
    Add-Check -Category 'Identity' -Check 'Stored Credentials (cmdkey)' -Status $st `
        -Value "$storedCount stored credential(s)" -Detail 'Credentials Manager vault'
} catch {}

# Azure AD / Domain join status
try {
    $dsreg = dsregcmd /status 2>$null | Out-String
    $azureJoined = if ($dsreg -match 'AzureAdJoined\s*:\s*YES') {'Yes'} else {'No'}
    $domainJoined = if ($dsreg -match 'DomainJoined\s*:\s*YES') {'Yes'} else {'No'}
    $workplaceJoined = if ($dsreg -match 'WorkplaceJoined\s*:\s*YES') {'Yes'} else {'No'}
    Add-Check -Category 'Identity' -Check 'Directory Join Status' -Status 'Info' `
        -Value "Azure AD: $azureJoined | Domain: $domainJoined | Workplace: $workplaceJoined" `
        -Detail 'Enterprise directory membership'
} catch {}

# The name of that directory, for the cover of the ANSSI report. A machine that
# is not joined has none, and no line. ';' and '=' separate the two values.
try {
    $dirNames = @()
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    if ($cs.PartOfDomain -and "$($cs.Domain)") { $dirNames += "Domain=$("$($cs.Domain)" -replace '[;=]', ' ')" }
    if ($azureJoined -eq 'Yes' -and $dsreg -match '(?m)^[^\S\r\n]*TenantName[^\S\r\n]*:[^\S\r\n]*(\S[^\r\n]*)') { $dirNames += "Tenant=$($Matches[1].Trim() -replace '[;=]', ' ')" }
    if ($dirNames.Count -gt 0) {
        Add-Check -Category 'Identity' -Check 'Domain Name' -Status 'Info' -Value ($dirNames -join '; ') -Detail 'Active Directory domain and Entra ID organisation'
    }
} catch { Add-Check -Category 'Identity' -Check 'Domain Name' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Central management (ANSSI R16): a directory join alone does not manage a
# machine; an MDM enrolment or a domain, through group policy, does.
try {
    $mdm = @(Get-MdmProvider)
    Add-Check -Category 'Identity' -Check 'Device Management' -Status 'Info' `
        -Value "MDM=$(if($mdm.Count -gt 0){($mdm -join ', ') -replace '[;=]',' '}else{'None'}); GroupPolicy=$(if($domainJoined -eq 'Yes'){'Domain'}else{'None'})" `
        -Detail 'Active MDM enrolments and domain membership'
} catch { Add-Check -Category 'Identity' -Check 'Device Management' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Password and lockout policy (ANSSI R10, v0.11)
# Read through NetUserModalsGet rather than `net accounts`, whose output is
# translated by Windows and cannot be parsed on a French machine. Needs no
# elevation. Complexity lives in the SAM domain policy, which only secedit
# exports, and secedit needs elevation: unelevated, it stays Unknown.
try {
    if (-not ('KivigiNetApi' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class KivigiNetApi {
    [DllImport("netapi32.dll", CharSet = CharSet.Unicode)]
    static extern int NetUserModalsGet(string server, int level, out IntPtr buf);
    [DllImport("netapi32.dll")]
    static extern int NetApiBufferFree(IntPtr buf);
    public static int[] Get(int level, int count) {
        IntPtr p;
        int rc = NetUserModalsGet(null, level, out p);
        if (rc != 0) { throw new System.ComponentModel.Win32Exception(rc); }
        try { int[] a = new int[count]; Marshal.Copy(p, a, 0, count); return a; }
        finally { NetApiBufferFree(p); }
    }
}
"@ -ErrorAction Stop
    }
    $m0 = [KivigiNetApi]::Get(0, 5)
    $m3 = [KivigiNetApi]::Get(3, 3)
    $minLen   = [int]$m0[0]
    $maxAge   = if ($m0[1] -eq -1) { 'Never' } else { [string][int]([uint32]$m0[1] / 86400) }
    $history  = [int]$m0[4]
    $lockout  = [int]$m3[2]
    $complexity = 'Unknown'
    if ($script:IsAdmin) {
        $cfg = Join-Path $env:TEMP ('fo-secpol-' + [guid]::NewGuid().ToString('N') + '.inf')
        try {
            $null = secedit /export /cfg $cfg /areas SECURITYPOLICY /quiet 2>$null
            if (Test-Path -LiteralPath $cfg) {
                $inf = Get-Content -LiteralPath $cfg -Raw -Encoding Unicode
                if ($inf -match 'PasswordComplexity\s*=\s*1') { $complexity = 'On' }
                elseif ($inf -match 'PasswordComplexity\s*=\s*0') { $complexity = 'Off' }
            }
        } finally { Remove-Item -LiteralPath $cfg -Force -ErrorAction SilentlyContinue }
    }
    $st = if (($minLen -lt 8) -or (($complexity -eq 'Off') -and ($minLen -lt 12))) {'Fail'} elseif ($minLen -lt 12 -or $lockout -eq 0) {'Warning'} else {'Pass'}
    Add-Check -Category 'Identity' -Check 'Password Policy' -Status $st `
        -Value "MinLength=$minLen; Complexity=$complexity; MaxAgeDays=$maxAge; History=$history; LockoutThreshold=$lockout" `
        -Detail 'Local account policy (NetUserModalsGet; complexity via secedit when elevated)'
    if ($st -ne 'Pass') {
        Add-Finding -Severity 'Warning' -Title 'Weak local password policy' `
            -Detail "Minimum length $minLen, lockout after $lockout failed attempt(s) (0 = never), complexity $complexity." `
            -Action 'Require at least 12 characters with complexity, and lock accounts after a few failed attempts (local policy, GPO or Intune).' `
            -FixCommands @(@{Desc='Show the effective policy';Cmd='net accounts'}) -FixMinutes 10 -CIS 'CIS 1.1.4, 1.2.2'
    }
} catch { Add-Check -Category 'Identity' -Check 'Password Policy' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

Save-SectionScore -Section 'Identity' -Category 'Identity'

# ============================================================
# [5/15] PRIVILEGE ESCALATION VECTORS
# ============================================================
Write-Host ''
Write-Host ('[5/15] ' + (L 'securityScan.section.privilege' 'Privilege Escalation Vectors')) -ForegroundColor White

# UAC Level
try {
    $uacReg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
    $uacLevel = $uacReg.ConsentPromptBehaviorAdmin
    $uacDesc = switch ($uacLevel) { 0 {'Elevate without prompting (DANGEROUS)'} 1 {'Prompt on secure desktop'} 2 {'Prompt on secure desktop (default)'} 3 {'Prompt for credentials'} 4 {'Prompt for consent'} 5 {'Prompt for consent (non-Windows)'} default {"Unknown ($uacLevel)"} }
    $uacSt = if ($uacLevel -ge 1 -and $uacLevel -le 5) {'Pass'} else {'Fail'}
    # EnableLUA = 0 turns UAC off whatever the prompt setting says.
    $uacOff = ($uacReg.EnableLUA -eq 0)
    if ($uacOff) { $uacSt = 'Fail'; $uacDesc = 'UAC disabled (EnableLUA=0)' }
    Add-Check -Category 'PrivEsc' -Check 'UAC Level' -Status $uacSt -Value $uacDesc -Detail "ConsentPromptBehaviorAdmin: $uacLevel | EnableLUA: $($uacReg.EnableLUA)"
    if ($uacOff) {
        Add-Finding -Severity 'Critical' -Title 'UAC turned off (EnableLUA=0)' `
            -Detail 'Every program an administrator starts runs with full rights.' `
            -Action 'Turn UAC back on, then restart.' `
            -FixCommands @(@{Desc='Turn UAC on (restart required)';Cmd="Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'EnableLUA' -Value 1 -Type DWord; Write-Host 'UAC on. RESTART REQUIRED.'"}) -FixMinutes 5 -CIS 'CIS 2.3.17.6'
    } elseif ($uacLevel -eq 0) {
        Add-Finding -Severity 'Critical' -Title 'UAC disabled (elevate without prompt)' `
            -Detail 'Any program can get admin rights silently.' `
            -Action 'Set UAC to prompt.' `
            -FixCommands @(@{Desc='Set UAC to prompt on secure desktop';Cmd="Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'ConsentPromptBehaviorAdmin' -Value 2; Write-Host 'UAC set to prompt'"}) -FixMinutes 1 -CIS 'CIS 2.3.17.1'
    }
} catch {}

# AlwaysInstallElevated
try {
    $aie1 = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer' -ErrorAction SilentlyContinue).AlwaysInstallElevated
    $aie2 = (Get-ItemProperty -Path 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Installer' -ErrorAction SilentlyContinue).AlwaysInstallElevated
    $aieVuln = ($aie1 -eq 1 -and $aie2 -eq 1)
    Add-Check -Category 'PrivEsc' -Check 'AlwaysInstallElevated' -Status $(if(-not $aieVuln){'Pass'}else{'Fail'}) `
        -Value $(if($aieVuln){'VULNERABLE - MSI installs run as SYSTEM'}else{'Secure'}) -Detail "HKLM: $aie1 | HKCU: $aie2"
    if ($aieVuln) {
        Add-Finding -Severity 'Critical' -Title 'AlwaysInstallElevated ENABLED' `
            -Detail 'Any user can create a malicious .msi and get SYSTEM privileges.' `
            -Action 'Disable AlwaysInstallElevated.' `
            -FixCommands @(@{Desc='Disable AlwaysInstallElevated';Cmd="Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name 'AlwaysInstallElevated' -ErrorAction SilentlyContinue; Remove-ItemProperty -Path 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name 'AlwaysInstallElevated' -ErrorAction SilentlyContinue; Write-Host 'Disabled'"}) -FixMinutes 1
    }
} catch {}

# Unquoted Service Paths
try {
    $services = Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object { $_.PathName -and $_.PathName -notmatch '^"' -and $_.PathName -match '\s' -and $_.PathName -notmatch '^[A-Za-z]:\\Windows\\' }
    $vulnServices = @($services | Where-Object { $_.PathName -match '^[A-Za-z]:\\.*\s.*\.exe' })
    Add-Check -Category 'PrivEsc' -Check 'Unquoted Service Paths' -Status $(if($vulnServices.Count -eq 0){'Pass'}else{'Warning'}) `
        -Value "$($vulnServices.Count) vulnerable service(s)" -Detail 'Unquoted paths with spaces allow DLL/EXE hijacking'
    if ($vulnServices.Count -gt 0) {
        $svcList = ($vulnServices | Select-Object -First 5 | ForEach-Object { "$($_.Name) -> $($_.PathName)" }) -join '; '
        Add-Finding -Severity 'Warning' -Title "$($vulnServices.Count) unquoted service path(s)" `
            -Detail $svcList -Action 'Quote the service binary paths.' `
            -FixCommands @(@{Desc='List all vulnerable services';Cmd="Get-CimInstance Win32_Service | Where-Object { `$_.PathName -and `$_.PathName -notmatch '^`"' -and `$_.PathName -match '\s' -and `$_.PathName -notmatch '^[A-Za-z]:\\\\Windows\\\\' } | Format-Table Name, StartMode, PathName -AutoSize"})
    }
} catch {}

# PowerShell Execution Policy
try {
    $execPol = Get-ExecutionPolicy
    $st = switch ($execPol) { 'Restricted' {'Pass'} 'AllSigned' {'Pass'} 'RemoteSigned' {'Pass'} default {'Warning'} }
    Add-Check -Category 'PrivEsc' -Check 'PS Execution Policy' -Status $st -Value $execPol.ToString() -Detail 'Script execution restriction level'
} catch {}

Save-SectionScore -Section 'PrivEsc' -Category 'PrivEsc'

# ============================================================
# [6/15] PERSISTENCE MECHANISMS
# ============================================================
Write-Host ''
Write-Host ('[6/15] ' + (L 'securityScan.section.persistence' 'Persistence Mechanism Audit')) -ForegroundColor White

# Scheduled Tasks (non-Microsoft)
$script:SuspiciousTasks = [System.Collections.ArrayList]::new()
try {
    $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object {
        $_.TaskPath -notmatch '\\Microsoft\\' -and $_.State -ne 'Disabled' -and $_.TaskName -notmatch '^User_Feed|^OneDrive|^GoogleUpdate'
    })
    $suspCount = 0
    foreach ($t in $tasks) {
        try {
            $actions = @($t.Actions)
            foreach ($a in $actions) {
                $exe = if ($a.Execute) { $a.Execute } else { '' }
                # Flag tasks running from unusual locations
                if ($exe -match '\\Temp\\|\\AppData\\Local\\Temp|\\Downloads\\|powershell.*-enc|cmd.*/c.*http') {
                    $suspCount++
                    $null = $script:SuspiciousTasks.Add([PSCustomObject]@{Name=$t.TaskName;Path=$t.TaskPath;Execute=$exe;State=$t.State.ToString()})
                }
            }
        } catch {}
    }
    Add-Check -Category 'Persistence' -Check 'Scheduled Tasks (non-MS)' -Status $(if($tasks.Count -le 20){'Pass'}else{'Info'}) `
        -Value "$($tasks.Count) active | $suspCount suspicious" -Detail 'Non-Microsoft scheduled tasks'
    if ($suspCount -gt 0) {
        Add-Finding -Severity 'Warning' -Title "$suspCount suspicious scheduled task(s)" `
            -Detail 'Tasks running from Temp/Downloads or using encoded PowerShell.' `
            -Action 'Review and remove suspicious tasks.' `
            -FixCommands @(@{Desc='List suspicious tasks';Cmd="Get-ScheduledTask | Where-Object { `$_.TaskPath -notmatch '\\\\Microsoft\\\\' -and `$_.State -ne 'Disabled' } | ForEach-Object { `$a = `$_.Actions | Select-Object -First 1; [PSCustomObject]@{Name=`$_.TaskName;Path=`$_.TaskPath;Execute=`$a.Execute;State=`$_.State} } | Format-Table -AutoSize"})
    }
} catch {}

# Run/RunOnce Registry
$runPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
)
$totalRunEntries = 0
foreach ($rp in $runPaths) {
    try {
        if (Test-Path $rp) {
            $entries = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue
            $props = @($entries.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' })
            $totalRunEntries += $props.Count
        }
    } catch {}
}
Add-Check -Category 'Persistence' -Check 'Registry Run/RunOnce' -Status $(if($totalRunEntries -le 10){'Pass'}elseif($totalRunEntries -le 20){'Info'}else{'Warning'}) `
    -Value "$totalRunEntries entries across 4 keys" -Detail 'Auto-start programs via registry'

# Startup folder
$startupPaths = @(
    "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup",
    "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup"
)
$startupItems = 0
foreach ($sp in $startupPaths) {
    if (Test-Path $sp) {
        $startupItems += @(Get-ChildItem $sp -File -ErrorAction SilentlyContinue).Count
    }
}
Add-Check -Category 'Persistence' -Check 'Startup Folder Items' -Status $(if($startupItems -le 3){'Pass'}else{'Info'}) `
    -Value "$startupItems file(s)" -Detail 'User and common startup folders'

# Services with unusual paths
try {
    $suspServices = @(Get-CimInstance Win32_Service -ErrorAction Stop |
        Where-Object { $_.PathName -and ($_.PathName -match '\\Temp\\|\\AppData\\|\\Downloads\\|\\Users\\.*\\Desktop\\') })
    Add-Check -Category 'Persistence' -Check 'Services from unusual paths' -Status $(if($suspServices.Count -eq 0){'Pass'}else{'Warning'}) `
        -Value "$($suspServices.Count) found" -Detail 'Services running from Temp, AppData, or Desktop'
    if ($suspServices.Count -gt 0) {
        Add-Finding -Severity 'Warning' -Title "$($suspServices.Count) service(s) from unusual locations" `
            -Detail (($suspServices | Select-Object -First 3 | ForEach-Object { "$($_.Name): $($_.PathName)" }) -join '; ') `
            -Action 'Investigate these services.' `
            -FixCommands @(@{Desc='List unusual services';Cmd="Get-CimInstance Win32_Service | Where-Object { `$_.PathName -match '\\\\Temp\\\\|\\\\AppData\\\\|\\\\Downloads\\\\' } | Format-Table Name, State, PathName -AutoSize"})
    }
} catch {}

Save-SectionScore -Section 'Persistence' -Category 'Persistence'

# ============================================================
# [7/15] ATTACK SURFACE
# ============================================================
Write-Host ''
Write-Host ('[7/15] ' + (L 'securityScan.section.attackSurface' 'Attack Surface Analysis')) -ForegroundColor White

# SMBv1
# The SMB cmdlet can fail or answer without the property on a client Windows;
# the check then vanished from the results. The optional feature is read next:
# 1 = installed, 2 = disabled, 3 = absent, readable without elevation.
try {
    $smb1 = $null
    $smbWhy = ''
    try {
        $smbCfg = Get-SmbServerConfiguration -ErrorAction Stop
        if (@($smbCfg.PSObject.Properties.Name) -contains 'EnableSMB1Protocol') { $smb1 = $smbCfg.EnableSMB1Protocol }
    } catch { $smbWhy = $_.Exception.Message }
    if ($null -eq $smb1) {
        $feat = @(Get-CimInstance Win32_OptionalFeature -Filter "Name = 'SMB1Protocol'" -ErrorAction Stop)
        if ($feat.Count -gt 0) {
            if ([int]$feat[0].InstallState -in @(2, 3)) { $smb1 = $false }
            elseif ([int]$feat[0].InstallState -eq 1) {
                $smbReg = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' -Name 'SMB1' -ErrorAction SilentlyContinue).SMB1
                $smb1 = -not (($null -ne $smbReg) -and ([int]$smbReg -eq 0))
            }
        }
    }
    if ($null -eq $smb1) { throw "SMBv1 state not readable. $smbWhy" }
    Add-Check -Category 'Surface' -Check 'SMBv1 Protocol' -Status $(if(-not $smb1){'Pass'}else{'Fail'}) `
        -Value $(if($smb1){'ENABLED (vulnerable)'}else{'Disabled'}) -Detail 'WannaCry/EternalBlue attack vector'
    if ($smb1) {
        Add-Finding -Severity 'Critical' -Title 'SMBv1 ENABLED' `
            -Detail 'Vulnerable to WannaCry, EternalBlue, and other SMB exploits.' `
            -Action 'Disable SMBv1 immediately.' `
            -FixCommands @(@{Desc='Disable SMBv1';Cmd='Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force; Write-Host "SMBv1 disabled"'}) -FixMinutes 1 -CIS 'CIS 18.3.3'
    }
} catch { Add-Check -Category 'Surface' -Check 'SMBv1 Protocol' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Legacy protocols (ANSSI R21). Registry and CIM only, so readable without
# elevation. TLS 1.0/1.1 is 'Default' when nothing sets it: whether Windows
# then allows it depends on the build, and that is said rather than guessed.
try {
    $sch = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols'
    $tlsState = @{}
    foreach ($ver in @('1.0', '1.1')) {
        $vals = @()
        foreach ($side in @('Client', 'Server')) {
            $p = Get-ItemProperty -LiteralPath "$sch\TLS $ver\$side" -ErrorAction SilentlyContinue
            if (-not $p) { $vals += 'Default'; continue }
            $pn = @($p.PSObject.Properties.Name)
            if ($pn -contains 'Enabled') { $vals += $(if ($p.Enabled -eq 0) {'Off'} else {'On'}) }
            elseif (($pn -contains 'DisabledByDefault') -and $p.DisabledByDefault -eq 1) { $vals += 'Off' }
            else { $vals += 'Default' }
        }
        $tlsState[$ver] = if ($vals -contains 'On') {'On'} elseif ($vals -contains 'Default') {'Default'} else {'Off'}
    }
    $llmnrReg = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -Name 'EnableMulticast' -ErrorAction SilentlyContinue).EnableMulticast
    $llmnr = if ($llmnrReg -eq 0) {'Off'} else {'On'}
    $nics = @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE' -ErrorAction Stop)
    $netbios = if ($nics.Count -eq 0) {'Unknown'} elseif (@($nics | Where-Object { $_.TcpipNetbiosOptions -ne 2 }).Count -gt 0) {'On'} else {'Off'}
    # Absent means 3 on every supported Windows: NTLMv2 only is sent.
    $lmReg = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'LmCompatibilityLevel' -ErrorAction SilentlyContinue).LmCompatibilityLevel
    $ntlmv1 = if (($null -ne $lmReg) -and ([int]$lmReg -lt 3)) {'On'} else {'Off'}
    $legacyBad  = ($tlsState['1.0'] -eq 'On') -or ($tlsState['1.1'] -eq 'On') -or ($ntlmv1 -eq 'On')
    $legacySoft = ($llmnr -eq 'On') -or ($netbios -eq 'On')
    Add-Check -Category 'Surface' -Check 'Legacy Protocols' -Status $(if($legacyBad){'Fail'}elseif($legacySoft){'Warning'}else{'Pass'}) `
        -Value "TLS10=$($tlsState['1.0']); TLS11=$($tlsState['1.1']); LLMNR=$llmnr; NetBIOS=$netbios; NTLMv1=$ntlmv1" `
        -Detail 'SCHANNEL, DNSClient policy, adapter NetBIOS option, LmCompatibilityLevel'
    if ($legacyBad -or $legacySoft) {
        Add-Finding -Severity 'Warning' -Title 'Legacy network protocols allowed' `
            -Detail "TLS 1.0: $($tlsState['1.0']) | TLS 1.1: $($tlsState['1.1']) | LLMNR: $llmnr | NetBIOS: $netbios | NTLMv1: $ntlmv1" `
            -Action 'Turn off LLMNR and NetBIOS name resolution, TLS 1.0/1.1 and NTLMv1 after checking that no older equipment depends on them.' `
            -FixCommands @(
                @{Desc='Turn off LLMNR';Cmd="New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -Force -ErrorAction SilentlyContinue | Out-Null; Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -Name 'EnableMulticast' -Value 0 -Type DWord; Write-Host 'LLMNR off'"}
                @{Desc='Turn off NetBIOS over TCP/IP';Cmd="Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE' | Invoke-CimMethod -MethodName SetTcpipNetbios -Arguments @{TcpipNetbiosOptions=[uint32]2} | Out-Null; Write-Host 'NetBIOS off'"}
            ) -FixMinutes 10 -CIS 'CIS 18.6.4.1'
    }
} catch { Add-Check -Category 'Surface' -Check 'Legacy Protocols' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Shared folders (ANSSI R9). Get-SmbShare -Special $false is an error, not an
# empty list, when a machine has only its administrative shares. "Everyone" is translated by Windows, so it is
# resolved from its SID. Reading permissions needs elevation.
try {
    $shares = @(Get-SmbShare -ErrorAction Stop | Where-Object { -not $_.Special -and "$($_.ShareType)" -eq 'FileSystemDirectory' })
    $openShares = 'Unknown'
    $openNames = ''
    if ($shares.Count -eq 0) { $openShares = '0' }
    elseif ($script:IsAdmin) {
        $everyone = (New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0')).Translate([System.Security.Principal.NTAccount]).Value
        $openList = @()
        foreach ($sh in $shares) {
            $grants = @(Get-SmbShareAccess -Name $sh.Name -ErrorAction Stop | Where-Object { "$($_.AccountName)" -eq $everyone -and "$($_.AccessControlType)" -eq 'Allow' })
            if ($grants.Count -gt 0) { $openList += "$($sh.Name):$($grants[0].AccessRight)" }
        }
        $openShares = "$($openList.Count)"
        # A share name cannot hold ; = : or a comma, so the list parses back.
        if ($openList.Count -gt 0) { $openNames = '; Open=' + ($openList -join ', ') }
    }
    Add-Check -Category 'Surface' -Check 'Shared Folders' -Status $(if($shares.Count -eq 0){'Pass'}elseif($openShares -notin @('0','Unknown')){'Warning'}else{'Info'}) `
        -Value "Shares=$($shares.Count); Everyone=$openShares$openNames" -Detail (($shares | ForEach-Object { $_.Name }) -join ', ')
    if ($openShares -notin @('0', 'Unknown')) {
        Add-Finding -Severity 'Warning' -Title "$openShares shared folder(s) open to everyone" `
            -Detail 'The share permission grants access to every account.' `
            -Action 'Replace it with a named group; folder permissions still apply but should not be the only barrier.' `
            -FixCommands @(@{Desc='List share permissions';Cmd='Get-SmbShare -Special $false | Get-SmbShareAccess | Format-Table Name, AccountName, AccessRight -AutoSize'}) -FixMinutes 15
    }
} catch { Add-Check -Category 'Surface' -Check 'Shared Folders' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# RDP Status
try {
    $rdpReg = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue
    $rdpEnabled = ($rdpReg.fDenyTSConnections -eq 0)
    $nla = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -ErrorAction SilentlyContinue).UserAuthentication
    Add-Check -Category 'Surface' -Check 'Remote Desktop (RDP)' -Status $(if(-not $rdpEnabled){'Pass'}elseif($nla -eq 1){'Warning'}else{'Fail'}) `
        -Value "$(if($rdpEnabled){'Enabled'}else{'Disabled'}) | NLA: $(if($nla -eq 1){'Required'}else{'Not required'})" `
        -Detail 'Remote Desktop Protocol access'
    if ($rdpEnabled -and $nla -ne 1) {
        Add-Finding -Severity 'Warning' -Title 'RDP enabled without NLA' `
            -Detail 'Network Level Authentication not required. Brute force possible.' `
            -Action 'Enable NLA for RDP.' `
            -FixCommands @(@{Desc='Enable NLA';Cmd="Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name 'UserAuthentication' -Value 1; Write-Host 'NLA enabled'"}) -CIS 'CIS 18.9.65.3.9.1'
    }
} catch {}

# WinRM
try {
    $winrm = Get-Service WinRM -ErrorAction SilentlyContinue
    $winrmRunning = ($winrm -and $winrm.Status -eq 'Running')
    Add-Check -Category 'Surface' -Check 'WinRM Service' -Status $(if(-not $winrmRunning){'Pass'}else{'Info'}) `
        -Value $(if($winrmRunning){'Running'}else{'Stopped'}) -Detail 'Windows Remote Management'
} catch {}

# Remote Registry
try {
    $remReg = Get-Service RemoteRegistry -ErrorAction SilentlyContinue
    $rrRunning = ($remReg -and $remReg.Status -eq 'Running')
    Add-Check -Category 'Surface' -Check 'Remote Registry' -Status $(if(-not $rrRunning){'Pass'}else{'Fail'}) `
        -Value $(if($rrRunning){'RUNNING'}else{'Stopped'}) -Detail 'Allows remote registry modification'
    if ($rrRunning) {
        Add-Finding -Severity 'Warning' -Title 'Remote Registry service running' `
            -Detail 'Registry can be modified remotely.' `
            -Action 'Stop and disable Remote Registry.' `
            -FixCommands @(@{Desc='Stop and disable';Cmd='Stop-Service RemoteRegistry -Force; Set-Service RemoteRegistry -StartupType Disabled; Write-Host "Disabled"'}) -CIS 'CIS 5.27'
    }
} catch {}

# Open listening ports
try {
    $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object { $_.LocalAddress -ne '127.0.0.1' -and $_.LocalAddress -ne '::1' })
    Add-Check -Category 'Surface' -Check 'Open Listening Ports' -Status $(if($listeners.Count -le 10){'Pass'}elseif($listeners.Count -le 20){'Info'}else{'Warning'}) `
        -Value "$($listeners.Count) port(s) exposed" -Detail 'Ports accepting connections from network'
} catch {}

# Removable media and AutoRun (ANSSI R15, v0.11). Registry only: readable
# without elevation, identical on every Windows language.
try {
    $rsKey  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices'
    $diskKey = Join-Path $rsKey '{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}'
    $denyAll = (Get-ItemProperty -Path $rsKey -Name 'Deny_All' -ErrorAction SilentlyContinue).Deny_All
    $denyRd  = (Get-ItemProperty -Path $diskKey -Name 'Deny_Read' -ErrorAction SilentlyContinue).Deny_Read
    $denyWr  = (Get-ItemProperty -Path $diskKey -Name 'Deny_Write' -ErrorAction SilentlyContinue).Deny_Write
    $usbStor = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USBSTOR' -Name 'Start' -ErrorAction SilentlyContinue).Start
    $rdvDeny = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Policies\Microsoft\FVE' -Name 'RDVDenyWriteAccess' -ErrorAction SilentlyContinue).RDVDenyWriteAccess
    $rsVal = 'None'
    if ($denyAll -eq 1 -or $denyRd -eq 1) { $rsVal = 'DenyAll' }
    elseif ($usbStor -eq 4) { $rsVal = 'USBStorageDisabled' }
    elseif ($denyWr -eq 1) { $rsVal = 'DenyWrite' }
    elseif ($rdvDeny -eq 1) { $rsVal = 'BitLockerToGoRequired' }
    Add-Check -Category 'Surface' -Check 'Removable Storage Policy' -Status $(if($rsVal -ne 'None'){'Pass'}else{'Info'}) `
        -Value $rsVal -Detail 'RemovableStorageDevices policy, USBSTOR service, BitLocker To Go write policy'

    $ex1 = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
    $ex2 = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'
    $noDrive = (Get-ItemProperty -Path $ex1 -Name 'NoDriveTypeAutoRun' -ErrorAction SilentlyContinue).NoDriveTypeAutoRun
    $noAuto1 = (Get-ItemProperty -Path $ex1 -Name 'NoAutorun' -ErrorAction SilentlyContinue).NoAutorun
    $noAuto2 = (Get-ItemProperty -Path $ex2 -Name 'NoAutorun' -ErrorAction SilentlyContinue).NoAutorun
    $arOff = ($noDrive -eq 255) -or ($noAuto1 -eq 1) -or ($noAuto2 -eq 1)
    Add-Check -Category 'Surface' -Check 'AutoRun' -Status $(if($arOff){'Pass'}else{'Warning'}) `
        -Value $(if($arOff){'Disabled'}else{'Enabled'}) -Detail "NoDriveTypeAutoRun=$noDrive NoAutorun=$noAuto1/$noAuto2"
    if (-not $arOff) {
        Add-Finding -Severity 'Warning' -Title 'AutoRun not disabled for all drives' `
            -Detail 'Removable media can start content when inserted.' `
            -Action 'Disable AutoRun on all drives (GPO: Turn off AutoPlay = All drives).' `
            -FixCommands @(@{Desc='Disable AutoRun on all drives';Cmd="New-Item -Path '$ex1' -Force | Out-Null; Set-ItemProperty -Path '$ex1' -Name NoDriveTypeAutoRun -Value 255 -Type DWord; Write-Host 'AutoRun disabled'"}) -FixMinutes 2 -CIS 'CIS 18.9.8.3'
    }
} catch { Add-Check -Category 'Surface' -Check 'Removable Storage Policy' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

Save-SectionScore -Section 'Surface' -Category 'Surface'

# ============================================================
# [8/15] ENCRYPTION
# ============================================================
Write-Host ''
Write-Host ('[8/15] ' + (L 'securityScan.section.encryption' 'Encryption Status')) -ForegroundColor White
try {
    $null = Get-Command Get-BitLockerVolume -ErrorAction Stop
    $blVols = @(Get-BitLockerVolume -ErrorAction Stop)
    # The stick this toolkit runs from is a volume too. Removable drives are
    # listed but not scored: they are not the machine's own storage.
    $removable = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType = 2' -ErrorAction SilentlyContinue | ForEach-Object { "$($_.DeviceID)" })
    foreach ($bv in $blVols) {
        try {
            $isOn = ($bv.ProtectionStatus -eq 'On')
            $isOs = ($bv.VolumeType -eq 'OperatingSystem')
            $method = if ($bv.EncryptionMethod) {$bv.EncryptionMethod.ToString()} else {'None'}
            $keyTypes = if ($bv.KeyProtector) { ($bv.KeyProtector | ForEach-Object {$_.KeyProtectorType.ToString()}) -join ', ' } else {'None'}

            $isRemovable = ($removable -contains "$($bv.MountPoint)".TrimEnd('\'))
            $st = if ($isRemovable) {'Info'} elseif ($isOn) {'Pass'} elseif ($isOs) {'Fail'} else {'Warning'}
            Add-Check -Category 'Encryption' -Check "BitLocker $($bv.MountPoint) ($($bv.VolumeType))" `
                -Status $st -Value "$(if($isOn){'Encrypted'}else{'NOT encrypted'}) | $method$(if($isRemovable){' | removable'})" -Detail "Keys: $keyTypes"

            # Check if recovery key is backed to AD/AAD
            $hasRecoveryPw = ($bv.KeyProtector | Where-Object {$_.KeyProtectorType -eq 'RecoveryPassword'})
            if ($isOn -and -not $hasRecoveryPw) {
                Add-Finding -Severity 'Warning' -Title "BitLocker $($bv.MountPoint) - no recovery password" `
                    -Detail 'Recovery password not set. Data loss risk if TPM fails.' `
                    -Action 'Add a recovery password protector.' `
                    -FixCommands @(@{Desc='Add recovery password';Cmd="Add-BitLockerKeyProtector -MountPoint '$($bv.MountPoint)' -RecoveryPasswordProtector; Write-Host 'Recovery password added'"})
            }
        } catch {}
    }
} catch { Add-Check -Category 'Encryption' -Check 'BitLocker' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

Save-SectionScore -Section 'Encryption' -Category 'Encryption'

# ============================================================
# [9/15] PATCH COMPLIANCE
# ============================================================
Write-Host ''
Write-Host ('[9/15] ' + (L 'securityScan.section.patches' 'Patch Compliance')) -ForegroundColor White

# OS Build / Version
try {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $osBuild = $os.BuildNumber
    $osVer = $os.Version
    Add-Check -Category 'Patching' -Check 'OS Version' -Status 'Info' -Value "$($os.Caption) ($osVer)" -Detail "Build: $osBuild"
} catch {}

# Support state of this Windows version (ANSSI R35), from the dates in
# CONFIG\windows-lifecycle.json. A version the file does not know is unknown.
try {
    $lifeTable = Get-Content -LiteralPath (Join-Path $ProjectRoot 'CONFIG\windows-lifecycle.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    $life = Get-OsLifecycle -Table $lifeTable -Build ([int]$cv.CurrentBuildNumber) -EditionId "$($cv.EditionID)" -On (Get-Date)
    $esu = 'None'
    if ($life.Status -eq 'Unsupported' -and [int]$cv.CurrentBuildNumber -eq [int]$lifeTable.windows10Esu.build) {
        try { $y = Get-Windows10EsuLicense -Table $lifeTable; if ($y) { $esu = $y } } catch { $esu = 'Unknown' }
    }
    $lifeSt = switch ($life.Status) { 'Supported' {'Pass'} 'EndingSoon' {'Warning'} 'Unsupported' { if ($esu -like 'Year*') {'Warning'} else {'Fail'} } default {'Undetermined'} }
    Add-Check -Category 'Patching' -Check 'OS Lifecycle' -Status $lifeSt `
        -Value "Status=$($life.Status); Product=$($life.Product); EndDate=$($life.EndDate); DaysLeft=$($life.DaysLeft); Esu=$esu" `
        -Detail "Edition: $($cv.EditionID) | dates checked on $($lifeTable._meta.checkedOn)"
    if ($lifeSt -in @('Fail', 'Warning')) {
        Add-Finding -Severity $(if($lifeSt -eq 'Fail'){'Critical'}else{'Warning'}) -Title "$($life.Product): $(if($life.Status -eq 'EndingSoon'){'support ends soon'}else{'out of standard support'})" `
            -Detail "End of servicing: $($life.EndDate). Extended updates (ESU) licence: $esu." `
            -Action 'Move to a supported Windows version; Extended Security Updates only buy time.' `
            -FixCommands @(@{Desc='Open Windows Update';Cmd='Start-Process "ms-settings:windowsupdate"'}) -FixMinutes 60
    }
} catch { Add-Check -Category 'Patching' -Check 'OS Lifecycle' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Last Windows Update
try {
    $lastHF = Get-HotFix -ErrorAction Stop | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if (-not $lastHF) { throw 'No dated update in the update list.' }
    $daysSinceUpdate = ((Get-Date) - $lastHF.InstalledOn).Days
    $st = if ($daysSinceUpdate -le 30) {'Pass'} elseif ($daysSinceUpdate -le 60) {'Warning'} else {'Fail'}
    Add-Check -Category 'Patching' -Check 'Last Windows Update' -Status $st `
        -Value "$daysSinceUpdate day(s) ago ($($lastHF.HotFixID) on $($lastHF.InstalledOn.ToString('yyyy-MM-dd')))" `
        -Detail $lastHF.Description
    if ($daysSinceUpdate -gt 60) {
        Add-Finding -Severity 'Critical' -Title "No updates for $daysSinceUpdate days" `
            -Detail "Last update: $($lastHF.HotFixID) on $($lastHF.InstalledOn.ToString('yyyy-MM-dd'))" `
            -Action 'Run Windows Update immediately.' `
            -FixCommands @(
                @{Desc='Check for updates';Cmd='Start-Process "ms-settings:windowsupdate"; Write-Host "Opening Windows Update..."'}
                @{Desc='Force update scan';Cmd='usoclient StartInteractiveScan; Write-Host "Update scan initiated"'}
            ) -FixMinutes 30 -CIS 'CIS 18.9.101'
    }
} catch { Add-Check -Category 'Patching' -Check 'Last Windows Update' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# PowerShell version
$psVer = $PSVersionTable.PSVersion.ToString()
$psOld = ($PSVersionTable.PSVersion.Major -lt 5)
Add-Check -Category 'Patching' -Check 'PowerShell Version' -Status $(if(-not $psOld){'Pass'}else{'Warning'}) `
    -Value "v$psVer" -Detail 'PS 5.1+ required for modern security features'

# .NET Versions
try {
    $dotnet = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    $dotnetVer = if ($dotnet) { $dotnet.Version } else { 'Unknown' }
    Add-Check -Category 'Patching' -Check '.NET Framework' -Status 'Info' -Value "v$dotnetVer" -Detail '.NET 4.x version'
} catch {}

Save-SectionScore -Section 'Patching' -Category 'Patching'

# ============================================================
# [10/15] NETWORK SECURITY
# ============================================================
Write-Host ''
Write-Host ('[10/15] ' + (L 'securityScan.section.network' 'Network Security')) -ForegroundColor White

# Firewall
try {
    $fwProfiles = @(Get-NetFirewallProfile -ErrorAction Stop)
    foreach ($fw in $fwProfiles) {
        Add-Check -Category 'NetSec' -Check "Firewall ($($fw.Name))" -Status $(if($fw.Enabled){'Pass'}else{'Fail'}) `
            -Value $(if($fw.Enabled){'Enabled'}else{'DISABLED'}) -Detail "In: $($fw.DefaultInboundAction) | Out: $($fw.DefaultOutboundAction)"
        if (-not $fw.Enabled) {
            Add-Finding -Severity 'Critical' -Title "$($fw.Name) firewall DISABLED" -Detail 'No firewall protection.' `
                -Action 'Enable firewall.' -FixCommands @(@{Desc="Enable $($fw.Name) firewall";Cmd="Set-NetFirewallProfile -Profile $($fw.Name) -Enabled True; Write-Host 'Enabled'"}) -FixMinutes 1 -CIS 'CIS 9.1.1'
        }
    }
} catch { Add-Check -Category 'NetSec' -Check 'Firewall' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Wi-Fi security protocol
try {
    $wl = netsh wlan show interfaces 2>$null | Out-String
    $wifiAuth = if ($wl -match '(?:Authentication|Authentification)\s*:\s*(.+)') {$Matches[1].Trim()} else {$null}
    if ($wifiAuth) {
        $wifiSecure = ($wifiAuth -match 'WPA3|WPA2')
        Add-Check -Category 'NetSec' -Check 'WiFi Security Protocol' -Status $(if($wifiSecure){'Pass'}else{'Warning'}) `
            -Value $wifiAuth -Detail 'WPA3 is recommended, WPA2 minimum'
    }
} catch {}

# DNS-over-HTTPS
try {
    $dohReg = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters' -ErrorAction SilentlyContinue
    $dohEnabled = ($dohReg.EnableAutoDoh -ge 2)
    Add-Check -Category 'NetSec' -Check 'DNS-over-HTTPS' -Status $(if($dohEnabled){'Pass'}else{'Info'}) `
        -Value $(if($dohEnabled){'Enabled'}else{'Not configured'}) -Detail 'Encrypted DNS prevents eavesdropping'
} catch {}

Save-SectionScore -Section 'NetSec' -Category 'NetSec'

# ============================================================
# [11/15] BROWSER SECURITY
# ============================================================
Write-Host ''
Write-Host ('[11/15] ' + (L 'securityScan.section.browser' 'Browser Security')) -ForegroundColor White

# Edge SmartScreen
try {
    $ssReg = Get-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Edge\SmartScreenEnabled' -ErrorAction SilentlyContinue
    $ssOn = if ($ssReg -and $ssReg.'(Default)' -ne $null) { [bool]$ssReg.'(Default)' } else { $true } # default is on
    Add-Check -Category 'Browser' -Check 'Edge SmartScreen' -Status $(if($ssOn){'Pass'}else{'Warning'}) `
        -Value $(if($ssOn){'Enabled'}else{'Disabled'}) -Detail 'Phishing and malware URL blocking'
} catch {}

# Chrome extensions count
try {
    $chromePath = "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Extensions"
    $chromeExts = if (Test-Path $chromePath) { @(Get-ChildItem $chromePath -Directory -ErrorAction SilentlyContinue).Count } else { 0 }
    $st = if ($chromeExts -le 10) {'Pass'} elseif ($chromeExts -le 20) {'Info'} else {'Warning'}
    Add-Check -Category 'Browser' -Check 'Chrome Extensions' -Status $st `
        -Value "$chromeExts installed" -Detail 'Extensions increase attack surface'
} catch {}

# Edge extensions
try {
    $edgePath = "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Extensions"
    $edgeExts = if (Test-Path $edgePath) { @(Get-ChildItem $edgePath -Directory -ErrorAction SilentlyContinue).Count } else { 0 }
    Add-Check -Category 'Browser' -Check 'Edge Extensions' -Status $(if($edgeExts -le 10){'Pass'}else{'Info'}) `
        -Value "$edgeExts installed" -Detail 'Browser extensions'
} catch {}

Save-SectionScore -Section 'Browser' -Category 'Browser'

# ============================================================
# [12/15] POWERSHELL SECURITY
# ============================================================
Write-Host ''
Write-Host ('[12/15] ' + (L 'securityScan.section.powershell' 'PowerShell Security')) -ForegroundColor White

# Script Block Logging
try {
    $sblReg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -ErrorAction SilentlyContinue
    $sblOn = ($sblReg -and $sblReg.EnableScriptBlockLogging -eq 1)
    Add-Check -Category 'PSSecurity' -Check 'Script Block Logging' -Status $(if($sblOn){'Pass'}else{'Warning'}) `
        -Value $(if($sblOn){'Enabled'}else{'Not configured'}) -Detail 'Logs PowerShell script content for forensics'
    if (-not $sblOn) {
        Add-Finding -Severity 'Warning' -Title 'PS Script Block Logging disabled' `
            -Detail 'Malicious PowerShell activity will not be logged.' `
            -Action 'Enable Script Block Logging.' `
            -FixCommands @(@{Desc='Enable Script Block Logging';Cmd="New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -Force | Out-Null; Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -Name 'EnableScriptBlockLogging' -Value 1 -Type DWord; Write-Host 'Enabled'"}) -FixMinutes 1
    }
} catch {}

# Module Logging
try {
    $mlReg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ModuleLogging' -ErrorAction SilentlyContinue
    $mlOn = ($mlReg -and $mlReg.EnableModuleLogging -eq 1)
    Add-Check -Category 'PSSecurity' -Check 'Module Logging' -Status $(if($mlOn){'Pass'}else{'Info'}) `
        -Value $(if($mlOn){'Enabled'}else{'Not configured'}) -Detail 'Logs module usage'
} catch {}

# Constrained Language Mode
$clm = $ExecutionContext.SessionState.LanguageMode
Add-Check -Category 'PSSecurity' -Check 'Language Mode' -Status $(if($clm -eq 'ConstrainedLanguage'){'Pass'}else{'Info'}) `
    -Value $clm.ToString() -Detail 'ConstrainedLanguage limits attack capability'

# PowerShell v2 (downgrade attack)
try {
    $ps2 = Get-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2 -ErrorAction SilentlyContinue
    $ps2Enabled = ($ps2 -and $ps2.State -eq 'Enabled')
    Add-Check -Category 'PSSecurity' -Check 'PowerShell v2 (Downgrade)' -Status $(if(-not $ps2Enabled){'Pass'}else{'Warning'}) `
        -Value $(if($ps2Enabled){'INSTALLED - downgrade attack possible'}else{'Removed'}) -Detail 'PS v2 bypasses Script Block Logging and AMSI'
    if ($ps2Enabled) {
        Add-Finding -Severity 'Warning' -Title 'PowerShell v2 installed' `
            -Detail 'Attackers can downgrade to PS v2 to bypass logging and AMSI.' `
            -Action 'Remove PowerShell v2 feature.' `
            -FixCommands @(@{Desc='Remove PS v2';Cmd='Disable-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2Root -NoRestart; Write-Host "PS v2 removed. Reboot recommended."'}) -FixMinutes 2
    }
} catch {}

Save-SectionScore -Section 'PSSecurity' -Category 'PSSecurity'

# ============================================================
# [13/15] THREAT INDICATORS
# ============================================================
Write-Host ''
Write-Host ('[13/15] ' + (L 'securityScan.section.threats' 'Threat Indicators')) -ForegroundColor White

# Suspicious processes
$suspProcs = [System.Collections.ArrayList]::new()
try {
    $procs = Get-Process -ErrorAction Stop
    $suspPatterns = @('mimikatz','rubeus','lazagne','sharphound','bloodhound','procdump','psexec','cobalt','beacon','meterpreter','nc\.exe','ncat','netcat')
    foreach ($p in $procs) {
        $pName = $p.ProcessName.ToLower()
        foreach ($pat in $suspPatterns) {
            if ($pName -match $pat) {
                $null = $suspProcs.Add([PSCustomObject]@{Name=$p.ProcessName;PID=$p.Id;Path=$p.Path})
                break
            }
        }
    }
    Add-Check -Category 'Threats' -Check 'Suspicious Processes' -Status $(if($suspProcs.Count -eq 0){'Pass'}else{'Fail'}) `
        -Value "$($suspProcs.Count) found" -Detail 'Known offensive tool process names'
    if ($suspProcs.Count -gt 0) {
        Add-Finding -Severity 'Critical' -Title "$($suspProcs.Count) suspicious process(es) detected" `
            -Detail (($suspProcs | ForEach-Object {"$($_.Name) (PID $($_.PID))"}) -join ', ') `
            -Action 'Investigate immediately. Possible compromise.' `
            -FixCommands @(@{Desc='List and review suspicious processes';Cmd='Get-Process | Where-Object { $_.ProcessName -match "mimikatz|rubeus|lazagne|sharphound|bloodhound|procdump|psexec|cobalt|beacon|meterpreter" } | Format-Table ProcessName, Id, Path -AutoSize'})
    }
} catch {}

# Recently modified system files (last 24h)
try {
    $recentSys = @(Get-ChildItem "$env:SystemRoot\System32" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt (Get-Date).AddHours(-24) -and $_.Extension -match '\.(exe|dll|sys)$' } |
        Select-Object -First 10)
    Add-Check -Category 'Threats' -Check 'Recently Modified System Files (24h)' -Status $(if($recentSys.Count -le 5){'Pass'}else{'Info'}) `
        -Value "$($recentSys.Count) file(s)" -Detail 'EXE/DLL/SYS modified in System32 last 24 hours'
} catch {}

# Unusual network connections
try {
    $foreignConns = @(Get-NetTCPConnection -State Established -ErrorAction Stop |
        Where-Object { $_.RemoteAddress -notmatch '^(127\.|10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.|::1|0\.0\.0\.0)' } |
        Group-Object RemoteAddress | Sort-Object Count -Descending | Select-Object -First 5)
    $extCount = ($foreignConns | Measure-Object -Property Count -Sum).Sum
    Add-Check -Category 'Threats' -Check 'External Connections' -Status 'Info' `
        -Value "$extCount to $($foreignConns.Count) unique external IPs" -Detail 'Active outbound connections'
} catch {}

Save-SectionScore -Section 'Threats' -Category 'Threats'

# ============================================================
# [14/15] WINDOWS SECURITY FEATURES
# ============================================================
Write-Host ''
Write-Host ('[14/15] ' + (L 'securityScan.section.features' 'Windows Security Features')) -ForegroundColor White

# Windows Hello
try {
    $helloConfigured = Test-WindowsHelloEnrolled
    Add-Check -Category 'WinSec' -Check 'Windows Hello' -Status $(if($helloConfigured){'Pass'}else{'Info'}) `
        -Value $(if($helloConfigured){'Configured'}else{'Not detected'}) -Detail 'Windows Hello credential of the user running the scan'
} catch { Add-Check -Category 'WinSec' -Check 'Windows Hello' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# Audit Policy
try {
    $logonAudit = Get-LogonAuditSetting
    Add-Check -Category 'WinSec' -Check 'Logon Audit Policy' -Status $(if($logonAudit -eq 'Full'){'Pass'}elseif($logonAudit -in @('Success only','Failure only')){'Warning'}else{'Fail'}) `
        -Value $logonAudit -Detail 'Logon event auditing level'
} catch { Add-Check -Category 'WinSec' -Check 'Logon Audit Policy' -Status 'Undetermined' -Value 'Cannot query' -Detail $_.Exception.Message }

# BitLocker PIN
try {
    $blOsVol = Get-BitLockerVolume -ErrorAction SilentlyContinue | Where-Object {$_.VolumeType -eq 'OperatingSystem'} | Select-Object -First 1
    if ($blOsVol -and $blOsVol.ProtectionStatus -eq 'On') {
        $hasPin = ($blOsVol.KeyProtector | Where-Object {$_.KeyProtectorType -match 'TpmPin|Pin'})
        Add-Check -Category 'WinSec' -Check 'BitLocker PIN (Pre-Boot)' -Status $(if($hasPin){'Pass'}else{'Info'}) `
            -Value $(if($hasPin){'Configured'}else{'TPM-only (no pre-boot PIN)'}) -Detail 'Pre-boot authentication adds cold boot attack protection'
    }
} catch {}

Save-SectionScore -Section 'WinSec' -Category 'WinSec'

# ============================================================
# [15/15] SECURITY RISK SCORE
# ============================================================
Write-Host ''
Write-Host ('[15/15] ' + (L 'securityScan.section.riskScore' 'Computing Security Risk Score...')) -ForegroundColor White

$script:Stopwatch.Stop()
$ElapsedSec = [math]::Round($script:Stopwatch.Elapsed.TotalSeconds, 1)

$scoredChecks = @($script:Results | Where-Object {$_.Status -in @('Pass','Warning','Fail')})
$passCount = @($scoredChecks | Where-Object {$_.Status -eq 'Pass'}).Count
$warnCount = @($scoredChecks | Where-Object {$_.Status -eq 'Warning'}).Count
$failCount = @($scoredChecks | Where-Object {$_.Status -eq 'Fail'}).Count
$infoCount = @($script:Results | Where-Object {$_.Status -eq 'Info'}).Count
$undetCount = @($script:Results | Where-Object {$_.Status -eq 'Undetermined'}).Count
$totalScored = $scoredChecks.Count

$scorePct = if ($totalScored -gt 0){[math]::Round((($passCount+($warnCount*0.5))/$totalScored)*100,0)}else{0}
$grade = if ($scorePct -ge 95){'A+'} elseif ($scorePct -ge 90){'A'} elseif ($scorePct -ge 85){'A-'} elseif ($scorePct -ge 80){'B+'} elseif ($scorePct -ge 75){'B'} elseif ($scorePct -ge 70){'C+'} elseif ($scorePct -ge 65){'C'} elseif ($scorePct -ge 60){'D'} else {'F'}
$gradeColor = if ($scorePct -ge 80){'#4caf50'} elseif ($scorePct -ge 60){'#ff9800'} else {'#f44336'}

# Risk level
$critCount = @($script:Findings | Where-Object {$_.Severity -eq 'Critical'}).Count
$riskLevel = if ($critCount -ge 3) {'CRITICAL'} elseif ($critCount -ge 1 -or $failCount -ge 5) {'HIGH'} elseif ($warnCount -ge 10) {'MEDIUM'} elseif ($warnCount -ge 3) {'LOW'} else {'MINIMAL'}
$riskColor = switch ($riskLevel) {'CRITICAL'{'#f44336'}'HIGH'{'#ff5722'}'MEDIUM'{'#ff9800'}'LOW'{'#ffca28'}default{'#4caf50'}}

Write-Host ''
Write-Host '============================================================' -ForegroundColor Magenta
Write-Host ('  ' + (L 'securityScan.summary.complete' 'SECURITY POSTURE ASSESSMENT COMPLETE')) -ForegroundColor Magenta
$riskLabel = switch ($riskLevel) {
    'CRITICAL' { L 'securityScan.risk.critical' 'CRITICAL' }
    'HIGH'     { L 'securityScan.risk.high' 'HIGH' }
    'MEDIUM'   { L 'securityScan.risk.medium' 'MEDIUM' }
    'LOW'      { L 'securityScan.risk.low' 'LOW' }
    default    { L 'securityScan.risk.minimal' 'MINIMAL' }
}
Write-Host ('  ' + (L 'securityScan.summary.grade' 'Grade: {grade} ({pct}%) | Risk: {risk}' @{ grade = $grade; pct = $scorePct; risk = $riskLabel })) -ForegroundColor $(if($scorePct -ge 80){'Green'}elseif($scorePct -ge 60){'Yellow'}else{'Red'})
Write-Host ('  ' + (L 'securityScan.summary.elapsed' '{count} checks in {sec} sec' @{ count = $script:CheckCount; sec = $ElapsedSec })) -ForegroundColor Gray
Write-Host ('  ' + (L 'securityScan.summary.breakdown' '{count} checks: {pass} confirmed, {undet} could not be determined, {attention} need attention, {info} informational' @{ count = $script:CheckCount; pass = $passCount; undet = $undetCount; attention = ($warnCount + $failCount); info = $infoCount })) -ForegroundColor Gray
Write-Host ('  ' + (L 'securityScan.summary.counts' 'Pass: {pass} | Warn: {warn} | Fail: {fail} | Undetermined: {undet} | Info: {info}' @{ pass = $passCount; warn = $warnCount; fail = $failCount; undet = $undetCount; info = $infoCount })) -ForegroundColor Gray
Write-Host ('  ' + (L 'securityScan.summary.critical' 'Critical findings: {count}' @{ count = $critCount })) -ForegroundColor $(if($critCount -eq 0){'Green'}else{'Red'})
Write-Host '============================================================' -ForegroundColor Magenta

# Executive Summary
$ExecSummary = "Security posture grade $grade ($scorePct%). Risk level: $riskLevel. " +
    "$($script:CheckCount) checks performed across $($script:SectionScores.Count) security domains. " +
    "$passCount passed, $warnCount warnings, $failCount failures, $critCount critical finding(s). " +
    "$(if ($script:Findings.Count -eq 0){'No remediation needed.'}else{"$($script:Findings.Count) finding(s) with hardening commands."})"

# ============================================================
# INTERACTIVE HARDENING MENU
# ============================================================
$actionableFindings = @($script:Findings | Where-Object {$_.FixCommands -and $_.FixCommands.Count -gt 0} |
    Sort-Object @{Expression={switch($_.Severity){'Critical'{0}'Warning'{1}default{2}}}}, FixMinutes)

if ($actionableFindings.Count -gt 0) {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host ('  ' + (L 'securityScan.menu.title' 'SECURITY HARDENING MENU')) -ForegroundColor Yellow
    Write-Host ('  ' + (L 'securityScan.menu.count' '{count} finding(s) | Critical first, quick wins first' @{ count = $actionableFindings.Count })) -ForegroundColor Gray
    Write-Host '============================================================' -ForegroundColor Yellow
    Write-Host ''

    $fixIndex = 0
    foreach ($af in $actionableFindings) {
        $fixIndex++
        $sevColor = switch ($af.Severity) {'Critical'{'Red'}'Warning'{'Yellow'}default{'Cyan'}}
        $tags = "$(if($af.FixMinutes -le 2){' [' + (L 'securityScan.menu.quick' 'QUICK') + ']'}else{''})$(if($af.CIS){" [$($af.CIS)]"})"
        Write-Host "  [$fixIndex] $(Get-SeverityLabel $af.Severity): $($af.Title)$tags" -ForegroundColor $sevColor
        Write-Host "      $($af.Detail)" -ForegroundColor Gray
        $ci = 0; foreach ($fc in $af.FixCommands) { $ci++; Write-Host "      ${fixIndex}.${ci} - $($fc.Desc)" -ForegroundColor DarkCyan }
        Write-Host ''
    }
    Write-Host ('  ' + (L 'securityScan.menu.help' 'fix# (e.g. 1.2) | ALL (hardening script) | SKIP')) -ForegroundColor Gray; Write-Host ''

    $keepAsking = $true
    while ($keepAsking) {
        $choice = Read-Host ('  ' + (L 'securityScan.menu.prompt' 'Enter choice'))
        $ct = $choice.Trim().ToUpper()
        # TOUT and PASSER are what the French help line offers; both words work in
        # either language.
        if ($ct -eq 'SKIP' -or $ct -eq 'PASSER' -or $ct -eq '') { $keepAsking = $false }
        elseif ($ct -eq 'ALL' -or $ct -eq 'TOUT') {
            $rp = Join-Path $ReportsPath "SecurityHarden_${Hostname}_${Timestamp}.ps1"
            $lns = [System.Collections.ArrayList]::new()
            $null = $lns.Add("# Kivigi - Security Hardening Script | $DateHuman | $Hostname")
            $null = $lns.Add("# REVIEW EACH COMMAND BEFORE RUNNING. Some require reboot.")
            $null = $lns.Add("#Requires -RunAsAdministrator`n")
            $fi = 0; foreach ($af in $actionableFindings) { $fi++
                $null = $lns.Add("# === [$fi] $($af.Severity.ToUpper()): $($af.Title) $(if($af.CIS){"[$($af.CIS)]"}) ===")
                foreach ($fc in $af.FixCommands) { $null = $lns.Add("`n# $($fc.Desc)"); $null = $lns.Add($fc.Cmd) }; $null = $lns.Add("") }
            ($lns -join "`r`n") | Out-File -FilePath $rp -Encoding UTF8 -Force
            Write-Host ('  ' + (L 'securityScan.menu.saved' 'Hardening script: {path}' @{ path = $rp })) -ForegroundColor Green; $keepAsking = $false
        }
        elseif ($ct -match '^(\d+)\.(\d+)$') {
            $fN=[int]$Matches[1]; $cN=[int]$Matches[2]
            if ($fN -ge 1 -and $fN -le $actionableFindings.Count) {
                $tf=$actionableFindings[$fN-1]
                if ($cN -ge 1 -and $cN -le $tf.FixCommands.Count) {
                    $tc=$tf.FixCommands[$cN-1]; Write-Host ('  ' + (L 'securityScan.menu.running' 'Running: {desc}' @{ desc = $tc.Desc })) -ForegroundColor Yellow
                    $cf=Read-Host ('  ' + (L 'securityScan.menu.confirm' 'Execute? (Y/N)'))
                    if($cf.Trim() -match '^[YyOo]'){try{Invoke-Expression $tc.Cmd;Write-Host ('  ' + (L 'securityScan.menu.done' 'Done.')) -ForegroundColor Green}catch{Write-Host ('  ' + (L 'securityScan.menu.error' 'Error: {message}' @{ message = $_.Exception.Message })) -ForegroundColor Red}}; Write-Host ''
                } else {Write-Host ('  ' + (L 'securityScan.menu.invalidCmd' 'Invalid cmd#')) -ForegroundColor Red}
            } else {Write-Host ('  ' + (L 'securityScan.menu.invalidFix' 'Invalid fix#')) -ForegroundColor Red}
        } else {Write-Host ('  ' + (L 'securityScan.menu.usage' 'Use: 1.2, ALL, or SKIP')) -ForegroundColor Red}
    }
}

# ============================================================
# HTML REPORT
# ============================================================
Write-Host ''; Write-Host (L 'securityScan.report.generating' 'Generating HTML report...') -ForegroundColor Gray
$ReportFile = Join-Path $ReportsPath "SecurityScan_${Hostname}_${Timestamp}.html"
# One version for the product, read from CONFIG\version.json (7.0-D2).
# Engine-specific numbers (v1.0, v2.0, ...) printed here disagreed with
# the product and with each other.
$ProductVersion = ''
try { $ProductVersion = 'v' + [string](Get-Content -LiteralPath (Join-Path (Join-Path $ProjectRoot 'CONFIG') 'version.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).product } catch { }
if ($ProductVersion -eq 'v') { $ProductVersion = '' }

# The report follows the operator's language, even when Invoke-Kivigi
# pinned this run's console to English (KIVIGI_REPORT_LANGUAGE).
$reportLocalePrev = ''
if ($script:SsLocaleReady) { try { $reportLocalePrev = Enter-ReportLocale } catch { } }
# Machine-readable summary for New-IncidentReport (v0.10.1). The visible
# report text follows the console language, so readers must not scrape it.
$reportDataBlock = ''
try {
    $rdFindings = @(@($script:Results) | Where-Object { $_.Status -eq 'Warning' -or $_.Status -eq 'Fail' } | Select-Object -First 20 | ForEach-Object { [ordered]@{ check = [string]$_.Check; value = [string]$_.Value } })
    $rdJson = [ordered]@{ schema = 1; engine = 'SecurityScan'; grade = [string]$grade; pct = [int]$scorePct; pass = [int]$passCount; warn = [int]$warnCount; fail = [int]$failCount; checks = [int]($passCount + $warnCount + $failCount); findings = $rdFindings } | ConvertTo-Json -Depth 4 -Compress
    $reportDataBlock = '<script type="application/json" id="kivigi-report-data">' + ($rdJson -replace '</', '<\/') + '</script>'
} catch { }
$reportLang = 'en'
if ($script:SsLocaleReady) { try { $reportLang = Get-CurrentLocale } catch { } }
$statusText = @{
    'Pass'         = (L 'securityScan.html.status.pass' 'Pass')
    'Warning'      = (L 'securityScan.html.status.warning' 'Warning')
    'Fail'         = (L 'securityScan.html.status.fail' 'Fail')
    'Info'         = (L 'securityScan.html.status.info' 'Info')
    'Undetermined' = (L 'securityScan.html.status.undetermined' 'Undetermined')
}
$riskText = switch ($riskLevel) {
    'CRITICAL' { L 'securityScan.html.risk.critical' 'CRITICAL RISK' }
    'HIGH'     { L 'securityScan.html.risk.high' 'HIGH RISK' }
    'MEDIUM'   { L 'securityScan.html.risk.medium' 'MEDIUM RISK' }
    'LOW'      { L 'securityScan.html.risk.low' 'LOW RISK' }
    default    { L 'securityScan.html.risk.minimal' 'MINIMAL RISK' }
}
$execSummaryHtml = (L 'securityScan.html.exec.body' 'Security posture grade {grade} ({pct}%), {risk}. {checks} checks performed across {domains} security domains. {pass} passed, {warn} warnings, {fail} failures, {crit} critical finding(s).' @{
    grade = $grade; pct = $scorePct; risk = $riskText; checks = $script:CheckCount; domains = $script:SectionScores.Count
    pass = $passCount; warn = $warnCount; fail = $failCount; crit = $critCount }) + ' ' +
    $(if ($script:Findings.Count -eq 0) { L 'securityScan.html.exec.noFix' 'No remediation needed.' } else { L 'securityScan.html.exec.fixes' '{count} finding(s) with hardening commands.' @{ count = $script:Findings.Count } })

# Section score bars
$catBarsHtml = ''
foreach ($cs in $script:SectionScores) {
    $bc = if ($cs.Score -ge 80){'#4caf50'} elseif ($cs.Score -ge 60){'#ff9800'} else {'#f44336'}
    $catBarsHtml += "<div class='cb-row'><div class='cb-label'>$($cs.Section)</div><div class='cb-track'><div class='cb-fill' style='width:$($cs.Score)%;background:$bc'></div></div><div class='cb-val' style='color:$bc'>$($cs.Score)%</div></div>"
}

# Findings HTML
$fHtml=''; $fi2=0
if ($script:Findings.Count -gt 0) {
    foreach ($f in $script:Findings) {
        $fi2++; $svc=switch($f.Severity){'Critical'{'finding-critical'}'Warning'{'finding-warning'}default{'finding-info'}}
        $svi=switch($f.Severity){'Critical'{'&#10007;'}'Warning'{'&#9888;'}default{'&#8505;'}}
        $cisTag = if ($f.CIS) {"<span class='cis-tag'>$($f.CIS)</span>"} else {''}
        $fxB=''; if($f.FixCommands -and $f.FixCommands.Count -gt 0){
            $ci2='';$cx=0; foreach($fc in $f.FixCommands){$cx++;$cid="fix-${fi2}-${cx}"
                $esc=$fc.Cmd -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;' -replace '"','&quot;'
                $ci2+="<div class='fix-item'><div class='fix-desc'>$($fc.Desc)</div><div class='fix-cmd-wrap'><pre class='fix-cmd' id='$cid'>$esc</pre><button class='copy-btn' onclick=`"copyCmd('$cid')`">$(L 'securityScan.html.copy' 'Copy')</button></div></div>"}
            $fxB="<div class='fix-block'><div class='fix-header' onclick='toggleFix(this)'><span class='fix-arrow'>&#9654;</span> $(L 'securityScan.html.fixCommands' '{count} hardening command(s)' @{ count = $f.FixCommands.Count })$(if($f.FixMinutes -le 2){" <span style='color:#4caf50'>[" + (L 'securityScan.menu.quick' 'QUICK') + "]</span>"})</div><div class='fix-body' style='display:none'>$ci2</div></div>"
        }
        $fHtml+="<div class='finding-card $svc'><div class='finding-title'>$svi $(Get-SeverityLabel $f.Severity): $($f.Title) $cisTag</div><div class='finding-detail'>$($f.Detail)</div><div class='finding-action'><strong>$(L 'securityScan.html.action' 'Action:')</strong> $($f.Action)</div>$fxB</div>"
    }
} else { $fHtml='<div class="finding-card finding-info"><div class="finding-title">&#10003; ' + (L 'securityScan.html.noFindings' 'No findings - system is hardened') + '</div></div>' }

# Check rows
$crHtml = foreach($r in $script:Results){
    $sc=switch($r.Status){'Pass'{'status-pass'}'Warning'{'status-warn'}'Fail'{'status-fail'}'Undetermined'{'status-undet'}default{'status-info'}}
    $si=switch($r.Status){'Pass'{'&#10003;'}'Warning'{'&#9888;'}'Fail'{'&#10007;'}'Undetermined'{'&#8212;'}default{'&#8505;'}}
    "<tr><td>$($r.Number)</td><td>$($r.Category)</td><td>$($r.Check)</td><td class='$sc'>$si $(if ($statusText.ContainsKey([string]$r.Status)) { $statusText[[string]$r.Status] } else { $r.Status })</td><td>$($r.Value)</td><td class='detail-cell'>$($r.Detail)</td></tr>"
}

$HtmlContent = @"
<!DOCTYPE html><html lang="$reportLang"><head><meta charset="UTF-8">$reportDataBlock<meta name="viewport" content="width=device-width,initial-scale=1.0">
<title>$(L 'securityScan.html.htmlTitle' 'Kivigi - Security | {host}' @{ host = $Hostname })</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}body{font-family:'Segoe UI',Tahoma,sans-serif;background:#08081a;color:#d8dce6;padding:24px;line-height:1.5}.rc{max-width:1200px;margin:0 auto}
.hdr{background:linear-gradient(135deg,#1a0820,#2a1040);border-radius:14px;padding:28px 32px;margin-bottom:24px;border:1px solid #3a1860}.hdr-title{font-size:1.6em;font-weight:800;color:#ce93d8}.hdr-sub{font-size:0.88em;color:#9070a0;margin-top:2px}.hdr-bar{display:flex;flex-wrap:wrap;gap:20px;margin-top:16px;padding-top:14px;border-top:1px solid #3a1860}.hdr-item{font-size:0.8em}.hdr-lbl{color:#7050a0}.hdr-val{color:#c8a8e0;font-weight:600}
.grade{background:linear-gradient(135deg,#100818,#1a1028);border-radius:14px;padding:24px 32px;margin-bottom:24px;border:1px solid #2a1848;display:flex;align-items:center;gap:32px}.grade-circle{width:92px;height:92px;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:2.1em;font-weight:900;flex-shrink:0;border:5px solid}.grade-det{flex:1}.grade-score{font-size:1.1em;font-weight:700}.grade-track{width:100%;height:14px;background:#141420;border-radius:7px;overflow:hidden;margin:8px 0}.grade-fill{height:100%;border-radius:7px}.grade-stats{display:flex;gap:20px;font-size:0.82em;margin-top:4px}.st-p{color:#4caf50}.st-w{color:#ff9800}.st-f{color:#f44336}.st-i{color:#64b5f6}
.risk-badge{display:inline-block;padding:4px 14px;border-radius:20px;font-weight:800;font-size:0.85em;margin-left:12px;letter-spacing:1px}
.exec{background:#0c0818;border:1px solid #1c1838;border-radius:12px;padding:18px 24px;margin-bottom:24px;font-size:0.9em;color:#a090b8;line-height:1.65}.exec-title{font-weight:700;color:#ce93d8;margin-bottom:6px}
.stitle{font-size:1.05em;font-weight:700;color:#ce93d8;margin:24px 0 12px;padding-bottom:6px;border-bottom:1px solid #2a1848;display:flex;align-items:center;gap:8px}.stitle .badge{background:#2a1848;color:#9070a0;font-size:0.68em;padding:2px 7px;border-radius:10px}
.two-col{display:flex;gap:20px;flex-wrap:wrap;margin-bottom:20px}.two-col>div{flex:1;min-width:280px}
.cb-row{display:flex;align-items:center;gap:10px;margin-bottom:6px}.cb-label{width:100px;font-size:0.78em;color:#a090b8;font-weight:600;flex-shrink:0}.cb-track{flex:1;height:14px;background:#141420;border-radius:4px;overflow:hidden}.cb-fill{height:100%;border-radius:4px}.cb-val{width:45px;font-size:0.78em;font-weight:700;text-align:right}
.finding-card{border-radius:10px;padding:12px 16px;margin-bottom:10px;border-left:5px solid}.finding-critical{background:#1a0808;border-color:#f44336}.finding-warning{background:#1a1408;border-color:#ff9800}.finding-info{background:#080c18;border-color:#64b5f6}.finding-title{font-weight:700;margin-bottom:3px;font-size:0.92em}.finding-detail{font-size:0.82em;color:#8888a8}.finding-action{font-size:0.8em;color:#a0a0b8;margin-top:4px}
.cis-tag{background:#1a2858;color:#64b5f6;padding:1px 6px;border-radius:4px;font-size:0.72em;font-weight:600;margin-left:6px}
.fix-block{margin-top:8px;border:1px solid #2a1848;border-radius:8px;overflow:hidden}.fix-header{background:#140c28;padding:8px 12px;cursor:pointer;font-size:0.82em;font-weight:600;color:#ce93d8;display:flex;align-items:center;gap:6px;user-select:none}.fix-header:hover{background:#1a1038}.fix-arrow{font-size:0.65em;transition:transform 0.2s;display:inline-block}.fix-arrow.open{transform:rotate(90deg)}.fix-body{padding:10px 12px;background:#0a0618}.fix-item{margin-bottom:10px}.fix-desc{font-size:0.78em;color:#9080b4;font-weight:600;margin-bottom:3px}.fix-cmd-wrap{position:relative}.fix-cmd{background:#060410;border:1px solid #1a1040;border-radius:6px;padding:8px 10px;font-family:'Cascadia Code','Consolas',monospace;font-size:0.75em;color:#a8d0a8;white-space:pre-wrap;word-break:break-all;margin:0}.copy-btn{position:absolute;top:4px;right:4px;background:#2a1848;color:#ce93d8;border:1px solid #3a2868;border-radius:4px;padding:2px 8px;font-size:0.68em;cursor:pointer}.copy-btn:hover{background:#3a2868}
table{width:100%;border-collapse:collapse;margin-bottom:14px;font-size:0.78em}th{background:#100818;color:#ce93d8;padding:8px 10px;text-align:left;font-weight:600;border-bottom:2px solid #2a1848;position:sticky;top:0}td{padding:7px 10px;border-bottom:1px solid #151528;vertical-align:top}tr:hover{background:#0e0820}.detail-cell{max-width:300px;word-break:break-all;color:#6868a0;font-size:0.88em}.status-pass{color:#4caf50;font-weight:600}.status-warn{color:#ff9800;font-weight:600}.status-fail{color:#f44336;font-weight:600}.status-info{color:#64b5f6;font-weight:600}.status-undet{color:#9a8f7a;font-weight:600}
details{background:#0c0820;border:1px solid #1a1840;border-radius:10px;margin-bottom:16px;overflow:hidden}summary{cursor:pointer;padding:12px 18px;font-weight:600;color:#9080b4;font-size:0.92em;user-select:none;list-style:none;display:flex;align-items:center;gap:6px}summary:hover{background:#101030}summary::-webkit-details-marker{display:none}summary::before{content:'\\25B6';font-size:0.65em;transition:transform 0.2s;display:inline-block;color:#6050a0}details[open] summary::before{transform:rotate(90deg)}details .sect-body{padding:14px 18px;overflow-x:auto}
.ftr{text-align:center;padding:18px;color:#2a2a4a;font-size:0.75em;border-top:1px solid #151528;margin-top:24px}
@media print{body{background:#fff!important;color:#222!important;padding:8px}.hdr,.grade,.exec,details,.finding-card{background:#f8f8fc!important;border-color:#ddd!important;color:#222!important;-webkit-print-color-adjust:exact;print-color-adjust:exact}.fix-cmd{background:#f0f0f0!important;color:#1a3a1a!important}.copy-btn{display:none!important}th{background:#f0e8f8!important;color:#4a2868!important}td{border-color:#ddd!important;color:#333!important}.status-pass{color:#1b7a1b!important}.status-warn{color:#b36b00!important}.status-fail{color:#c62828!important}.status-info{color:#1565c0!important}.status-undet{color:#6b6355!important}}
</style></head><body><div class="rc">
<div class="hdr"><div class="hdr-title">$(L 'securityScan.html.title' 'Kivigi -- Security Posture Report')</div><div class="hdr-sub">$(L 'securityScan.html.subtitle' '{count}-section security analysis with CIS benchmark mapping and interactive hardening' @{ count = $script:SectionScores.Count })</div><div class="hdr-bar"><div class="hdr-item"><span class="hdr-lbl">$(L 'securityScan.html.meta.host' 'Host')</span> <span class="hdr-val">$Hostname</span></div><div class="hdr-item"><span class="hdr-lbl">$(L 'securityScan.html.meta.date' 'Date')</span> <span class="hdr-val">$DateHuman</span></div><div class="hdr-item"><span class="hdr-lbl">$(L 'securityScan.html.meta.checks' 'Checks')</span> <span class="hdr-val">$($script:CheckCount)</span></div><div class="hdr-item"><span class="hdr-lbl">$(L 'securityScan.html.meta.duration' 'Duration')</span> <span class="hdr-val">${ElapsedSec}s</span></div><div class="hdr-item"><span class="hdr-lbl">$(L 'securityScan.html.meta.engine' 'Engine')</span> <span class="hdr-val">SecurityScan $ProductVersion</span></div><div class="hdr-item"><span class="hdr-lbl">$(L 'securityScan.html.meta.elevation' 'Elevation')</span> <span class="hdr-val">$(if($script:IsAdmin){L 'securityScan.html.meta.admin' 'Administrator'}else{L 'securityScan.html.meta.standardUser' 'Standard user'})</span></div></div></div>
<div class="grade"><div class="grade-circle" style="background:${gradeColor}18;border-color:$gradeColor;color:$gradeColor">$grade</div><div class="grade-det"><div class="grade-score">$(L 'securityScan.html.score' 'Security Score: {pct}%' @{ pct = $scorePct }) <span class="risk-badge" style="background:${riskColor}22;color:$riskColor;border:1px solid $riskColor">$riskText</span></div><div class="grade-track"><div class="grade-fill" style="width:${scorePct}%;background:linear-gradient(90deg,$gradeColor,${gradeColor}66)"></div></div><div class="grade-stats"><span class="st-p">$passCount $(L 'securityScan.html.stat.pass' 'Pass')</span><span class="st-w">$warnCount $(L 'securityScan.html.stat.warn' 'Warn')</span><span class="st-f">$failCount $(L 'securityScan.html.stat.fail' 'Fail')</span><span class="st-i">$infoCount $(L 'securityScan.html.stat.info' 'Info')</span><span style="color:#f44336;font-weight:700">$critCount $(L 'securityScan.html.stat.critical' 'Critical')</span></div></div></div>
<div class="exec"><div class="exec-title">$(L 'securityScan.html.exec.title' 'Executive Summary')</div>$execSummaryHtml</div>
<div class="stitle">$(L 'securityScan.html.domainScores' 'Security Domain Scores')</div>$catBarsHtml
<div class="stitle">$(L 'securityScan.html.findings' 'Findings &amp; Hardening') <span class="badge">$($script:Findings.Count)</span></div>$fHtml
<details open><summary>$(L 'securityScan.html.allChecks' 'All Checks ({count})' @{ count = $script:CheckCount })</summary><div class="sect-body"><table><tr><th>#</th><th>$(L 'securityScan.html.col.domain' 'Domain')</th><th>$(L 'securityScan.html.col.check' 'Check')</th><th>$(L 'securityScan.html.col.status' 'Status')</th><th>$(L 'securityScan.html.col.value' 'Value')</th><th>$(L 'securityScan.html.col.detail' 'Detail')</th></tr>$($crHtml -join '')</table></div></details>
<div class="ftr">$(L 'securityScan.html.footer' 'Kivigi {version} -- Security Posture Engine | {date} | {checks} checks across {domains} domains in {sec}s | {host}' @{ version = $ProductVersion; date = $DateHuman; checks = $script:CheckCount; domains = $script:SectionScores.Count; sec = $ElapsedSec; host = $Hostname })</div>
</div><script>
function copyCmd(id){var el=document.getElementById(id);if(navigator.clipboard)navigator.clipboard.writeText(el.textContent).then(function(){var b=event.target;b.textContent='$(L 'securityScan.html.copied' 'Copied!')';setTimeout(function(){b.textContent='$(L 'securityScan.html.copy' 'Copy')'},2000)})}
function toggleFix(h){var b=h.nextElementSibling,a=h.querySelector('.fix-arrow');if(b.style.display==='none'){b.style.display='block';a.classList.add('open')}else{b.style.display='none';a.classList.remove('open')}}
</script></body></html>
"@

$HtmlContent | Out-File -FilePath $ReportFile -Encoding UTF8 -Force
if ($script:SsLocaleReady) { try { Exit-ReportLocale -Previous $reportLocalePrev } catch { } }

# Kivigi-ANSSI-JSON-Sidecar-Marker - DO NOT REMOVE (idempotency check anchor)
try {
    $jsonFile = Join-Path $LogsPath ("SecurityScan_${Hostname}_${Timestamp}.json")
    $reportData = [PSCustomObject]@{
        Engine     = 'SecurityScan'
        Version    = '1.0'
        Hostname   = $Hostname
        Timestamp  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Summary    = @{
            Total    = ($script:Results | Measure-Object).Count
            Pass     = ($script:Results | Where-Object { $_.Status -eq 'Pass' }    | Measure-Object).Count
            Warning  = ($script:Results | Where-Object { $_.Status -eq 'Warning' } | Measure-Object).Count
            Fail     = ($script:Results | Where-Object { $_.Status -eq 'Fail' }    | Measure-Object).Count
            Info     = ($script:Results | Where-Object { $_.Status -eq 'Info' }    | Measure-Object).Count
        }
        Checks     = @($script:Results)
        Findings   = @($script:Findings)
    }
    $reportData | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $jsonFile -Encoding UTF8 -Force
    Write-Host "  JSON  : $jsonFile" -ForegroundColor DarkGray
} catch {
    Write-Host ('  [WARN] ' + (L 'securityScan.report.jsonFailed' 'JSON sidecar failed: {message}' @{ message = $_.Exception.Message })) -ForegroundColor Yellow
}
Write-Host ('  ' + (L 'securityScan.report.path' 'Report: {path}' @{ path = $ReportFile })) -ForegroundColor Green
Write-Host "  Start-Process `"$ReportFile`"" -ForegroundColor Yellow
Write-Host ''
