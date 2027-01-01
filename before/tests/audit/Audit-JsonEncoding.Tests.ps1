#Requires -Version 5.1
<#
    Kivigi - v0.10.1

    Audit: every JSON file the product reads is read as UTF-8.

    WHY THIS EXISTS

    Windows PowerShell 5.1 reads a file without a byte order mark in the
    system ANSI code page unless told otherwise. technician.json is edited by
    the technician, usually in Notepad, which saves UTF-8 without a BOM; the
    engines write their own JSON the same way. Read without -Encoding UTF8,
    an accented technician or company name came out garbled (two mojibake
    characters per accent) on every report, and French text in engine logs
    did the same in the fleet and incident reports.

    WHAT IS CHECKED

    Every line under SCRIPTS\ (Archive\ excepted) that pipes Get-Content
    into ConvertFrom-Json passes -Encoding UTF8 to Get-Content. Every writer
    in the product already writes UTF-8, so reading as UTF-8 is always right.
#>

Describe 'JSON is read as UTF-8' -Tag 'Slow' {
    It 'every Get-Content | ConvertFrom-Json passes -Encoding UTF8' {
        $root = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'SCRIPTS'
        $bad = @()
        $files = Get-ChildItem -LiteralPath $root -Recurse -File |
            Where-Object { ($_.Extension -eq '.ps1' -or $_.Extension -eq '.psm1') -and $_.FullName -notmatch '[\\/]Archive[\\/]' }
        foreach ($f in $files) {
            $n = 0
            foreach ($line in [System.IO.File]::ReadAllLines($f.FullName)) {
                $n++
                if ($line -match 'Get-Content\b(?<seg>[^|]*)\|\s*ConvertFrom-Json' -and $Matches['seg'] -notmatch '-Encoding\s+UTF8') {
                    $bad += ('{0}:{1}' -f $f.Name, $n)
                }
            }
        }
        $bad | Should -BeNullOrEmpty -Because 'PowerShell 5.1 reads BOM-less UTF-8 as ANSI and garbles accents'
    }
}
