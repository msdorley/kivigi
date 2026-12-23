#Requires -Version 5.1
<#
    Kivigi - v0.11: R10 (password policy) and R15 (removable media)

    Until v0.11 both rules were permanent blind spots: no probe read them, so
    every report, on every machine, said the toolkit could not tell. These
    tests pin what the new SecurityScan checks mean to the evaluators, and that
    data collected before the probes existed still reads as a blind spot,
    never as compliant.
#>

BeforeAll {
    $script:TestsRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:RepoRoot  = Split-Path $script:TestsRoot -Parent
    $script:Build     = Join-Path $script:RepoRoot 'SCRIPTS\Compliance\Build-ANSSIData.ps1'
    $script:Scan      = Join-Path $script:RepoRoot 'SCRIPTS\Security\Invoke-SecurityScan.ps1'
    . (Join-Path $script:TestsRoot 'Get-EvaluatorSource.ps1')
    . ([scriptblock]::Create((Get-EvaluatorSource -ScriptPath $script:Build)))
    function New-Eng { param([object[]]$Checks = @()) @{ Checks = $Checks } }
    function New-Chk {
        param([string]$Category, [string]$Name, [string]$Value, [string]$Status = 'Pass')
        @{ Category = $Category; Check = $Name; Value = $Value; Status = $Status }
    }
    $script:NewEng = ${function:New-Eng}
    $script:NewChk = ${function:New-Chk}
    $script:Pw = { param($v, $st = 'Pass') & $script:NewChk 'Identity' 'Password Policy' $v $st }
}

Describe 'R10 - password policy' -Tag 'Fast' {
    It 'is a blind spot on data collected before the probe' {
        $r = Get-R10 -Sec (& $script:NewEng @())
        $r.Status | Should -Be 'pv'
        $r.FindingClass | Should -Be 'blind'
    }
    It 'is a blind spot when the probe could not run' {
        $r = Get-R10 -Sec (& $script:NewEng @((& $script:Pw 'Cannot query' 'Undetermined')))
        $r.FindingClass | Should -Be 'blind'
    }
    It 'is compliant with 12 characters, complexity and a lockout' {
        $r = Get-R10 -Sec (& $script:NewEng @((& $script:Pw 'MinLength=12; Complexity=On; MaxAgeDays=Never; History=24; LockoutThreshold=10')))
        $r.Status | Should -Be 'cv'
        $r.Detail | Should -Match '12'
    }
    It 'is a defect below 12 characters' {
        $r = Get-R10 -Sec (& $script:NewEng @((& $script:Pw 'MinLength=8; Complexity=On; MaxAgeDays=42; History=0; LockoutThreshold=10' 'Warning')))
        $r.FindingClass | Should -Be 'defect'
        $r.Detail | Should -Match '8'
    }
    It 'is a defect without lockout' {
        (Get-R10 -Sec (& $script:NewEng @((& $script:Pw 'MinLength=14; Complexity=On; MaxAgeDays=42; History=0; LockoutThreshold=0' 'Warning')))).FindingClass | Should -Be 'defect'
    }
    It 'is a defect when complexity is off' {
        (Get-R10 -Sec (& $script:NewEng @((& $script:Pw 'MinLength=12; Complexity=Off; MaxAgeDays=42; History=0; LockoutThreshold=5' 'Fail')))).FindingClass | Should -Be 'defect'
    }
    It 'unread complexity is an elevation blind spot, never compliant' {
        $r = Get-R10 -Sec (& $script:NewEng @((& $script:Pw 'MinLength=12; Complexity=Unknown; MaxAgeDays=42; History=0; LockoutThreshold=5')))
        $r.Status | Should -Be 'pv'
        $r.FindingClass | Should -Be 'blind'
        $r.Detail | Should -Match 'acces refuse|access denied'
    }
    It 'adds the Entra ID note on an Entra-joined machine' {
        $e = & $script:NewEng @(
            (& $script:Pw 'MinLength=12; Complexity=On; MaxAgeDays=42; History=0; LockoutThreshold=5'),
            (& $script:NewChk 'Identity' 'Directory Join Status' 'Azure AD: Yes | Domain: No | Workplace: No' 'Info'))
        (Get-R10 -Sec $e).Detail | Should -Match 'Entra'
    }
}

Describe 'R15 - removable media' -Tag 'Fast' {
    BeforeAll {
        $script:Rs = { param($v) & $script:NewChk 'Surface' 'Removable Storage Policy' $v 'Info' }
        $script:Ar = { param($v) & $script:NewChk 'Surface' 'AutoRun' $v 'Pass' }
        $script:Al = { param($v) & $script:NewChk 'ASR' 'AppLocker' $v 'Info' }
    }
    It 'is a blind spot on data collected before the probe' {
        $r = Get-R15 -Sec (& $script:NewEng @())
        $r.FindingClass | Should -Be 'blind'
    }
    It 'AutoRun left on is a defect' {
        $r = Get-R15 -Sec (& $script:NewEng @((& $script:Rs 'None'), (& $script:Ar 'Enabled')))
        $r.FindingClass | Should -Be 'defect'
    }
    It 'no restriction with AutoRun off is a gap' {
        $r = Get-R15 -Sec (& $script:NewEng @((& $script:Rs 'None'), (& $script:Ar 'Disabled'), (& $script:Al 'None')))
        $r.Status | Should -Be 'pv'
        $r.FindingClass | Should -Be 'gap'
    }
    It 'a restriction with AutoRun off is compliant' {
        foreach ($v in @('DenyAll', 'USBStorageDisabled', 'DenyWrite', 'BitLockerToGoRequired')) {
            (Get-R15 -Sec (& $script:NewEng @((& $script:Rs $v), (& $script:Ar 'Disabled')))).Status | Should -Be 'cv'
        }
    }
    It 'names the AppLocker state' {
        $r = Get-R15 -Sec (& $script:NewEng @((& $script:Rs 'DenyWrite'), (& $script:Ar 'Disabled'), (& $script:Al 'Enforced (Exe,Script)')))
        $r.Detail | Should -Match 'AppLocker'
    }
}

Describe 'SecurityScan carries the R10 and R15 probes' -Tag 'Fast' {
    BeforeAll { $script:Src = [System.IO.File]::ReadAllText($script:Scan) }
    It 'reads the password policy without parsing translated net accounts output' {
        $script:Src | Should -Match "-Check 'Password Policy'"
        $script:Src | Should -Match 'NetUserModalsGet'
    }
    It 'reads removable storage, AutoRun and AppLocker' {
        $script:Src | Should -Match "-Check 'Removable Storage Policy'"
        $script:Src | Should -Match "-Check 'AutoRun'"
        $script:Src | Should -Match "-Check 'AppLocker'"
    }
    It 'cleans up the secedit export, which holds the whole security policy' {
        $script:Src | Should -Match 'Remove-Item -LiteralPath \$cfg'
    }
}
