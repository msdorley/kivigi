#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Kivigi - continuous validation
    technician.json schema 2.0 is read by every script that prints the
    technician or picks the language.

    The shipped template (CONFIG\technician.template.json, schema 2.0) nests
    its fields: operator.name, operator.employeeId, deployment.region,
    ui.locale. Until v0.10.1 only PCHealth read that shape. The ANSSI report,
    the master and incident reports, AutoFix and the dashboard read the old
    flat names, found nothing, and printed the Windows account name; the locale
    module ignored ui.locale and let the Windows culture choose the language.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $script:LocaleMod = Join-Path $script:RepoRoot 'SCRIPTS\Core\Kivigi-Locale.psm1'
    # Initialize-Locale is module state shared with every later test file:
    # the French evaluator tests read it. Note the caller's locale and put
    # it back afterwards, as FleetDashboard.Fleet.Tests.ps1 does.
    $script:HadLocale  = [bool](Get-Module -Name 'Kivigi-Locale')
    $script:PrevLocale = if ($script:HadLocale) { "$(Get-CurrentLocale)" } else { '' }
    Import-Module $script:LocaleMod -Force -DisableNameChecking

    function New-TechConfigDir {
        param([string]$Json)
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('fo-tech-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path (Join-Path $dir 'lang') -Force
        foreach ($l in 'en', 'fr') {
            Copy-Item (Join-Path $script:RepoRoot "CONFIG\lang\$l.json") (Join-Path $dir "lang\$l.json")
        }
        [IO.File]::WriteAllText((Join-Path $dir 'technician.json'), $Json, (New-Object Text.UTF8Encoding($false)))
        return $dir
    }
}

AfterAll {
    if ($script:HadLocale) {
        $null = Initialize-Locale -Language $script:PrevLocale -ConfigDir (Join-Path $script:RepoRoot 'CONFIG')
    } else {
        Remove-Module -Name 'Kivigi-Locale' -Force -ErrorAction SilentlyContinue
    }
}

Describe 'Get-TechnicianValue reads both technician.json shapes' -Tag 'Fast' {
    It 'reads a nested schema 2.0 path' {
        $o = '{"operator":{"name":"Jean Dupont"}}' | ConvertFrom-Json
        Get-TechnicianValue -Object $o -Paths @('operator.name', 'Name') | Should -Be 'Jean Dupont'
    }
    It 'falls back to the flat name of older files' {
        $o = '{"Name":"Ana Silva"}' | ConvertFrom-Json
        Get-TechnicianValue -Object $o -Paths @('operator.name', 'Name') | Should -Be 'Ana Silva'
    }
    It 'treats a template placeholder as empty' {
        $o = '{"operator":{"name":"<Your Full Name>"},"Name":"Old Name"}' | ConvertFrom-Json
        Get-TechnicianValue -Object $o -Paths @('operator.name', 'Name') | Should -Be 'Old Name'
    }
    It 'never returns an object as a value' {
        $o = '{"operator":{"name":"X"}}' | ConvertFrom-Json
        Get-TechnicianValue -Object $o -Paths @('operator') | Should -Be ''
    }
    It 'returns an empty string when nothing matches' {
        $o = '{"ui":{}}' | ConvertFrom-Json
        Get-TechnicianValue -Object $o -Paths @('ui.locale', 'Locale') | Should -Be ''
    }
}

Describe 'Get-TechnicianSetting reads CONFIG\technician.json' -Tag 'Fast' {
    It 'returns the operator name of a schema 2.0 file' {
        $dir = New-TechConfigDir '{"schemaVersion":"2.0","operator":{"name":"Jean Dupont"},"ui":{"locale":"fr"}}'
        try { Get-TechnicianSetting -ConfigDir $dir -Paths 'operator.name', 'Name' | Should -Be 'Jean Dupont' }
        finally { Remove-Item $dir -Recurse -Force }
    }
    It 'returns an empty string when the file is missing' {
        Get-TechnicianSetting -ConfigDir (Join-Path ([IO.Path]::GetTempPath()) 'fo-none') -Paths 'Name' | Should -Be ''
    }
}

Describe 'Initialize-Locale honours ui.locale (schema 2.0)' -Tag 'Fast' {
    It 'picks French from ui.locale' {
        $dir = New-TechConfigDir '{"schemaVersion":"2.0","ui":{"locale":"fr"}}'
        try { Initialize-Locale -ConfigDir $dir | Should -Be 'fr' }
        finally { Remove-Item $dir -Recurse -Force }
    }
    It 'picks English from ui.locale' {
        $dir = New-TechConfigDir '{"schemaVersion":"2.0","ui":{"locale":"en"}}'
        try { Initialize-Locale -ConfigDir $dir | Should -Be 'en' }
        finally { Remove-Item $dir -Recurse -Force }
    }
    It 'still reads the flat Locale of older files' {
        $dir = New-TechConfigDir '{"Locale":"fr"}'
        try { Initialize-Locale -ConfigDir $dir | Should -Be 'fr' }
        finally { Remove-Item $dir -Recurse -Force }
    }
}

Describe 'Scripts that print the technician read schema 2.0' -Tag 'Fast' -ForEach @(
    @{ Rel = 'SCRIPTS\Compliance\Build-ANSSIData.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-Kivigi.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-AutoFix.ps1' }
    @{ Rel = 'SCRIPTS\Reporting\New-IncidentReport.ps1' }
    @{ Rel = 'SCRIPTS\Core\Invoke-Dashboard.ps1' }
) {
    It '<Rel> reads operator.name' {
        $src = Get-Content -LiteralPath (Join-Path $script:RepoRoot $Rel) -Raw
        $src | Should -Match ([regex]::Escape("'operator.name'"))
        $src | Should -Match 'Get-TechnicianValue'
    }
}
