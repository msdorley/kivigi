#Requires -Version 5.1
<#
    Kivigi - workstation identity and the version of the report to share (v0.15)

    The full report names the domain the workstation belongs to. The anonymised
    one must hold no name at all, wherever it could hide: cover, findings,
    commands, provenance, attestation, PDF properties, file names.
    Every machine, person and organisation named here is fictional.
#>

BeforeAll {
    $script:TestsRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:RepoRoot  = Split-Path $script:TestsRoot -Parent
    $script:Poc       = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1'
    . (Join-Path $script:TestsRoot 'Get-EvaluatorSource.ps1')
    . ([scriptblock]::Create((Get-EvaluatorSource -ScriptPath (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'))))
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Kivigi-Anonymise.psm1') -Force -DisableNameChecking

    $script:HostName = 'PC-ZORGLUB07'
    # Everything that names somebody or something in the logs below.
    $script:Secrets = @('PC-ZORGLUB07', 'ZX81-4471', 'ad.boulangerie-quillfeather.fr', 'boulangerie-quillfeather', 'Quillfeather SARL', 'Odalys Trevanion', 'Perrin Vasseur-Lachlan',
        'Paie-Quillfeather', 'Devis2026', 'proxy.quillfeather.example', 'Tunnel Quillfeather', 'iPhone de Maelys', 'vpn.quillfeather.example', 's3cret', 'svcproxy', 'maelys.q')

    function New-LogFolder {
        param([string]$Root)
        $dir = Join-Path $Root 'LOGS'
        $null = New-Item -ItemType Directory -Path $dir -Force
        $checks = @{
            SecurityScan = @(
                @('Identity', 'Directory Join Status', 'Azure AD: Yes | Domain: Yes | Workplace: No', 'Info'),
                @('Identity', 'Domain Name', 'Domain=ad.boulangerie-quillfeather.fr; Tenant=Quillfeather SARL', 'Info'),
                @('Identity', 'Auto-Logon', 'ENABLED (user: maelys.q)', 'Fail'),
                @('Identity', 'Local Administrators', '4 member(s)', 'Warning'),
                @('Patching', 'OS Version', 'Microsoft Windows 11 Pro (build 26200)', 'Pass'),
                @('Surface', 'Shared Folders', 'Shares=3; Everyone=2; Open=Paie-Quillfeather:Full, Devis2026:Read', 'Warning'))
            PCHealth = @(
                @('Identity', 'System Identified', 'Fabrikam Modele 14 | SN: ZX81-4471', 'Pass'),
                @('Drivers', 'iPhone de Maelys', '6 years old', 'Warning'))
            NetRepair = @(
                @('IP Config', 'Ethernet', '192.0.2.10', 'Pass'),
                @('Proxy', 'WinINET Proxy', 'Proxy: http://svcproxy:s3cret@proxy.quillfeather.example:8080 | PAC: None', 'Info'),
                @('VPN', 'VPN - Tunnel Quillfeather', 'Connected | vpn.quillfeather.example', 'Pass'))
        }
        foreach ($e in $checks.Keys) {
            $rows = @($checks[$e] | ForEach-Object {
                if ($e -eq 'PCHealth') { @{ Category = $_[0]; Item = $_[1]; Detail = $_[2]; Status = $_[3]; Recommendation = '' } }
                else { @{ Category = $_[0]; Check = $_[1]; Value = $_[2]; Status = $_[3]; Detail = '' } } })
            $json = @{ Engine = $e; Hostname = $script:HostName; Checks = $rows } | ConvertTo-Json -Depth 5
            [System.IO.File]::WriteAllText((Join-Path $dir "${e}_$($script:HostName)_20260101_100000.json"), $json)
        }
    }
    function New-TempFolder {
        $d = Join-Path ([System.IO.Path]::GetTempPath()) ('kv anon ' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $null = New-Item -ItemType Directory -Path $d -Force
        return $d
    }
    # Fonts are base64: only what can be read counts.
    function Get-Readable { param([string]$Path) return ([regex]::Replace([System.IO.File]::ReadAllText($Path), 'data:[^"'')\s]+', '')) }
    function New-Net { param([string]$Cat, [string]$Name, [string]$Value) return @{ Checks = @(@{ Category = $Cat; Check = $Name; Value = $Value; Status = 'Info' }) } }
}

Describe 'What the collector keeps from the machine' -Tag 'Fast' {
    It 'removes network addresses and leaves versions, times and dates alone' {
        Hide-NetworkAddress 'a 10.1.2.3:8080, b 192.168.0.1.' | Should -Be 'a [IP]:8080, b [IP].'
        Hide-NetworkAddress 'x fe80::1c2d:3e4f%12 y [2001:db8::5]:3128' | Should -Be 'x [IP] y [IP]:3128'
        Hide-NetworkAddress 'm 00-1A-2B-3C-4D-5E n 00:1a:2b:3c:4d:5e' | Should -Be 'm [MAC] n [MAC]'
        foreach ($t in @('Windows 10.0.26200.1', '09:14:30', '02/04/2026 09:14', 'C:', 'WPA2')) { Hide-NetworkAddress $t | Should -Be $t }
    }
    It 'R22 prints the proxy without its address, account or password' {
        (Get-R22 -Net (New-Net 'Proxy' 'WinINET Proxy' 'Proxy: 10.4.5.6:8080 | PAC: None') -Sec $null).Detail | Should -Not -Match '10\.4'
        $r = Get-R22 -Net (New-Net 'Proxy' 'WinINET Proxy' 'Proxy: http://bob:pw9@prox.example:80 | PAC: None') -Sec $null
        $r.Detail | Should -Match 'prox\.example'
        $r.Detail | Should -Not -Match 'bob|pw9'
        $r.Private[0].Value | Should -Be 'http://prox.example:80'
        @((Get-R22 -Net (New-Net 'Proxy' 'WinINET Proxy' 'Proxy: Direct | PAC: None') -Sec $null).Private).Count | Should -Be 0
    }
    It '<File> drops the account and password of a proxy, however it is written' -TestCases @(
        @{ File = 'SCRIPTS\Compliance\Build-ANSSIData.ps1' }, @{ File = 'SCRIPTS\Network\Invoke-NetRepair.ps1' }) {
        param($File)
        $path = Join-Path (Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent) $File
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
        $def = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Hide-ProxyCredential' }, $true)
        . ([scriptblock]::Create($def.Extent.Text))
        Hide-ProxyCredential 'http://bob:pw9@prox.example:80' | Should -Be 'http://prox.example:80'
        Hide-ProxyCredential 'bob:p@w/9@prox.example:80' | Should -Be 'prox.example:80'
        Hide-ProxyCredential 'http=a:b@p1.example:80;https=http://c:d@p2.example:81' | Should -Be 'http=p1.example:80;https=http://p2.example:81'
        Hide-ProxyCredential 'Proxy Server(s) :  http://bob:pw9@prox.example:80 | Bypass List : *.example' | Should -Be 'Proxy Server(s) :  http://prox.example:80 | Bypass List : *.example'
        foreach ($t in @('None', 'prox.example:8080', 'http://prox.example/proxy.pac')) { Hide-ProxyCredential $t | Should -Be $t }
    }
    It 'Network Repair cleans every proxy setting before it writes one' {
        $path = Join-Path (Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent) 'SCRIPTS\Network\Invoke-NetRepair.ps1'
        $src = [System.IO.File]::ReadAllText($path)
        foreach ($s in @('$proxySrv = Hide-ProxyCredential $proxySrv', '$pac = Hide-ProxyCredential $pac', '$whS=Hide-ProxyCredential ')) {
            $src.Contains($s) | Should -BeTrue
        }
        $src.IndexOf('$proxySrv = Hide-ProxyCredential') | Should -BeLessThan $src.IndexOf('$pd2="Proxy:')
    }
    It 'R32 names the connection and not its server or address' {
        $r = Get-R32 -Net (New-Net 'VPN' 'VPN - Bureau' 'Connected | vpn.example | 10.9.8.7')
        $r.Status | Should -Be 'cv'
        $r.Detail | Should -Match 'Bureau'
        $r.Detail | Should -Not -Match 'vpn\.example|10\.9'
        $r.Private[0].Value | Should -Be 'Bureau'
    }
    It 'R9 lists the shares it names' {
        $r = Get-R9 -Sec (New-Net 'Surface' 'Shared Folders' 'Shares=2; Everyone=2; Open=Compta:Full, Compta-2026:Read')
        @($r.Private | ForEach-Object { $_.Value }) -join '|' | Should -Be 'Compta|Compta-2026'
    }
}

Describe 'Replacing names' -Tag 'Fast' {
    It 'replaces whole names, the longest first, and never a label it wrote' {
        $m = New-Object hashtable ([System.StringComparer]::Ordinal)
        $m['Compta'] = 'Partage 1'; $m['Compta-2026'] = 'Partage 2'; $m['Partage'] = 'Partage 3'; $m['C$'] = 'Partage 4'
        Set-NameLabels -Text 'Compta-2026, Compta (lecture), Partage, C$, Comptabilite' -Labels $m -MatchCase | Should -Be 'Partage 2, Partage 1 (lecture), Partage 3, Partage 4, Comptabilite'
    }
    It 'finds a name in the text, through a tag, an entity or a no-break space, and not in a font' {
        $nb = [string][char]0x00A0
        Find-IdentifierLeak -Text "x Odalys${nb}Trevanion y" -Names 'Odalys Trevanion' | Should -Be 'Odalys Trevanion'
        Find-IdentifierLeak -Text 'PC-<span>ZORG</span>' -Names 'PC-ZORG' | Should -Be 'PC-ZORG'
        Find-IdentifierLeak -Text '<b>Durand &amp; Fils</b>' -Names 'Durand & Fils' | Should -Be 'Durand & Fils'
        @(Find-IdentifierLeak -Text 'url(data:font/woff2;base64,AA/PCX/BB) PCXY' -Names 'PCX').Count | Should -Be 0
    }
    It 'gives each workstation its own letter and remembers it' {
        $f = Join-Path ([System.IO.Path]::GetTempPath()) ('kv-' + [guid]::NewGuid().ToString('N') + '.json')
        try {
            Get-ReportLetter -Path $f -Hostname 'PC1' -Serial 'S1' | Should -Be 'A'
            Get-ReportLetter -Path $f -Hostname 'PC2' -Serial 'S2' | Should -Be 'B'
            Get-ReportLetter -Path $f -Hostname 'pc1' -Serial 'S1' | Should -Be 'A'
            Get-ReportLetter -Path $f -Hostname 'PC1' -Serial 'S3' | Should -Be 'C'
            [System.IO.File]::WriteAllText($f, '{ broken')
            { Get-ReportLetter -Path $f -Hostname 'PC1' -Serial 'S1' } | Should -Throw
        } finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
    It 'refuses data that does not list its names' {
        $d = [PSCustomObject]@{ Report = [PSCustomObject]@{ Id = 'KVG-20260101-X-001' }; Machine = [PSCustomObject]@{ Hostname = 'X' }; ModuleDetails = @() }
        { ConvertTo-AnonymisedReport -Data $d -Letter 'A' -Texts ([PSCustomObject]@{ hidden = '-'; machine = 'W {letter}' }) } | Should -Throw '*before v0.15.0*'
    }
}

Describe 'The full report and the version to share' -Tag 'Slow' {
    BeforeAll {
        $script:Dir = New-TempFolder
        New-LogFolder -Root $script:Dir
        $script:DataFile = Join-Path $script:Dir 'report-data.json'
        $script:Log = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:RepoRoot 'SCRIPTS/Compliance/Build-ANSSIData.ps1') -LogsDir (Join-Path $script:Dir 'LOGS') -ComputerName $script:HostName -OutputFile $script:DataFile -Technician 'Odalys Trevanion' -CustomerContact 'Perrin Vasseur-Lachlan' -ClientOrganisation 'Quillfeather SARL' -Classification 'Interne Quillfeather SARL' 2>&1 | Out-String
        $script:D = Get-Content -LiteralPath $script:DataFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:Before = (Get-FileHash -LiteralPath $script:DataFile).Hash
        $script:Pages = @{}
        foreach ($lang in 'fr', 'en') {
            foreach ($anon in $false, $true) {
                $out = Join-Path $script:Dir "$lang-$anon"
                $a = @{ DataFile = $script:DataFile; OutputDir = $out; Language = $lang; NoPdf = $true; NoOpen = $true; Anonymize = $anon }
                & $script:Poc @a *>&1 | Out-String | ForEach-Object { $script:Log += $_ }
                $script:Pages["$lang-$anon"] = @(Get-ChildItem -LiteralPath $out -File)
            }
        }
    }
    AfterAll { Remove-Item -LiteralPath $script:Dir -Recurse -Force -ErrorAction SilentlyContinue }

    It 'keeps the domain and the organisation in the data' {
        $script:D.Machine.Domain | Should -Be 'ad.boulangerie-quillfeather.fr' -Because $script:Log
        $script:D.Machine.Tenant | Should -Be 'Quillfeather SARL'
    }
    It 'shows them on the cover of the full report' {
        foreach ($lang in 'fr', 'en') {
            $f = @($script:Pages["$lang-False"] | Where-Object { $_.Extension -eq '.html' -and $_.BaseName -notlike '*-guide' })[0]
            $cover = [regex]::Match([System.IO.File]::ReadAllText($f.FullName), '(?s)<dl class="tpmeta">.*?</dl>').Value -replace '<wbr>', ''
            foreach ($s in 'ad.boulangerie-quillfeather.fr', 'Quillfeather SARL', 'ZX81-4471', 'PC-ZORGLUB07') { $cover | Should -Match ([regex]::Escape($s)) }
        }
    }
    It 'never prints a password, an account or an address, even in the full report' {
        foreach ($f in $script:Pages['fr-False'] + $script:Pages['en-False']) {
            $t = Get-Readable $f.FullName
            foreach ($s in 's3cret', 'svcproxy', 'maelys.q', '192.0.2.10', 'vpn.quillfeather.example') { $t | Should -Not -Match ([regex]::Escape($s)) }
        }
    }
    It 'writes one file to share, whose name says nothing' {
        foreach ($lang in 'fr', 'en') {
            $n = @($script:Pages["$lang-True"] | ForEach-Object { $_.Name })
            $n.Count | Should -Be 1 -Because $script:Log
            $n[0] | Should -Match '^KVG-\d{8}-ANON-A-001\.html$'
        }
    }
    It 'leaves no name anywhere in it' {
        foreach ($f in $script:Pages['fr-True'] + $script:Pages['en-True']) {
            $raw = Get-Readable $f.FullName
            $seen = [System.Net.WebUtility]::HtmlDecode(($raw -replace '<[^>]+>', '')) -replace '\s+', ' '
            foreach ($s in $script:Secrets + @('Quillfeather', 'Zorglub', 'Maelys', 'Trevanion', 'Vasseur')) {
                $raw  | Should -Not -Match ([regex]::Escape($s))
                $seen | Should -Not -Match ([regex]::Escape($s))
            }
        }
    }
    It 'says which names were replaced, and asks for no signature' {
        $t = Get-Readable $script:Pages['fr-True'][0].FullName
        foreach ($s in 'Poste A', 'Partage 1', 'Partage 2', 'VPN 1', 'Serveur 1') { $t | Should -Match $s }
        $t | Should -Not -Match 'data-sig="1"'
        $t | Should -Not -Match 'id="sv"'
        (Get-Readable $script:Pages['en-True'][0].FullName) | Should -Match 'Workstation A'
    }
    It 'carries the same findings and the same fingerprint as the original' {
        $full = Get-Readable @($script:Pages['fr-False'] | Where-Object { $_.Extension -eq '.html' -and $_.BaseName -notlike '*-guide' })[0].FullName
        $anon = Get-Readable $script:Pages['fr-True'][0].FullName
        $anon | Should -Match "$($script:D.Report.VerdictDigest)"
        $rows = { param($h) @([regex]::Matches($h, '<tr id="(R\d+)">') | ForEach-Object { $_.Groups[1].Value }) -join ',' }
        (& $rows $anon) | Should -Be (& $rows $full)
    }
    It 'leaves the collected data as it was' {
        (Get-FileHash -LiteralPath $script:DataFile).Hash | Should -Be $script:Before
    }
    It 'writes nothing when a name would remain' {
        # A device the collector did not list: the model is kept, and holds it here.
        $d = Get-Content -LiteralPath $script:DataFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $d.TopFindings[0].Title.fr = 'x'
        foreach ($m in $d.ModuleDetails) { foreach ($r in $m.Rules) { if ($r.Id -eq 'R9') { $r.Name.fr = 'Dossier Paie-Quillfeather' } } }
        $bad = Join-Path $script:Dir 'bad.json'
        [System.IO.File]::WriteAllText($bad, ($d | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($true)))
        $out = Join-Path $script:Dir 'bad'
        { & $script:Poc -DataFile $bad -OutputDir $out -Language fr -NoPdf -NoOpen -Anonymize *>&1 | Out-Null } | Should -Throw '*not written*'
        @(Get-ChildItem -LiteralPath $out -File).Count | Should -Be 0
    }
}

Describe 'One command writes both versions' -Tag 'Slow' {
    BeforeAll {
        $script:Root = New-TempFolder
        foreach ($d in 'SCRIPTS', 'CONFIG') { Copy-Item -LiteralPath (Join-Path $script:RepoRoot $d) -Destination $script:Root -Recurse }
        New-LogFolder -Root $script:Root
        $script:OldName = $env:COMPUTERNAME
        $env:COMPUTERNAME = $script:HostName
        try {
            $script:Out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Root 'SCRIPTS/Compliance/Invoke-ANSSIReport.ps1') -Client 'Quillfeather SARL' -Language en -MaxAgeHours 8760 -Anonymize -NoPdf -NoOpen 2>&1 | Out-String
            $script:Code = $LASTEXITCODE
        } finally { if ($script:OldName) { $env:COMPUTERNAME = $script:OldName } else { Remove-Item Env:\COMPUTERNAME } }
    }
    AfterAll { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue }
    It 'puts the version to share in its own folder and keeps the list of names out of it' {
        $script:Code | Should -Be 0 -Because $script:Out
        $share = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'REPORTS/Anonymised') -File)
        $share.Count | Should -Be 1 -Because $script:Out
        $share[0].Name | Should -Match 'ANON-A'
        Test-Path -LiteralPath (Join-Path $script:Root 'REPORTS/report-labels.json') | Should -BeTrue
        @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'REPORTS') -Filter "KVG-*$($script:HostName)*.html" -File).Count | Should -BeGreaterThan 0
        $script:Out | Should -Match 'Do not send'
    }
}
