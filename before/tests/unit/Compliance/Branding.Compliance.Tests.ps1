#Requires -Version 5.1
<#
    Kivigi - Phase 7, 7.3-D3

    WHITE-LABEL KEEPS ITS ORIGIN

    Decided 2026-12-13: rebranding through CONFIG\brand.json is free for
    everyone. What a rebrand may not do is erase where the tool comes from:
    the Apache 2.0 licence requires NOTICE to travel with the work, and a
    report issued under another name has to say what it is built on.

    These tests copy the product to a temporary tree, give it another name and
    render the real report in both languages. The other name must be on the
    report AND the attribution line must name Kivigi. Under the product's
    own name the attribution line must not appear: it would only repeat it.

    Tagged Slow: it invokes the real renderer.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $script:Bundles  = @{}
    foreach ($lang in @('en', 'fr')) {
        $p = Join-Path $script:RepoRoot ("CONFIG\lang\{0}.json" -f $lang)
        $script:Bundles[$lang] = (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json).report.anssi.provenance.attribution
    }

    function New-ProductCopy {
        param([string]$ProductName)
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ("fo-brand-{0}" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        foreach ($d in @('SCRIPTS', 'CONFIG', 'ASSETS')) {
            Copy-Item -LiteralPath (Join-Path $script:RepoRoot $d) -Destination $root -Recurse -Force
        }
        foreach ($f in @('NOTICE', 'LICENSE')) {
            Copy-Item -LiteralPath (Join-Path $script:RepoRoot $f) -Destination $root -Force
        }
        if ($ProductName) {
            $brandPath = Join-Path $root 'CONFIG\brand.json'
            $brand = Get-Content -LiteralPath $brandPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $brand.productName = $ProductName
            [System.IO.File]::WriteAllText($brandPath, ($brand | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
        }
        return $root
    }

    function Invoke-Render {
        param([string]$Root, [string]$Language)
        $poc  = Join-Path $Root 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'
        $data = Join-Path $Root 'SCRIPTS\Compliance\report-data.sample.json'
        $out  = Join-Path $Root ("REPORTS-{0}" -f $Language)
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        & $poc -DataFile $data -OutputDir $out -Language $Language -NoPdf -NoOpen *>&1 | Out-Null
        $html = Get-ChildItem -LiteralPath $out -Filter 'KVG-*.html' -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -notlike '*-guide' } | Select-Object -First 1
        if (-not $html) { return '' }
        # The page sets curved apostrophes and no-break spaces; the bundle does not.
        return [System.IO.File]::ReadAllText($html.FullName).Replace([string][char]0x2019, "'").Replace([string][char]0x00A0, ' ')
    }

    # The renderer's own escaping (ConvertTo-HtmlSafe): quotes stay as they are.
    function ConvertTo-Html { param([string]$s) return ($s -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;').Replace([string][char]0x2019, "'").Replace([string][char]0x00A0, ' ') }

    $script:Rebranded = New-ProductCopy -ProductName 'Acme Diagnostics'
    $script:Own       = New-ProductCopy -ProductName ''
}

AfterAll {
    foreach ($r in @($script:Rebranded, $script:Own)) {
        if ($r -and (Test-Path -LiteralPath $r)) { Remove-Item -LiteralPath $r -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'The attribution line in the bundles (7.3-D3)' -Tag 'Fast' {
    It 'names Kivigi and the Apache licence in <_>' -ForEach @('en', 'fr') {
        $line = $script:Bundles[$_]
        $line | Should -Not -BeNullOrEmpty
        $line | Should -Match 'Kivigi'
        $line | Should -Match 'Apache'
        $line | Should -Match 'NOTICE'
    }

    It 'carries the name in clear, never as {product}, in <_>' -ForEach @('en', 'fr') {
        # {product} is replaced by the brand name: the line would then credit
        # the customer's brand with being built on itself.
        $script:Bundles[$_] | Should -Not -Match '\{product\}'
    }
}

Describe 'A rebranded report still says what it is built on (7.3-D3)' -Tag 'Slow' {
    It 'renders in <_> under the new name, with the attribution line' -ForEach @('en', 'fr') {
        $html = Invoke-Render -Root $script:Rebranded -Language $_
        $html | Should -Not -BeNullOrEmpty
        $html.Contains('Acme') | Should -BeTrue
        $html.Contains((ConvertTo-Html $script:Bundles[$_])) | Should -BeTrue
    }

    It 'keeps NOTICE in the rebranded tree, naming Kivigi' {
        $notice = Join-Path $script:Rebranded 'NOTICE'
        Test-Path -LiteralPath $notice | Should -BeTrue
        (Get-Content -LiteralPath $notice -Raw) | Should -Match 'Kivigi'
    }

    It 'leaves the attribution line out under the product''s own name, in <_>' -ForEach @('en', 'fr') {
        $html = Invoke-Render -Root $script:Own -Language $_
        $html | Should -Not -BeNullOrEmpty
        $html.Contains((ConvertTo-Html $script:Bundles[$_])) | Should -BeFalse
    }
}
