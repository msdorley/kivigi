#Requires -Version 5.1
<#
    Kivigi - Phase 8.1b

    THE NIS2 / ISO 27001 SECTION OF THE REPORT

    Renders the real report and checks what a reader is promised:
      - the section is there, in both languages, with its disclaimer
      - all ten NIS2 points and the mapped ISO controls are listed
      - the controls the scan does not cover are named, not only counted
      - the contents page links to it
      - -Frameworks none gives back the ANSSI-only report of v0.8
      - broken framework data never breaks the ANSSI report: the section is
        left out and the run still writes the file

    Tagged Slow: it invokes the real renderer.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $script:Poc  = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'
    $script:Data = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\report-data.sample.json'

    $script:Bundles = @{}
    foreach ($lang in @('en', 'fr')) {
        $script:Bundles[$lang] = (Get-Content -LiteralPath (Join-Path $script:RepoRoot ("CONFIG\lang\{0}.json" -f $lang)) -Raw -Encoding UTF8 | ConvertFrom-Json).report.anssi.frameworksPage
    }
    function ConvertTo-Html { param([string]$s) return ($s -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;').Replace([string][char]0x2019, "'").Replace([string][char]0x00A0, ' ') }

    function Invoke-Render {
        param([string]$Language, [string[]]$Frameworks, [string]$Poc = $script:Poc)
        $out = Join-Path ([System.IO.Path]::GetTempPath()) ('fo-fw-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        $a = @{ DataFile = $script:Data; OutputDir = $out; Language = $Language; NoPdf = $true; NoOpen = $true }
        if ($Frameworks) { $a.Frameworks = $Frameworks }
        & $Poc @a *>&1 | Out-Null
        $html = Get-ChildItem -LiteralPath $out -Filter 'KVG-*.html' -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -notlike '*-guide' } | Select-Object -First 1
        $text = ''
        if ($html) { $text = [System.IO.File]::ReadAllText($html.FullName).Replace([string][char]0x2019, "'").Replace([string][char]0x00A0, ' ') }
        Remove-Item -LiteralPath $out -Recurse -Force -ErrorAction SilentlyContinue
        return $text
    }

    $script:Html = @{ en = (Invoke-Render -Language 'en'); fr = (Invoke-Render -Language 'fr') }
}

Describe 'The report reads the findings against NIS2 and ISO/IEC 27001 (8.1b)' -Tag 'Slow' {

    It 'has the section, with its disclaimer, in <_>' -ForEach @('en', 'fr') {
        $h = $script:Html[$_]
        $h | Should -Match 'id="frameworks"'
        $h.Contains((ConvertTo-Html $script:Bundles[$_].disclaimerLead)) | Should -BeTrue
        $h.Contains((ConvertTo-Html $script:Bundles[$_].disclaimerBody)) | Should -BeTrue
    }

    It 'lists the ten Article 21(2) points and the mapped Annex A controls in <_>' -ForEach @('en', 'fr') {
        $h = $script:Html[$_]
        $sec = $h.Substring($h.IndexOf('id="frameworks"'))
        $sec = $sec.Substring(0, $sec.IndexOf('id="provenance"'))
        ([regex]::Matches($sec, '<td class="n">[a-j]</td>')).Count | Should -Be 10
        ([regex]::Matches($sec, '<td class="n">A\.\d\.\d+</td>')).Count | Should -Be 40
    }

    It 'names the Annex A controls the scan does not cover in <_>' -ForEach @('en', 'fr') {
        $h = $script:Html[$_]
        $h.Contains((ConvertTo-Html $script:Bundles[$_].gapsTitle)) | Should -BeTrue
        $h | Should -Match 'A\.5\.1, A\.5\.3'
    }

    It 'says how many a scan can show at best, in the section and in the summary, in <_>' -ForEach @('en', 'fr') {
        # Worked out from the rules, never written as a fixed number.
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Kivigi-CrossReference.psm1') -Force -DisableNameChecking
        $best = Get-HighestVerdicts -Verdicts (Get-RuleVerdicts -ReportData (Get-Content -LiteralPath $script:Data -Raw -Encoding UTF8 | ConvertFrom-Json))
        $set = Import-FrameworkSet -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
        $h = $script:Html[$_]
        foreach ($fw in @('nis2', 'iso27001')) {
            $n = @((Get-FrameworkPosture -Verdicts $best -FrameworkId $fw -Set $set).Controls | Where-Object { $_.State -eq 'clear' }).Count
            $h.Contains((ConvertTo-Html $script:Bundles[$_].highest.Replace('{max}', "$n"))) | Should -BeTrue
        }
        # The report also shows R17 as verified once the firewall is on.
        $n = @($best.Values | Where-Object { $_ -eq 'ok' }).Count
        if ($best['R17'] -in @('gap', 'partial')) { $n++ }
        $sum = (Get-Content -LiteralPath (Join-Path $script:RepoRoot "CONFIG\lang\$_.json") -Raw -Encoding UTF8 | ConvertFrom-Json).report.anssi.summary.highest
        $h.Contains((ConvertTo-Html $sum.Replace('{max}', "$n"))) | Should -BeTrue
    }

    It 'appears in the contents in <_>' -ForEach @('en', 'fr') {
        $script:Html[$_] | Should -Match 'href="#frameworks"'
    }

    It 'leaves no unresolved token behind in <_>' -ForEach @('en', 'fr') {
        $script:Html[$_] | Should -Not -Match '\{(issue|partial|clear|notAssessed|mapped|total|count|label)\}'
    }
}

Describe 'The section can be turned off, and never breaks the report (8.1b)' -Tag 'Slow' {

    It '-Frameworks none gives the ANSSI-only report' {
        $h = Invoke-Render -Language 'fr' -Frameworks @('none')
        $h | Should -Not -BeNullOrEmpty
        $h | Should -Not -Match 'id="frameworks"'
        $h | Should -Not -Match 'href="#frameworks"'
        $h | Should -Match 'id="provenance"'
    }

    It '-Frameworks nis2 leaves ISO/IEC 27001 out' {
        $h = Invoke-Render -Language 'en' -Frameworks @('nis2')
        $h | Should -Match 'id="frameworks"'
        $h.Contains((ConvertTo-Html $script:Bundles['en'].isoTitle)) | Should -BeFalse
    }

    It 'a broken mapping file drops the section and still writes the report' {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ('fo-fwbad-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        try {
            foreach ($d in @('SCRIPTS', 'CONFIG', 'ASSETS')) {
                Copy-Item -LiteralPath (Join-Path $script:RepoRoot $d) -Destination $root -Recurse -Force
            }
            [System.IO.File]::WriteAllText((Join-Path $root 'CONFIG\frameworks\cross-references.json'), '{ not json')
            $h = Invoke-Render -Language 'en' -Poc (Join-Path $root 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1')
            $h | Should -Not -BeNullOrEmpty
            $h | Should -Not -Match 'id="frameworks"'
            $h | Should -Match 'id="attestation"'
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
