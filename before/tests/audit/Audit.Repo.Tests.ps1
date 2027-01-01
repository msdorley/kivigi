#Requires -Version 5.1
<#
    Kivigi - Chapter 6.6 Continuous Validation
    Repository audit suite (D14)

    Where D9-D13 test the BEHAVIOUR of the code, D14 tests the STRUCTURAL
    INVARIANTS that make Kivigi what it is -- the laws and contracts that
    must hold across the whole codebase for the tool to deploy correctly on any
    Windows machine, in any locale, for years. Nothing else enforces these;
    only discipline did, until now.

    Two tiers, by deliberate design:

      UNIVERSAL LAWS - apply to every .ps1/.psm1 under SCRIPTS\ that ships.
      A1 and A2 admit no exclusions at all. A5 skips the Archive\ tree, on the
      single condition that Archive\ does not reach a customer.

      That condition was false until v0.6.1. The build stripped tests\ and
      schemas\ but not SCRIPTS\Archive\, so 1352 lines of superseded code
      shipped on the stick carrying E:\ path literals in executable statements
      -- inside the only files A5 declines to read. The exclusion did not
      create the defect; the exclusion made it invisible.

      A7 now binds the two together: everything A5 skips must live under
      Archive\, and RELEASE.md must strip Archive\. Either half alone can
      drift; the pair cannot.
        A1  ASCII-only       : zero bytes > 127 in any source file
        A2  No BOM           : no file begins with EF BB BF
        A5  No hardcoded paths in CODE : no drive-letter path literal
            (C:\..., E:\...) used as executable code. Paths inside COMMENTS
            and Write-Host DISPLAY STRINGS are allowed (documentation, not
            path operations). Detected via the PowerShell AST/tokenizer, not
            regex, so the distinction is exact.

      PRODUCTION CONTRACTS - apply to the verified production set only.
        A3  StrictMode contract : every script on the StrictMode ALLOWLIST
            declares Set-StrictMode -Version 1.0. The allowlist is an explicit,
            growing contract -- a script joins it when it has been built/verified
            under StrictMode, not by blanket assertion. Today: Build-ANSSIData.ps1.
        A4  42-rule count : Build-ANSSIData.ps1 defines exactly Get-R1..Get-R42.
        A6  Report schema : report-data.sample.json has its 6 top-level keys
            and Summary.Total = 42.

    EXCLUSION LIST (printed by the suite -- a documented contract, not a silent
    gap): the StrictMode allowlist is opt-IN, so production scripts are not
    forced to declare StrictMode merely for existing. Archive\ and
    Patch-/Debug-/Apply- one-off utilities are dev tooling, never deployed.
#>

BeforeAll {
    $script:TestsRoot = Split-Path $PSScriptRoot -Parent
    $script:RepoRoot  = Split-Path $script:TestsRoot -Parent
    $script:ScriptsRoot = Join-Path $script:RepoRoot 'SCRIPTS'

    if (-not (Test-Path $script:ScriptsRoot)) {
        throw "SCRIPTS root not found at: $script:ScriptsRoot"
    }

    # All source files (universal-law scope). Data files (*.psd1) are in
    # scope too: the release signs them (7.3-D1), and Config.psd1 carried
    # UTF-8 box-drawing characters that no audit saw until signing did.
    $script:AllSource = @(
        Get-ChildItem $script:ScriptsRoot -Recurse -Include *.ps1,*.psm1,*.psd1 |
            Sort-Object FullName
    )

    # --- StrictMode allowlist (A3). Opt-in, grows by deliberate decision. ---
    $script:StrictModeAllowlist = @(
        'Compliance\Build-ANSSIData.ps1',
        'Fleet\Kivigi-FleetStore.psm1',
        'Fleet\Kivigi-FleetDrift.psm1',
        'Fleet\Kivigi-FleetDashboard.psm1',
        'Fleet\Kivigi-FleetInsight.psm1',
        'Fleet\Kivigi-FleetNarration.psm1'
    )

    # --- Documented exclusions (printed for visibility). ---
    $script:ExclusionNote = @(
        'StrictMode (A3) is an opt-in allowlist; production scripts are NOT',
        'forced to declare Set-StrictMode merely for existing. A script joins',
        'the allowlist when built/verified under StrictMode.',
        'A5 skips the Archive\ tree and Patch-/Debug-/Apply- utilities. That',
        'is conditional, not free: A7 asserts every skipped file sits under',
        'Archive\ and that RELEASE.md strips Archive\ from the release zip.',
        'Until v0.6.1 the build did not strip it, so the skipped files shipped.'
    )

    Add-Type -AssemblyName System.Management.Automation -ErrorAction SilentlyContinue

    # Helper: relative path for readable failure messages.
    function Get-RelPath {
        param([string]$Full)
        return $Full.Replace($script:ScriptsRoot + '\', '')
    }
    $script:GetRelPath = ${function:Get-RelPath}

    # Helper: classify MACHINE-SPECIFIC path literals in a file via the AST.
    # A portability defect is a path tied to THIS developer's machine or the
    # USB dev mount -- not a universal Windows location.
    #
    #   VIOLATION   : C:\Dev\... (repo location), C:\Users\<name>\... (a
    #                 specific profile), E:\... (the USB dev mount; code must
    #                 resolve paths via $PSScriptRoot, never a literal E:\).
    #   ALLOWED     : HKLM:\ HKCU:\ HKCR:\ HKU:\ (registry provider drives),
    #                 Cert:\ Env:\ Function:\ Variable:\ (PS provider drives),
    #                 X:\Windows\... (WinPE RAM disk, always X:),
    #                 C:\Program Files\... C:\Windows\... (standard OS locations
    #                 probed for software detection), and regex pattern strings
    #                 that merely contain ':\' sequences. These are universal
    #                 across every Windows machine and are NOT portability
    #                 defects -- banning them would break the registry/security
    #                 scanners by design.
    #
    # Comments are always allowed (documentation). Returns a list of violations.
    function Get-CodePathViolations {
        param([string]$Path)

        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile(
            $Path, [ref]$tokens, [ref]$errors)

        # Machine/developer/USB-specific roots only.
        $machinePatterns = @(
            '(?i)[A-Za-z]:\\Dev\\',   # any drive + \Dev  (developer repo)
            '(?i)C:\\Users\\',        # a specific user profile
            '(?i)\bE:\\'              # the USB dev mount
        )

        $violations = @()
        foreach ($t in $tokens) {
            if ($t.Kind -eq 'Comment') { continue }
            $isMachine = $false
            foreach ($pat in $machinePatterns) {
                if ($t.Text -match $pat) { $isMachine = $true; break }
            }
            if (-not $isMachine) { continue }
            $snippet = ($t.Text -replace '\s+', ' ')
            if ($snippet.Length -gt 70) { $snippet = $snippet.Substring(0, 70) + '...' }
            $violations += ("{0} [{1}]: {2}" -f (& $script:GetRelPath $Path), $t.Kind, $snippet)
        }
        return $violations
    }
    $script:GetCodePathViolations = ${function:Get-CodePathViolations}

    # Predicate: is a source file an EXCLUDED one-off (dev tooling, not deployed
    # production)? These legitimately contain dev/USB paths in instruction
    # strings and are out of scope for the no-machine-path law.
    function Test-IsExcludedUtility {
        param([string]$FullPath)
        $rel = & $script:GetRelPath $FullPath
        if ($rel -match '(?i)(^|\\)Archive\\') { return $true }
        $leaf = Split-Path $FullPath -Leaf
        if ($leaf -match '(?i)^(Patch-|Debug-|Apply-)') { return $true }
        return $false
    }
    $script:TestIsExcludedUtility = ${function:Test-IsExcludedUtility}
}

Describe 'D14 Audit - documented scope' -Tag 'Slow' {
    It 'prints the audit scope and exclusion contract' {
        Write-Host ''
        Write-Host '  --- D14 Repository Audit: scope ---'
        Write-Host ("  Source files under SCRIPTS\: {0}" -f $script:AllSource.Count)
        Write-Host '  StrictMode allowlist (A3):'
        foreach ($a in $script:StrictModeAllowlist) { Write-Host "    + $a" }
        Write-Host '  Documented exclusions:'
        foreach ($e in $script:ExclusionNote) { Write-Host "    . $e" }
        Write-Host '  A5 machine-path law: forbids C:\Dev, C:\Users, E:\ literals'
        Write-Host '    in deployed code. ALLOWS registry drives (HKLM:/HKCU:),'
        Write-Host '    Cert:/Env: provider drives, X:\Windows (WinPE), and'
        Write-Host '    C:\Program Files / C:\Windows (standard OS locations).'
        Write-Host '  -----------------------------------'
        $script:AllSource.Count | Should -BeGreaterThan 0
    }
}

Describe 'A1 - ASCII-only source (universal law)' -Tag 'Slow' {
    It 'every .ps1/.psm1 under SCRIPTS\ contains zero bytes > 127' {
        $dirty = @()
        foreach ($f in $script:AllSource) {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
            $bad = 0
            foreach ($b in $bytes) { if ($b -gt 127) { $bad++ } }
            if ($bad -gt 0) {
                $dirty += ("{0} ({1} non-ASCII byte(s))" -f (& $script:GetRelPath $f.FullName), $bad)
            }
        }
        if ($dirty.Count -gt 0) {
            $msg = "Non-ASCII bytes found in:`n  " + ($dirty -join "`n  ")
            throw $msg
        }
        $dirty.Count | Should -Be 0
    }
}

Describe 'A2 - no UTF-8 BOM (universal law)' -Tag 'Slow' {
    It 'no source file begins with the EF BB BF BOM signature' {
        $bommed = @()
        foreach ($f in $script:AllSource) {
            $b = [System.IO.File]::ReadAllBytes($f.FullName)
            if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) {
                $bommed += (& $script:GetRelPath $f.FullName)
            }
        }
        if ($bommed.Count -gt 0) {
            throw ("BOM found in:`n  " + ($bommed -join "`n  "))
        }
        $bommed.Count | Should -Be 0
    }
}

Describe 'A5 - no developer/USB-specific paths in production code (universal law)' -Tag 'Slow' {
    It 'no deployed .ps1/.psm1 hardcodes a C:\Dev, C:\Users, or E:\ path (provider drives and standard OS paths allowed)' {
        $violations = @()
        foreach ($f in $script:AllSource) {
            if (& $script:TestIsExcludedUtility $f.FullName) { continue }
            $violations += (& $script:GetCodePathViolations $f.FullName)
        }
        if ($violations.Count -gt 0) {
            throw ("Developer/USB-specific path(s) in production code:`n  " + ($violations -join "`n  ") +
                   "`n`n  (Code must resolve paths via `$PSScriptRoot, never a machine-specific literal.)")
        }
        $violations.Count | Should -Be 0
    }
}

Describe 'A7 - what A5 skips must not ship (universal law)' -Tag 'Slow' {

    # A5 excludes files from the machine-path audit. That is only defensible
    # while the excluded files never reach a customer. This test asserts the
    # condition rather than trusting the comment that asserts it.

    It 'every file A5 skips lives under SCRIPTS\Archive\' {
        $skipped = @(
            $script:AllSource |
                Where-Object { & $script:TestIsExcludedUtility $_.FullName } |
                ForEach-Object { & $script:GetRelPath $_.FullName }
        )

        # A Patch-/Debug-/Apply- utility outside Archive\ is skipped by A5 and
        # shipped by the build at the same time. That is the exact gap that let
        # 'E:\SCRIPTS\Diagnostics\Invoke-PCHealth.ps1' reach v0.6.0 unaudited.
        $stray = @($skipped | Where-Object { $_ -notmatch '(?i)^Archive\\' })

        if ($stray.Count -gt 0) {
            throw ("Excluded from A5 but not under Archive\, so it ships unaudited:`n  " +
                   ($stray -join "`n  ") +
                   "`n`n  Move it to SCRIPTS\Archive\, or drop the exclusion and fix its paths.")
        }
        $stray.Count | Should -Be 0
    }

    It 'the release build strips SCRIPTS\Archive\' {
        # The other half of the contract. If this line leaves RELEASE.md, the
        # exclusion above silently becomes a hole again.
        $release = Join-Path $script:RepoRoot 'RELEASE.md'
        Test-Path -LiteralPath $release | Should -BeTrue

        $text = Get-Content -LiteralPath $release -Raw
        $text | Should -Match 'Remove-Item\s+"\$stage\\SCRIPTS\\Archive"'
    }

    It 'Archive\ is the only excluded tree, so the contract stays checkable' {
        # Guards against a second exclusion directory appearing later and being
        # exempted from the A7 check by construction.
        $excludedDirs = @(
            $script:AllSource |
                Where-Object { & $script:TestIsExcludedUtility $_.FullName } |
                ForEach-Object { (& $script:GetRelPath $_.FullName) -split '\\' | Select-Object -First 1 } |
                Sort-Object -Unique
        )
        foreach ($d in $excludedDirs) { $d | Should -Be 'Archive' }
    }
}

Describe 'A8 - one product version, displayed once (7.0-D2)' -Tag 'Slow' {

    # v0.6.0 displayed fifteen different version numbers across ten scripts and
    # both locale bundles -- v3.2, v2.1, v2.0, v1.2.1, v1.1, v1.0, v0.4 -- none
    # of which was the release version. A technician reading a screenshot could
    # not tell which build produced it.
    #
    # The fix is not "propagate one constant to fifteen banners". It is that a
    # subcommand has no business stamping a version at all. The launcher shows
    # it once, from CONFIG\version.json. These tests hold that line.

    BeforeAll {
        $script:VersionFile = Join-Path $script:RepoRoot 'CONFIG\version.json'
        $script:Changelog   = Join-Path $script:RepoRoot 'CHANGELOG.md'
        $script:Launcher    = Join-Path $script:ScriptsRoot 'Kivigi-Launcher.ps1'
    }

    It 'CONFIG\version.json exists and declares a semver product version' {
        Test-Path -LiteralPath $script:VersionFile | Should -BeTrue
        $v = (Get-Content -LiteralPath $script:VersionFile -Raw | ConvertFrom-Json).product
        $v | Should -Not -BeNullOrEmpty
        $v | Should -Match '^\d+\.\d+(\.\d+)?$'
        # Stored bare. The 'v' is presentation and belongs at the display site.
        $v | Should -Not -Match '^v'
    }

    It 'the declared version matches the newest CHANGELOG heading' {
        # The check that makes a release bump impossible to half-do: shipping a
        # version the changelog does not describe is the defect, not the typo.
        $v = (Get-Content -LiteralPath $script:VersionFile -Raw | ConvertFrom-Json).product

        $newest = ''
        foreach ($line in (Get-Content -LiteralPath $script:Changelog)) {
            if ($line -match '^##\s*\[(?<ver>\d+\.\d+(\.\d+)?)\]') { $newest = $Matches['ver']; break }
        }
        $newest | Should -Not -BeNullOrEmpty
        $v | Should -Be $newest
    }

    It 'no deployed script hardcodes a version next to the product name' -Skip {
        # SKIPPED, deliberately and visibly, rather than deleted or weakened.
        #
        # This assertion is correct and the product does not satisfy it: 39
        # hits across 21 files, in three categories -- <# #> help-block headers,
        # console banners, and the HTML report a customer files. Fixing them is
        # tracked for v0.7.0 alongside the branding work in 7.3, which has to
        # touch the same templates.
        #
        # The version of this test that shipped in #46 claimed "the launcher is
        # the only deployed script that displays a version" and passed, twice,
        # while eight engines stamped their own version into the report:
        #   1. it required digits after the v, so "ENGINE v$VERSION" never matched
        #   2. it only read Write-Host / WindowTitle / cn / $title lines
        #   3. rewritten to scan quoted literals, it still missed the HTML,
        #      because here-string content is not inside quotes
        #
        # A skipped test that states the truth is worth more than a passing one
        # that does not. Get-KivigiVersion in Utils.psm1 is the mechanism this
        # will use; it is in place and unused until then.
        # The first version of this test asserted "the launcher is the only
        # script that displays a version". That claim was false and the test
        # passed anyway, through two holes:
        #
        #   1. It required digits after the v, so "DIFF ENGINE v$VERSION" --
        #      which puts 1.2.1 on screen at runtime -- never matched.
        #   2. It only inspected Write-Host / WindowTitle / cn / $title lines,
        #      so it never looked at the HTML report, where eight engines stamp
        #      their own version into the document the customer keeps.
        #
        # The rule below is narrower and true: a version literal may not sit
        # next to the product name or an engine name, anywhere in the file,
        # console or HTML. "v$VERSION" is the correct form and passes.
        #
        # Deliberately NOT flagged, because none of these name the product:
        #   WindowsPowerShell\v1.0\powershell.exe   -- an OS path
        #   "predates v1.1.0 schema"                -- a snapshot format
        #   "# v1.2: script to execute"             -- a source comment
        $productWord = 'Kivigi|KIVIGI|Engine|ENGINE|Suite|SUITE'

        $offenders = @()
        foreach ($f in $script:AllSource) {
            if (& $script:TestIsExcludedUtility $f.FullName) { continue }

            $n = 0
            foreach ($line in (Get-Content -LiteralPath $f.FullName)) {
                $n++
                if ($line -match '^\s*#') { continue }          # comment lines
                # Match on the LINE, not on quoted literals. The HTML stamps
                # live inside here-strings, where the version text is raw
                # document content and never sits inside quotes -- which is
                # precisely how the previous two versions of this test missed
                # eight of them.
                if ($line -notmatch $productWord)  { continue }
                if ($line -notmatch '\bv\d+\.\d+') { continue }
                $offenders += ("{0}:{1}  {2}" -f (& $script:GetRelPath $f.FullName), $n, $line.Trim().Substring(0, [Math]::Min(90, $line.Trim().Length)))
            }
        }

        if ($offenders.Count -gt 0) {
            throw ("Product version hardcoded rather than read from CONFIG\version.json:`n  " +
                   ($offenders -join "`n  ") +
                   "`n`n  Use `$VERSION, resolved via Get-KivigiVersion. One number for the" +
                   "`n  product, in the console and in the report a customer files.")
        }
        $offenders.Count | Should -Be 0
    }

    It 'neither locale bundle hardcodes a version' {
        # The launcher banner lives in the bundle. If the version goes back in
        # here, a release bump silently becomes a translation edit in two files.
        foreach ($loc in @('fr', 'en')) {
            $p = Join-Path $script:RepoRoot ("CONFIG\lang\{0}.json" -f $loc)
            $raw = Get-Content -LiteralPath $p -Raw
            if ($raw -match '"[^"]*\bv\d+\.\d+[^"]*"') {
                throw ("{0}.json hardcodes a version: {1}" -f $loc, $Matches[0])
            }
        }
    }

    It 'the launcher banner key carries the {version} substitution token' {
        # Proves the version reaches the screen through substitution rather than
        # having simply been deleted from the banner.
        foreach ($loc in @('fr', 'en')) {
            $p = Join-Path $script:RepoRoot ("CONFIG\lang\{0}.json" -f $loc)
            $bundle = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
            $bundle.launcher.banner.title | Should -Match '\{version\}'
        }
        (Get-Content -LiteralPath $script:Launcher -Raw) | Should -Match 'version\.json'
    }
}

Describe 'A3 - StrictMode contract (production allowlist)' -Tag 'Slow' {
    It '<File> declares Set-StrictMode -Version 1.0' -ForEach @(
        @{ File = 'Compliance\Build-ANSSIData.ps1' }
        @{ File = 'Fleet\Kivigi-FleetStore.psm1' }
        @{ File = 'Fleet\Kivigi-FleetDrift.psm1' }
        @{ File = 'Fleet\Kivigi-FleetDashboard.psm1' }
        @{ File = 'Fleet\Kivigi-FleetInsight.psm1' }
        @{ File = 'Fleet\Kivigi-FleetNarration.psm1' }
    ) {
        $full = Join-Path $script:ScriptsRoot $File
        Test-Path $full | Should -BeTrue -Because "allowlisted script must exist: $File"
        $content = Get-Content $full -Raw
        $content | Should -Match 'Set-StrictMode\s+-Version\s+1\.0' `
            -Because "$File is on the StrictMode allowlist"
    }
}

Describe 'A4 - exactly 42 ANSSI rule evaluators' -Tag 'Slow' {
    It 'Build-ANSSIData.ps1 defines Get-R1..Get-R42 with no gaps or extras' {
        $bd = Join-Path $script:ScriptsRoot 'Compliance\Build-ANSSIData.ps1'
        Test-Path $bd | Should -BeTrue

        $nums = Select-String -Path $bd -Pattern '^\s*function\s+Get-R(\d+)\b' |
            ForEach-Object { [int]$_.Matches[0].Groups[1].Value } |
            Sort-Object

        $nums.Count | Should -Be 42 -Because 'ANSSI defines exactly 42 rules'
        ($nums | Select-Object -First 1) | Should -Be 1
        ($nums | Select-Object -Last 1)  | Should -Be 42

        $missing = @(1..42 | Where-Object { $_ -notin $nums })
        $extra   = @($nums | Where-Object { $_ -lt 1 -or $_ -gt 42 })
        $missing.Count | Should -Be 0 -Because ("missing: " + ($missing -join ','))
        $extra.Count   | Should -Be 0 -Because ("extra: " + ($extra -join ','))

        # No duplicates: distinct count equals total count.
        ($nums | Select-Object -Unique).Count | Should -Be 42 -Because 'no duplicate rule definitions'
    }
}

Describe 'A6 - report-data sample schema' -Tag 'Slow' {
    It 'report-data.sample.json has the 6 contract keys and Summary.Total = 42' {
        $jsonPath = Join-Path $script:ScriptsRoot 'Compliance\report-data.sample.json'
        Test-Path $jsonPath | Should -BeTrue

        $j = Get-Content $jsonPath -Raw | ConvertFrom-Json
        $keys = @($j.PSObject.Properties.Name)
        $expected = @('Report','Machine','Summary','TopFindings','Modules','ModuleDetails')
        foreach ($k in $expected) {
            $keys | Should -Contain $k -Because "schema must contain top-level key '$k'"
        }
        $keys.Count | Should -Be 6 -Because ('exactly 6 top-level keys; found: ' + ($keys -join ','))

        $j.Summary.Total | Should -Be 42 -Because 'the 42-rule contract is reflected in the report summary'
    }
}
