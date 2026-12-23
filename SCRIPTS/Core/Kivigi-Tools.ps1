#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - Portable Tools Menu v3.2
.DESCRIPTION
    Interactive launcher for all portable tools on the USB.
    Author: Ousman Dorley | EU Deployment | Kivigi v3.2

    v3.2 Fixes:
      - Replaced '& $fn' string dispatch with direct switch statement
        (eliminates non-terminating error + scope resolution failures)
      - All Start-Process calls use -WorkingDirectory via Start-Tool
      - Reserved variables $args/$profile renamed in Start-Nmap
      - UTF-8 encoding fixed throughout
      - Error logging to E:\LOGS\tool_errors.log
#>

# ==============================================================================
# PATH RESOLUTION
# ==============================================================================
$_scriptDir  = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path $MyInvocation.MyCommand.Path -Parent }
$_scriptsDir = Split-Path $_scriptDir -Parent
$_usbRoot    = Split-Path $_scriptsDir -Parent
$_toolsRoot  = Join-Path $_usbRoot 'TOOLS'
$_logRoot    = Join-Path $_usbRoot 'LOGS'

# ==============================================================================
# CONSOLE LANGUAGE (v0.7.1)
# ==============================================================================
# Menu text comes from CONFIG\lang through TL. Tool names, file names and
# command-line arguments stay as they are. The launcher dot-sources this file
# for its [T] menu with the locale module already loaded in the operator's
# language, so a loaded module is used as it stands; run on its own, the file
# loads it. The lookup is TL rather than L because, dot-sourced, a function
# named L here would replace the launcher's own.
$script:ToolsLocaleReady = $false
try {
    if (Get-Module -Name 'Kivigi-Locale') {
        $script:ToolsLocaleReady = $true
    } else {
        $localeModPath = Join-Path $_scriptDir 'Kivigi-Locale.psm1'
        if (Test-Path $localeModPath) {
            Import-Module $localeModPath -DisableNameChecking -ErrorAction Stop
            $null = Initialize-Locale -ConfigDir (Join-Path $_usbRoot 'CONFIG')
            $script:ToolsLocaleReady = $true
        }
    }
} catch {
    Write-Host "  [WARN] Locale module unavailable, using English: $_" -ForegroundColor Yellow
}
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function TL {
    # Bundle lookup with an English default. {name} tokens are substituted
    # here, literally: a '$' in a value (a path, an error) is not a regex.
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = $Default
    if ((Test-Path variable:script:ToolsLocaleReady) -and $script:ToolsLocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}

# ==============================================================================
# COLOR HELPERS
# ==============================================================================
function c  ($text, $fg = 'White', $bg = 'Black') { Write-Host $text -ForegroundColor $fg -BackgroundColor $bg -NoNewline }
function cn ($text, $fg = 'White', $bg = 'Black') { Write-Host $text -ForegroundColor $fg -BackgroundColor $bg }
function nl { Write-Host '' }
function sep { cn ('  ' + ('-' * 68)) DarkGray }
function hdr ($title) {
    nl
    cn ('  +' + ('-' * 66) + '+') Magenta
    cn ("  |  {0,-64}|" -f $title) Magenta
    cn ('  +' + ('-' * 66) + '+') Magenta
    nl
}

# ==============================================================================
# ELEVATION CHECK
# ==============================================================================
function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Start-Elevated {
    param([string]$Path, [string]$ElArgs = '', [string]$WorkDir = '')
    try {
        $splat = @{ FilePath = $Path; Verb = 'RunAs'; ErrorAction = 'Stop' }
        if ($ElArgs)  { $splat['ArgumentList']     = $ElArgs }
        if ($WorkDir) { $splat['WorkingDirectory']  = $WorkDir }
        Start-Process @splat
        return $true
    } catch {
        cn ('  [X] ' + (TL 'portableTools.elevationFailed' 'Elevation failed: {error}' @{ error = $_ })) Red
        return $false
    }
}

# ==============================================================================
# SAFE LOG WRITER
# ==============================================================================
function ToolLog {
    param([string]$Tool, [string]$Action, [string]$Detail = '')
    try {
        if (-not (Test-Path $_logRoot)) { New-Item $_logRoot -ItemType Directory -Force | Out-Null }
        $entry = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [TOOLS] [$Tool] $Action $Detail"
        Add-Content (Join-Path $_logRoot "$(Get-Date -Format 'yyyyMMdd')_$($env:COMPUTERNAME)_Tools.log") $entry -EA SilentlyContinue
    } catch {}
}

function Write-ToolError {
    param([string]$Tool, [string]$Message, [string]$Stack = '')
    try {
        if (-not (Test-Path $_logRoot)) { New-Item $_logRoot -ItemType Directory -Force | Out-Null }
        $entry = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [ERROR] [$Tool] $Message"
        if ($Stack) { $entry += "`n  Stack: $Stack" }
        Add-Content (Join-Path $_logRoot 'tool_errors.log') $entry -EA SilentlyContinue
    } catch {}
}

# ==============================================================================
# SAFE LAUNCHER -- wraps Start-Process with WorkingDirectory + error handling
# ==============================================================================
function Start-Tool {
    param(
        [string]$Exe,
        [string]$ToolName,
        [string]$LaunchArgs = '',
        [switch]$Wait,
        [switch]$NeedAdmin
    )
    $workDir = Split-Path $Exe -Parent
    try {
        if ($NeedAdmin -and -not (Test-IsAdmin)) {
            Start-Elevated -Path $Exe -ElArgs $LaunchArgs -WorkDir $workDir
        } else {
            $splat = @{
                FilePath         = $Exe
                WorkingDirectory = $workDir
                ErrorAction      = 'Stop'
            }
            if ($LaunchArgs) { $splat['ArgumentList'] = $LaunchArgs }
            if ($Wait)       { $splat['Wait']         = $true }
            Start-Process @splat
        }
        cn ('  [OK] ' + (TL 'portableTools.launched' '{toolName} launched.' @{ toolName = $ToolName })) Green
        ToolLog $ToolName 'LAUNCHED'
        return $true
    } catch {
        cn ('  [X] ' + (TL 'portableTools.failedToLaunch' 'Failed to launch {toolName}: {error}' @{ toolName = $ToolName; error = $_ })) Red
        Write-ToolError $ToolName $_.ToString() $_.ScriptStackTrace
        return $false
    }
}

# ==============================================================================
# PAUSE HELPER
# ==============================================================================
function Pause-ForKey {
    param([string]$Msg = '')
    if (-not $Msg) { $Msg = '  ' + (TL 'portableTools.pressAnyKey' 'Press any key to return to tools menu...') }
    nl; cn $Msg DarkGray
    $null = $HOST.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}

# ==============================================================================
# TOOL PATH RESOLVER
# ==============================================================================
function Resolve-ToolPath {
    param([string[]]$ExplicitPaths, [string[]]$SearchPatterns = @())
    foreach ($p in $ExplicitPaths) {
        if ($p -and (Test-Path $p)) { return $p }
    }
    foreach ($pattern in $SearchPatterns) {
        $found = Get-ChildItem $_usbRoot -Recurse -Filter $pattern -EA SilentlyContinue | Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return $null
}

# ==============================================================================
#   TOOL WRAPPERS
# ==============================================================================

function Start-HWiNFO {
    hdr ('HWiNFO64 -- ' + (TL 'portableTools.hwinfo.title' 'Hardware Info & Real-Time Sensors'))
    $exe = Resolve-ToolPath @("$_toolsRoot\Diagnostics\HWiNFO64.exe") @('HWiNFO64.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.hwinfoExeNotFound' 'HWiNFO64.exe not found on USB.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.normalModeGuiWith' 'Normal mode (GUI with sensors)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.sensorsOnlyModeLightweight' 'Sensors-only mode (lightweight)')) Cyan
    cn ('  [3]  ' + (TL 'portableTools.summaryOnly' 'Summary only')) Cyan
    nl; c ('  ' + (TL 'portableTools.mode' 'Mode:') + ' ') DarkGray
    $launchArgs = switch ((Read-Host).Trim()) {
        '2' { '-sensors' }
        '3' { '-summary' }
        default { '' }
    }
    Start-Tool -Exe $exe -ToolName 'HWiNFO64' -LaunchArgs $launchArgs
    Pause-ForKey
}

function Start-CrystalDiskInfo {
    hdr ('CrystalDiskInfo -- ' + (TL 'portableTools.crystalDiskInfo.title' 'Disk SMART Health'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\Diagnostics\DiskInfo64S.exe",
        "$_toolsRoot\Diagnostics\DiskInfo64.exe"
    ) @('DiskInfo64*.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.crystaldiskinfoNotFound' 'CrystalDiskInfo not found.')) Red; Pause-ForKey; return }
    cn ('  ' + (TL 'portableTools.launchingCrystaldiskinfo' 'Launching CrystalDiskInfo...')) Yellow
    Start-Tool -Exe $exe -ToolName 'CrystalDiskInfo'
    nl
    cn ('  ' + (TL 'portableTools.whatToLookFor' 'What to look for:')) DarkGray
    cn ('  ' + (TL 'portableTools.greenGoodYellowCaution' 'GREEN = Good    YELLOW = Caution    RED = Bad (replace immediately)')) DarkGray
    cn ('  ' + (TL 'portableTools.keyValuesReallocatedSectors' 'Key values: Reallocated Sectors, Pending Sectors, Uncorrectable Errors')) DarkGray
    Pause-ForKey
}

function Start-CPUZ {
    hdr ('CPU-Z -- ' + (TL 'portableTools.cpuz.title' 'Processor, RAM & Motherboard Details'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\Diagnostics\cpuz_x64.exe",
        "$_toolsRoot\Diagnostics\cpuz_x32.exe"
    ) @('cpuz_x64.exe','cpuz*.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.cpuZNotFound' 'CPU-Z not found.')) Red; Pause-ForKey; return }
    Start-Tool -Exe $exe -ToolName 'CPU-Z'
    Pause-ForKey
}

function Start-Nmap {
    $nmapExe = Resolve-ToolPath @("$_toolsRoot\NetworkTools\nmap.exe") @('nmap.exe')
    if (-not $nmapExe) { cn ('  [X] ' + (TL 'portableTools.nmapExeNotFound' 'nmap.exe not found.')) Red; Pause-ForKey; return }

    $nmapDir = Split-Path $nmapExe -Parent

    while ($true) {
        hdr ('Nmap -- ' + (TL 'portableTools.nmap.title' 'Network Scanner'))
        cn ('  ' + (TL 'portableTools.scanProfiles' 'SCAN PROFILES:')) DarkCyan
        cn ('  [1]  ' + (TL 'portableTools.hostDiscoveryPingSweep' 'Host Discovery       Ping sweep -- find all live hosts on subnet')) White
        cn ('  [2]  ' + (TL 'portableTools.portScanQuickTop' 'Port Scan (Quick)    Top 100 ports on a single host')) White
        cn ('  [3]  ' + (TL 'portableTools.portScanFullAll' 'Port Scan (Full)     All 65535 ports on a single host')) White
        cn ('  [4]  ' + (TL 'portableTools.serviceDetectionDetectServices' 'Service Detection    Detect services + versions on open ports')) White
        cn ('  [5]  ' + (TL 'portableTools.osDetectionGuessOperating' 'OS Detection         Guess operating system of target')) White
        cn ('  [6]  ' + (TL 'portableTools.vulnerabilityScanRunNse' 'Vulnerability Scan   Run NSE vuln scripts against target')) White
        cn ('  [7]  ' + (TL 'portableTools.fullAggressiveOsServices' 'Full Aggressive      OS + Services + Scripts + Traceroute (-A)')) White
        cn ('  [8]  ' + (TL 'portableTools.customCommandEnterYour' 'Custom command       Enter your own nmap arguments')) White
        cn ('  [Q]  ' + (TL 'portableTools.back' 'Back')) DarkGray
        nl; c ('  ' + (TL 'portableTools.profile' 'Profile:') + ' ') DarkGray
        $scanProfile = (Read-Host).Trim().ToUpper()
        if ($scanProfile -eq 'Q') { return }

        nl; c ('  ' + (TL 'portableTools.targetIpRangeHostname' 'Target IP / range / hostname')) DarkGray
        cn ('  ' + (TL 'portableTools.examplesHostnameLocal' '(examples: 192.168.1.1  |  192.168.1.0/24  |  hostname.local):') + ' ') DarkGray
        $target = (Read-Host).Trim()
        if ([string]::IsNullOrWhiteSpace($target)) { cn ('  [!] ' + (TL 'portableTools.targetRequired' 'Target required.')) Red; Start-Sleep 1; continue }

        if (-not (Test-Path $_logRoot)) { New-Item $_logRoot -ItemType Directory -Force | Out-Null }
        $outFile = Join-Path $_logRoot ("nmap_$(Get-Date -Format 'yyyyMMdd_HHmmss')_$($env:COMPUTERNAME).txt")

        $nmapArgs = switch ($scanProfile) {
            '1' { "-sn $target" }
            '2' { "--top-ports 100 $target" }
            '3' { "-p- $target" }
            '4' { "-sV $target" }
            '5' { "-O $target" }
            '6' { "--script vuln $target" }
            '7' { "-A $target" }
            '8' { nl; c '  nmap ' Cyan; $custom = Read-Host; $custom.Trim() }
            default { "-sn $target" }
        }

        nl; sep
        cn ('  ' + (TL 'portableTools.runningNmap' 'Running: nmap {nmapArgs}' @{ nmapArgs = $nmapArgs })) Yellow
        cn ('  ' + (TL 'portableTools.outputWillAlsoBe' 'Output will also be saved to: {outFile}' @{ outFile = $outFile })) DarkGray
        sep; nl

        ToolLog 'Nmap' 'SCAN' "Args: nmap $nmapArgs | Target: $target"

        try {
            Push-Location $nmapDir
            $output = & $nmapExe ($nmapArgs -split ' ') 2>&1
            Pop-Location

            $output | ForEach-Object {
                $line = $_.ToString()
                if     ($line -match 'open')    { cn "  $line" Green }
                elseif ($line -match 'closed')  { cn "  $line" DarkGray }
                elseif ($line -match 'filtered'){ cn "  $line" Yellow }
                elseif ($line -match 'ERROR|WARNING') { cn "  $line" Red }
                else                            { cn "  $line" White }
            }

            $output | Out-File $outFile -Encoding UTF8 -Force
            nl; cn ('  [OK] ' + (TL 'portableTools.scanCompleteResultsSaved' 'Scan complete. Results saved to:')) Green
            cn "       $outFile" DarkGray
        } catch {
            cn ('  [X] ' + (TL 'portableTools.nmapError' 'Nmap error: {error}' @{ error = $_ })) Red
            Write-ToolError 'Nmap' $_.ToString() $_.ScriptStackTrace
        }

        nl; sep
        c ('  ' + (TL 'portableTools.runAnotherScanY' 'Run another scan? (Y/N):') + ' ') DarkGray
        if (@('Y', 'O') -notcontains (Read-Host).Trim().ToUpper()) { return }
    }
}

function Start-Wireshark {
    hdr ('Wireshark Portable -- ' + (TL 'portableTools.wireshark.title' 'Packet Capture'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\NetworkTools\WiresharkPortable64\WiresharkPortable64.exe"
    ) @('WiresharkPortable64.exe','Wireshark.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.wiresharkNotFound' 'Wireshark not found.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.launchGuiFullWireshark' 'Launch GUI (full Wireshark)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.launchOnSpecificInterface' 'Launch on specific interface')) Cyan
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim()

    if ($choice -eq '2') {
        nl; cn ('  ' + (TL 'portableTools.availableNetworkInterfaces' 'Available network interfaces:')) Yellow
        try {
            Get-NetAdapter -EA SilentlyContinue | Where-Object { $_.Status -eq 'Up' } |
            ForEach-Object { cn "    $($_.InterfaceIndex)  $($_.Name)  [$($_.InterfaceDescription)]" Cyan }
        } catch {}
        nl; c ('  ' + (TL 'portableTools.interfaceName' 'Interface name:') + ' ') DarkGray
        $iface = (Read-Host).Trim()
        Start-Tool -Exe $exe -ToolName 'Wireshark' -LaunchArgs "-i `"$iface`" -k"
    } else {
        Start-Tool -Exe $exe -ToolName 'Wireshark'
    }
    Pause-ForKey
}

function Start-AdwCleaner {
    hdr ('AdwCleaner -- ' + (TL 'portableTools.adwCleaner.title' 'Adware & PUP Removal'))
    $exe = Resolve-ToolPath @("$_toolsRoot\Security\adwcleaner.exe") @('adwcleaner*.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.adwcleanerNotFound' 'AdwCleaner not found.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.scanOnlyReviewResults' 'Scan only (review results before cleaning)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.scanCleanAutomatically' 'Scan + Clean automatically')) Cyan
    nl; c ('  ' + (TL 'portableTools.mode' 'Mode:') + ' ') DarkGray
    $mode = (Read-Host).Trim()

    $launchArgs = if ($mode -eq '2') { '/scan /clean /noreboot' } else { '/scan' }
    Start-Tool -Exe $exe -ToolName 'AdwCleaner' -LaunchArgs $launchArgs -Wait -NeedAdmin
    ToolLog 'AdwCleaner' "MODE:$mode"
    Pause-ForKey
}

function Start-RKill {
    hdr ('RKill -- ' + (TL 'portableTools.rkill.title' 'Malware Process Terminator'))
    $exe = Resolve-ToolPath @("$_toolsRoot\Security\rkill.exe") @('rkill*.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.rkillNotFound' 'RKill not found.')) Red; Pause-ForKey; return }

    nl
    cn ('  ' + (TL 'portableTools.whatRkillDoes' 'What RKill does:')) DarkGray
    cn ('  ' + (TL 'portableTools.terminatesKnownMalwareProcesses' 'Terminates known malware processes so other scanners can clean them.')) DarkGray
    cn ('  ' + (TL 'portableTools.runThisBeforeMalwarebytes' 'Run this BEFORE Malwarebytes or AdwCleaner on infected machines.')) DarkGray
    nl; cn ('  ' + (TL 'portableTools.warningSomeAvMay' 'WARNING: Some AV may flag RKill -- this is a false positive.')) Yellow
    nl; c ('  ' + (TL 'portableTools.runRkillNowY' 'Run RKill now? (Y/N):') + ' ') DarkGray
    if (@('Y', 'O') -notcontains (Read-Host).Trim().ToUpper()) { return }

    cn ('  ' + (TL 'portableTools.runningRkill' 'Running RKill...')) Yellow
    ToolLog 'RKill' 'STARTED'
    Start-Tool -Exe $exe -ToolName 'RKill' -Wait
    Pause-ForKey
}

function Start-Malwarebytes {
    hdr ('Malwarebytes -- ' + (TL 'portableTools.malwarebytes.title' 'Full Malware Scanner'))

    $installerExe = Resolve-ToolPath @("$_toolsRoot\Security\MalwareBytes.exe") @('MalwareBytes*.exe','MBAMSetup*.exe')
    $installedExe = @(
        "$env:ProgramFiles\Malwarebytes\Anti-Malware\mbam.exe",
        "${env:ProgramFiles(x86)}\Malwarebytes\Anti-Malware\mbam.exe",
        "$env:ProgramFiles\Malwarebytes Anti-Malware\mbam.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1

    $isInstalled = $null -ne $installedExe

    cn ('  ' + (TL 'portableTools.status' 'Status:')) DarkGray
    if ($isInstalled) {
        cn ('    ' + (TL 'portableTools.malwarebytesIsInstalledOn' 'Malwarebytes is INSTALLED on this machine.')) Green
    } else {
        cn ('    ' + (TL 'portableTools.malwarebytesIsNotInstalled' 'Malwarebytes is NOT installed on this machine.')) Yellow
        if ($installerExe) { cn ('    ' + (TL 'portableTools.installerFoundOnUsb' 'Installer found on USB: {installerExe}' @{ installerExe = $installerExe })) DarkGray }
        else               { cn ('    ' + (TL 'portableTools.installerNotFoundOn' 'Installer NOT found on USB.')) Red }
    }

    nl
    if ($isInstalled) {
        cn ('  [1]  ' + (TL 'portableTools.launchMalwarebytesAlreadyInstalled' 'Launch Malwarebytes (already installed)')) Green
        cn ('  [2]  ' + (TL 'portableTools.runSilentScan' 'Run silent scan')) Green
        cn ('  [3]  ' + (TL 'portableTools.uninstallMalwarebytesFromThis' 'Uninstall Malwarebytes from this machine')) Red
    } else {
        if ($installerExe) {
            cn ('  [1]  ' + (TL 'portableTools.installMalwarebytesOnThis' 'Install Malwarebytes on this machine')) Yellow
            cn ('  [2]  ' + (TL 'portableTools.installLaunch' 'Install + Launch')) Yellow
        } else {
            cn ('  [!]  ' + (TL 'portableTools.noInstallerOnUsb' 'No installer on USB.')) Red
            cn ('       ' + (TL 'portableTools.placeMalwarebytesExeIn' 'Place MalwareBytes.exe in: {toolsRoot}\Security\' @{ toolsRoot = $_toolsRoot })) Yellow
            nl; cn ('  [A]  ' + (TL 'portableTools.useAdwcleanerInsteadPortable' 'Use AdwCleaner instead (portable, already on USB)')) Cyan
        }
    }
    cn ('  [Q]  ' + (TL 'portableTools.back' 'Back')) DarkGray
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim().ToUpper()

    if ($isInstalled) {
        switch ($choice) {
            '1' { Start-Tool -Exe $installedExe -ToolName 'Malwarebytes' }
            '2' { Start-Tool -Exe $installedExe -ToolName 'Malwarebytes' -LaunchArgs '/scan' -Wait }
            '3' {
                c ('  ' + (TL 'portableTools.uninstallMalwarebytesYesTo' 'Uninstall Malwarebytes? (YES to confirm):') + ' ') Red
                if (@('YES', 'OUI') -contains (Read-Host).Trim().ToUpper()) {
                    $unStr = (Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -EA SilentlyContinue |
                              Get-ItemProperty -EA SilentlyContinue |
                              Where-Object { $_.DisplayName -match 'Malwarebytes' } |
                              Select-Object -First 1).UninstallString
                    if ($unStr) {
                        Start-Process 'cmd.exe' -ArgumentList "/c $unStr /S" -Wait -WindowStyle Hidden
                        cn ('  [OK] ' + (TL 'portableTools.uninstalled' 'Uninstalled.')) Green
                    } else { cn ('  [!] ' + (TL 'portableTools.uninstallStringNotFound' 'Uninstall string not found. Use Control Panel.')) Yellow }
                    ToolLog 'Malwarebytes' 'UNINSTALLED'
                }
            }
        }
    } else {
        switch ($choice) {
            '1' {
                if ($installerExe) {
                    cn ('  ' + (TL 'portableTools.installingMalwarebytes' 'Installing Malwarebytes...')) Yellow
                    Start-Tool -Exe $installerExe -ToolName 'Malwarebytes-Install' -Wait
                }
            }
            '2' {
                if ($installerExe) {
                    cn ('  ' + (TL 'portableTools.installing' 'Installing...')) Yellow
                    Start-Tool -Exe $installerExe -ToolName 'Malwarebytes-Install' -Wait
                    $newExe = @(
                        "$env:ProgramFiles\Malwarebytes\Anti-Malware\mbam.exe",
                        "${env:ProgramFiles(x86)}\Malwarebytes\Anti-Malware\mbam.exe"
                    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
                    if ($newExe) { Start-Tool -Exe $newExe -ToolName 'Malwarebytes' }
                }
            }
            'A' { Start-AdwCleaner }
        }
    }
    Pause-ForKey
}

function Start-TestDisk {
    hdr ('TestDisk -- ' + (TL 'portableTools.testDisk.title' 'Partition & Boot Repair'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\Recovery\testdisk-7.3-WIP\testdisk_win.exe"
    ) @('testdisk_win.exe','testdisk*.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.testdiskNotFound' 'TestDisk not found.')) Red; Pause-ForKey; return }

    nl
    cn ('  ' + (TL 'portableTools.testdiskCan' 'TestDisk can:')) DarkGray
    cn ('    ' + (TL 'portableTools.recoverLostDeletedPartitions' '- Recover lost/deleted partitions')) DarkGray
    cn ('    ' + (TL 'portableTools.fixMbrAndPartition' '- Fix MBR and partition tables')) DarkGray
    cn ('    ' + (TL 'portableTools.rebuildBootSectors' '- Rebuild boot sectors')) DarkGray
    cn ('    ' + (TL 'portableTools.undeleteFilesUsePhotorec' '- Undelete files (use PhotoRec for files)')) DarkGray
    nl
    cn ('  [1]  ' + (TL 'portableTools.launchTestdiskPartitionRecovery' 'Launch TestDisk (partition recovery)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.launchPhotorecFileRecovery' 'Launch PhotoRec (file recovery)')) Cyan
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim()

    $dir = Split-Path $exe -Parent
    if ($choice -eq '2') {
        $photorec = Join-Path $dir 'photorec_win.exe'
        if (Test-Path $photorec) { Start-Tool -Exe $photorec -ToolName 'PhotoRec' }
        else { cn ('  [X] ' + (TL 'portableTools.photorecNotFound' 'PhotoRec not found.')) Red }
    } else {
        Start-Tool -Exe $exe -ToolName 'TestDisk' -NeedAdmin
    }
    ToolLog 'TestDisk' "CHOICE:$choice"
    Pause-ForKey
}

function Start-Recuva {
    hdr ('Recuva -- ' + (TL 'portableTools.recuva.title' 'Deleted File Recovery'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\Recovery\recuva64.exe",
        "$_toolsRoot\Recovery\recuva.exe"
    ) @('recuva64.exe','recuva.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.recuvaNotFound' 'Recuva not found.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.launchGuiRecommended' 'Launch GUI (recommended)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.scanSpecificDriveFor' 'Scan specific drive for all files')) Cyan
    cn ('  [3]  ' + (TL 'portableTools.scanSpecificDriveFor2' 'Scan specific drive for documents only')) Cyan
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim()

    switch ($choice) {
        '2' {
            c ('  ' + (TL 'portableTools.driveLetterToScan' 'Drive letter to scan (e.g. C):') + ' ') DarkGray
            $drive = (Read-Host).Trim().TrimEnd(':').ToUpper()
            Start-Tool -Exe $exe -ToolName 'Recuva' -LaunchArgs "/drive $drive`: /all"
        }
        '3' {
            c ('  ' + (TL 'portableTools.driveLetterToScan' 'Drive letter to scan (e.g. C):') + ' ') DarkGray
            $drive = (Read-Host).Trim().TrimEnd(':').ToUpper()
            Start-Tool -Exe $exe -ToolName 'Recuva' -LaunchArgs "/drive $drive`: /type documents"
        }
        default { Start-Tool -Exe $exe -ToolName 'Recuva' }
    }
    ToolLog 'Recuva' "CHOICE:$choice"
    Pause-ForKey
}

function Start-ProcessExplorer {
    hdr ('Process Explorer -- ' + (TL 'portableTools.processExplorer.title' 'Advanced Task Manager (Sysinternals)'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\SysAdmin\Sysinternals_Suite\procexp64.exe"
    ) @('procexp64.exe','procexp.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.processExplorerNotFound' 'Process Explorer not found.')) Red; Pause-ForKey; return }

    cn ('  ' + (TL 'portableTools.launchingElevated' 'Launching elevated...')) Yellow
    Start-Tool -Exe $exe -ToolName 'ProcessExplorer' -NeedAdmin
    cn ('  ' + (TL 'portableTools.tipViewVirustotalColumn' 'Tip: View > VirusTotal column to check suspicious processes online.')) DarkGray
    Pause-ForKey
}

function Start-Autoruns {
    hdr ('Autoruns -- ' + (TL 'portableTools.autoruns.title' 'Startup Manager (Sysinternals)'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\SysAdmin\Sysinternals_Suite\Autoruns64.exe"
    ) @('Autoruns64.exe','Autoruns.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.autorunsNotFound' 'Autoruns not found.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.launchGuiFullAutoruns' 'Launch GUI (full Autoruns)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.exportAllAutorunEntries' 'Export all autorun entries to CSV')) Cyan
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim()

    if ($choice -eq '2') {
        if (-not (Test-Path $_logRoot)) { New-Item $_logRoot -ItemType Directory -Force | Out-Null }
        $csvOut = Join-Path $_logRoot ("autoruns_$(Get-Date -Format 'yyyyMMdd_HHmmss')_$($env:COMPUTERNAME).csv")
        $autorunsCLI = Resolve-ToolPath @(
            "$_toolsRoot\SysAdmin\Sysinternals_Suite\autorunsc64.exe"
        ) @('autorunsc64.exe')
        if ($autorunsCLI) {
            $cliDir = Split-Path $autorunsCLI -Parent
            cn ('  ' + (TL 'portableTools.exportingTo' 'Exporting to: {csvOut}' @{ csvOut = $csvOut })) DarkGray
            try {
                Push-Location $cliDir
                $output = & $autorunsCLI -a * -c -h -s '*' 2>&1
                Pop-Location
                $output | Out-File $csvOut -Encoding UTF8 -Force
                cn ('  [OK] ' + (TL 'portableTools.exported' 'Exported: {csvOut}' @{ csvOut = $csvOut })) Green
            } catch {
                cn ('  [X] ' + (TL 'portableTools.exportError' 'Export error: {error}' @{ error = $_ })) Red
                Write-ToolError 'Autoruns-CLI' $_.ToString()
            }
        } else {
            cn ('  [!] ' + (TL 'portableTools.autorunscExeNotFound' 'autorunsc64.exe not found for CLI export.')) Yellow
            Start-Tool -Exe $exe -ToolName 'Autoruns' -NeedAdmin
        }
    } else {
        Start-Tool -Exe $exe -ToolName 'Autoruns' -NeedAdmin
        cn ('  ' + (TL 'portableTools.tipYellowFileNot' 'Tip: Yellow = file not found, Red = VirusTotal hit.')) DarkGray
    }
    ToolLog 'Autoruns' "CHOICE:$choice"
    Pause-ForKey
}

function Start-ProcMon {
    hdr ('Process Monitor -- ' + (TL 'portableTools.procMon.title' 'Real-Time System Activity'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\SysAdmin\Sysinternals_Suite\Procmon64.exe"
    ) @('Procmon64.exe','Procmon.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.processMonitorNotFound' 'Process Monitor not found.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.launchGuiLiveMonitoring' 'Launch GUI (live monitoring)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.captureSecondsSaveTo' 'Capture 30 seconds, save to PML log')) Cyan
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim()

    if ($choice -eq '2') {
        if (-not (Test-Path $_logRoot)) { New-Item $_logRoot -ItemType Directory -Force | Out-Null }
        $pmlOut = Join-Path $_logRoot ("procmon_$(Get-Date -Format 'yyyyMMdd_HHmmss')_$($env:COMPUTERNAME).pml")
        cn ('  ' + (TL 'portableTools.capturingSecondsTo' 'Capturing 30 seconds to: {pmlOut}' @{ pmlOut = $pmlOut })) Yellow
        $workDir = Split-Path $exe -Parent
        if (Test-IsAdmin) {
            Start-Process $exe -ArgumentList "/Quiet /Minimized /BackingFile `"$pmlOut`"" -WorkingDirectory $workDir
            Start-Sleep 30
            Stop-Process -Name 'Procmon64','Procmon' -EA SilentlyContinue
            cn ('  [OK] ' + (TL 'portableTools.captureSaved' 'Capture saved: {pmlOut}' @{ pmlOut = $pmlOut })) Green
        } else {
            cn ('  [!] ' + (TL 'portableTools.requiresAdminForSilent' 'Requires admin for silent capture.')) Yellow
            Start-Elevated -Path $exe -ElArgs "/Quiet /Minimized /BackingFile `"$pmlOut`"" -WorkDir $workDir
        }
    } else {
        Start-Tool -Exe $exe -ToolName 'ProcMon' -NeedAdmin
    }
    ToolLog 'ProcMon' "CHOICE:$choice"
    Pause-ForKey
}

function Start-TCPView {
    hdr ('TCPView -- ' + (TL 'portableTools.tcpView.title' 'Network Connection Viewer'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\SysAdmin\Sysinternals_Suite\tcpview64.exe"
    ) @('tcpview64.exe','tcpview.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.tcpviewNotFound' 'TCPView not found.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.launchGui' 'Launch GUI')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.showCurrentConnectionsIn' 'Show current connections in console (no GUI)')) Cyan
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim()

    if ($choice -eq '2') {
        nl; sep
        cn ('  ' + (TL 'portableTools.activeTcpUdpConnections' 'Active TCP/UDP connections:')) Yellow
        try {
            Get-NetTCPConnection -State Established,Listen -EA SilentlyContinue |
            Sort-Object State,RemotePort |
            ForEach-Object {
                $proc = try { (Get-Process -Id $_.OwningProcess -EA SilentlyContinue).Name } catch { 'Unknown' }
                $state = $_.State.ToString().PadRight(14)
                $sc = if ($_.State -eq 'Established') { 'Green' } else { 'DarkGray' }
                c "  $state" $sc
                c " $($_.LocalAddress):$($_.LocalPort)".PadRight(26) White
                c " -> $($_.RemoteAddress):$($_.RemotePort)".PadRight(30) Cyan
                cn " [$proc]" DarkGray
            }
        } catch { cn ('  ' + (TL 'portableTools.getNettcpconnectionFailed' 'Get-NetTCPConnection failed.')) Red }
        sep
        ToolLog 'TCPView' 'CONSOLE_MODE'
        Pause-ForKey
    } else {
        Start-Tool -Exe $exe -ToolName 'TCPView' -NeedAdmin
        Pause-ForKey
    }
}

function Start-NirLauncher {
    hdr ('NirLauncher -- ' + (TL 'portableTools.nirLauncher.title' 'Full NirSoft Portable Suite (160+ tools)'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\SysAdmin\NirSoft\NirLauncher.exe"
    ) @('NirLauncher.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.nirlauncherNotFound' 'NirLauncher not found.')) Red; Pause-ForKey; return }

    nl
    cn ('  ' + (TL 'portableTools.nirsoftCategoriesPasswordRecovery' 'NirSoft categories: Password Recovery, Network Tools, Browser Tools,')) DarkGray
    cn ('  ' + (TL 'portableTools.systemInfoDiskUtils' 'System Info, Disk Utils, Registry Tools, and more.')) DarkGray
    nl
    cn ('  ' + (TL 'portableTools.launchingNirlauncher' 'Launching NirLauncher...')) Yellow
    Start-Tool -Exe $exe -ToolName 'NirLauncher'
    Pause-ForKey
}

function Start-ChromePortable {
    hdr ('Chrome Portable -- ' + (TL 'portableTools.chrome.title' 'Standalone Browser'))
    $exe = Resolve-ToolPath @(
        "$_toolsRoot\Browser\chrome-win\chrome.exe"
    ) @('chrome.exe')
    if (-not $exe) { cn ('  [X] ' + (TL 'portableTools.chromePortableNotFound' 'Chrome portable not found.')) Red; Pause-ForKey; return }

    cn ('  [1]  ' + (TL 'portableTools.launchChromeNormal' 'Launch Chrome (normal)')) Cyan
    cn ('  [2]  ' + (TL 'portableTools.launchInIncognitoMode' 'Launch in Incognito mode')) Cyan
    cn ('  [3]  ' + (TL 'portableTools.launchToSpecificUrl' 'Launch to specific URL')) Cyan
    nl; c ('  ' + (TL 'portableTools.choice' 'Choice:') + ' ') DarkGray
    $choice = (Read-Host).Trim()

    $launchArgs = switch ($choice) {
        '2' { '--incognito' }
        '3' { c ('  ' + (TL 'portableTools.url' 'URL:') + ' ') DarkGray; $url = (Read-Host).Trim(); if ($url) { $url } else { '' } }
        default { '' }
    }
    Start-Tool -Exe $exe -ToolName 'Chrome' -LaunchArgs $launchArgs
    ToolLog 'Chrome' "CHOICE:$choice"
    Pause-ForKey
}

function Show-QuickDiagnostics {
    hdr ((TL 'portableTools.quickDiag.name' 'Quick Diagnostics') + ' -- ' + (TL 'portableTools.quickDiag.title' 'Live System Overview'))
    cn ('  ' + (TL 'portableTools.collectingSystemInformation' 'Collecting system information...')) DarkGray; nl

    try {
        $cpu = Get-CimInstance Win32_Processor -EA SilentlyContinue | Select-Object -First 1
        c ('  ' + (TL 'portableTools.cpu' 'CPU:').PadRight(14)) DarkGray; cn "$($cpu.Name) [$($cpu.NumberOfCores)C/$($cpu.NumberOfLogicalProcessors)T]" Cyan
        c ('  ' + (TL 'portableTools.cpuLoad' 'CPU Load:').PadRight(14)) DarkGray
        $load = $cpu.LoadPercentage
        $lc = if ($load -gt 80) { 'Red' } elseif ($load -gt 50) { 'Yellow' } else { 'Green' }
        cn "$load%" $lc
    } catch {}

    try {
        $os  = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
        $tot = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $free= [math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $used= [math]::Round($tot - $free, 1)
        $pct = [math]::Round(($used / $tot) * 100)
        $rc  = if ($pct -gt 85) { 'Red' } elseif ($pct -gt 65) { 'Yellow' } else { 'Green' }
        c ('  ' + (TL 'portableTools.ram' 'RAM:').PadRight(14)) DarkGray; cn (TL 'portableTools.gbGbUsed' '{used}GB / {tot}GB used ({pct}%)' @{ used = $used; tot = $tot; pct = $pct }) $rc
    } catch {}

    nl; cn ('  ' + (TL 'portableTools.disks' 'Disks:')) DarkGray
    try {
        Get-PSDrive -PSProvider FileSystem -EA SilentlyContinue | Where-Object { $_.Used -gt 0 } |
        ForEach-Object {
            $total = [math]::Round(($_.Used + $_.Free) / 1GB, 1)
            $used  = [math]::Round($_.Used / 1GB, 1)
            $free  = [math]::Round($_.Free / 1GB, 1)
            $pct   = [math]::Round(($_.Used / ($_.Used + $_.Free)) * 100)
            $dc    = if ($pct -gt 90) { 'Red' } elseif ($pct -gt 75) { 'Yellow' } else { 'Green' }
            $bar   = '#' * [math]::Round($pct / 5)
            $empty = '-' * (20 - [math]::Round($pct / 5))
            c "    $($_.Name):\ " DarkGray; c "[$bar$empty]" $dc
            cn ((' ' + (TL 'portableTools.gbGbUsedGb' '{used}GB / {total}GB ({pct}% used) | {free}GB free' @{ used = $used; total = $total; pct = $pct; free = $free }))) $dc
        }
    } catch {}

    nl; cn ('  ' + (TL 'portableTools.networkAdaptersActive' 'Network Adapters (active):')) DarkGray
    try {
        Get-CimInstance Win32_NetworkAdapterConfiguration -EA SilentlyContinue |
        Where-Object { $_.IPEnabled } | ForEach-Object {
            c "    $($_.Description.Substring(0,[Math]::Min(40,$_.Description.Length))):  " DarkGray
            cn ($_.IPAddress -join ', ') Cyan
        }
    } catch {}

    try {
        $bat = Get-CimInstance Win32_Battery -EA SilentlyContinue | Select-Object -First 1
        if ($bat) {
            nl; c ('  ' + (TL 'portableTools.battery' 'Battery:').PadRight(14)) DarkGray
            $bc = if ($bat.EstimatedChargeRemaining -lt 20) { 'Red' } elseif ($bat.EstimatedChargeRemaining -lt 50) { 'Yellow' } else { 'Green' }
            cn (TL 'portableTools.status2' '{estimatedChargeRemaining}% | Status: {batteryStatus}' @{ estimatedChargeRemaining = $bat.EstimatedChargeRemaining; batteryStatus = $bat.BatteryStatus }) $bc
        }
    } catch {}

    try {
        $boot = (Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue).LastBootUpTime
        $up   = (Get-Date) - $boot
        nl; c ('  ' + (TL 'portableTools.uptime' 'Uptime:').PadRight(14)) DarkGray; cn "$([int]$up.TotalHours)h $($up.Minutes)m" White
        c ('  ' + (TL 'portableTools.lastBoot' 'Last Boot:').PadRight(14)) DarkGray; cn $boot.ToString('yyyy-MM-dd HH:mm') White
    } catch {}

    nl; cn ('  ' + (TL 'portableTools.topCpuProcesses' 'Top 5 CPU processes:')) DarkGray
    try {
        Get-Process -EA SilentlyContinue | Sort-Object CPU -Descending | Select-Object -First 5 |
        ForEach-Object {
            $cpuPct = [math]::Round($_.CPU, 1)
            $memMB  = [math]::Round($_.WorkingSet / 1MB, 1)
            c "    $($_.Name.PadRight(25))" White
            c (TL 'portableTools.cpuS' 'CPU: {padLeft}s' @{ padLeft = ($cpuPct.ToString().PadLeft(8)) }).PadRight(17) DarkGray
            cn (TL 'portableTools.ramMb' 'RAM: {memMB} MB' @{ memMB = $memMB }) DarkGray
        }
    } catch {}

    nl; ToolLog 'QuickDiag' 'COMPLETED'
    Pause-ForKey
}

# ==============================================================================
# MAIN TOOLS MENU
# ==============================================================================
function Show-ToolsMenu {
    while ($true) {
        Clear-Host
        nl
        cn '  +------------------------------------------------------------------+' Magenta
        cn ('  |               ' + (TL 'portableTools.kivigiPortableTools' 'KIVIGI -- PORTABLE TOOLS MENU').PadRight(51) + '|') Magenta
        cn '  +------------------------------------------------------------------+' Magenta
        nl

        # Status display -- shows which tools are present on USB
        $statusList = [ordered]@{
            '1' = @{ Name='HWiNFO64';          Desc=(TL 'portableTools.menu.hwinfo' 'Hardware Info & Real-Time Sensors');          Path="$_toolsRoot\Diagnostics\HWiNFO64.exe" }
            '2' = @{ Name='CrystalDiskInfo';    Desc=(TL 'portableTools.menu.crystalDiskInfo' 'Disk SMART Health & Temperature');            Path="$_toolsRoot\Diagnostics\DiskInfo64S.exe" }
            '3' = @{ Name='CPU-Z';              Desc=(TL 'portableTools.menu.cpuz' 'CPU, RAM & Motherboard Details');              Path="$_toolsRoot\Diagnostics\cpuz_x64.exe" }
            '0' = @{ Name=(TL 'portableTools.quickDiag.name' 'Quick Diagnostics');  Desc=(TL 'portableTools.menu.quickDiag' 'Live CPU/RAM/Disk/Net overview (in-console)'); Path='__BUILTIN__' }
        }
        $statusList2 = [ordered]@{
            '4' = @{ Name='Nmap';               Desc=(TL 'portableTools.menu.nmap' 'Network Scanner (interactive profiles)');     Path="$_toolsRoot\NetworkTools\nmap.exe" }
            '5' = @{ Name='Wireshark Portable'; Desc=(TL 'portableTools.menu.wireshark' 'Packet Capture');                             Path="$_toolsRoot\NetworkTools\WiresharkPortable64\WiresharkPortable64.exe" }
            '6' = @{ Name='TCPView';            Desc=(TL 'portableTools.menu.tcpView' 'Live Connection Viewer (GUI + Console)');    Path="$_toolsRoot\SysAdmin\Sysinternals_Suite\tcpview64.exe" }
        }
        $statusList3 = [ordered]@{
            '7' = @{ Name='AdwCleaner';         Desc=(TL 'portableTools.menu.adwCleaner' 'Adware & PUP Removal (portable)');           Path="$_toolsRoot\Security\adwcleaner.exe" }
            '8' = @{ Name='RKill';              Desc=(TL 'portableTools.menu.rkill' 'Kill malware processes before scanning');    Path="$_toolsRoot\Security\rkill.exe" }
            '9' = @{ Name='Malwarebytes';       Desc=(TL 'portableTools.menu.malwarebytes' 'Full Scanner (install/scan/uninstall)');    Path="$_toolsRoot\Security\MalwareBytes.exe" }
        }
        $statusList4 = [ordered]@{
            'A' = @{ Name='TestDisk';           Desc=(TL 'portableTools.menu.testDisk' 'Partition & Boot Repair');                   Path="$_toolsRoot\Recovery\testdisk-7.3-WIP\testdisk_win.exe" }
            'B' = @{ Name='Recuva 64';          Desc=(TL 'portableTools.menu.recuva' 'Deleted File Recovery');                     Path="$_toolsRoot\Recovery\recuva64.exe" }
        }
        $statusList5 = [ordered]@{
            'C' = @{ Name='Process Explorer';   Desc=(TL 'portableTools.menu.processExplorer' 'Advanced Task Manager (auto-elevated)');    Path="$_toolsRoot\SysAdmin\Sysinternals_Suite\procexp64.exe" }
            'D' = @{ Name='Autoruns';           Desc=(TL 'portableTools.menu.autoruns' 'Startup Manager + CSV export');             Path="$_toolsRoot\SysAdmin\Sysinternals_Suite\Autoruns64.exe" }
            'E' = @{ Name='Process Monitor';    Desc=(TL 'portableTools.menu.procMon' 'System Activity (GUI + 30s capture)');      Path="$_toolsRoot\SysAdmin\Sysinternals_Suite\Procmon64.exe" }
            'F' = @{ Name='NirLauncher';        Desc=(TL 'portableTools.menu.nirLauncher' 'Full NirSoft Suite (passwords, network...)'); Path="$_toolsRoot\SysAdmin\NirSoft\NirLauncher.exe" }
        }
        $statusList6 = [ordered]@{
            'G' = @{ Name='Chrome Portable';    Desc=(TL 'portableTools.menu.chrome' 'Standalone Browser (normal/incognito/URL)'); Path="$_toolsRoot\Browser\chrome-win\chrome.exe" }
        }

        # Render function for each group
        $renderGroup = {
            param($group)
            foreach ($key in $group.Keys) {
                $t = $group[$key]
                $found = ($t.Path -eq '__BUILTIN__') -or (Test-Path $t.Path)
                $sc     = if ($found) { 'Green'   } else { 'DarkGray' }
                $status = if ($found) { ' OK ' }    else { ' -- ' }
                c  '  | '   Magenta
                c  " $key "  Yellow
                c  " $status " $sc
                c  (" {0,-18}" -f $t.Name) White
                cn ("  {0}" -f $t.Desc) DarkGray
            }
        }

        & $renderGroup $statusList
        sep
        & $renderGroup $statusList2
        sep
        & $renderGroup $statusList3
        sep
        & $renderGroup $statusList4
        sep
        & $renderGroup $statusList5
        sep
        & $renderGroup $statusList6

        nl
        cn ('  | ' + (TL 'portableTools.qBackToMain' '[Q]  Back to main menu')) DarkGray
        cn '  +------------------------------------------------------------------+' Magenta
        nl
        c ('  ' + (TL 'portableTools.launch' 'Launch:') + ' ') DarkGray
        $choice = (Read-Host).Trim().ToUpper()

        if ($choice -eq 'Q' -or $choice -eq '') { return }

        # ================================================================
        # DIRECT SWITCH DISPATCH -- no '& $fn' string resolution.
        # Each function is called DIRECTLY by name, which PowerShell
        # resolves at the call site. This eliminates scope/non-terminating
        # error issues that plagued the '& $fn' pattern.
        # ================================================================
        $ErrorActionPreference = 'Stop'
        try {
            switch ($choice) {
                '1' { Start-HWiNFO }
                '2' { Start-CrystalDiskInfo }
                '3' { Start-CPUZ }
                '0' { Show-QuickDiagnostics }
                '4' { Start-Nmap }
                '5' { Start-Wireshark }
                '6' { Start-TCPView }
                '7' { Start-AdwCleaner }
                '8' { Start-RKill }
                '9' { Start-Malwarebytes }
                'A' { Start-TestDisk }
                'B' { Start-Recuva }
                'C' { Start-ProcessExplorer }
                'D' { Start-Autoruns }
                'E' { Start-ProcMon }
                'F' { Start-NirLauncher }
                'G' { Start-ChromePortable }
                default { cn ('  [!] ' + (TL 'portableTools.invalidOption' 'Invalid option.')) Red; Start-Sleep 1 }
            }
        } catch {
            cn ('  [X] ' + (TL 'portableTools.error' 'Error: {error}' @{ error = $_ })) Red
            cn ('  ' + (TL 'portableTools.stack' 'Stack: {scriptStackTrace}' @{ scriptStackTrace = $_.ScriptStackTrace })) DarkGray
            Write-ToolError 'Dispatch' $_.ToString() $_.ScriptStackTrace
            Pause-ForKey
        }
        $ErrorActionPreference = 'Continue'
    }
}

# ==============================================================================
# ENTRY POINT
# ==============================================================================
if ($MyInvocation.InvocationName -ne '.') {
    Show-ToolsMenu
}
