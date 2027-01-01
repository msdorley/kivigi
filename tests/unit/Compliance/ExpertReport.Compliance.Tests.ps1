#Requires -Version 5.1
<#
    Kivigi - the report a technician works from (v0.13)

    Locks what the first report from a French Windows showed: sentences that
    agreed with no number, measures that named no command, a verification
    command that could never succeed, a registered work account read as a
    joined machine, and a rule counted as a finding with nothing to do.
    Every machine and share named here is fictional.
#>

BeforeAll {
    $script:TestsRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:RepoRoot  = Split-Path $script:TestsRoot -Parent
    $script:Poc       = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'
    $script:Sample    = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\report-data.sample.json'
    . (Join-Path $script:TestsRoot 'Get-EvaluatorSource.ps1')
    . ([scriptblock]::Create((Get-EvaluatorSource -ScriptPath (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'))))

    function Import-ScriptFunction {
        param([string]$Path, [string[]]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $defs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
        return (@($defs | Where-Object { $Name -contains $_.Name } | ForEach-Object { $_.Extent.Text }) -join "`n")
    }
    . ([scriptblock]::Create((Import-ScriptFunction $script:Poc @('Format-Typography', 'Get-Lines', 'Format-Invariant', 'Format-EffortTotal', 'Get-MeasureNode', 'Get-MeasureText', 'Set-CommandTargets'))))
    . ([scriptblock]::Create((Import-ScriptFunction (Join-Path $script:RepoRoot 'SCRIPTS\Core\Kivigi-Locale.psm1') @('Resolve-PluralForms'))))

    function New-Sec {
        param([object[]]$Rows)
        @{ Checks = @($Rows | ForEach-Object { @{ Category = $_[0]; Check = $_[1]; Value = $_[2]; Status = $_[3] } }) }
    }
    function Read-Anssi {
        param([string]$Lang)
        $p = Join-Path $script:RepoRoot "CONFIG\lang\$Lang.json"
        return (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json).report.anssi
    }
    function Invoke-Render {
        param([string]$Language)
        $out = Join-Path ([System.IO.Path]::GetTempPath()) ('kv-expert-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        & $script:Poc -DataFile $script:Sample -OutputDir $out -Language $Language -NoPdf -NoOpen *>&1 | Out-Null
        $h = Get-ChildItem -LiteralPath $out -Filter 'KVG-*.html' | Where-Object { $_.Name -notlike '*-guide.html' } | Select-Object -First 1
        return [PSCustomObject]@{ Dir = $out; File = $h; Html = [System.IO.File]::ReadAllText($h.FullName) }
    }
    # The commands of a page, one string each, a line per paragraph.
    function Get-PrintedCommand {
        param([string]$Html)
        foreach ($m in [regex]::Matches($Html, '(?s)<div class="tc">(.*?)</div>')) {
            $l = @([regex]::Matches($m.Groups[1].Value, '<p data-c="[^"]*">(.*?)</p>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) })
            $l -join "`n"
        }
    }
}

Describe 'Sentences agree with their numbers' -Tag 'Fast' {
    It '<Lang>: <N> gives <Form>' -ForEach @(
        @{ Lang = 'fr'; N = 0; Form = 'mesure' }, @{ Lang = 'fr'; N = 1; Form = 'mesure' }, @{ Lang = 'fr'; N = 2; Form = 'mesures' }
        @{ Lang = 'en'; N = 0; Form = 'mesures' }, @{ Lang = 'en'; N = 1; Form = 'mesure' }, @{ Lang = 'en'; N = '<b>1</b>'; Form = 'mesure' }
    ) {
        Resolve-PluralForms -Text '{count|mesure|mesures}' -Vars @{ count = $N } -Language $Lang | Should -Be $Form
    }
}

Describe 'French typography is set on the page, not in the bundles' -Tag 'Fast' {
    It 'curves apostrophes and keeps punctuation with its word' {
        $Language = 'fr'
        $nb = [string][char]0x00A0
        Format-Typography "l'essai : ok ?" | Should -BeExactly ('l' + [char]0x2019 + 'essai' + $nb + ': ok' + $nb + '?')
    }
    It 'leaves a command as typed' {
        $Language = 'fr'
        $m = [PSCustomObject]@{ cmd = "Get-Item 'C:\x' ; dir"; act = "l'acte" }
        Get-MeasureText $m 'cmd' | Should -BeExactly "Get-Item 'C:\x' ; dir"
        Get-MeasureText $m 'act' | Should -BeExactly ('l' + [char]0x2019 + 'acte')
    }
}

Describe 'Durations read as people write them' -Tag 'Fast' {
    It '<M> min is <T>' -ForEach @(
        @{ M = 45; T = '45 min' }, @{ M = 60; T = '1 h' }, @{ M = 150; T = '2 h 30' }, @{ M = 185; T = '3 h 05' }
        @{ M = 480; T = '1 j' }, @{ M = 2100; T = '4,5 j' }
    ) { Format-EffortTotal -Minutes $M -Language 'fr' | Should -Be $T }
}

Describe 'Every measure can be carried out' -Tag 'Fast' {
    BeforeAll {
        # Every token of a script, or an error if it does not parse.
        function Get-TokenText {
            param([string]$Code)
            $tok = $null; $err = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput($Code, [ref]$tok, [ref]$err)
            if (@($err).Count -gt 0) { throw "$($err[0].Message) in: $Code" }
            return (@($tok | Where-Object { "$($_.Kind)" -notin @('NewLine', 'EndOfInput') } | ForEach-Object { "$($_.Kind):$($_.Text)" }) -join ' ')
        }
    }
    It 'keys a measure by what was found, not only by its class' {
        $ms = (Read-Anssi 'fr').measures
        (Get-MeasureNode -Measures $ms -RuleId 'R42' -Class 'partial' -Key 'noInventory').act | Should -Be $ms.R42.noInventory.act
        (Get-MeasureNode -Measures $ms -RuleId 'R31' -Class 'defect' -Key '').act | Should -Be $ms.R31.defect.act
        (Get-MeasureNode -Measures $ms -RuleId 'R31' -Class 'defect' -Key 'unknown').act | Should -Be $ms.R31.defect.act
    }
    It 'every MeasureKey an evaluator sets exists in both bundles' {
        $src = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'))
        $hits = [regex]::Matches($src, "MeasureKey='(\w+)'; Detail=\(T 'report\.anssi\.rules\.(R\d+)\.")
        $hits.Count | Should -BeGreaterThan 5
        foreach ($lang in @('fr', 'en')) {
            $ms = (Read-Anssi $lang).measures
            foreach ($h in $hits) { "$($ms.($h.Groups[2].Value).($h.Groups[1].Value).act)" | Should -Not -BeNullOrEmpty -Because "$lang $($h.Value)" }
        }
    }
    It 'every measure for a defect says how to check the result, and commands are the same in both languages' {
        $fr = (Read-Anssi 'fr').measures; $en = (Read-Anssi 'en').measures
        foreach ($p in $fr.PSObject.Properties) {
            if ($p.Name -eq 'generic' -or @($p.Value.PSObject.Properties.Name) -notcontains 'defect') { continue }
            "$($p.Value.defect.chk)" | Should -Not -BeNullOrEmpty -Because "$($p.Name) needs a check"
        }
        # Only what the technician reads is translated: the question, and why it stopped.
        $ask = '(?:Read-Host|throw|Write-Warning) (?:''[^'']*''|"[^"]*")'
        foreach ($p in $fr.PSObject.Properties) {
            foreach ($v in $p.Value.PSObject.Properties) {
                if ($v.Value -isnot [PSCustomObject]) { continue }
                foreach ($k in @('see', 'cmd', 'undo')) {
                    "$($en.($p.Name).($v.Name).$k)" -replace $ask, 'TEXT' | Should -Be ("$($v.Value.$k)" -replace $ask, 'TEXT') -Because "$($p.Name).$($v.Name).$k"
                }
            }
        }
    }
    It 'every command survives a paste that loses its line breaks' {
        # A PDF reader can copy five lines as one. The commands then have to mean
        # the same thing: same tokens, no parse error, and no line so long that
        # the page itself breaks it.
        $n = 0
        foreach ($lang in @('fr', 'en')) {
            foreach ($rule in (Read-Anssi $lang).measures.PSObject.Properties) {
                foreach ($v in $rule.Value.PSObject.Properties) {
                    if ($v.Value -isnot [PSCustomObject]) { continue }
                    foreach ($k in @('see', 'cmd', 'undo')) {
                        if (-not $v.Value.$k) { continue }
                        $n++
                        $why  = "$lang $($rule.Name).$($v.Name).$k"
                        $code = "$($v.Value.$k)".Replace('{targets}', "'A', 'B'")
                        $code | Should -Not -Match '<[^>]+>' -Because "$why must not carry a placeholder to replace by hand"
                        foreach ($l in ($code -split "`n")) { $l.Length | Should -BeLessOrEqual 84 -Because $why }
                        Get-TokenText $code | Should -Be (Get-TokenText (($code -split "`n" | ForEach-Object { $_.Trim() }) -join '')) -Because $why
                    }
                }
            }
        }
        $n | Should -BeGreaterThan 60
    }
    It 'Inspect only reads' {
        foreach ($rule in (Read-Anssi 'fr').measures.PSObject.Properties) {
            foreach ($v in $rule.Value.PSObject.Properties) {
                if ($v.Value -isnot [PSCustomObject]) { continue }
                "$($v.Value.see)" | Should -Not -Match '\b(Set|Remove|Disable|Enable|Add|New|Grant|Revoke|Clear|Stop)-|reg add|/set\b|/delete|/minpwlen' -Because "$($rule.Name).$($v.Name)"
            }
        }
    }
    It 'every measure with a command has a card: its texts in both languages, its picture, and a way back' {
        $data = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'CONFIG\command-cards.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $icons = @($data.icons.PSObject.Properties.Name)
        $n = 0
        foreach ($lang in @('fr', 'en')) {
            foreach ($rule in (Read-Anssi $lang).measures.PSObject.Properties) {
                foreach ($v in $rule.Value.PSObject.Properties) {
                    if ($v.Value -isnot [PSCustomObject] -or -not $v.Value.cmd) { continue }
                    $n++
                    $id = "$($rule.Name).$($v.Name)"
                    foreach ($k in @('t', 's2', 'b', 'g', 'rev')) { "$($v.Value.card.$k)" | Should -Not -BeNullOrEmpty -Because "$lang $id card.$k" }
                    "$($v.Value.undo)$($v.Value.card.un)" | Should -Not -BeNullOrEmpty -Because "$lang $id says how to go back, or that it cannot"
                    $c = $data.cards.$id
                    $c | Should -Not -BeNullOrEmpty -Because "$id needs its picture"
                    foreach ($i in @($c.icon) + @($c.before) + @($c.after)) { if ($i) { $icons | Should -Contain $i -Because $id } }
                }
            }
        }
        $n | Should -BeGreaterThan 30
        foreach ($p in $data.rules.PSObject.Properties) { $icons | Should -Contain $p.Value }
    }
    It 'names the shares in the command, as text that cannot run' {
        $m = [PSCustomObject]@{ act = 'a'; cmd = 'foreach ($s in {targets}) { $s }' }
        $odd = "L'atelier" + [char]0x2019 + '$(throw)'
        $c = (Set-CommandTargets $m @('Compta', $odd)).cmd
        @(& ([scriptblock]::Create($c))) | Should -Be @('Compta', $odd)
        $m.cmd | Should -Match 'targets'
        (Set-CommandTargets $m @()).cmd | Should -Match 'Read-Host'
        $many = (Set-CommandTargets $m @(1..20 | ForEach-Object { "Partage numero $_" })).cmd
        foreach ($l in ($many -split "`n")) { $l.Length | Should -BeLessOrEqual 84 }
        @(& ([scriptblock]::Create(($many -replace "`n\s*", '')))).Count | Should -Be 20
    }
    It 'R9: never removes Everyone from a share unless the group got its access' {
        $code = "$((Read-Anssi 'fr').measures.R9.defect.cmd)".Replace('{targets}', "'Absent', 'A', 'Vide', 'Refus', 'Fini', 'B'")
        # The account name comes from Windows; everything else is the real command.
        $code = '$t = "Everyone";' + $code.Substring($code.IndexOf('$o ='))
        $script:Revoked = @(); $script:Asked = @(); $script:Said = @()
        function Read-Host { param($Prompt) $script:Asked += $Prompt; if ($Prompt -match 'Vide') { '' } elseif ($Prompt -match 'Refus') { 'inconnu' } else { 'GG_Compta' } }
        function Write-Warning { param($Message) $script:Said += "$Message" }
        function Get-SmbShare { [CmdletBinding()] param($Name) if ($Name -eq 'Absent') { Write-Error 'not found' } else { $Name } }
        function Get-SmbShareAccess { [CmdletBinding()] param($Name) if ($Name -ne 'Fini') { [PSCustomObject]@{ AccountName = 'Everyone'; AccessRight = 'Full' } } }
        function Grant-SmbShareAccess {
            [CmdletBinding()] param($Name, $AccountName, $AccessRight, [switch]$Force)
            if ($AccountName -eq 'inconnu') { Write-Error 'no such account'; return }
            $AccessRight | Should -Be 'Change'
            [PSCustomObject]@{ Name = $Name }
        }
        function Revoke-SmbShareAccess { [CmdletBinding()] param($Name, $AccountName, [switch]$Force) $script:Revoked += "$Name/$AccountName" }
        $err = @(. ([scriptblock]::Create($code)) 2>&1 | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $err.Count | Should -Be 0 -Because 'a missing share or an empty answer is a sentence, not a red error'
        $script:Revoked | Should -Be @('A/Everyone', 'B/Everyone')
        @($script:Asked).Count | Should -Be 4 -Because 'no group is asked for a share that needs none'
        @($script:Said | ForEach-Object { ($_ -split ' : ')[0] }) | Should -Be @('Absent', 'Vide', 'Refus', 'Fini')
    }
    It '<Id>: an empty answer changes nothing, and a refusal is one sentence' -ForEach @(
        @{ Id = 'R11'; Kind = 'partial' }, @{ Id = 'R17'; Kind = 'gap' }, @{ Id = 'R29'; Kind = 'gap' }
    ) {
        foreach ($lang in @('fr', 'en')) {
            $code = [scriptblock]::Create("$((Read-Anssi $lang).measures.$Id.$Kind.cmd)")
            $script:Changed = 0; $script:Said = @(); $script:Answer = ''
            function Read-Host { param($Prompt) $script:Answer }
            function Write-Warning { param($Message) $script:Said += "$Message" }
            function cmdkey { $script:Changed++ }
            function Set-NetFirewallRule { [CmdletBinding()] param($DisplayName, $RemoteAddress) $script:Changed++; Write-Error 'refused' }
            function Remove-LocalGroupMember { [CmdletBinding()] param($SID, $Member) $script:Changed++; Write-Error 'refused' }
            @(. $code 2>&1).Count | Should -Be 0
            $script:Changed | Should -Be 0
            @($script:Said).Count | Should -Be 1
            $script:Answer = 'x'
            @(. $code 2>&1).Count | Should -Be 0
            $script:Changed | Should -Be 1
        }
    }
    # Creates and removes a share: only on the throwaway machine of the CI.
    It 'R9: on a real share, gives the group its access and removes Everyone' -Skip:(-not $env:GITHUB_ACTIONS) {
        $name = 'KvTest' + [guid]::NewGuid().ToString('N').Substring(0, 6)
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) $name
        $all = ([Security.Principal.SecurityIdentifier]'S-1-1-0').Translate([Security.Principal.NTAccount]).Value
        $script:Group = ([Security.Principal.SecurityIdentifier]'S-1-5-32-545').Translate([Security.Principal.NTAccount]).Value
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        New-SmbShare -Name $name -Path $dir -FullAccess $all | Out-Null
        try {
            $code = [scriptblock]::Create("$((Read-Anssi 'fr').measures.R9.defect.cmd)".Replace('{targets}', "'KvAbsent', '$name'"))
            $script:Said = @()
            function Read-Host { param($Prompt) $script:Group }
            function Write-Warning { param($Message) $script:Said += "$Message" }
            $script:Group = 'KvNoSuchGroup'
            @(. $code 2>&1 | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }).Count | Should -Be 0
            @($script:Said).Count | Should -Be 2
            @(Get-SmbShareAccess $name | Where-Object AccountName -eq $all).Count | Should -Be 1 -Because 'an unknown group changes nothing'
            $script:Group = ([Security.Principal.SecurityIdentifier]'S-1-5-32-545').Translate([Security.Principal.NTAccount]).Value
            $script:Said = @()
            . $code | Out-Null
            @($script:Said).Count | Should -Be 1 -Because 'only the absent share is reported'
            $left = @(Get-SmbShareAccess $name)
            @($left | Where-Object AccountName -eq $all).Count | Should -Be 0
            "$(($left | Where-Object AccountName -eq $script:Group).AccessRight)" | Should -Be 'Change'
        } finally {
            Remove-SmbShare -Name $name -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    It 'every command that asks for something says what happens without an answer' {
        foreach ($rule in (Read-Anssi 'fr').measures.PSObject.Properties) {
            foreach ($v in $rule.Value.PSObject.Properties) {
                if ($v.Value -isnot [PSCustomObject] -or "$($v.Value.cmd)" -notmatch 'Read-Host') { continue }
                "$($v.Value.cmd)" | Should -Match 'Write-Warning' -Because "$($rule.Name).$($v.Name)"
            }
        }
    }
}

Describe 'Verdicts follow what was read' -Tag 'Fast' {
    It 'R7: a registered work account is not a joined machine' {
        $s = New-Sec @(, @('Identity', 'Directory Join Status', 'Azure AD: No | Domain: No | Workplace: Yes', 'Info'))
        $r = Get-R7 -Sec $s
        $r.Status | Should -Be 'pv'
        $r.FindingClass | Should -Be 'gap'
        $r.MeasureKey | Should -Be 'notJoined'
    }
    It 'R9: names the shares open to everyone' {
        $r = Get-R9 -Sec (New-Sec @(, @('Surface', 'Shared Folders', 'Shares=2; Everyone=1; Open=Demo:Change', 'Warning')))
        $r.FindingClass | Should -Be 'defect'
        $r.Detail | Should -Match 'Demo'
    }
    It 'R9: still reads a log that only carries the count' {
        (Get-R9 -Sec (New-Sec @(, @('Surface', 'Shared Folders', 'Shares=2; Everyone=1', 'Warning')))).FindingClass | Should -Be 'defect'
    }
    It 'R21: does not call protocols clean while SMBv1 is unread' {
        $r = Get-R21 -Sec (New-Sec @(@('Surface', 'SMBv1 Protocol', 'Cannot query', 'Undetermined'), @('Surface', 'Legacy Protocols', 'TLS10=Default; TLS11=Default; LLMNR=Off; NetBIOS=Off; NTLMv1=Off', 'Pass')))
        $r.Status | Should -Be 'pv'
        $r.MeasureKey | Should -Be 'smbUnread'
    }
}

Describe 'Line estimate breaks at words' -Tag 'Fast' {
    # Widths are the advance widths of Inter, in em, so the estimate follows
    # the letters and not their number.
    BeforeAll {
        $src = [System.IO.File]::ReadAllText($script:Poc)
        $m = [regex]::Match($src, '(?s)\$script:Adv\s*=\s.*?\n\)[^\r\n]*')
        . ([scriptblock]::Create($m.Value))
        . ([scriptblock]::Create((Import-ScriptFunction $script:Poc @('Get-TextEm', 'Get-Lines'))))
    }
    It 'knows that letters differ in width' {
        (Get-TextEm 'mmmm') | Should -BeGreaterThan (2 * (Get-TextEm 'iiii'))
    }
    It 'counts what a browser would' {
        $w = Get-TextEm 'aaaa bbbb'
        Get-Lines -Text 'aaaa bbbb cccc' -Cpl ($w + 0.05) | Should -Be 2
        Get-Lines -Text '<b>aaaa</b> bbbb' -Cpl ($w + 0.05) | Should -Be 1
        Get-Lines -Text 'aaaa bbbb' -Cpl ($w - 0.05) | Should -Be 2
        Get-Lines -Text ('a' * 20) -Cpl ((Get-TextEm ('a' * 9)) + 0.05) | Should -Be 3
        Get-Lines -Text '' -Cpl 9 | Should -Be 0
    }
}

Describe 'Plain marks for the text file' -Tag 'Fast' {
    BeforeAll { . ([scriptblock]::Create((Import-ScriptFunction $script:Poc @('ConvertTo-PlainMarks')))) }
    It 'replaces the characters an editor frames, and keeps the accents' {
        $nb = [string][char]0x00A0
        $in = [string][char]0x00AB + $nb + 'l' + [char]0x2019 + [char]0x00E9 + 'tat' + $nb + [char]0x00BB + $nb + ': ok' + [char]0x2026
        ConvertTo-PlainMarks $in | Should -BeExactly ('"l' + "'" + [char]0x00E9 + 'tat" : ok...')
    }
}

Describe 'The command guide' -Tag 'Slow' {
    BeforeAll {
        $script:G = Invoke-Render 'en'
        $script:GuideFile = @(Get-ChildItem -LiteralPath $script:G.Dir -Filter 'KVG-*-guide.html')
        $script:Guide = [System.IO.File]::ReadAllText($script:GuideFile[0].FullName)
        $script:GuideBody = $script:Guide -replace '(?s)<style>.*?</style>|<script>.*?</script>', ''
    }
    AfterAll { Remove-Item -LiteralPath $script:G.Dir -Recurse -Force -ErrorAction SilentlyContinue }

    It 'is written next to the report, which names it' {
        $script:GuideFile.Count | Should -Be 1
        $script:G.Html | Should -Match ([regex]::Escape(($script:GuideFile[0].BaseName + '.pdf')))
    }
    It 'leaves no token, plural form or empty title' {
        $script:Guide | Should -Not -Match '\{\{|\{\w+\|'
        ($script:GuideBody -replace '(?s)<div class="tc">.*?</div>', '') | Should -Not -Match '\{[a-z]\w*\}'
        $script:GuideBody | Should -Not -Match '<h[1-4][^>]*>\s*</h'
    }
    It 'carries the commands of the report that change something, word for word' {
        $inReport = @(Get-PrintedCommand $script:G.Html)
        $cmds = @(Get-PrintedCommand $script:Guide)
        $cmds.Count | Should -BeGreaterThan 10
        foreach ($c in $cmds) { $inReport | Should -Contain $c }
        foreach ($m in [regex]::Matches($script:Guide, '(?s)<div class="tc">(.*?)</div>')) {
            $m.Groups[1].Value | Should -Match '^(<p data-c="[a-z0-9: ]*">[^<]+</p>)+$'
        }
    }
    It 'gives one box to tick to each card, and links that lead somewhere' {
        $cards = @([regex]::Matches($script:GuideBody, 'id="(c\d\d)"') | ForEach-Object { $_.Groups[1].Value })
        $cards.Count | Should -BeGreaterThan 3
        [regex]::Matches($script:GuideBody, '<input type="checkbox"').Count | Should -Be $cards.Count
        foreach ($r in [regex]::Matches($script:GuideBody, 'href="#([^"]+)"')) { $script:GuideBody | Should -Match ('id="' + $r.Groups[1].Value + '"') }
    }
    It 'loads nothing from outside, and allows only its own script' {
        $script:Guide | Should -Not -Match '(?i)(src|href)="(https?:)?//'
        $js = [regex]::Match($script:Guide, '(?s)<script>(.*?)</script>').Groups[1].Value
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $h = [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($js)))
        $script:Guide.Contains("'sha256-$h'") | Should -BeTrue
    }
    It 'says on a sample that nothing is to be run' {
        $script:Guide | Should -Match ([regex]::Escape((Read-Anssi 'en').terminal.shellSample))
        $script:Guide | Should -Match ([regex]::Escape((Read-Anssi 'en').classification.sample))
    }
}

Describe 'The rendered report' -Tag 'Slow' {
    BeforeAll { $script:F = Invoke-Render 'fr' }
    AfterAll  { Remove-Item -LiteralPath $script:F.Dir -Recurse -Force -ErrorAction SilentlyContinue }

    It 'leaves no plural form or token unresolved' {
        $script:F.Html | Should -Not -Match '\{\w+\|'
        $script:F.Html | Should -Not -Match '\{\{'
        ($script:F.Html -replace '(?s)<style>.*?</style>|<script>.*?</script>|<div class="tc">.*?</div>', '') | Should -Not -Match '\{[a-z]\w+\}'
    }
    It 'prints a verification command that answers True, and False once the file changed' {
        $v = @(Get-PrintedCommand $script:F.Html | Where-Object { $_.StartsWith('& { $e') })
        $v.Count | Should -Be 1
        $code = [scriptblock]::Create($v[0])
        Push-Location -LiteralPath $script:F.Dir
        try {
            & $code | Should -BeTrue
            $bytes = [System.IO.File]::ReadAllBytes($script:F.File.FullName)
            $bytes[$bytes.Length - 12] = $bytes[$bytes.Length - 12] -bxor 1
            [System.IO.File]::WriteAllBytes($script:F.File.FullName, $bytes)
            & $code | Should -BeFalse
        } finally { Pop-Location }
    }
    It 'says on every command of a sample that it is not to be run, and never on a real machine' {
        $label = (Read-Anssi 'fr').terminal.shellSample
        ([regex]::Matches($script:F.Html, [regex]::Escape($label))).Count | Should -BeGreaterThan 5
        $script:F.Html | Should -Match ([regex]::Escape((Read-Anssi 'fr').classification.sample))
        $src = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'))
        $rx = [regex]::Match($src, "Machine\.Serial\)`" -match '([^']+)'").Groups[1].Value
        $rx | Should -Not -BeNullOrEmpty
        foreach ($s in @('DEMOSN0000000004', 'SAMPLE0000000000000000')) { $s | Should -Match $rx }
        foreach ($s in @('', '5CD1234ABC', 'DEMO', 'XDEMOSN001', 'Unknown')) { $s | Should -Not -Match $rx }
    }
    It 'links every task of the plan to a finding that exists' {
        $refs = @([regex]::Matches($script:F.Html, 'href="#(f\d\d)"') | ForEach-Object { $_.Groups[1].Value })
        $refs.Count | Should -BeGreaterThan 0
        foreach ($r in $refs) { $script:F.Html | Should -Match ('id="' + $r + '"') }
    }
    It 'keeps an anchor for every rule in scope' {
        ([regex]::Matches($script:F.Html, '<tr id="R\d+">')).Count | Should -BeGreaterThan 20
    }
    It 'draws the mark in the seal colour' {
        $script:F.Html | Should -Match '<rect width="32" height="32" rx="7" fill="#17365D"/>'
        $script:F.Html | Should -Not -Match '\{(on|seal|size)\}'
    }
    It 'draws the mark, the ring of the 42 rules the cover and the icons, and nothing else' {
        # A pattern drawn from the fingerprint was taken for a second logo.
        $svg = @([regex]::Matches($script:F.Html, '(?s)<svg ([^>]*)>(.*?)</svg>'))
        $svg.Count | Should -BeGreaterThan 2
        @($svg | Where-Object { $_.Groups[1].Value -match 'class="ring"' }).Count | Should -Be 2
        @($svg | Where-Object { $_.Groups[1].Value -match 'class="cvg"' }).Count | Should -Be 1
        @($svg | Where-Object { $_.Groups[1].Value -notmatch 'class="(ring|cvg|ic|seal)"' -and $_.Groups[2].Value -notmatch '^\s*<rect width="32" height="32" rx="7"' }).Count | Should -Be 0
    }
    It 'closes the ring: its arcs add up to the whole' {
        $r = [regex]::Match($script:F.Html, '(?s)<svg class="ring".*?</svg>').Value
        $arc = @([regex]::Matches($r, 'stroke-dasharray="([\d.]+) ([\d.]+)" stroke-dashoffset="(-?[\d.]+)"'))
        $arc.Count | Should -BeGreaterThan 1
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $ink = 0.0
        foreach ($a in $arc) { $ink += [double]::Parse($a.Groups[1].Value, $inv) + 1.6 }
        [math]::Abs($ink - 2 * [math]::PI * 42) | Should -BeLessThan 0.1
    }
    It 'shows four figures that add up to 42, the same everywhere' {
        $sets = @([regex]::Matches($script:F.Html, '<div class="fig"><div class="df">.*?<b>(\d+).*?<div class="pv">.*?<b>(\d+).*?<div class="cv">.*?<b>(\d+).*?<div class="hp">.*?<b>(\d+)'))
        $sets.Count | Should -Be 3
        $vals = @($sets | ForEach-Object { "$($_.Groups[1].Value),$($_.Groups[2].Value),$($_.Groups[3].Value),$($_.Groups[4].Value)" } | Sort-Object -Unique)
        $vals.Count | Should -Be 1
        $sum = 0
        foreach ($n in $vals[0].Split(',')) { $sum += [int]$n }
        $sum | Should -Be 42
    }
    It 'embeds the fonts it names and no other family' {
        $fam = @([regex]::Matches($script:F.Html, "font-family:'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        ($fam -join ',') | Should -Be 'Inter,JetBrains Mono'
    }
    It 'prints commands that still parse once their line breaks are gone' {
        $pre = @(Get-PrintedCommand $script:F.Html)
        $pre.Count | Should -BeGreaterThan 10
        foreach ($p in $pre) {
            $err = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput(($p -replace "\r?\n\s*", ''), [ref]$null, [ref]$err)
            @($err).Count | Should -Be 0 -Because $p
            $p | Should -Not -Match '\{targets\}|<[a-z]+>'
        }
    }
    It 'gives each line of a command a paragraph of its own, and a button to copy them all' {
        # Preformatted text becomes one run in the PDF: a reader then copies five
        # lines as one.
        $script:F.Html | Should -Not -Match '<pre'
        $box = [regex]::Matches($script:F.Html, '<div class="tc">').Count
        [regex]::Matches($script:F.Html, '<button type="button" data-ok="[^"]+">').Count | Should -Be $box
        @(Get-PrintedCommand $script:F.Html | Where-Object { $_.Contains("`n") }).Count | Should -BeGreaterThan 3
    }
    It 'puts nothing but text inside a line of a command' {
        # A coloured word is a piece of its own in the PDF, and a reader breaks the
        # line at every piece: "reg add ... /f" was pasted as nine lines.
        foreach ($m in [regex]::Matches($script:F.Html, '(?s)<div class="tc">(.*?)</div>')) {
            $m.Groups[1].Value | Should -Match '^(<p data-c="[a-z0-9: ]*">[^<]+</p>)+$'
        }
        $style = [regex]::Match($script:F.Html, '(?s)<style>.*?</style>').Value
        ($style -replace '@media screen\{(::highlight\([a-z-]+\)\{[^}]*\})+\}', '') | Should -Not -Match '::highlight'
    }
    It 'prints the findings fingerprint as one text, under the seal' {
        $fp = @([regex]::Matches($script:F.Html, '<p class="dg">([0-9a-f]{64})</p>') | ForEach-Object { $_.Groups[1].Value })
        $fp.Count | Should -Be 2
        $fp[0] | Should -Be $fp[1]
        $script:F.Html | Should -Match ('<p class="f8">' + $fp[0].Substring(0, 8) + '</p>')
        $script:F.Html | Should -Match '<div class="fpv">.*?<p class="dg">'
    }
    It 'draws one segment of the seal for each rule, in the colour of its state' {
        $seal = [regex]::Match($script:F.Html, '(?s)<svg class="seal".*?</svg>').Value
        $seg = @([regex]::Matches($seal, '<path class="(df|pv|cv|hp)"') | ForEach-Object { $_.Groups[1].Value })
        $seg.Count | Should -Be 42
        $fig = [regex]::Match($script:F.Html, '<div class="fig"><div class="df">.*?<b>(\d+).*?<div class="pv">.*?<b>(\d+).*?<div class="cv">.*?<b>(\d+).*?<div class="hp">.*?<b>(\d+)')
        $i = 1
        foreach ($k in @('df', 'pv', 'cv', 'hp')) { @($seg | Where-Object { $_ -eq $k }).Count | Should -Be ([int]$fig.Groups[$i].Value); $i++ }
    }
    It 'keeps the panel of the fingerprint flat: Acrobat drops drawings laid on a gradient' {
        $style = [regex]::Match($script:F.Html, '(?s)<style>.*?</style>').Value
        $rules = @([regex]::Matches($style, '(?m)^[^{}]*\.(fpp|fpt|fpx|fpv|sea|seal|dg|f8|fpk)\b[^{}]*\{[^}]*\}') | ForEach-Object { $_.Value })
        $rules.Count | Should -BeGreaterThan 5
        foreach ($r in $rules) { $r | Should -Not -Match 'gradient|opacity|rgba|filter|shadow' }
    }
    It 'writes the same commands to a text file that a paste can run whole' {
        $file = @(Get-ChildItem -LiteralPath $script:F.Dir -Filter 'KVG-*-commandes.txt')
        $file.Count | Should -Be 1
        $script:F.Html | Should -Match ([regex]::Escape($file[0].Name))
        $text = [System.IO.File]::ReadAllText($file[0].FullName)
        $text | Should -Not -Match '(?<!\r)\n'
        $all = $text -replace "`r", ''
        foreach ($c in (Get-PrintedCommand $script:F.Html)) { $all.Contains("`n$c`n") | Should -BeTrue -Because $c }
        $err = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$err)
        @($err).Count | Should -Be 0
    }
    It 'leaves no unresolved token on the page' {
        $script:F.Html | Should -Not -Match '\{\{[A-Za-z_:.]+\}\}'
    }
}

Describe 'States and colours of the report' -Tag 'Unit', 'Fast' {
    BeforeAll {
        . ([scriptblock]::Create((Import-ScriptFunction $script:Poc @('Get-StatusClass', 'Get-RuleState', 'ConvertTo-HtmlSafe', 'Get-CommandHtml', 'New-Block', 'Split-IntoPages', 'Format-Typography', 'Format-ReportDate'))))
        $kit = Join-Path (Split-Path $script:Poc -Parent) 'Kivigi-ReportKit.ps1'
        . ([scriptblock]::Create((Import-ScriptFunction $kit @('Get-Luminance', 'Get-Contrast', 'Get-OnColor', 'Get-Tone', 'Get-BrandTones'))))
    }
    It 'separates an observed defect from what remains to be completed' {
        Get-RuleState ([PSCustomObject]@{ Status = 'pv'; FindingClass = 'defect' }) | Should -Be 'df'
        Get-RuleState ([PSCustomObject]@{ Status = 'pv'; FindingClass = 'gap' })    | Should -Be 'pv'
        Get-RuleState ([PSCustomObject]@{ Status = 'cv'; FindingClass = 'defect' }) | Should -Be 'cv'
        Get-RuleState ([PSCustomObject]@{ Status = 'pv' })                          | Should -Be 'pv'
        Get-RuleState ([PSCustomObject]@{ Status = 'hp' })                          | Should -Be 'hp'
    }
    It 'writes in ink on a customer colour too light for white' {
        Get-OnColor '#17365D' | Should -Be '#FFFFFF'
        Get-OnColor '#F2C230' | Should -Be '#141C28'
    }
    It 'keeps text readable on every tone of <Seal>' -ForEach @(
        @{ Seal = '#17365D' }, @{ Seal = '#0078D4' }, @{ Seal = '#7A1F3D' }, @{ Seal = '#1F6F43' }, @{ Seal = '#000000' }, @{ Seal = '#555555' }, @{ Seal = '#F2C230' }
    ) {
        $t = Get-BrandTones $Seal
        foreach ($k in @('Hi', 'Mid', 'Deep')) {
            $t.$k | Should -Match '^#[0-9A-F]{6}$'
            Get-Contrast $t.On $t.$k | Should -BeGreaterOrEqual 4.5 -Because "text on $k"
            Get-Contrast $t.Accent $t.$k | Should -BeGreaterOrEqual 4.5 -Because "accent on $k"
        }
        Get-Contrast $t.Link '#FFFFFF' | Should -BeGreaterOrEqual 4.5
    }
    It 'colours a command without changing a character of it' {
        $cmd = "`$k = 'HKLM:\A & B';`nreg add `$k /v X /d 1 /f;`nif (`$k -like '<*>') {`n  Get-Item `$k -Force }"
        $h = Get-CommandHtml $cmd
        $h.Count | Should -Be 4
        [System.Net.WebUtility]::HtmlDecode((($h -join "`n") -replace '</?p[^>]*>', '')) | Should -BeExactly $cmd
        $h[0] | Should -Match '^<p data-c="v:0:2 o:3:4 s:5:18 '
        $h[1] | Should -Match '^<p data-c="c:0:3 v:8:10 p:11:13 '
        $h[3] | Should -Match 'c:2:10 '
    }
    It 'says again whose lines these are when a group crosses a page' {
        $script:WrapHead = @{}
        $items = @((New-Block -Html 'HEAD' -HeightMm 10 -Wrap 'w' -IsHead $true)) + @(1..5 | ForEach-Object { New-Block -Html "r$_" -HeightMm 30 -Wrap 'w' })
        $p = Split-IntoPages -Items $items -Budget 100
        @($p).Count | Should -Be 2
        @($p[1])[0].Html | Should -Be 'HEAD'
        $two = @((New-Block -Html 'top' -HeightMm 60), (New-Block -Html 'end' -HeightMm 60 -Again (New-Block -Html 'again' -HeightMm 9)))
        $p = Split-IntoPages -Items $two -Budget 100
        (@($p[1]) | ForEach-Object { $_.Html }) -join ',' | Should -Be 'again,end'
        $p = Split-IntoPages -Items $two -Budget 130
        (@($p[0]) | ForEach-Object { $_.Html }) -join ',' | Should -Be 'top,end'
    }
    It 'says that a group goes on when its rows run to the next page' {
        $script:WrapHead = @{}
        $items = @((New-Block -Html 'HEAD' -HeightMm 10 -Wrap 'w' -IsHead $true -NextHtml 'HEAD, suite')) + @(1..5 | ForEach-Object { New-Block -Html "r$_" -HeightMm 30 -Wrap 'w' })
        @((Split-IntoPages -Items $items -Budget 100)[1])[0].Html | Should -Be 'HEAD, suite'
    }
    It 'never leaves one row of a table alone on the next page' {
        $script:WrapHead = @{ w = 5.0 }
        $items = @(1..5 | ForEach-Object { New-Block -Html "r$_" -HeightMm 20 -Wrap 'w' })
        $p = Split-IntoPages -Items $items -Budget 90
        @($p).Count | Should -Be 2
        (@($p[1]) | ForEach-Object { $_.Html }) -join ',' | Should -Be 'r4,r5'
        (@($p[0]) | ForEach-Object { $_.Html }) -join ',' | Should -Be 'r1,r2,r3'
    }
    It 'names the month and curves the quotes in English, and leaves French figures alone' {
        $Language = 'en'
        Format-ReportDate '03/02/2026 10:00 (local time)' | Should -Be '3 February 2026 10:00 (local time)'
        Format-ReportDate '03/02/2026 10:00' 'MMM' | Should -Be '3 Feb 2026 10:00'
        Format-ReportDate '13 mai 2026' | Should -Be '13 mai 2026'
        Format-Typography 'the "Copy" button' | Should -Be ('the ' + [char]0x201C + 'Copy' + [char]0x201D + ' button')
        $Language = 'fr'
        Format-ReportDate '03/02/2026 10:00' | Should -Be '03/02/2026 10:00'
    }
}
