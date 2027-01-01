#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - Phase 8.2a
    Unit tests for SCRIPTS\Fleet\Kivigi-FleetStore.psm1

    The store is what turns a stick that visits fifty machines into a fleet
    history. What matters: a machine keeps one id across scans and only one;
    a stored scan is the scan, byte for byte; filing the same scan twice
    changes nothing; and the operator's status survives new scans.
#>

BeforeAll {
    $repoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    Import-Module (Join-Path $repoRoot 'SCRIPTS\Fleet\Kivigi-FleetStore.psm1') -Force -DisableNameChecking
    $script:Sample = Join-Path $repoRoot 'SCRIPTS\Compliance\report-data.sample.json'

    $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('fofleet-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $script:Work -Force | Out-Null

    function New-ScanFile {
        # A copy of the shipped sample with the identity and time a test needs.
        param([string]$Name, [string]$Hostname, [string]$Serial, [string]$GeneratedAt)
        $d = Get-Content -LiteralPath $script:Sample -Raw -Encoding UTF8 | ConvertFrom-Json
        $d.Machine.Hostname = $Hostname
        $d.Machine.Serial   = $Serial
        $d.Report.GeneratedAt = $GeneratedAt
        $p = Join-Path $script:Work $Name
        [System.IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
        return $p
    }

    function New-StoreRoot {
        return (Join-Path $script:Work ('store-' + [guid]::NewGuid().ToString('N').Substring(0, 6)))
    }
}

AfterAll {
    Remove-Module 'Kivigi-FleetStore' -Force -ErrorAction SilentlyContinue
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Machine id' -Tag 'Fast' {

    It 'is 64 lower-case hex characters' {
        Get-MachineIdHash -Salt ('a' * 64) -Hostname 'WS01' -Serial 'SN1' | Should -Match '^[0-9a-f]{64}$'
    }

    It 'does not change with case or surrounding spaces' {
        $a = Get-MachineIdHash -Salt ('a' * 64) -Hostname 'ws01' -Serial 'sn1'
        $b = Get-MachineIdHash -Salt ('a' * 64) -Hostname ' WS01 ' -Serial 'SN1 '
        $a | Should -Be $b
    }

    It 'changes with the salt, so two fleets cannot be joined on it' {
        $a = Get-MachineIdHash -Salt ('a' * 64) -Hostname 'WS01' -Serial 'SN1'
        $b = Get-MachineIdHash -Salt ('b' * 64) -Hostname 'WS01' -Serial 'SN1'
        $a | Should -Not -Be $b
    }

    It 'tells apart two machines that share a hostname' {
        $a = Get-MachineIdHash -Salt ('a' * 64) -Hostname 'WS01' -Serial 'SN1'
        $b = Get-MachineIdHash -Salt ('a' * 64) -Hostname 'WS01' -Serial 'SN2'
        $a | Should -Not -Be $b
    }

    It 'refuses a machine with no hostname' {
        { Get-MachineIdHash -Salt ('a' * 64) -Hostname '  ' -Serial 'SN1' } | Should -Throw
    }
}

Describe 'Store initialisation' -Tag 'Fast' {

    It 'draws a salt once and keeps it' {
        $root = New-StoreRoot
        $first  = (Initialize-FleetStore -Root $root).Salt
        $second = (Initialize-FleetStore -Root $root).Salt
        $first  | Should -Match '^[0-9a-f]{64}$'
        $second | Should -Be $first
    }

    It 'starts with an empty manifest' {
        $root = New-StoreRoot
        $s = Initialize-FleetStore -Root $root
        @($s.Manifest.machines).Count | Should -Be 0
    }
}

Describe 'Filing scans' -Tag 'Fast' {

    BeforeAll {
        $script:Root = New-StoreRoot
        $script:P1 = New-ScanFile -Name 'a1.json' -Hostname 'WS-ALPHA' -Serial 'SNA' -GeneratedAt '2026-06-15T09:00:00+02:00'
        $script:P0 = New-ScanFile -Name 'a0.json' -Hostname 'WS-ALPHA' -Serial 'SNA' -GeneratedAt '2026-06-01T09:00:00+02:00'
        $script:PB = New-ScanFile -Name 'b0.json' -Hostname 'WS-BRAVO' -Serial 'SNB' -GeneratedAt '2026-06-02T09:00:00+02:00'
        $script:R1 = Add-FleetScan -Root $script:Root -Path $script:P1
        $script:R0 = Add-FleetScan -Root $script:Root -Path $script:P0
        $script:RB = Add-FleetScan -Root $script:Root -Path $script:PB
    }

    It 'keeps the scan byte for byte' {
        $a = [System.IO.File]::ReadAllBytes($script:P1)
        $b = [System.IO.File]::ReadAllBytes($script:R1.Path)
        [Convert]::ToBase64String($b) | Should -Be ([Convert]::ToBase64String($a))
    }

    It 'names the file after the scan time in UTC' {
        Split-Path $script:R1.Path -Leaf | Should -Be '2026-06-15T07-00-00Z.json'
    }

    It 'files two scans of one machine under one id' {
        $script:R0.MachineId | Should -Be $script:R1.MachineId
        $script:RB.MachineId | Should -Not -Be $script:R1.MachineId
    }

    It 'does nothing when the same scan is filed again' {
        $again = Add-FleetScan -Root $script:Root -Path $script:P1
        $again.Added | Should -BeFalse
        @(Get-FleetScans -Root $script:Root -MachineId $script:R1.MachineId).Count | Should -Be 2
    }

    It 'widens first and last seen whatever order the scans arrive in' {
        $m = @((Get-FleetManifest -Root $script:Root).machines) | Where-Object { $_.hostname -eq 'WS-ALPHA' }
        $m.firstSeen | Should -Be '2026-06-01T07:00:00Z'
        $m.lastSeen  | Should -Be '2026-06-15T07:00:00Z'
        $m.scanCount | Should -Be 2
        $m.status    | Should -Be 'active'
    }

    It 'returns scans oldest first with their data' {
        $s = @(Get-FleetScans -Root $script:Root -MachineId $script:R1.MachineId)
        $s[0].ScanUtc | Should -BeLessThan $s[1].ScanUtc
        $s[0].Data.Machine.Hostname | Should -Be 'WS-ALPHA'
    }

    It 'refuses a file that is not report data' {
        $bad = Join-Path $script:Work 'not-report.json'
        [System.IO.File]::WriteAllText($bad, '{ "Hello": 1 }')
        { Add-FleetScan -Root $script:Root -Path $bad } | Should -Throw
    }
}

Describe 'Machine status' -Tag 'Fast' {

    BeforeAll {
        $script:SRoot = New-StoreRoot
        $p = New-ScanFile -Name 's1.json' -Hostname 'WS-STATUS' -Serial 'SNS' -GeneratedAt '2026-06-01T09:00:00+02:00'
        $script:SId = (Add-FleetScan -Root $script:SRoot -Path $p).MachineId
    }

    It 'is set by hostname, whatever its case' {
        (Set-FleetMachineStatus -Root $script:SRoot -Machine 'ws-status' -Status 'paused').status | Should -Be 'paused'
    }

    It 'is set by an id prefix' {
        (Set-FleetMachineStatus -Root $script:SRoot -Machine $script:SId.Substring(0, 10) -Status 'decommissioned').status | Should -Be 'decommissioned'
    }

    It 'survives a new scan of the machine' {
        $p = New-ScanFile -Name 's2.json' -Hostname 'WS-STATUS' -Serial 'SNS' -GeneratedAt '2026-06-20T09:00:00+02:00'
        $null = Add-FleetScan -Root $script:SRoot -Path $p
        $m = @((Get-FleetManifest -Root $script:SRoot).machines) | Where-Object { $_.id -eq $script:SId }
        $m.status | Should -Be 'decommissioned'
    }

    It 'refuses a machine the fleet does not have' {
        { Set-FleetMachineStatus -Root $script:SRoot -Machine 'NOPE' -Status 'paused' } | Should -Throw
    }
}

Describe 'One history per customer' -Tag 'Fast' {

    It 'names the folder of <Client> <Folder>' -ForEach @(
        @{ Client = ''; Folder = 'Fleet' }, @{ Client = 'Client A'; Folder = 'Fleet-Client-A' }, @{ Client = '..\x/y'; Folder = 'Fleet-x-y' }, @{ Client = '***'; Folder = 'Fleet' }
    ) {
        Get-FleetStoreFolderName -Client $Client | Should -Be $Folder
    }
    It 'stays within 60 characters of the name' {
        (Get-FleetStoreFolderName -Client ('a' * 90)).Length | Should -Be 66
    }
    It 'lists the histories that hold a machine, the one scanned last first' {
        $reports = Join-Path $script:Work 'reports'
        foreach ($d in 'Fleet', 'Fleet-Alpha', 'Fleet-Empty', 'Other') { New-Item -ItemType Directory -Path (Join-Path $reports $d) -Force | Out-Null }
        $null = Add-FleetScan -Root (Join-Path $reports 'Fleet') -Path (New-ScanFile -Name 'l1.json' -Hostname 'WS1' -Serial 'S1' -GeneratedAt '2026-06-01T10:00:00Z')
        $null = Add-FleetScan -Root (Join-Path $reports 'Fleet-Alpha') -Path (New-ScanFile -Name 'l2.json' -Hostname 'WS2' -Serial 'S2' -GeneratedAt '2026-07-01T10:00:00Z')
        $list = @(Get-FleetStoreList -ReportsDir $reports)
        @($list | ForEach-Object { Split-Path $_.Path -Leaf }) | Should -Be @('Fleet-Alpha', 'Fleet')
        $list[0].Machines | Should -Be 1
    }
    It 'finds nothing where there is no history' {
        @(Get-FleetStoreList -ReportsDir (Join-Path $script:Work 'nowhere')).Count | Should -Be 0
    }
}

Describe 'Timestamps under any culture' -Tag 'Fast' {

    It 'reads the same instant on a French machine' {
        $saved = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            $u = ConvertTo-FleetUtc -Value '2026-06-01T09:00:00+02:00'
            Format-FleetStamp -Utc $u | Should -Be '2026-06-01T07-00-00Z'
            (ConvertFrom-FleetStamp -Stamp '2026-06-01T07-00-00Z') | Should -Be $u
        } finally {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $saved
        }
    }
}
