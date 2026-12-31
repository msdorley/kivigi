#Requires -Version 5.1
<#
    Kivigi - v0.9.1

    ONE REPORT, ONE MACHINE

    A stick keeps the logs of every machine it has visited. The collector used
    to take the newest log of each probe whatever machine wrote it, so a report
    could describe one machine with another one's security scan. These tests
    put two machines' logs in one LOGS folder and check that:
      - only the named machine's files are read (file name AND Hostname field)
      - a probe with no log for that machine is MISSING, said on the console,
        recorded in report-data.json and printed in the report, never filled
        in from the other machine
      - a file renamed to look like this machine's is still refused

    Tagged Slow: it runs the real collector and the real renderer.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $script:Build = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'
    $script:Poc   = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'

    function New-EngineLog {
        param([string]$Dir, [string]$Engine, [string]$FileHost, [string]$JsonHost, [string]$Stamp, [datetime]$When)
        $p = Join-Path $Dir ("{0}_{1}_{2}.json" -f $Engine, $FileHost, $Stamp)
        $o = [ordered]@{ Hostname = $JsonHost; Timestamp = $When.ToString('yyyy-MM-dd HH:mm:ss'); Checks = @() }
        [System.IO.File]::WriteAllText($p, ($o | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
        (Get-Item -LiteralPath $p).LastWriteTime = $When
    }

    function Invoke-Build {
        param([string]$Logs, [string]$Computer)
        $out = Join-Path $Logs ('..\out-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '\report-data.json')
        # Out of process: the collector initialises the shared locale module,
        # and running it here would leave that state behind for later tests.
        $con = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:Build `
            -LogsDir $Logs -ComputerName $Computer -OutputFile $out -Technician 'Test' 2>&1 | Out-String
        $data = Get-Content -LiteralPath $out -Raw -Encoding UTF8 | ConvertFrom-Json
        return [PSCustomObject]@{ Console = $con; Data = $data; Path = $out }
    }

    # Two machines on one stick. PC-B ran everything more recently than PC-A.
    $script:Logs = Join-Path $TestDrive 'LOGS'
    New-Item -ItemType Directory -Path $script:Logs -Force | Out-Null
    $old = (Get-Date).AddDays(-3); $new = (Get-Date).AddHours(-1)
    New-EngineLog $script:Logs 'SecurityScan' 'PC-A' 'PC-A' '20261210_090000' $old
    New-EngineLog $script:Logs 'NetRepair'    'PC-A' 'PC-A' '20261210_091000' $old
    New-EngineLog $script:Logs 'SecurityScan' 'PC-B' 'PC-B' '20261213_090000' $new
    New-EngineLog $script:Logs 'PCHealth'     'PC-B' 'PC-B' '20261213_091000' $new
    New-EngineLog $script:Logs 'NetRepair'    'PC-B' 'PC-B' '20261213_092000' $new
    # PC-B's PCHealth, renamed to look like PC-A's: the Hostname inside betrays it.
    New-EngineLog $script:Logs 'PCHealth'     'PC-A' 'PC-B' '20261213_093000' $new

    $script:A = Invoke-Build -Logs $script:Logs -Computer 'PC-A'
}

Describe 'The collector reads only the audited machine''s logs (v0.9.1)' -Tag 'Slow' {

    It 'uses PC-A''s files even when PC-B''s are newer' {
        $files = @($script:A.Data.Report.Sources | ForEach-Object { $_.File })
        $files | Should -Contain 'SecurityScan_PC-A_20261210_090000.json'
        $files | Should -Contain 'NetRepair_PC-A_20261210_091000.json'
        ($files -join ' ') | Should -Not -Match 'PC-B'
    }

    It 'names the machine it was asked for' {
        $script:A.Data.Machine.Hostname | Should -Be 'PC-A'
    }

    It 'refuses a file named for PC-A whose Hostname says PC-B' {
        @($script:A.Data.Report.Sources | Where-Object { $_.Engine -eq 'PCHealth' }) | Should -BeNullOrEmpty
    }

    It 'records the missing probe in report-data.json' {
        @($script:A.Data.Report.MissingSources) | Should -Be @('PCHealth')
    }

    It 'says on the console that the probe is missing and why' {
        $script:A.Console | Should -Match 'PCHealth\s*: MISSING \(no log from PC-A; 2 from other machines ignored\)'
    }

    It 'leaves MissingSources empty when every probe ran on the machine' {
        $b = Invoke-Build -Logs $script:Logs -Computer 'PC-B'
        @($b.Data.Report.MissingSources).Count | Should -Be 0
        @($b.Data.Report.Sources).Count | Should -Be 3
    }

    It 'prints the missing probe in the report, in <_>' -ForEach @('en', 'fr') {
        $lang = $_
        $out = Join-Path $TestDrive ('render-' + $lang)
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        & $script:Poc -DataFile $script:A.Path -OutputDir $out -Language $lang -NoPdf -NoOpen *>&1 | Out-Null
        $html = Get-ChildItem -LiteralPath $out -Filter 'KVG-*.html' | Where-Object { $_.BaseName -notlike '*-guide' } | Select-Object -First 1
        $html | Should -Not -BeNullOrEmpty
        $text = [System.IO.File]::ReadAllText($html.FullName).Replace([string][char]0x2019, "'").Replace([string][char]0x00A0, ' ')
        $b = (Get-Content -LiteralPath (Join-Path $script:RepoRoot ("CONFIG\lang\{0}.json" -f $lang)) -Raw -Encoding UTF8 | ConvertFrom-Json).report.anssi.provenance.missingSources.Replace([string][char]0x2019, "'").Replace([string][char]0x00A0, ' ')
        $expected = ($b -replace '\{engines\}', 'PCHealth') -replace '&', '&amp;' -replace "'", '&#39;'
        ($text.Contains($expected) -or $text.Contains(($b -replace '\{engines\}', 'PCHealth'))) | Should -BeTrue
    }
}
