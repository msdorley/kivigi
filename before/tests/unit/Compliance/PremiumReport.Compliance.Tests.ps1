#Requires -Version 5.1
<#
    Kivigi - v0.11 premium ANSSI report

    Locks the corrections made after the first real-machine report
    (KVG-20261217): each one was a sentence the report printed that was
    false or misleading on that machine.

      - R31: one encrypted volume out of two read "no immediate action".
      - R32: a missing GlobalProtect client read "VPN client installed but
        inactive (Not installed)", and the Windows VPN connections listed
        after it were never read.
      - R21: "protocoles obsoletes" in the prose ranked an unassessed aspect
        as a defect found on the machine.
      - R34/R35: a verified rule with a leftover task ranked "prioritaire".
      - R36: the sentence ended in "..".
      - English probe values ("Prompt for consent", "0 stored credential(s)")
        reached the French report.

    And the additions: the posture verdict, shared actions counted once, the
    evolution block read from the scan history, and the Content-Security-
    Policy that lets the report run nothing but its own script.
#>

BeforeAll {
    $script:TestsRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:RepoRoot  = Split-Path $script:TestsRoot -Parent
    $script:Build     = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'
    $script:Poc       = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'
    $script:Sample    = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\report-data.sample.json'

    . (Join-Path $script:TestsRoot 'Get-EvaluatorSource.ps1')
    . ([scriptblock]::Create((Get-EvaluatorSource -ScriptPath $script:Build)))

    function New-Eng { param([object[]]$Checks = @()) @{ Checks = $Checks } }
    function New-Chk {
        param([string]$Category, [string]$Name, [string]$Value, [string]$Status = 'Pass')
        @{ Category = $Category; Check = $Name; Value = $Value; Status = $Status }
    }
    $script:NewEng = ${function:New-Eng}
    $script:NewChk = ${function:New-Chk}

    function Read-Bundle {
        param([string]$Lang)
        $raw = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot "CONFIG\lang\$Lang.json"))
        if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) { $raw = $raw.Substring(1) }
        return ($raw | ConvertFrom-Json)
    }

    function Invoke-Render {
        param([string]$DataFile = $script:Sample, [string]$Store = '', [string]$Language = 'fr')
        $out = Join-Path ([System.IO.Path]::GetTempPath()) ('fo-premium-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        $a = @{ DataFile = $DataFile; OutputDir = $out; Language = $Language; NoPdf = $true; NoOpen = $true }
        if ($Store) { $a['FleetStore'] = $Store }
        & $script:Poc @a *>&1 | Out-Null
        $h = Get-ChildItem -LiteralPath $out -Filter 'KVG-*.html' | Where-Object { $_.BaseName -notlike '*-guide' } | Select-Object -First 1
        return [PSCustomObject]@{ Dir = $out; Html = [System.IO.File]::ReadAllText($h.FullName) }
    }
}

Describe 'Evaluators state their finding class where the prose would mislead' -Tag 'Fast' {
    It 'R31: an unencrypted volume is a defect' {
        $e = & $script:NewEng @((& $script:NewChk 'Encryption' 'BitLocker C:' 'On' 'Pass'), (& $script:NewChk 'Encryption' 'BitLocker D:' 'Off' 'Fail'))
        $r = Get-R31 -Sec $e -Pch $null
        $r.Status | Should -Be 'pv'
        $r.FindingClass | Should -Be 'defect'
    }
    It 'R32: a client reported "Not installed" is no VPN at all' {
        $e = & $script:NewEng @((& $script:NewChk 'VPN' 'GlobalProtect' 'Not installed' 'Info'))
        $r = Get-R32 -Net $e
        $r.Status | Should -Be 'pv'
        $r.FindingClass | Should -Be 'gap'
        $r.Detail | Should -Not -Match 'Not installed'
    }
    It 'R32: a Windows VPN listed after a missing client is read' {
        $e = & $script:NewEng @((& $script:NewChk 'VPN' 'GlobalProtect' 'Not installed' 'Info'), (& $script:NewChk 'VPN' 'VPN - Bureau' 'Disconnected' 'Info'))
        $r = Get-R32 -Net $e
        $r.FindingClass | Should -Be 'partial'
        $r.Detail | Should -Match 'Bureau'
    }
    It 'R32: a connected tunnel anywhere in the list is cv' {
        $e = & $script:NewEng @((& $script:NewChk 'VPN' 'GlobalProtect' 'Not installed' 'Info'), (& $script:NewChk 'VPN' 'VPN - Bureau' 'Connected' 'Pass'))
        (Get-R32 -Net $e).Status | Should -Be 'cv'
    }
    It 'R32: a GlobalProtect adapter that is up with an address is an active tunnel' {
        $e = & $script:NewEng @((& $script:NewChk 'VPN' 'GlobalProtect (Ethernet 4)' 'Up | IP: 10.20.0.7 | Portal: vpn.example' 'Pass'))
        $r = Get-R32 -Net $e
        $r.Status | Should -Be 'cv'
        $r.Detail | Should -Not -Match '10\.20|vpn\.example'
    }
    It 'R32: <Value> is not an active tunnel' -TestCases @(
        @{ Value = 'Up | IP: None' }, @{ Value = 'Up | IP: 169.254.3.4 | Portal: vpn.example' },
        @{ Value = 'Disabled | IP: None' }, @{ Value = 'Disconnected | connected.example' }, @{ Value = 'Not Connected' }) {
        param($Value)
        $r = Get-R32 -Net (& $script:NewEng @((& $script:NewChk 'VPN' 'GlobalProtect (Ethernet 4)' $Value 'Info')))
        $r.Status | Should -Be 'pv'
        $r.FindingClass | Should -Be 'partial'
    }
    It 'R32: a failed probe is a blind spot' {
        $e = & $script:NewEng @((& $script:NewChk 'VPN' 'VPN' 'Error' 'Info'))
        (Get-R32 -Net $e).FindingClass | Should -Be 'blind'
    }
    It 'R21: SMBv1 absent leaves an aspect unassessed, not a defect' {
        (Get-R21 -Sec (& $script:NewEng @())).FindingClass | Should -Be 'blind'
        $e = & $script:NewEng @((& $script:NewChk 'Surface' 'SMBv1' 'Disabled' 'Pass'))
        (Get-R21 -Sec $e).FindingClass | Should -Be 'gap'
    }
    It 'R21: SMBv1 enabled is a defect' {
        $e = & $script:NewEng @((& $script:NewChk 'Surface' 'SMBv1' 'Enabled' 'Fail'))
        (Get-R21 -Sec $e).FindingClass | Should -Be 'defect'
    }
    It 'R36: the sentence ends with one full stop' {
        $e = & $script:NewEng @((& $script:NewChk 'WinSec' 'Logon Audit Policy' 'Minimal' 'Warning'))
        (Get-R36 -Sec $e).Detail | Should -Not -Match '\.\.$'
    }
}

Describe 'Probe values are translated before they reach the report' -Tag 'Fast' {
    It 'drops the UAC qualifier in parentheses when no bundle is loaded' {
        ConvertTo-ReportValue 'uac' 'Prompt for consent (non-Windows)' | Should -Be 'Prompt for consent'
    }
    It 'leaves an unknown value as it is' {
        ConvertTo-ReportValue 'storedCredentials' 'something else' | Should -Be 'something else'
    }
    It 'both bundles carry every value, verdict and evolution key' {
        foreach ($lang in @('fr', 'en')) {
            $a = (Read-Bundle $lang).report.anssi
            foreach ($k in @('noPrompt', 'secureDesktop', 'credentials', 'consent')) { "$($a.values.uac.$k)" | Should -Not -BeNullOrEmpty }
            "$($a.values.storedCredentials)" | Should -Match '\{count\}'
            foreach ($k in @('label', 'incomplete', 'defects', 'clear', 'incompleteBody', 'alsoDefects', 'defectsBody', 'clearBody')) { "$($a.summary.verdict.$k)" | Should -Not -BeNullOrEmpty }
            foreach ($k in @('title', 'first', 'lead', 'unchanged', 'resolved', 'improved', 'regressed', 'new', 'lostVisibility', 'gainedVisibility')) { "$($a.summary.evolution.$k)" | Should -Not -BeNullOrEmpty }
            "$($a.actionPlan.sameAs)" | Should -Match '\{rule\}'
            "$($a.measures.R31.defect.act)" | Should -Not -BeNullOrEmpty
            "$($a.measures.R32.gap.act)" | Should -Not -BeNullOrEmpty
            "$($a.measures.R32.partial.act)" | Should -Not -BeNullOrEmpty
        }
    }
    It 'the provenance lead no longer names a month' {
        (Read-Bundle 'fr').report.anssi.provenance.lead | Should -Not -Match '\bmai\b'
        (Read-Bundle 'en').report.anssi.provenance.lead | Should -Not -Match '\bMay\b'
    }
}

Describe 'Premium report rendering (v0.11)' -Tag 'Slow' {
    BeforeAll { $script:R = Invoke-Render }
    AfterAll  { Remove-Item -LiteralPath $script:R.Dir -Recurse -Force -ErrorAction SilentlyContinue }

    It 'carries a Content-Security-Policy that allows no remote resource' {
        $m = [regex]::Match($script:R.Html, '<meta http-equiv="Content-Security-Policy" content="([^"]+)">')
        $m.Success | Should -BeTrue
        $m.Groups[1].Value | Should -Match "default-src 'none'"
        $m.Groups[1].Value | Should -Match "connect-src 'none'"
        $m.Groups[1].Value | Should -Not -Match 'https?:'
        $script:R.Html | Should -Not -Match '\{\{CSP\}\}'
    }
    It 'allows its own inline script by hash, and only that one' {
        $csp = [regex]::Match($script:R.Html, "script-src ([^;]+);").Groups[1].Value
        $scripts = [regex]::Matches($script:R.Html, '<script>([\s\S]*?)</script>')
        $scripts.Count | Should -BeGreaterThan 0
        foreach ($s in $scripts) {
            $sha = [System.Security.Cryptography.SHA256]::Create()
            $h = [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($s.Groups[1].Value)))
            $csp | Should -Match ([regex]::Escape("'sha256-$h'"))
        }
        $csp | Should -Not -Match 'unsafe-inline'
    }
    It 'opens the summary with a verdict' {
        $script:R.Html | Should -Match '<div class="vd (incomplete|defects|clear)">'
    }
    It 'counts a shared action once and points the others to it' {
        $script:R.Html | Should -Match 'voir R\d+'
    }
    It 'omits the evolution block when there is no scan history' {
        $script:R.Html | Should -Not -Match 'class="evo"'
    }
}

Describe 'Evolution since the previous diagnostic (v0.11)' -Tag 'Slow' {
    BeforeAll {
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetStore.psm1') -Force -DisableNameChecking
        $script:Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('fo-evo-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:Tmp -Force | Out-Null
        $d = Read-ReportData -Path $script:Sample
        $d.Report.GeneratedAt = '2026-03-02T10:00:00+01:00'
        $d.Report.GeneratedAtHuman = '02/03/2026 10:00'
        foreach ($m in $d.ModuleDetails) { foreach ($r in $m.Rules) {
            if ($r.Id -eq 'R16') { $r.Status = 'pv'; $r.FindingClass = 'defect'; $r.Severity = 3 }
        } }
        $old = Join-Path $script:Tmp 'old.json'
        [System.IO.File]::WriteAllText($old, ($d | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
        $script:Store = Join-Path $script:Tmp 'Fleet'
        Add-FleetScan -Root $script:Store -Path $old | Out-Null
        Add-FleetScan -Root $script:Store -Path $script:Sample | Out-Null
        $script:E = Invoke-Render -Store $script:Store
    }
    AfterAll {
        Remove-Item -LiteralPath $script:E.Dir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    It 'names the previous diagnostic and the rule that was fixed' {
        $script:E.Html | Should -Match 'class="evo"'
        $script:E.Html | Should -Match '02/03/2026 10:00'
        $script:E.Html | Should -Match 'R16'
    }
    It 'does not compare the current scan with itself' {
        $script:E.Html | Should -Not -Match 'Premier diagnostic de ce poste'
    }
}

Describe 'Report files are restricted to their owner (v0.11)' -Tag 'Fast' {
    BeforeAll {
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Core\Utils.psm1') -Force -DisableNameChecking
        $script:OnWindows = ($env:OS -eq 'Windows_NT')
    }
    It 'reports skipped for a file that does not exist' {
        Protect-SensitiveFile -Path (Join-Path ([System.IO.Path]::GetTempPath()) 'fo-none.html') | Should -Be 'skipped'
    }
    It 'leaves only the owner, SYSTEM and Administrators, without inheritance' -Skip:($env:OS -ne 'Windows_NT') {
        $f = Join-Path ([System.IO.Path]::GetTempPath()) ('fo-acl-' + [guid]::NewGuid().ToString('N') + '.html')
        Set-Content -LiteralPath $f -Value 'x'
        try {
            $state = Protect-SensitiveFile -Path $f
            if ($state -eq 'unsupported') { Set-ItResult -Skipped -Because 'the temp folder is not on NTFS'; return }
            $state | Should -Be 'protected'
            $acl = Get-Acl -LiteralPath $f
            $acl.AreAccessRulesProtected | Should -BeTrue
            $sids = @($acl.Access | ForEach-Object { $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value } | Sort-Object -Unique)
            $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            $expected = @($me, 'S-1-5-18', 'S-1-5-32-544') | Sort-Object -Unique
            ($sids -join ',') | Should -Be ($expected -join ',')
        } finally {
            Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        }
    }
}
