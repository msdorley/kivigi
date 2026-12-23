# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
# Utils.psm1 - Shared utility functions (WinPE compatible)
# All function names use PowerShell approved verbs to suppress warnings

function Test-AdminPrivilege {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = [Security.Principal.WindowsPrincipal]$id
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Keep old name as alias for backward compatibility
function Assert-Admin {
    if (-not (Test-AdminPrivilege)) {
        Write-Host "ERROR: This script must run as Administrator." -ForegroundColor Red
        exit 1
    }
}

function Get-SystemSummary {
    $os  = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $ram = (Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum / 1GB
    return [PSCustomObject]@{
        OS      = $os.Caption
        Build   = $os.BuildNumber
        CPU     = $cpu.Name
        RAM_GB  = [math]::Round($ram,1)
        Uptime  = (Get-Date) - $os.LastBootUpTime
    }
}

function Wait-UserInput {
    param([string]$Message = 'Press any key to continue...')
    Write-Host $Message -ForegroundColor DarkGray
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}

# Keep old name as alias
function Pause-Script {
    param([string]$Message = 'Press any key to continue...')
    Wait-UserInput -Message $Message
}

function Get-RecentEvents {
    # WinPE-compatible replacement for Get-WinEvent
    $events = @()
    try {
        $events = Get-WinEvent -FilterHashtable @{ LogName='System'; Level=1,2 } -MaxEvents 10 -ErrorAction Stop
    } catch {
        $events = @()
    }
    return $events
}

function Test-WinPE {
    return (Test-Path 'X:\Windows\System32\wpeinit.exe')
}

function Get-USBBase {
    param([string]$ScriptRoot)
    return Split-Path (Split-Path $ScriptRoot -Parent) -Parent
}

function Invoke-WithRetry {
    param(
        [scriptblock]$ScriptBlock,
        [int]$MaxRetries = 3,
        [int]$DelaySeconds = 2
    )
    $attempt = 0
    do {
        $attempt++
        try {
            & $ScriptBlock
            return $true
        } catch {
            if ($attempt -lt $MaxRetries) {
                Write-Host "  Retry $attempt/$MaxRetries in ${DelaySeconds}s..." -ForegroundColor Yellow
                Start-Sleep -Seconds $DelaySeconds
            } else {
                throw $_
            }
        }
    } while ($attempt -lt $MaxRetries)
    return $false
}

function Get-KivigiVersion {
    <#
    .SYNOPSIS
        The product version, from CONFIG\version.json. Never throws.

    .DESCRIPTION
        One number for the whole product. Reports name the build that produced
        them -- an auditor holding a compliance report needs to know which
        version's rules were applied -- so the value belongs in the HTML, but
        it must never come from a literal typed into eight separate templates.
        That is what produced fifteen disagreeing numbers in v0.6.0.

        Walks up from the calling script to find CONFIG\version.json, so it
        works from any depth under the deployment root and from a copy of the
        tree in a temp directory.

        Returns '' when the file is missing or malformed. Every caller renders
        a version-less banner rather than failing, matching the contract every
        other optional dependency in this tree follows.

    .PARAMETER From
        Directory to start walking up from. Defaults to this module's location.

    .EXAMPLE
        $VERSION = Get-KivigiVersion -From $PSScriptRoot
    #>
    param([string]$From = $PSScriptRoot)

    try {
        $dir = $From
        for ($i = 0; $i -lt 6 -and $dir; $i++) {
            $candidate = Join-Path $dir 'CONFIG\version.json'
            if (Test-Path -LiteralPath $candidate) {
                $v = (Get-Content -LiteralPath $candidate -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).product
                if ($v -and "$v".Trim() -ne '') { return "$v".Trim() }
                return ''
            }
            $parent = Split-Path -Parent $dir
            if ($parent -eq $dir) { break }
            $dir = $parent
        }
    } catch { }
    return ''
}

# Restricts a report file to the current user, SYSTEM and the local
# Administrators group, with inheritance removed. A diagnostic lists a named
# machine's weaknesses; on a shared stick or a shared REPORTS folder it should
# not be readable by every account. Groups are named by SID so that a French
# or German Windows resolves them. Returns 'protected', 'unsupported' (the
# volume keeps no permissions: FAT32, exFAT) or 'skipped' (not Windows, no
# file).
function Protect-SensitiveFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 'skipped' }
    if ($env:OS -ne 'Windows_NT') { return 'skipped' }
    try {
        $full = (Resolve-Path -LiteralPath $Path).ProviderPath
        $root = [System.IO.Path]::GetPathRoot($full)
        if ($root -and $root -notmatch '^\\\\') {
            $fmt = (New-Object System.IO.DriveInfo($root)).DriveFormat
            if ($fmt -notmatch '^(NTFS|ReFS)$') { return 'unsupported' }
        }
        $me   = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $sids = @($me,
                  (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-18')),
                  (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')))
        $sec = New-Object System.Security.AccessControl.FileSecurity
        $sec.SetAccessRuleProtection($true, $false)
        foreach ($sid in $sids) {
            $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $sid, [System.Security.AccessControl.FileSystemRights]::FullControl,
                [System.Security.AccessControl.AccessControlType]::Allow)
            $sec.AddAccessRule($rule)
        }
        Set-Acl -LiteralPath $full -AclObject $sec -ErrorAction Stop
        return 'protected'
    } catch {
        return 'unsupported'
    }
}

Export-ModuleMember -Function Test-AdminPrivilege, Assert-Admin, Get-SystemSummary, Wait-UserInput, Pause-Script, Get-RecentEvents, Test-WinPE, Get-USBBase, Invoke-WithRetry, Get-KivigiVersion, Protect-SensitiveFile
