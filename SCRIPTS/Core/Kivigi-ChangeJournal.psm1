# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - Change journal: what a PC was like before AutoFix changed it.
.DESCRIPTION
    Before each fix, AutoFix and AutoFix Plan write the previous state of the
    settings the fix touches to REPORTS\Undo, on the stick. Invoke-AutoFixUndo
    puts exactly that state back, including "the setting did not exist", then
    reads the PC again to confirm it.

    Each fix rule in Invoke-AutoFix.ps1 says what it touches:
        Touches = @(@{ Kind='Registry'; Path='HKLM:\...'; Name='...' })
    or why it cannot be undone:
        NoUndo  = 'files'

    RULES THIS MODULE KEEPS

    1. No record, no change. A state that cannot be read, or a record that
       cannot be written and read back, stops the fix before it is applied.
    2. A record gives values, never places. What to restore comes from the
       fix rules in the code, so a modified record cannot reach another
       registry key or service.
    3. A record belongs to one PC. The PC is recognised by its Windows
       installation and its hardware, not by its name.
    4. Nothing done by someone else is overwritten. A setting that is no longer
       as the fix left it is reported, not restored.
    5. Secrets are not recorded. The automatic logon password is erased by its
       fix and its value is never read.
#>
Set-StrictMode -Version 1.0

Import-Module (Join-Path $PSScriptRoot 'Kivigi-WindowsProbes.psm1') -DisableNameChecking -ErrorAction Stop

$script:SchemaVersion = 1
$script:NoDigest      = '0' * 64
$script:Utf8          = New-Object System.Text.UTF8Encoding($false)

$script:MpNames = @{
    EnableNetworkProtection      = @('Disabled', 'Enabled', 'AuditMode')
    EnableControlledFolderAccess = @('Disabled', 'Enabled', 'AuditMode', 'BlockDiskModificationOnly', 'AuditDiskModificationOnly')
    PUAProtection                = @('Disabled', 'Enabled', 'AuditMode')
}
# 5 (not configured) is the same as a rule that is not listed.
$script:AsrNames       = @{ 0 = 'Disabled'; 1 = 'Enabled'; 2 = 'AuditMode'; 6 = 'Warn' }
$script:RegistryTypes  = @('String', 'ExpandString', 'MultiString', 'Binary', 'DWord', 'QWord')
$script:ServiceStarts  = @('Automatic', 'Manual', 'Disabled')
$script:FirewallNames  = @('Domain', 'Private', 'Public')
$script:FirewallValues = @('True', 'False', 'NotConfigured')

function L {
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [string]$Default,
        [hashtable]$Vars
    )
    $text = $Default
    if (Get-Command Get-LocaleString -ErrorAction SilentlyContinue) {
        try { $text = Get-LocaleString -Key $Key -Default $Default } catch { $text = $Default }
    }
    if ($Vars) { foreach ($k in $Vars.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Vars[$k]) } }
    return $text
}

function Get-TextDigest {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($script:Utf8.GetBytes($Text))) -replace '-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

# ============================================================
# WHICH PC
# ============================================================
function Get-PcIdentity {
    <#
    .SYNOPSIS
        Identifies this PC by its Windows installation and its hardware.
        Throws when either cannot be read: an unknown PC is not "this PC".
    #>
    [CmdletBinding()]
    param()
    $guid = "$((Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name 'MachineGuid' -ErrorAction Stop).MachineGuid)".Trim()
    $uuid = "$(@(Get-CimInstance -ClassName Win32_ComputerSystemProduct -ErrorAction Stop)[0].UUID)".Trim()
    if (-not $guid -or -not $uuid) { throw (L 'autoFixUndo.error.identity' 'This PC could not be identified.') }
    return (Get-TextDigest -Text ("kivigi|$guid|$uuid".ToLowerInvariant()))
}

# ============================================================
# READ ONE SETTING
# ============================================================
function Get-TargetKey {
    param([Parameter(Mandatory)] [hashtable]$Target)
    return (@($Target.Kind, $Target.Path, $Target.Name) | Where-Object { $_ }) -join '|'
}

function Get-TargetState {
    <#
    .SYNOPSIS
        Current state of one setting. Throws when it cannot be read.
    .PARAMETER Reference
        An earlier state of the same setting. Only networks need it: the ones
        to look at are the ones recorded.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Target, $Reference)

    switch ($Target.Kind) {
        'Registry' {
            $missing = @()
            $p = $Target.Path
            while ($p -and -not (Test-Path -LiteralPath $p -ErrorAction Stop)) { $missing += $p; $p = Split-Path $p -Parent }
            if (-not $p) { throw (L 'autoFixUndo.error.registry' 'The registry could not be read: {path}' @{ path = $Target.Path }) }
            $state = [ordered]@{ Exists = $false; Type = ''; Data = $null; MissingKeys = [object[]]$missing }
            if ($missing.Count -gt 0) { return $state }
            $key = Get-Item -LiteralPath $Target.Path -ErrorAction Stop
            if (@($key.GetValueNames()) -notcontains $Target.Name) { return $state }
            $type = "$($key.GetValueKind($Target.Name))"
            if ($script:RegistryTypes -notcontains $type) { throw (L 'autoFixUndo.error.type' 'Unexpected registry type {type} for {name}.' @{ type = $type; name = $Target.Name }) }
            $data = $key.GetValue($Target.Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $state.Exists = $true
            $state.Type   = $type
            $state.Data   = switch ($type) {
                'Binary'      { [Convert]::ToBase64String([byte[]]$data) }
                'MultiString' { , [object[]]@($data) }
                default       { $data }
            }
            return $state
        }
        'Service' {
            $s = @(Get-Service -ErrorAction Stop | Where-Object { $_.Name -eq $Target.Name })
            if ($s.Count -eq 0) { return [ordered]@{ Exists = $false; StartType = ''; Delayed = $false; Running = $false } }
            $start = "$($s[0].StartType)"
            if ($script:ServiceStarts -notcontains $start) { throw (L 'autoFixUndo.error.service' 'The start mode of the service {name} could not be read.' @{ name = $Target.Name }) }
            $d = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$($Target.Name)" -ErrorAction SilentlyContinue
            return [ordered]@{
                Exists = $true; StartType = $start
                Delayed = [bool]($start -eq 'Automatic' -and $d -and $d.DelayedAutostart -eq 1)
                Running = [bool]("$($s[0].Status)" -in @('Running', 'StartPending', 'ContinuePending'))
            }
        }
        'MpPreference' {
            $v = (Get-MpPreference -ErrorAction Stop).($Target.Name)
            if ("$v" -notmatch '^\d+$' -or [int]$v -ge $script:MpNames[$Target.Name].Count) { throw (L 'autoFixUndo.error.defender' 'Microsoft Defender gave no readable value for {name}.' @{ name = $Target.Name }) }
            return [ordered]@{ Value = [int]$v }
        }
        'AsrRule' {
            $p = Get-MpPreference -ErrorAction Stop
            if (-not $p) { throw (L 'autoFixUndo.error.defender' 'Microsoft Defender gave no readable value for {name}.' @{ name = $Target.Name }) }
            $ids  = @($p.AttackSurfaceReductionRules_Ids | Where-Object { $_ })
            $acts = @($p.AttackSurfaceReductionRules_Actions | Where-Object { $null -ne $_ })
            for ($i = 0; $i -lt $ids.Count; $i++) {
                if ("$($ids[$i])" -ne $Target.Name) { continue }
                if ($i -ge $acts.Count) { break }
                if ([int]$acts[$i] -eq 5) { return [ordered]@{ Exists = $false; Action = 0 } }
                if (-not $script:AsrNames.ContainsKey([int]$acts[$i])) { break }
                return [ordered]@{ Exists = $true; Action = [int]$acts[$i] }
            }
            if ($ids -contains $Target.Name) { throw (L 'autoFixUndo.error.defender' 'Microsoft Defender gave no readable value for {name}.' @{ name = $Target.Name }) }
            return [ordered]@{ Exists = $false; Action = 0 }
        }
        'GuestAccount' { return [ordered]@{ Enabled = [bool](Get-GuestAccount).Enabled } }
        'Smb1Server' {
            $v = (Get-SmbServerConfiguration -ErrorAction Stop).EnableSMB1Protocol
            if ($v -isnot [bool]) { throw (L 'autoFixUndo.error.smb' 'The SMB server configuration could not be read.') }
            return [ordered]@{ Enabled = $v }
        }
        'OptionalFeature' {
            $f = Get-WindowsOptionalFeature -Online -FeatureName $Target.Name -ErrorAction Stop
            if (-not $f) { return [ordered]@{ Exists = $false; Enabled = $false } }
            $st = "$($f.State)"
            if ($st -notmatch '^(Enabled|EnablePending|Disabled|DisablePending|DisabledWithPayloadRemoved)$') { throw (L 'autoFixUndo.error.feature' 'The Windows feature {name} is in an unexpected state: {state}' @{ name = $Target.Name; state = $st }) }
            return [ordered]@{ Exists = $true; Enabled = [bool]($st -like 'Enable*') }
        }
        'LogonAudit' {
            $v = Get-LogonAuditSetting
            return [ordered]@{ Success = [bool]($v -in @('Full', 'Success only')); Failure = [bool]($v -in @('Full', 'Failure only')) }
        }
        'FirewallProfiles' {
            $state = [ordered]@{}
            $all = @(Get-NetFirewallProfile -ErrorAction Stop)
            foreach ($n in $script:FirewallNames) {
                $one = @($all | Where-Object { "$($_.Name)" -eq $n })
                if ($one.Count -ne 1 -or $script:FirewallValues -notcontains "$($one[0].Enabled)") { throw (L 'autoFixUndo.error.firewall' 'The firewall profile {name} could not be read.' @{ name = $n }) }
                $state[$n] = "$($one[0].Enabled)"
            }
            return $state
        }
        'NetworkProfiles' {
            $all  = @(Get-NetConnectionProfile -ErrorAction Stop)
            $list = @()
            if ($Reference) {
                foreach ($r in @($Reference.Networks)) {
                    $now = @($all | Where-Object { "$($_.Name)" -eq "$($r.Name)" -and "$($_.InterfaceAlias)" -eq "$($r.Interface)" })
                    if ($now.Count -ne 1) { throw (L 'autoFixUndo.error.network' 'The network "{name}" is not connected on {interface} now. Connect it, then try again.' @{ name = $r.Name; interface = $r.Interface }) }
                    $list += [ordered]@{ Name = "$($r.Name)"; Interface = "$($r.Interface)"; Category = "$($now[0].NetworkCategory)" }
                }
            } else {
                # The networks the fix changes: public, with Internet access.
                foreach ($n in @($all | Where-Object { "$($_.IPv4Connectivity)" -eq 'Internet' -and "$($_.NetworkCategory)" -eq 'Public' })) {
                    $list += [ordered]@{ Name = "$($n.Name)"; Interface = "$($n.InterfaceAlias)"; Category = 'Public' }
                }
            }
            return [ordered]@{ Networks = [object[]]$list }
        }
    }
    throw "Unknown kind of setting: $($Target.Kind)"
}

# ============================================================
# COMPARE AND DESCRIBE STATES
# ============================================================
function Get-StateText {
    <#
    .SYNOPSIS
        One text per distinct state, the same for a state read from the PC and
        one read back from a record.
    .PARAMETER Settled
        Leaves out what Windows changes by itself: a service can stop when
        idle without anybody having changed its configuration.
    #>
    param([Parameter(Mandatory)] [hashtable]$Target, [Parameter(Mandatory)] $State, [switch]$Settled)
    switch ($Target.Kind) {
        'Registry' {
            if (-not $State.Exists) { return 'absent' }
            return "$($State.Type)=" + (@($State.Data | ForEach-Object { "$_" }) -join "`0")
        }
        'Service' {
            if (-not $State.Exists) { return 'absent' }
            $t = "$($State.StartType),delayed=$([bool]$State.Delayed)"
            if (-not $Settled) { $t += ",running=$([bool]$State.Running)" }
            return $t
        }
        'MpPreference'     { return "$([int]$State.Value)" }
        'AsrRule'          { if ($State.Exists) { return "$([int]$State.Action)" } else { return 'absent' } }
        'OptionalFeature'  { if ($State.Exists) { return "$([bool]$State.Enabled)" } else { return 'absent' } }
        'LogonAudit'       { return "$([bool]$State.Success),$([bool]$State.Failure)" }
        'FirewallProfiles' { return (@($script:FirewallNames | ForEach-Object { "$_=$($State.$_)" }) -join ',') }
        'NetworkProfiles'  { return (@($State.Networks | Where-Object { $_ } | ForEach-Object { "$($_.Name)|$($_.Interface)=$($_.Category)" }) -join "`n") }
        default            { return "$([bool]$State.Enabled)" }
    }
}

function Format-TargetState {
    <#
    .SYNOPSIS
        A state in words, in the operator's language.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Target, $State)
    if ($null -eq $State) { return (L 'autoFixUndo.state.unknown' 'unknown') }
    $on  = L 'autoFixUndo.state.on' 'on'
    $off = L 'autoFixUndo.state.off' 'off'
    if ($Target.Kind -in @('Registry', 'AsrRule') -and -not $State.Exists) { return (L 'autoFixUndo.state.notSet' 'not set') }
    if ($Target.Kind -in @('Service', 'OptionalFeature') -and -not $State.Exists) { return (L 'autoFixUndo.state.notPresent' 'not present on this PC') }
    switch ($Target.Kind) {
        'Registry'         { return (@($State.Data | ForEach-Object { "$_" }) -join ' ') }
        'Service' {
            $start = switch ("$($State.StartType)") {
                'Automatic' { L 'autoFixUndo.state.automatic' 'starts automatically' }
                'Manual'    { L 'autoFixUndo.state.manual' 'starts on demand' }
                default     { L 'autoFixUndo.state.disabled' 'disabled' }
            }
            return $start + ', ' + $(if ($State.Running) { L 'autoFixUndo.state.running' 'running' } else { L 'autoFixUndo.state.stopped' 'stopped' })
        }
        'MpPreference'     { $n = $script:MpNames[$Target.Name][[int]$State.Value] }
        'AsrRule'          { $n = $script:AsrNames[[int]$State.Action] }
        'LogonAudit' {
            return (L 'autoFixUndo.state.audit' 'success {success}, failure {failure}' @{
                success = $(if ($State.Success) { $on } else { $off }); failure = $(if ($State.Failure) { $on } else { $off }) })
        }
        'FirewallProfiles' {
            return (@($script:FirewallNames | ForEach-Object { "$_ " + $(if ("$($State.$_)" -eq 'True') { $on } elseif ("$($State.$_)" -eq 'False') { $off } else { L 'autoFixUndo.state.notSet' 'not set' }) }) -join ', ')
        }
        'NetworkProfiles'  { return (@($State.Networks | Where-Object { $_ } | ForEach-Object { "$($_.Name): $($_.Category)" }) -join ', ') }
        default            { return $(if ($State.Enabled) { $on } else { $off }) }
    }
    switch ($n) {
        'Enabled'   { return $on }
        'Disabled'  { return $off }
        'AuditMode' { return (L 'autoFixUndo.state.auditOnly' 'audit only') }
        'Warn'      { return (L 'autoFixUndo.state.warn' 'warning only') }
    }
    return $n
}

# ============================================================
# PUT ONE SETTING BACK
# ============================================================
function Assert-RecordedState {
    # A record is a file on a stick: its values are checked before use.
    param([Parameter(Mandatory)] [hashtable]$Target, $State)
    $ok = $null -ne $State
    if ($ok) {
        switch ($Target.Kind) {
            'Registry'         { $ok = (-not $State.Exists) -or ($script:RegistryTypes -contains "$($State.Type)" -and $null -ne $State.Data) }
            'Service'          { $ok = (-not $State.Exists) -or ($script:ServiceStarts -contains "$($State.StartType)") }
            'MpPreference'     { $ok = "$($State.Value)" -match '^\d$' -and [int]$State.Value -lt $script:MpNames[$Target.Name].Count }
            'AsrRule'          { $ok = (-not $State.Exists) -or ("$($State.Action)" -match '^\d$' -and $script:AsrNames.ContainsKey([int]$State.Action)) }
            'FirewallProfiles' { $ok = @($script:FirewallNames | Where-Object { $script:FirewallValues -notcontains "$($State.$_)" }).Count -eq 0 }
            'NetworkProfiles'  { $ok = @($State.Networks | Where-Object { $_ -and "$($_.Category)" -notin @('Public', 'Private') }).Count -eq 0 }
            'LogonAudit'       { $ok = $State.Success -is [bool] -and $State.Failure -is [bool] }
            default            { $ok = $State.Enabled -is [bool] }
        }
    }
    if (-not $ok) { throw (L 'autoFixUndo.error.value' 'The recorded value of {name} is not valid.' @{ name = (Get-TargetKey $Target) }) }
}

function Restore-TargetState {
    <#
    .SYNOPSIS
        Puts one setting back to a recorded state. Does not check the result:
        Undo-JournalEntry reads the PC again.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Target, [Parameter(Mandatory)] $State)
    Assert-RecordedState -Target $Target -State $State
    switch ($Target.Kind) {
        'Registry' {
            if ($State.Exists) {
                $data = switch ("$($State.Type)") {
                    'Binary'      { , [Convert]::FromBase64String("$($State.Data)") }
                    'MultiString' { , [string[]]@($State.Data) }
                    'DWord'       { [int]$State.Data }
                    'QWord'       { [long]$State.Data }
                    default       { "$($State.Data)" }
                }
                # Never -Force on a key that exists: that empties it.
                if (-not (Test-Path -LiteralPath $Target.Path)) { $null = New-Item -Path $Target.Path -Force -ErrorAction Stop }
                $null = New-ItemProperty -LiteralPath $Target.Path -Name $Target.Name -Value $data -PropertyType "$($State.Type)" -Force -ErrorAction Stop
            } else {
                if (-not (Test-Path -LiteralPath $Target.Path)) { break }
                if (@((Get-Item -LiteralPath $Target.Path -ErrorAction Stop).GetValueNames()) -contains $Target.Name) {
                    Remove-ItemProperty -LiteralPath $Target.Path -Name $Target.Name -Force -ErrorAction Stop
                }
                # Keys the fix had to create go too, deepest first, if nothing
                # else uses them now. Only this setting's own key and parents.
                $p = $Target.Path
                while ($p -and @($State.MissingKeys) -contains $p) {
                    $k = Get-Item -LiteralPath $p -ErrorAction Stop
                    if ($k.ValueCount -gt 0 -or $k.SubKeyCount -gt 0) { break }
                    Remove-Item -LiteralPath $p -ErrorAction Stop
                    $p = Split-Path $p -Parent
                }
            }
        }
        'Service' {
            if (-not $State.Exists) { break }
            Set-Service -Name $Target.Name -StartupType "$($State.StartType)" -ErrorAction Stop
            if ($State.Delayed) { $null = & sc.exe config $Target.Name start= delayed-auto }
            if ($State.Running) { Start-Service -Name $Target.Name -ErrorAction Stop }
            else { Stop-Service -Name $Target.Name -Force -ErrorAction Stop }
        }
        'MpPreference' {
            $set = @{ $Target.Name = $script:MpNames[$Target.Name][[int]$State.Value] }
            Set-MpPreference @set -ErrorAction Stop
        }
        'AsrRule' {
            if ($State.Exists) { Add-MpPreference -AttackSurfaceReductionRules_Ids $Target.Name -AttackSurfaceReductionRules_Actions $script:AsrNames[[int]$State.Action] -ErrorAction Stop }
            else { Remove-MpPreference -AttackSurfaceReductionRules_Ids $Target.Name -ErrorAction Stop }
        }
        'GuestAccount' {
            if ($State.Enabled) { Get-GuestAccount | Enable-LocalUser -ErrorAction Stop }
            else { Get-GuestAccount | Disable-LocalUser -ErrorAction Stop }
        }
        'Smb1Server' { Set-SmbServerConfiguration -EnableSMB1Protocol ([bool]$State.Enabled) -Force -ErrorAction Stop }
        'OptionalFeature' {
            if (-not $State.Exists) { break }
            if ($State.Enabled) { $null = Enable-WindowsOptionalFeature -Online -FeatureName $Target.Name -NoRestart -ErrorAction Stop }
            else { $null = Disable-WindowsOptionalFeature -Online -FeatureName $Target.Name -NoRestart -ErrorAction Stop }
        }
        'LogonAudit' {
            $s = if ($State.Success) { 'enable' } else { 'disable' }
            $f = if ($State.Failure) { 'enable' } else { 'disable' }
            $null = & auditpol.exe /set '/subcategory:{0CCE9215-69AE-11D9-BED3-505054503030}' "/success:$s" "/failure:$f"
        }
        'FirewallProfiles' {
            foreach ($n in $script:FirewallNames) { Set-NetFirewallProfile -Name $n -Enabled "$($State.$n)" -ErrorAction Stop }
        }
        'NetworkProfiles' {
            foreach ($r in @($State.Networks | Where-Object { $_ })) {
                Get-NetConnectionProfile -ErrorAction Stop | Where-Object { "$($_.Name)" -eq "$($r.Name)" -and "$($_.InterfaceAlias)" -eq "$($r.Interface)" } |
                    Set-NetConnectionProfile -NetworkCategory "$($r.Category)" -ErrorAction Stop
            }
        }
    }
}

# ============================================================
# THE RECORD FILE
# ============================================================
function Save-ChangeRecord {
    # Written beside the old one, read back, then put in its place: pulling the
    # stick out at any moment leaves one complete record.
    param([Parameter(Mandatory)] $Journal)
    $text   = (ConvertTo-Json -InputObject $Journal.Record -Depth 12) -replace "`r`n", "`n"
    $digest = Get-TextDigest -Text $text
    $bytes  = $script:Utf8.GetBytes($text.Replace($script:NoDigest, $digest))
    $new = $Journal.Path + '.new'
    $old = $Journal.Path + '.old'
    $fs = New-Object System.IO.FileStream($new, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write)
    try { $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
    $null = Read-ChangeRecord -Path $new
    if (Test-Path -LiteralPath $old) { [System.IO.File]::Delete($old) }
    if (Test-Path -LiteralPath $Journal.Path) { [System.IO.File]::Move($Journal.Path, $old) }
    [System.IO.File]::Move($new, $Journal.Path)
    if (Test-Path -LiteralPath $old) { [System.IO.File]::Delete($old) }
}

function Read-ChangeRecord {
    <#
    .SYNOPSIS
        Reads a record and checks it is complete and unchanged. Throws if not.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string]$Path)
    $file = $Path
    if (-not (Test-Path -LiteralPath $file -PathType Leaf) -and (Test-Path -LiteralPath "$Path.old" -PathType Leaf)) { $file = "$Path.old" }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw (L 'autoFixUndo.error.missing' 'There is no record at {path}' @{ path = $Path }) }
    $damaged = L 'autoFixUndo.error.damaged' 'This record is damaged or was modified: {path}' @{ path = $Path }
    $text = [System.IO.File]::ReadAllText($file, $script:Utf8)
    $m = [regex]::Match($text, '"Digest":\s*"([0-9a-f]{64})"')
    if (-not $m.Success) { throw $damaged }
    if ((Get-TextDigest -Text $text.Replace($m.Groups[1].Value, $script:NoDigest)) -cne $m.Groups[1].Value) { throw $damaged }
    try { $record = $text | ConvertFrom-Json } catch { throw $damaged }
    if ([int]$record.Schema -ne $script:SchemaVersion) { throw (L 'autoFixUndo.error.schema' 'This record comes from another version of Kivigi: {path}' @{ path = $Path }) }
    $record.Digest = $script:NoDigest
    return $record
}

function New-ChangeJournal {
    <#
    .SYNOPSIS
        Starts the record of one AutoFix session on this PC. Nothing is
        written until the first fix.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Folder,
        [Parameter(Mandatory)] [string]$Tool,
        [string]$Technician = ''
    )
    $machine = Get-PcIdentity
    if (-not (Test-Path -LiteralPath $Folder)) { $null = New-Item -Path $Folder -ItemType Directory -Force -ErrorAction Stop }
    $computer = [Environment]::MachineName
    $base = Join-Path $Folder ("Undo_${computer}_" + (Get-Date -Format 'yyyyMMdd_HHmmss'))
    $path = "$base.json"
    for ($i = 2; Test-Path -LiteralPath $path; $i++) { $path = "${base}_$i.json" }
    return @{
        Path   = $path
        Record = [PSCustomObject][ordered]@{
            Schema = $script:SchemaVersion; Digest = $script:NoDigest
            Computer = $computer; Machine = $machine; Technician = $Technician; Tool = $Tool
            Started = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Entries = [object[]]@()
        }
    }
}

function Add-JournalEntry {
    <#
    .SYNOPSIS
        Records the state of what a fix is about to change. When this throws,
        the fix must not be applied.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Journal, [Parameter(Mandatory)] [hashtable]$Rule)
    $targets = @()
    if (-not $Rule.NoUndo) {
        if (@($Rule.Touches | Where-Object { $_ }).Count -eq 0) { throw "Rule $($Rule.Id) does not say what it changes." }
        foreach ($t in @($Rule.Touches)) {
            $targets += [PSCustomObject][ordered]@{ Key = (Get-TargetKey $t); Before = [PSCustomObject](Get-TargetState -Target $t); After = $null }
        }
    }
    $entry = [PSCustomObject][ordered]@{
        Id = "$($Rule.Id)"; Name = "$($Rule.Name)"; At = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Status = 'Started'; NoUndo = "$($Rule.NoUndo)"; UndoneAt = ''; Targets = [object[]]$targets
    }
    $previous = $Journal.Record.Entries
    $Journal.Record.Entries = [object[]](@($previous) + $entry)
    try {
        Save-ChangeRecord -Journal $Journal
        # Read from the stick, not from memory: this is what undo will get.
        $back = @((Read-ChangeRecord -Path $Journal.Path).Entries)[-1]
        for ($i = 0; $i -lt $targets.Count; $i++) {
            $t = @($Rule.Touches)[$i]
            if ((Get-StateText $t @($back.Targets)[$i].Before) -cne (Get-StateText $t $targets[$i].Before)) { throw (L 'autoFixUndo.error.readback' 'The record does not read back as it was written.') }
        }
    } catch {
        $Journal.Record.Entries = $previous
        throw
    }
    return $entry
}

function Complete-JournalEntry {
    <#
    .SYNOPSIS
        Adds the state the fix left. An unconfirmed fix keeps an unknown "after"
        state, since Windows may still be applying it.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Journal, [Parameter(Mandatory)] $Entry, [Parameter(Mandatory)] [hashtable]$Rule, [bool]$Verified)
    $Entry.Status = if ($Verified) { 'Applied' } else { 'Unconfirmed' }
    if ($Verified) {
        for ($i = 0; $i -lt @($Entry.Targets).Count; $i++) {
            $one = @($Entry.Targets)[$i]
            try { $one.After = [PSCustomObject](Get-TargetState -Target @($Rule.Touches)[$i] -Reference $one.Before) } catch { $one.After = $null }
        }
    }
    Save-ChangeRecord -Journal $Journal
}

# ============================================================
# UNDO
# ============================================================
function Get-FixRuleTable {
    <#
    .SYNOPSIS
        The fix rules of Invoke-AutoFix.ps1, by ID, without running it.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string]$Path)
    $errors = $null; $tokens = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    $found = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:FixRules' }, $true)
    if (-not $found) { throw "No fix rules in $Path" }
    $table = @{}
    foreach ($r in @(Invoke-Expression $found.Right.Extent.Text)) { $table[$r.Id] = $r }
    return $table
}

function Get-NoUndoReason {
    <#
    .SYNOPSIS
        Why a fix cannot be undone, in the operator's language.
    #>
    [CmdletBinding()]
    param([string]$Code)
    switch ($Code) {
        'antivirus'  { return (L 'autoFixUndo.reason.antivirus' 'Kivigi never turns the antivirus off.') }
        'signatures' { return (L 'autoFixUndo.reason.signatures' 'Antivirus signatures do not go back to an older version.') }
        'password'   { return (L 'autoFixUndo.reason.password' 'The stored password is erased, and Kivigi does not keep a copy.') }
        'cache'      { return (L 'autoFixUndo.reason.cache' 'The cache is emptied. Windows fills it again by itself.') }
        'clock'      { return (L 'autoFixUndo.reason.clock' 'The clock is set to the right time. There is nothing to put back.') }
        'winsock'    { return (L 'autoFixUndo.reason.winsock' 'The network stack is reset. The old configuration is lost.') }
        'files'      { return (L 'autoFixUndo.reason.files' 'The files are deleted for good.') }
    }
    return (L 'autoFixUndo.reason.other' 'This fix cannot be undone.')
}

function Test-EntryPending {
    # Something of this entry can still be put back.
    param([Parameter(Mandatory)] $Entry)
    return [bool](-not "$($Entry.NoUndo)" -and "$($Entry.Status)" -ne 'Undone')
}

function Get-EntryPlan {
    <#
    .SYNOPSIS
        What undoing one entry would do now. Changes nothing.
    .OUTPUTS
        Result: Ready, AlreadyBack, ChangedSince, NotUndoable, Mismatch,
        Unreadable. Lines: one per setting, with its recorded and current state.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Entry, $Rule)
    $out = [PSCustomObject]@{ Result = ''; Message = ''; Lines = [object[]]@() }
    if ("$($Entry.NoUndo)") { $out.Result = 'NotUndoable'; $out.Message = Get-NoUndoReason -Code "$($Entry.NoUndo)"; return $out }
    $touches  = @(if ($Rule) { $Rule.Touches | Where-Object { $_ } })
    $expected = @($touches | ForEach-Object { Get-TargetKey $_ }) -join "`n"
    $recorded = @($Entry.Targets | ForEach-Object { "$($_.Key)" }) -join "`n"
    if (-not $expected -or $expected -cne $recorded) {
        $out.Result = 'Mismatch'; $out.Message = L 'autoFixUndo.error.mismatch' 'This record does not match what this version of Kivigi changes.'
        return $out
    }
    $changed = $false; $todo = $false; $lines = @()
    for ($i = 0; $i -lt $touches.Count; $i++) {
        $t = $touches[$i]; $rec = @($Entry.Targets)[$i]
        try {
            Assert-RecordedState -Target $t -State $rec.Before
            $now = [PSCustomObject](Get-TargetState -Target $t -Reference $rec.Before)
        } catch { $out.Result = 'Unreadable'; $out.Message = $_.Exception.Message; return $out }
        $before = Get-StateText $t $rec.Before
        $action = 'Restore'
        if ((Get-StateText $t $now) -ceq $before) { $action = 'None' }
        elseif ($null -ne $rec.After) {
            # The fix did not change this one: a later change is not ours.
            if ((Get-StateText $t $rec.After) -ceq $before) { $action = 'None' }
            elseif ((Get-StateText $t $rec.After -Settled) -cne (Get-StateText $t $now -Settled)) { $action = 'Changed'; $changed = $true }
        }
        if ($action -eq 'Restore') { $todo = $true }
        $lines += [PSCustomObject]@{ Target = $t; Before = $rec.Before; Now = $now; Action = $action
            BeforeText = (Format-TargetState $t $rec.Before); NowText = (Format-TargetState $t $now) }
    }
    $out.Lines  = [object[]]$lines
    $out.Result = if ($changed) { 'ChangedSince' } elseif ($todo) { 'Ready' } else { 'AlreadyBack' }
    return $out
}

function Undo-JournalEntry {
    <#
    .SYNOPSIS
        Puts back what one fix changed, then reads the PC again.
    .OUTPUTS
        As Get-EntryPlan, with Result Restored or NotConfirmed after a change.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Entry, $Rule)
    $plan = Get-EntryPlan -Entry $Entry -Rule $Rule
    if ($plan.Result -ne 'Ready') { return $plan }
    $errors = @()
    foreach ($line in $plan.Lines) {
        if ($line.Action -ne 'Restore') { continue }
        try { Restore-TargetState -Target $line.Target -State $line.Before } catch { $errors += $_.Exception.Message }
    }
    # The time service reads its source again only when told to.
    if ($Rule.UndoThen -eq 'TimeService') { $null = & w32tm.exe /config /update 2>&1 }
    $confirmed = $true
    foreach ($line in $plan.Lines) {
        if ($line.Action -ne 'Restore') { continue }
        $same = $false
        # Defender and services can take a moment to show the new state.
        for ($try = 0; $try -lt 5 -and -not $same; $try++) {
            if ($try) { Start-Sleep -Milliseconds 400 }
            try {
                $line.Now = [PSCustomObject](Get-TargetState -Target $line.Target -Reference $line.Before)
                $same = (Get-StateText $line.Target $line.Now) -ceq (Get-StateText $line.Target $line.Before)
            } catch { $line.Now = $null; $errors += $_.Exception.Message }
        }
        $line.NowText = Format-TargetState $line.Target $line.Now
        if (-not $same) { $confirmed = $false }
    }
    $plan.Result  = if ($confirmed) { 'Restored' } else { 'NotConfirmed' }
    $plan.Message = if ($confirmed) { '' } else { @($errors | Select-Object -Unique) -join ' ' }
    return $plan
}

function Get-ChangeRecord {
    <#
    .SYNOPSIS
        The records of a folder, newest first, with what can be used on this PC.
    .OUTPUTS
        State: Pending, Done (nothing left to undo), OtherPC, Damaged.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string]$Folder, [Parameter(Mandatory)] [string]$Machine)
    if (-not (Test-Path -LiteralPath $Folder)) { return @() }
    $paths = @(Get-ChildItem -LiteralPath $Folder -File -ErrorAction Stop | Where-Object { $_.Name -match '^Undo_.*\.json(\.old)?$' } |
        ForEach-Object { $_.FullName -replace '\.old$', '' } | Sort-Object -Unique)
    return @(foreach ($p in $paths) { Get-ChangeRecordInfo -Path $p -Machine $Machine }) | Sort-Object -Property Started, Path -Descending
}

function Get-ChangeRecordInfo {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string]$Path, [Parameter(Mandatory)] [string]$Machine)
    $info = [PSCustomObject]@{ Path = $Path; State = 'Damaged'; Started = ''; Computer = ''; Record = $null; Message = '' }
    try { $r = Read-ChangeRecord -Path $Path } catch { $info.Message = $_.Exception.Message; return $info }
    $info.Record = $r; $info.Started = "$($r.Started)"; $info.Computer = "$($r.Computer)"
    if ("$($r.Machine)" -cne $Machine) { $info.State = 'OtherPC' }
    elseif (@($r.Entries | Where-Object { Test-EntryPending $_ }).Count -gt 0) { $info.State = 'Pending' }
    else { $info.State = 'Done' }
    return $info
}

function Set-EntryUndone {
    # Noted in the record at once, so a second run does not offer it again.
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Info, [Parameter(Mandatory)] $Entry)
    $Entry.Status   = 'Undone'
    $Entry.UndoneAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    Save-ChangeRecord -Journal @{ Path = $Info.Path; Record = $Info.Record }
}

Export-ModuleMember -Function Get-PcIdentity, Get-TargetState, Format-TargetState, Restore-TargetState,
    New-ChangeJournal, Add-JournalEntry, Complete-JournalEntry, Read-ChangeRecord, Get-ChangeRecord, Get-ChangeRecordInfo,
    Get-FixRuleTable, Get-NoUndoReason, Test-EntryPending, Get-EntryPlan, Undo-JournalEntry, Set-EntryUndone
