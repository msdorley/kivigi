#Requires -Version 5.1
<#
    Kivigi - continuous validation

    Audit: what the v0.7.0 stick run found in the engine reports and the
    NetRepair fix menu stays fixed.

    - A fix ran after an answer that looked empty: keys typed while the
      previous fix was running were read as the next choice. The menu now
      empties the console buffer before every prompt, and a fix runs only on
      an explicit yes (Y, YES, O, OUI).
    - The reports showed three different versions (v1.0, v2.0, and the
      product's). The product version has one source, CONFIG\version.json
      (Phase 7, 7.0-D2), and the reports read it.
    - The reports were English whatever the operator's language: the page
      now declares and uses the console language. v0.10.1 extends this to
      the ten other engine reports, and to engine reports run from the
      master (KIVIGI_REPORT_LANGUAGE).
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    function Get-Src([string]$Rel) { Get-Content -LiteralPath (Join-Path $script:RepoRoot $Rel) -Raw }
}

Describe 'NetRepair runs a fix only on what is typed at the prompt' -Tag 'Slow' {

    BeforeAll { $script:Nr = Get-Src 'SCRIPTS\Network\Invoke-NetRepair.ps1' }

    It 'empties the console input buffer before reading an answer' {
        $script:Nr | Should -Match ([regex]::Escape('$Host.UI.RawUI.FlushInputBuffer()'))
    }

    It 'reads the choice and the confirmation through that helper, not Read-Host directly' {
        $script:Nr | Should -Match ([regex]::Escape("`$choice = Read-MenuAnswer"))
        $script:Nr | Should -Match ([regex]::Escape("`$cf=Read-MenuAnswer"))
    }

    It 'treats an empty answer as leaving the menu' {
        $script:Nr | Should -Match ([regex]::Escape("`$ct -eq ''"))
    }

    It 'runs a fix only on an explicit yes' {
        $script:Nr | Should -Match ([regex]::Escape("@('Y','YES','O','OUI') -contains `$cf.ToUpper()"))
        $script:Nr | Should -Not -Match ([regex]::Escape("-match '^[YyOo]'"))
    }
}

Describe 'Engine reports show the product version from version.json (7.0-D2)' -Tag 'Slow' -ForEach @(
    @{ Rel = 'SCRIPTS\Diagnostics\Invoke-PCHealth.ps1' }
    @{ Rel = 'SCRIPTS\Network\Invoke-NetRepair.ps1' }
) {
    BeforeAll {
        $script:Src  = Get-Src $Rel
        $script:Html = [regex]::Match($script:Src, '(?s)<!DOCTYPE html>.*?</html>').Value
    }

    It '<Rel> has an HTML report' {
        $script:Html | Should -Not -BeNullOrEmpty
    }

    It '<Rel> reads CONFIG\version.json' {
        $script:Src | Should -Match 'version\.json'
    }

    It '<Rel> prints no version literal in its report' {
        $script:Html | Should -Not -Match '\bv\d+\.\d+'
    }

    It '<Rel> declares the report language instead of lang="en"' {
        $script:Html | Should -Not -Match 'lang="en"'
    }
}

Describe 'Every report prints the product version, not a number of its own (7.0-D2)' -Tag 'Slow' -ForEach @(
    @{ Rel = 'SCRIPTS\Security\Invoke-SecurityScan.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-Kivigi.ps1' }
    @{ Rel = 'SCRIPTS\Deployment\Invoke-AzureADJoin.ps1' }
    @{ Rel = 'SCRIPTS\Deployment\Invoke-SoftwareDeploy.ps1' }
    @{ Rel = 'SCRIPTS\Diagnostics\Invoke-DiskAnalysis.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-AutoFix.ps1' }
    @{ Rel = 'SCRIPTS\Reporting\New-IncidentReport.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-Dashboard.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-Playbook.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-FleetReport.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-ComplianceDiff.ps1' }
) {
    # v0.10.0 still printed v1.0, v2.0, v2.1, v3.0, v3.2 and v4.0 across these
    # reports while the product was 0.10.0: a reader could not tell which
    # build had produced the page.
    BeforeAll {
        $script:Src  = Get-Src $Rel
        $script:Html = [regex]::Match($script:Src, '(?s)<!DOCTYPE html>.*?</html>').Value
    }
    It '<Rel> reads CONFIG\version.json' {
        $script:Src | Should -Match 'version\.json'
    }
    It '<Rel> prints no version literal in its report' {
        $script:Html | Should -Not -BeNullOrEmpty
        $script:Html | Should -Not -Match '\bv\d+\.\d+'
    }
    It '<Rel> assigns no version literal to a displayed version' {
        $script:Src | Should -Not -Match "(?m)^\`$VERSION\s*=\s*'\d"
    }
}

Describe 'The master report claims no AI it does not use' -Tag 'Slow' {
    # Invoke-Kivigi calls no AI provider: its insights are fixed rules on
    # each engine's score. v0.10.0 titled the page "AI-powered" anyway.
    BeforeAll { $script:Src = Get-Src 'SCRIPTS\Core\Invoke-Kivigi.ps1' }
    It 'does not call the AI client' {
        $script:Src | Should -Not -Match 'Kivigi-AIClient|Invoke-AI'
    }
    It 'does not call itself AI-powered or show AI insights' {
        $script:Src | Should -Not -Match 'AI-POWERED|AI Insights'
    }
}

Describe 'Every engine report follows the console language (v0.10.1)' -Tag 'Slow' -ForEach @(
    @{ Rel = 'SCRIPTS\Security\Invoke-SecurityScan.ps1';        Ns = 'securityScan' }
    @{ Rel = 'SCRIPTS\Core\Invoke-Kivigi.ps1';                Ns = 'kivigi' }
    @{ Rel = 'SCRIPTS\Deployment\Invoke-AzureADJoin.ps1';       Ns = 'azureADJoin' }
    @{ Rel = 'SCRIPTS\Diagnostics\Invoke-DiskAnalysis.ps1';     Ns = 'diskAnalysis' }
    @{ Rel = 'SCRIPTS\Core\Invoke-AutoFix.ps1';                 Ns = 'autoFix' }
    @{ Rel = 'SCRIPTS\Reporting\New-IncidentReport.ps1';        Ns = 'incidentReport' }
    @{ Rel = 'SCRIPTS\Deployment\Invoke-SoftwareDeploy.ps1';    Ns = 'softwareDeploy' }
    @{ Rel = 'SCRIPTS\Core\Invoke-Playbook.ps1';                Ns = 'playbook' }
    @{ Rel = 'SCRIPTS\Core\Invoke-ComplianceDiff.ps1';          Ns = 'complianceDiff' }
    @{ Rel = 'SCRIPTS\Core\Invoke-FleetReport.ps1';             Ns = 'fleetReport' }
) {
    # v0.10.0 wrote these ten reports in English whatever the operator's
    # language. Their text now comes from the bundles under <ns>.html.*;
    # check names, values and JSON data stay English.
    BeforeAll {
        $script:Src  = Get-Src $Rel
        $script:Html = [regex]::Match($script:Src, '(?s)<!DOCTYPE html>.*?</html>').Value
        $script:Bundles = @{}
        foreach ($lang in @('en', 'fr')) {
            $script:Bundles[$lang] = Get-Content -LiteralPath (Join-Path $script:RepoRoot "CONFIG\lang\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json
        }
        function Resolve-BundleKey($Bundle, [string]$Key) {
            $node = $Bundle
            foreach ($part in $Key.Split('.')) {
                if ($null -eq $node -or -not ($node.PSObject.Properties.Name -contains $part)) { return $null }
                $node = $node.$part
            }
            return $node
        }
    }
    It '<Rel> declares the report language' {
        $script:Html | Should -Match 'lang="\$reportLang"'
        $script:Html | Should -Not -Match 'lang="en"'
    }
    It '<Rel> takes its report text from <Ns>.html.*' {
        $script:Src | Should -Match ("L '" + $Ns + '\.html\.')
    }
    It '<Rel> has every <Ns>.html key it names in both bundles' {
        $keys = @([regex]::Matches($script:Src, "L '(" + $Ns + "\.html\.[A-Za-z0-9_.]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $keys.Count | Should -BeGreaterThan 0
        $missing = @(foreach ($k in $keys) { foreach ($lang in @('en', 'fr')) {
            if (-not ((Resolve-BundleKey $script:Bundles[$lang] $k) -is [string])) { "$lang $k" } } })
        $missing | Should -BeNullOrEmpty
    }
}

Describe 'The incident report reads engine numbers that do not depend on language (v0.10.1)' -Tag 'Slow' {
    # It scraped 'Pass', 'Warn', 'Fail' and 'Grade:' out of the engine pages,
    # so French pages gave it 0 checks. The engines now embed their numbers
    # in a JSON block, and the incident report reads that first.
    It '<_> embeds the kivigi-report-data block in its page' -ForEach @(
        'SCRIPTS\Diagnostics\Invoke-PCHealth.ps1', 'SCRIPTS\Diagnostics\Invoke-DiskAnalysis.ps1',
        'SCRIPTS\Network\Invoke-NetRepair.ps1', 'SCRIPTS\Security\Invoke-SecurityScan.ps1',
        'SCRIPTS\Deployment\Invoke-AzureADJoin.ps1', 'SCRIPTS\Core\Invoke-Kivigi.ps1'
    ) {
        $src  = Get-Src $_
        $html = [regex]::Match($src, '(?s)<!DOCTYPE html>.*?</html>').Value
        $src  | Should -Match 'id="kivigi-report-data"'
        $html | Should -Match '\$reportDataBlock'
    }
    It 'New-IncidentReport reads the block before falling back to scraping' {
        $src = Get-Src 'SCRIPTS\Reporting\New-IncidentReport.ps1'
        $src | Should -Match 'id="kivigi-report-data"'
        $src.IndexOf('kivigi-report-data') | Should -BeLessThan $src.IndexOf('# Extract grade')
    }
}

Describe 'Run from the master, engine reports follow the operator language (v0.10.1)' -Tag 'Slow' {
    It 'the master passes its language to the engines it runs' {
        Get-Src 'SCRIPTS\Core\Invoke-Kivigi.ps1' | Should -Match "KIVIGI_REPORT_LANGUAGE'\]\s*=\s*\(Get-CurrentLocale\)"
    }
    It '<_> switches to the report language around its page and back' -ForEach @(
        'SCRIPTS\Diagnostics\Invoke-PCHealth.ps1', 'SCRIPTS\Diagnostics\Invoke-DiskAnalysis.ps1',
        'SCRIPTS\Network\Invoke-NetRepair.ps1', 'SCRIPTS\Security\Invoke-SecurityScan.ps1',
        'SCRIPTS\Deployment\Invoke-AzureADJoin.ps1'
    ) {
        $src = Get-Src $_
        $src | Should -Match 'Enter-ReportLocale'
        $src | Should -Match 'Exit-ReportLocale -Previous'
    }
}

Describe 'Enter-ReportLocale and Exit-ReportLocale (v0.10.1)' -Tag 'Slow' {
    BeforeAll {
        $script:SavedEnv = $env:KIVIGI_REPORT_LANGUAGE
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Core\Kivigi-Locale.psm1') -Force -DisableNameChecking
        $script:SavedLang = Get-CurrentLocale
        $null = Initialize-Locale -ConfigDir (Join-Path $script:RepoRoot 'CONFIG') -Language 'en'
    }
    AfterAll {
        $env:KIVIGI_REPORT_LANGUAGE = $script:SavedEnv
        if ($script:SavedLang) { $null = Initialize-Locale -ConfigDir (Join-Path $script:RepoRoot 'CONFIG') -Language $script:SavedLang }
    }
    It 'switches to the requested language and returns the previous one' {
        $env:KIVIGI_REPORT_LANGUAGE = 'fr'
        $prev = Enter-ReportLocale
        $prev | Should -Be 'en'
        Get-CurrentLocale | Should -Be 'fr'
        Exit-ReportLocale -Previous $prev
        Get-CurrentLocale | Should -Be 'en'
    }
    It 'does nothing when no report language is set' {
        $env:KIVIGI_REPORT_LANGUAGE = ''
        Enter-ReportLocale | Should -Be ''
        Get-CurrentLocale | Should -Be 'en'
    }
    It 'ignores a language that has no bundle' {
        $env:KIVIGI_REPORT_LANGUAGE = 'xx'
        Enter-ReportLocale | Should -Be ''
        Get-CurrentLocale | Should -Be 'en'
    }
}
