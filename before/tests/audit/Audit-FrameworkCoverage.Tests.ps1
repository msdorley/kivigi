#Requires -Version 5.1
<#
    Kivigi - Phase 8.1a

    AUDIT: THE FRAMEWORK MAPPING IS WHOLE AND SAYS ONLY WHAT IT CAN

    CONFIG\frameworks maps the 42 ANSSI measures to NIS2 (Directive 2022/2555
    Article 21(2), detailed by Implementing Regulation 2024/2690) and to
    ISO/IEC 27001:2022 Annex A. A customer reads that mapping as a claim. These
    tests hold it to the claim:

      - all 42 measures are mapped, once each
      - every control and IR section it names exists, with text in both
        languages
      - a NIS2 citation points at an IR section that belongs to the cited
        point (the 2026 design document's sample got this wrong: it cited
        "Annex 2.6" for patching; patching is section 6.6)
      - ISO/IEC 27001 Annex A is complete: 93 controls, 37 + 8 + 14 + 34
      - a measure with no ISO control says why
      - coverage stays above the 20 % floor set in design 6.2-R15
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $fw = Join-Path $script:RepoRoot 'CONFIG\frameworks'
    $script:FwDir = $fw
    $read = { param($n) Get-Content -LiteralPath (Join-Path $fw $n) -Raw -Encoding UTF8 | ConvertFrom-Json }
    $script:Nis2 = & $read 'nis2.json'
    $script:Iso  = & $read 'iso27001.json'
    $script:Xref = & $read 'cross-references.json'

    $script:Bundles = @{}
    foreach ($lang in @('en', 'fr')) {
        $script:Bundles[$lang] = Get-Content -LiteralPath (Join-Path $script:RepoRoot ("CONFIG\lang\{0}.json" -f $lang)) -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    function Get-BundleText {
        param($Bundle, [string]$Key)
        $node = $Bundle
        foreach ($p in $Key.Split('.')) {
            if ($null -eq $node) { return $null }
            if (-not ($node.PSObject.Properties.Name -contains $p)) { return $null }
            $node = $node.$p
        }
        return $node
    }

    $script:IsoIds  = @($script:Iso.controls | ForEach-Object { $_.id })
    $script:NisIds  = @($script:Nis2.controls | ForEach-Object { $_.id })
    $script:IrIds   = @($script:Nis2.irSections | ForEach-Object { $_.id })
}

Describe 'The mapping covers the 42 ANSSI measures (8.1a)' -Tag 'Fast' {

    It 'names every measure R1 to R42 exactly once' {
        $rules = @($script:Xref.mappings | ForEach-Object { $_.rule })
        $rules.Count | Should -Be 42
        $expected = 1..42 | ForEach-Object { "R$_" }
        Compare-Object $expected $rules | Should -BeNullOrEmpty
    }

    It 'names only controls that exist in the framework files' {
        $bad = @()
        foreach ($m in $script:Xref.mappings) {
            foreach ($c in @($m.nis2.controls))     { if ($script:NisIds -notcontains $c) { $bad += "$($m.rule): $c" } }
            foreach ($c in @($m.iso27001.controls)) { if ($script:IsoIds -notcontains $c) { $bad += "$($m.rule): $c" } }
            foreach ($s in @($m.nis2.irSections))   { if ($script:IrIds  -notcontains $s) { $bad += "$($m.rule): IR $s" } }
        }
        $bad | Should -BeNullOrEmpty
    }

    It 'cites IR sections that belong to the cited Article 21(2) points' {
        $owned = @{}
        foreach ($c in $script:Nis2.controls) { $owned[$c.id] = @($c.irSections) }
        $bad = @()
        foreach ($m in $script:Xref.mappings) {
            $tops = @($m.nis2.controls | ForEach-Object { $owned[$_] })
            foreach ($s in @($m.nis2.irSections)) {
                if ($tops -notcontains $s.Split('.')[0]) { $bad += "$($m.rule): IR $s" }
            }
        }
        $bad | Should -BeNullOrEmpty
    }

    It 'gives every NIS2 mapping at least one point, one IR section and a confidence' {
        foreach ($m in $script:Xref.mappings) {
            @($m.nis2.controls).Count   | Should -BeGreaterThan 0 -Because $m.rule
            @($m.nis2.irSections).Count | Should -BeGreaterThan 0 -Because $m.rule
            $script:Xref.confidenceLevels | Should -Contain $m.nis2.confidence -Because $m.rule
        }
    }

    It 'gives every ISO mapping a confidence, and a reason when it maps nothing' {
        foreach ($m in $script:Xref.mappings) {
            if (@($m.iso27001.controls).Count -gt 0) {
                $script:Xref.confidenceLevels | Should -Contain $m.iso27001.confidence -Because $m.rule
            } else {
                $m.iso27001.confidence | Should -BeNullOrEmpty -Because $m.rule
                ($m.PSObject.Properties.Name -contains 'note') | Should -BeTrue -Because "$($m.rule) maps no ISO control and must say why"
            }
        }
    }
}

Describe 'The framework files are complete and sourced (8.1a)' -Tag 'Fast' {

    It 'NIS2 lists the ten points of Article 21(2), a to j' {
        @($script:Nis2.controls | ForEach-Object { $_.point }) -join '' | Should -Be 'abcdefghij'
    }

    It 'ISO/IEC 27001 Annex A has 93 controls: 37 organisational, 8 people, 14 physical, 34 technological' {
        $script:IsoIds.Count | Should -Be 93
        @($script:IsoIds | Sort-Object -Unique).Count | Should -Be 93
        foreach ($t in @(@('A.5.', 37), @('A.6.', 8), @('A.7.', 14), @('A.8.', 34))) {
            @($script:IsoIds | Where-Object { $_.StartsWith($t[0]) }).Count | Should -Be $t[1] -Because $t[0]
        }
    }

    It 'each framework names its version, its sources and the date they were read' {
        foreach ($f in @($script:Nis2, $script:Iso)) {
            $f.framework.version     | Should -Not -BeNullOrEmpty
            $f.framework.retrievedAt | Should -Match '^\d{4}-\d{2}-\d{2}$'
            @($f.framework.sources).Count | Should -BeGreaterThan 0
            $f.framework.labels      | Should -Match 'paraphrase'
        }
    }

    It 'every control and IR section has its text in <_>' -ForEach @('en', 'fr') {
        $keys = @($script:Nis2.controls.titleKey) + @($script:Nis2.irSections.titleKey) + @($script:Iso.controls.titleKey)
        $missing = @(); foreach ($k in $keys) { if (-not (Get-BundleText $script:Bundles[$_] $k)) { $missing += $k } }
        $missing | Should -BeNullOrEmpty
    }

    It 'the data files are plain ASCII with no BOM' {
        foreach ($f in Get-ChildItem -LiteralPath $script:FwDir -Filter '*.json') {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
            @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0 -Because $f.Name
        }
    }
}

Describe 'Coverage stays above the floor (design 6.2-R15)' -Tag 'Fast' {

    It 'every NIS2 Article 21(2) point is backed by at least one measure' {
        $used = @($script:Xref.mappings | ForEach-Object { $_.nis2.controls } | Sort-Object -Unique)
        Compare-Object $script:NisIds $used | Should -BeNullOrEmpty
    }

    It 'at least 20 % of ISO/IEC 27001 Annex A is backed by a measure' {
        $used = @($script:Xref.mappings | ForEach-Object { $_.iso27001.controls } | Sort-Object -Unique)
        Write-Host ("    ISO/IEC 27001 Annex A: {0} of 93 controls mapped ({1:N0} %)" -f $used.Count, (100 * $used.Count / 93))
        ($used.Count / 93) | Should -BeGreaterOrEqual 0.20
    }
}
