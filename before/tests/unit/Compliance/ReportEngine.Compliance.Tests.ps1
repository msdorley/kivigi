#Requires -Version 5.1
<#
    Kivigi - from engine results to the ANSSI report

      - rules that said "verified" or "gap" when the control was off, or when
        nothing had been read;
      - the PDF step, which took any file on disk for a finished PDF;
      - page breaks that left a heading alone at the foot of a page;
      - Invoke-ANSSIReport.ps1, the one-command report;
      - demo reports, which named the sample's files instead of their own.
#>

BeforeAll {
    $script:TestsRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:RepoRoot  = Split-Path $script:TestsRoot -Parent
    $script:Poc       = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'
    . (Join-Path $script:TestsRoot 'Get-EvaluatorSource.ps1')
    . ([scriptblock]::Create((Get-EvaluatorSource -ScriptPath (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'))))

    function New-Sec {
        param([object[]]$Rows)
        @{ Checks = @($Rows | ForEach-Object { @{ Category = $_[0]; Check = $_[1]; Value = $_[2]; Status = $_[3] } }) }
    }
    function Import-PocFunction {
        param([string[]]$Name)
        # The renderer, and the kit it shares with the fleet dashboard.
        $defs = @()
        foreach ($file in @($script:Poc, (Join-Path (Split-Path $script:Poc -Parent) 'Kivigi-ReportKit.ps1'))) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
            $defs += @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
        }
        return (@($defs | Where-Object { $Name -contains $_.Name } | ForEach-Object { $_.Extent.Text }) -join "`n")
    }
    . ([scriptblock]::Create((Import-PocFunction -Name 'Test-PdfComplete', 'Split-IntoPages', 'New-Block', 'Get-BrowserPath')))
}

Describe 'Rules read the state of the control' -Tag 'Fast' {
    It 'R12: automatic logon is a defect; its absence leaves other default passwords untested' {
        (Get-R12 -Sec (New-Sec @(, @('Identity', 'Auto-Logon', 'ENABLED (user: x)', 'Fail')))).FindingClass | Should -Be 'defect'
        (Get-R12 -Sec (New-Sec @(, @('Identity', 'Auto-Logon', 'Disabled', 'Pass')))).FindingClass | Should -Be 'gap'
    }
    It 'R9: a share open to everyone is a defect; shares not read are a blind spot' {
        (Get-R9 -Sec (New-Sec @(, @('Surface', 'Shared Folders', 'Shares=3; Everyone=1', 'Warning')))).FindingClass | Should -Be 'defect'
        (Get-R9 -Sec (New-Sec @(, @('Surface', 'Shared Folders', 'Cannot query', 'Undetermined')))).FindingClass | Should -Be 'blind'
    }
    It 'R21: names the obsolete protocols that are on' {
        $r = Get-R21 -Sec (New-Sec @(@('Surface', 'SMBv1 Protocol', 'ENABLED (vulnerable)', 'Fail'), @('Surface', 'Legacy Protocols', 'TLS10=Default; TLS11=Default; LLMNR=On; NetBIOS=Off; NTLMv1=Off', 'Warning')))
        $r.FindingClass | Should -Be 'defect'
        $r.Detail | Should -Match 'SMBv1'
        $r.Detail | Should -Match 'LLMNR'
        $r.Detail | Should -Not -Match 'NetBIOS'
    }
    It 'R29: UAC switched off is a defect' {
        (Get-R29 -Sec (New-Sec @(, @('PrivEsc', 'UAC Level', 'UAC disabled (EnableLUA=0)', 'Fail')))).FindingClass | Should -Be 'defect'
    }
    It 'R35: a Windows version without support is a defect that names its end date' {
        $r = Get-R35 -Sec (New-Sec @(, @('Patching', 'OS Lifecycle', 'Status=Unsupported; Product=Windows 10 22H2; EndDate=2025-10-14; DaysLeft=-435; Esu=None', 'Fail'))) -Pch $null
        $r.FindingClass | Should -Be 'defect'
        $r.Detail | Should -Match '14/10/2025|14 October 2025'
    }
}

Describe 'PDF step' -Tag 'Fast' {
    BeforeEach { $script:Pdf = Join-Path ([System.IO.Path]::GetTempPath()) ('kv-' + [guid]::NewGuid().ToString('N') + '.pdf') }
    AfterEach  { Remove-Item -LiteralPath $script:Pdf -Force -ErrorAction SilentlyContinue }
    It 'accepts a file only once its end marker is written' {
        Test-PdfComplete -Path $script:Pdf | Should -BeFalse
        [System.IO.File]::WriteAllText($script:Pdf, '%PDF-1.4' + ('x' * 3000))
        Test-PdfComplete -Path $script:Pdf | Should -BeFalse
        [System.IO.File]::AppendAllText($script:Pdf, "`n%%EOF`n")
        Test-PdfComplete -Path $script:Pdf | Should -BeTrue
    }
    It 'uses the browser named by KIVIGI_PDF_BROWSER when that file exists' {
        $old = $env:KIVIGI_PDF_BROWSER
        try {
            $env:KIVIGI_PDF_BROWSER = $script:Poc
            Get-BrowserPath -Name Portable | Should -Be $script:Poc
            $env:KIVIGI_PDF_BROWSER = "$($script:Pdf).missing"
            Get-BrowserPath -Name Portable | Should -BeNullOrEmpty
        } finally { $env:KIVIGI_PDF_BROWSER = $old }
    }
    It 'moves a heading to the next page with the block it introduces' {
        $pages = Split-IntoPages -Budget 100 -Items @((New-Block -Html 'a' -HeightMm 85), (New-Block -Html 'title' -HeightMm 8 -IsHead $true), (New-Block -Html 'table' -HeightMm 20))
        @($pages).Count | Should -Be 2
        @($pages)[1][0].Html | Should -Be 'title'
    }
    It 'marks every stand-alone section title in the report as a heading' {
        $bad = @(Get-Content -LiteralPath $script:Poc | Where-Object { $_ -match "New-Block -Html \('<h3[^+]*\+ \(ConvertTo-HtmlSafe \(TX '[^']+'\)\) \+ '</h3>'\)" -and $_ -notmatch '-IsHead' })
        $bad | Should -BeNullOrEmpty
    }
}

Describe 'One-command report and demo fleet' -Tag 'Slow' {
    BeforeAll {
        $script:Root = Join-Path ([System.IO.Path]::GetTempPath()) ('kv report ' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $null = New-Item -ItemType Directory -Path (Join-Path $script:Root 'LOGS') -Force
        foreach ($d in 'SCRIPTS', 'CONFIG') { Copy-Item -LiteralPath (Join-Path $script:RepoRoot $d) -Destination $script:Root -Recurse }
        $script:Unset = $false
        $script:Machine = $env:COMPUTERNAME
        if (-not $script:Machine) { $script:Machine = 'KV-TEST'; $env:COMPUTERNAME = 'KV-TEST'; $script:Unset = $true }
        $checks = @{
            SecurityScan = @(@{ Category = 'Identity'; Check = 'Auto-Logon'; Value = 'ENABLED (user: x)'; Status = 'Fail'; Detail = '' })
            PCHealth     = @(@{ Category = 'Storage'; Item = 'C:'; Detail = 'ok'; Status = 'Pass'; Recommendation = '' })
            NetRepair    = @(@{ Category = 'IP Config'; Check = 'Ethernet'; Value = '192.0.2.10'; Status = 'Pass'; Detail = '' })
        }
        foreach ($e in $checks.Keys) {
            $json = @{ Engine = $e; Hostname = $script:Machine; Checks = $checks[$e] } | ConvertTo-Json -Depth 5
            [System.IO.File]::WriteAllText((Join-Path $script:Root "LOGS/${e}_$($script:Machine)_20260101_100000.json"), $json)
        }
        $script:Out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Root 'SCRIPTS/Compliance/Invoke-ANSSIReport.ps1') -Client 'Client A' -Language en -NoPdf -NoOpen 2>&1 | Out-String
        $script:Code = $LASTEXITCODE
    }
    AfterAll {
        Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue
        if ($script:Unset) { Remove-Item Env:\COMPUTERNAME }
    }
    It 'builds the report from recent results without scanning again' {
        $script:Code | Should -Be 0 -Because $script:Out
        @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'LOGS') -Filter 'SecurityScan_*.json').Count | Should -Be 1
        $html = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'REPORTS') -Filter 'KVG-*.html' | Where-Object { $_.BaseName -notlike '*-guide' })
        $html.Count | Should -Be 1
        Get-Content -LiteralPath $html[0].FullName -Raw -Encoding UTF8 | Should -Match 'Client A'
    }
    It 'keeps each client in its own history' {
        Test-Path -LiteralPath (Join-Path $script:Root 'REPORTS/Fleet-Client-A') | Should -BeTrue
    }
    It 'gives each demo machine sources that carry its own name' {
        $demo = Join-Path $script:Root 'demo'
        $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RepoRoot 'TOOLS/New-DemoFleet.ps1') -Count 2 -OutputDir $demo 2>&1 | Out-String
        $files = @(Get-ChildItem -LiteralPath $demo -Recurse -Filter '*.json' | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8) -match '"Sources"' })
        $files.Count | Should -BeGreaterThan 0 -Because $o
        $digests = @()
        foreach ($f in $files) {
            $d = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($s in $d.Report.Sources) { "$($s.File)" | Should -Match ([regex]::Escape($d.Machine.Hostname)) }
            $digests += "$($d.Report.VerdictDigest)"
        }
        $digests | Should -Not -Contain ''
    }
}

# The parsing tests above never ask Windows anything. This one does: the three
# scans, the 42 rules and the PDF, on the machine that runs the suite.
Describe 'The whole chain on a real Windows' -Tag 'Slow' {
    BeforeDiscovery { $script:OffWindows = ($env:OS -ne 'Windows_NT') }
    BeforeAll {
        $script:Root = ''
        if ($env:OS -ne 'Windows_NT') { return }
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $script:Elevated = ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $script:Root = Join-Path ([System.IO.Path]::GetTempPath()) ('kv real ' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $null = New-Item -ItemType Directory -Path (Join-Path $script:Root 'LOGS') -Force
        foreach ($d in 'SCRIPTS', 'CONFIG', 'ASSETS') { Copy-Item -LiteralPath (Join-Path $script:RepoRoot $d) -Destination $script:Root -Recurse }
        $script:Out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Root 'SCRIPTS\Compliance\Invoke-ANSSIReport.ps1') -Client 'Test' -Language fr -Refresh -NoOpen 2>&1 | Out-String
        $script:Code = $LASTEXITCODE
        $script:Checks = @()
        $scan = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'LOGS') -Filter 'SecurityScan_*.json') | Select-Object -First 1
        if ($scan) { $script:Checks = @((Get-Content -LiteralPath $scan.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).Checks) }
        if ($env:CI) {
            Write-Host $script:Out
            foreach ($c in $script:Checks) { Write-Host ("    {0} | {1} | {2} | {3}" -f $c.Category, $c.Check, $c.Value, $c.Status)
                if ($c.Status -eq 'Undetermined') { Write-Host "        $($c.Detail)" }
            }
        }
    }
    AfterAll { if ($script:Root) { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue } }
    It 'scans, evaluates and writes the HTML report' -Skip:$script:OffWindows {
        $script:Code | Should -Be 0 -Because $script:Out
        @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'REPORTS') -Filter 'KVG-*.html' | Where-Object { $_.BaseName -notlike '*-guide' }).Count | Should -Be 1 -Because $script:Out
        # The scan of a real Windows finds something to correct: the guide comes with the report.
        @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'REPORTS') -Filter 'KVG-*-guide.html').Count | Should -Be 1 -Because $script:Out
    }
    It 'prints the PDF when Edge or Chrome is installed' -Skip:$script:OffWindows {
        if (-not (Get-BrowserPath -Name Edge) -and -not (Get-BrowserPath -Name Chrome)) { Set-ItResult -Skipped -Because 'no browser on this machine'; return }
        $pdf = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'REPORTS') -Filter 'KVG-*.pdf' | Where-Object { $_.BaseName -notlike '*-guide' })
        $pdf.Count | Should -Be 1 -Because $script:Out
        $pdf[0].Length | Should -BeGreaterThan 100000
    }
    It 'leaves no registry check out when Windows has no value for it' -Skip:$script:OffWindows {
        # None of these settings is set on a standard installation.
        foreach ($n in 'LSA Protection (PPL)', 'AlwaysInstallElevated', 'Legacy Protocols', 'Shared Folders', 'Removable Storage Policy', 'AutoRun', 'Device Management') {
            $c = @($script:Checks | Where-Object { "$($_.Check)" -eq $n })
            $c.Count | Should -Be 1 -Because "$n is part of every scan"
            "$($c[0].Status)" | Should -Not -Be 'Undetermined' -Because "$n answered: $($c[0].Detail)"
        }
        "$(@($script:Checks | Where-Object { $_.Check -eq 'Device Management' })[0].Value)" | Should -Not -Match 'Authority'
        if ($script:Elevated) { "$(@($script:Checks | Where-Object { $_.Check -eq 'Password Policy' })[0].Value)" | Should -Match 'Complexity=(On|Off)' }
    }
    It 'gets an answer from the probes that depended on the Windows language' -Skip:$script:OffWindows {
        if (-not $script:Elevated) { Set-ItResult -Skipped -Because 'needs administrator rights'; return }
        foreach ($n in 'Local Administrators', 'Guest Account', 'Logon Audit Policy') {
            $c = @($script:Checks | Where-Object { "$($_.Check)" -like "$n*" })
            $c.Count | Should -BeGreaterThan 0 -Because "$n is part of every scan"
            "$($c[0].Status)" | Should -Not -Be 'Undetermined' -Because "$n answered: $($c[0].Value)"
        }
    }
}
