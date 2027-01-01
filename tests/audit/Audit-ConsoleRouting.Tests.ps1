#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - Phase 7, Stream 7.2 (7.2-D1, 7.2-D2)

    Audit: each routed console tool speaks the operator's language, and the
    bundle carries nothing those tools do not use.

    ROUTED SO FAR (the table in BeforeDiscovery grows with each 7.2 PR)

      7.2a  Invoke-ComplianceDiff.ps1                     complianceDiff.*
      7.2b  Register-KivigiProtocol.ps1 and
            Invoke-KivigiHandler.ps1                    protocol.*
      7.2b  Kivigi-Launcher.ps1                         launcher.*
            (fully checked from 7.2c, once its defaults matched en.json and
            the two bar.* keys gained a reader)
      7.2c  Invoke-SecurityScan.ps1                       securityScan.*
      7.2c  Invoke-NetRepair.ps1                          netRepair.*
      7.2d  Invoke-DiskAnalysis.ps1                       diskAnalysis.*
      7.2d  Invoke-AzureADJoin.ps1                        azureADJoin.*
      7.2d  Invoke-AutoFix.ps1                            autoFix.*
      7.2d  Invoke-Playbook.ps1                           playbook.*
      7.2e  Invoke-PCHealth.ps1                           pcHealth.*
      7.2e  Invoke-SoftwareDeploy.ps1                     softwareDeploy.*
      7.2e  Invoke-VPNSetup.ps1                           vpnSetup.*
      7.2e  Invoke-FleetReport.ps1                        fleetReport.*
      7.2e  New-IncidentReport.ps1                        incidentReport.*
      7.2f  Invoke-Kivigi.ps1 (master console)          kivigi.*
      7.2f  Invoke-Dashboard.ps1                          dashboard.*
      7.2f  Invoke-AutoFixPlan.ps1                        autofixplan.*
      7.2f  Test-Installation.ps1                         testInstall.*
      8.2b  Invoke-FleetDrift.ps1 and
            Kivigi-FleetDashboard.psm1 (the page)       fleetDrift.*

    The dashboard reads the bundle through its own T helper; the table names
    the lookup per tool. Test-Installation routes its banner and verdict only:
    its check areas, messages and OK/WARN/FAIL counts stay English, because
    they are what a support thread asks for and what Audit-SelfTest reads.

    PC health, software deploy and VPN setup print through their own c, cn
    and Status helpers; the table names those per tool.

    The engines route their own console text: banner, section headers,
    summary and remediation menu. The check names, values and findings they
    print stay English on purpose: the same strings go to the HTML report,
    the JSON sidecar and the compliance evaluators, which match on their
    wording (see Audit-SecurityScanContract). They are not Write-Host
    literals, so this audit does not see them.

    Invoke-KivigiHandler's Write-Log lines stay English on purpose: they go
    to LOGS\protocol-handler.log, a record read in support threads, and are
    echoed to the console as a side effect.

    WHY THIS EXISTS

    Running v0.6.0 from a stick showed a French launcher handing over to an
    English compliance-diff engine. The bundle already held 90 translated
    complianceDiff keys; nothing read them. Parity tests passed throughout,
    because two files agreeing with each other says nothing about whether
    either is read.

    Both directions are asserted, deliberately:

      ORPHANS    a complianceDiff key that Invoke-ComplianceDiff.ps1 never
                 reads is translation paid for and never delivered.
      UNROUTED   a console string in Invoke-ComplianceDiff.ps1 that does not
                 come from the bundle is what a French technician sees in
                 English.

    Fixing one direction lets the gap reopen from the other.

    Two further checks keep the routing honest:

      - every key the script asks for exists in BOTH bundles, so a typo cannot
        fall back silently to the English default in a French run;
      - every English default in the script equals en.json, so the text a
        broken bundle falls back to is the text the bundle would have given.

    HOW "UNROUTED" IS DECIDED

    From the AST, not by regex over lines. For every Write-Host, Write-Step,
    Write-Section, Write-Category, Row and Read-Host call, each string literal
    inside it is examined unless it sits inside an L call. A literal holding
    two consecutive words of four or more letters is prose a person reads.

    Allowed, by name rather than by pattern:
      - the locale-load failure warning, which is English because the bundle
        could not be loaded;
      - command lines the operator is told to type, which are syntax.
#>

BeforeDiscovery {
    $script:Tools = @(
        @{ Name = 'compliance diff'; Prefix = 'complianceDiff.'; Scripts = @('SCRIPTS\Core\Invoke-ComplianceDiff.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 100 }
        @{ Name = 'protocol handler'; Prefix = 'protocol.';
           Scripts = @('SCRIPTS\Core\Register-KivigiProtocol.ps1', 'SCRIPTS\Core\Invoke-KivigiHandler.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 30 }
        @{ Name = 'launcher'; Prefix = 'launcher.'; Scripts = @('SCRIPTS\Kivigi-Launcher.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 50 }
        @{ Name = 'security scan'; Prefix = 'securityScan.'; Scripts = @('SCRIPTS\Security\Invoke-SecurityScan.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 40 }
        @{ Name = 'network repair'; Prefix = 'netRepair.'; Scripts = @('SCRIPTS\Network\Invoke-NetRepair.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 30 }
        @{ Name = 'disk analysis'; Prefix = 'diskAnalysis.'; Scripts = @('SCRIPTS\Diagnostics\Invoke-DiskAnalysis.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 30 }
        @{ Name = 'Azure AD join'; Prefix = 'azureADJoin.'; Scripts = @('SCRIPTS\Deployment\Invoke-AzureADJoin.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 50 }
        @{ Name = 'AutoFix'; Prefix = 'autoFix.'; Scripts = @('SCRIPTS\Core\Invoke-AutoFix.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 50 }
        @{ Name = 'playbook'; Prefix = 'playbook.'; Scripts = @('SCRIPTS\Core\Invoke-Playbook.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 50 }
        @{ Name = 'PC health'; Prefix = 'pcHealth.'; Scripts = @('SCRIPTS\Diagnostics\Invoke-PCHealth.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 60; Output = @('c', 'cn', 'Status') }
        @{ Name = 'software deploy'; Prefix = 'softwareDeploy.'; Scripts = @('SCRIPTS\Deployment\Invoke-SoftwareDeploy.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 60; Output = @('c', 'cn') }
        @{ Name = 'VPN setup'; Prefix = 'vpnSetup.'; Scripts = @('SCRIPTS\Deployment\Invoke-VPNSetup.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 60; Output = @('c', 'cn') }
        @{ Name = 'fleet report'; Prefix = 'fleetReport.'; Scripts = @('SCRIPTS\Core\Invoke-FleetReport.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 25 }
        @{ Name = 'incident report'; Prefix = 'incidentReport.'; Scripts = @('SCRIPTS\Reporting\New-IncidentReport.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 20 }
        @{ Name = 'master console'; Prefix = 'kivigi.'; Scripts = @('SCRIPTS\Core\Invoke-Kivigi.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 20 }
        @{ Name = 'dashboard'; Prefix = 'dashboard.'; Scripts = @('SCRIPTS\Core\Invoke-Dashboard.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 20; Lookup = 'T' }
        @{ Name = 'AutoFix plan'; Prefix = 'autofixplan.'; Scripts = @('SCRIPTS\Core\Invoke-AutoFixPlan.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 30 }
        # The journal words its refusals and states through the same namespace.
        @{ Name = 'AutoFix undo'; Prefix = 'autoFixUndo.';
           Scripts = @('SCRIPTS\Core\Invoke-AutoFixUndo.ps1', 'SCRIPTS\Core\Kivigi-ChangeJournal.psm1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 50 }
        @{ Name = 'installation self-test'; Prefix = 'testInstall.'; Scripts = @('SCRIPTS\Core\Test-Installation.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 8 }
        # 8.2b: the dashboard page is written by the module, through the same L.
        @{ Name = 'fleet drift'; Prefix = 'fleetDrift.';
           Scripts = @('SCRIPTS\Fleet\Invoke-FleetDrift.ps1', 'SCRIPTS\Fleet\Kivigi-FleetDashboard.psm1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 80 }
        @{ Name = 'ANSSI report'; Prefix = 'anssiReport.'; Scripts = @('SCRIPTS\Compliance\Invoke-ANSSIReport.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 20 }
        # The window: its XAML holds no text, so every word is in its two scripts.
        # Body, Medium and Semi name its fonts.
        @{ Name = 'window'; Prefix = 'window.'; Scripts = @('SCRIPTS\Core\Kivigi-Window.ps1', 'SCRIPTS\Core\Kivigi-WindowScene.ps1', 'SCRIPTS\Core\Kivigi-WindowPart.ps1', 'SCRIPTS\Core\Kivigi-WindowScan.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 120; Output = @('Show-Toast', 'New-Text', 'New-Notice', 'New-Card', 'New-RowButton');
           Keep = @('Body', 'Medium', 'Semi') }
        # The launcher's [T] menu, dot-sourced into the launcher: its lookup is TL
        # so that it does not replace the launcher's own L. hdr prints titles.
        @{ Name = 'portable tools menu'; Prefix = 'portableTools.'; Scripts = @('SCRIPTS\Core\Kivigi-Tools.ps1');
           CheckDefaults = $true; CheckOrphans = $true; MinCalls = 100; Lookup = 'TL'; Output = @('c', 'cn', 'hdr');
           Keep = @('Wireshark Portable', 'Process Explorer', 'Process Monitor', 'Chrome Portable') }
    )
}

BeforeAll {
    # tests/audit/<file> -> tests/audit -> tests -> <repo>
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:LangDir  = Join-Path $script:RepoRoot 'CONFIG\lang'

    function Get-FlatBundle {
        param([string]$Locale)
        $path = Join-Path $script:LangDir "$Locale.json"
        $json = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $map  = @{}
        $stack = New-Object System.Collections.Stack
        $stack.Push(@('', $json))
        while ($stack.Count -gt 0) {
            $pair = $stack.Pop()
            foreach ($p in $pair[1].PSObject.Properties) {
                $name = if ($pair[0]) { $pair[0] + '.' + $p.Name } else { $p.Name }
                if ($p.Value -is [PSCustomObject]) { $stack.Push(@($name, $p.Value)) }
                else { $map[$name] = [string]$p.Value }
            }
        }
        return $map
    }
    $script:En = Get-FlatBundle -Locale 'en'
    $script:Fr = Get-FlatBundle -Locale 'fr'

    function Get-ScriptAst {
        param([string]$Rel)
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $script:RepoRoot $Rel), [ref]$tokens, [ref]$errors)
        return [PSCustomObject]@{ Ast = $ast; Errors = @($errors); Rel = $Rel }
    }

    function Get-LCalls {
        param($Parsed, [string]$Lookup = 'L')
        $out = @()
        $lAsts = $Parsed.Ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $Lookup
        }.GetNewClosure(), $true)
        foreach ($c in $lAsts) {
            $el = $c.CommandElements
            $key = if ($el.Count -ge 2 -and $el[1] -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $el[1].Value } else { $null }
            $def = if ($el.Count -ge 3 -and $el[2] -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $el[2].Value } else { $null }
            $out += [PSCustomObject]@{ Key = $key; Default = $def; Where = ("{0}:{1}" -f $Parsed.Rel, $c.Extent.StartLineNumber) }
        }
        return $out
    }

    function Test-InsideL {
        param($Node, [string]$Lookup = 'L')
        $p = $Node.Parent
        while ($p) {
            if ($p -is [System.Management.Automation.Language.CommandAst] -and $p.GetCommandName() -eq $Lookup) { return $true }
            $p = $p.Parent
        }
        return $false
    }

    function Find-UnroutedText {
        param($Parsed, [string[]]$Extra = @(), [string]$Lookup = 'L', [string[]]$Keep = @())
        # Extra: a script's own print helpers (c, cn, Status), named per tool
        # so a one-letter name elsewhere is not mistaken for output.
        # Keep: product names that stay as they are in every language.
        $outputCommands = @('Write-Host', 'Write-Step', 'Write-Section', 'Write-Category', 'Row', 'Read-Host') + $Extra
        $allowed = @(
            # English by necessity: printed because the bundle could not load.
            '  [WARN] Locale module unavailable, using English: $_'
            'Kivigi-Locale.psm1 import failed: $_ -- falling back to English.'
            '  [WARN] Locale module failed to load: $_'
        )
        $prose = '\b[A-Za-z]{4,}\s+[A-Za-z]{4,}\b'
        $colours = @('Black','Blue','Cyan','Gray','Green','Magenta','Red','White','Yellow','DarkBlue','DarkCyan','DarkGray','DarkGreen','DarkMagenta','DarkRed','DarkYellow')
        $found = @()
        $cmds = $Parsed.Ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -and ($outputCommands -contains $n.GetCommandName())
        }, $true)
        foreach ($cmd in $cmds) {
            $strings = $cmd.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
                $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst]
            }, $true)
            foreach ($s in $strings) {
                if (Test-InsideL $s $Lookup) { continue }
                $text = $s.Value
                if ($allowed -contains $text) { continue }
                if ($Keep -contains $text.Trim().TrimEnd('-').Trim()) { continue }
                if ($text -match '\.ps1\b') { continue }   # a command line to type is syntax
                # Expanded subexpressions and variables are data, not prose.
                $static = $text -replace '\$\([^)]*\)', '' -replace '\$[A-Za-z_:]+', ''
                # A lone capitalised word ('Manufacturer', 'Healthy') is a label
                # or a value just as much as a sentence is; the prose pattern
                # missed them, and PC health shipped eight in v0.7.0. Console
                # colour names are arguments, not text.
                # Only a direct argument of the print call counts: a word deeper
                # in an expression is a property name or a comparison value.
                $isWord = ($s -is [System.Management.Automation.Language.StringConstantExpressionAst]) -and
                          ($s.Parent -eq $cmd) -and ($s.StringConstantType -ne 'BareWord') -and
                          ($text.Trim() -cmatch '^[A-Z][a-z]{3,}$') -and ($colours -notcontains $text.Trim())
                if ($static -match $prose -or $isWord) {
                    $found += ("{0}:{1}: {2}" -f $Parsed.Rel, $s.Extent.StartLineNumber, $text)
                }
            }
        }
        return @($found | Sort-Object -Unique)
    }
}

Describe 'Console routes through the bundle: <Name> (7.2-D1, 7.2-D2)' -ForEach $script:Tools -Tag 'Slow' {

    BeforeAll {
        $script:Parsed = @($Scripts | ForEach-Object { Get-ScriptAst -Rel $_ })
        # Read from the current row ($_), not $Lookup: a key that only some
        # rows carry would otherwise keep the previous row's value.
        $script:Lookup = if ($_.Lookup) { $_.Lookup } else { 'L' }
        $script:Calls  = @($script:Parsed | ForEach-Object { Get-LCalls -Parsed $_ -Lookup $script:Lookup })
        $script:Mine   = @($script:Calls | Where-Object { $_.Key -like "$Prefix*" })
    }

    It 'every script parses' {
        $errs = @($script:Parsed | ForEach-Object { $_.Errors })
        $errs.Count | Should -Be 0
    }

    It 'reads its text through its lookup, with a literal key and default on every call' {
        $script:Mine.Count | Should -BeGreaterThan $MinCalls
        $bad = @($script:Calls | Where-Object { -not $_.Key -or $null -eq $_.Default } | ForEach-Object { $_.Where })
        $bad | Should -BeNullOrEmpty -Because "a computed key cannot be audited: $($bad -join ', ')"
    }

    It 'every key it asks for exists in both bundles' {
        $missing = @()
        foreach ($k in ($script:Calls.Key | Sort-Object -Unique)) {
            if (-not $script:En.ContainsKey($k)) { $missing += "en:$k" }
            if (-not $script:Fr.ContainsKey($k)) { $missing += "fr:$k" }
        }
        $missing | Should -BeNullOrEmpty -Because "a missing key falls back to English in a French run: $($missing -join ', ')"
    }

    It 'every English default equals en.json, so a broken bundle changes nothing' -Skip:(-not $CheckDefaults) {
        $drift = @($script:Mine | Where-Object { $script:En.ContainsKey($_.Key) -and $script:En[$_.Key] -cne $_.Default } |
                   ForEach-Object { "$($_.Key) ($($_.Where))" })
        $drift | Should -BeNullOrEmpty -Because "default and en.json disagree: $($drift -join ', ')"
    }

    It 'no key under its prefix is orphaned' -Skip:(-not $CheckOrphans) {
        $read    = @($script:Calls.Key | Sort-Object -Unique)
        $orphans = @($script:En.Keys | Where-Object { $_ -like "$Prefix*" -and $read -notcontains $_ } | Sort-Object)
        $orphans | Should -BeNullOrEmpty -Because "translated and never displayed: $($orphans -join ', ')"
    }

    It 'no console string bypasses the bundle' {
        $extra = if ($_.Output) { @($_.Output) } else { @() }   # from the row: CI runs strict, and most rows carry no Output
        $keep  = if ($_.Keep) { @($_.Keep) } else { @() }
        $unrouted = @($script:Parsed | ForEach-Object { Find-UnroutedText -Parsed $_ -Extra $extra -Lookup $script:Lookup -Keep $keep })
        if ($unrouted.Count -gt 0) {
            Write-Host '  Console text not routed through the bundle:'
            $unrouted | ForEach-Object { Write-Host "    $_" }
        }
        $unrouted.Count | Should -Be 0
    }

    It 'the French under its prefix carries its accents' -Skip:(-not $CheckOrphans) {
        # The keys shipped in v0.6.0 were French with every accent stripped:
        # "Instantane enregistre", "Protocole enregistre avec succes". That
        # passes parity and still reads as broken. These are common words in
        # this vocabulary that are only ever correct with an accent.
        $stripped = '(?i)\b(instantanes?|enregistree?s?|terminee?s?|executee?s?|executez|execution|etapes?|succes|systeme|cles?|references?|prete?|recue?|demarree?|supprimee?s?|apres|echec|generee?|detectee?s?|integrite|securite|verifiez|verification|parametres?|regles?|ameliorations?|regressions?|categories?)\b'
        $bad = @($script:Fr.Keys | Where-Object { $_ -like "$Prefix*" -and $script:Fr[$_] -match $stripped } |
                 ForEach-Object { "$_ = $($script:Fr[$_])" })
        $bad | Should -BeNullOrEmpty -Because "accent stripped: $($bad -join '; ')"
    }
}

Describe 'Engines whose console Invoke-Kivigi reads stay English there (7.2-D1)' -Tag 'Slow' {

    # Invoke-Kivigi runs each engine headless and takes its grade and counts
    # from the console text, by matching 'Grade: B (77%)' and
    # 'Pass: 3 | Warn: 1 | Fail: 0 | Info: 2'. Routing that text through the
    # bundle would have left a French full run with no grades at all, so the
    # run pins its engines to English and the engines honour the pin.

    BeforeAll {
        $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
        $script:KivigiSrc = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS\Core\Invoke-Kivigi.ps1') -Raw
    }

    It 'Invoke-Kivigi pins the engines it runs to English' {
        $script:KivigiSrc | Should -Match ([regex]::Escape("EnvironmentVariables['KIVIGI_CONSOLE_LANGUAGE'] = 'en'"))
    }

    It 'Invoke-Kivigi still reads the English grade line' {
        $script:KivigiSrc | Should -Match ([regex]::Escape("'Grade:\s*([A-F][+-]?)\s*\((\d+)%\)'"))
    }

    It '<_> honours the pin' -ForEach @('SCRIPTS\Security\Invoke-SecurityScan.ps1', 'SCRIPTS\Network\Invoke-NetRepair.ps1', 'SCRIPTS\Diagnostics\Invoke-DiskAnalysis.ps1', 'SCRIPTS\Deployment\Invoke-AzureADJoin.ps1', 'SCRIPTS\Diagnostics\Invoke-PCHealth.ps1', 'SCRIPTS\Core\Test-Installation.ps1', 'SCRIPTS\Core\Invoke-Kivigi.ps1') {
        $src = Get-Content -LiteralPath (Join-Path $script:RepoRoot $_) -Raw
        $src | Should -Match ([regex]::Escape('$env:KIVIGI_CONSOLE_LANGUAGE'))
        $src | Should -Match ([regex]::Escape('Initialize-Locale -Language $consoleLang'))
    }
}
