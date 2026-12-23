#Requires -Version 5.1
#Requires -RunAsAdministrator
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi -- Register kivigi:// protocol handler
.DESCRIPTION
    One-time setup. Registers the kivigi:// custom URL protocol so clicks
    on Dashboard buttons launch real PowerShell scripts.

    After this runs, clicking a link like:
        kivigi://run?script=Invoke-AutoFix.ps1
    in any browser opens a new PowerShell window that executes the script.

    SECURITY: Only scripts in E:\SCRIPTS\ (and subfolders) can be executed.
    The dispatcher (Invoke-KivigiHandler.ps1) validates every path against
    a whitelist. Arbitrary commands from outside the USB are rejected.

.PARAMETER Unregister
    Remove the kivigi:// protocol registration.

.EXAMPLE
    # Run once per machine as Administrator
    .\Register-KivigiProtocol.ps1

.EXAMPLE
    # Remove
    .\Register-KivigiProtocol.ps1 -Unregister
#>
[CmdletBinding()]
param(
    [switch]$Unregister
)

$ErrorActionPreference = 'Stop'

# ==============================================================
# PATH RESOLUTION
# ==============================================================
$scriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$scriptsDir  = Split-Path -Parent $scriptDir
$usbRoot     = Split-Path -Parent $scriptsDir
$handlerPath = Join-Path $scriptDir 'Invoke-KivigiHandler.ps1'
# ==============================================================
# CONSOLE LANGUAGE (Phase 7, Stream 7.2-D1)
# ==============================================================
# Console text comes from CONFIG\lang through Kivigi-Locale, with the
# English text as each call's default: a missing or unreadable bundle prints
# exactly what this script printed before. An already-loaded module (the
# launcher's) is used as it stands rather than re-imported and re-detected.
$script:LocaleReady = $false
try {
    if (Get-Module -Name 'Kivigi-Locale') {
        $script:LocaleReady = $true
    } else {
        $localeModPath = Join-Path $scriptDir 'Kivigi-Locale.psm1'
        if (Test-Path $localeModPath) {
            Import-Module $localeModPath -DisableNameChecking -ErrorAction Stop
            $null = Initialize-Locale -ConfigDir (Join-Path $usbRoot 'CONFIG')
            $script:LocaleReady = $true
        }
    }
} catch { }
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function L {
    # Bundle lookup with an English default; {name} tokens replaced literally.
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = $Default
    if ((Test-Path variable:script:LocaleReady) -and $script:LocaleReady) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) {
        foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) }
    }
    return $text
}


Write-Host ''
Write-Host '  ======================================================================' -ForegroundColor Cyan
Write-Host ('  KIVIGI -- ' + (L 'protocol.title' 'PROTOCOL HANDLER SETUP')) -ForegroundColor Cyan
Write-Host '  ======================================================================' -ForegroundColor Cyan
Write-Host ''
Write-Host ("  {0,-13}: {1}" -f (L 'protocol.usbRoot' 'USB Root'), $usbRoot)
Write-Host ("  {0,-13}: {1}" -f (L 'protocol.scriptsDir' 'Scripts Dir'), $scriptDir)
Write-Host ("  {0,-13}: {1}" -f (L 'protocol.handler' 'Handler'), $handlerPath)
Write-Host ''

# Verify admin
$identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [System.Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host ('  [ERROR] ' + (L 'protocol.errNotAdmin' 'This script must run as Administrator.')) -ForegroundColor Red
    Write-Host ('  ' + (L 'protocol.runAsAdminHint' 'Right-click PowerShell and choose "Run as Administrator".')) -ForegroundColor Yellow
    exit 1
}

# ==============================================================
# UNREGISTER MODE
# ==============================================================
if ($Unregister) {
    Write-Host ('  ' + (L 'protocol.unregistering' 'Unregistering kivigi:// protocol...')) -ForegroundColor Yellow
    try {
        if (Test-Path 'HKLM:\SOFTWARE\Classes\kivigi') {
            Remove-Item -Path 'HKLM:\SOFTWARE\Classes\kivigi' -Recurse -Force
            Write-Host ('  [OK] ' + (L 'protocol.unregistered' 'Protocol unregistered from {key}' @{ key = 'HKLM\SOFTWARE\Classes\kivigi' })) -ForegroundColor Green
        } else {
            Write-Host ('  [INFO] ' + (L 'protocol.notRegistered' 'Protocol was not registered.')) -ForegroundColor DarkGray
        }
    } catch {
        Write-Host ('  [ERROR] ' + (L 'protocol.errUnregister' 'Failed to unregister: {error}' @{ error = $_ })) -ForegroundColor Red
        exit 1
    }
    Write-Host ''
    exit 0
}

# ==============================================================
# VERIFY HANDLER EXISTS
# ==============================================================
if (-not (Test-Path $handlerPath)) {
    Write-Host ('  [ERROR] ' + (L 'protocol.errHandlerMissing' 'Handler script not found: {path}' @{ path = $handlerPath })) -ForegroundColor Red
    Write-Host ('  ' + (L 'protocol.handlerHint' 'Make sure Invoke-KivigiHandler.ps1 is in the same folder as this script.')) -ForegroundColor Yellow
    exit 1
}

# ==============================================================
# REGISTER PROTOCOL
# ==============================================================
# The command line that Windows invokes when kivigi:// is clicked.
# Uses powershell.exe (available on every Windows box) with -NoProfile for speed
# and -ExecutionPolicy Bypass so it works regardless of system policy.
# "%1" is the URL that Windows substitutes in.
$powershell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$cmdLine    = "`"$powershell`" -NoProfile -ExecutionPolicy Bypass -File `"$handlerPath`" -Url `"%1`""

Write-Host ('  ' + (L 'protocol.registering' 'Registering kivigi:// protocol...')) -ForegroundColor Cyan
Write-Host ''
Write-Host ('  ' + (L 'protocol.commandLine' 'Command line: {cmd}' @{ cmd = $cmdLine })) -ForegroundColor DarkGray
Write-Host ''

try {
    # Create the protocol root key
    $root = 'HKLM:\SOFTWARE\Classes\kivigi'
    if (-not (Test-Path $root)) {
        $null = New-Item -Path $root -Force
    }

    # Required properties for a URL protocol
    Set-ItemProperty -Path $root -Name '(Default)'      -Value 'URL:Kivigi Protocol'
    Set-ItemProperty -Path $root -Name 'URL Protocol'   -Value ''
    Set-ItemProperty -Path $root -Name 'FriendlyTypeName' -Value 'Kivigi Command'

    # Icon (uses the PowerShell exe's icon as a sensible default)
    $iconKey = "$root\DefaultIcon"
    if (-not (Test-Path $iconKey)) { $null = New-Item -Path $iconKey -Force }
    Set-ItemProperty -Path $iconKey -Name '(Default)' -Value "$powershell,0"

    # shell\open\command -- the actual launcher
    $cmdKey = "$root\shell\open\command"
    if (-not (Test-Path $cmdKey)) { $null = New-Item -Path $cmdKey -Force }
    Set-ItemProperty -Path $cmdKey -Name '(Default)' -Value $cmdLine

    Write-Host ('  [OK] ' + (L 'protocol.registered' 'Protocol registered successfully')) -ForegroundColor Green
    Write-Host ''
    Write-Host ('  ' + (L 'protocol.testIt' 'Test it:') + ' ') -NoNewline
    Write-Host 'Start-Process "kivigi://run?script=Invoke-Dashboard.ps1"' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  ======================================================================' -ForegroundColor Cyan
    Write-Host ('  ' + (L 'protocol.setupComplete' 'SETUP COMPLETE')) -ForegroundColor Green
    Write-Host '  ======================================================================' -ForegroundColor Cyan
    Write-Host ''
    Write-Host ('  ' + (L 'protocol.setupSteps' 'Next steps:')) -ForegroundColor Yellow
    Write-Host ('    1. ' + (L 'protocol.step1' 'Open the Dashboard: {cmd}' @{ cmd = '.\Invoke-Dashboard.ps1 -OpenDashboard' }))
    Write-Host ('    2. ' + (L 'protocol.step2' 'Click any command button -- the browser will ask permission'))
    Write-Host ('       ' + (L 'protocol.step2b' 'the first time. Check "Always allow" for seamless clicks.'))
    Write-Host ('    3. ' + (L 'protocol.step3' 'The script runs in a new PowerShell window.'))
    Write-Host ''
    Write-Host ('  ' + (L 'protocol.toRemove' 'To remove:') + ' .\Register-KivigiProtocol.ps1 -Unregister') -ForegroundColor DarkGray
    Write-Host ''

} catch {
    Write-Host ('  [ERROR] ' + (L 'protocol.errRegister' 'Registration failed: {error}' @{ error = $_ })) -ForegroundColor Red
    Write-Host ('  ' + (L 'protocol.avHint' 'You may need to disable antivirus temporarily if registry writes are blocked.')) -ForegroundColor Yellow
    exit 1
}
