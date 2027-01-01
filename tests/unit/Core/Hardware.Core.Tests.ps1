#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - What the PC is made of and what is connected to it: from the
    answers of Windows to a record, and from two records to a sentence.
#>

Describe 'The hardware of a PC' {
    BeforeAll {
        $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS/Core/Kivigi-Hardware.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS/Fleet/Kivigi-FleetStore.psm1') -DisableNameChecking
        function Get-Codes { param([string]$Text) return [uint16[]]@(@($Text.ToCharArray() | ForEach-Object { [int]$_ }) + 0 + 0) }
        function New-Source {
            return @{
                Processor  = @([PSCustomObject]@{ Name = '13th Gen Intel(R) Core(TM) i5-1340P'; NumberOfCores = 12 })
                Memory     = @([PSCustomObject]@{ Capacity = 8GB }, [PSCustomObject]@{ Capacity = 8GB })
                Computer   = @([PSCustomObject]@{ TotalPhysicalMemory = 15.7GB })
                System     = @([PSCustomObject]@{ FreePhysicalMemory = 9.4MB })
                Disks      = @(
                    [PSCustomObject]@{ Number = 1; BusType = 7; FriendlyName = 'SanDisk  Ultra'; Size = 57.3GB; IsBoot = $false }
                    [PSCustomObject]@{ Number = 0; BusType = 17; FriendlyName = 'Samsung PM9A1'; Size = 476.9GB; IsBoot = $true }
                    [PSCustomObject]@{ Number = 2; BusType = 15; FriendlyName = 'Msft Virtual Disk'; Size = 10GB; IsBoot = $false }
                    [PSCustomObject]@{ Number = 3; BusType = 7; FriendlyName = 'WD Elements'; Size = 1863GB; IsBoot = $false })
                Physical   = @([PSCustomObject]@{ DeviceId = '0'; HealthStatus = 0; MediaType = 4 }, [PSCustomObject]@{ DeviceId = '3'; HealthStatus = 1; MediaType = 3 })
                Partitions = @(
                    [PSCustomObject]@{ DiskNumber = 0; DriveLetter = [char]0 }, [PSCustomObject]@{ DiskNumber = 0; DriveLetter = [char]'C' }
                    [PSCustomObject]@{ DiskNumber = 1; DriveLetter = [char]'E' }, [PSCustomObject]@{ DiskNumber = 3; DriveLetter = [char]'F' })
                Volumes    = @(
                    [PSCustomObject]@{ DeviceID = 'C:'; VolumeName = 'Windows'; Size = 476GB; FreeSpace = 20GB; DriveType = 3 }
                    [PSCustomObject]@{ DeviceID = 'E:'; VolumeName = 'KIVIGI'; Size = 57GB; FreeSpace = 41GB; DriveType = 2 }
                    [PSCustomObject]@{ DeviceID = 'F:'; VolumeName = ''; Size = $null; FreeSpace = $null; DriveType = 3 })
                Encryption = @([PSCustomObject]@{ DriveLetter = 'C:'; ProtectionStatus = 1 }, [PSCustomObject]@{ DriveLetter = 'E:'; ProtectionStatus = 0 }, [PSCustomObject]@{ DriveLetter = 'F:'; ProtectionStatus = 2 })
                Screens    = @([PSCustomObject]@{ InstanceName = 'A'; UserFriendlyName = $null }, [PSCustomObject]@{ InstanceName = 'B'; UserFriendlyName = (Get-Codes 'DELL P2422H') })
                Outputs    = @([PSCustomObject]@{ InstanceName = 'A'; VideoOutputTechnology = [uint32]2147483648 }, [PSCustomObject]@{ InstanceName = 'B'; VideoOutputTechnology = [uint32]5 })
                Printers   = @(
                    [PSCustomObject]@{ Name = 'Microsoft Print to PDF'; DriverName = 'Microsoft Print To PDF'; PortName = 'PORTPROMPT:'; Default = $false }
                    [PSCustomObject]@{ Name = 'HP LaserJet M404'; DriverName = 'HP Universal'; PortName = 'IP_192.168.1.20'; Default = $true })
                Shares     = @(@{ Letter = 's'; Path = '\\serveur\commun' })
            }
        }
    }

    It 'reads processor, memory, screens, printers and network drives' {
        $r = ConvertTo-HardwareRecord -Source (New-Source) -OwnLetter 'E:'
        $r.processor.name | Should -Be 'Intel Core i5-1340P'
        $r.processor.cores | Should -Be 12
        $r.memory.total | Should -Be 16
        $r.memory.free | Should -Be 9.4
        @($r.screens).Count | Should -Be 2
        $r.screens[0].inside | Should -BeTrue
        $r.screens[1].name | Should -Be 'DELL P2422H'
        @($r.printers).name | Should -Be @('HP LaserJet M404')
        $r.shares[0].letter | Should -Be 'S:'
    }

    It 'tells the disks inside from the drives connected, and marks the Kivigi drive' {
        $r = ConvertTo-HardwareRecord -Source (New-Source) -OwnLetter 'E:'
        @($r.disks).model | Should -Be @('Samsung PM9A1', 'SanDisk Ultra', 'WD Elements')
        @($r.disks).outside | Should -Be @($false, $true, $true)
        @($r.disks).own | Should -Be @($false, $true, $false)
        @($r.disks).health | Should -Be @('good', 'unread', 'warning')
        $r.disks[0].kind | Should -Be 'SSD NVMe'
        @($r.disks | ForEach-Object { $_.volumes[0].encryption }) | Should -Be @('on', 'off', 'locked')
        $r.disks[2].volumes[0].size | Should -BeNullOrEmpty
    }

    It 'keeps the useful part of the processor name: <Name>' -ForEach @(
        @{ Name = '13th Gen Intel(R) Core(TM) i7-13620H'; Short = 'Intel Core i7-13620H' }
        @{ Name = 'Intel(R) Core(TM) Ultra 7 155H'; Short = 'Intel Core Ultra 7 155H' }
        @{ Name = 'Intel(R) Xeon(R) CPU E5-2673 v4 @ 2.30GHz'; Short = 'Intel Xeon E5-2673 v4' }
        @{ Name = 'AMD Ryzen 7 5800H with Radeon Graphics         '; Short = 'AMD Ryzen 7 5800H' }
        @{ Name = 'AMD Ryzen 5 3600 6-Core Processor'; Short = 'AMD Ryzen 5 3600' }
    ) {
        (ConvertTo-HardwareRecord -Source @{ Processor = @([PSCustomObject]@{ Name = $Name; NumberOfCores = 4 }) }).processor.name | Should -Be $Short
    }
    It 'says nothing of what Windows did not answer' {
        $r = ConvertTo-HardwareRecord -Source @{ Shares = @() }
        foreach ($x in @('processor', 'memory', 'disks', 'screens', 'printers')) { $r.$x | Should -Be $null }
        @(Get-HardwareAdvice -Now $r -Before $null).Count | Should -Be 0
        $s = New-Source; $s.Encryption = $null; $s.Physical = $null
        $r = ConvertTo-HardwareRecord -Source $s
        @($r.disks | ForEach-Object { $_.volumes[0].encryption } | Sort-Object -Unique) | Should -Be @('unread')
        @($r.disks.health | Sort-Object -Unique) | Should -Be @('unread')
    }

    It 'keeps one disk, one screen and one printer as lists' {
        $s = New-Source
        $s.Disks = @($s.Disks[1]); $s.Screens = @($s.Screens[0]); $s.Printers = @()
        $r = ConvertTo-HardwareRecord -Source $s
        @($r.disks).Count | Should -Be 1
        @($r.screens).Count | Should -Be 1
        $null -eq $r.printers | Should -BeFalse -Because 'no printer is an answer'
        @($r.printers).Count | Should -Be 0
    }

    It 'says what is urgent first, and only what the values say' {
        $r = ConvertTo-HardwareRecord -Source (New-Source) -OwnLetter 'E:'
        $a = @(Get-HardwareAdvice -Now $r -Before $null)
        $a.Kind | Should -Be @('fault', 'full', 'own')
        $a[1].Volume.letter | Should -Be 'C:'
        $s = New-Source; $s.Physical = @(); $s.Volumes[0].FreeSpace = 200GB; $s.Encryption[1].ProtectionStatus = 1
        @(Get-HardwareAdvice -Now (ConvertTo-HardwareRecord -Source $s -OwnLetter 'E:') -Before $null).Count | Should -Be 0
    }

    It 'compares two records without the Kivigi drive' {
        $now = ConvertTo-HardwareRecord -Source (New-Source) -OwnLetter 'E:'
        $s = New-Source; $s.Disks = @($s.Disks[1]); $s.Disks += [PSCustomObject]@{ Number = 5; BusType = 7; FriendlyName = 'Seagate Portable'; Size = 931GB; IsBoot = $false }
        $before = ConvertTo-HardwareRecord -Source $s
        $d = Compare-HardwareDisk -Before $before -Now $now
        $d.Added.model | Should -Be @('WD Elements')
        $d.Removed.model | Should -Be @('Seagate Portable')
        @((Compare-HardwareDisk -Before $null -Now $now).Added).Count | Should -Be 0
    }

    It 'keeps the record beside its scan, where no report and no dashboard reads' {
        $store = Join-Path $TestDrive 'Fleet-Test'; $scan = Join-Path $TestDrive 'scan.json'
        @{ Report = @{ Id = 'KVG-20260720-PC-VENTES-03-001'; GeneratedAt = '2026-07-20T10:00:00+02:00'; Client = 'Cabinet Exemple' }; Machine = @{ Hostname = 'PC-VENTES-03'; Serial = 'SN-1' }; ModuleDetails = @(@{ Rules = @(@{ Id = 'R1'; Status = 'cv'; FindingClass = 'ok' }) }) } |
            ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $scan -Encoding UTF8
        $filed = Add-FleetScan -Root $store -Path $scan
        $stamp = (Get-FleetStoreStamp -Root $store).Split('|')[1]
        $r = ConvertTo-HardwareRecord -Source (New-Source) -OwnLetter 'E:'
        $file = Save-HardwareRecord -Record $r -Store $store -DataFile $scan
        Test-Path -LiteralPath $file | Should -BeTrue
        (Read-HardwareRecord -ScanPath $filed.Path).disks[0].model | Should -Be 'Samsung PM9A1'
        (Get-FleetStoreStamp -Root $store).Split('|')[1] | Should -Be $stamp -Because 'the dashboard must not see a new scan'
        @(Get-ChildItem -LiteralPath $store -Recurse -File -Filter '*.json' | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match 'SanDisk|LaserJet|serveur' }).Count | Should -Be 0
        Read-HardwareRecord -ScanPath (Join-Path $TestDrive 'machines/x/scans/none.json') | Should -Be $null
    }
}
