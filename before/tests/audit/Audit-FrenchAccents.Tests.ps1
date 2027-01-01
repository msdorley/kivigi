#Requires -Version 5.1
<#
    Kivigi - v0.10.1

    Audit: the French bundle and the demo data carry their accents.

    WHY THIS EXISTS

    The v0.10.0 review found about fifty French bundle values written without
    accents ("Securite", "Reseau", "Instantane", "ECHEC"...). They were shown
    on the dashboard and in the launcher next to properly accented text, which
    reads as careless to a French customer. The demo fleet wrote the same kind
    of text into every demo report.

    WHAT IS CHECKED

      - No value in CONFIG\lang\fr.json contains, as a whole word, one of the
        unaccented forms listed below. The list holds the words that were
        actually found, plus their close relatives.
      - The French strings written by TOOLS\New-DemoFleet.ps1 and the French
        text of SCRIPTS\Compliance\report-data.sample.json contain none of the
        same words.

    WHAT IS DELIBERATELY NOT CHECKED

    Whether French is good French. This is a list of known mistakes, not a
    spell checker. English words that happen to match (none today) would need
    an exception here.

    This file is ASCII: the forbidden words are ASCII by definition.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:Forbidden = @(
        'securite','reseau','conformite','sante','instantane','instantanes',
        'apres','echec','echecs','systeme','memoire','demarrage','deploiement',
        'identite','verification','verifications','donnees','modele','materiel',
        'connectivite','telechargement','reparation','execution','executions',
        'termine','annule','desactive','francais','repartis','banniere',
        'problemes','duree','pret','demonstration','controle','releve',
        'incomplete','necessaire','regle','operationnel','detectes','obsoletes',
        'anterieurs','supportees','tracabilite'
    )
    # Word boundaries that also treat accented letters as part of a word.
    $script:WordPattern = '(?i)(?<![\p{L}\p{Nd}_])(' + ($script:Forbidden -join '|') + ')(?![\p{L}\p{Nd}_])'

    function Get-StringLeaves {
        param($Node, [string]$Path = '', [switch]$SkipEnglish)
        if ($null -eq $Node) { return }
        if ($Node -is [string]) {
            if ($SkipEnglish -and $Path -match '\.en$') { return }
            [pscustomobject]@{ Path = $Path; Value = $Node }
            return
        }
        if ($Node -is [System.Collections.IEnumerable] -and -not ($Node -is [System.Management.Automation.PSCustomObject])) {
            $i = 0
            foreach ($item in $Node) { Get-StringLeaves -Node $item -Path "$Path[$i]" -SkipEnglish:$SkipEnglish; $i++ }
            return
        }
        if ($Node -is [System.Management.Automation.PSCustomObject]) {
            foreach ($p in $Node.PSObject.Properties) {
                Get-StringLeaves -Node $p.Value -Path "$Path.$($p.Name)" -SkipEnglish:$SkipEnglish
            }
        }
    }
}

Describe 'French accents' -Tag 'Slow' {

    It 'no French bundle value uses a known unaccented form' {
        $file = Join-Path $script:RepoRoot 'CONFIG\lang\fr.json'
        $root = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
        $bad = @(Get-StringLeaves -Node $root | Where-Object { $_.Value -match $script:WordPattern } |
            ForEach-Object { "$($_.Path) = $($_.Value)" })
        $bad | Should -BeNullOrEmpty -Because 'French values must carry their accents'
    }

    It 'the French text of the sample report data uses no known unaccented form' {
        $file = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\report-data.sample.json'
        $root = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
        # English fields (.en) and the English-only engine evidence are left out:
        # only strings that read as French are checked, by looking for a French
        # article or preposition.
        $bad = @(Get-StringLeaves -Node $root -SkipEnglish |
            Where-Object { $_.Value -match '(?i)\b(de|des|du|la|le|les|mais|sur|pour|aux|en)\b' -and $_.Value -match $script:WordPattern } |
            ForEach-Object { "$($_.Path) = $($_.Value)" })
        $bad | Should -BeNullOrEmpty
    }

    It 'the demo fleet writes its French text with accents' {
        $file = Join-Path $script:RepoRoot 'TOOLS\New-DemoFleet.ps1'
        $lines = @(Get-Content -LiteralPath $file -Encoding UTF8 |
            Where-Object { $_ -notmatch '^\s*#' -and $_ -match "'[^']*\b(de|sur|cette)\b[^']*'" -and $_ -match $script:WordPattern })
        $lines | Should -BeNullOrEmpty -Because 'French demo text must be written with \u escapes, not without accents'
    }
}
