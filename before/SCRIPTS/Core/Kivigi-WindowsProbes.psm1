# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - Windows probes that read the same on every display language.
.DESCRIPTION
    Windows translates account names, group names and the output of its console
    tools. A probe written against the English words finds nothing on a French
    machine, and "found nothing" was then reported as an answer:

      Get-LocalGroupMember -Group 'Administrators'   the group is Administrateurs
      Get-LocalUser -Name 'Guest'                    the account is Invite
      auditpol, matched on 'Success and Failure'     the output is translated
      cmdkey, matched on 'Target:'                   the output is translated

    Everything here goes through a SID, a GUID, a number or the registry
    instead. The functions that parse text are separated from the ones that
    run a command, so the parsing is tested on any platform.

    Contract: a probe that could not look throws or returns $null. It never
    returns a value that reads as a clean answer.
#>
Set-StrictMode -Version 1.0

# Success = 1, failure = 2, both = 3: the numbers auditpol writes in a backup.
$script:LogonSubcategoryGuid = '0CCE9215-69AE-11D9-BED3-505054503030'

function Get-LocalAdministratorMember {
    <#
    .SYNOPSIS
        Names of the members of the local Administrators group.
    .DESCRIPTION
        The group is resolved by its well-known SID. Get-LocalGroupMember fails
        as a whole when one member is a SID it cannot resolve, which is routine
        on Entra-joined machines; the directory interface then lists the same
        group and names the unresolved member by its SID.
    #>
    [CmdletBinding()]
    param()
    $sid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
    try {
        $m = @(Get-LocalGroupMember -SID $sid -ErrorAction Stop | ForEach-Object { "$($_.Name)" })
        if ($m.Count -gt 0) { return $m }
    } catch { }
    $groupName = ($sid.Translate([System.Security.Principal.NTAccount]).Value -split '\\')[-1]
    $group = [ADSI]("WinNT://./$groupName,group")
    $names = @()
    foreach ($member in @($group.psbase.Invoke('Members'))) {
        $path = "$($member.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $member, $null))"
        $names += ($path -replace '^WinNT://', '' -replace '/', '\')
    }
    # A working Windows always has at least one administrator.
    if ($names.Count -eq 0) { throw 'The Administrators group returned no member.' }
    return $names
}

function Get-GuestAccount {
    <#
    .SYNOPSIS
        The built-in guest account, whatever Windows calls it (RID 501).
    #>
    [CmdletBinding()]
    param()
    $g = @(Get-LocalUser -ErrorAction Stop | Where-Object { "$($_.SID)" -match '^S-1-5-21-.*-501$' }) | Select-Object -First 1
    if (-not $g) { throw 'No built-in guest account found.' }
    return $g
}

function ConvertFrom-AuditBackup {
    <#
    .SYNOPSIS
        Logon audit setting from the text of an `auditpol /backup` file.
    .OUTPUTS
        'Full', 'Success only', 'Failure only', 'Minimal', or $null when the
        logon subcategory is not in the text.
    #>
    [CmdletBinding()]
    param([string]$Text)
    foreach ($line in (("$Text" -replace "`0", '') -split "`r?`n")) {
        if ($line -notmatch $script:LogonSubcategoryGuid) { continue }
        # Last column, "Setting Value". The columns before it are translated.
        if ($line -notmatch ',\s*(\d+)\s*$') { continue }
        switch ([int]$Matches[1] -band 3) {
            3 { return 'Full' }
            1 { return 'Success only' }
            2 { return 'Failure only' }
            0 { return 'Minimal' }
        }
    }
    return $null
}

function Get-LogonAuditSetting {
    <#
    .SYNOPSIS
        The effective logon audit setting. Needs elevation; throws without it.
    #>
    [CmdletBinding()]
    param()
    $file = Join-Path ([System.IO.Path]::GetTempPath()) ('kv-audit-' + [guid]::NewGuid().ToString('N') + '.csv')
    try {
        $null = & auditpol.exe /backup "/file:$file" 2>&1
        if (-not (Test-Path -LiteralPath $file)) { throw 'The audit policy could not be read (administrator rights required).' }
        $setting = ConvertFrom-AuditBackup -Text (Get-Content -LiteralPath $file -Raw -ErrorAction Stop)
        if (-not $setting) { throw 'The logon audit setting is missing from the audit policy.' }
        return $setting
    } finally {
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    }
}

function Get-StoredCredentialCount {
    <#
    .SYNOPSIS
        Number of entries in the output of `cmdkey /list`.
    .DESCRIPTION
        The label (Target, Cible) is translated; the ":target=" that follows
        the entry type is not.
    #>
    [CmdletBinding()]
    param([string[]]$Lines = @())
    return @($Lines | Where-Object { $_ -match ':target=' -or $_ -match '^\s*Target:' }).Count
}

function Test-AntivirusStateEnabled {
    <#
    .SYNOPSIS
        Whether a Security Center productState says the product is running.
    #>
    [CmdletBinding()]
    param([long]$ProductState)
    return (($ProductState -band 0xF000) -eq 0x1000)
}

function Get-ActiveAntivirus {
    <#
    .SYNOPSIS
        Names of the running antivirus products other than Microsoft Defender,
        as registered with Windows Security Center. Client editions only;
        throws where Security Center does not exist.
    #>
    [CmdletBinding()]
    param()
    $all = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)
    return @($all | Where-Object {
        "$($_.instanceGuid)" -ne '{D68DDC3A-831F-4fae-9E44-DA132C1ACF46}' -and
        "$($_.displayName)" -notmatch 'Defender' -and
        (Test-AntivirusStateEnabled -ProductState ([long]$_.productState))
    } | ForEach-Object { "$($_.displayName)" })
}

function Test-WindowsHelloEnrolled {
    <#
    .SYNOPSIS
        $true when the current user has a Windows Hello credential.
    .DESCRIPTION
        The Ngc folder belongs to the LocalService account and is unreadable
        even to an administrator, so looking there answered "not configured" on
        machines where Hello was in daily use. The PIN credential provider
        records, per user, whether a credential is available.
    #>
    [CmdletBinding()]
    param()
    $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $key  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\{D6886603-9D2F-4EB2-B667-1971041FA96B}\' + $user
    $v = Get-ItemProperty -LiteralPath $key -Name 'LogonCredsAvailable' -ErrorAction SilentlyContinue
    return [bool]($v -and $v.LogonCredsAvailable -eq 1)
}

function Test-BuiltInEnrollment {
    <#
    .SYNOPSIS
        $true for the enrolment entries Windows itself creates. Present and
        active on machines nobody manages, seen on a clean Windows image.
    #>
    [CmdletBinding()]
    param([string]$ProviderId)
    return ($ProviderId -match '^(Local|Cloud|Deploy) Authority$' -or $ProviderId -match '^WMI_Bridge')
}

function Get-MdmProvider {
    <#
    .SYNOPSIS
        Management services this machine is enrolled in ('MS DM Server' is
        Microsoft Intune). Empty when there is none.
    #>
    [CmdletBinding()]
    param()
    $root = 'HKLM:\SOFTWARE\Microsoft\Enrollments'
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    $found = @()
    foreach ($k in @(Get-ChildItem -LiteralPath $root -ErrorAction Stop)) {
        $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        $n = @($p.PSObject.Properties.Name)
        if ($n -notcontains 'ProviderID' -or $n -notcontains 'EnrollmentState') { continue }
        if (Test-BuiltInEnrollment -ProviderId "$($p.ProviderID)") { continue }
        if ("$($p.ProviderID)" -and $p.EnrollmentState -eq 1 -and $found -notcontains "$($p.ProviderID)") { $found += "$($p.ProviderID)" }
    }
    return $found
}

function Get-EditionChannel {
    <#
    .SYNOPSIS
        Servicing channel of a Windows EditionID (registry value, untranslated).
    #>
    [CmdletBinding()]
    param([string]$EditionId)
    switch -Regex ($EditionId) {
        '^Server(?!Rdsh)'               { return '' }
        '^IoTEnterpriseS'               { return 'iotLtsc' }
        '^EnterpriseS'                  { return 'ltsc' }
        '^(Core|Professional)'          { return 'homePro' }
        '^(Enterprise|Education|IoTEnterprise|ServerRdsh)' { return 'enterprise' }
    }
    return ''
}

function Get-OsLifecycle {
    <#
    .SYNOPSIS
        Support state of a Windows build on a given date.
    .OUTPUTS
        Status: Supported, EndingSoon (180 days or less), Unsupported, Unknown.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)] $Table,
        [Parameter(Mandatory = $true)] [int]$Build,
        [string]$EditionId = '',
        [Parameter(Mandatory = $true)] [datetime]$On
    )
    $channel = Get-EditionChannel -EditionId $EditionId
    $out = [PSCustomObject]@{ Status = 'Unknown'; Product = "build $Build"; Channel = $channel; EndDate = 'Unknown'; DaysLeft = 0 }
    if (-not $channel) { return $out }
    $row = @($Table.versions | Where-Object { [int]$_.build -eq $Build }) | Select-Object -First 1
    if ($row) { $out.Product = "$($row.name)" }
    if ($row -and (@($row.PSObject.Properties.Name) -contains $channel)) {
        $end = [datetime]::ParseExact("$($row.$channel)", 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        $out.EndDate  = "$($row.$channel)"
        $out.DaysLeft = [int]($end - $On.Date).TotalDays
        $out.Status   = 'Supported'
        if ($out.DaysLeft -lt 0) { $out.Status = 'Unsupported' }
        elseif ($out.DaysLeft -le 180) { $out.Status = 'EndingSoon' }
        return $out
    }
    # Every ordinary Windows 10 version before the last one is retired. A long
    # term edition on an unlisted build stays unknown.
    if ($channel -in @('homePro', 'enterprise') -and $Build -lt [int]$Table.retiredClientBuildsBelow) { $out.Status = 'Unsupported' }
    return $out
}

function Get-Windows10EsuLicense {
    <#
    .SYNOPSIS
        Name of the latest active commercial ESU year (Year1..Year3), or ''.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)] $Table)
    $active = ''
    $lic = @(Get-CimInstance -ClassName SoftwareLicensingProduct -Filter 'LicenseStatus = 1' -Property ID, LicenseStatus -ErrorAction Stop)
    foreach ($y in @($Table.windows10Esu.years)) {
        if (@($lic | Where-Object { "$($_.ID)" -ieq "$($y.activationId)" }).Count -gt 0) { $active = "$($y.name)" }
    }
    return $active
}

Export-ModuleMember -Function Get-LocalAdministratorMember, Get-GuestAccount, ConvertFrom-AuditBackup, Get-LogonAuditSetting,
    Get-StoredCredentialCount, Test-AntivirusStateEnabled, Get-ActiveAntivirus, Test-WindowsHelloEnrolled, Test-BuiltInEnrollment, Get-MdmProvider,
    Get-EditionChannel, Get-OsLifecycle, Get-Windows10EsuLicense
