#Requires -Version 5.1
<#
    Kivigi - Phase 8.1a
    Unit tests for SCRIPTS\Compliance\Kivigi-CrossReference.psm1

    The engine turns the 42 ANSSI verdicts into a posture per NIS2 and ISO/IEC
    27001 control. These tests use a small invented framework set so each rule
    of the engine is visible: precedence of states, what counts as assessed,
    the weakest-link confidence, and that every control is reported, mapped
    or not.
#>

BeforeAll {
    $repoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    Import-Module (Join-Path $repoRoot 'SCRIPTS\Compliance\Kivigi-CrossReference.psm1') -Force -DisableNameChecking

    function New-Set {
        $fw = [PSCustomObject]@{
            framework = [PSCustomObject]@{ version = 'test' }
            controls  = @(
                [PSCustomObject]@{ id = 'C1'; titleKey = 'k.c1'; gapCategory = 'obs' }
                [PSCustomObject]@{ id = 'C2'; titleKey = 'k.c2'; gapCategory = 'obs' }
                [PSCustomObject]@{ id = 'C3'; titleKey = 'k.c3'; gapCategory = 'org' }
            )
        }
        $map = @(
            [PSCustomObject]@{ rule = 'R1'; iso27001 = [PSCustomObject]@{ controls = @('C1'); confidence = 'high' } }
            [PSCustomObject]@{ rule = 'R2'; iso27001 = [PSCustomObject]@{ controls = @('C1', 'C2'); confidence = 'medium' } }
            [PSCustomObject]@{ rule = 'R3'; iso27001 = [PSCustomObject]@{ controls = @(); confidence = $null } }
        )
        return @{ Frameworks = @{ iso27001 = $fw }; Mappings = $map }
    }

    function Get-State {
        param([hashtable]$Verdicts, [string]$Control)
        $p = Get-FrameworkPosture -Verdicts $Verdicts -FrameworkId 'iso27001' -Set (New-Set)
        return ($p.Controls | Where-Object { $_.Id -eq $Control })
    }
}

AfterAll { Remove-Module 'Kivigi-CrossReference' -Force -ErrorAction SilentlyContinue }

Describe 'Cross-reference posture' -Tag 'Fast' {

    It 'only an observed defect makes the control an issue; a gap leaves it partial' {
        (Get-State @{ R1 = 'ok'; R2 = 'gap' } 'C1').State    | Should -Be 'partial'
        (Get-State @{ R1 = 'defect'; R2 = 'ok' } 'C1').State | Should -Be 'issue'
    }

    It 'partial application without a gap makes it partial' {
        (Get-State @{ R1 = 'ok'; R2 = 'partial' } 'C1').State | Should -Be 'partial'
    }

    It 'it is clear only when every assessable measure found nothing' {
        (Get-State @{ R1 = 'ok'; R2 = 'ok' } 'C1').State | Should -Be 'clear'
    }

    It 'a measure that could not be observed neither clears nor fails the control' {
        (Get-State @{ R1 = 'blind'; R2 = 'hp' } 'C1').State | Should -Be 'notAssessed'
        (Get-State @{ R1 = 'ok'; R2 = 'blind' } 'C1').State | Should -Be 'clear'
        (Get-State @{ R1 = 'ok'; R2 = 'blind' } 'C1').JudgedRules | Should -Be @('R1')
    }

    It 'a measure missing from the report counts as not observed' {
        (Get-State @{} 'C2').State | Should -Be 'notAssessed'
    }

    It 'the weakest assessed mapping sets the confidence' {
        (Get-State @{ R1 = 'ok'; R2 = 'ok' } 'C1').Confidence    | Should -Be 'medium'
        (Get-State @{ R1 = 'ok'; R2 = 'blind' } 'C1').Confidence | Should -Be 'high'
        (Get-State @{ R1 = 'hp'; R2 = 'hp' } 'C1').Confidence    | Should -BeNullOrEmpty
    }

    It 'reports every control, in order, and says which have no mapping at all' {
        $p = Get-FrameworkPosture -Verdicts @{ R1 = 'ok' } -FrameworkId 'iso27001' -Set (New-Set)
        @($p.Controls.Id) | Should -Be @('C1', 'C2', 'C3')
        ($p.Controls | Where-Object { $_.Id -eq 'C3' }).Mapped | Should -BeFalse
        ($p.Controls | Where-Object { $_.Id -eq 'C3' }).GapCategory | Should -Be 'org'
    }

    It 'the summary adds up' {
        $p = Get-FrameworkPosture -Verdicts @{ R1 = 'defect'; R2 = 'ok' } -FrameworkId 'iso27001' -Set (New-Set)
        $s = $p.Summary
        ($s.Issue + $s.Partial + $s.Clear + $s.NotAssessed) | Should -Be $s.Total
        $s.Issue  | Should -Be 1
        $s.Clear  | Should -Be 1
        $s.Mapped | Should -Be 2
    }

    It 'lists Regulation sections in numeric order' {
        $set = New-Set
        $set.Mappings = @(
            [PSCustomObject]@{ rule = 'R1'; iso27001 = [PSCustomObject]@{ controls = @('C1'); confidence = 'high'; irSections = @('13.2', '6.10') } }
            [PSCustomObject]@{ rule = 'R2'; iso27001 = [PSCustomObject]@{ controls = @('C1'); confidence = 'high'; irSections = @('4.2', '6.9') } }
        )
        $p = Get-FrameworkPosture -Verdicts @{} -FrameworkId 'iso27001' -Set $set
        @($p.Controls[0].IrSections) | Should -Be @('4.2', '6.9', '6.10', '13.2')
    }

    It 'reads the verdicts out of report-data.json' {
        $rd = [PSCustomObject]@{ ModuleDetails = @(
            [PSCustomObject]@{ Rules = @([PSCustomObject]@{ Id = 'R1'; FindingClass = 'ok' }) }
            [PSCustomObject]@{ Rules = @([PSCustomObject]@{ Id = 'R2'; FindingClass = 'gap' }) }
        ) }
        $v = Get-RuleVerdicts -ReportData $rd
        $v['R1'] | Should -Be 'ok'
        $v['R2'] | Should -Be 'gap'
    }
}
