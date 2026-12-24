#Requires -Version 5.1
<#
    Kivigi - Windows probes that do not depend on the display language

    The parsing half of Kivigi-WindowsProbes.psm1, on text as Windows writes it
    in French and in English, and the support dates of CONFIG/windows-lifecycle.json.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Core\Kivigi-WindowsProbes.psm1') -Force
    $script:Table = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'CONFIG\windows-lifecycle.json') -Raw -Encoding UTF8 | ConvertFrom-Json
}
AfterAll { Remove-Module Kivigi-WindowsProbes -ErrorAction SilentlyContinue }

Describe 'Logon audit setting' -Tag 'Fast' {
    It 'reads <Expected> from a <Language> policy backup' -TestCases @(
        @{ Language = 'French';  Label = 'Ouvrir la session'; Setting = 'Succes et echec'; Number = 3; Expected = 'Full' }
        @{ Language = 'English'; Label = 'Logon';             Setting = 'Success';         Number = 1; Expected = 'Success only' }
        @{ Language = 'French';  Label = 'Ouvrir la session'; Setting = 'Echec';           Number = 2; Expected = 'Failure only' }
        @{ Language = 'English'; Label = 'Logon';             Setting = 'No Auditing';     Number = 0; Expected = 'Minimal' }
    ) {
        param($Language, $Label, $Setting, $Number, $Expected)
        $text = "Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting,Setting Value`r`n" +
                "PC,System,Other,{0CCE9216-69AE-11D9-BED3-505054503030},x,,2`r`n" +
                "PC,System,$Label,{0CCE9215-69AE-11D9-BED3-505054503030},$Setting,,$Number`r`n"
        ConvertFrom-AuditBackup -Text $text | Should -Be $Expected
    }
    It 'reads a file whose UTF-16 text was opened as single bytes' {
        $line = 'PC,System,Logon,{0CCE9215-69AE-11D9-BED3-505054503030},x,,3'
        ConvertFrom-AuditBackup -Text (($line.ToCharArray() | ForEach-Object { "$_`0" }) -join '') | Should -Be 'Full'
    }
    It 'gives no answer when the logon line is missing' {
        ConvertFrom-AuditBackup -Text 'a,b,c' | Should -BeNullOrEmpty
        ConvertFrom-AuditBackup -Text ''      | Should -BeNullOrEmpty
    }
}

Describe 'Stored credentials' -Tag 'Fast' {
    It 'counts entries whatever the label is translated to' {
        Get-StoredCredentialCount -Lines @('    Cible : Domain:target=SRV01', '    Type : x', '    Cible : LegacyGeneric:target=app') | Should -Be 2
        Get-StoredCredentialCount -Lines @('    Target: Domain:target=SRV01') | Should -Be 1
        Get-StoredCredentialCount -Lines @('* AUCUN *') | Should -Be 0
    }
}

Describe 'Antivirus state' -Tag 'Fast' {
    It 'tells a running product from a stopped or snoozed one' {
        Test-AntivirusStateEnabled -ProductState 397568 | Should -BeTrue    # 0x061100
        Test-AntivirusStateEnabled -ProductState 393472 | Should -BeFalse   # 0x060100
        Test-AntivirusStateEnabled -ProductState 401664 | Should -BeFalse   # 0x062100
    }
}

Describe 'Management tools' -Tag 'Fast' {
    It 'does not take the entries Windows creates for a management tool' {
        foreach ($p in 'Local Authority', 'Cloud Authority', 'Deploy Authority', 'WMI_Bridge_SCCM_Server') { Test-BuiltInEnrollment -ProviderId $p | Should -BeTrue -Because $p }
        foreach ($p in 'MS DM Server', 'AirWatchMDM') { Test-BuiltInEnrollment -ProviderId $p | Should -BeFalse -Because $p }
    }
}

Describe 'Windows support dates' -Tag 'Fast' {
    It 'places <Edition> in channel "<Channel>"' -TestCases @(
        @{ Edition = 'Core';            Channel = 'homePro' }
        @{ Edition = 'Professional';    Channel = 'homePro' }
        @{ Edition = 'Enterprise';      Channel = 'enterprise' }
        @{ Edition = 'Education';       Channel = 'enterprise' }
        @{ Edition = 'EnterpriseS';     Channel = 'ltsc' }
        @{ Edition = 'IoTEnterpriseS';  Channel = 'iotLtsc' }
        @{ Edition = 'ServerStandard';  Channel = '' }
        @{ Edition = 'SomethingNew';    Channel = '' }
    ) {
        param($Edition, $Channel)
        Get-EditionChannel -EditionId $Edition | Should -Be $Channel
    }
    It 'build <Build> <Edition> on <On> is <Expected>' -TestCases @(
        @{ Build = 19045; Edition = 'Professional'; On = '2025-10-14'; Expected = 'EndingSoon' }
        @{ Build = 19045; Edition = 'Professional'; On = '2025-10-15'; Expected = 'Unsupported' }
        @{ Build = 22631; Edition = 'Professional'; On = '2026-01-01'; Expected = 'Unsupported' }
        @{ Build = 22631; Edition = 'Enterprise';   On = '2026-01-01'; Expected = 'Supported' }
        @{ Build = 19044; Edition = 'EnterpriseS';  On = '2026-01-01'; Expected = 'Supported' }
        @{ Build = 18363; Edition = 'Professional'; On = '2026-01-01'; Expected = 'Unsupported' }
        @{ Build = 18363; Edition = 'EnterpriseS';  On = '2026-01-01'; Expected = 'Unknown' }
        @{ Build = 99999; Edition = 'Professional'; On = '2026-01-01'; Expected = 'Unknown' }
        @{ Build = 20348; Edition = 'ServerStandard'; On = '2026-01-01'; Expected = 'Unknown' }
    ) {
        param($Build, $Edition, $On, $Expected)
        (Get-OsLifecycle -Table $script:Table -Build $Build -EditionId $Edition -On ([datetime]$On)).Status | Should -Be $Expected
    }
    It 'every date in the table is a real date' {
        foreach ($v in $script:Table.versions) {
            foreach ($p in @($v.PSObject.Properties | Where-Object { $_.Name -notin @('build', 'name') })) {
                { [datetime]::ParseExact("$($p.Value)", 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) } | Should -Not -Throw -Because "$($v.name) $($p.Name)"
            }
        }
    }
}
