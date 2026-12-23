#Requires -Version 5.1
<#
    Kivigi - Phase 7, 7.3-D2
    Unit tests for SCRIPTS\Core\Kivigi-Manifest.psm1

    The manifest is how a stick proves it is complete and unmodified. These
    tests build a small tree in TestDrive, write its manifest and then damage
    it in each way the field produces: an edited file, a deleted file, a file
    left by an older release, a broken manifest.
#>

BeforeAll {
    $repoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    Import-Module (Join-Path $repoRoot 'SCRIPTS\Core\Kivigi-Manifest.psm1') -Force -DisableNameChecking

    function New-Tree {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
        foreach ($d in @('SCRIPTS\Core', 'CONFIG\lang', 'TOOLS')) {
            New-Item -ItemType Directory -Path (Join-Path $root $d) -Force | Out-Null
        }
        Set-Content -LiteralPath (Join-Path $root 'SCRIPTS\Core\A.ps1') -Value '# a'
        Set-Content -LiteralPath (Join-Path $root 'CONFIG\lang\en.json') -Value '{}'
        Set-Content -LiteralPath (Join-Path $root 'LICENSE') -Value 'licence'
        return $root
    }
}

AfterAll { Remove-Module 'Kivigi-Manifest' -Force -ErrorAction SilentlyContinue }

Describe 'Release manifest' -Tag 'Fast' {

    It 'verifies the tree it was written for' {
        $r = New-Tree
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        $m = Test-ReleaseManifest -Root $r
        $m.State     | Should -Be 'Verified'
        $m.FileCount | Should -Be 3
        $m.Product   | Should -Be '9.9.9'
    }

    It 'lists files with forward slashes and lower-case SHA-256' {
        $r = New-Tree
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        $j = Get-Content -LiteralPath (Join-Path $r 'MANIFEST.json') -Raw | ConvertFrom-Json
        @($j.files.path) | Should -Contain 'SCRIPTS/Core/A.ps1'
        @($j.files | Where-Object { $_.sha256 -notmatch '^[0-9a-f]{64}$' }) | Should -BeNullOrEmpty
    }

    It 'writes the manifest without a BOM' {
        $r = New-Tree
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        $b = [System.IO.File]::ReadAllBytes((Join-Path $r 'MANIFEST.json'))
        $b[0] | Should -Be ([byte][char]'{')
    }

    It 'names an edited file' {
        $r = New-Tree
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        Add-Content -LiteralPath (Join-Path $r 'SCRIPTS\Core\A.ps1') -Value '# edited'
        $m = Test-ReleaseManifest -Root $r
        $m.State   | Should -Be 'Modified'
        $m.Changed | Should -Be @('SCRIPTS/Core/A.ps1')
    }

    It 'names a deleted file' {
        $r = New-Tree
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        Remove-Item -LiteralPath (Join-Path $r 'LICENSE')
        $m = Test-ReleaseManifest -Root $r
        $m.State   | Should -Be 'Modified'
        $m.Missing | Should -Be @('LICENSE')
    }

    It 'reports a script the release does not ship, and ignores runtime and operator files' {
        $r = New-Tree
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        Set-Content -LiteralPath (Join-Path $r 'SCRIPTS\Core\Old.ps1') -Value '# stale'
        New-Item -ItemType Directory -Path (Join-Path $r 'REPORTS') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $r 'REPORTS\x.html') -Value 'r'
        Set-Content -LiteralPath (Join-Path $r 'CONFIG\technician.json') -Value '{}'
        Set-Content -LiteralPath (Join-Path $r 'TOOLS\HWiNFO64.exe') -Value 't'
        $m = Test-ReleaseManifest -Root $r
        $m.State      | Should -Be 'Verified'
        $m.Unexpected | Should -Be @('SCRIPTS/Core/Old.ps1')
    }

    It 'does not hash runtime files into the manifest' {
        $r = New-Tree
        New-Item -ItemType Directory -Path (Join-Path $r 'LOGS') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $r 'LOGS\run.json') -Value '{}'
        Set-Content -LiteralPath (Join-Path $r 'CONFIG\technician.json') -Value '{}'
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        $j = Get-Content -LiteralPath (Join-Path $r 'MANIFEST.json') -Raw | ConvertFrom-Json
        @($j.files.path) | Should -Not -Contain 'LOGS/run.json'
        @($j.files.path) | Should -Not -Contain 'CONFIG/technician.json'
    }

    It 'treats an edited brand.json as customised, not as a failure' {
        $r = New-Tree
        Set-Content -LiteralPath (Join-Path $r 'CONFIG\brand.json') -Value '{"productName":"Kivigi"}'
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        Set-Content -LiteralPath (Join-Path $r 'CONFIG\brand.json') -Value '{"productName":"Acme IT"}'
        $m = Test-ReleaseManifest -Root $r
        $m.State      | Should -Be 'Verified'
        $m.Changed    | Should -BeNullOrEmpty
        $m.Customised | Should -Be @('CONFIG/brand.json')
    }

    It 'still fails when brand.json is deleted' {
        $r = New-Tree
        Set-Content -LiteralPath (Join-Path $r 'CONFIG\brand.json') -Value '{}'
        $null = New-ReleaseManifest -Root $r -Version '9.9.9'
        Remove-Item -LiteralPath (Join-Path $r 'CONFIG\brand.json')
        $m = Test-ReleaseManifest -Root $r
        $m.State   | Should -Be 'Modified'
        $m.Missing | Should -Be @('CONFIG/brand.json')
    }

    It 'says Absent when there is no manifest' {
        (Test-ReleaseManifest -Root (New-Tree)).State | Should -Be 'Absent'
    }

    It 'says Unreadable when the manifest is broken' {
        $r = New-Tree
        Set-Content -LiteralPath (Join-Path $r 'MANIFEST.json') -Value 'not json'
        (Test-ReleaseManifest -Root $r).State | Should -Be 'Unreadable'
    }
}
