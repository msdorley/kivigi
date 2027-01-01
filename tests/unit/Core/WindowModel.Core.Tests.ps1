#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - What the Kivigi window shows and how it chooses the next step.

    No window is opened here, so these tests run anywhere. The scans are small
    made-up files, filed through the same store as real ones.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS/Fleet/Kivigi-FleetStore.psm1') -DisableNameChecking
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS/Core/Kivigi-WindowModel.psm1') -Force -DisableNameChecking

    function Add-TestScan {
        param([string]$Reports, [string]$Client, [string]$Name = 'PC-VENTES-03', [string]$Serial = 'SN-1', [datetime]$At, [int[]]$Defects = @(), [string]$Folder = '')
        $rules = @(foreach ($i in 1..42) {
            if ($Defects -contains $i) { @{ Id = "R$i"; Status = 'pv'; FindingClass = 'defect' } }
            elseif ($i % 3 -eq 0) { @{ Id = "R$i"; Status = 'cv'; FindingClass = 'ok' } }
            elseif ($i % 3 -eq 1) { @{ Id = "R$i"; Status = 'pv'; FindingClass = 'gap' } }
            else { @{ Id = "R$i"; Status = 'hp'; FindingClass = 'hp' } }
        })
        $d = @{
            Report = @{ Id = "KVG-$($At.ToString('yyyyMMdd'))-$Name-001"; GeneratedAt = $At.ToString('o'); Client = $Client }
            Machine = @{ Hostname = $Name; Serial = $Serial }; ModuleDetails = @(@{ Rules = $rules })
        }
        $f = Join-Path ([System.IO.Path]::GetTempPath()) ('kvw-' + [guid]::NewGuid().ToString('N') + '.json')
        $d | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $f -Encoding UTF8
        if (-not $Folder) { $Folder = Get-FleetStoreFolderName -Client $Client }
        try { $null = Add-FleetScan -Root (Join-Path $Reports $Folder) -Path $f } finally { Remove-Item -LiteralPath $f }
    }
    function New-Fact { param([string]$Name = 'PC-VENTES-03', [string]$Serial = 'SN-1', [bool]$Admin = $true) [PSCustomObject]@{ Hostname = $Name; Serial = $Serial; IsAdmin = $Admin } }
    function New-Scan { param([datetime]$At, [int]$Defects = 0, [int]$Read = 26) [PSCustomObject]@{ At = $At; Defects = $Defects; Read = $Read } }
    $script:Now = [datetime]'2026-07-13T10:00:00'
}

Describe 'What a scan reads and says' -Tag 'Fast' {
    BeforeAll {
        $script:Logs = Join-Path ([System.IO.Path]::GetTempPath()) ('kvl-' + [guid]::NewGuid().ToString('N')); $null = New-Item -ItemType Directory -Path $script:Logs
        function Set-Log { param([string]$Name, [object[]]$Checks) $f = Join-Path $script:Logs $Name; @{ Checks = [object[]]$Checks } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $f -Encoding UTF8; return $f }
        function Get-Fact { param($Reading, [string]$Id) $f = @($Reading.Facts | Where-Object { $_.Id -eq $Id })[0]; return "$($f.State) $($f.Value)".Trim() }
    }
    AfterAll { Remove-Item -LiteralPath $script:Logs -Recurse -Force -ErrorAction SilentlyContinue }

    It 'finds the files of this PC only, from the start of the scan on' {
        $a = Set-Log 'SecurityScan_PC-A_20260713_100000.json' @(); $null = Set-Log 'PCHealth_PC-AB_20260713_100000.json' @(); $old = Set-Log 'NetRepair_PC-A_20260712_100000.json' @()
        (Get-Item -LiteralPath $old).LastWriteTime = (Get-Date).AddDays(-1)
        $x = Get-WindowLog -LogsDir $script:Logs -Hostname 'PC-A' -Since (Get-Date).AddMinutes(-5)
        @($x.Keys) -join ',' | Should -Be 'security'; $x.security | Should -Be $a
        (Get-WindowLog -LogsDir $script:Logs -Hostname 'PC-A').Count | Should -Be 2
        (Get-WindowLog -LogsDir (Join-Path $script:Logs 'none') -Hostname 'PC-A').Count | Should -Be 0
    }
    It 'says not read for what the tool could not read, and never off' {
        $r = Get-WindowReading -Id 'security' -Path (Set-Log 'a.json' @(@{ Check = 'Secure Boot'; Status = 'Undetermined' }, @{ Check = 'BitLocker C: (OperatingSystem)'; Status = 'Fail' }))
        Get-Fact $r 'secureboot' | Should -Be 'unread'; Get-Fact $r 'antivirus' | Should -Be 'unread'; Get-Fact $r 'encryption' | Should -Be 'off'
        $r.Total | Should -Be 2; $r.Unread | Should -Be 1
    }
    It 'reads health and network' {
        $r = Get-WindowReading -Id 'health' -Path (Set-Log 'b.json' @(@{ Item = 'SMART - Disk 0'; Status = 'Critical' }, @{ Item = 'Battery Health'; Status = 'Pass'; Detail = '87.5% capacity' }, @{ Item = 'Uptime'; Status = 'Pass'; Detail = '6.2 days' }))
        Get-Fact $r 'smart' | Should -Be 'off'; Get-Fact $r 'battery' | Should -Be 'on 87'; Get-Fact $r 'uptime' | Should -Be 'on 6'
        $r = Get-WindowReading -Id 'network' -Path (Set-Log 'c.json' @(@{ Check = 'Firewall (Domain)'; Status = 'Pass' }, @{ Check = 'Firewall (Public)'; Status = 'Fail' }))
        Get-Fact $r 'firewall' | Should -Be 'off 1/2'; Get-Fact $r 'internet' | Should -Be 'unread'; Get-Fact $r 'dns' | Should -Be 'unread'
    }
    It 'gives nothing for a file that is missing or not finished' {
        Get-WindowReading -Id 'security' -Path (Join-Path $script:Logs 'none.json') | Should -BeNullOrEmpty
        $f = Join-Path $script:Logs 'half.json'; Set-Content -LiteralPath $f -Value '{ "Checks": [ { "Che'
        Get-WindowReading -Id 'security' -Path $f | Should -BeNullOrEmpty
    }
    It 'gives the verdicts of this scan only, never those of the scan before' {
        $f = Join-Path $script:Logs 'report-data.json'
        @{ Report = @{ GeneratedAt = '2026-07-13T10:00:00' }; Machine = @{}; ModuleDetails = @(@{ Rules = @(@{ Id = 'R1'; Status = 'pv'; FindingClass = 'defect' }) }) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $f -Encoding UTF8
        Get-WindowFreshVerdict -Path $f -Since (Get-Date).AddMinutes(-1) | Should -Match '^du{41}$'
        Get-WindowFreshVerdict -Path $f -Since (Get-Date).AddMinutes(1) | Should -Be ''
    }
    It 'gives what the report says of each rule, in both languages, from the sample of the repository' {
        $d = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS/Compliance/report-data.sample.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $x = Get-WindowDetail -Data $d
        $x.Count | Should -Be 42; $x[4].en | Should -Match 'access denied'; $x[4].fr | Should -Not -Be $x[4].en
        @($x | Where-Object { $null -eq $_ -or -not $_.fr -or -not $_.en }).Count | Should -Be 0
    }
}

Describe 'Numbers in the code of the window' -Tag 'Fast' {
    It 'are never read in the language of the PC (<_>)' -ForEach @('Kivigi-Window.ps1', 'Kivigi-WindowScene.ps1', 'Kivigi-WindowPart.ps1', 'Kivigi-WindowScan.ps1', 'Kivigi-WindowModel.psm1', 'Kivigi-Hardware.psm1') {
        # ConvertFromString refuses 0.43 on a French Windows, where it is 0,43.
        $code = [System.IO.File]::ReadAllText((Join-Path (Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent) "SCRIPTS/Core/$_"))
        $code | Should -Not -Match '\.ConvertFromString\('
        $code | Should -Not -Match '\[(double|decimal|single|datetime)\]::(Try)?Parse\([^,)]*\)'
        $code | Should -Not -Match "\.ToString\('0[.#0]*'\)"
    }
}

Describe 'Customer names (window)' -Tag 'Fast' {
    It 'never turns "<Text>" into a customer' -ForEach @(
        @{ Text = 'r' }, @{ Text = 'H' }, @{ Text = '' }, @{ Text = '  ' }, @{ Text = 'ab' }, @{ Text = '...' }, @{ Text = '-abc' }, @{ Text = '1 2' }, @{ Text = '"""' }
    ) { Test-WindowClientName $Text | Should -BeFalse }

    It 'accepts "<Text>"' -ForEach @(@{ Text = 'SNCF' }, @{ Text = "L'Atelier" }, @{ Text = '3M France' }, @{ Text = ('Caf' + [char]0xE9 + ' Exemple') }) {
        Test-WindowClientName $Text | Should -BeTrue
    }
    It 'leaves nothing a command line would read' {
        Format-WindowClientName ' Cabinet "A" \ B ; $(calc) `x ' | Should -Be 'Cabinet A B (calc) x'
    }
    It 'finds a customer without accents or capitals, by the start of any word' {
        $c = @([PSCustomObject]@{ Name = ('Cabinet ' + [char]0xC9 + 'toile') }, [PSCustomObject]@{ Name = 'Garage Exemple' })
        (Find-WindowClient -Clients $c -Query 'etoi').Matches.Count | Should -Be 1
        (Find-WindowClient -Clients $c -Query 'toi').Matches.Count  | Should -Be 0
        (Find-WindowClient -Clients $c -Query '').Matches.Count     | Should -Be 2
    }
    It 'offers no second customer that would share a folder with the first' {
        $c = @([PSCustomObject]@{ Name = 'Cabinet Exemple' })
        $r = Find-WindowClient -Clients $c -Query 'cabinet-exemple'
        $r.CanCreate | Should -BeFalse
        $r.Matches[0].Name | Should -Be 'Cabinet Exemple'
        (Find-WindowClient -Clients $c -Query 'Cabinet Autre').CanCreate | Should -BeTrue
    }
}

Describe 'Next step (window)' -Tag 'Fast' {
    It 'rule <Rule>, <Step>: <Name>' -ForEach @(
        @{ Name = 'not administrator';           Admin = $false; Client = $true;  Scans = @(@(1, 2));           Changes = @();   Rule = 1; Step = 'admin';  Why = 'admin' }
        @{ Name = 'no customer';                 Admin = $true;  Client = $false; Scans = @();                  Changes = @();   Rule = 2; Step = 'client'; Why = 'client' }
        @{ Name = 'never scanned';               Admin = $true;  Client = $true;  Scans = @();                  Changes = @();   Rule = 3; Step = 'scan';   Why = 'first' }
        @{ Name = 'scan of 8 days';              Admin = $true;  Client = $true;  Scans = @(, @(8, 0));         Changes = @();   Rule = 3; Step = 'scan';   Why = 'old' }
        @{ Name = 'scan of 7 days, no defect';   Admin = $true;  Client = $true;  Scans = @(, @(7, 0));         Changes = @();   Rule = 6; Step = 'report'; Why = 'clean' }
        @{ Name = 'changed since the scan';      Admin = $true;  Client = $true;  Scans = @(, @(2, 3));         Changes = @(1);  Rule = 4; Step = 'scan';   Why = 'changed' }
        @{ Name = 'defects';                     Admin = $true;  Client = $true;  Scans = @(, @(1, 3));         Changes = @();   Rule = 5; Step = 'fix';    Why = 'defects' }
        @{ Name = 'changes older than history';  Admin = $true;  Client = $true;  Scans = @(, @(1, 3));         Changes = @(5);  Rule = 5; Step = 'fix';    Why = 'defects' }
        @{ Name = 'corrections read again';      Admin = $true;  Client = $true;  Scans = @(@(5, 6), @(1, 3));  Changes = @(3);  Rule = 6; Step = 'report'; Why = 'reread' }
        @{ Name = 'new defects, later visit';    Admin = $true;  Client = $true;  Scans = @(@(5, 6), @(1, 3));  Changes = @(9);  Rule = 5; Step = 'fix';    Why = 'defects' }
    ) {
        $s = @($Scans | Where-Object { $_ -is [array] } | ForEach-Object { New-Scan -At $script:Now.AddDays(-$_[0]) -Defects $_[1] })
        $c = @($Changes | ForEach-Object { $script:Now.AddDays(-$_) })
        $n = Get-WindowNextStep -IsAdmin $Admin -HasClient $Client -Scans $s -Changes $c -Now $script:Now
        $n.Rule | Should -Be $Rule
        $n.Step | Should -Be $Step
        $n.Why  | Should -Be $Why
    }
    It 'does not call it progress when the last scan read fewer rules' {
        Get-WindowTrend @((New-Scan $script:Now.AddDays(-2) 6 26), (New-Scan $script:Now 2 12)) | Should -Be 'unclear'
        Get-WindowTrend @((New-Scan $script:Now.AddDays(-2) 6 26), (New-Scan $script:Now 2 26)) | Should -Be 'better'
        Get-WindowTrend @((New-Scan $script:Now.AddDays(-2) 2 26), (New-Scan $script:Now 6 12)) | Should -Be 'worse'
        Get-WindowTrend @() | Should -Be 'none'
    }
}

Describe 'This PC on the stick (window)' -Tag 'Fast' {
    BeforeEach {
        $script:Reports = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $script:Reports
    }
    It 'reads the letters, the count and the figures of its scans' {
        foreach ($i in 1..5) { Add-TestScan -Reports $script:Reports -Client 'Cabinet Exemple' -At $script:Now.AddDays(-10 * $i) -Defects @(1..$i | ForEach-Object { 3 * $_ - 2 }) }
        $s = Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact) -Changes @() -Now $script:Now
        $s.Client | Should -Be 'Cabinet Exemple'
        $s.Known | Should -BeTrue
        $s.ScanCount | Should -Be 5
        @($s.Scans).Count | Should -Be 4
        $s.Scans[-1].Defects | Should -Be 1
        $s.Scans[-1].Verdicts | Should -BeExactly ('dho' + ('pho' * 13))
        $s.Trend | Should -Be 'better'
        $s.Next.Why | Should -Be 'old'
        $s.Scans[-1].At | Should -Be $script:Now.AddDays(-10)
    }
    It 'asks for the customer of a PC that has the same name and another serial number' {
        Add-TestScan -Reports $script:Reports -Client 'Cabinet Exemple' -At $script:Now.AddDays(-1)
        $s = Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact -Serial 'SN-2') -Changes @() -Now $script:Now
        $s.HasClient | Should -BeFalse
        @($s.Scans).Count | Should -Be 0
        $s.Next.Step | Should -Be 'client'
    }
    It 'asks for the customer when a serial number is unknown, then shows the history of the one chosen' {
        Add-TestScan -Reports $script:Reports -Client 'Cabinet Exemple' -At $script:Now.AddDays(-1) -Serial 'Non determine'
        (Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact) -Changes @() -Now $script:Now).HasClient | Should -BeFalse
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-VENTES-03' -Serial 'SN-1' -Client 'Cabinet Exemple'
        (Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact) -Changes @() -Now $script:Now).ScanCount | Should -Be 1
    }
    It 'keeps the customer chosen, and shows none of the scans of another' {
        Add-TestScan -Reports $script:Reports -Client 'Cabinet Exemple' -At $script:Now.AddDays(-1)
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-VENTES-03' -Serial 'SN-1' -Client 'Garage Exemple'
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-AUTRE' -Serial 'SN-9' -Client 'Cabinet Exemple'
        $s = Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact) -Changes @() -Now $script:Now
        $s.Client | Should -Be 'Garage Exemple'
        $s.ScanCount | Should -Be 0
    }
    It 'takes "no customer" as a choice' {
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-VENTES-03' -Serial 'SN-1' -Client ''
        $s = Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact) -Changes @() -Now $script:Now
        $s.HasClient | Should -BeTrue
        $s.Client | Should -Be ''
        $s.Next.Why | Should -Be 'first'
    }
    It 'makes no folder and no file by looking' {
        $null = Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact) -Now $script:Now
        $null = Get-WindowState -ReportsDir (Join-Path $script:Reports 'absent') -Fact (New-Fact) -Now $script:Now
        @(Get-ChildItem -LiteralPath $script:Reports -Recurse).Count | Should -Be 0
    }
    It 'survives a damaged choice file and a damaged scan' {
        Add-TestScan -Reports $script:Reports -Client 'Cabinet Exemple' -At $script:Now.AddDays(-3)
        Add-TestScan -Reports $script:Reports -Client 'Cabinet Exemple' -At $script:Now.AddDays(-1)
        $f = @(Get-ChildItem -LiteralPath $script:Reports -Recurse -Filter '2026-*.json' | Sort-Object Name)[-1]
        Set-Content -LiteralPath $f.FullName -Value '{ broken' -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $script:Reports 'window.json') -Value '{ broken' -Encoding UTF8
        $s = Get-WindowState -ReportsDir $script:Reports -Fact (New-Fact) -Changes @() -Now $script:Now
        @($s.Scans).Count | Should -Be 1
    }
    It 'lists the files of the last scan only, and takes the guide for a guide' {
        foreach ($n in @('KVG-1-PC-001.pdf', 'KVG-1-PC-001.html', 'KVG-1-PC-001-guide.pdf', 'KVG-1-PC-001-guide.html', 'KVG-1-PC-001-commandes.txt', 'KVG-1-PC-0012.pdf', 'KVG-2-PC-001.pdf')) { Set-Content -LiteralPath (Join-Path $script:Reports $n) -Value 'x' }
        $f = @(Get-WindowReportFile -ReportsDir $script:Reports -ReportId 'KVG-1-PC-001')
        (@($f | Sort-Object Kind | ForEach-Object { "$($_.Kind)=$($_.Name)" }) -join ' ') | Should -Be 'cards=KVG-1-PC-001-guide.html commands=KVG-1-PC-001-commandes.txt guide=KVG-1-PC-001-guide.pdf html=KVG-1-PC-001.html pdf=KVG-1-PC-001.pdf'
        @(Get-WindowReportFile -ReportsDir $script:Reports -ReportId '..\x').Count | Should -Be 0
    }
}

Describe 'A scan in progress (window)' -Tag 'Fast' {
    BeforeAll {
        $script:File = Join-Path ([System.IO.Path]::GetTempPath()) ('kvp-' + [guid]::NewGuid().ToString('N') + '.json')
        function Set-TestProgress {
            param([string]$State, [int]$Id = $PID, [datetime]$At = (Get-Date), [string]$Name = 'PC-A')
            @{ hostname = $Name; process = $Id; startedAt = $At.ToString('o'); endedAt = ''; state = $State; log = 'x'; steps = @(@{ id = 'security'; state = 'running'; seconds = 0 }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:File -Encoding UTF8
        }
    }
    AfterAll { Remove-Item -LiteralPath $script:File -ErrorAction SilentlyContinue }
    It 'tells a scan that runs from one that was closed' {
        Set-TestProgress 'running'
        (Get-WindowProgress -Path $script:File -Hostname 'PC-A').State | Should -Be 'running'
        Set-TestProgress 'running' -Id 999999
        (Get-WindowProgress -Path $script:File -Hostname 'PC-A').State | Should -Be 'stopped'
        # The same number, given since to another program.
        Set-TestProgress 'running' -At (Get-Date).AddDays(-30)
        (Get-WindowProgress -Path $script:File -Hostname 'PC-A').State | Should -Be 'stopped'
        Set-TestProgress 'failed' -Id 999999
        (Get-WindowProgress -Path $script:File -Hostname 'PC-A').State | Should -Be 'failed'
    }
    It 'reads nothing from another PC, an absent file or half a file' {
        Set-TestProgress 'running'
        Get-WindowProgress -Path $script:File -Hostname 'PC-B' | Should -BeNullOrEmpty
        Set-Content -LiteralPath $script:File -Value '{ "hostname": "PC-A", "sta'
        Get-WindowProgress -Path $script:File -Hostname 'PC-A' | Should -BeNullOrEmpty
        Get-WindowProgress -Path "$($script:File).none" -Hostname 'PC-A' | Should -BeNullOrEmpty
    }
}

Describe 'The window offers what the black menu offers' -Tag 'Fast' {
    It 'has every key of the black menu, once' {
        $src = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS/Kivigi-Launcher.ps1') -Raw -Encoding UTF8
        $body = $src.Substring($src.IndexOf('function Invoke-MenuKey'))
        $menu = @([regex]::Matches($body, "(?m)^        '([0-9A-Z])'\s+\{") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $menu.Count | Should -BeGreaterThan 15
        $mine = @(Get-WindowToolGroup | ForEach-Object { $_.Tools } | ForEach-Object { $_.Key } | Sort-Object)
        ($mine -join '') | Should -Be ($menu -join '')
    }
    It 'draws the same 42 segments as the fleet dashboard' {
        $arcs = @(Get-WindowRingArc)
        $arcs.Count | Should -Be 42
        $src = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS/Fleet/Kivigi-FleetDashboard.psm1') -Raw -Encoding UTF8
        $src | Should -Match ([regex]::Escape('@(3, 7, 13, 18, 26, 29, 33, 35, 40, 42)'))
        $arcs[0] | Should -Be 'M103.55 3.07 A97 97 0 0 1 114.77 4.13 L111.11 27.85 A73 73 0 0 0 102.67 27.05 Z'
    }
    It 'says why no window can open' {
        Get-WindowBlocker -LanguageMode 'ConstrainedLanguage' -Apartment 'STA' | Should -Be 'language'
        Get-WindowBlocker -LanguageMode 'FullLanguage' -Apartment 'MTA' | Should -Be 'thread'
        Get-WindowBlocker -LanguageMode 'FullLanguage' -Apartment 'STA' | Should -Be ''
    }
}

Describe 'Kivigi window: whose PC is this?' -Tag 'Fast' {
    BeforeEach { $script:Reports = Join-Path ([System.IO.Path]::GetTempPath()) ('kvc ' + [guid]::NewGuid().ToString('N').Substring(0, 8)); $null = New-Item -ItemType Directory -Path $script:Reports }
    AfterEach  { Remove-Item -LiteralPath $script:Reports -Recurse -Force }

    It 'reads "<Domain>" as "<Name>"' -ForEach @(
        @{ Domain = 'contoso.local'; Name = 'Contoso' }, @{ Domain = 'corp.contoso.com'; Name = 'Contoso' }, @{ Domain = 'contoso.co.uk'; Name = 'Contoso' }
        @{ Domain = 'CABINET-EXEMPLE.LAN'; Name = 'Cabinet Exemple' }, @{ Domain = 'CONTOSO'; Name = 'Contoso' }
    ) { @(ConvertTo-WindowClue -Domain $Domain)[0].Name | Should -Be $Name }

    It 'takes no clue from <Case>' -ForEach @(
        @{ Case = 'nothing'; Given = @{} }, @{ Case = 'a domain any company may have'; Given = @{ Domain = 'corp.local' } }, @{ Case = 'a workgroup'; Given = @{ Domain = 'WORKGROUP' } }
        @{ Case = 'the name of the maker'; Given = @{ Owner = 'Exemple Computers'; Maker = 'Exemple Computers' } }, @{ Case = 'a default organisation'; Given = @{ Owner = 'Microsoft'; Tenant = 'Default Directory' } }
    ) { @(ConvertTo-WindowClue @Given).Count | Should -Be 0 }

    It 'suggests, and chooses nothing by itself' {
        $fact = New-Fact; $fact | Add-Member Clues @(ConvertTo-WindowClue -Domain 'contoso.local')
        $s = Get-WindowState -ReportsDir $script:Reports -Fact $fact -Changes @() -Now $script:Now
        $s.HasClient | Should -BeFalse
        $s.Next.Why | Should -Be 'client'
        $s.Suggestion.Client | Should -Be 'Contoso'
        $s.Suggestion.Why | Should -Be 'new'
        @(Get-ChildItem -LiteralPath $script:Reports -Recurse).Count | Should -Be 0
    }
    It 'suggests the customer whose other PC has the same clue, under the name the technician gave' {
        $clue = @(ConvertTo-WindowClue -Domain 'ctso.local')
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-1' -Serial 'A' -Client 'Contoso SARL' -Clues $clue
        $g = Get-WindowSuggestion -ReportsDir $script:Reports -Clues $clue -Clients @()
        $g.Client | Should -Be 'Contoso SARL'
        $g.Why | Should -Be 'seen'
    }
    It 'suggests nothing when two customers share the clue, or two have that name' {
        $clue = @(ConvertTo-WindowClue -Domain 'contoso.local')
        $two = @([PSCustomObject]@{ Name = 'Contoso Lyon' }, [PSCustomObject]@{ Name = 'Contoso Paris' })
        Get-WindowSuggestion -ReportsDir $script:Reports -Clues $clue -Clients $two | Should -BeNullOrEmpty
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-1' -Serial 'A' -Client 'Garage Exemple' -Clues $clue
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-2' -Serial 'B' -Client 'Cabinet Exemple' -Clues $clue
        Get-WindowSuggestion -ReportsDir $script:Reports -Clues $clue -Clients @() | Should -BeNullOrEmpty
    }
    It 'finds a customer already on the stick by its name' {
        $g = Get-WindowSuggestion -ReportsDir $script:Reports -Clues @(ConvertTo-WindowClue -Domain 'contoso.local') -Clients @([PSCustomObject]@{ Name = 'Contoso SARL' }, [PSCustomObject]@{ Name = 'Garage Exemple' })
        $g.Client | Should -Be 'Contoso SARL'
        $g.Why | Should -Be 'name'
    }
    It 'keeps the clue out of the scan history, which reports and dashboards read' {
        Add-TestScan -Reports $script:Reports -Client 'Contoso SARL' -At $script:Now.AddDays(-1)
        Save-WindowChoice -ReportsDir $script:Reports -Hostname 'PC-VENTES-03' -Serial 'SN-1' -Client 'Contoso SARL' -Clues @(ConvertTo-WindowClue -Domain 'ctso.local')
        @(Get-ChildItem -LiteralPath $script:Reports -Recurse -File | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match 'ctso' } | ForEach-Object { $_.Name }) | Should -Be @('window.json')
    }
}

Describe 'One list of what to do' -Tag 'Fast' {
    BeforeAll {
        function New-Volume { param([string]$Letter, [string]$Label, $Size, $Free, [string]$Crypt = 'on') [PSCustomObject]@{ letter = $Letter; label = $Label; size = $Size; free = $Free; encryption = $Crypt; kind = 3; system = ($Letter -eq 'C:') } }
        function New-Drive { param([string]$Model, [bool]$Outside, $Volume, [bool]$Own = $false, [string]$Health = 'good') [PSCustomObject]@{ model = $Model; size = $Volume.size; kind = ''; outside = $Outside; health = $Health; how = 'disk'; own = $Own; system = $Volume.system; volumes = [object[]]@($Volume) } }
        function New-Record { param([object[]]$Disks) [PSCustomObject]@{ schemaVersion = '1.1'; disks = [object[]]$Disks } }
        function New-Letters { param([int[]]$Defects, [string]$Else = 'o') -join (1..42 | ForEach-Object { if ($Defects -contains $_) { 'd' } else { $Else } }) }
        function New-Read { param([int]$DaysAgo, [int[]]$Defects, [string]$Else = 'o') [PSCustomObject]@{ At = $script:Now.AddDays(-$DaysAgo); Verdicts = (New-Letters $Defects $Else) } }
        # A PC with two disks and little room on the first, and a stick.
        $script:C = New-Drive 'NVMe HFS512' $false (New-Volume 'C:' 'Acer' 476 52.4)
        $script:D = New-Drive 'ST2000' $false (New-Volume 'D:' 'PISO' 1863 464 'off')
        $script:E = New-Drive 'USB DISK 3.0' $true (New-Volume 'E:' 'GIGASTONE' 117 80 'off')
    }

    It 'puts the defects, the disks and the stick in one order' {
        $a = @(Get-WindowAdvice -Scans @(New-Read 1 @(9, 10, 15)) -Now (New-Record @($C, $D, $E)) -Plugged @('E:') -Today $Now)
        $a.Kind | Should -Be @('stick', 'chain', 'tight')
        $a[0].Disk.model | Should -Be 'USB DISK 3.0'; $a[0].Rules | Should -Be @(15)
        $a[1].Rules | Should -Be @(10, 9)
        $a[2].Volume.letter | Should -Be 'C:'; $a[2].Room.letter | Should -Be 'D:'
    }

    It 'says a defect once, whatever the defects' {
        foreach ($set in @(@(8, 9, 10, 21), @(11, 12, 15, 29), @(9, 10, 11, 14, 15, 17, 21, 29, 31, 34, 36), @(20, 32, 42), @(1..42))) {
            $a = @(Get-WindowAdvice -Scans @(New-Read 1 $set) -Now (New-Record @($C, $E)) -Today $Now)
            @($a | ForEach-Object { $_.Rules } | Sort-Object) | Should -Be $set
            @($a.Rank) | Should -Be @($a.Rank | Sort-Object)
        }
    }

    It 'speaks of a stick and rule 15 together only when both are there now' {
        $say = { param($Defects, $Disks) @(Get-WindowAdvice -Scans @(New-Read 1 $Defects) -Now (New-Record $Disks) -Today $Now).Kind }
        & $say @(15) @($D) | Should -Be @('defect')
        & $say @() @($D, $E) | Should -Be @('open')
        & $say @(15) @($D, (New-Drive 'Ultra' $true (New-Volume 'F:' 'KIVIGI' 57 40 'on') $true)) | Should -Be @('defect') -Because 'the technician brought that one'
    }

    It 'puts a failing disk before everything, and never advises to move files to it' {
        $bad = New-Drive 'ST2000' $false (New-Volume 'D:' 'PISO' 1863 464) $false 'warning'
        $a = @(Get-WindowAdvice -Scans @(New-Read 1 @(8, 9)) -Now (New-Record @($C, $bad)) -Today $Now)
        $a.Kind | Should -Be @('fault', 'chain', 'tight')
        $a[2].Room | Should -BeNullOrEmpty
    }

    It 'says what the last scan has new and corrected, only for rules both scans read' {
        $d = Get-WindowDifference -Scans @((New-Read 9 @(17, 31)), (New-Read 1 @(10, 31)))
        $d.Lost | Should -Be @(10); $d.Fixed | Should -Be @(17)
        $d = Get-WindowDifference -Scans @((New-Read 9 @(17) 'u'), (New-Read 1 @(10)))
        $d.Lost.Count | Should -Be 0 -Because 'rule 10 was not read before'
        (Get-WindowDifference -Scans @((New-Read 9 @(17)), (New-Read 1 @(10) 'u'))).Fixed.Count | Should -Be 0 -Because 'rule 17 was not read again'
        $a = @(Get-WindowAdvice -Scans @((New-Read 9 @(8)), (New-Read 1 @(8, 36))) -Today $Now)
        $a[0].Rules | Should -Be @(36); $a[0].New | Should -BeTrue; $a[1].New | Should -BeFalse
    }

    It 'adds the pace of a disk to the line that already speaks of it' {
        $past = @(foreach ($p in @(@(42, 94.4), @(28, 80.4), @(14, 66.4))) { [PSCustomObject]@{ At = $Now.AddDays(-$p[0]); Record = (New-Record @((New-Drive 'NVMe HFS512' $false (New-Volume 'C:' 'Acer' 476 $p[1])))) } })
        $a = @(Get-WindowAdvice -Now (New-Record @($C)) -Records $past -Today $Now)
        $a.Kind | Should -Be @('tight'); $a[0].Pace.Days | Should -Be 52
        $big = New-Drive 'NVMe HFS512' $false (New-Volume 'C:' 'Acer' 476 120)
        $past = @(foreach ($p in @(@(42, 204), @(28, 176), @(14, 148))) { [PSCustomObject]@{ At = $Now.AddDays(-$p[0]); Record = (New-Record @((New-Drive 'NVMe HFS512' $false (New-Volume 'C:' 'Acer' 476 $p[1])))) } })
        @(Get-WindowAdvice -Now (New-Record @($big)) -Records $past -Today $Now).Kind | Should -Be @('pace')
    }

    It 'says nothing when there is nothing to say' {
        @(Get-WindowAdvice -Scans @(New-Read 1 @()) -Now (New-Record @($D)) -Today $Now).Count | Should -Be 0
        @(Get-WindowAdvice -Scans @() -Now $null -Today $Now).Count | Should -Be 0
    }

    It 'adds up defects as the fleet dashboard does, and has a sentence for each' {
        $code = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'SCRIPTS/Fleet/Kivigi-FleetInsight.psm1'))
        $list = [regex]::Match($code, '(?s)\$script:Chains = @\((.*?)\n\)').Groups[1].Value
        $fleet = @([regex]::Matches($list, '@\(([^)]*)\)') | ForEach-Object { ($_.Groups[1].Value -replace "[R' ]", '') -replace ',', '-' })
        $mine = @(Get-WindowChain | ForEach-Object { $_ -join '-' })
        $fleet.Count | Should -Be 7
        @($mine | Select-Object -First 7) | Should -Be $fleet
        $window = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'SCRIPTS/Core/Kivigi-Window.ps1'))
        foreach ($m in $mine) { $window | Should -Match "'$m' +\{ L 'window\.chain\." }
    }
}
