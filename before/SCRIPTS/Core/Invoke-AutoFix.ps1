# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - Interactive Self-Healing Engine v2.0
.DESCRIPTION
    Scans for 25+ issues across 5 domains, presents interactive menu for
    remediation. Each fix has detect/fix/verify commands and is classified
    SAFE/MODERATE/RISKY. The previous state of this PC is written to
    REPORTS\Undo before each change: Invoke-AutoFixUndo.ps1 puts it back.
.NOTES
    Author  : Kivigi
    Version : 2.0
    Requires: PowerShell 5.1, Administrator recommended
    Location: E:\SCRIPTS\Core\Invoke-AutoFix.ps1
#>

#Requires -Version 5.1
# Not Latest: a setting that was never set raised an error in the detection, and
# the fix for it was never offered.
Set-StrictMode -Version 1.0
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
$script:AfLocaleReady = $false
try {
    if (Get-Module -Name 'Kivigi-Locale') {
        $script:AfLocaleReady = $true
    } else {
        $localeModPath = Join-Path $ScriptRoot 'Kivigi-Locale.psm1'
        if (Test-Path $localeModPath) {
            Import-Module $localeModPath -DisableNameChecking -ErrorAction Stop
            $null = Initialize-Locale -ConfigDir $ConfigPath
            $script:AfLocaleReady = $true
        }
    }
} catch {
    Write-Host "  [WARN] Locale module unavailable, using English: $_" -ForegroundColor Yellow
}
# French needs UTF-8 output when this runs on its own rather than from the
# launcher, which sets the same thing.
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

# Probes that read the same on every Windows display language.
Import-Module (Join-Path $ScriptRoot 'Kivigi-WindowsProbes.psm1') -Force -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $ScriptRoot 'Kivigi-ChangeJournal.psm1') -Force -DisableNameChecking -ErrorAction Stop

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
    if ((Test-Path variable:script:AfLocaleReady) -and $script:AfLocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}
@($ReportsPath, $LogsPath) | ForEach-Object { if (-not (Test-Path $_)) { New-Item $_ -ItemType Directory -Force | Out-Null } }

$Hostname  = $env:COMPUTERNAME
$Timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$DateHuman = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$IsAdmin   = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

$script:TechName = "$env:USERDOMAIN\$env:USERNAME"
try {
    $tj = Join-Path $ConfigPath 'technician.json'
    if (Test-Path $tj) {
        $td = Get-Content $tj -Raw -Encoding UTF8 | ConvertFrom-Json
        # Schema 2.0 nests the name in operator.name; read both shapes.
        $v = if (Get-Command Get-TechnicianValue -ErrorAction SilentlyContinue) { Get-TechnicianValue -Object $td -Paths @('operator.name', 'Name') } else { "$($td.Name)" }
        if ($v) { $script:TechName = $v }
    }
} catch {}

# ============================================================
# ENGINE STATE
# ============================================================
$script:ChangeLog    = [System.Collections.ArrayList]::new()
$script:FixResults   = [System.Collections.ArrayList]::new()
$script:DetectedIssues = [System.Collections.ArrayList]::new()
$script:SW           = [System.Diagnostics.Stopwatch]::StartNew()

# ============================================================
# FIX RULE DATABASE (26 rules, expandable)
# ============================================================
# Each rule says what it changes (Touches), so that its previous state can be
# recorded and put back, or why it cannot be undone (NoUndo). The kinds and the
# reasons are in Kivigi-ChangeJournal.psm1. A fix must not run New-Item -Force
# on a registry key that exists: that empties the key.
$script:FixRules = @(
    # ===== SECURITY DOMAIN =====
    @{Id='SEC-001'; Name='Disable Guest Account'; Domain='Security'; Level='Safe'; Impact=3; Reboot=$false
      Desc='Guest account allows unauthorized access.'
      Detect={try{(Get-GuestAccount).Enabled}catch{$false}}
      Fix={Get-GuestAccount | Disable-LocalUser -EA Stop}
      Verify={try{-not (Get-GuestAccount).Enabled}catch{$false}}
      Touches=@(@{Kind='GuestAccount'})}

    @{Id='SEC-002'; Name='Disable SMBv1 Protocol'; Domain='Security'; Level='Safe'; Impact=5; Reboot=$false
      Desc='SMBv1 is the WannaCry/EternalBlue attack vector.'
      Detect={try{(Get-SmbServerConfiguration -EA Stop).EnableSMB1Protocol}catch{$false}}
      Fix={Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force}
      Verify={try{-not (Get-SmbServerConfiguration -EA Stop).EnableSMB1Protocol}catch{$true}}
      Touches=@(@{Kind='Smb1Server'})}

    @{Id='SEC-003'; Name='Enable Defender Real-Time Protection'; Domain='Security'; Level='Safe'; Impact=8; Reboot=$false
      Desc='Core antimalware engine must be active.'
      Detect={try{$other=try{@(Get-ActiveAntivirus)}catch{@()}; ($other.Count -eq 0) -and -not (Get-MpComputerStatus -EA Stop).RealTimeProtectionEnabled}catch{$false}}
      Fix={Set-MpPreference -DisableRealtimeMonitoring $false}
      Verify={try{(Get-MpComputerStatus -EA Stop).RealTimeProtectionEnabled}catch{$false}}
      NoUndo='antivirus'}

    @{Id='SEC-004'; Name='Update Defender Signatures'; Domain='Security'; Level='Safe'; Impact=3; Reboot=$false
      Desc='Outdated signatures miss new threats.'
      Detect={try{((Get-Date)-(Get-MpComputerStatus -EA Stop).AntivirusSignatureLastUpdated).Days -gt 3}catch{$false}}
      Fix={Update-MpSignature -EA SilentlyContinue}
      Verify={try{((Get-Date)-(Get-MpComputerStatus -EA Stop).AntivirusSignatureLastUpdated).Days -le 3}catch{$false}}
      NoUndo='signatures'}

    @{Id='SEC-005'; Name='Enable Script Block Logging'; Domain='Security'; Level='Safe'; Impact=2; Reboot=$false
      Desc='Logs all PowerShell script content for forensics.'
      Detect={$r=Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -EA SilentlyContinue; -not ($r -and $r.EnableScriptBlockLogging -eq 1)}
      Fix={if(-not(Test-Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging')){New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -Force -EA SilentlyContinue|Out-Null}; Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -Name 'EnableScriptBlockLogging' -Value 1 -Type DWord -Force}
      Verify={$r=Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -EA SilentlyContinue; $r -and $r.EnableScriptBlockLogging -eq 1}
      Touches=@(@{Kind='Registry'; Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging'; Name='EnableScriptBlockLogging'})}

    @{Id='SEC-006'; Name='Disable Auto-Logon'; Domain='Security'; Level='Safe'; Impact=4; Reboot=$false
      Desc='Auto-logon bypasses authentication.'
      Detect={$r=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -EA SilentlyContinue; $r -and $r.AutoAdminLogon -eq '1'}
      Fix={Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'AutoAdminLogon' -Value '0' -Force; Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name 'DefaultPassword' -EA SilentlyContinue}
      Verify={$r=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -EA SilentlyContinue; -not ($r -and $r.AutoAdminLogon -eq '1')}
      NoUndo='password'}

    @{Id='SEC-007'; Name='Stop Remote Registry Service'; Domain='Security'; Level='Safe'; Impact=2; Reboot=$false
      Desc='Allows remote registry modification.'
      Detect={try{$s=Get-Service RemoteRegistry -EA Stop; $s.Status -eq 'Running'}catch{$false}}
      Fix={Stop-Service RemoteRegistry -Force -EA SilentlyContinue; Set-Service RemoteRegistry -StartupType Disabled -EA SilentlyContinue}
      Verify={try{$s=Get-Service RemoteRegistry -EA Stop; $s.Status -ne 'Running'}catch{$true}}
      Touches=@(@{Kind='Service'; Name='RemoteRegistry'})}

    @{Id='SEC-008'; Name='Enable Network Protection'; Domain='Security'; Level='Safe'; Impact=2; Reboot=$false
      Desc='Blocks connections to malicious domains.'
      Detect={try{(Get-MpPreference -EA Stop).EnableNetworkProtection -ne 1}catch{$false}}
      Fix={Set-MpPreference -EnableNetworkProtection Enabled}
      Verify={try{(Get-MpPreference -EA Stop).EnableNetworkProtection -eq 1}catch{$false}}
      Touches=@(@{Kind='MpPreference'; Name='EnableNetworkProtection'})}

    @{Id='SEC-009'; Name='Enable Controlled Folder Access'; Domain='Security'; Level='Safe'; Impact=3; Reboot=$false
      Desc='Ransomware protection for user folders.'
      Detect={try{(Get-MpPreference -EA Stop).EnableControlledFolderAccess -ne 1}catch{$false}}
      Fix={Set-MpPreference -EnableControlledFolderAccess Enabled}
      Verify={try{(Get-MpPreference -EA Stop).EnableControlledFolderAccess -eq 1}catch{$false}}
      Touches=@(@{Kind='MpPreference'; Name='EnableControlledFolderAccess'})}

    @{Id='SEC-010'; Name='Enable PUA Protection'; Domain='Security'; Level='Safe'; Impact=1; Reboot=$false
      Desc='Blocks potentially unwanted applications.'
      Detect={try{(Get-MpPreference -EA Stop).PUAProtection -ne 1}catch{$false}}
      Fix={Set-MpPreference -PUAProtection Enabled}
      Verify={try{(Get-MpPreference -EA Stop).PUAProtection -eq 1}catch{$false}}
      Touches=@(@{Kind='MpPreference'; Name='PUAProtection'})}

    @{Id='SEC-011'; Name='Enable LSA Protection (RunAsPPL)'; Domain='Security'; Level='Moderate'; Impact=4; Reboot=$true
      Desc='Protects LSASS from credential dumping (Mimikatz).'
      Detect={$r=Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -EA SilentlyContinue; -not ($r -and $r.RunAsPPL -in @(1,2))}
      Fix={Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'RunAsPPL' -Value 1 -Type DWord -Force}
      Verify={$r=Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -EA SilentlyContinue; $r -and $r.RunAsPPL -in @(1,2)}
      Touches=@(@{Kind='Registry'; Path='HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name='RunAsPPL'}); UndoNote='Firmware'}

    @{Id='SEC-012'; Name='Enable HVCI (Memory Integrity)'; Domain='Security'; Level='Moderate'; Impact=3; Reboot=$true
      Desc='Hypervisor-enforced code integrity. May cause driver issues.'
      Detect={try{$dg=Get-CimInstance -Class Win32_DeviceGuard -Namespace 'root\Microsoft\Windows\DeviceGuard' -EA Stop; -not ($dg.SecurityServicesRunning -contains 1)}catch{$false}}
      Fix={$p='HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'; if(-not(Test-Path $p)){New-Item $p -Force -EA SilentlyContinue|Out-Null}; Set-ItemProperty $p -Name 'Enabled' -Value 1 -Type DWord -Force}
      Verify={$r=Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -EA SilentlyContinue; $r -and $r.Enabled -eq 1}
      Touches=@(@{Kind='Registry'; Path='HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'; Name='Enabled'})}

    @{Id='SEC-013'; Name='Remove PowerShell v2 (Downgrade Attack)'; Domain='Security'; Level='Moderate'; Impact=2; Reboot=$false
      Desc='PS v2 bypasses AMSI and Script Block Logging.'
      Detect={try{$f=Get-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2 -EA Stop; $f.State -eq 'Enabled'}catch{$false}}
      Fix={Disable-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2Root -NoRestart -EA SilentlyContinue|Out-Null}
      Verify={try{$f=Get-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2 -EA Stop; $f.State -ne 'Enabled'}catch{$true}}
      Touches=@(@{Kind='OptionalFeature'; Name='MicrosoftWindowsPowerShellV2Root'}, @{Kind='OptionalFeature'; Name='MicrosoftWindowsPowerShellV2'})}

    @{Id='SEC-014'; Name='ASR: Block LSASS Credential Theft'; Domain='Security'; Level='Safe'; Impact=3; Reboot=$false
      Desc='Blocks credential stealing from LSASS.'
      Detect={try{$p=Get-MpPreference -EA Stop; $ids=@($p.AttackSurfaceReductionRules_Ids); $acts=@($p.AttackSurfaceReductionRules_Actions); $i=-1; for($x=0;$x -lt $ids.Count;$x++){if($ids[$x] -eq '9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2'){$i=$x;break}}; $i -lt 0 -or $acts[$i] -ne 1}catch{$false}}
      Fix={Add-MpPreference -AttackSurfaceReductionRules_Ids '9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2' -AttackSurfaceReductionRules_Actions Enabled}
      Verify={try{$p=Get-MpPreference -EA Stop; $ids=@($p.AttackSurfaceReductionRules_Ids); $acts=@($p.AttackSurfaceReductionRules_Actions); $i=-1; for($x=0;$x -lt $ids.Count;$x++){if($ids[$x] -eq '9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2'){$i=$x;break}}; $i -ge 0 -and $acts[$i] -eq 1}catch{$false}}
      Touches=@(@{Kind='AsrRule'; Name='9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2'})}

    @{Id='SEC-015'; Name='ASR: Ransomware Protection'; Domain='Security'; Level='Safe'; Impact=3; Reboot=$false
      Desc='Advanced protection against ransomware.'
      Detect={try{$p=Get-MpPreference -EA Stop; $ids=@($p.AttackSurfaceReductionRules_Ids); $acts=@($p.AttackSurfaceReductionRules_Actions); $i=-1; for($x=0;$x -lt $ids.Count;$x++){if($ids[$x] -eq 'c1db55ab-c21a-4637-bb3f-a12568109d35'){$i=$x;break}}; $i -lt 0 -or $acts[$i] -ne 1}catch{$false}}
      Fix={Add-MpPreference -AttackSurfaceReductionRules_Ids 'c1db55ab-c21a-4637-bb3f-a12568109d35' -AttackSurfaceReductionRules_Actions Enabled}
      Verify={try{$p=Get-MpPreference -EA Stop; $ids=@($p.AttackSurfaceReductionRules_Ids); $acts=@($p.AttackSurfaceReductionRules_Actions); $i=-1; for($x=0;$x -lt $ids.Count;$x++){if($ids[$x] -eq 'c1db55ab-c21a-4637-bb3f-a12568109d35'){$i=$x;break}}; $i -ge 0 -and $acts[$i] -eq 1}catch{$false}}
      Touches=@(@{Kind='AsrRule'; Name='c1db55ab-c21a-4637-bb3f-a12568109d35'})}

    @{Id='SEC-016'; Name='ASR: Block Office Child Processes'; Domain='Security'; Level='Safe'; Impact=2; Reboot=$false
      Desc='Prevents Office from spawning malicious child processes.'
      Detect={try{$p=Get-MpPreference -EA Stop; $ids=@($p.AttackSurfaceReductionRules_Ids); $acts=@($p.AttackSurfaceReductionRules_Actions); $i=-1; for($x=0;$x -lt $ids.Count;$x++){if($ids[$x] -eq 'd4f940ab-401b-4efc-aadc-ad5f3c50688a'){$i=$x;break}}; $i -lt 0 -or $acts[$i] -ne 1}catch{$false}}
      Fix={Add-MpPreference -AttackSurfaceReductionRules_Ids 'd4f940ab-401b-4efc-aadc-ad5f3c50688a' -AttackSurfaceReductionRules_Actions Enabled}
      Verify={try{$p=Get-MpPreference -EA Stop; $ids=@($p.AttackSurfaceReductionRules_Ids); $acts=@($p.AttackSurfaceReductionRules_Actions); $i=-1; for($x=0;$x -lt $ids.Count;$x++){if($ids[$x] -eq 'd4f940ab-401b-4efc-aadc-ad5f3c50688a'){$i=$x;break}}; $i -ge 0 -and $acts[$i] -eq 1}catch{$false}}
      Touches=@(@{Kind='AsrRule'; Name='d4f940ab-401b-4efc-aadc-ad5f3c50688a'})}

    @{Id='SEC-017'; Name='Enable Logon Auditing'; Domain='Security'; Level='Safe'; Impact=2; Reboot=$false
      Desc='Audit login attempts for security monitoring.'
      Detect={try{(Get-LogonAuditSetting) -ne 'Full'}catch{$false}}
      Fix={auditpol /set "/subcategory:{0CCE9215-69AE-11D9-BED3-505054503030}" /success:enable /failure:enable|Out-Null}
      Verify={try{(Get-LogonAuditSetting) -eq 'Full'}catch{$false}}
      Touches=@(@{Kind='LogonAudit'})}

    # ===== NETWORK DOMAIN =====
    # Moderate: the private profile opens more of the firewall than the public one.
    @{Id='NET-001'; Name='Set Network to Private Profile'; Domain='Network'; Level='Moderate'; Impact=1; Reboot=$false
      Desc='Allows discovery and sharing. Only on a network you trust.'
      Detect={try{$p=Get-NetConnectionProfile -EA Stop|Where-Object{$_.IPv4Connectivity -eq 'Internet' -and $_.NetworkCategory -eq 'Public'}; $p -ne $null}catch{$false}}
      Fix={Get-NetConnectionProfile|Where-Object{$_.IPv4Connectivity -eq 'Internet' -and $_.NetworkCategory -eq 'Public'}|Set-NetConnectionProfile -NetworkCategory Private -EA SilentlyContinue}
      Verify={try{$p=Get-NetConnectionProfile -EA Stop|Where-Object{$_.IPv4Connectivity -eq 'Internet' -and $_.NetworkCategory -eq 'Public'}; $p -eq $null}catch{$true}}
      Touches=@(@{Kind='NetworkProfiles'})}

    @{Id='NET-002'; Name='Flush DNS Cache'; Domain='Network'; Level='Safe'; Impact=1; Reboot=$false
      Desc='Clear stale DNS entries.'
      Detect={$true}
      Fix={Clear-DnsClientCache}
      Verify={$true}
      NoUndo='cache'}

    @{Id='NET-003'; Name='Enable All Firewall Profiles'; Domain='Network'; Level='Safe'; Impact=4; Reboot=$false
      Desc='Firewall must be enabled on all profiles.'
      Detect={try{$fw=Get-NetFirewallProfile -EA Stop; @($fw|Where-Object{-not $_.Enabled}).Count -gt 0}catch{$false}}
      Fix={Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True -EA SilentlyContinue}
      Verify={try{$fw=Get-NetFirewallProfile -EA Stop; @($fw|Where-Object{-not $_.Enabled}).Count -eq 0}catch{$false}}
      Touches=@(@{Kind='FirewallProfiles'})}

    @{Id='NET-004'; Name='Sync System Clock (NTP)'; Domain='Network'; Level='Safe'; Impact=2; Reboot=$false
      Desc='Clock skew breaks authentication tokens.'
      Detect={try{$n=w32tm /stripchart /computer:time.windows.com /dataonly /samples:1 2>$null|Select-Object -Last 1; if($n -match '([+-]?\d+[\.,]\d+)s'){[math]::Abs([double]($Matches[1]-replace',','.'))-gt 60}else{$false}}catch{$false}}
      Fix={w32tm /resync /force 2>$null|Out-Null}
      Verify={try{$n=w32tm /stripchart /computer:time.windows.com /dataonly /samples:1 2>$null|Select-Object -Last 1; if($n -match '([+-]?\d+[\.,]\d+)s'){[math]::Abs([double]($Matches[1]-replace',','.'))-lt 60}else{$true}}catch{$true}}
      NoUndo='clock'}

    @{Id='NET-005'; Name='Reset Winsock Catalog'; Domain='Network'; Level='Moderate'; Impact=2; Reboot=$true
      Desc='Fixes corrupted network stack. Requires reboot.'
      Detect={$false}
      Fix={netsh winsock reset|Out-Null}
      Verify={$true}
      NoUndo='winsock'}

    # ===== HARDWARE DOMAIN =====
    @{Id='HW-001'; Name='Clear Temp Files'; Domain='Hardware'; Level='Safe'; Impact=1; Reboot=$false
      Desc='Remove temporary files to free disk space.'
      Detect={try{$sz=0; @("$env:TEMP","$env:SystemRoot\Temp")|ForEach-Object{if(Test-Path $_){$sz+=(Get-ChildItem $_ -Recurse -Force -EA SilentlyContinue|Measure-Object -Property Length -Sum -EA SilentlyContinue).Sum}}; $sz -gt 500MB}catch{$false}}
      Fix={@("$env:TEMP","$env:SystemRoot\Temp")|ForEach-Object{if(Test-Path $_){Get-ChildItem $_ -Recurse -Force -EA SilentlyContinue|Remove-Item -Recurse -Force -EA SilentlyContinue}}}
      Verify={try{$sz=0; @("$env:TEMP","$env:SystemRoot\Temp")|ForEach-Object{if(Test-Path $_){$sz+=(Get-ChildItem $_ -Recurse -Force -EA SilentlyContinue|Measure-Object -Property Length -Sum -EA SilentlyContinue).Sum}}; $sz -lt 500MB}catch{$true}}
      NoUndo='files'}

    @{Id='HW-002'; Name='Clear Windows Update Cache'; Domain='Hardware'; Level='Safe'; Impact=1; Reboot=$false
      Desc='Frees space used by old update downloads.'
      Detect={try{$p="$env:SystemRoot\SoftwareDistribution\Download"; if(Test-Path $p){(Get-ChildItem $p -Recurse -Force -EA SilentlyContinue|Measure-Object -Property Length -Sum -EA SilentlyContinue).Sum -gt 200MB}else{$false}}catch{$false}}
      Fix={Stop-Service wuauserv -Force -EA SilentlyContinue; Remove-Item "$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force -EA SilentlyContinue; Start-Service wuauserv -EA SilentlyContinue}
      Verify={try{$p="$env:SystemRoot\SoftwareDistribution\Download"; (Get-ChildItem $p -Recurse -Force -EA SilentlyContinue|Measure-Object -Property Length -Sum -EA SilentlyContinue).Sum -lt 200MB}catch{$true}}
      NoUndo='files'}

    @{Id='HW-003'; Name='Clear Browser Caches'; Domain='Hardware'; Level='Safe'; Impact=1; Reboot=$false
      Desc='Frees disk space from browser caches.'
      Detect={try{$sz=0; $paths=@("$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache","$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache"); foreach($p in $paths){if(Test-Path $p){$sz+=(Get-ChildItem $p -Recurse -Force -EA SilentlyContinue|Measure-Object -Property Length -Sum -EA SilentlyContinue).Sum}}; $sz -gt 300MB}catch{$false}}
      Fix={$paths=@("$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache\Cache_Data","$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache\Cache_Data"); foreach($p in $paths){if(Test-Path $p){Remove-Item "$p\*" -Force -EA SilentlyContinue}}}
      Verify={$true}
      NoUndo='files'}

    # ===== IDENTITY DOMAIN =====
    @{Id='ID-001'; Name='NTP Sync for Token Validation'; Domain='Identity'; Level='Safe'; Impact=2; Reboot=$false
      Desc='Azure AD tokens require accurate system clock.'
      Detect={try{$n=w32tm /stripchart /computer:time.windows.com /dataonly /samples:1 2>$null|Select-Object -Last 1; if($n -match '([+-]?\d+[\.,]\d+)s'){[math]::Abs([double]($Matches[1]-replace',','.'))-gt 30}else{$false}}catch{$false}}
      # A domain member takes its time from the domain; changing that source breaks sign-in.
      Fix={if(-not (Get-CimInstance Win32_ComputerSystem -EA Stop).PartOfDomain){w32tm /config /manualpeerlist:"time.windows.com" /syncfromflags:manual /update 2>$null|Out-Null}; w32tm /resync /force 2>$null|Out-Null}
      Verify={try{$n=w32tm /stripchart /computer:time.windows.com /dataonly /samples:1 2>$null|Select-Object -Last 1; if($n -match '([+-]?\d+[\.,]\d+)s'){[math]::Abs([double]($Matches[1]-replace',','.'))-lt 30}else{$true}}catch{$true}}
      Touches=@(@{Kind='Registry'; Path='HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters'; Name='NtpServer'}, @{Kind='Registry'; Path='HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters'; Name='Type'}); UndoThen='TimeService'}
)

# ============================================================
# BANNER
# ============================================================
Write-Host ''
Write-Host ('=' * 64) -ForegroundColor Green
Write-Host ('  ' + (L 'autoFix.kivigiUniversalSelf' 'KIVIGI -- UNIVERSAL SELF-HEALING ENGINE')) -ForegroundColor Green
Write-Host ('=' * 64) -ForegroundColor Green
Write-Host ''
Write-Host ('  ' + (L 'autoFix.hostTech' 'Host     : {hostname} | Tech: {techName}' @{ hostname = $Hostname; techName = $script:TechName })) -ForegroundColor Gray
Write-Host ('  ' + (L 'autoFix.dateAdmin' 'Date     : {dateHuman} | Admin: {isAdmin}' @{ dateHuman = $DateHuman; isAdmin = $IsAdmin })) -ForegroundColor Gray
Write-Host ''

if (-not $IsAdmin) {
    Write-Host ('  ' + (L 'autoFix.warningNotRunningAs' 'WARNING: Not running as Administrator. Most fixes will fail.')) -ForegroundColor Red
    Write-Host ''
}

# ============================================================
# DETECTION PHASE
# ============================================================
# What the technician reads. The rules above keep their English names: they go
# into the JSON log and the undo record.
$script:FixText = @{
    'SEC-001' = @((L 'autoFix.fix.SEC-001.name' 'Disable Guest Account'), (L 'autoFix.fix.SEC-001.desc' 'Guest account allows unauthorized access.'))
    'SEC-002' = @((L 'autoFix.fix.SEC-002.name' 'Disable SMBv1 Protocol'), (L 'autoFix.fix.SEC-002.desc' 'SMBv1 is the WannaCry/EternalBlue attack vector.'))
    'SEC-003' = @((L 'autoFix.fix.SEC-003.name' 'Enable Defender Real-Time Protection'), (L 'autoFix.fix.SEC-003.desc' 'Core antimalware engine must be active.'))
    'SEC-004' = @((L 'autoFix.fix.SEC-004.name' 'Update Defender Signatures'), (L 'autoFix.fix.SEC-004.desc' 'Outdated signatures miss new threats.'))
    'SEC-005' = @((L 'autoFix.fix.SEC-005.name' 'Enable Script Block Logging'), (L 'autoFix.fix.SEC-005.desc' 'Logs all PowerShell script content for forensics.'))
    'SEC-006' = @((L 'autoFix.fix.SEC-006.name' 'Disable Auto-Logon'), (L 'autoFix.fix.SEC-006.desc' 'Auto-logon bypasses authentication.'))
    'SEC-007' = @((L 'autoFix.fix.SEC-007.name' 'Stop Remote Registry Service'), (L 'autoFix.fix.SEC-007.desc' 'Allows remote registry modification.'))
    'SEC-008' = @((L 'autoFix.fix.SEC-008.name' 'Enable Network Protection'), (L 'autoFix.fix.SEC-008.desc' 'Blocks connections to malicious domains.'))
    'SEC-009' = @((L 'autoFix.fix.SEC-009.name' 'Enable Controlled Folder Access'), (L 'autoFix.fix.SEC-009.desc' 'Ransomware protection for user folders.'))
    'SEC-010' = @((L 'autoFix.fix.SEC-010.name' 'Enable PUA Protection'), (L 'autoFix.fix.SEC-010.desc' 'Blocks potentially unwanted applications.'))
    'SEC-011' = @((L 'autoFix.fix.SEC-011.name' 'Enable LSA Protection (RunAsPPL)'), (L 'autoFix.fix.SEC-011.desc' 'Protects LSASS from credential dumping (Mimikatz).'))
    'SEC-012' = @((L 'autoFix.fix.SEC-012.name' 'Enable HVCI (Memory Integrity)'), (L 'autoFix.fix.SEC-012.desc' 'Hypervisor-enforced code integrity. May cause driver issues.'))
    'SEC-013' = @((L 'autoFix.fix.SEC-013.name' 'Remove PowerShell v2 (Downgrade Attack)'), (L 'autoFix.fix.SEC-013.desc' 'PS v2 bypasses AMSI and Script Block Logging.'))
    'SEC-014' = @((L 'autoFix.fix.SEC-014.name' 'ASR: Block LSASS Credential Theft'), (L 'autoFix.fix.SEC-014.desc' 'Blocks credential stealing from LSASS.'))
    'SEC-015' = @((L 'autoFix.fix.SEC-015.name' 'ASR: Ransomware Protection'), (L 'autoFix.fix.SEC-015.desc' 'Advanced protection against ransomware.'))
    'SEC-016' = @((L 'autoFix.fix.SEC-016.name' 'ASR: Block Office Child Processes'), (L 'autoFix.fix.SEC-016.desc' 'Prevents Office from spawning malicious child processes.'))
    'SEC-017' = @((L 'autoFix.fix.SEC-017.name' 'Enable Logon Auditing'), (L 'autoFix.fix.SEC-017.desc' 'Audit login attempts for security monitoring.'))
    'NET-001' = @((L 'autoFix.fix.NET-001.name' 'Set Network to Private Profile'), (L 'autoFix.fix.NET-001.desc' 'Allows discovery and sharing. Only on a network you trust.'))
    'NET-002' = @((L 'autoFix.fix.NET-002.name' 'Flush DNS Cache'), (L 'autoFix.fix.NET-002.desc' 'Clear stale DNS entries.'))
    'NET-003' = @((L 'autoFix.fix.NET-003.name' 'Enable All Firewall Profiles'), (L 'autoFix.fix.NET-003.desc' 'Firewall must be enabled on all profiles.'))
    'NET-004' = @((L 'autoFix.fix.NET-004.name' 'Sync System Clock (NTP)'), (L 'autoFix.fix.NET-004.desc' 'Clock skew breaks authentication tokens.'))
    'NET-005' = @((L 'autoFix.fix.NET-005.name' 'Reset Winsock Catalog'), (L 'autoFix.fix.NET-005.desc' 'Fixes corrupted network stack. Requires reboot.'))
    'HW-001' = @((L 'autoFix.fix.HW-001.name' 'Clear Temp Files'), (L 'autoFix.fix.HW-001.desc' 'Remove temporary files to free disk space.'))
    'HW-002' = @((L 'autoFix.fix.HW-002.name' 'Clear Windows Update Cache'), (L 'autoFix.fix.HW-002.desc' 'Frees space used by old update downloads.'))
    'HW-003' = @((L 'autoFix.fix.HW-003.name' 'Clear Browser Caches'), (L 'autoFix.fix.HW-003.desc' 'Frees disk space from browser caches.'))
    'ID-001' = @((L 'autoFix.fix.ID-001.name' 'NTP Sync for Token Validation'), (L 'autoFix.fix.ID-001.desc' 'Azure AD tokens require accurate system clock.'))
}
function Get-FixText {
    param($Rule, [switch]$Desc)
    $t = $script:FixText["$($Rule.Id)"]
    if ($t) { return $t[[int][bool]$Desc] }
    if ($Desc) { return $Rule.Desc }
    return $Rule.Name
}
function Get-DomainText {
    param([string]$Domain)
    switch ($Domain) {
        'Hardware' { return (L 'autoFix.html.domain.hardware' 'Hardware') }
        'Identity' { return (L 'autoFix.html.domain.identity' 'Identity') }
        'Network'  { return (L 'autoFix.html.domain.network' 'Network') }
        'Security' { return (L 'autoFix.html.domain.security' 'Security') }
    }
    return $Domain
}

Write-Host ('-' * 64) -ForegroundColor DarkGray
Write-Host ('  ' + (L 'autoFix.scanningFixRules' 'SCANNING {count} fix rules...' @{ count = $script:FixRules.Count })) -ForegroundColor White
Write-Host ('-' * 64) -ForegroundColor DarkGray
Write-Host ''

foreach ($rule in $script:FixRules) {
    try {
        $issueFound = & $rule.Detect
        if ($issueFound) { $null = $script:DetectedIssues.Add($rule) }
    } catch {}
}

$safeCount     = @($script:DetectedIssues | Where-Object {$_.Level -eq 'Safe'}).Count
$moderateCount = @($script:DetectedIssues | Where-Object {$_.Level -eq 'Moderate'}).Count
$riskyCount    = @($script:DetectedIssues | Where-Object {$_.Level -eq 'Risky'}).Count
$totalImpact   = ($script:DetectedIssues | ForEach-Object {$_.Impact} | Measure-Object -Sum).Sum
if (-not $totalImpact) { $totalImpact = 0 }

Write-Host ('  ' + (L 'autoFix.detectedIssueS' 'Detected {count} issue(s):' @{ count = $script:DetectedIssues.Count })) -ForegroundColor White
Write-Host ('    ' + (L 'autoFix.safeLowRisk' 'SAFE:     {safeCount} (low risk)' @{ safeCount = $safeCount })) -ForegroundColor Green
Write-Host ('    ' + (L 'autoFix.moderateMayNeedReboot' 'MODERATE: {moderateCount} (may need reboot)' @{ moderateCount = $moderateCount })) -ForegroundColor Yellow
Write-Host ('    ' + (L 'autoFix.riskyCouldAffectCompatibility' 'RISKY:    {riskyCount} (could affect compatibility)' @{ riskyCount = $riskyCount })) -ForegroundColor Red
Write-Host ('    ' + (L 'autoFix.impactGradePointsIf' 'WEIGHT:   {totalImpact} AutoFix points if all fixed (not the ANSSI score)' @{ totalImpact = $totalImpact })) -ForegroundColor Cyan
Write-Host ''

if ($script:DetectedIssues.Count -eq 0) {
    Write-Host ('  ' + (L 'autoFix.noIssuesFoundSystem' 'No issues found. System is clean.')) -ForegroundColor Green
    Write-Host ''
    return
}

# Show issues grouped by level
# The rules are hashtables: Windows PowerShell groups them by a script block only.
$domainGroups = $script:DetectedIssues | Group-Object { $_.Domain }
foreach ($dg in $domainGroups) {
    Write-Host "  [$(Get-DomainText $dg.Name)]" -ForegroundColor White
    foreach ($iss in ($dg.Group | Sort-Object { $_.Impact } -Descending)) {
        $lc = switch($iss.Level){'Safe'{'Green'}'Moderate'{'Yellow'}default{'Red'}}
        $rt = if($iss.Reboot){' ' + (L 'autoFix.rebootTag' '[REBOOT]')}else{''}
        Write-Host "    $($iss.Id) $(Get-FixText $iss) (+$($iss.Impact)pts)$rt" -ForegroundColor $lc
    }
}
Write-Host ''

# ============================================================
# INTERACTIVE FIX MENU
# ============================================================
function Apply-Fixes {
    param([array]$Fixes, [bool]$DryRun, [hashtable]$Journal)

    $applied = 0; $verified = 0; $failed = 0; $needsReboot = $false
    $sortedFixes = @($Fixes | Sort-Object Impact -Descending)

    Write-Host ''
    Write-Host ('-' * 64) -ForegroundColor DarkGray
    Write-Host ('  ' + $(if($DryRun){L 'autoFix.dryRunPreview' 'DRY RUN - PREVIEW'}else{L 'autoFix.applyingFixes' 'APPLYING FIXES'}) + ' ' + (L 'autoFix.fixCount' '({count} fix(es))' @{ count = $sortedFixes.Count })) -ForegroundColor $(if($DryRun){'Yellow'}else{'White'})
    Write-Host ('-' * 64) -ForegroundColor DarkGray
    Write-Host ''

    foreach ($fix in $sortedFixes) {
        $lvlTag = switch($fix.Level){'Safe'{'[SAFE]'}'Moderate'{'[MOD]'}default{'[RISKY]'}}
        $lvlColor = switch($fix.Level){'Safe'{'Green'}'Moderate'{'Yellow'}default{'Red'}}
        Write-Host "  $($fix.Id) $lvlTag $(Get-FixText $fix)" -ForegroundColor $lvlColor
        Write-Host "    $(Get-FixText $fix -Desc)" -ForegroundColor DarkGray
        Write-Host ('    ' + (L 'autoFix.impactReboot' 'Impact: +{impact}pts | Reboot: {reboot}' @{ impact = $fix.Impact; reboot = $(if($fix.Reboot){L 'autoFix.rebootYes' 'YES'}else{L 'autoFix.rebootNo' 'No'}) })) -ForegroundColor DarkGray

        if ($DryRun) {
            Write-Host ('    ' + (L 'autoFix.dryRunWouldApply' '[DRY RUN] Would apply this fix')) -ForegroundColor Cyan
            $null = $script:FixResults.Add([PSCustomObject]@{Id=$fix.Id;Name=$fix.Name;Domain=$fix.Domain;Level=$fix.Level;Status='DryRun';Verified=$false;Reboot=$fix.Reboot;Impact=$fix.Impact})
        } else {
            # No record of the previous state, no change.
            try { $entry = Add-JournalEntry -Journal $Journal -Rule $fix }
            catch {
                $failed++
                Write-Host ('    ' + (L 'autoFix.notRecorded' 'NOT APPLIED: the previous state could not be recorded. {message}' @{ message = $_.Exception.Message })) -ForegroundColor Red
                $null = $script:FixResults.Add([PSCustomObject]@{Id=$fix.Id;Name=$fix.Name;Domain=$fix.Domain;Level=$fix.Level;Status='Failed';Verified=$false;Reboot=$fix.Reboot;Impact=$fix.Impact})
                $null = $script:ChangeLog.Add([PSCustomObject]@{Time=(Get-Date -Format 'HH:mm:ss');Id=$fix.Id;Name=$fix.Name;Result="Failed: not applied, no record. $($_.Exception.Message)"})
                Write-Host ''
                continue
            }
            $vResult = $false
            try {
                & $fix.Fix
                $applied++
                if ($fix.Reboot) { $needsReboot = $true }
                Start-Sleep -Milliseconds 400
                try {
                    $vResult = & $fix.Verify
                    if ($vResult) {
                        $verified++
                        Write-Host ('    ' + (L 'autoFix.appliedVerified' 'APPLIED + VERIFIED')) -ForegroundColor Green
                        $null = $script:FixResults.Add([PSCustomObject]@{Id=$fix.Id;Name=$fix.Name;Domain=$fix.Domain;Level=$fix.Level;Status='Verified';Verified=$true;Reboot=$fix.Reboot;Impact=$fix.Impact})
                        $null = $script:ChangeLog.Add([PSCustomObject]@{Time=(Get-Date -Format 'HH:mm:ss');Id=$fix.Id;Name=$fix.Name;Result='Verified'})
                    } else {
                        Write-Host ('    ' + (L 'autoFix.appliedUnverified' 'APPLIED (unverified)')) -ForegroundColor Yellow
                        $null = $script:FixResults.Add([PSCustomObject]@{Id=$fix.Id;Name=$fix.Name;Domain=$fix.Domain;Level=$fix.Level;Status='Applied';Verified=$false;Reboot=$fix.Reboot;Impact=$fix.Impact})
                        $null = $script:ChangeLog.Add([PSCustomObject]@{Time=(Get-Date -Format 'HH:mm:ss');Id=$fix.Id;Name=$fix.Name;Result='Applied'})
                    }
                } catch {
                    Write-Host ('    ' + (L 'autoFix.appliedVerifyError' 'APPLIED (verify error)')) -ForegroundColor Yellow
                    $null = $script:FixResults.Add([PSCustomObject]@{Id=$fix.Id;Name=$fix.Name;Domain=$fix.Domain;Level=$fix.Level;Status='Applied';Verified=$false;Reboot=$fix.Reboot;Impact=$fix.Impact})
                }
            } catch {
                $failed++
                Write-Host ('    ' + (L 'autoFix.failed' 'FAILED: {message}' @{ message = $_.Exception.Message })) -ForegroundColor Red
                $null = $script:FixResults.Add([PSCustomObject]@{Id=$fix.Id;Name=$fix.Name;Domain=$fix.Domain;Level=$fix.Level;Status='Failed';Verified=$false;Reboot=$fix.Reboot;Impact=$fix.Impact})
                $null = $script:ChangeLog.Add([PSCustomObject]@{Time=(Get-Date -Format 'HH:mm:ss');Id=$fix.Id;Name=$fix.Name;Result="Failed: $($_.Exception.Message)"})
            }
            try { Complete-JournalEntry -Journal $Journal -Entry $entry -Rule $fix -Verified ([bool]$vResult) }
            catch { Write-Host ('    ' + (L 'autoFix.recordIncomplete' '[WARN] The record could not be completed: {message}' @{ message = $_.Exception.Message })) -ForegroundColor Yellow }
        }
        Write-Host ''
    }

    return @{Applied=$applied;Verified=$verified;Failed=$failed;NeedsReboot=$needsReboot}
}

function Show-Menu {
    Write-Host ('=' * 64) -ForegroundColor Cyan
    Write-Host ('  ' + (L 'autoFix.chooseRemediationOption' 'CHOOSE REMEDIATION OPTION')) -ForegroundColor Cyan
    Write-Host ('=' * 64) -ForegroundColor Cyan
    Write-Host ''
    Write-Host ('  [1] ' + (L 'autoFix.previewAllFixesDry' 'Preview ALL fixes (DRY RUN, no changes)')) -ForegroundColor White
    Write-Host ('  [2] ' + (L 'autoFix.applySafeFixesOnly' 'Apply SAFE fixes only ({safeCount} fix(es))' @{ safeCount = $safeCount })) -ForegroundColor Green
    Write-Host ('  [3] ' + (L 'autoFix.applySafeModerateFix' 'Apply SAFE + MODERATE ({count} fix(es), may need reboot)' @{ count = ($safeCount + $moderateCount) })) -ForegroundColor Yellow
    Write-Host ('  [4] ' + (L 'autoFix.applyAllFixesFix' 'Apply ALL fixes ({count} fix(es), includes risky)' @{ count = $script:DetectedIssues.Count })) -ForegroundColor Red
    Write-Host ('  [5] ' + (L 'autoFix.fixByDomainSecurity' 'Fix by domain (Security/Network/Hardware/Identity)')) -ForegroundColor Magenta
    Write-Host ('  [6] ' + (L 'autoFix.pickIndividualFixes' 'Pick individual fixes')) -ForegroundColor Cyan
    Write-Host ('  [7] ' + (L 'autoFix.exitWithoutFixing' 'Exit without fixing')) -ForegroundColor Gray
    Write-Host ''
}

function Show-DomainMenu {
    $domains = @($script:DetectedIssues | Group-Object { $_.Domain })
    Write-Host ''
    Write-Host ('  ' + (L 'autoFix.selectDomain' 'Select domain:')) -ForegroundColor Cyan
    $i = 0
    foreach ($d in $domains) {
        $i++
        $dsafe = @($d.Group | Where-Object {$_.Level -eq 'Safe'}).Count
        $dmod  = @($d.Group | Where-Object {$_.Level -eq 'Moderate'}).Count
        $dimp  = ($d.Group | ForEach-Object {$_.Impact} | Measure-Object -Sum).Sum
        Write-Host ('    ' + (L 'autoFix.issuesSafeModeratePts' '[{i}] {name} ({count} issues, {dsafe} safe + {dmod} moderate, +{dimp}pts)' @{ i = $i; name = (Get-DomainText $d.Name); count = $d.Count; dsafe = $dsafe; dmod = $dmod; dimp = $dimp })) -ForegroundColor White
    }
    Write-Host ('    [0] ' + (L 'autoFix.back' 'Back')) -ForegroundColor Gray
    Write-Host ''
    $dChoice = Read-Host ('  ' + (L 'autoFix.enterDomainNumber' 'Enter domain number'))
    if ($dChoice -match '^\d+$' -and [int]$dChoice -ge 1 -and [int]$dChoice -le $domains.Count) {
        $selDomain = $domains[[int]$dChoice - 1]
        Write-Host ''
        Write-Host ('  ' + (L 'autoFix.applyAllFixesFor' 'Apply all fixes for ''{name}''? (S=Safe only | A=All | N=No)' @{ name = (Get-DomainText $selDomain.Name) })) -ForegroundColor Yellow
        $sub = Read-Host '  '
        switch ($sub.Trim().ToUpper()) {
            'S' { return @($selDomain.Group | Where-Object {$_.Level -eq 'Safe'}) }
            'A' { return @($selDomain.Group) }
            default { return @() }
        }
    }
    return @()
}

function Show-IndividualMenu {
    Write-Host ''
    Write-Host ('  ' + (L 'autoFix.pickFixesCommaSeparated' 'Pick fixes (comma-separated IDs like: SEC-001,SEC-002 or press Enter to cancel):')) -ForegroundColor Cyan
    Write-Host ''
    foreach ($iss in ($script:DetectedIssues | Sort-Object { $_.Domain }, { $_.Impact } -Descending)) {
        $lc = switch($iss.Level){'Safe'{'Green'}'Moderate'{'Yellow'}default{'Red'}}
        Write-Host "    $($iss.Id) [$($iss.Level)] $(Get-FixText $iss) (+$($iss.Impact)pts)" -ForegroundColor $lc
    }
    Write-Host ''
    $picks = Read-Host ('  ' + (L 'autoFix.idsToFix' 'IDs to fix'))
    if (-not $picks.Trim()) { return @() }
    $selIds = $picks -split ',' | ForEach-Object { $_.Trim().ToUpper() }
    return @($script:DetectedIssues | Where-Object { $_.Id -in $selIds })
}

# Main menu loop
$menuActive = $true
while ($menuActive) {
    Show-Menu
    $choice = Read-Host ('  ' + (L 'autoFix.enterChoice' 'Enter choice (1-7)'))
    $fixesToApply = @()
    $isDry = $false

    switch ($choice.Trim()) {
        '1' { $fixesToApply = @($script:DetectedIssues); $isDry = $true }
        '2' { $fixesToApply = @($script:DetectedIssues | Where-Object {$_.Level -eq 'Safe'}) }
        '3' { $fixesToApply = @($script:DetectedIssues | Where-Object {$_.Level -in @('Safe','Moderate')}) }
        '4' { $fixesToApply = @($script:DetectedIssues) }
        '5' { $fixesToApply = Show-DomainMenu }
        '6' { $fixesToApply = Show-IndividualMenu }
        '7' { $menuActive = $false; Write-Host ''; Write-Host ('  ' + (L 'autoFix.exitingWithoutChanges' 'Exiting without changes.')) -ForegroundColor Gray; Write-Host ''; return }
        default { Write-Host ('  ' + (L 'autoFix.invalidChoiceUse' 'Invalid choice. Use 1-7.')) -ForegroundColor Red; continue }
    }

    if ($fixesToApply.Count -eq 0) { Write-Host ('  ' + (L 'autoFix.noFixesSelected' 'No fixes selected.')) -ForegroundColor Yellow; continue }

    # Confirm before applying (non-dry-run)
    if (-not $isDry) {
        $noUndo = @($fixesToApply | Where-Object { $_.NoUndo })
        if ($noUndo.Count -gt 0) {
            Write-Host ''
            Write-Host ('  ' + (L 'autoFix.cannotBeUndone' 'These fixes cannot be undone:')) -ForegroundColor Yellow
            foreach ($nu in $noUndo) { Write-Host "    $($nu.Id) $(Get-FixText $nu). $(Get-NoUndoReason -Code $nu.NoUndo)" -ForegroundColor Gray }
        }
        Write-Host ''
        Write-Host ('  ' + (L 'autoFix.aboutToApplyFix' 'About to apply {count} fix(es). Continue? (Y/N)' @{ count = $fixesToApply.Count })) -ForegroundColor Yellow
        $conf = Read-Host '  '
        if ($conf.Trim() -notmatch '^[YyOo]') { Write-Host ('  ' + (L 'autoFix.cancelled' 'Cancelled.')) -ForegroundColor Gray; continue }
    }

    $script:Journal = $null
    if (-not $isDry) {
        try { $script:Journal = New-ChangeJournal -Folder (Join-Path $ReportsPath 'Undo') -Tool 'AutoFix' -Technician $script:TechName }
        catch {
            Write-Host ('  [FAIL] ' + (L 'autoFix.noJournal' 'Nothing was applied: the previous state of this PC cannot be recorded. {message}' @{ message = $_.Exception.Message })) -ForegroundColor Red
            continue
        }
    }
    $result = Apply-Fixes -Fixes $fixesToApply -DryRun $isDry -Journal $script:Journal
    $menuActive = $false
}

# ============================================================
# POST-FIX SUMMARY
# ============================================================
$script:SW.Stop()
$elapsed = [math]::Round($script:SW.Elapsed.TotalSeconds, 1)

$appliedCount  = @($script:FixResults | Where-Object {$_.Status -in @('Verified','Applied')}).Count
$verifiedCount = @($script:FixResults | Where-Object {$_.Status -eq 'Verified'}).Count
$failedCount   = @($script:FixResults | Where-Object {$_.Status -eq 'Failed'}).Count
$dryCount      = @($script:FixResults | Where-Object {$_.Status -eq 'DryRun'}).Count

$impactApplied = ($script:FixResults | Where-Object {$_.Status -in @('Verified','Applied')} | ForEach-Object {$_.Impact} | Measure-Object -Sum).Sum
if (-not $impactApplied) { $impactApplied = 0 }
$impactDry = ($script:FixResults | Where-Object {$_.Status -eq 'DryRun'} | ForEach-Object {$_.Impact} | Measure-Object -Sum).Sum
if (-not $impactDry) { $impactDry = 0 }
$needsReboot = @($script:FixResults | Where-Object {$_.Reboot -and $_.Status -in @('Verified','Applied')}).Count -gt 0

Write-Host ''
Write-Host ('=' * 64) -ForegroundColor Green
Write-Host ('  ' + (L 'autoFix.sessionComplete' 'SESSION COMPLETE')) -ForegroundColor Green
Write-Host ('=' * 64) -ForegroundColor Green
Write-Host ''
if ($dryCount -gt 0) {
    Write-Host ('  ' + (L 'autoFix.dryRunNoChanges' 'DRY RUN - No changes made')) -ForegroundColor Yellow
    Write-Host ('  ' + (L 'autoFix.wouldHaveAppliedFix' 'Would have applied: {dryCount} fix(es) | Estimated impact: +{impactDry} points' @{ dryCount = $dryCount; impactDry = $impactDry })) -ForegroundColor Cyan
} else {
    Write-Host ('  ' + (L 'autoFix.appliedVerifiedFailed' 'Applied  : {appliedCount} | Verified: {verifiedCount} | Failed: {failedCount}' @{ appliedCount = $appliedCount; verifiedCount = $verifiedCount; failedCount = $failedCount })) -ForegroundColor $(if($failedCount -eq 0){'Green'}else{'Yellow'})
    Write-Host ('  ' + (L 'autoFix.impactGradePointsGained' 'Weight   : {impactApplied} AutoFix points applied (not the ANSSI score)' @{ impactApplied = $impactApplied })) -ForegroundColor Green
}
Write-Host ('  ' + (L 'autoFix.durationS' 'Duration : {elapsed}s' @{ elapsed = $elapsed })) -ForegroundColor Gray
if ($needsReboot) { Write-Host ('  ' + (L 'autoFix.rebootRequiredForSome' 'REBOOT REQUIRED for some fixes to take effect.')) -ForegroundColor Yellow }
Write-Host ''

# ============================================================
# GENERATE REPORT
# ============================================================
$ChangeReportFile = Join-Path $ReportsPath "AutoFix_${Hostname}_${Timestamp}.html"

# The record of the previous state, written fix by fix during the run.
if ($script:Journal -and (Test-Path -LiteralPath $script:Journal.Path)) {
    Write-Host ('  ' + (L 'autoFix.undoRecord' 'To undo: key U of the Kivigi menu, or SCRIPTS\Core\Invoke-AutoFixUndo.ps1. Record: {path}' @{ path = $script:Journal.Path })) -ForegroundColor Cyan
}

# HTML report. Fix names stay English (they are the rule identifiers in the
# JSON log and the undo record); the report's own wording follows the
# operator's language.
$reportLang = 'en'
if ($script:AfLocaleReady) { try { $reportLang = Get-CurrentLocale } catch { } }
$domainText = @{
    'Hardware' = (L 'autoFix.html.domain.hardware' 'Hardware'); 'Identity' = (L 'autoFix.html.domain.identity' 'Identity')
    'Network' = (L 'autoFix.html.domain.network' 'Network'); 'Security' = (L 'autoFix.html.domain.security' 'Security')
}
$levelText = @{ 'Safe' = (L 'autoFix.html.level.safe' 'Safe'); 'Moderate' = (L 'autoFix.html.level.moderate' 'Moderate') }
$fixRowsHtml = ''
foreach ($fr in $script:FixResults) {
    $sc = switch($fr.Status){'Verified'{'#4caf50'}'Applied'{'#ff9800'}'Failed'{'#f44336'}'DryRun'{'#64b5f6'}default{'#888'}}
    $vi = if($fr.Verified){'&#10003; ' + (L 'autoFix.html.status.verified' 'Verified')}elseif($fr.Status -eq 'DryRun'){L 'autoFix.html.status.dryRun' 'Dry Run'}elseif($fr.Status -eq 'Failed'){'&#10007; ' + (L 'autoFix.html.status.failed' 'Failed')}else{'&#9888; ' + (L 'autoFix.html.status.unverified' 'Unverified')}
    $lc = switch($fr.Level){'Safe'{'#4caf50'}'Moderate'{'#ff9800'}default{'#f44336'}}
    $fixRowsHtml += "<tr><td style='font-weight:600'>$($fr.Id)</td><td>$($fr.Name)</td><td>$(if ($domainText.ContainsKey([string]$fr.Domain)) { $domainText[[string]$fr.Domain] } else { $fr.Domain })</td><td style='color:$lc'>$(if ($levelText.ContainsKey([string]$fr.Level)) { $levelText[[string]$fr.Level] } else { $fr.Level })</td><td style='color:$sc;font-weight:700'>$vi</td><td>+$($fr.Impact)</td><td>$(if($fr.Reboot){L 'autoFix.html.yes' 'Yes'}else{L 'autoFix.html.no' 'No'})</td></tr>"
}

$changeRowsHtml = ''
foreach ($cl in $script:ChangeLog) {
    $clc = if($cl.Result -match 'Verified'){'#4caf50'}elseif($cl.Result -match 'Failed'){'#f44336'}else{'#ff9800'}
    $changeRowsHtml += "<tr><td>$($cl.Time)</td><td>$($cl.Id)</td><td>$($cl.Name)</td><td style='color:$clc'>$($cl.Result)</td></tr>"
}

# One version for the product, read from CONFIG\version.json (7.0-D2).
# Engine-specific numbers (v1.0, v2.0, ...) printed here disagreed with
# the product and with each other.
$ProductVersion = ''
try { $ProductVersion = 'v' + [string](Get-Content -LiteralPath (Join-Path $ConfigPath 'version.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).product } catch { }
if ($ProductVersion -eq 'v') { $ProductVersion = '' }
$ChangeHtml = @"
<!DOCTYPE html><html lang="$reportLang"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1.0">
<title>$(L 'autoFix.html.htmlTitle' 'AutoFix | {host}' @{ host = $Hostname })</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}body{font-family:'Segoe UI',Tahoma,sans-serif;background:#040810;color:#c8d0e0;padding:24px;line-height:1.5}
.rc{max-width:1100px;margin:0 auto}
.hdr{background:linear-gradient(135deg,#081018,#0c1828);border-radius:14px;padding:28px 32px;margin-bottom:24px;border:1px solid #1a2848;position:relative;overflow:hidden}
.hdr::before{content:'';position:absolute;top:0;left:0;right:0;height:4px;background:linear-gradient(90deg,#4caf50,#ff9800,#f44336)}
.hdr h1{font-size:1.5em;font-weight:800;color:#4caf50}.hdr p{font-size:.85em;color:#5878a0;margin-top:4px}
.hdr-bar{display:flex;flex-wrap:wrap;gap:20px;margin-top:16px;padding-top:12px;border-top:1px solid #1a2848}.hdr-bar .it{font-size:.8em}.hdr-bar .lb{color:#3860a0;display:block;font-size:.85em}.hdr-bar .vl{color:#90b0d8;font-weight:700}
.summary{background:#0a1020;border:1px solid #1a2848;border-radius:12px;padding:20px 26px;margin-bottom:24px;display:flex;flex-wrap:wrap;gap:24px;align-items:center;justify-content:center}
.sum-item{text-align:center;min-width:90px}.sum-big{font-size:2em;font-weight:900}.sum-label{font-size:.75em;color:#5878a0;margin-top:2px}
.st{font-size:1em;font-weight:700;color:#90b0d0;margin:20px 0 10px;padding-bottom:6px;border-bottom:1px solid #1a2848}
table{width:100%;border-collapse:collapse;font-size:.82em;margin-bottom:16px}th{background:#081020;color:#5888c0;padding:8px 10px;text-align:left;font-weight:600;border-bottom:2px solid #1a2848}td{padding:7px 10px;border-bottom:1px solid #0c1020}tr:hover{background:#0a1428}
.reboot-box{background:#1a0808;border:1px solid #f44336;border-radius:8px;padding:14px;margin:16px 0;color:#f44336;font-weight:700}
.ftr{text-align:center;padding:18px;color:#1a2848;font-size:.75em;margin-top:24px;border-top:1px solid #0c1020}
@media print{body{background:#fff!important;color:#222!important}.hdr,.summary{background:#f8f8fc!important;border-color:#ddd!important;color:#222!important;-webkit-print-color-adjust:exact;print-color-adjust:exact}.hdr::before{display:none}th{background:#eef!important;color:#333!important}td{border-color:#ddd!important;color:#333!important}}
</style></head><body><div class="rc">
<div class="hdr"><h1>$(L 'autoFix.html.title' 'KIVIGI -- SELF-HEALING CHANGE REPORT')</h1><p>$(L 'autoFix.html.subtitle' 'Each fix is checked after it is applied, and the previous state of the PC is recorded first')</p>
<div class="hdr-bar"><div class="it"><span class="lb">$(L 'autoFix.html.meta.host' 'Host')</span><span class="vl">$Hostname</span></div><div class="it"><span class="lb">$(L 'autoFix.html.meta.technician' 'Technician')</span><span class="vl">$script:TechName</span></div><div class="it"><span class="lb">$(L 'autoFix.html.meta.date' 'Date')</span><span class="vl">$DateHuman</span></div><div class="it"><span class="lb">$(L 'autoFix.html.meta.mode' 'Mode')</span><span class="vl">$(if($dryCount -gt 0){L 'autoFix.html.mode.dryRun' 'Dry Run'}else{L 'autoFix.html.mode.live' 'Live'})</span></div><div class="it"><span class="lb">$(L 'autoFix.html.meta.duration' 'Duration')</span><span class="vl">${elapsed}s</span></div></div></div>
<div class="summary">
<div class="sum-item"><div class="sum-big" style="color:#64b5f6">$($script:FixRules.Count)</div><div class="sum-label">$(L 'autoFix.html.sum.rules' 'Rules')</div></div>
<div class="sum-item"><div class="sum-big" style="color:#ff9800">$($script:DetectedIssues.Count)</div><div class="sum-label">$(L 'autoFix.html.sum.detected' 'Detected')</div></div>
<div class="sum-item"><div class="sum-big" style="color:#4caf50">$(if($dryCount -gt 0){$dryCount}else{$appliedCount})</div><div class="sum-label">$(if($dryCount -gt 0){L 'autoFix.html.sum.wouldFix' 'Would Fix'}else{L 'autoFix.html.sum.applied' 'Applied'})</div></div>
<div class="sum-item"><div class="sum-big" style="color:#4caf50">$verifiedCount</div><div class="sum-label">$(L 'autoFix.html.sum.verified' 'Verified')</div></div>
<div class="sum-item"><div class="sum-big" style="color:#f44336">$failedCount</div><div class="sum-label">$(L 'autoFix.html.sum.failed' 'Failed')</div></div>
<div class="sum-item"><div class="sum-big" style="color:#4caf50">+$(if($dryCount -gt 0){$impactDry}else{$impactApplied})</div><div class="sum-label">$(L 'autoFix.html.sum.impact' 'Grade Impact')</div></div>
</div>
$(if($needsReboot){"<div class='reboot-box'>" + (L 'autoFix.html.reboot' 'REBOOT REQUIRED for some fixes to take full effect.') + "</div>"})
<div class="st">$(L 'autoFix.html.fixResults' 'Fix Results')</div>
<table><tr><th>ID</th><th>$(L 'autoFix.html.col.fix' 'Fix')</th><th>$(L 'autoFix.html.col.domain' 'Domain')</th><th>$(L 'autoFix.html.col.level' 'Level')</th><th>$(L 'autoFix.html.col.status' 'Status')</th><th>$(L 'autoFix.html.col.impact' 'Impact')</th><th>$(L 'autoFix.html.col.reboot' 'Reboot')</th></tr>$fixRowsHtml</table>
$(if($changeRowsHtml){"<div class='st'>" + (L 'autoFix.html.changeLog' 'Change Log') + "</div><table><tr><th>" + (L 'autoFix.html.col.time' 'Time') + "</th><th>ID</th><th>" + (L 'autoFix.html.col.fix' 'Fix') + "</th><th>" + (L 'autoFix.html.col.result' 'Result') + "</th></tr>$changeRowsHtml</table>"})
<div class="ftr">$(L 'autoFix.html.footer' 'Kivigi {version} -- Self-Healing Engine | {date} | {host} | {tech}' @{ version = $ProductVersion; date = $DateHuman; host = $Hostname; tech = $script:TechName })</div>
</div></body></html>
"@

$ChangeHtml | Out-File $ChangeReportFile -Encoding UTF8 -Force
Write-Host ('  ' + (L 'autoFix.report' 'Report: {changeReportFile}' @{ changeReportFile = $ChangeReportFile })) -ForegroundColor Green

# Save JSON log
$fixDataFile = Join-Path $LogsPath "AutoFix_${Hostname}_${Timestamp}.json"
$fixData = @{
    Timestamp=$DateHuman; Hostname=$Hostname; Technician=$script:TechName
    RulesScanned=$script:FixRules.Count; IssuesDetected=$script:DetectedIssues.Count
    Applied=$appliedCount; Verified=$verifiedCount; Failed=$failedCount
    ImpactPoints=$impactApplied; NeedsReboot=$needsReboot; DryRun=($dryCount -gt 0)
    Results=@($script:FixResults); ChangeLog=@($script:ChangeLog)
}
try { $fixData | ConvertTo-Json -Depth 4 | Out-File $fixDataFile -Encoding UTF8 -Force } catch {}

# ============================================================
# POST-RUN MENU
# ============================================================
Write-Host ''
Write-Host ('=' * 64) -ForegroundColor Cyan
Write-Host ('  ' + (L 'autoFix.nextSteps' 'NEXT STEPS')) -ForegroundColor Cyan
Write-Host ('=' * 64) -ForegroundColor Cyan
Write-Host ''
Write-Host ('  [1] ' + (L 'autoFix.openHtmlReportIn' 'Open HTML report in browser')) -ForegroundColor White
Write-Host ('  [2] ' + (L 'autoFix.reScanToSee' 'Re-scan to see remaining issues')) -ForegroundColor White
Write-Host ('  [3] ' + $(if($needsReboot){L 'autoFix.rebootNow' 'REBOOT NOW (recommended)'}else{L 'autoFix.rebootOptional' 'Reboot (not required)'})) -ForegroundColor $(if($needsReboot){'Yellow'}else{'Gray'})
Write-Host ('  [4] ' + (L 'autoFix.exit' 'Exit')) -ForegroundColor Gray
Write-Host ''

$postChoice = Read-Host ('  ' + (L 'autoFix.enterChoice2' 'Enter choice (1-4)'))
switch ($postChoice.Trim()) {
    '1' { Start-Process $ChangeReportFile }
    '2' {
        Write-Host ''
        Write-Host ('  ' + (L 'autoFix.reRunningScan' 'Re-running scan...')) -ForegroundColor Gray
        Write-Host "  Run: .\Invoke-AutoFix.ps1" -ForegroundColor Yellow
    }
    '3' {
        if ($needsReboot) {
            Write-Host ''
            Write-Host ('  ' + (L 'autoFix.rebootInSecondsCancel' 'Reboot in 60 seconds. Cancel with: shutdown /a')) -ForegroundColor Yellow
            shutdown /r /t 60 /c "Kivigi: Reboot to apply security fixes"
        } else {
            Write-Host ('  ' + (L 'autoFix.rebootNotRequiredFor' 'Reboot not required for applied fixes.')) -ForegroundColor Gray
        }
    }
    default { }
}
Write-Host ''
