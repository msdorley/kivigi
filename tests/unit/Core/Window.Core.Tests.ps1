#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - The real window, opened on Windows and clicked through.

    The window runs in a process of its own (tests\Open-TestWindow.ps1), on a
    small copy of the stick with made-up scans. It starts no tool. Elsewhere
    than on Windows there is no such window, and these tests are skipped.
#>

BeforeDiscovery {
    $script:OnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
    # How Windows writes numbers: 0.43 in the United States, 0,43 in France.
    $script:Cultures = @(@{ Culture = 'en-US' }, @{ Culture = 'fr-FR' })
}

Describe 'The Kivigi window (Windows), numbers as in <Culture>' -Tag 'Slow' -Skip:(-not $script:OnWindows) -ForEach $script:Cultures {
    BeforeAll {
        $script:Culture = $Culture
        $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetStore.psm1') -DisableNameChecking
        $script:Stick = Join-Path ([System.IO.Path]::GetTempPath()) ('kv window ' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        foreach ($d in @('SCRIPTS\Core', 'SCRIPTS\Fleet', 'SCRIPTS\Templates', 'CONFIG', 'ASSETS\fonts')) {
            $null = New-Item -ItemType Directory -Path (Join-Path $script:Stick $d) -Force
            Copy-Item -Path (Join-Path $script:RepoRoot "$d\*") -Destination (Join-Path $script:Stick $d) -Recurse
        }
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'SCRIPTS\Kivigi-Launcher.ps1') -Destination (Join-Path $script:Stick 'SCRIPTS')
        $script:Reports = Join-Path $script:Stick 'REPORTS'
        # KIVIGI_WINDOW_PICTURES: a folder that receives a picture of each screen.
        $script:Pictures = "$env:KIVIGI_WINDOW_PICTURES"

        function Add-TestScan {
            param([string]$Client, [string]$Name, [string]$Serial, [int]$DaysAgo, [string]$Letters)
            $at = (Get-Date).Date.AddDays(-$DaysAgo).AddHours(10)
            $i = 0
            # What a scan in French writes for these rules.
            $said = @{
                10 = 'Politique locale insuffisante : longueur minimale de 0 caract\u00E8re, pas de verrouillage apr\u00E8s des \u00E9checs.'
                14 = "Socle incomplet. \u00C0 traiter : pare-feu inactif sur un profil, protection en temps r\u00E9el coup\u00E9e."
                17 = '2 profils de pare-feu sur 3 actifs. Le pare-feu doit \u00EAtre actif sur tous les profils.'
                36 = "Les \u00E9checs d'ouverture de session ne sont pas audit\u00E9s."
            }
            $rules = @(foreach ($c in $Letters.ToCharArray()) {
                $i++
                switch ("$c") { 'o' { @{ Id = "R$i"; Status = 'cv'; FindingClass = 'ok' } } 'd' { @{ Id = "R$i"; Status = 'pv'; FindingClass = 'defect'; Detail = ''; Meta = @{ fr = [regex]::Unescape("$($said[$i])"); en = "In English, rule $i." } } } 'p' { @{ Id = "R$i"; Status = 'pv'; FindingClass = 'gap' } } default { @{ Id = "R$i"; Status = 'hp'; FindingClass = 'hp' } } }
            })
            $id = "KVG-$($at.ToString('yyyyMMdd'))-$Name-001"
            $f = Join-Path $script:Stick 'scan.json'
            $from = [object[]]@(foreach ($x in @('SecurityScan', 'PCHealth', 'NetRepair')) { @{ File = "${x}_${Name}_$($at.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture))_095500.json" } })
            @{ Report = @{ Id = $id; GeneratedAt = $at.ToString('o'); Client = $Client; Sources = $from }; Machine = @{ Hostname = $Name; Serial = $Serial }; ModuleDetails = @(@{ Rules = $rules }) } |
                ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $f -Encoding UTF8
            $null = Add-FleetScan -Root (Join-Path $script:Reports (Get-FleetStoreFolderName -Client $Client)) -Path $f
            foreach ($e in @('.pdf', '.html', '-guide.pdf')) { Set-Content -LiteralPath (Join-Path $script:Reports "$id$e") -Value 'test' }
        }
        # The three scans of PC-VENTES-03 in the demo fleet of the dashboard.
        Add-TestScan 'Cabinet Exemple' 'PC-VENTES-03' 'SN-1' 42 '---po-pppoppoopop-popp------opop-ppo-o---p'
        Add-TestScan 'Cabinet Exemple' 'PC-VENTES-03' 'SN-1' 28 '---po-pppoppodpop-popp------opop-ppd-o---p'
        Add-TestScan 'Cabinet Exemple' 'PC-VENTES-03' 'SN-1' 14 '---po-pppdppodpod-popp------opop-ppd-o---p'
        Add-TestScan 'Cabinet Exemple' 'PC-COMPTA-01' 'SN-2' 2  '---po-pppdppodpod-popp------opop-ppd-o---p'
        Add-TestScan 'Cabinet Exemple' 'PC-DIRECTION' 'SN-3' 1  '---po-pppoppoopop-popp------opop-ppo-o---p'
        Add-TestScan 'Garage Exemple'  'PC-ATELIER-1' 'SN-4' 30 '---po-pppoppoopop-popp------opop-ppo-o---p'

        function Open-Window {
            param([string]$Steps, [string]$Language = 'en', [string]$Name = 'PC-VENTES-03', [string]$Serial = 'SN-1', [switch]$NotAdmin, [string]$Domain = '', [switch]$Live, [switch]$Desk, [string]$DataLock = '', [switch]$Faulty)
            $out = Join-Path $script:Stick 'notes.json'
            $log = Join-Path $script:Stick 'LOGS\window.log'
            foreach ($f in @($out, $log)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f } }
            $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:RepoRoot 'tests\Open-TestWindow.ps1'), '-Root', $script:Stick, '-Steps', $Steps, '-Out', $out, '-Language', $Language, '-Hostname', $Name, '-Serial', $Serial, '-Culture', $script:Culture)
            if ($NotAdmin) { $a += '-NotAdmin' }
            if ($Live) { $a += '-Live' }
            if ($Desk) { $a += '-Desk' }
            if ($DataLock) { $a += @('-DataLock', $DataLock) }
            if ($Domain) { $a += @('-Domain', $Domain) }
            if ($script:Pictures) { $a += @('-Pictures', $script:Pictures) }
            $ErrorActionPreference = 'Continue'
            $text = & powershell.exe $a 2>&1 | Out-String
            if (-not (Test-Path -LiteralPath $out)) { throw "The window wrote nothing. $text" }
            $n = Get-Content -LiteralPath $out -Raw -Encoding UTF8 | ConvertFrom-Json
            if (@($n.PSObject.Properties.Name) -contains 'error') { throw $n.error }
            # The window hides a fault from nobody: none is allowed here, on any page.
            if (-not $Faulty -and (Test-Path -LiteralPath $log)) { throw (Get-Content -LiteralPath $log -Raw -Encoding UTF8) }
            foreach ($p in $n.PSObject.Properties) { $p.Value.Culture | Should -Be $script:Culture }
            return $n
        }
        function Get-Words { param($Note) return (@($Note.Text) -join "`n") }
    }
    AfterAll { if ($script:Stick -and (Test-Path -LiteralPath $script:Stick)) { Remove-Item -LiteralPath $script:Stick -Recurse -Force -ErrorAction SilentlyContinue } }

    It 'shows a known PC in French: customer, figures, next step, past scans' {
        $n = Open-Window -Language 'fr' -Steps 'say:home|shot:1-accueil|why|say:why|shot:2-pourquoi|page:read|shot:3-diagnostiquer|page:fix|shot:4-corriger|page:prove|say:prove|shot:5-prouver|page:tools|say:tools|shot:6-outils|palette|type:disq|say:find|shot:7-chercher'
        $n.home.Head   | Should -Match '^PC-VENTES-03 recule depuis le '
        $n.home.Ring   | Should -Be '4'
        $n.home.Button | Should -Be 'tool:SCAN'
        Get-Words $n.home | Should -Match 'Cabinet Exemple'
        Get-Words $n.home | Should -Match '192\.168\.1\.43'
        Get-Words $n.why  | Should -Match '6\.  Sinon'
        Get-Words $n.prove | Should -Match 'KVG-\d{8}-PC-VENTES-03-001-guide\.pdf'
        Get-Words $n.tools | Should -Match 'HWiNFO64'
        Get-Words $n.find | Should -Match 'SMART'
        foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse -Because "$($p.Name) must fit in the window" }
        # Nothing of the English default, and no token left as it is.
        (@($n.PSObject.Properties.Value | ForEach-Object { $_.Text }) -join "`n") | Should -Not -Match '\{\w+[}|]|\b(scan|scans|defects?|customer|report)\b'
    }

    It 'shows the rules by theme and the defects by name at every size' {
        $n = Open-Window -Language 'fr' -Steps 'say:small|view:1920x1040|say:home|shot:30-grand|page:read|shot:31-grand-lire|page:fix|say:fix|shot:32-grand-corriger|page:prove|shot:33-grand-prouver|page:tools|say:tools|shot:34-grand-outils|page:home|view:1536x824|say:middle|shot:35-moyen|view:2560x1400|say:huge|shot:36-tres-grand|view:1100x700|say:back'
        foreach ($p in @('small', 'home', 'middle', 'huge', 'back')) {
            Get-Words $n.$p | Should -Match 'par th.me'
            Get-Words $n.$p | Should -Match '\nR10\n'
            Get-Words $n.$p | Should -Match '4 .carts'
        }
        Get-Words $n.fix | Should -Match 'gle 36.: '
        Get-Words $n.home | Should -Match 'copie de test'
        Get-Words $n.home | Should -Match '\nSN-1\n'
        foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse -Because "$($p.Name) must fit in the window" }
        $n = Open-Window -Language 'fr' -Name 'PC-NOUVEAU' -Serial 'SN-9' -Steps 'view:1920x1040|say:new|shot:37-grand-nouveau|page:read|say:read'
        Get-Words $n.new | Should -Match '42 r.gles . lire'; Get-Words $n.new | Should -Match 'Ce que le premier relev. apporte'; Get-Words $n.new | Should -Not -Match '42 non lues|42 .carts'
        Get-Words $n.new | Should -Not -Match '\d .cart'
        $n = Open-Window -Name 'PC-DIRECTION' -Serial 'SN-3' -Steps 'view:1920x1040|say:clean|shot:38-large-clean-en'
        Get-Words $n.clean | Should -Match 'Files of the last scan'
    }

    It 'draws the PC with its drives, and keeps what is there now apart from the last scan' {
        # What the last scan had recorded: one more drive than now, and not the stick.
        $scan = (Get-ChildItem -LiteralPath (Join-Path $script:Reports (Get-FleetStoreFolderName -Client 'Cabinet Exemple')) -Recurse -File -Filter '*.json' | Where-Object { $_.Directory.Name -eq 'scans' -and (Get-Content -LiteralPath $_.FullName -Raw) -match 'PC-VENTES-03' } | Sort-Object Name)[-1].FullName
        Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Core\Kivigi-Hardware.psm1') -DisableNameChecking
        $file = Get-HardwarePath -ScanPath $scan
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force
        @{ disks = @(@{ model = 'Samsung PM9A1'; size = 476.9; outside = $false; own = $false }, @{ model = 'WD Elements'; size = 1863; outside = $true; own = $false }) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file -Encoding UTF8
        try {
            $n = Open-Window -Language 'fr' -Steps 'advice|say:before|shot:50-poste|plug:Seagate Portable|say:plugged|shot:51-poste-branche|view:1920x1040|say:big|shot:52-poste-grand|unplug:Seagate Portable|say:out'
        } finally { Remove-Item -LiteralPath $file }
        $w = Get-Words $n.before
        foreach ($x in @('Intel Core i5-1340P', 'Samsung PM9A1', '212 Go libres sur 476 Go', 'Disque local \(C:\)', 'Lecteur USB \(E:\)', 'Chiffrez le support de Kivigi', '2 .crans', 'HP LaserJet M404', 'En direct, lu . \d\d:\d\d:\d\d', 'WD Elements n.est plus l.', '1 disque interne, 1 support externe\.')) { $w | Should -Match $x }
        $w | Should -Not -Match 'Seagate'
        # The bars say what the words say: 9.4 of 16, 212.4 of 476.9, 41.8 of 57.3.
        foreach ($b in @(0.41, 0.55, 0.27)) { @($n.big.Bars) | Should -Contain $b }
        foreach ($p in @('plugged', 'big')) { Get-Words $n.$p | Should -Match 'Branch. . \d\d:\d\d'; Get-Words $n.$p | Should -Match 'Seagate Portable'; Get-Words $n.$p | Should -Match 'Lecteur USB \(F:\) n.est pas chiffr'; Get-Words $n.$p | Should -Match 'Nouveau depuis le relev' }
        Get-Words $n.out | Should -Not -Match 'Seagate'
        foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse -Because "$($p.Name) must fit in the window"; Get-Words $p.Value | Should -Not -Match '\{\w+[}|]' }
    }

    It 'shows both disks and says what to do first, as on a PC with little room' {
        # Rules 9, 10 and 15 in defect; a guide with their cards.
        Add-TestScan 'Cabinet Exemple' 'PC-PORTABLE-01' 'SN-6' 1 '---po-ppddpoopdp-popp------opop-ppo-o---p'
        $guide = @(Get-ChildItem -LiteralPath $script:Reports -Filter '*PC-PORTABLE-01-001-guide.pdf')[0].FullName -replace 'pdf$', 'html'
        Set-Content -LiteralPath $guide -Value '<div class="gc" id="c01"><p class="gr">R10 x</p></div><div class="gc" id="c02"><p class="gr">R9 x</p></div><div class="gc" id="c03"><p class="gr">R15 x</p></div>'
        $a = @{ Language = 'fr'; Name = 'PC-PORTABLE-01'; Serial = 'SN-6'; Desk = $true }
        $n = Open-Window @a -Steps 'view:1305x900|say:before|shot:70-deux-disques|plug:USB DISK 3.0,E:,GIGASTONE,117,80|say:plugged|shot:71-cle|view:1920x1040|say:big|shot:72-cle-grand|view:1100x700|say:small|shot:73-cle-petit|windows:storage|rule:15|say:go'
        foreach ($p in @('before', 'plugged', 'big', 'small')) {
            $w = Get-Words $n.$p
            foreach ($x in @('Acer \(C:\)', 'PISO \(D:\)', 'ST2000LM015', '464 Go libres sur 1,81 To', 'Un mot de passe devin. ouvre les dossiers partag')) { $w | Should -Match $x }
        }
        foreach ($p in @('before', 'plugged', 'big')) { foreach ($x in @('Peu de place sur Acer \(C:\)', 'PISO \(D:\) a 464 Go libres, mais n.est pas chiffr')) { Get-Words $n.$p | Should -Match $x } }
        # Both disks in the drawing itself, at the size of an ordinary window.
        foreach ($p in @('before', 'plugged', 'big')) { @($n.$p.Drawn) -join '|' | Should -Match 'Acer \(C:\).*PISO \(D:\)' }
        Get-Words $n.before | Should -Match 'Une cl. USB peut lancer un programme'
        $n.before.Todo[0] | Should -Be 'rule:10'
        foreach ($p in @('plugged', 'big', 'small')) { Get-Words $n.$p | Should -Match 'GIGASTONE \(E:\) est branch., et ici une cl. USB peut lancer un programme'; $n.$p.Todo[0] | Should -Be 'rule:15' }
        $n.big.Todo | Should -Be @('rule:15', 'rule:10', 'windows:storage')
        $n.plugged.Said | Should -Match '^GIGASTONE \(E:\) est branch.\. Sur ce poste, une cl. USB peut lancer un programme'
        @($n.go.Started) | Should -Be @('windows storage')
        Get-Words $n.go | Should -Match '.cart 3 sur 3'
        foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse; Get-Words $p.Value | Should -Not -Match '\{\w+[}|]|report\.anssi|window\.\w' }
        # Encryption that cannot be known says why, in the drawing and in the advice.
        $n = Open-Window @a -DataLock 'unread-dynamic' -Steps 'view:1305x900|say:dynamic|shot:75-dynamique'
        $n.dynamic.Drawn -join '|' | Should -Match 'PISO \(D:\).*Pas de BitLocker sur un disque dynamique'
        Get-Words $n.dynamic | Should -Match 'mais BitLocker ne peut pas le prot'
        $n = Open-Window @a -DataLock 'unread-unlisted' -Steps 'view:1305x900|plug:USB DISK 3.0,E:,GIGASTONE,117,80|say:unlisted|shot:76-pas-liste'
        $n.unlisted.Drawn -join '|' | Should -Match 'PISO \(D:\).*absent de la liste de BitLocker'
        Get-Words $n.unlisted | Should -Match 'mais Kivigi ne sait pas s.il est chiffr'
        # Another drive without room in the drawing is still named there.
        $n = Open-Window @a -Steps 'view:1305x900|plug:WDC WD10,F:,ARCHIVES,931,300|plug:USB DISK 3.0,E:,GIGASTONE,117,80|plug:Kingston,G:,VENTES,57,20|say:many|shot:74-beaucoup'
        foreach ($x in @('ARCHIVES \(F:\)', 'GIGASTONE \(E:\)', 'VENTES \(G:\)')) { Get-Words $n.many | Should -Match $x }
        Get-Words $n.many | Should -Match 'Aussi, plus bas.: .:'
    }

    It 'opens a part of the PC from the drawing: what it is, how it is, what to do' {
        $a = @{ Language = 'fr'; Name = 'PC-NOUVEAU'; Serial = 'SN-9'; Desk = $true }
        $n = Open-Window @a -Steps 'view:1305x900|plug:USB DISK 3.0,E:,GIGASTONE,117,80|say:home|shot:80-accueil|part:C:|wait:3|say:c|shot:81-disque-c|part:D:|wait:3|say:d|shot:82-disque-d|part:E:|wait:3|say:e|shot:83-cle|part:cpu|wait:3|say:cpu|shot:84-processeur|part:memory|wait:3|say:memory|shot:85-memoire|part:pc|wait:3|say:pc|shot:86-poste|part:|say:back|view:1920x1040|say:big|shot:87-accueil-grand|part:D:|wait:3|shot:88-disque-grand|down|wait:2|shot:89-bas-grand|view:1100x700|say:small|shot:90-petit|part:E:|unplug:USB DISK 3.0|say:gone'
        # Every disk inside is a part of its own, and so is the stick.
        foreach ($p in @('home', 'big')) { foreach ($k in @('cpu', 'memory', 'C:', 'D:', 'E:', 'pc')) { @($n.$p.Parts) | Should -Contain "part:$k" } }
        # The first line of the list is about C:, and C: carries its number.
        $n.home.Pins | Should -Contain 'C: 1'
        Get-Words $n.c | Should -Match 'Disque interne\nAcer \(C:\)\n1 point . traiter'
        Get-Words $n.c | Should -Match 'NVMe HFS512GEJ9X125N'; Get-Words $n.c | Should -Match 'Ouvrir le stockage de Windows'
        Get-Words $n.d | Should -Match 'Disque interne\nPISO \(D:\)'; Get-Words $n.d | Should -Match 'ST2000LM015'
        Get-Words $n.e | Should -Match 'Support externe\nGIGASTONE \(E:\)'; Get-Words $n.e | Should -Match 'GIGASTONE \(E:\) n.est pas chiffr'
        Get-Words $n.cpu | Should -Match 'Intel Core i7-13620H\nC.urs\n10\n'
        Get-Words $n.memory | Should -Match '43,7 Go libres sur 64 Go'
        foreach ($x in @('Num.ro de s.rie\nSN-9', 'Copier la fiche', 'Ses r.glages ne sont pas encore lus')) { Get-Words $n.pc | Should -Match $x }
        $n.back.Hero | Should -Match 'Choisissez'; $n.back.Part | Should -Be ''; $n.gone.Part | Should -Be ''
        foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse -Because "$($p.Name) must fit in the window"; Get-Words $p.Value | Should -Not -Match '\{\w+[}|]|window\.\w' }
    }

    It 'shows each defect before and after its correction, and what does it' {
        $n = Open-Window -Language 'fr' -Steps 'page:fix|say:first|shot:60-corriger|rule:17|say:wall|shot:61-pare-feu|rule:14|shot:62-socle|view:1920x1040|rule:17|say:big|shot:63-pare-feu-grand|view:1000x600|say:small|shot:64-petit|down|shot:65-petit-bas'
        Get-Words $n.first | Should -Match '.cart 1 sur 4'
        Get-Words $n.first | Should -Match 'Ouvrir le rapport|Ouvrir sa fiche'
        foreach ($p in @('wall', 'big', 'small')) {
            Get-Words $n.$p | Should -Match '.cart 3 sur 4'
            Get-Words $n.$p | Should -Match 'Pare-feu coup.\.'; Get-Words $n.$p | Should -Match 'Le r.seau atteint directement le poste'
            Get-Words $n.$p | Should -Match '2 profils de pare-feu sur 3 actifs'
            Get-Words $n.$p | Should -Match 'Pare-feu actif partout'
            Get-Words $n.$p | Should -Match 'Corriger avec AutoFix'
            Get-Words $n.$p | Should -Match 'Seul un nouveau relev. confirme'
            # What AutoFix really does, not the command of the report.
            Get-Words $n.$p | Should -Match 'Annuler AutoFix \(U\)'; Get-Words $n.$p | Should -Not -Match 'Rien . annuler|True'
            Get-Words $n.$p | Should -Match 'domaine, priv. et public'
        }
        foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse -Because "$($p.Name) must fit in the window"; Get-Words $p.Value | Should -Not -Match '\{\w+[}|]|report\.anssi' }
        # No defect: the tools, as before.
        Get-Words (Open-Window -Name 'PC-DIRECTION' -Serial 'SN-3' -Steps 'page:fix|say:a').a | Should -Not -Match 'Defect \d'
    }

    It 'keeps the rest of the page when one part cannot be drawn, and says so in plain words' {
        $n = Open-Window -Language 'fr' -Steps 'view:1920x1040|spoil:processor|say:spoiled|shot:54-panne' -Faulty
        $w = Get-Words $n.spoiled
        $w | Should -Match "Processeur\n(impossible . afficher)"
        foreach ($x in @('212 Go libres sur 476 Go', '41,8 Go libres sur 57,3 Go', 'HP LaserJet M404', 'En direct, lu . \d\d:\d\d:\d\d')) { $w | Should -Match $x }
        $n.spoiled.Said | Should -Match '^Une partie de cette page n.a pas pu s.afficher\. Le reste fonctionne\. Le d.tail est dans LOGS\\window\.log\.$'
        "$w $($n.spoiled.Said)" | Should -Not -Match 'many|Int32|Exception'
        Get-Content -LiteralPath (Join-Path $script:Stick 'LOGS\window.log') -Raw -Encoding UTF8 | Should -Match '\[processor.*many'
    }

    It 'reads the PC it runs on by itself' {
        $n = Open-Window -Live -Steps 'wait:40|say:live|shot:53-live'
        Get-Words $n.live | Should -Match 'Live, read at '
        Get-Words $n.live | Should -Match '[\d.]+ (GB|TB) free of '
        Get-Words $n.live | Should -Match 'did not record the drives'
    }

    It 'never creates a customer from a stray key, and files nothing until one is chosen' {
        $n = Open-Window -Name 'PC-NOUVEAU' -Serial 'SN-9' -Steps 'say:new|tool:SCAN|say:asked|type:r|say:stray|type:zz|say:zz|type:Menuiserie Exemple|say:typed|shot:8-client-en'
        $n.new.Hero    | Should -Be 'Choose the customer.'
        $n.asked.Started.Count | Should -Be 0
        Get-Words $n.asked | Should -Match 'Which customer'
        Get-Words $n.stray | Should -Not -Match 'Create the customer'
        Get-Words $n.zz    | Should -Match 'cannot become a customer'
        Get-Words $n.typed | Should -Match 'Create the customer "Menuiserie Exemple"'
        Test-Path -LiteralPath (Join-Path $script:Reports 'window.json') | Should -BeFalse
    }

    It 'suggests the customer it reads in Windows, and waits for a click' {
        $n = Open-Window -Language 'fr' -Name 'PC-NEUF' -Serial 'SN-8' -Domain 'garage-exemple.local' -Steps 'say:home|shot:15-suggestion|client|say:list|shot:16-suggestion-liste|close|view:1920x1040|shot:39-grand-suggestion'
        $n.home.Hero   | Should -Match '^Est-ce Garage Exemple'
        $n.home.Button | Should -Be 'client:Garage Exemple'
        Get-Words $n.home | Should -Match 'domaine garage-exemple\.local'
        Get-Words $n.home | Should -Match 'Aucun client choisi'
        Get-Words $n.list | Should -Match 'Suggestion'
        Get-Words (Open-Window -Name 'PC-NEUF' -Serial 'SN-8' -Steps 'say:home').home | Should -Match 'Windows does not say which company'
        Test-Path -LiteralPath (Join-Path $script:Reports 'window.json') | Should -BeFalse
    }

    It 'passes the chosen customer to the scan, and waits for it' {
        $n = Open-Window -Name 'PC-NOUVEAU' -Serial 'SN-9' -Steps 'client:Garage Exemple|say:chosen|shot:9-first-en|tool:SCAN|say:busy|shot:10-busy-en|tool:3|say:second'
        $n.chosen.Hero | Should -Be 'Make the first scan.'
        @($n.busy.Started).Count | Should -Be 1
        $n.busy.Started[0] | Should -Match '-Tool SCAN -Client "Garage Exemple"$'
        $n.busy.Page | Should -Be 'read'; $n.busy.Panel -join "`n" | Should -Match 'The scan is starting'
        $n.busy.Board -join "`n" | Should -Match 'Kivigi is reading this PC'
        @($n.second.Started).Count | Should -Be 1
        Get-Words $n.second | Should -Match 'still open'
    }

    It 'shows the scan step by step, and says how it ended' {
        $progress = Join-Path $script:Reports 'window-scan.json'
        try {
            $n = Open-Window -Language 'fr' -Name 'PC-COMPTA-01' -Serial 'SN-2' -Steps 'tool:SCAN|scan:running|say:read|shot:39-lecture|page:home|say:run|shot:40-releve-en-cours|scan:stopped|say:stopped|shot:41-releve-arrete|tool:SCAN|say:again|scan:failed|say:failed|shot:42-releve-echoue'
            $n.run.Hero | Should -Match '^Kivigi lit'; Get-Words $n.run | Should -Match 'Suivre le relev'
            Get-Words $n.run | Should -Match '\nS.curit.\nfait en 41 s\n'
            Get-Words $n.run | Should -Match '\nR.seau\nen cours\n'
            Get-Words $n.run | Should -Match 'En cours depuis 1 min \d+ s'
            Get-Words $n.stopped | Should -Match 'arr.t. avant la fin'
            Get-Words $n.stopped | Should -Match 'Ouvrir le journal'
            $n.stopped.Hero | Should -Not -Match 'Kivigi lit'
            Get-Words $n.again | Should -Not -Match 'arr.t. avant la fin'
            Get-Words $n.failed | Should -Match 'a .chou. . \d\d:\d\d'
            # Ended well, but no new result came: that is said too.
            Get-Words (Open-Window -Name 'PC-COMPTA-01' -Serial 'SN-2' -Steps 'tool:SCAN|scan:done|say:a').a | Should -Match 'not in the history'
            # Closed during a scan, opened again: still followed.
            $n = Open-Window -Name 'PC-COMPTA-01' -Serial 'SN-2' -Steps 'tool:SCAN|scan:running|say:a'
            $d = Get-Content -LiteralPath $progress -Raw -Encoding UTF8 | ConvertFrom-Json
            $d.process = $PID; $d.startedAt = (Get-Date).AddSeconds(5).ToString('o'); $d | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $progress -Encoding UTF8
            (Open-Window -Name 'PC-COMPTA-01' -Serial 'SN-2' -Steps 'page:home|say:a').a.Hero | Should -Be 'Kivigi is reading this PC.'
            $d.process = 999999; $d | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $progress -Encoding UTF8
            Get-Words (Open-Window -Name 'PC-COMPTA-01' -Serial 'SN-2' -Steps 'say:a').a | Should -Match 'stopped before the end'
        } finally { Remove-Item -LiteralPath $progress -ErrorAction SilentlyContinue }
    }

    It 'follows the scan on its own screen: what is read, then the 42 rules' {
        $progress = Join-Path $script:Reports 'window-scan.json'; $data = Join-Path $script:Reports 'report-data.json'
        try {
            $n = Open-Window -Language 'fr' -NotAdmin -Steps 'tool:SCAN|wait:3|say:start|shot:100-releve-debut|scan:running|say:live|shot:101-releve-lecture|view:1920x1040|shot:102-releve-lecture-grand|view:1100x700|scan:rules|wait:10|say:rules|shot:103-releve-regles|view:1920x1040|wait:4|shot:104-releve-regles-grand|view:1100x700|stop:ask|say:ask|shot:105-releve-arreter|stop:no|say:on|stop:ask|stop:yes|say:sent|scan:stopped|say:halted|shot:106-releve-arrete'
            $n.start.Page | Should -Be 'read'; $n.start.Panel -join "`n" | Should -Match 'Le relev. d.marre'
            # The facts come from what the tools wrote, and no verdict is given yet.
            $live = $n.live.Board -join "`n"
            $live | Should -Match 'D.marrage s.curis.'; $live | Should -Match 'non chiffr'; $live | Should -Match '88.% de sa capacit'; $live | Should -Match 'il y a 6 jours'
            $live | Should -Match '4 points lus, 1 non lu\n'; $live | Should -Match 'Adresses, DNS'; $live | Should -Not -Match '.cart'
            $n.live.Panel -join "`n" | Should -Match 'Il lit le r.seau'; $n.live.Panel -join "`n" | Should -Match 'Sans les droits d.administrateur'; $n.live.Blocks | Should -Be 0
            $n.rules.Board -join "`n" | Should -Match '3 .carts trouv.s'; $n.rules.Panel -join "`n" | Should -Match 'Il .crit le rapport'; $n.rules.Blocks | Should -Be 0
            # Stopping asks first.
            $n.ask.Panel -join "`n" | Should -Match 'Arr.ter le relev..\?'; @($n.ask.Started).Count | Should -Be 1
            $n.on.Panel -join "`n" | Should -Not -Match 'Continuer le relev'; @($n.sent.Started)[-1] | Should -Be 'stop'
            $n.halted.Panel -join "`n" | Should -Match 'Vous avez arr.t. le relev. .'; $n.halted.Board -join "`n" | Should -Match 'Ce r.sultat date du'
            Test-Path -LiteralPath $progress | Should -BeFalse
            foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse -Because "$($p.Name) must fit in the window" }
            $n = Open-Window -Steps 'tool:SCAN|scan:failed|say:a|shot:107-failed-en'
            $n.a.Panel -join "`n" | Should -Match 'Read before the end: Security, Network'; $n.a.Panel -join "`n" | Should -Match 'failed at'
        } finally { Remove-Item -LiteralPath $progress, $data -ErrorAction SilentlyContinue }
    }

    It 'shows the result as 42 blocks, and opens the rule that is chosen' {
        # The health file of that scan is no longer on the stick.
        $logs = Join-Path $script:Stick 'LOGS'; $null = New-Item -ItemType Directory -Path $logs -Force; $day = (Get-Date).Date.AddDays(-14).ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        @{ Checks = [object[]]@(@{ Check = 'Secure Boot'; Status = 'Pass' }, @{ Check = 'Real-Time Protection'; Status = 'Info' }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $logs "SecurityScan_PC-VENTES-03_${day}_095500.json") -Encoding UTF8
        @{ Checks = [object[]]@(@{ Check = 'Internet (HTTP)'; Status = 'Pass' }, @{ Check = 'Firewall (Public)'; Status = 'Fail' }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $logs "NetRepair_PC-VENTES-03_${day}_095500.json") -Encoding UTF8
        $n = Open-Window -Language 'fr' -Steps 'page:read|wait:8|say:result|shot:110-resultat|pick:10|say:ten|shot:111-regle-10|pick:10|say:back|view:1920x1040|wait:4|say:big|shot:112-resultat-grand|pick:17|shot:113-regle-17-grand|pick:1|say:hidden|down|wait:3|shot:114-ce-qui-a-ete-lu|view:900x640|pick:0|shot:115-petit|page:home|say:home'
        $n.result.Blocks | Should -Be 42; $n.result.Board -join "`n" | Should -Match '4 .carts trouv.s'; $n.result.Board | Should -Contain 'R10'; $n.result.Board -join "`n" | Should -Match '16 hors de ce poste'
        $p = $n.result.Panel -join "`n"; $p | Should -Match 'Depuis le relev. du'; $p | Should -Match 'Nouvel .cart'
        $n.ten.Pick | Should -Be 10; $t = $n.ten.Panel -join "`n"; $t | Should -Match 'longueur minimale de 0'; $t | Should -Match 'Voir comment corriger'; $t | Should -Match '.cart'
        $n.back.Pick | Should -Be 0; $n.back.Panel -join "`n" | Should -Match 'Depuis le relev'
        $n.hidden.Panel -join "`n" | Should -Match 'Demandez au client'; $n.home.Pick | Should -Be 0
        $t = $n.result.Text -join "`n"; $t | Should -Match 'autre antivirus'; $t | Should -Match "n.est plus sur la cl"; $t | Should -Match 'actif sur 0 r.seaux sur 1'
        foreach ($p in $n.PSObject.Properties) { $p.Value.Wide | Should -BeFalse -Because "$($p.Name) must fit in the window"; $p.Value.Text -join "`n" | Should -Not -Match '\{\w+[}|]' }
        $n = Open-Window -Name 'PC-NOUVEAU' -Serial 'SN-9' -Steps 'page:read|say:new|shot:116-never-en'
        $n.new.Blocks | Should -Be 0; $n.new.Board -join "`n" | Should -Match 'has not been read yet'; $n.new.Board -join "`n" | Should -Not -Match '\d defect'
        $n = Open-Window -Name 'PC-DIRECTION' -Serial 'SN-3' -Steps 'page:read|wait:8|say:clean|shot:117-clean-en'
        $n.clean.Board -join "`n" | Should -Match 'No defect found'
        (Open-Window -Steps 'page:read|pick:10|say:a').a.Panel | Should -Contain 'In English, rule 10.'
    }

    It 'sends to AutoFix only what AutoFix can correct, and to the guide for the rest' {
        # Rules 9, 10 and 15: AutoFix has nothing for them.
        Add-TestScan 'Cabinet Exemple' 'PC-ACCUEIL' 'SN-5' 1 '---po-ppddpoopdp-popp------opop-ppo-o---p'
        $guide = @(Get-ChildItem -LiteralPath $script:Reports -Filter '*PC-ACCUEIL-001-guide.pdf')[0].FullName -replace 'pdf$', 'html'
        $n = Open-Window -Language 'fr' -Name 'PC-ACCUEIL' -Serial 'SN-5' -Steps 'say:none'
        $n.none.Button | Should -Be 'page:prove'
        Set-Content -LiteralPath $guide -Value '<div class="gc" id="c01"><p class="gr">R10 x</p></div><div class="gc" id="c02"><p class="gr">R9 x</p></div>'
        $n = Open-Window -Language 'fr' -Name 'PC-ACCUEIL' -Serial 'SN-5' -Steps 'say:home|shot:43-guide|page:fix|say:fix|shot:44-corriger-guide|view:1920x1040|shot:45-grand-corriger-guide|guide:9|say:opened'
        $n.home.Button | Should -Be 'guide:9'
        Get-Words $n.home | Should -Match 'pas de correction pour.+gles 9, 10 et 15'
        Get-Words $n.fix  | Should -Match '3 .carts . la main'
        Get-Words $n.fix  | Should -Not -Match 'Dans AutoFix, choisissez'
        @($n.opened.Started)[-1] | Should -Be 'guide #c02'
    }

    It 'says the right step for a PC with defects, a clean one, and without administrator rights' {
        (Open-Window -Name 'PC-COMPTA-01' -Serial 'SN-2' -Steps 'say:a|shot:11-correct-en|page:fix|shot:46-correct-page-en').a.Button | Should -Be 'page:fix'
        (Open-Window -Name 'PC-DIRECTION' -Serial 'SN-3' -Steps 'say:a').a.Button | Should -Be 'page:prove'
        $n = Open-Window -Language 'fr' -NotAdmin -Steps 'say:a|shot:12-droits|size:1280x720|shot:14-portable|size:1000x600|say:small|shot:13-petit'
        $n.a.Button | Should -Be 'elevate'
        $n.small.Wide | Should -BeFalse
    }

    It 'gives way to the black menu by itself: <Case>' -ForEach @(
        @{ Case = 'PowerShell limited by a policy'; Setup = '$ExecutionContext.SessionState.LanguageMode = "ConstrainedLanguage"; '; Say = 'a company policy limits PowerShell' }
        @{ Case = 'a damaged window file'; Setup = ''; Say = 'The Kivigi window stopped' }
        @{ Case = 'asked for with -Console'; Setup = ''; Say = '' }
    ) {
        $xaml = Join-Path $script:Stick 'SCRIPTS\Templates\kivigi-window.xaml'
        $keep = [System.IO.File]::ReadAllText($xaml)
        if ($Case -like 'a damaged*') { [System.IO.File]::WriteAllText($xaml, $keep.Replace('x:Name="Hero"', '')) ; [System.IO.File]::WriteAllText($xaml, '<Window') }
        $launcher = Join-Path $script:Stick 'SCRIPTS\Kivigi-Launcher.ps1'
        $extra = if ($Case -like 'asked*') { ' -Console' } else { '' }
        $file = Join-Path $script:Stick 'start.ps1'
        # Q, then 3: leave the black menu.
        $ErrorActionPreference = 'Continue'   # what it writes to the error stream is part of the text
        Set-Content -LiteralPath $file -Encoding ASCII -Value "$Setup& '$launcher' -Language en$extra"
        try { $text = "Q`r`n3`r`n" | & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $file 2>&1 | Out-String }
        finally { [System.IO.File]::WriteAllText($xaml, $keep) }
        if ($script:Pictures) { Set-Content -LiteralPath (Join-Path $script:Pictures ("console " + ($Case -replace '\W+', '-') + '.txt')) -Value $text -Encoding UTF8 }
        if ($Say) { $text | Should -Match $Say }
        if ($Setup) { $text | Should -Not -Match 'CategoryInfo|WARNING' }
        $text | Should -Match '\[1\] PC Health Diagnostic'
        $text | Should -Match 'QUIT KIVIGI'
        # The right border of the header stays in one column.
        @([regex]::Matches($text, '(?m)^  [|+].*[|+]\s*$') | ForEach-Object { $_.Value.TrimEnd().Length } | Sort-Object -Unique).Count | Should -Be 1
    }

    It 'gives the console back once the window is open' {
        $text = '' | & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Stick 'SCRIPTS\Kivigi-Launcher.ps1') -Language en 2>&1 | Out-String
        $own = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -match '-Window -Signal Kivigi-menu-' })
        foreach ($p in $own) { Stop-Process -Id $p.ProcessId -Force }
        $text | Should -Match 'The Kivigi window is open'
        $text | Should -Not -Match '\[1\] PC Health Diagnostic'
        $own.Count | Should -Be 1
    }

    It 'opens one tool of the menu for the window, then finishes' {
        $text = "3`r`n" | & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $script:Stick 'SCRIPTS\Kivigi-Launcher.ps1') -Language en -Tool Q 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $text | Should -Match 'QUIT KIVIGI'
        $text | Should -Not -Match '\[1\] PC Health Diagnostic'
    }
}
