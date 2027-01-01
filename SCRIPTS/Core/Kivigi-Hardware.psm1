#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    What this PC is made of and what is connected to it, now and at each scan.
.DESCRIPTION
    Read only, and for information: no verdict and no score uses it. A part that
    Windows does not give is $null, never a guess. No serial number is read.

    The record of a scan stands beside that scan in its customer's history, in
    machines\<id>\hardware, and not inside the report data: names of drives,
    printers and screens can name a person, and the reports, their anonymised
    version and the dashboards never read this folder.
#>

$script:Invariant = [System.Globalization.CultureInfo]::InvariantCulture

# ============================================================
# READING
# ============================================================
function Get-HardwarePart {
    # The answer of Windows, or $null when there is none. An empty list is an answer.
    param([string]$Class, [string]$Namespace = 'root\cimv2', [string]$Filter = '')
    $a = @{ ClassName = $Class; Namespace = $Namespace; OperationTimeoutSec = 15; ErrorAction = 'Stop' }
    if ($Filter) { $a.Filter = $Filter }
    try { return , @(Get-CimInstance @a) } catch { Write-Verbose "$Class : $_"; return $null }
}

function Get-HardwareSource {
    <#
    .SYNOPSIS
        The raw answers of Windows. ConvertTo-HardwareRecord makes sense of them.
    #>
    $storage = 'root\Microsoft\Windows\Storage'
    $share = $null
    try {
        # Mapped drives belong to the session of the user: an administrator does
        # not see them as drives, but Windows keeps the list of the account.
        $share = @(Get-ChildItem -Path 'HKCU:\Network' -ErrorAction Stop | ForEach-Object { @{ Letter = $_.PSChildName; Path = "$($_.GetValue('RemotePath'))" } })
    } catch { $share = @() }
    return @{
        Processor  = (Get-HardwarePart 'Win32_Processor')
        Memory     = (Get-HardwarePart 'Win32_PhysicalMemory')
        Computer   = (Get-HardwarePart 'Win32_ComputerSystem')
        System     = (Get-HardwarePart 'Win32_OperatingSystem')
        Disks      = (Get-HardwarePart 'MSFT_Disk' $storage)
        Physical   = (Get-HardwarePart 'MSFT_PhysicalDisk' $storage)
        Partitions = (Get-HardwarePart 'MSFT_Partition' $storage)
        Volumes    = (Get-HardwarePart 'Win32_LogicalDisk')
        Encryption = (Get-HardwarePart 'Win32_EncryptableVolume' 'root\cimv2\Security\MicrosoftVolumeEncryption')
        Screens    = (Get-HardwarePart 'WmiMonitorID' 'root\wmi' 'Active = TRUE')
        Outputs    = (Get-HardwarePart 'WmiMonitorConnectionParams' 'root\wmi' 'Active = TRUE')
        Printers   = (Get-HardwarePart 'Win32_Printer')
        Shares     = $share
    }
}

function ConvertTo-HardwareRecord {
    <#
    .SYNOPSIS
        A short record from the raw answers.
    .PARAMETER OwnLetter
        The drive Kivigi runs from, such as "E:".
    #>
    param([Parameter(Mandatory)][hashtable]$Source, [string]$OwnLetter = '', [datetime]$At = (Get-Date))
    $s = $Source
    $gb = { param($Bytes) [math]::Round([double]$Bytes / 1GB, 1) }

    $cpu = $null
    if ($s.Processor) {
        $name = ("$(@($s.Processor)[0].Name)" -replace '\((R|TM)\)', '' -replace '^\s*\d+\w\w Gen\s+', '' -replace '\s+(w/|with)\s+Radeon.*$', '' -replace '\s+\d+-Core Processor\b.*$', '' -replace '\s+CPU\b', '' -replace '\s+@.*$', '' -replace '\s{2,}', ' ').Trim()
        $cpu = @{ name = $name; cores = [int](@($s.Processor) | Measure-Object -Property NumberOfCores -Sum).Sum }
    }
    $memory = $null
    $total = 0
    if ($s.Memory) { $total = [double](@($s.Memory) | Measure-Object -Property Capacity -Sum).Sum }
    if (-not $total -and $s.Computer) { $total = [double]@($s.Computer)[0].TotalPhysicalMemory }
    if ($total) {
        $free = $null
        if ($s.System) { $free = [math]::Round([double]@($s.System)[0].FreePhysicalMemory / 1MB, 1) }
        $memory = @{ total = [int][math]::Round($total / 1GB); free = $free }
    }

    $crypt = @{}
    foreach ($v in @($s.Encryption | Where-Object { $_ })) { if ($v.DriveLetter) { $crypt["$($v.DriveLetter)"] = [int]$v.ProtectionStatus } }
    $volumes = @{}
    foreach ($v in @($s.Volumes | Where-Object { $_ })) {
        # 0 off, 1 on, 2 locked: what Windows answers. Anything else was not read.
        $state = 'unread'
        if ($crypt.ContainsKey("$($v.DeviceID)")) { $state = switch ($crypt["$($v.DeviceID)"]) { 0 { 'off' } 1 { 'on' } 2 { 'locked' } default { 'unread' } } }
        $size = $null; $free = $null
        if ($v.Size) { $size = & $gb $v.Size; $free = & $gb $v.FreeSpace }
        $volumes["$($v.DeviceID)"] = @{ letter = "$($v.DeviceID)"; label = "$($v.VolumeName)"; size = $size; free = $free; encryption = $state; kind = [int]$v.DriveType }
    }

    $disks = $null
    if ($null -ne $s.Disks) {
        $disks = @(foreach ($d in @($s.Disks | Sort-Object Number)) {
            # 15 and 16: a disk that is a file, or a pool made of disks already listed.
            if ([int]$d.BusType -in @(15, 16)) { continue }
            $p = @($s.Physical | Where-Object { $_ -and "$($_.DeviceId)" -eq "$($d.Number)" })[0]
            $letters = @($s.Partitions | Where-Object { $_ -and [int]$_.DiskNumber -eq [int]$d.Number -and [int][char]$_.DriveLetter -gt 32 } | ForEach-Object { "$([char]$_.DriveLetter):" } | Sort-Object -Unique)
            $health = 'unread'; $kind = ''
            if ($null -ne $p) {
                $health = switch ("$($p.HealthStatus)") { '0' { 'good' } '1' { 'warning' } '2' { 'bad' } default { 'unread' } }
                $kind = switch ("$($p.MediaType)") { '3' { 'HDD' } '4' { 'SSD' } default { '' } }
            }
            if ([int]$d.BusType -eq 17) { $kind = 'SSD NVMe' }
            # FireWire 4, USB 7, SD 12. The flash memory some tablets start from is 13.
            $outside = [int]$d.BusType -in @(4, 7, 12)
            @{
                model = ("$($d.FriendlyName)" -replace '\s{2,}', ' ').Trim(); size = (& $gb $d.Size); kind = $kind; outside = $outside; health = $health
                own = [bool]($outside -and $OwnLetter -and $letters -contains $OwnLetter); system = [bool]$d.IsBoot
                volumes = [object[]]@($letters | Where-Object { $volumes.ContainsKey($_) } | ForEach-Object { $volumes[$_] })
            }
        })
    }

    $screens = $null
    if ($null -ne $s.Screens) {
        $inside = @{}
        # 2147483648, 11 and 13: the panel of a laptop.
        foreach ($o in @($s.Outputs | Where-Object { $_ })) { $inside["$($o.InstanceName)"] = "$($o.VideoOutputTechnology)" -in @('2147483648', '-2147483648', '6', '11', '13') }
        $text = { param($Codes) (-join @($Codes | Where-Object { $_ } | ForEach-Object { [char]$_ })).Trim() }
        $screens = @(foreach ($m in @($s.Screens)) { @{ name = (& $text $m.UserFriendlyName); inside = [bool]$inside["$($m.InstanceName)"] } })
    }

    $printers = $null
    if ($null -ne $s.Printers) {
        # Not printers: the ones that write a file.
        $printers = @($s.Printers | Where-Object { "$($_.PortName)" -notmatch '^(PORTPROMPT:|nul:|FILE:|SHRFAX:|XPSPort:|Microsoft\.Office)' -and "$($_.DriverName) $($_.Name)" -notmatch '(?i)\b(pdf|xps|fax|onenote)\b' } |
            Sort-Object { -not $_.Default }, { "$($_.Name)" } | ForEach-Object { @{ name = "$($_.Name)"; default = [bool]$_.Default } })
    }
    $shares = @($s.Shares | Where-Object { $_ -and $_.Path } | ForEach-Object { @{ letter = "$($_.Letter):".ToUpperInvariant(); path = "$($_.Path)" } })

    # A list stays a list, and what was not read a true null: Windows PowerShell
    # writes the empty result of an "if" as {}, which would read as "nothing there".
    if ($null -ne $disks) { $disks = [object[]]@($disks) }
    if ($null -ne $screens) { $screens = [object[]]@($screens) }
    if ($null -ne $printers) { $printers = [object[]]@($printers) }
    return ([ordered]@{
        schemaVersion = '1.0'; at = $At.ToString('o'); processor = $cpu; memory = $memory
        disks = $disks; screens = $screens; printers = $printers; shares = [object[]]$shares
    } | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
}

function Get-Hardware {
    <#
    .SYNOPSIS
        This PC and what is connected to it, read now.
    #>
    param([Parameter(Mandatory)][string]$Root)
    $own = ''
    if ($Root -match '^[A-Za-z]:') { $own = $Matches[0].ToUpperInvariant() }
    return (ConvertTo-HardwareRecord -Source (Get-HardwareSource) -OwnLetter $own)
}

function Get-HardwarePulse {
    <#
    .SYNOPSIS
        A quick look, every few seconds: the drives, their free space, the free
        memory. Key changes when a drive comes or goes, and only then is the
        whole PC read again.
    #>
    $key = @(); $free = @{}
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        # A network drive that does not answer would hold everything up.
        if ($d.DriveType -eq 'Network') { continue }
        $n = $d.Name.Substring(0, 2); $ready = $false
        try { $ready = $d.IsReady; if ($ready) { $free[$n] = [math]::Round($d.AvailableFreeSpace / 1GB, 1) } } catch { Write-Verbose "$_" }
        $key += "$n$ready"
    }
    $disks = Get-HardwarePart 'MSFT_Disk' 'root\Microsoft\Windows\Storage'
    if ($null -ne $disks) { $key += @($disks | ForEach-Object { "$($_.Number)$($_.FriendlyName)" } | Sort-Object) }
    $memory = $null
    $os = Get-HardwarePart 'Win32_OperatingSystem'
    if ($os) { $memory = [math]::Round([double]$os[0].FreePhysicalMemory / 1MB, 1) }
    return [PSCustomObject]@{ Key = ($key -join ' '); Free = $free; Memory = $memory; At = (Get-Date) }
}

# ============================================================
# THE RECORD OF A SCAN
# ============================================================
function Get-HardwarePath {
    # machines\<id>\scans\<time>.json -> machines\<id>\hardware\<time>.hardware
    # Not .json: what gathers the scans of a folder must not take it for one.
    param([Parameter(Mandatory)][string]$ScanPath)
    $dir = Split-Path -Parent (Split-Path -Parent $ScanPath)
    return (Join-Path (Join-Path $dir 'hardware') ([System.IO.Path]::GetFileNameWithoutExtension($ScanPath) + '.hardware'))
}

function Save-HardwareRecord {
    <#
    .SYNOPSIS
        Keeps a record beside the scan it was made with. -DataFile is the
        report data that Add-FleetScan has just filed in -Store.
    .OUTPUTS
        The file, or '' when that scan is not in the history.
    #>
    param([Parameter(Mandatory)]$Record, [Parameter(Mandatory)][string]$Store, [Parameter(Mandatory)][string]$DataFile)
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'Fleet\Kivigi-FleetStore.psm1') -DisableNameChecking -ErrorAction Stop
    # Filing the same scan again changes nothing and says where it is.
    $filed = Add-FleetScan -Root $Store -Path $DataFile
    $file = Get-HardwarePath -ScanPath $filed.Path
    $dir = Split-Path -Parent $file
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
    [System.IO.File]::WriteAllText($file, ($Record | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
    # Like the scan itself: for this account and the administrators, where the
    # drive keeps permissions.
    try {
        if (-not (Get-Command Protect-SensitiveFile -ErrorAction SilentlyContinue)) { Import-Module (Join-Path $PSScriptRoot 'Utils.psm1') -DisableNameChecking -ErrorAction Stop }
        $null = Protect-SensitiveFile -Path $file
    } catch { Write-Verbose "$_" }
    return $file
}

function Read-HardwareRecord {
    <#
    .SYNOPSIS
        The record of one scan, or $null: scans before this version have none.
    #>
    param([Parameter(Mandatory)][string]$ScanPath)
    $file = Get-HardwarePath -ScanPath $ScanPath
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { return (Get-Content -LiteralPath $file -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json) } catch { return $null }
}

# ============================================================
# WHAT IS WORTH SAYING
# ============================================================
function Compare-HardwareDisk {
    <#
    .SYNOPSIS
        The drives that came and went between two records. Two drives of the
        same model and size cannot be told apart, and are only counted.
    #>
    param([AllowNull()]$Before, [AllowNull()]$Now)
    $none = [PSCustomObject]@{ Added = [object[]]@(); Removed = [object[]]@() }
    if ($null -eq $Before -or $null -eq $Now -or $null -eq $Before.disks -or $null -eq $Now.disks) { return $none }
    $key = { param($d) "$($d.model)|$([math]::Round([double]$d.size))" }
    $left = New-Object System.Collections.ArrayList
    foreach ($d in @($Before.disks)) { [void]$left.Add($d) }
    $added = @(foreach ($d in @($Now.disks)) {
        $same = @($left | Where-Object { (& $key $_) -eq (& $key $d) })
        if ($same.Count -gt 0) { $left.Remove($same[0]) } else { $d }
    })
    # Kivigi's own stick is not part of the PC.
    return [PSCustomObject]@{ Added = [object[]]@($added | Where-Object { -not $_.own }); Removed = [object[]]@($left | Where-Object { -not $_.own }) }
}

function Get-HardwareAdvice {
    <#
    .SYNOPSIS
        What the record says that is worth a sentence, the most urgent first.
        Nothing when there is nothing to say.
    .DESCRIPTION
        fault   Windows reports a problem on a disk
        full    less than a tenth of an internal volume is free
        own     the Kivigi drive is not encrypted: it holds the customers' scans
        open    an external drive is not encrypted
        added, removed   compared with the last scan
    #>
    param([AllowNull()]$Now, [AllowNull()]$Before)
    if ($null -eq $Now -or $null -eq $Now.disks) { return @() }
    $say = { param($Kind, $Disk, $Volume) [PSCustomObject]@{ Kind = $Kind; Disk = $Disk; Volume = $Volume } }
    $out = @()
    foreach ($d in @($Now.disks)) { if ($d.health -in @('warning', 'bad')) { $out += & $say 'fault' $d $null } }
    foreach ($d in @($Now.disks | Where-Object { -not $_.outside })) {
        # Under 16 GB it is a recovery or service volume, full by design.
        foreach ($v in @($d.volumes | Where-Object { $_ -and $_.size -ge 16 -and ($_.free / $_.size) -lt 0.1 })) { $out += & $say 'full' $d $v }
    }
    foreach ($kind in @('own', 'open')) {
        foreach ($d in @($Now.disks | Where-Object { $_.outside -and [bool]$_.own -eq ($kind -eq 'own') })) {
            $v = @($d.volumes | Where-Object { $_ -and $_.encryption -eq 'off' })
            if ($v.Count -gt 0) { $out += & $say $kind $d $v[0] }
        }
    }
    $diff = Compare-HardwareDisk -Before $Before -Now $Now
    foreach ($d in $diff.Added) { $out += & $say 'added' $d $null }
    foreach ($d in $diff.Removed) { $out += & $say 'removed' $d $null }
    return $out
}

Export-ModuleMember -Function Get-HardwareSource, ConvertTo-HardwareRecord, Get-Hardware, Get-HardwarePulse, Get-HardwarePath,
    Save-HardwareRecord, Read-HardwareRecord, Compare-HardwareDisk, Get-HardwareAdvice
