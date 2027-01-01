# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
# Requires -Version 5.1
<#
.SYNOPSIS
    What the fleet history lets one conclude: the estimate and the signals.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    foreach ($m in @('Kivigi-FleetDrift', 'Kivigi-FleetInsight', 'Kivigi-FleetDashboard')) {
        Import-Module (Join-Path $script:RepoRoot "SCRIPTS\Fleet\$m.psm1") -Force -DisableNameChecking
    }
    Set-FleetDashboardLookup -Lookup $null
    # The dates expected below are those of UTC, on any PC.
    Set-FleetDashboardZone ([System.TimeZoneInfo]::Utc)
    $script:T0 = [datetime]'2026-06-01T00:00:00'

    function New-Pc {
        # Scans: day = 'R1:ok R2:defect ...'
        param([string]$Name, [System.Collections.IDictionary]$Scans)
        $list = @()
        foreach ($one in $Scans.GetEnumerator()) {
            $st = @{}; $sev = @{}
            foreach ($x in ($one.Value -split ' ')) { $a = $x -split ':'; $st[$a[0]] = $a[1]; $sev[$a[0]] = 0; if ($a[1] -eq 'defect') { $sev[$a[0]] = 3 } }
            $list += [PSCustomObject]@{ ScanUtc = $script:T0.AddDays([double]$one.Key); Snapshot = @{ anssi = $st; nis2 = @{}; iso27001 = @{}; Severity = $sev } }
        }
        return [PSCustomObject]@{ Id = $Name; Label = $Name; Status = 'active'; Scans = $list }
    }
    function Get-Agg { param([object[]]$Pcs) return (New-FleetAggregation -Machines $Pcs -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(60)) }
    function Get-Kind { param($Pcs, [string]$Kind) return @(Get-FleetSignal -Aggregation (Get-Agg $Pcs) | Where-Object { $_.Kind -eq $Kind }) }
}

AfterAll {
    foreach ($m in @('Kivigi-FleetDashboard', 'Kivigi-FleetInsight', 'Kivigi-FleetDrift')) { Remove-Module $m -Force -ErrorAction SilentlyContinue }
}

Describe 'The estimate' -Tag 'Fast' {

    BeforeAll {
        $script:Agg = Get-Agg @(
            (New-Pc 'A' ([ordered]@{ 40 = 'R8:defect R34:ok R4:partial R36:ok' })),
            (New-Pc 'B' ([ordered]@{ 41 = 'R8:ok R34:ok' })),
            (New-Pc 'OLD' ([ordered]@{ 2 = 'R8:defect R34:defect' })))
    }

    It 'splits the very score the page shows, and leaves silent workstations out' {
        $o = Get-FleetOutlook -Aggregation $script:Agg
        $o.Frameworks.anssi.Good | Should -Be $script:Agg.Posture.anssi.End
        $o.Frameworks.anssi.Good | Should -Be 0.75
        $o.Frameworks.anssi.Bad  | Should -Be 0.125
        $o.Frameworks.anssi.Todo | Should -Be 0.125
        $o.Frameworks.anssi.After | Should -Be 0.875
        @($o.Machines | ForEach-Object { $_.Id }) | Should -Be @('A', 'B')
    }

    It 'gives the other frameworks no estimate without their cross-reference' {
        (Get-FleetOutlook -Aggregation $script:Agg).Frameworks.nis2.After | Should -BeNullOrEmpty
    }

    It 'reaches NIS2 and ISO through the cross-reference, as their scores do' {
        $set = Import-FleetFrameworkSet -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        $report = { param($r8) [PSCustomObject]@{ ModuleDetails = @([PSCustomObject]@{ Rules = @(
            [PSCustomObject]@{ Id = 'R8'; FindingClass = $r8 }, [PSCustomObject]@{ Id = 'R34'; FindingClass = 'ok' }, [PSCustomObject]@{ Id = 'R36'; FindingClass = 'ok' }) }) } }
        $mk = { param($c) New-FleetAggregation -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(60) -Machines @([PSCustomObject]@{ Id = 'A'; Label = 'A'; Status = 'active'
            Scans = @([PSCustomObject]@{ ScanUtc = $script:T0.AddDays(50); Snapshot = (Get-ScanSnapshot -ReportData (& $report $c) -Set $set) }) }) }
        $then = Get-FleetOutlook -Aggregation (& $mk 'defect') -Set $set
        $real = Get-FleetOutlook -Aggregation (& $mk 'ok') -Set $set
        foreach ($fw in @('nis2', 'iso27001')) {
            $then.Frameworks[$fw].Good | Should -BeLessThan $then.Frameworks[$fw].After
            $then.Frameworks[$fw].After | Should -Be $real.Frameworks[$fw].Good
        }
    }

    It 'gives the same NIS2 and ISO scores as a new scan, with only some corrections ticked' {
        $set = Import-FleetFrameworkSet -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        $mk = { param([string[]]$Fixed)
            $rules = @(1..42 | ForEach-Object { $c = 'ok'; if ("R$_" -in @('R8', 'R9', 'R21', 'R34', 'R36')) { $c = 'defect' }; if ($_ -in @(4, 17)) { $c = 'partial' }; if ($Fixed -contains "R$_") { $c = 'gap'; if (@(Get-FleetVerifiableRule) -contains "R$_") { $c = 'ok' } }; [PSCustomObject]@{ Id = "R$_"; FindingClass = $c } })
            $rep = [PSCustomObject]@{ ModuleDetails = @([PSCustomObject]@{ Rules = $rules }) }
            $agg = New-FleetAggregation -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(60) -Machines @([PSCustomObject]@{ Id = 'A'; Label = 'A'; Status = 'active'
                Scans = @([PSCustomObject]@{ ScanUtc = $script:T0.AddDays(50); Snapshot = (Get-ScanSnapshot -ReportData $rep -Set $set) }) })
            return (New-FleetDriftModel -Aggregation $agg -Set $set).Model }
        $today = & $mk @()
        foreach ($ticked in @(@('R8', 'R9'), @('R34'), @('R8', 'R9', 'R21', 'R34', 'R36'))) {
            $f = InModuleScope Kivigi-FleetDashboard -Parameters @{ m = $today; r = $ticked } { param($m, $r) Get-FleetPlanFigure -Model $m -Rules $r }
            $real = & $mk $ticked
            [math]::Round($f.Score, 6) | Should -Be ([math]::Round($real.outlook.anssi.verified, 6)) -Because "anssi, $ticked"
            foreach ($fw in @('nis2', 'iso27001')) { [math]::Round($f.Other[$fw], 6) | Should -Be ([math]::Round($real.outlook.$fw.verified, 6)) -Because "$fw, $ticked" }
        }
    }

    It 'prints on the page the figures of the ticked corrections' {
        $m = (New-FleetDriftModel -Aggregation $script:Agg).Model
        $html = ConvertTo-FleetDriftHtml -Model $m
        $html | Should -Match 'id="sim-score"[^>]*>88%<'
        $html | Should -Match 'id="sim-open">0<'
        $html | Should -Match 'id="sim-work">1<'
        $html | Should -Match 'data-m="2/4/R8\|2/2/"'
        $html | Should -Match 'data-fix="R8" data-risk="3" checked'
        $html | Should -Match 'data-pays="R8"'
    }

    It 'promises no point for a correction that leaves the rule to complete' {
        $m = (New-FleetDriftModel -Aggregation (Get-Agg @((New-Pc 'A' ([ordered]@{ 40 = 'R12:defect R34:ok' }))))).Model
        $m.outlook.anssi.afterAllCorrections | Should -Be 0.5
        $html = ConvertTo-FleetDriftHtml -Model $m
        $html | Should -Match 'id="sim-score"[^>]*>50%<'
        $html | Should -Match 'id="sim-open">0<'
        $html | Should -Match '<small>R12, [^<]*0 pts<'
        $html | Should -Match 'The risk goes down; the ANSSI score stays about the same'
        $html | Should -Not -Match 'we estimate that the score'
    }
}

Describe 'The highest score a scan can show' -Tag 'Fast' {

    BeforeAll {
        $script:Set = Import-FleetFrameworkSet -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        function Get-Look { param([string]$States) return (New-FleetDriftModel -Client 'X' -Aggregation (Get-Agg @((New-Pc 'A' ([ordered]@{ 40 = $States })))) -Set $script:Set).Model }
    }

    It 'counts what a scan can confirm, and leaves the rest to complete' {
        # R8 and R34 can be confirmed, R4 and R12 cannot; R31 was not read.
        $o = Get-FleetOutlook -Aggregation (Get-Agg @((New-Pc 'A' ([ordered]@{ 40 = 'R8:defect R34:gap R4:partial R12:defect R31:blind' }))))
        $o.Frameworks.anssi.Highest | Should -Be 0.5
        $o.Frameworks.anssi.After | Should -Be 0.25
    }

    It 'is never below the score, even for a verdict no scan gives today' {
        (Get-FleetOutlook -Aggregation (Get-Agg @((New-Pc 'A' ([ordered]@{ 40 = 'R4:ok R12:ok' }))))).Frameworks.anssi.Highest | Should -Be 1
    }

    It 'says nothing when nothing was read' {
        (Get-FleetOutlook -Aggregation (Get-Agg @((New-Pc 'A' ([ordered]@{ 40 = 'R31:blind' }))))).Frameworks.anssi.Highest | Should -BeNullOrEmpty
    }

    It 'stands beside the score on the page and in the message' {
        $m = Get-Look 'R8:defect R34:ok R4:partial R12:partial'
        $m.outlook.anssi.highest | Should -Be 0.5
        $page = ConvertTo-FleetDriftHtml -Model $m -Language 'en' -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        $page | Should -Match '<div class="big">25%<span class="of">of a possible 50%</span>'
        $page | Should -Match 'Highest a scan can show: 50%'
        $page | Should -Match 'can show 50% at most'
    }
}

Describe 'Days are the technician''s own' -Tag 'Fast' {

    BeforeAll {
        # Two zones with no daylight saving: the same day is expected on any PC.
        $script:East = [System.TimeZoneInfo]::CreateCustomTimeZone('Test+2', [timespan]::FromHours(2), 'Test+2', 'Test+2')
        $script:West = [System.TimeZoneInfo]::CreateCustomTimeZone('Test-5', [timespan]::FromHours(-5), 'Test-5', 'Test-5')
        $set = Import-FleetFrameworkSet -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        # Scanned at 23:30 UTC on 19 June and 01:30 UTC on 11 July; the window
        # ends at 22:30 UTC on 30 July.
        $pc = New-Pc 'PC-A' ([ordered]@{ 18.97917 = 'R8:ok R34:ok'; 40.0625 = 'R8:defect R34:ok' })
        $agg = New-FleetAggregation -Machines @($pc) -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(59.9375)
        $script:DayModel = (New-FleetDriftModel -Client 'X' -Aggregation $agg -Set $set).Model
        function Get-PageIn { param($Zone) Set-FleetDashboardZone $Zone; return (ConvertTo-FleetDriftHtml -Model $script:DayModel -Language 'en' -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')) -replace '&#160;', ' ' }
    }

    AfterAll { Set-FleetDashboardZone ([System.TimeZoneInfo]::Utc) }

    It 'shows the end of the period, the scans and the replay two hours east of UTC' {
        $h = Get-PageIn $script:East
        $h | Should -Match 'as of 31 July 2026'
        $h | Should -Not -Match '30 July 2026'
        $h | Should -Match 'data-last="2026-07-11"'
        $h | Should -Match '2026-06-20T01:30:\d\dZ'
        $h | Should -Not -Match '2026-06-19T'
    }

    It 'shows them five hours west of UTC' {
        $h = Get-PageIn $script:West
        $h | Should -Match 'as of 30 July 2026'
        $h | Should -Match 'data-last="2026-07-10"'
        $h | Should -Match '2026-06-19T18:30:\d\dZ'
    }

    It 'keeps UTC in the data, whatever the zone' {
        "$($script:DayModel.window.end)" | Should -Match '^2026-07-30T22:30:\d\dZ$'
    }
}

Describe 'The estimate against the collector' -Tag 'Fast' {

    BeforeAll {
        $build = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'
        . (Join-Path $script:RepoRoot 'tests\Get-EvaluatorSource.ps1')
        . ([scriptblock]::Create((Get-EvaluatorSource -ScriptPath $build)))
        function New-Sec { param([object[]]$Rows) return @{ Checks = @($Rows | ForEach-Object { @{ Category = $_[0]; Check = $_[1]; Value = $_[2]; Status = $_[3] } }) } }
        function Get-Verdict {
            # What the collector says of one rule, as the fleet history keeps it.
            param([string]$Rule, [object[]]$Rows)
            $x = New-Sec $Rows; $a = @{}
            foreach ($p in (Get-Command "Get-$Rule").Parameters.Keys) { if ($p -in @('Sec', 'Pch', 'Net')) { $a[$p] = $x } }
            $v = & "Get-$Rule" @a
            if ($v.ContainsKey('FindingClass')) { return $v.FindingClass }
            return (Get-RuleFindingClass $v.Status $v.Detail)
        }
        # For each rule: a scan in defect, then a scan once the correction of
        # the plan is made, on an ordinary workstation.
        $admins = @('Identity', 'Local Admin Accounts', '2 (Administrator, tech)', 'Pass')
        $fwOn = @('NetSec', 'Firewall - Public', 'Enabled', 'Pass'); $av = @('Defender', 'Real-Time Protection', 'On', 'Pass')
        $bl = @('Encryption', 'BitLocker C: (OperatingSystem)', 'On', 'Pass')
        $smbOff = @('Surface', 'SMBv1 Protocol', 'Disabled', 'Pass')
        $storage = @('Surface', 'Removable Storage Policy', 'None', 'Warning'); $creds = @('Identity', 'Stored Credentials', '2 entries', 'Info')
        $script:Cases = [ordered]@{
            R8  = @(@($admins, @('Identity', 'Guest Account', 'Enabled', 'Fail')), @($admins, @('Identity', 'Guest Account', 'Disabled', 'Pass')))
            R9  = @(@(, @('Surface', 'Shared Folders', 'Shares=1; Everyone=1; Open=Docs:Full', 'Warning')), @(, @('Surface', 'Shared Folders', 'Shares=1; Everyone=0', 'Pass')))
            R10 = @(@(, @('Identity', 'Password Policy', 'MinLength=0; Complexity=On; LockoutThreshold=0; History=0', 'Fail')), @(, @('Identity', 'Password Policy', 'MinLength=12; Complexity=On; LockoutThreshold=10; History=24', 'Pass')))
            R11 = @(@($creds, @('Identity', 'LSA Protection', 'Disabled', 'Warning')), @($creds, @('Identity', 'LSA Protection', 'Enabled', 'Pass')))
            R12 = @(@(, @('Identity', 'Auto-Logon', 'Enabled (user)', 'Fail')), @(, @('Identity', 'Auto-Logon', 'Disabled', 'Pass')))
            R14 = @(@(@('NetSec', 'Firewall - Public', 'Disabled', 'Fail'), $av, $bl), @($fwOn, $av, $bl))
            R15 = @(@($storage, @('Surface', 'AutoRun', 'Enabled', 'Warning')), @($storage, @('Surface', 'AutoRun', 'Disabled', 'Pass')))
            R17 = @(@(, @('NetSec', 'Firewall - Public', 'Disabled', 'Fail')), @(, $fwOn))
            R20 = @(@(, @('NetSec', 'WiFi Security', 'WEP', 'Fail')), @(, @('NetSec', 'WiFi Security', 'WPA2-Personal', 'Pass')))
            R21 = @(@(@('Surface', 'SMBv1 Protocol', 'ENABLED (vulnerable)', 'Fail'), @('Surface', 'Legacy Protocols', 'TLS10=Default; TLS11=Default; LLMNR=On; NetBIOS=On; NTLMv1=Off', 'Warning')),
                    @(@('Surface', 'SMBv1 Protocol', 'Disabled', 'Pass'), @('Surface', 'Legacy Protocols', 'TLS10=Default; TLS11=Default; LLMNR=Off; NetBIOS=Off; NTLMv1=Off', 'Pass')))
            R29 = @(@($admins, @('PrivEsc', 'UAC Level', 'UAC disabled (EnableLUA=0)', 'Fail')), @($admins, @('PrivEsc', 'UAC Level', 'Always notify', 'Pass')))
            R31 = @(@(, @('Encryption', 'BitLocker C: (OperatingSystem)', 'Off', 'Fail')), @(, $bl))
            R34 = @(@(, @('Patching', 'Last Windows Update', '90 days ago', 'Fail')), @(, @('Patching', 'Last Windows Update', '2 days ago', 'Pass')))
            R35 = @(@(, @('Patching', 'OS Lifecycle', 'Status=Unsupported; Product=Windows 10 22H2; EndDate=2025-10-14; DaysLeft=-435; Esu=None', 'Fail')), @(, @('Patching', 'OS Lifecycle', 'Status=Supported; Product=Windows 11 25H2; EndDate=2027-10-12; DaysLeft=290; Esu=None', 'Pass')))
            R36 = @(@(@('WinSec', 'Logon Audit Policy', 'Minimal', 'Warning'), @('PSSecurity', 'Script Block Logging', 'Not configured', 'Warning')), @(@('WinSec', 'Logon Audit Policy', 'Success and Failure', 'Pass'), @('PSSecurity', 'Script Block Logging', 'Enabled', 'Pass')))
        }
    }

    It 'knows every rule one scan can verify, and only those' {
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Kivigi-CrossReference.psm1') -DisableNameChecking
        # R17 is the exception: verified in the report once the firewall is on,
        # to complete in the score, because the rest of the rule was not read.
        $cv = @(1..42 | Where-Object { (Get-Command "Get-R$_").Definition -match '\$?st(atus)? ?= ?''cv''' } | ForEach-Object { "R$_" })
        ($cv -join ' ') | Should -Be ((@(Get-ConfirmableRule) + 'R17' | Sort-Object { [int]$_.Substring(1) }) -join ' ')
        (Get-Command Get-R17).Definition | Should -Match "Status='cv'; FindingClass='gap'"
    }

    It 'covers every rule the collector can put in defect' {
        @(1..42 | Where-Object { (Get-Command "Get-R$_").Definition -match "'defect'" } | ForEach-Object { "R$_" }) | Should -Be @($script:Cases.Keys)
    }

    It 'counts a point for the rules the next scan reports as verified, and no other' {
        foreach ($r in $script:Cases.Keys) { Get-Verdict $r $script:Cases[$r][0] | Should -Be 'defect' -Because $r }
        $now = @($script:Cases.Keys | Where-Object { (Get-Verdict $_ $script:Cases[$_][1]) -eq 'ok' })
        @(Get-FleetVerifiableRule) | Should -Be $now
    }
}

Describe 'The signals' -Tag 'Fast' {

    It 'sees a rule lost on two workstations between the same dates, as a hypothesis' {
        $s = @(Get-Kind @(
            (New-Pc 'A' ([ordered]@{ 30 = 'R8:ok R4:ok'; 44 = 'R8:defect R4:ok' })),
            (New-Pc 'B' ([ordered]@{ 35 = 'R8:ok R4:ok'; 50 = 'R8:defect R4:ok' }))) 'together')
        $s.Count | Should -Be 1
        $s[0].Machines | Should -Be @('A', 'B')
        $s[0].From | Should -Be $script:T0.AddDays(35)
        $s[0].To | Should -Be $script:T0.AddDays(44)
        $s[0].Hypothesis | Should -BeTrue
    }

    It 'does not link two losses that cannot have happened at the same time' {
        Get-Kind @(
            (New-Pc 'A' ([ordered]@{ 20 = 'R8:ok'; 30 = 'R8:defect'; 50 = 'R8:defect' })),
            (New-Pc 'B' ([ordered]@{ 30 = 'R8:ok'; 50 = 'R8:defect' }))) 'together' | Should -BeNullOrEmpty
    }

    It 'sees a workstation that gets worse at each scan, and forgets what was corrected since' {
        $s = @(Get-Kind @((New-Pc 'A' ([ordered]@{ 20 = 'R8:ok R9:ok R4:ok'; 30 = 'R8:defect R9:ok R4:ok'; 40 = 'R8:defect R9:defect R4:ok' }))) 'slide')
        $s.Count | Should -Be 1
        $s[0].Count | Should -Be 2
        $s[0].Rules | Should -Be @('R8', 'R9')
        Get-Kind @((New-Pc 'A' ([ordered]@{ 20 = 'R8:ok R9:ok'; 30 = 'R8:defect R9:ok'; 40 = 'R8:ok R9:defect' }))) 'slide' | Should -BeNullOrEmpty
    }

    It 'sees three rules lost at once, not two' {
        @(Get-Kind @((New-Pc 'A' ([ordered]@{ 30 = 'R8:ok R9:ok R12:ok'; 40 = 'R8:defect R9:defect R12:defect' }))) 'burst').Count | Should -Be 1
        Get-Kind @((New-Pc 'A' ([ordered]@{ 30 = 'R8:ok R9:ok R12:ok'; 40 = 'R8:defect R9:defect R12:ok' }))) 'burst' | Should -BeNullOrEmpty
    }

    It 'sees a correction undone, and not one that was never made' {
        $s = @(Get-Kind @((New-Pc 'A' ([ordered]@{ 20 = 'R8:defect'; 30 = 'R8:ok'; 40 = 'R8:defect' }))) 'returned')
        $s[0].Rules | Should -Be @('R8')
        Get-Kind @((New-Pc 'A' ([ordered]@{ 20 = 'R8:defect'; 30 = 'R8:partial'; 40 = 'R8:defect' }))) 'returned' | Should -BeNullOrEmpty
    }

    It 'keeps saying it while the defect stays, but not for a return before the period' {
        @(Get-Kind @((New-Pc 'A' ([ordered]@{ 20 = 'R8:defect'; 30 = 'R8:ok'; 40 = 'R8:defect'; 50 = 'R8:defect' }))) 'returned').Count | Should -Be 1
        Get-Kind @((New-Pc 'A' ([ordered]@{ -40 = 'R8:defect'; -30 = 'R8:ok'; -20 = 'R8:defect'; 50 = 'R8:defect' }))) 'returned' | Should -BeNullOrEmpty
    }

    It 'sees a shared defect, a rule read nowhere, and a silent workstation' {
        $pcs = @(
            (New-Pc 'A' ([ordered]@{ 50 = 'R8:defect R4:partial' })), (New-Pc 'B' ([ordered]@{ 50 = 'R8:defect R4:gap' })),
            (New-Pc 'C' ([ordered]@{ 50 = 'R8:defect R4:blind' })), (New-Pc 'D' ([ordered]@{ 50 = 'R8:ok R4:partial' })),
            (New-Pc 'OLD' ([ordered]@{ 2 = 'R8:ok R4:ok' })))
        (Get-Kind $pcs 'common')[0].Machines | Should -Be @('A', 'B', 'C')
        (Get-Kind $pcs 'common')[0].Total | Should -Be 4
        (Get-Kind $pcs 'unread')[0].Rules | Should -Be @('R4')
        (Get-Kind $pcs 'silent')[0].Machines | Should -Be @('OLD')
    }

    It 'sees a few workstations that hold most of the defects, and not a tie' {
        $mk = { param([int[]]$Counts) $i = 0; foreach ($c in $Counts) { $i++; $st = @(1..8 | ForEach-Object { $v = 'ok'; if ($_ -le $c) { $v = 'defect' }; "R${_}:$v" }); New-Pc "P$i" ([ordered]@{ 50 = ($st -join ' ') }) } }
        $s = @(Get-Kind (& $mk @(6, 5, 1, 1, 0)) 'few')
        $s.Count | Should -Be 1
        $s[0].Machines | Should -Be @('P1', 'P2')
        @($s[0].Trace).Count | Should -Be 5
        @(Get-Kind (& $mk @(3, 3, 3, 1, 0)) 'few').Count | Should -Be 0
        @(Get-Kind (& $mk @(2, 2, 2, 2, 2)) 'few').Count | Should -Be 0
        @(Get-Kind (& $mk @(6, 5, 0, 0)) 'few').Count | Should -Be 0
        $html = ConvertTo-FleetDriftHtml -Model (New-FleetDriftModel -Aggregation (Get-Agg (& $mk @(6, 5, 1, 1, 0)))).Model
        $html | Should -Match '2 workstations hold 85% of the defects'
        $html | Should -Match 'data-line="[^"]+\(R1, [^"]+\): P1, P2, P3, P4"'
    }

    It 'sees defects that open the way to one another on one workstation, the longest chain once' {
        $s = @(Get-Kind @((New-Pc 'A' ([ordered]@{ 50 = 'R15:defect R29:defect R11:defect' })), (New-Pc 'B' ([ordered]@{ 50 = 'R15:defect R29:ok R11:defect' }))) 'chain')
        $s.Count | Should -Be 1
        $s[0].Machines | Should -Be @('A')
        $s[0].Rules | Should -Be @('R15', 'R29', 'R11')
        $s[0].Hypothesis | Should -BeTrue
        # Spread over two workstations, they do not add up.
        @(Get-Kind @((New-Pc 'A' ([ordered]@{ 50 = 'R8:defect R9:ok' })), (New-Pc 'B' ([ordered]@{ 50 = 'R8:ok R9:defect' }))) 'chain').Count | Should -Be 0
    }

    It 'keeps the order of a chain on the page, and says that nothing proves it was used' {
        $html = ConvertTo-FleetDriftHtml -Model (New-FleetDriftModel -Aggregation (Get-Agg @((New-Pc 'A' ([ordered]@{ 50 = 'R12:defect R29:defect R11:defect' }))))).Model
        $one = [regex]::Match($html, '<article class="card g-chain">.*?</article>').Value
        @([regex]::Matches($one, '>(R\d+)</text>') | ForEach-Object { $_.Groups[1].Value }) | Should -Be @('R12', 'R29', 'R11')
        $one | Should -Match 'Nothing shows that it was used'
    }

    It 'says nothing of an empty fleet, and draws every kind without an error' {
        @(Get-FleetSignal -Aggregation (Get-Agg @())).Count | Should -Be 0
        $pcs = @(
            (New-Pc 'PC-A' ([ordered]@{ 20 = 'R8:defect R9:ok R12:ok R14:ok R4:partial'; 30 = 'R8:ok R9:ok R12:ok R14:ok R4:partial'; 44 = 'R8:defect R9:defect R12:defect R14:ok R4:partial'; 50 = 'R8:defect R9:defect R12:defect R14:defect R4:partial' })),
            (New-Pc 'PC-B' ([ordered]@{ 30 = 'R8:ok R9:ok R12:ok R14:ok R4:partial'; 50 = 'R8:defect R9:defect R12:ok R14:ok R4:partial' })),
            (New-Pc 'PC-C' ([ordered]@{ 50 = 'R8:defect R9:ok R12:ok R14:ok R4:partial' })),
            (New-Pc 'PC-OLD' ([ordered]@{ 2 = 'R8:ok' })))
        $m = (New-FleetDriftModel -Aggregation (Get-Agg $pcs)).Model
        @($m.signals | ForEach-Object { $_.kind } | Sort-Object -Unique) | Should -Be @('burst', 'chain', 'common', 'returned', 'silent', 'slide', 'together', 'unread')
        $html = ConvertTo-FleetDriftHtml -Model $m
        $shown = [regex]::Matches($html, '<article class="card g-(\w+)">.*?</article>')
        $shown.Count | Should -Be 6
        foreach ($one in $shown) { $one.Value | Should -Match '<svg class="viz"' -Because $one.Groups[1].Value }
        $html | Should -Match 'class="card g-together"'
        # The drawings name workstations too.
        $anon = New-FleetDriftModel -Aggregation (Get-Agg $pcs) -Anonymize
        (ConvertTo-FleetDriftHtml -Model $anon.Model) + ($anon.Model | ConvertTo-Json -Depth 12) | Should -Not -Match 'PC-(A|B|C|OLD)'
    }
}

Describe 'The fleet at a glance' -Tag 'Fast' {

    BeforeAll {
        function Get-Page { param([int]$Count, [string]$Scan = 'R8:defect R34:ok R4:partial')
            $pcs = @(1..$Count | ForEach-Object { New-Pc ('PC-{0:00}' -f $_) ([ordered]@{ 30 = 'R8:ok R34:ok R4:partial'; 50 = $Scan }) })
            return (ConvertTo-FleetDriftHtml -Model (New-FleetDriftModel -Aggregation (Get-Agg $pcs)).Model)
        }
    }

    It 'gives ten workstations a tile, and every other one a square' {
        $html = Get-Page 14
        [regex]::Matches($html, '<li class="pc ').Count | Should -Be 10
        [regex]::Matches($html, 'class="sq ').Count | Should -Be 4
        [regex]::Matches((Get-Page 10), 'class="sq ').Count | Should -Be 0
    }

    It 'draws each rule of a workstation once, in the group of its state' {
        $tile = [regex]::Match((Get-Page 1), '<li class="pc .*?</li>').Value
        [regex]::Matches($tile, '<use href="#a\d+"').Count | Should -Be 42
        $tile | Should -Match '<g class="rd"><use href="#a8"[^<]*</g>|<g class="rd"><use href="#a8"/></g>'
    }

    It 'shows the plan by workstation up to twelve, then as a share of the fleet' {
        $small = Get-Page 12; $large = Get-Page 13
        $small | Should -Match '<table class="grid many">'
        [regex]::Matches($small, '<span class="dt k3">').Count | Should -Be 12
        $large | Should -Match '<table class="bars">'
        $large | Should -Match 'class="bar1 k3"[^>]*><i style="flex:13"></i><u style="flex:0">'
    }

    It 'says beside each correction what it brings alone, as the estimate counts it' {
        # 33% today; 67% with the only defect corrected.
        Get-Page 2 'R8:defect R34:ok R4:partial' | Should -Match 'R8, 2 of 2 workstations[^<]*, \+33\.3 pts</small>'
    }

    It 'pictures the defect and its correction when the rule has a card, and only then' {
        # The words come from the bundle; R4 has no card there.
        Set-FleetDashboardLookup -Lookup { param($k, $d) if ($k -like 'report.anssi.measures.R8.*') { return 'words' } return $d }
        try { $html = Get-Page 2 'R8:defect R34:ok R4:defect' } finally { Set-FleetDashboardLookup -Lookup $null }
        [regex]::Matches($html, '<tr class="wy" id="why-R8">').Count | Should -Be 1
        $row = [regex]::Match($html, '<tr class="wy" id="why-R8">.*?</tr>').Value
        $row | Should -Match 'What the defect exposes.*What the correction changes'
        [regex]::Matches($row, '<i class="nd"><svg [^>]*><').Count | Should -Be 4
        $html | Should -Not -Match 'id="why-R4"'
    }

    It 'carries every scan for the replay, 42 states each' {
        $m = [regex]::Match((Get-Page 2), 'id="fleet" data-h="([^"]*)"')
        $h = [System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value) | ConvertFrom-Json
        @($h.pcs).Count | Should -Be 2
        @($h.pcs[0].h).Count | Should -Be 2
        foreach ($s in $h.pcs[0].h) { $s.r.Length | Should -Be 42 }
        $h.pcs[0].h[0].r[7] | Should -Be 'o'
        $h.pcs[0].h[1].r[7] | Should -Be 'd'
        $h.pcs[0].h[1].r[3] | Should -Be 'p'
    }

    It 'names the next step from the plan, and a clean fleet has none' {
        Get-Page 2 | Should -Match '<p class="nh">2 corrections to leave high risk behind<'
        Get-Page 2 'R8:ok R34:ok R4:partial' | Should -Match '<p class="nh">Nothing to correct today<'
    }
}

Describe 'The message for the customer' -Tag 'Fast' {

    It 'says what the page says, and a customer name stays text' {
        $m = (New-FleetDriftModel -Aggregation (Get-Agg @((New-Pc '<b>x' ([ordered]@{ 2 = 'R8:ok' })), (New-Pc 'B' ([ordered]@{ 30 = 'R8:ok R34:ok'; 50 = 'R8:defect R34:ok' }))))).Model
        $html = ConvertTo-FleetDriftHtml -Model $m
        $msg = [regex]::Match($html, '(?s)<div id="msg"[^>]*>(.*?)</div></div></div></section>').Groups[1].Value
        $msg | Should -Match 'hygiene guide is 50%'
        $msg | Should -Match 'fell by 50 points on the 1 workstation '
        $msg | Should -Match 'about 100%'
        $msg | Should -Match '&lt;b&gt;x'
        $msg | Should -Not -Match '<b>x'
        $msg | Should -Not -Match '(?i)<(script|a|img|button)\b'
    }
}

Describe 'What moved, and when' -Tag 'Fast' {

    BeforeAll {
        $script:Moved = (New-FleetDriftModel -Aggregation (Get-Agg @(
            (New-Pc 'A' ([ordered]@{ 10 = 'R8:ok R34:ok R4:partial R31:ok'; 30 = 'R8:defect R34:ok R4:partial R31:ok'; 50 = 'R8:defect R34:defect R4:partial R31:ok' })),
            (New-Pc 'B' ([ordered]@{ 12 = 'R8:defect R34:partial R4:partial R31:ok'; 52 = 'R8:ok R34:ok R4:partial R31:ok' })),
            (New-Pc 'C' ([ordered]@{ 55 = 'R8:ok R34:ok R4:partial R31:ok' })),
            (New-Pc 'D' ([ordered]@{ 12 = 'R8:ok R34:ok R4:partial R31:ok'; 52 = 'R8:ok R34:partial R4:partial R31:ok' }))))).Model
        $script:MovedPage = ConvertTo-FleetDriftHtml -Model $script:Moved
    }

    It 'shares the change of the score between the workstations, and the parts add up to it' {
        $box = [regex]::Match($script:MovedPage, '(?s)why2"><h3>.*?<div class="fw fw-nis2">').Value
        $parts = @([regex]::Matches($box, '<li class="(up|dn)">.*?data-open="([^"]+)".*?<b>(.)([\d.]+)') | ForEach-Object {
            [PSCustomObject]@{ Name = $_.Groups[2].Value; V = [double]::Parse($_.Groups[4].Value, [System.Globalization.CultureInfo]::InvariantCulture) * $(if ($_.Groups[1].Value -eq 'dn') { -1 } else { 1 }) } })
        @($parts | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('A', 'B', 'D')
        [math]::Abs(($parts | Measure-Object V -Sum).Sum - 100 * $script:Moved.posture.anssi.delta) | Should -BeLessThan 0.2
    }

    It 'dates a loss by the scan that first showed it' {
        $row = [regex]::Match($script:MovedPage, '(?s)<li class="lo k3">(?:(?!</li>).)*<p>R34(?:(?!</li>).)*</li>').Value
        $row | Should -Match 'data-open="A">A</button>[^<]*21'
        $row | Should -Not -Match 'data-open="B"'
    }

    It 'puts the rules in defect first, with the number of workstations' {
        $ids = @([regex]::Matches($script:MovedPage, '<tr( class="hd")?><th scope="row"[^>]*><span class="rid">(R\d+)<') | ForEach-Object { $_.Groups[2].Value + $(if ($_.Groups[1].Value) { '!' }) })
        $ids | Should -Be @('R8!', 'R34!', 'R4')
        $row = [regex]::Match($script:MovedPage, '(?s)<tr class="hd"><th scope="row"[^>]*><span class="rid">R8<.*?</tr>').Value
        ([regex]::Match($row, '(?s)class="cn">(.*?)</td>').Groups[1].Value -replace '<[^>]+>', ' ') | Should -Match '^\s*1\s+/\s*4\b'
    }
}
