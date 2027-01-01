#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - Phase 8.2b
    Tests for the fleet drift dashboard: SCRIPTS\Fleet\Kivigi-FleetDashboard.psm1
    and SCRIPTS\Fleet\Invoke-FleetDrift.ps1.

    The claims the page makes about itself, each with a test:

      self-contained    one script, pinned by its fingerprint, and nothing
                        loaded from outside the file (6.3-R6, R11)
      anonymised        no hostname and no machine id in the HTML or the JSON
                        (6.3-R13, SC-6)
      small fleets      an empty fleet and a single machine render, with words
                        rather than errors (6.3-R10, SC-8, SC-9, SC-10)
      escaped           a hostile hostname is text, not markup
      bilingual         the French bundle gives a French page
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetDrift.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetDashboard.psm1') -Force -DisableNameChecking
    Set-FleetDashboardLookup -Lookup $null

    $script:T0 = [datetime]'2026-06-01T00:00:00'

    function New-Snap {
        param([hashtable]$Anssi)
        $sev = @{}
        foreach ($k in $Anssi.Keys) { $sev[$k] = switch ($Anssi[$k]) { 'defect' { 3 } 'gap' { 2 } 'partial' { 1 } default { 0 } } }
        return @{ anssi = $Anssi; nis2 = @{ 'Art21-2-a' = 'clear' }; iso27001 = @{ 'A.8.1' = 'clear' }; Severity = $sev }
    }

    function New-Machine {
        param([string]$Id, [string]$Label, [string]$Status = 'active', [object[]]$Snaps, [int[]]$Days)
        $scans = @()
        for ($i = 0; $i -lt $Snaps.Count; $i++) {
            $scans += [PSCustomObject]@{ ScanUtc = $script:T0.AddDays($Days[$i]); Snapshot = $Snaps[$i] }
        }
        return [PSCustomObject]@{ Id = $Id; Label = $Label; Status = $Status; Scans = $scans }
    }

    function New-Fleet {
        $ok  = New-Snap @{ R1 = 'ok'; R2 = 'ok'; R3 = 'partial' }
        $bad = New-Snap @{ R1 = 'defect'; R2 = 'ok'; R3 = 'partial' }
        $fix = New-Snap @{ R1 = 'ok'; R2 = 'ok'; R3 = 'ok' }
        return @(
            (New-Machine -Id ('a' * 64) -Label 'SECRET-HOST-ALPHA' -Snaps @($ok, $bad) -Days @(1, 20)),
            (New-Machine -Id ('b' * 64) -Label 'SECRET-HOST-BRAVO' -Snaps @($ok, $fix) -Days @(2, 21)),
            (New-Machine -Id ('c' * 64) -Label '<script>alert(1)</script>' -Snaps @($ok) -Days @(3)),
            (New-Machine -Id ('d' * 64) -Label 'SECRET-HOST-DELTA' -Status 'decommissioned' -Snaps @($ok) -Days @(4))
        )
    }

    function Get-Built {
        param([object[]]$Machines, [switch]$Anonymize, [string]$Client = '')
        $agg = New-FleetAggregation -Machines $Machines -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28)
        $b = New-FleetDriftModel -Aggregation $agg -Anonymize:$Anonymize -Client $Client -GeneratedAtUtc '2026-06-29T00:00:00Z' -ProductVersion 'v0.0.0'
        return @{
            Built = $b
            # Without the embedded font, whose base64 can spell anything.
            Html  = ((ConvertTo-FleetDriftHtml -Model $b.Model) -replace '(?s)@font-face\s*\{.*?\}', '')
            Json  = ($b.Model | ConvertTo-Json -Depth 12)
        }
    }
}

AfterAll {
    Remove-Module 'Kivigi-FleetDashboard' -Force -ErrorAction SilentlyContinue
    Remove-Module 'Kivigi-FleetDrift' -Force -ErrorAction SilentlyContinue
}

Describe 'The page is self-contained (6.3-R6, R11)' -Tag 'Fast' {

    BeforeAll { $script:Page = (Get-Built -Machines (New-Fleet)).Html }

    It 'runs its own script only, pinned by its fingerprint' {
        $blocks = [regex]::Matches($script:Page, '(?s)<script>(.*?)</script>')
        $blocks.Count | Should -Be 1
        ([regex]::Matches($script:Page, '(?i)<script')).Count | Should -Be 1
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $hash = [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($blocks[0].Groups[1].Value)))
        $script:Page | Should -Match ([regex]::Escape("script-src 'sha256-$hash'"))
        $script:Page | Should -Match "default-src 'none'"
        $script:Page | Should -Not -Match '(?i)\son(click|load|error|input)\s*='
    }

    It 'loads nothing from anywhere' {
        $markup = $script:Page -replace '(?s)<script>.*?</script>', ''
        $markup | Should -Not -Match '(?i)\b(src|href)\s*=\s*"(?!#|data:)'
        $script:Page | Should -Not -Match '(?i)@import'
        $markup | Should -Not -Match '(?i)url\((?!["'']?data:)'
        # The only URL allowed is the SVG namespace, which is a name, not a fetch.
        $urls = @([regex]::Matches($script:Page, 'https?://[^"''\s<>]+') | ForEach-Object { $_.Value } | Sort-Object -Unique)
        $urls | Should -Be @('http://www.w3.org/2000/svg')
    }

    It 'says that the message for the customer is left out of the PDF, and leaves it out' {
        $script:Page | Should -Match '(?s)<section id="send">.{0,700}left out of the PDF on purpose'
        $script:Page | Should -Match '#send\{display:none!important\}'
    }

    It 'draws its chart as inline SVG, with no gradient Acrobat could drop' {
        $script:Page | Should -Match '<svg[^>]*class="[^"]*\btrend\b'
        $script:Page | Should -Not -Match '(?i)gradient'
    }
}

Describe 'Anonymised export (6.3-R13, SC-6)' -Tag 'Fast' {

    BeforeAll {
        $script:Anon = Get-Built -Machines (New-Fleet) -Anonymize
        $script:Plain = Get-Built -Machines (New-Fleet)
    }

    It 'names no machine in the HTML or the JSON' {
        foreach ($text in @($script:Anon.Html, $script:Anon.Json)) {
            $text | Should -Not -Match 'SECRET-HOST'
            $text | Should -Not -Match 'alert\(1\)'
        }
    }

    It 'carries no machine id in the HTML or the JSON' {
        foreach ($c in @('a', 'b', 'c', 'd')) {
            $id12 = $c * 12
            $script:Anon.Html | Should -Not -Match $id12
            $script:Anon.Json | Should -Not -Match $id12
        }
    }

    It 'labels machines Machine-A, Machine-B, ... and hands back the mapping separately' {
        $labels = @($script:Anon.Built.Model.machines | ForEach-Object { $_.label } | Sort-Object)
        $labels | Should -Be @('Machine-A', 'Machine-B', 'Machine-C', 'Machine-D')
        @($script:Anon.Built.Mapping).Count | Should -Be 4
        @($script:Plain.Built.Mapping).Count | Should -Be 0
    }

    It 'does show hostnames and short ids when not anonymised' {
        $script:Plain.Html | Should -Match 'SECRET-HOST-ALPHA'
        $script:Plain.Html | Should -Match ('a' * 12)
    }

    It 'labels a fleet past 26 machines without repeating' {
        Get-AnonLabel -Index 0  | Should -Be 'Machine-A'
        Get-AnonLabel -Index 25 | Should -Be 'Machine-Z'
        Get-AnonLabel -Index 26 | Should -Be 'Machine-AA'
        Get-AnonLabel -Index 27 | Should -Be 'Machine-AB'
    }
}

Describe 'Hostile input is text, not markup' -Tag 'Fast' {

    It 'escapes a hostname that looks like markup' {
        $page = (Get-Built -Machines (New-Fleet)).Html
        $page | Should -Match '&lt;script&gt;alert\(1\)&lt;/script&gt;'
    }
}

Describe 'Small fleets render with words, not errors (6.3-R10)' -Tag 'Fast' {

    It 'an empty fleet says what to do (SC-9)' {
        $r = Get-Built -Machines @()
        $r.Html | Should -Match 'The fleet history is empty'
        # Nothing was read, so nothing may be claimed about it.
        $r.Html | Should -Not -Match 'id="(first|machines|rules|changes)"'
    }

    It 'a single machine with one scan is a baseline (SC-8, SC-10)' {
        $one = New-Machine -Id ('e' * 64) -Label 'ONLY' -Snaps @(New-Snap @{ R1 = 'ok'; R2 = 'partial' }) -Days @(10)
        $r = Get-Built -Machines @($one)
        $r.Built.Model.machines[0].state | Should -Be 'baseline'
        $r.Html | Should -Match 'First scan only'
    }
}

Describe 'What the page puts first' -Tag 'Fast' {

    BeforeAll { $script:F = Get-Built -Machines (New-Fleet) -Client 'Cabinet Exemple' }

    It 'ranks the rules in defect by the number of workstations' {
        $ok = New-Snap @{ R1 = 'ok'; R2 = 'ok' }
        $m = @(
            (New-Machine -Id ('1' * 64) -Label 'P1' -Snaps @($ok, (New-Snap @{ R1 = 'defect'; R2 = 'defect' })) -Days @(1, 20)),
            (New-Machine -Id ('2' * 64) -Label 'P2' -Snaps @($ok, (New-Snap @{ R1 = 'ok'; R2 = 'defect' })) -Days @(1, 20))
        )
        $p = @((Get-Built -Machines $m).Built.Model.priorities)
        @($p | ForEach-Object { $_.item }) | Should -Be @('R2', 'R1')
        $p[0].machinesWithDefect | Should -Be 2
    }
    It 'puts a way into the workstation before a more common but limited defect' {
        $ok = New-Snap @{ R12 = 'ok'; R36 = 'ok' }
        $m = @(
            (New-Machine -Id ('1' * 64) -Label 'P1' -Snaps @($ok, (New-Snap @{ R12 = 'defect'; R36 = 'defect' })) -Days @(1, 20)),
            (New-Machine -Id ('2' * 64) -Label 'P2' -Snaps @($ok, (New-Snap @{ R12 = 'ok'; R36 = 'defect' })) -Days @(1, 20))
        )
        $b = Get-Built -Machines $m
        $p = @($b.Built.Model.priorities)
        @($p | ForEach-Object { $_.item }) | Should -Be @('R12', 'R36')
        @($p | ForEach-Object { $_.risk }) | Should -Be @(3, 1)
        # Only the workstation with a way in is named to start with.
        @($b.Built.Model.exposed | ForEach-Object { $_.label }) | Should -Be @('P1')
        $b.Html | Should -Match 'Start with .*P1'
        $b.Html | Should -Match 'Order set by Kivigi'
    }
    It 'names the lowest scores first among the exposed workstations' {
        $m = @(
            (New-Machine -Id ('1' * 64) -Label 'MID' -Snaps @(New-Snap @{ R9 = 'defect'; R12 = 'ok'; R36 = 'ok' }) -Days @(20)),
            (New-Machine -Id ('2' * 64) -Label 'LOW' -Snaps @(New-Snap @{ R9 = 'defect'; R12 = 'gap'; R36 = 'gap' }) -Days @(20))
        )
        @((Get-Built -Machines $m).Built.Model.exposed | ForEach-Object { $_.label }) | Should -Be @('LOW', 'MID')
    }
    It 'says what to do for every rule the report can find in defect' {
        $src = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'))
        $can = @([regex]::Matches($src, '(?s)function Get-(R\d+)\b.*?(?=\nfunction |\z)') | Where-Object { $_.Value -match "'defect'" } | ForEach-Object { $_.Groups[1].Value })
        $can.Count | Should -BeGreaterThan 10
        foreach ($lang in 'en', 'fr') {
            $b = Get-Content -LiteralPath (Join-Path $script:RepoRoot "CONFIG\lang\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($r in $can) {
                if ($r -in @('R20', 'R35')) { continue }
                "$($b.report.anssi.measures.$r.defect.card.t)" | Should -Not -BeNullOrEmpty -Because "$r in $lang"
            }
            "$($b.fleetDrift.html.act.wifi)$($b.fleetDrift.html.act.windows)" | Should -Not -BeNullOrEmpty
        }
    }
    It 'explains a workstation that gets worse while its score holds' {
        $m = @(New-Machine -Id ('1' * 64) -Label 'P1' -Snaps @((New-Snap @{ R9 = 'ok'; R12 = 'defect' }), (New-Snap @{ R9 = 'defect'; R12 = 'ok' })) -Days @(1, 20))
        (Get-Built -Machines $m).Html | Should -Match 'score held'
    }
    It 'names the customer, and never on the anonymised version' {
        $script:F.Html | Should -Match 'Cabinet Exemple'
        $a = Get-Built -Machines (New-Fleet) -Client 'Cabinet Exemple' -Anonymize
        $a.Html | Should -Not -Match 'Cabinet Exemple'
        $a.Json | Should -Not -Match 'Cabinet Exemple'
    }
    It 'says it does not know when no workstation has a recent scan' {
        $bad = New-Snap @{ R1 = 'defect' }
        $agg = New-FleetAggregation -Machines @(New-Machine -Id ('1' * 64) -Label 'OLD' -Snaps @($bad) -Days @(1)) -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(80)
        ConvertTo-FleetDriftHtml -Model (New-FleetDriftModel -Aggregation $agg).Model | Should -Match 'No workstation has a recent scan'
    }
}

Describe 'The change of a score compares the same workstations' -Tag 'Fast' {

    It 'does not count as progress a weak workstation that stops being scanned' {
        $good = New-Snap @{ R1 = 'ok'; R2 = 'ok' }
        $weak = New-Snap @{ R1 = 'defect'; R2 = 'defect' }
        $m = @(
            (New-Machine -Id ('1' * 64) -Label 'GOOD' -Snaps @($good, $good) -Days @(1, 75)),
            (New-Machine -Id ('2' * 64) -Label 'WEAK' -Snaps @($weak) -Days @(1))
        )
        $agg = New-FleetAggregation -Machines $m -WindowStart $script:T0.AddDays(2) -WindowEnd $script:T0.AddDays(80)
        $a = (New-FleetDriftModel -Aggregation $agg).Model.posture.anssi
        $a.sameMachines | Should -Be 1
        $a.delta | Should -Be 0
    }
}

Describe 'Overall level' -Tag 'Fast' {

    It 'is critical when 20% or more of the machines worsened on a severity-3 measure' {
        $agg = New-FleetAggregation -Machines (New-Fleet) -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28)
        # 1 of 3 machines in scope broke R1 into a defect.
        Get-FleetSeverityLevel -Aggregation $agg | Should -Be 'critical'
    }

    It 'is informational when nothing worsened' {
        $ok = New-Snap @{ R1 = 'ok' }
        $m = @(New-Machine -Id ('f' * 64) -Label 'F' -Snaps @($ok, $ok) -Days @(1, 20))
        $agg = New-FleetAggregation -Machines $m -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28)
        Get-FleetSeverityLevel -Aggregation $agg | Should -Be 'informational'
    }
}

Describe 'The page follows the bundle' -Tag 'Fast' {

    BeforeAll {
        $p = Join-Path $script:RepoRoot 'CONFIG\lang\fr.json'
        $fr = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:FrFlat = @{}
        $stack = New-Object System.Collections.Stack
        $stack.Push(@('', $fr))
        while ($stack.Count -gt 0) {
            $pair = $stack.Pop()
            foreach ($prop in $pair[1].PSObject.Properties) {
                $name = if ($pair[0]) { $pair[0] + '.' + $prop.Name } else { $prop.Name }
                if ($prop.Value -is [PSCustomObject]) { $stack.Push(@($name, $prop.Value)) } else { $script:FrFlat[$name] = [string]$prop.Value }
            }
        }
        $flat = $script:FrFlat
        Set-FleetDashboardLookup -Lookup { param($k, $d) if ($flat.ContainsKey($k)) { $flat[$k] } else { $d } }.GetNewClosure()
        $agg = New-FleetAggregation -Machines (New-Fleet) -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28)
        $script:FrPage = ConvertTo-FleetDriftHtml -Model (New-FleetDriftModel -Aggregation $agg).Model -Language 'fr'
    }

    AfterAll { Set-FleetDashboardLookup -Lookup $null }

    It 'keeps every text whole: no key missing, no bare {name}' {
        $null = Get-Built -Machines (New-Fleet)
        @(Get-FleetTextFault) | Should -BeNullOrEmpty
    }

    It 'reports a text that is missing, or that no longer holds its values' {
        $flat = $script:FrFlat
        try {
            Set-FleetDashboardLookup -Lookup { param($k, $d) if ($k -eq 'fleetDrift.html.points') { '{n} pts' } elseif ($k -eq 'fleetDrift.html.print') { $d } else { $flat[$k] } }.GetNewClosure()
            $null = Get-Built -Machines (New-Fleet)
            @(Get-FleetTextFault) | Should -Be @('fleetDrift.html.points', 'fleetDrift.html.print')
        } finally {
            Set-FleetDashboardLookup -Lookup { param($k, $d) if ($flat.ContainsKey($k)) { $flat[$k] } else { $d } }.GetNewClosure()
        }
    }

    It 'gives a French page from the French bundle' {
        $script:FrPage | Should -Match 'lang="fr"'
        $script:FrPage | Should -Match ([regex]::Escape([System.Net.WebUtility]::HtmlEncode($script:FrFlat['fleetDrift.html.title'])))
        $script:FrPage | Should -Not -Match 'Fleet dashboard'
    }
}

Describe 'Invoke-FleetDrift end to end (6.3-SC-1)' -Tag 'Slow' {

    BeforeAll {
        # The tool runs in process and sets the console language; put the
        # caller's locale back afterwards so later evaluator tests (which
        # expect the default French wording) are not affected.
        $script:HadLocale  = [bool](Get-Module -Name 'Kivigi-Locale')
        $script:PrevLocale = if ($script:HadLocale) { "$(Get-CurrentLocale)" } else { '' }
        $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('fofleetdash-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $gen = Join-Path $script:Work 'gen'
        New-Item -ItemType Directory -Path $gen -Force | Out-Null
        & (Join-Path $script:RepoRoot 'TOOLS\New-DemoFleet.ps1') -Count 10 -History 4 -OutputDir $gen *>&1 | Out-Null
        $script:Tool  = Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Invoke-FleetDrift.ps1'
        $script:Store = Join-Path $script:Work 'store'
        $script:Out   = Join-Path $script:Work 'out'
        $script:Res = & $script:Tool -Store $script:Store -Import $gen -AsOf ([datetime]'2026-07-20') -OutputDir $script:Out -Language en -NoPdf -PassThru 6>$null
    }

    AfterAll {
        if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
        if ($script:HadLocale) {
            $null = Initialize-Locale -Language $script:PrevLocale -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        } else {
            Remove-Module -Name 'Kivigi-Locale' -Force -ErrorAction SilentlyContinue
        }
    }

    It 'imports the fleet and writes the page and its model' {
        Test-Path -LiteralPath (Join-Path $script:Out 'fleet-drift.html') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Out 'fleet-drift.json') | Should -BeTrue
        $script:Res.Model.fleet.machines | Should -Be 10
    }

    It 'ends on the day asked for, whole, whatever the time zone of the PC' {
        $h = (Get-Content -LiteralPath (Join-Path $script:Out 'fleet-drift.html') -Raw -Encoding UTF8) -replace '&#160;', ' '
        $h | Should -Match 'as of 20 July 2026'
        $end = [datetime]::Parse("$($script:Res.Model.window.end)", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal)
        $end.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss') | Should -Be '2026-07-20 23:59:59'
    }

    It 'writes the anonymisation map only when anonymising' {
        Test-Path -LiteralPath (Join-Path $script:Out 'anonymization-map.json') | Should -BeFalse
        $anonOut = Join-Path $script:Work 'anon'
        $r = & $script:Tool -Store $script:Store -AsOf ([datetime]'2026-07-20') -OutputDir $anonOut -Anonymize -Language en -NoPdf -PassThru 6>$null
        Test-Path -LiteralPath $r.MapPath | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $anonOut 'fleet-drift.html') -Raw) | Should -Not -Match 'DEMO-'
        (Get-Content -LiteralPath (Join-Path $anonOut 'fleet-drift.json') -Raw) | Should -Not -Match 'DEMO-'
    }

    It 'follows the history: a scan filed while it runs is drawn, and the stop is said' {
        $live = Join-Path $script:Work 'livestore'
        Copy-Item -LiteralPath $script:Store -Destination $live -Recurse
        # Filed by another window, as the ANSSI report does.
        $src = Get-ChildItem -LiteralPath (Join-Path $live 'machines') -Recurse -File -Filter '*.json' | Select-Object -First 1
        $scan = Get-Content -LiteralPath $src.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        $scan.Report.GeneratedAt = '2026-07-19T10:12:00+02:00'
        $new = Join-Path $script:Work 'new.json'
        [System.IO.File]::WriteAllText($new, ($scan | ConvertTo-Json -Depth 20))
        $job = Start-Job -ScriptBlock { param($mod, $root, $file, $state)
            for ($i = 0; $i -lt 240 -and -not (Test-Path -LiteralPath $state); $i++) { Start-Sleep -Milliseconds 250 }
            [System.IO.File]::ReadAllText($state)
            Start-Sleep -Seconds 2
            Import-Module $mod -DisableNameChecking; $null = Add-FleetScan -Root $root -Path $file
        } -ArgumentList (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetStore.psm1'), $live, $new, (Join-Path $live 'dashboards\live\fleet-live.html').Replace('\', [System.IO.Path]::DirectorySeparatorChar)
        try {
            $r = & $script:Tool -Store $live -AsOf ([datetime]'2026-07-20') -Live -LiveSeconds 25 -Language en -PassThru 6>$null
            $first = "$(Receive-Job -Job $job -Wait)"
        } finally { Remove-Job -Job $job -Force }
        $last = [System.IO.File]::ReadAllText($r.StatePath)
        $a = [regex]::Match($first, 'data-v="(\d+)\|[^|]+\|1"').Groups[1].Value
        $b = [regex]::Match($last, 'data-v="(\d+)\|[^|]+\|0"').Groups[1].Value
        [int]$b | Should -BeGreaterThan ([int]$a)
        $page = [System.IO.File]::ReadAllText($r.HtmlPath)
        $page | Should -Match "id=`"live`" data-rev=`"$b`""
        $page | Should -Match '2026-07-19T'
        $page | Should -Match "frame-src 'self' file:"
        # The small file names nobody.
        $last | Should -Not -Match 'DEMO-'
    }

    It 'has no live part, and allows no frame, outside the live view' {
        $page = [System.IO.File]::ReadAllText((Join-Path $script:Out 'fleet-drift.html'))
        $page | Should -Not -Match 'id="live"'
        $page | Should -Not -Match 'frame-src'
    }

    It 'an operator summary is shown on the page and kept (6.3-R9)' {
        $txt = Join-Path $script:Work 'summary.txt'
        [System.IO.File]::WriteAllText($txt, 'Operator wrote this summary for the board.')
        $o = Join-Path $script:Work 'withsummary'
        $r = & $script:Tool -Store $script:Store -AsOf ([datetime]'2026-07-20') -OutputDir $o -SummaryFile $txt -Language en -NoPdf -PassThru 6>$null
        (Get-Content -LiteralPath (Join-Path $o 'fleet-drift.html') -Raw) | Should -Match 'Operator wrote this summary for the board\.'
        Test-Path -LiteralPath (Join-Path $o 'ai-summary-final.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $o 'ai-summary-original.txt') | Should -BeFalse
        $r.Model.narration.operatorText | Should -BeTrue
        $r.Model.narration.requested | Should -BeFalse
    }

    It 'a window opened before an update gets the new texts, in its own language' {
        # What an older version left loaded: no reload, and its own wording.
        $old = Join-Path $script:Work 'Kivigi-Locale.psm1'
        [System.IO.File]::WriteAllText($old, @'
function Get-CurrentLocale { 'fr' }
function Get-LocaleString { param($Key, $Default)
    if ($Key -eq 'fleetDrift.html.points') { return '{n} pts' }
    if ($Key -eq 'fleetDrift.html.window') { return '{start} ({days} jours)' }
    return $Default }
'@)
        Get-Module -Name 'Kivigi-Locale' | Remove-Module -Force
        Import-Module $old -Force -DisableNameChecking -Global
        $o = Join-Path $script:Work 'oldwindow'
        $said = & $script:Tool -Store $script:Store -AsOf ([datetime]'2026-07-20') -OutputDir $o -NoPdf 6>&1 | Out-String
        $page = [System.Net.WebUtility]::HtmlDecode([System.IO.File]::ReadAllText((Join-Path $o 'fleet-drift.html')))
        $page | Should -Match 'lang="fr"'
        $page | Should -Match 'postes sur 10 reculent'
        $page | Should -Match '\+\d+ pts'
        $page | Should -Not -MatchExactly 'Workstation|Priorities|Getting worse'
        $page | Should -Not -Match '\{(days|generated|silent|start|end|s)\}'
        $said | Should -Not -Match 'Dashboard written'
    }

    It 'texts older than the program give a page in English only, and say so' {
        $root = Join-Path $script:Work 'stick'
        foreach ($d in @('SCRIPTS', 'CONFIG', 'ASSETS')) { Copy-Item -LiteralPath (Join-Path $script:RepoRoot $d) -Destination (Join-Path $root $d) -Recurse -Force }
        $tool = Join-Path $root 'SCRIPTS\Fleet\Invoke-FleetDrift.ps1'
        $fr = Join-Path $root 'CONFIG\lang\fr.json'
        $en = Join-Path $root 'CONFIG\lang\en.json'
        $cut = { param($p) $t = [System.IO.File]::ReadAllText($p); [System.IO.File]::WriteAllText($p, [regex]::Replace($t, '(?m)^\s*"worseOn": .*\r?\n', ''), (New-Object System.Text.UTF8Encoding($true))) }
        try {
            # First the French file alone is old, then both are.
            foreach ($p in @($fr, $en)) {
                & $cut $p
                $o = Join-Path $script:Work ('old-' + [System.IO.Path]::GetFileNameWithoutExtension($p))
                $said = & $tool -Store $script:Store -AsOf ([datetime]'2026-07-20') -OutputDir $o -Language fr -NoPdf 6>&1 | Out-String
                $page = [System.Net.WebUtility]::HtmlDecode([System.IO.File]::ReadAllText((Join-Path $o 'fleet-drift.html')))
                $said | Should -Match 'the dashboard is in English'
                $page | Should -Match 'lang="en"'
                $page | Should -Match 'Worse on \d+ workstation'
                $page | Should -Not -Match 'poste|relev'
            }
        } finally {
            Get-Module -Name 'Kivigi-Locale' | Remove-Module -Force
            Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Core\Kivigi-Locale.psm1') -Force -DisableNameChecking -Global
        }
    }

    It 'a decommissioned machine leaves the scores and keeps its row' {
        & $script:Tool -Store $script:Store -Machine 'DEMO-REGRESSED-003' -SetStatus decommissioned 6>$null | Out-Null
        $r = & $script:Tool -Store $script:Store -AsOf ([datetime]'2026-07-20') -OutputDir (Join-Path $script:Work 'after') -Language en -NoPdf -PassThru 6>$null
        $r.Model.fleet.states.decommissioned | Should -Be 1
        $r.Model.fleet.inScope | Should -Be 9
        $r.Model.fleet.states.regressing | Should -Be 2
    }
}
