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
    . ([scriptblock]::Create((Import-ScriptFunction $script:Poc @('Format-Typography', 'Get-Lines', 'Format-Invariant', 'Format-EffortTotal', 'Get-MeasureNode', 'Get-MeasureText'))))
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
        $h = Get-ChildItem -LiteralPath $out -Filter 'KVG-*.html' | Select-Object -First 1
        return [PSCustomObject]@{ Dir = $out; File = $h; Html = [System.IO.File]::ReadAllText($h.FullName) }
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
            "$($en.($p.Name).defect.cmd)" -replace '<[^>]*>', '' | Should -Be ("$($p.Value.defect.cmd)" -replace '<[^>]*>', '')
        }
    }
    It 'every PowerShell command parses' {
        foreach ($lang in @('fr', 'en')) {
            foreach ($rule in (Read-Anssi $lang).measures.PSObject.Properties) {
                foreach ($v in $rule.Value.PSObject.Properties) {
                    if ($v.Value -isnot [PSCustomObject] -or -not $v.Value.cmd) { continue }
                    $err = $null
                    [void][System.Management.Automation.Language.Parser]::ParseInput("$($v.Value.cmd)", [ref]$null, [ref]$err)
                    @($err).Count | Should -Be 0 -Because "$lang $($rule.Name).$($v.Name)"
                }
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
    It 'counts what a browser would' {
        Get-Lines -Text 'aaaa bbbb cccc' -Cpl 9 | Should -Be 2
        Get-Lines -Text 'aaaaaa bbbbbb' -Cpl 9 | Should -Be 2
        Get-Lines -Text '<b>aaaa</b> bbbb' -Cpl 9 | Should -Be 1
        Get-Lines -Text ('a' * 20) -Cpl 9 | Should -Be 3
        Get-Lines -Text '' -Cpl 9 | Should -Be 0
    }
}

Describe 'The rendered report' -Tag 'Slow' {
    BeforeAll { $script:F = Invoke-Render 'fr' }
    AfterAll  { Remove-Item -LiteralPath $script:F.Dir -Recurse -Force -ErrorAction SilentlyContinue }

    It 'leaves no plural form or token unresolved' {
        $script:F.Html | Should -Not -Match '\{\w+\|'
        $script:F.Html | Should -Not -Match '\{\{'
        ($script:F.Html -replace '(?s)<style>.*?</style>|<script>.*?</script>|<pre.*?</pre>', '') | Should -Not -Match '\{[a-z]\w+\}'
    }
    It 'prints a verification command that answers True, and False once the file changed' {
        $m = [regex]::Match($script:F.Html, '(?s)<pre class="cm">(&amp; .*?)</pre>')
        $m.Success | Should -BeTrue
        $code = [scriptblock]::Create([System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value))
        Push-Location -LiteralPath $script:F.Dir
        try {
            & $code | Should -BeTrue
            $bytes = [System.IO.File]::ReadAllBytes($script:F.File.FullName)
            $bytes[$bytes.Length - 12] = $bytes[$bytes.Length - 12] -bxor 1
            [System.IO.File]::WriteAllBytes($script:F.File.FullName, $bytes)
            & $code | Should -BeFalse
        } finally { Pop-Location }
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
        $script:F.Html | Should -Match '<rect width="26" height="26" rx="5\.6" fill="#7A2B2B"/>'
    }
}
