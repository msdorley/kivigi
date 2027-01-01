#Requires -Version 5.1
<#
    Kivigi - Change journal and AutoFix undo

    The PC in these tests is a fake: functions that stand in for the Windows
    commands, defined before the module is used. A function wins over a cmdlet
    of the same name, so nothing here can reach the real settings. The registry
    tests use Pester's own temporary key.

    The last block does change real settings, and puts them back. It runs only
    on GitHub's disposable machines, never on a technician's PC.
#>

BeforeDiscovery {
    $script:OnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
    $script:Hosted    = $script:OnWindows -and $env:GITHUB_ACTIONS -eq 'true'
    $script:IsAdmin   = $false
    if ($script:OnWindows) {
        $script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $script:Core     = Join-Path $script:RepoRoot 'SCRIPTS/Core'
    $script:AutoFix  = Join-Path $script:Core 'Invoke-AutoFix.ps1'
    Import-Module (Join-Path $script:Core 'Kivigi-ChangeJournal.psm1') -Force -DisableNameChecking
    $script:Rules = Get-FixRuleTable -Path $script:AutoFix
    $script:FakeNames = @('Get-MpPreference', 'Set-MpPreference', 'Add-MpPreference', 'Remove-MpPreference', 'Get-LocalUser', 'Enable-LocalUser',
        'Disable-LocalUser', 'Get-SmbServerConfiguration', 'Set-SmbServerConfiguration', 'Get-Service', 'Set-Service', 'Start-Service', 'Stop-Service',
        'Get-WindowsOptionalFeature', 'Enable-WindowsOptionalFeature', 'Disable-WindowsOptionalFeature', 'Get-NetFirewallProfile', 'Set-NetFirewallProfile',
        'Get-NetConnectionProfile', 'Set-NetConnectionProfile', 'auditpol.exe', 'sc.exe', 'w32tm.exe')

    function New-FakePc {
        $global:KvPc = @{
            Mp = @{ EnableNetworkProtection = 2; EnableControlledFolderAccess = 0; PUAProtection = 0 }; Asr = [ordered]@{}
            Guest = $true; Smb1 = $true; Service = @{ StartType = 'Manual'; Status = 'Running' }
            Features = @{ MicrosoftWindowsPowerShellV2Root = 'Enabled'; MicrosoftWindowsPowerShellV2 = 'Enabled' }
            Audit = 1; Firewall = [ordered]@{ Domain = 'True'; Private = 'NotConfigured'; Public = 'False' }
            Nets = @([PSCustomObject]@{ Name = 'Cabinet'; InterfaceAlias = 'Ethernet'; IPv4Connectivity = 'Internet'; NetworkCategory = 'Public' },
                     [PSCustomObject]@{ Name = 'Labo'; InterfaceAlias = 'Wi-Fi'; IPv4Connectivity = 'LocalNetwork'; NetworkCategory = 'Public' })
            Stuck = $false
        }
    }
    function Install-Fakes {
        function global:Get-MpPreference { [CmdletBinding()] param()
            $o = @{} + $global:KvPc.Mp
            $o.AttackSurfaceReductionRules_Ids = @($global:KvPc.Asr.Keys); $o.AttackSurfaceReductionRules_Actions = @($global:KvPc.Asr.Values)
            [PSCustomObject]$o }
        function global:Set-MpPreference { [CmdletBinding()] param($EnableNetworkProtection, $EnableControlledFolderAccess, $PUAProtection)
            if ($global:KvPc.Stuck) { return }
            foreach ($k in @('EnableNetworkProtection', 'EnableControlledFolderAccess', 'PUAProtection')) {
                if ($PSBoundParameters.ContainsKey($k)) { $global:KvPc.Mp[$k] = [array]::IndexOf(@('Disabled', 'Enabled', 'AuditMode'), [string]$PSBoundParameters[$k]) } } }
        function global:Add-MpPreference { [CmdletBinding()] param($AttackSurfaceReductionRules_Ids, $AttackSurfaceReductionRules_Actions)
            $global:KvPc.Asr[[string]$AttackSurfaceReductionRules_Ids] = @{ Disabled = 0; Enabled = 1; AuditMode = 2; Warn = 6 }[[string]$AttackSurfaceReductionRules_Actions] }
        function global:Remove-MpPreference { [CmdletBinding()] param($AttackSurfaceReductionRules_Ids) $global:KvPc.Asr.Remove([string]$AttackSurfaceReductionRules_Ids) }
        function global:Get-LocalUser { [CmdletBinding()] param() [PSCustomObject]@{ Name = 'Invite'; SID = 'S-1-5-21-1-2-3-501'; Enabled = $global:KvPc.Guest } }
        function global:Enable-LocalUser { [CmdletBinding()] param([Parameter(ValueFromPipeline)]$U) process { $global:KvPc.Guest = $true } }
        function global:Disable-LocalUser { [CmdletBinding()] param([Parameter(ValueFromPipeline)]$U) process { $global:KvPc.Guest = $false } }
        function global:Get-SmbServerConfiguration { [CmdletBinding()] param() [PSCustomObject]@{ EnableSMB1Protocol = $global:KvPc.Smb1 } }
        function global:Set-SmbServerConfiguration { [CmdletBinding()] param([bool]$EnableSMB1Protocol, [switch]$Force) $global:KvPc.Smb1 = $EnableSMB1Protocol }
        function global:Get-Service { [CmdletBinding()] param($Name) [PSCustomObject]@{ Name = 'RemoteRegistry'; StartType = $global:KvPc.Service.StartType; Status = $global:KvPc.Service.Status } }
        function global:Set-Service { [CmdletBinding()] param($Name, $StartupType) $global:KvPc.Service.StartType = $StartupType }
        function global:Start-Service { [CmdletBinding()] param($Name) $global:KvPc.Service.Status = 'Running' }
        function global:Stop-Service { [CmdletBinding()] param($Name, [switch]$Force) $global:KvPc.Service.Status = 'Stopped' }
        function global:Get-WindowsOptionalFeature { [CmdletBinding()] param([switch]$Online, $FeatureName) if ($global:KvPc.Features.ContainsKey($FeatureName)) { [PSCustomObject]@{ State = $global:KvPc.Features[$FeatureName] } } }
        function global:Enable-WindowsOptionalFeature { [CmdletBinding()] param([switch]$Online, $FeatureName, [switch]$NoRestart) $global:KvPc.Features[$FeatureName] = 'EnablePending' }
        function global:Disable-WindowsOptionalFeature { [CmdletBinding()] param([switch]$Online, $FeatureName, [switch]$NoRestart)
            # Turning the parent off turns the child off, as in Windows.
            foreach ($k in @($global:KvPc.Features.Keys)) { if ($k -like "$($FeatureName -replace 'Root$', '')*") { $global:KvPc.Features[$k] = 'DisablePending' } } }
        function global:Get-NetFirewallProfile { [CmdletBinding()] param() foreach ($k in $global:KvPc.Firewall.Keys) { [PSCustomObject]@{ Name = $k; Enabled = $global:KvPc.Firewall[$k] } } }
        function global:Set-NetFirewallProfile { [CmdletBinding()] param($Name, $Profile, $Enabled) foreach ($k in @($Name) + @($Profile)) { if ($k) { $global:KvPc.Firewall[$k] = "$Enabled" } } }
        function global:Get-NetConnectionProfile { [CmdletBinding()] param() $global:KvPc.Nets }
        function global:Set-NetConnectionProfile { [CmdletBinding()] param([Parameter(ValueFromPipeline)]$P, $NetworkCategory) process { $P.NetworkCategory = $NetworkCategory } }
        function global:sc.exe { }
        function global:w32tm.exe { }
        function global:auditpol.exe {
            if ("$($args[0])" -eq '/set') { $global:KvPc.Audit = [int]("$args" -match '/success:enable') + 2 * [int]("$args" -match '/failure:enable'); return }
            $f = "$($args[1])" -replace '^/file:', ''
            Set-Content -LiteralPath $f -Value ('PC,System,Ouvrir la session,{0CCE9215-69AE-11D9-BED3-505054503030},x,,' + $global:KvPc.Audit) }
    }
    function Remove-Fakes { foreach ($n in $script:FakeNames) { Remove-Item -LiteralPath "function:\$n" -ErrorAction SilentlyContinue } }

    function New-TestJournal { New-ChangeJournal -Folder (Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))) -Tool 'test' -Technician 'T' }
    # A record re-read from disk, as undo gets it.
    function Get-SavedEntry { param($Journal) @((Read-ChangeRecord -Path $Journal.Path).Entries)[-1] }
    function Edit-Record {
        # Modifies a record and signs it again, as a determined person could.
        param([string]$Path, [scriptblock]$Change)
        $r = Read-ChangeRecord -Path $Path
        & $Change $r
        InModuleScope Kivigi-ChangeJournal -Parameters @{ R = $r; P = $Path } { param($R, $P) Save-ChangeRecord -Journal @{ Path = $P; Record = $R } }
    }
}
AfterAll {
    Remove-Fakes
    Remove-Variable -Name KvPc -Scope Global -ErrorAction SilentlyContinue
    Remove-Module Kivigi-ChangeJournal -ErrorAction SilentlyContinue
}

Describe 'Every fix says how it is undone' -Tag 'Fast' {
    It 'loads the rules without running AutoFix' { $script:Rules.Count | Should -BeGreaterThan 20 }

    It 'has either what it changes or why it cannot be undone, never both or neither' {
        $bad = @($script:Rules.Values | Where-Object { [bool]$_.Touches -eq [bool]$_.NoUndo } | ForEach-Object { $_.Id })
        $bad | Should -BeNullOrEmpty
    }
    It 'gives a real reason for each fix that cannot be undone' {
        $other = Get-NoUndoReason -Code 'x'
        foreach ($r in @($script:Rules.Values | Where-Object { $_.NoUndo })) { Get-NoUndoReason -Code $r.NoUndo | Should -Not -Be $other -Because $r.Id }
    }
    It 'records every registry value a fix writes' {
        foreach ($r in @($script:Rules.Values | Where-Object { $_.Touches })) {
            foreach ($m in [regex]::Matches("$($r.Fix)", "ItemProperty\b[^;]*?-Name '(\w+)'")) {
                @($r.Touches | ForEach-Object { $_.Name }) | Should -Contain $m.Groups[1].Value -Because $r.Id
            }
        }
    }
    It 'records every Defender preference a fix writes' {
        foreach ($r in @($script:Rules.Values | Where-Object { $_.Touches })) {
            foreach ($m in [regex]::Matches("$($r.Fix)", 'Set-MpPreference -(\w+)')) { $r.Touches[0].Name | Should -Be $m.Groups[1].Value -Because $r.Id }
            foreach ($m in [regex]::Matches("$($r.Fix)", "Rules_Ids '([^']+)'"))      { $r.Touches[0].Name | Should -Be $m.Groups[1].Value -Because $r.Id }
        }
    }
    It 'never empties a registry key that exists' {
        foreach ($r in $script:Rules.Values) {
            if ("$($r.Fix)" -match 'New-Item\s') { "$($r.Fix)" | Should -Match 'if\(-not\(Test-Path [^)]+\)\)\{New-Item' -Because $r.Id }
        }
    }
    It 'never touches or records the automatic logon password' {
        $script:Rules['SEC-006'].NoUndo | Should -Be 'password'
        $script:Rules['SEC-006'].Touches | Should -BeNullOrEmpty
    }
}

Describe 'Undo puts back the exact previous state' -Tag 'Fast' {
    BeforeEach { Install-Fakes; New-FakePc; Mock Get-PcIdentity -ModuleName Kivigi-ChangeJournal { 'a' * 64 } }

    It '<Id>: <Was>' -TestCases @(
        @{ Id = 'SEC-001'; Was = 'guest account on';                    Read = { $global:KvPc.Guest };                    Before = 'True' }
        @{ Id = 'SEC-002'; Was = 'SMB 1 on';                            Read = { $global:KvPc.Smb1 };                     Before = 'True' }
        @{ Id = 'SEC-007'; Was = 'service manual and running';          Read = { $global:KvPc.Service.StartType + ' ' + $global:KvPc.Service.Status }; Before = 'Manual Running' }
        @{ Id = 'SEC-008'; Was = 'network protection in audit mode';    Read = { $global:KvPc.Mp.EnableNetworkProtection }; Before = '2' }
        @{ Id = 'SEC-009'; Was = 'controlled folder access off';        Read = { $global:KvPc.Mp.EnableControlledFolderAccess }; Before = '0' }
        @{ Id = 'SEC-010'; Was = 'unwanted applications off';           Read = { $global:KvPc.Mp.PUAProtection };         Before = '0' }
        @{ Id = 'SEC-014'; Was = 'the rule did not exist';              Read = { $global:KvPc.Asr.Count };                Before = '0' }
        @{ Id = 'SEC-015'; Was = 'the rule in warn mode';               Read = { $global:KvPc.Asr['c1db55ab-c21a-4637-bb3f-a12568109d35'] }; Before = '6'
           Setup = { $global:KvPc.Asr['c1db55ab-c21a-4637-bb3f-a12568109d35'] = 6 } }
        @{ Id = 'SEC-013'; Was = 'PowerShell 2 present';                Read = { @($global:KvPc.Features.Values | Where-Object { $_ -like 'Enable*' }).Count }; Before = '2' }
        @{ Id = 'SEC-017'; Was = 'only successful logons audited';      Read = { $global:KvPc.Audit };                    Before = '1' }
        @{ Id = 'NET-001'; Was = 'public network';                      Read = { @($global:KvPc.Nets | ForEach-Object { $_.NetworkCategory }) -join ' ' }; Before = 'Public Public' }
        @{ Id = 'NET-003'; Was = 'one profile on, one unset, one off';  Read = { @($global:KvPc.Firewall.Values) -join ' ' }; Before = 'True NotConfigured False' }
    ) {
        param($Id, $Was, $Read, $Before, $Setup)
        if ($Setup) { & $Setup }
        $rule = $script:Rules[$Id]
        "$(& $Read)" | Should -Be $Before
        $j = New-TestJournal
        $e = Add-JournalEntry -Journal $j -Rule $rule
        if ($Id -eq 'SEC-017') { auditpol.exe /set x /success:enable /failure:enable } else { & $rule.Fix }
        "$(& $Read)" | Should -Not -Be $Before -Because 'the fix must have changed the fake PC'
        Complete-JournalEntry -Journal $j -Entry $e -Rule $rule -Verified $true

        $r = Undo-JournalEntry -Entry (Get-SavedEntry $j) -Rule $rule
        $r.Message | Should -BeNullOrEmpty
        $r.Result  | Should -Be 'Restored'
        "$(& $Read)" | Should -Be $Before
    }

    Context 'when it must not act' {
        BeforeEach {
            $script:Rule = $script:Rules['SEC-008']
            $script:J = New-TestJournal
            $script:E = Add-JournalEntry -Journal $script:J -Rule $script:Rule
            & $script:Rule.Fix
            Complete-JournalEntry -Journal $script:J -Entry $script:E -Rule $script:Rule -Verified $true
        }
        It 'leaves a setting changed again after the fix' {
            $global:KvPc.Mp.EnableNetworkProtection = 0
            $r = Undo-JournalEntry -Entry (Get-SavedEntry $script:J) -Rule $script:Rule
            $r.Result | Should -Be 'ChangedSince'
            $r.Lines[0].BeforeText | Should -Not -BeNullOrEmpty
            $global:KvPc.Mp.EnableNetworkProtection | Should -Be 0
        }
        It 'says so when the PC is already as before' {
            $global:KvPc.Mp.EnableNetworkProtection = 2
            (Undo-JournalEntry -Entry (Get-SavedEntry $script:J) -Rule $script:Rule).Result | Should -Be 'AlreadyBack'
        }
        It 'does not claim success when the PC keeps the new state' {
            $global:KvPc.Stuck = $true
            (Undo-JournalEntry -Entry (Get-SavedEntry $script:J) -Rule $script:Rule).Result | Should -Be 'NotConfirmed'
        }
        It 'changes nothing when the current state cannot be read' {
            function global:Get-MpPreference { [CmdletBinding()] param() throw 'Defender is stopped' }
            (Undo-JournalEntry -Entry (Get-SavedEntry $script:J) -Rule $script:Rule).Result | Should -Be 'Unreadable'
            $global:KvPc.Mp.EnableNetworkProtection | Should -Be 1
        }
        It 'refuses a record that names another setting, even signed again' {
            Edit-Record $script:J.Path { param($r) $r.Entries[0].Targets[0].Key = 'MpPreference|DisableRealtimeMonitoring' }
            (Undo-JournalEntry -Entry (Get-SavedEntry $script:J) -Rule $script:Rule).Result | Should -Be 'Mismatch'
            $global:KvPc.Mp.EnableNetworkProtection | Should -Be 1
        }
        It 'refuses a recorded value that is not valid' {
            Edit-Record $script:J.Path { param($r) $r.Entries[0].Targets[0].Before.Value = 9 }
            (Undo-JournalEntry -Entry (Get-SavedEntry $script:J) -Rule $script:Rule).Result | Should -Be 'Unreadable'
            $global:KvPc.Mp.EnableNetworkProtection | Should -Be 1
        }
        It 'refuses a fix this version does not know' {
            (Undo-JournalEntry -Entry (Get-SavedEntry $script:J) -Rule $null).Result | Should -Be 'Mismatch'
        }
    }

    It 'can still undo a fix that was never confirmed' {
        $rule = $script:Rules['SEC-010']; $j = New-TestJournal
        $e = Add-JournalEntry -Journal $j -Rule $rule
        & $rule.Fix
        Complete-JournalEntry -Journal $j -Entry $e -Rule $rule -Verified $false
        (Undo-JournalEntry -Entry (Get-SavedEntry $j) -Rule $rule).Result | Should -Be 'Restored'
        $global:KvPc.Mp.PUAProtection | Should -Be 0
    }
    It 'accepts that an idle service stopped by itself, but not a new start mode' {
        $rule = $script:Rules['SEC-007']; $j = New-TestJournal
        $e = Add-JournalEntry -Journal $j -Rule $rule
        & $rule.Fix
        Complete-JournalEntry -Journal $j -Entry $e -Rule $rule -Verified $true
        $global:KvPc.Service.Status = 'Running'
        (Get-EntryPlan -Entry (Get-SavedEntry $j) -Rule $rule).Result | Should -Be 'Ready'
        $global:KvPc.Service.StartType = 'Automatic'
        (Get-EntryPlan -Entry (Get-SavedEntry $j) -Rule $rule).Result | Should -Be 'ChangedSince'
    }
    It 'asks for the network when it is not connected' {
        $rule = $script:Rules['NET-001']; $j = New-TestJournal
        $e = Add-JournalEntry -Journal $j -Rule $rule
        & $rule.Fix
        Complete-JournalEntry -Journal $j -Entry $e -Rule $rule -Verified $true
        $global:KvPc.Nets[0].Name = 'Autre'
        $r = Undo-JournalEntry -Entry (Get-SavedEntry $j) -Rule $rule
        $r.Result  | Should -Be 'Unreadable'
        $r.Message | Should -Match 'Cabinet'
        $global:KvPc.Nets[0].NetworkCategory | Should -Be 'Private'
    }
    It 'keeps a fix that cannot be undone in the record, with its reason' {
        $j = New-TestJournal
        $null = Add-JournalEntry -Journal $j -Rule $script:Rules['HW-001']
        $r = Undo-JournalEntry -Entry (Get-SavedEntry $j) -Rule $script:Rules['HW-001']
        $r.Result  | Should -Be 'NotUndoable'
        $r.Message | Should -Not -BeNullOrEmpty
    }
}

Describe 'Registry settings' -Tag 'Fast' -Skip:(-not $script:OnWindows) {
    BeforeEach {
        Mock Get-PcIdentity -ModuleName Kivigi-ChangeJournal { 'a' * 64 }
        $script:Key = 'TestRegistry:\' + [guid]::NewGuid().ToString('N')
        $null = New-Item -Path $script:Key
        function Invoke-RoundTrip {
            param([string]$Path)
            $rule = @{ Id = 'T-1'; Name = 'Test'; Touches = @(@{ Kind = 'Registry'; Path = $Path; Name = 'Setting' }) }
            $j = New-TestJournal
            $e = Add-JournalEntry -Journal $j -Rule $rule
            if (-not (Test-Path $Path)) { $null = New-Item $Path -Force }
            Set-ItemProperty $Path -Name 'Setting' -Value 1 -Type DWord -Force
            Complete-JournalEntry -Journal $j -Entry $e -Rule $rule -Verified $true
            return (Undo-JournalEntry -Entry (Get-SavedEntry $j) -Rule $rule)
        }
    }
    It 'removes a value that did not exist and keeps its neighbours' {
        $null = New-ItemProperty $script:Key -Name 'Other' -Value 'kept' -PropertyType String
        (Invoke-RoundTrip $script:Key).Result | Should -Be 'Restored'
        (Get-Item $script:Key).GetValueNames() | Should -Be @('Other')
    }
    It 'removes the keys the fix had to create, and only those' {
        (Invoke-RoundTrip "$script:Key\A\B").Result | Should -Be 'Restored'
        Test-Path "$script:Key\A" | Should -BeFalse
        Test-Path $script:Key     | Should -BeTrue
    }
    It 'keeps an empty key that was there before' {
        $null = New-Item "$script:Key\A"
        (Invoke-RoundTrip "$script:Key\A").Result | Should -Be 'Restored'
        Test-Path "$script:Key\A" | Should -BeTrue
    }
    It 'restores the type and the data: <Type>' -TestCases @(
        @{ Type = 'DWord';        Value = 0 }
        @{ Type = 'DWord';        Value = -1 }
        @{ Type = 'QWord';        Value = 5000000000 }
        @{ Type = 'String';       Value = '' }
        @{ Type = 'String';       Value = 'time.windows.com,0x9' }
        @{ Type = 'ExpandString'; Value = '%SystemRoot%\x' }
        @{ Type = 'MultiString';  Value = @('one') }
        @{ Type = 'MultiString';  Value = @('one', 'two') }
        @{ Type = 'Binary';       Value = [byte[]](0, 255, 7) }
    ) {
        param($Type, $Value)
        $null = New-ItemProperty $script:Key -Name 'Setting' -Value $Value -PropertyType $Type
        (Invoke-RoundTrip $script:Key).Result | Should -Be 'Restored'
        $k = Get-Item $script:Key
        "$($k.GetValueKind('Setting'))" | Should -Be $Type
        @($k.GetValue('Setting', $null, 'DoNotExpandEnvironmentNames')) | Should -Be @($Value)
    }
}

Describe 'The record' -Tag 'Fast' {
    BeforeEach {
        Install-Fakes; New-FakePc
        Mock Get-PcIdentity -ModuleName Kivigi-ChangeJournal { 'a' * 64 }
        $script:J = New-TestJournal
        $script:E = Add-JournalEntry -Journal $script:J -Rule $script:Rules['SEC-008']
    }
    It 'is on disk before the fix, with the state of that moment' {
        $e = Get-SavedEntry $script:J
        $e.Status | Should -Be 'Started'
        $e.Targets[0].Before.Value | Should -Be 2
    }
    It 'keeps every fix of the session' {
        $null = Add-JournalEntry -Journal $script:J -Rule $script:Rules['SEC-001']
        @((Read-ChangeRecord -Path $script:J.Path).Entries | ForEach-Object { $_.Id }) | Should -Be @('SEC-008', 'SEC-001')
    }
    It 'is refused when it is missing' { { Read-ChangeRecord -Path (Join-Path $TestDrive 'none.json') } | Should -Throw }
    It 'is refused when one character changed' {
        $t = [System.IO.File]::ReadAllText($script:J.Path)
        $n = [regex]::Replace($t, '("Value":\s*)2', '${1}1'); $n | Should -Not -Be $t
        [System.IO.File]::WriteAllText($script:J.Path, $n)
        (Get-ChangeRecordInfo -Path $script:J.Path -Machine ('a' * 64)).State | Should -Be 'Damaged'
    }
    It 'is refused when it is cut short' {
        $t = [System.IO.File]::ReadAllText($script:J.Path)
        [System.IO.File]::WriteAllText($script:J.Path, $t.Substring(0, $t.Length - 20))
        (Get-ChangeRecordInfo -Path $script:J.Path -Machine ('a' * 64)).State | Should -Be 'Damaged'
    }
    It 'is not usable on another PC, whatever its name' {
        (Get-ChangeRecordInfo -Path $script:J.Path -Machine ('b' * 64)).State | Should -Be 'OtherPC'
        (Get-ChangeRecordInfo -Path $script:J.Path -Machine ('a' * 64)).State | Should -Be 'Pending'
    }
    It 'survives the stick being pulled out between two writes' {
        Move-Item -LiteralPath $script:J.Path -Destination "$($script:J.Path).old"
        (Get-ChangeRecordInfo -Path $script:J.Path -Machine ('a' * 64)).State | Should -Be 'Pending'
        @(Get-ChangeRecord -Folder (Split-Path $script:J.Path -Parent) -Machine ('a' * 64)).Count | Should -Be 1
    }
    It 'notes what was undone' {
        $info = Get-ChangeRecordInfo -Path $script:J.Path -Machine ('a' * 64)
        Set-EntryUndone -Info $info -Entry $info.Record.Entries[0]
        (Get-ChangeRecordInfo -Path $script:J.Path -Machine ('a' * 64)).State | Should -Be 'Done'
    }
    It 'contains no password, only that the fix was applied' {
        $null = Add-JournalEntry -Journal $script:J -Rule $script:Rules['SEC-006']
        [System.IO.File]::ReadAllText($script:J.Path) | Should -Not -Match 'DefaultPassword'
        (Get-SavedEntry $script:J).NoUndo | Should -Be 'password'
    }
}

Describe 'Which PC' -Tag 'Fast' {
    BeforeAll { $script:CimStub = $false; if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function global:Get-CimInstance { }; $script:CimStub = $true } }
    AfterAll  { if ($script:CimStub) { Remove-Item function:\Get-CimInstance } }
    BeforeEach {
        $global:KvId = @{ Guid = 'g-1'; Uuid = 'u-1' }
        Mock Get-ItemProperty -ModuleName Kivigi-ChangeJournal { [PSCustomObject]@{ MachineGuid = $global:KvId.Guid } }
        Mock Get-CimInstance  -ModuleName Kivigi-ChangeJournal { [PSCustomObject]@{ UUID = $global:KvId.Uuid } }
    }
    AfterEach { Remove-Variable KvId -Scope Global }
    It 'tells apart two PCs installed from the same image, and a reinstalled PC' {
        $a = Get-PcIdentity
        $global:KvId.Uuid = 'u-2'; $b = Get-PcIdentity
        $global:KvId = @{ Guid = 'g-2'; Uuid = 'u-1' }; $c = Get-PcIdentity
        @($a, $b, $c | Sort-Object -Unique).Count | Should -Be 3
        $a | Should -Match '^[0-9a-f]{64}$'
    }
    It 'does not guess when the PC cannot be identified' {
        $global:KvId.Uuid = ''
        { Get-PcIdentity } | Should -Throw
        { New-TestJournal } | Should -Throw
    }
}

Describe 'No record, no change' -Tag 'Fast' {
    BeforeAll {
        function Get-FunctionText {
            param([string]$File, [string]$Name)
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Core $File), [ref]$null, [ref]$null)
            $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }.GetNewClosure(), $true).Extent.Text
        }
        function L { param($Key, $Default, $Vars) $Default }
        function Get-FixText { param($Rule, [switch]$Desc) $Rule.Name }
    }
    BeforeEach {
        Install-Fakes; New-FakePc
        $script:FixResults = [System.Collections.ArrayList]::new(); $script:ChangeLog = [System.Collections.ArrayList]::new()
        Mock Get-PcIdentity -ModuleName Kivigi-ChangeJournal { 'a' * 64 }
        $global:KvApplied = 0
        $script:Probe = @{ Id = 'T-1'; Name = 'Probe'; Desc = ''; Domain = 'Security'; Level = 'Safe'; Impact = 1; Reboot = $false
            Fix = { $global:KvApplied++ }; Verify = { $true }; Touches = @(@{ Kind = 'MpPreference'; Name = 'PUAProtection' }) }
    }
    AfterEach { Remove-Variable KvApplied -Scope Global }

    It 'AutoFix applies a fix once its state is recorded' {
        . ([scriptblock]::Create((Get-FunctionText 'Invoke-AutoFix.ps1' 'Apply-Fixes')))
        $j = New-TestJournal
        $null = Apply-Fixes -Fixes @($script:Probe) -DryRun $false -Journal $j 6>$null
        $global:KvApplied | Should -Be 1
        (Get-SavedEntry $j).Status | Should -Be 'Applied'
    }
    It 'AutoFix does not apply a fix when <Why>' -TestCases @(
        @{ Why = 'its state cannot be read'; Break = { param($j) function global:Get-MpPreference { [CmdletBinding()] param() throw 'stopped' } } }
        @{ Why = 'the record cannot be written'; Break = { param($j) Remove-Item -LiteralPath (Split-Path $j.Path -Parent) -Recurse } }
    ) {
        param($Why, $Break)
        . ([scriptblock]::Create((Get-FunctionText 'Invoke-AutoFix.ps1' 'Apply-Fixes')))
        $j = New-TestJournal
        & $Break $j
        $r = Apply-Fixes -Fixes @($script:Probe) -DryRun $false -Journal $j 6>$null
        $global:KvApplied | Should -Be 0
        $r.Failed | Should -Be 1
        $script:FixResults[0].Status | Should -Be 'Failed'
    }
    It 'AutoFix does not apply a rule that does not say what it changes' {
        $script:Probe.Remove('Touches')
        { Add-JournalEntry -Journal (New-TestJournal) -Rule $script:Probe } | Should -Throw
    }
    It 'a dry run writes no record and changes nothing' {
        . ([scriptblock]::Create((Get-FunctionText 'Invoke-AutoFix.ps1' 'Apply-Fixes')))
        $null = Apply-Fixes -Fixes @($script:Probe) -DryRun $true 6>$null
        $global:KvApplied | Should -Be 0
    }
    It 'AutoFix Plan records first too, and stops when it cannot' {
        . ([scriptblock]::Create((Get-FunctionText 'Invoke-AutoFixPlan.ps1' 'Complete-PlanRecord')))
        . ([scriptblock]::Create((Get-FunctionText 'Invoke-AutoFixPlan.ps1' 'Invoke-OneFix')))
        $ReportsPath = Join-Path $TestDrive 'plan'
        $script:Journal = $null
        (Invoke-OneFix -Rule $script:Probe 6>$null).Outcome | Should -Be 'Applied'
        (Get-SavedEntry $script:Journal).Status | Should -Be 'Applied'
        function global:Get-MpPreference { [CmdletBinding()] param() throw 'stopped' }
        (Invoke-OneFix -Rule $script:Probe 6>$null).Outcome | Should -Be 'Failed'
        $global:KvApplied | Should -Be 1
    }
}

Describe 'Invoke-AutoFixUndo.ps1' -Tag 'Slow' -Skip:(-not $script:OnWindows) {
    BeforeAll {
        # A copy of the stick in a temporary folder; the PC is real for its
        # identity only, every setting is fake.
        $script:Stick = Join-Path $TestDrive 'stick'
        $null = New-Item (Join-Path $script:Stick 'SCRIPTS\Core') -ItemType Directory -Force
        Copy-Item (Join-Path $script:Core '*') (Join-Path $script:Stick 'SCRIPTS\Core') -Include *.ps1, *.psm1
        Copy-Item (Join-Path $script:RepoRoot 'CONFIG') $script:Stick -Recurse
        $script:Undo = Join-Path $script:Stick 'REPORTS\Undo'
        function Invoke-Undo {
            param([hashtable]$With = @{}, [string]$Answer = 'N')
            $global:KvAnswer = $Answer
            function global:Read-Host { $global:KvAnswer }
            try {
                $out = & (Join-Path $script:Stick 'SCRIPTS\Core\Invoke-AutoFixUndo.ps1') @With 6>&1 | Out-String
                return [PSCustomObject]@{ Code = $LASTEXITCODE; Text = $out }
            } finally {
                # The script loaded the copy of the journal that is on the fake stick.
                Get-Module Kivigi-ChangeJournal | Remove-Module
                Import-Module (Join-Path $script:Core 'Kivigi-ChangeJournal.psm1') -Force -DisableNameChecking
                Remove-Item function:\Read-Host; Remove-Variable KvAnswer -Scope Global }
        }
        function New-Session {
            $j = New-ChangeJournal -Folder $script:Undo -Tool 'AutoFix'
            foreach ($id in @('SEC-008', 'HW-001')) {
                $e = Add-JournalEntry -Journal $j -Rule $script:Rules[$id]
                if ($id -eq 'SEC-008') { & $script:Rules[$id].Fix }
                Complete-JournalEntry -Journal $j -Entry $e -Rule $script:Rules[$id] -Verified $true
            }
            return $j
        }
    }
    BeforeEach { Install-Fakes; New-FakePc; if (Test-Path $script:Undo) { Remove-Item $script:Undo -Recurse } }

    It 'refuses when there is no record' {
        (Invoke-Undo).Code | Should -Be 2
        (Invoke-Undo @{ Record = (Join-Path $script:Undo 'x.json') }).Code | Should -Be 2
    }
    It 'refuses a record of another PC and names that PC' {
        $j = New-Session
        Edit-Record $j.Path { param($r) $r.Machine = 'b' * 64; $r.Computer = 'PC-COMPTA-03' }
        foreach ($w in @(@{}, @{ Record = $j.Path })) {
            $r = Invoke-Undo $w -Answer 'Y'
            $r.Code | Should -Be 2
            $r.Text | Should -Match 'PC-COMPTA-03'
        }
        $global:KvPc.Mp.EnableNetworkProtection | Should -Be 1
    }
    It 'refuses a damaged record' {
        $j = New-Session
        Add-Content -LiteralPath $j.Path -Value ' '
        (Invoke-Undo @{ Record = $j.Path } -Answer 'Y').Code | Should -Be 2
        $global:KvPc.Mp.EnableNetworkProtection | Should -Be 1
    }
    It 'lists without changing anything, and a No changes nothing' {
        $null = New-Session
        $r = Invoke-Undo @{ List = $true } -Answer 'Y'
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'EnableNetworkProtection'
        $null = Invoke-Undo -Answer 'N'
        $global:KvPc.Mp.EnableNetworkProtection | Should -Be 1
    }
    It 'refuses a fix that is not in the record' {
        $null = New-Session
        (Invoke-Undo @{ FixId = 'SEC-001' } -Answer 'Y').Code | Should -Be 2
    }
    It 'puts the state back after a Yes, and has nothing left the second time' -Skip:(-not $script:IsAdmin) {
        $null = New-Session
        $r = Invoke-Undo -Answer 'O'
        $r.Code | Should -Be 0 -Because $r.Text
        $global:KvPc.Mp.EnableNetworkProtection | Should -Be 2
        (Invoke-Undo -Answer 'Y').Code | Should -Be 0
        $global:KvPc.Mp.EnableNetworkProtection | Should -Be 2
    }
}

Describe 'Real settings, on a disposable GitHub machine only' -Tag 'Slow' -Skip:(-not $script:Hosted) {
    BeforeAll { Remove-Fakes }

    It 'uses the real Windows commands, not the fakes' {
        # Some real commands are functions too, but those belong to a module.
        $fake = @($script:FakeNames | Where-Object { $c = Get-Command $_ -ErrorAction SilentlyContinue; $c -and "$($c.CommandType)" -eq 'Function' -and -not $c.Source })
        $fake | Should -BeNullOrEmpty
    }

    It 'identifies the machine, twice the same' { Get-PcIdentity | Should -Be (Get-PcIdentity) }

    # Not here: NET-001 and NET-003 (the machine's own connection), SEC-013
    # (slow, and absent from Windows Server 2025).
    # Some settings are first put in a state the fix has to change.
    It 'applies and undoes <_> for real' -ForEach @('SEC-001', 'SEC-002', 'SEC-005', 'SEC-007', 'SEC-008', 'SEC-009', 'SEC-010', 'SEC-011', 'SEC-012', 'SEC-014', 'SEC-017', 'ID-001') {
        $rule = $script:Rules[$_]
        switch ($_) {
            'SEC-001' { Get-LocalUser | Where-Object { "$($_.SID)" -like '*-501' } | Enable-LocalUser }
            'SEC-007' { Set-Service RemoteRegistry -StartupType Manual; Start-Service RemoteRegistry }
            'SEC-008' { Set-MpPreference -EnableNetworkProtection AuditMode -ErrorAction SilentlyContinue }
            'SEC-017' { $null = auditpol.exe /set '/subcategory:{0CCE9215-69AE-11D9-BED3-505054503030}' /success:enable /failure:disable }
        }
        $j = New-TestJournal
        try { $e = Add-JournalEntry -Journal $j -Rule $rule }
        catch { Write-Host "    [INFO] $($rule.Id) not readable here: $($_.Exception.Message)"; Set-ItResult -Skipped -Because 'this machine does not have the setting'; return }
        & $rule.Fix
        Start-Sleep -Milliseconds 400
        Complete-JournalEntry -Journal $j -Entry $e -Rule $rule -Verified $true
        $saved = Get-SavedEntry $j
        $plan  = Get-EntryPlan -Entry $saved -Rule $rule
        $r = Undo-JournalEntry -Entry $saved -Rule $rule
        Write-Host ("    {0}: {1} -> {2} ({3})" -f $rule.Id, $plan.Result, $r.Result, (@($plan.Lines | ForEach-Object { "was $($_.BeforeText), fixed to $($_.NowText)" }) -join '; '))
        $r.Result | Should -BeIn @('Restored', 'AlreadyBack') -Because $r.Message
        (Get-EntryPlan -Entry $saved -Rule $rule).Result | Should -Be 'AlreadyBack'
    }
}
