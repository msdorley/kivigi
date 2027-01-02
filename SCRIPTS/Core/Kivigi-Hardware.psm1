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
        # The older answer to the same question: it knows drives the first one
        # leaves out, such as the volumes of a dynamic disk.
        Drives     = (Get-HardwarePart 'Win32_DiskDrive')
        Links      = (Get-HardwarePart 'Win32_LogicalDiskToPartition')
        Volumes    = (Get-HardwarePart 'Win32_LogicalDisk')
        Sectors    = (Get-HardwarePart 'Win32_DiskPartition')
        Mounts     = (Get-HardwarePart 'Win32_Volume')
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
    .DESCRIPTION
        Every drive with a letter that Windows shows is in the record. "how"
        says where it was found: "disk", "pool" (several disks as one), "file"
        (a disk that is a file), "drive" (only the older list knows it), or
        "volume" (the disk behind the letter was not read).
    .PARAMETER OwnLetter
        The drive Kivigi runs from, such as "E:".
    #>
    param([Parameter(Mandatory)][hashtable]$Source, [string]$OwnLetter = '', [datetime]$At = (Get-Date))
    $s = $Source
    $gb = { param($Bytes) [math]::Round([double]$Bytes / 1GB, 1) }

    $cpu = $null
    if ($s.Processor) {
        $name = ("$(@($s.Processor)[0].Name)" -replace '\((R|TM)\)', '' -replace '^\s*\d+\w\w Gen\s+', '' -replace '\s+(w/|with)\s+Radeon.*$', '' -replace '\s+\d+-Core Processor\b.*$', '' -replace '\s+CPU\b', '' -replace '\s+@.*$', '' -replace '\s{2,}', ' ').Trim()
        $cpu = @{ name = $name; cores = [int](@($s.Processor) | Measure-Object -Property NumberOfCores -Sum).Sum; threads = $null; ghz = $null }
        $n = 0; foreach ($x in @($s.Processor)) { $n += [int]$x.NumberOfLogicalProcessors }
        if ($n) { $cpu.threads = $n }
        if (@($s.Processor)[0].MaxClockSpeed) { $cpu.ghz = [math]::Round([double]@($s.Processor)[0].MaxClockSpeed / 1000, 1) }
    }
    $memory = $null
    $total = 0
    if ($s.Memory) { $total = [double](@($s.Memory) | Measure-Object -Property Capacity -Sum).Sum }
    if (-not $total -and $s.Computer) { $total = [double]@($s.Computer)[0].TotalPhysicalMemory }
    if ($total) {
        $free = $null
        if ($s.System) { $free = [math]::Round([double]@($s.System)[0].FreePhysicalMemory / 1MB, 1) }
        # Each module: its size in GB, and the speed it runs at.
        $bars = @($s.Memory | Where-Object { $_ -and $_.Capacity } | ForEach-Object { @{ size = [int][math]::Round([double]$_.Capacity / 1GB); speed = [int]$(if ($_.ConfiguredClockSpeed) { $_.ConfiguredClockSpeed } else { $_.Speed }) } })
        $memory = @{ total = [int][math]::Round($total / 1GB); free = $free; modules = [object[]]$bars }
    }

    # What BitLocker says, by letter. Its list can leave the letter out: the
    # volume is then found by its identifier.
    $letterOf = @{}
    foreach ($m in @($s.Mounts | Where-Object { $_ -and $_.DriveLetter })) { $letterOf["$($m.DeviceID)"] = "$($m.DriveLetter)" }
    $crypt = @{}
    foreach ($v in @($s.Encryption | Where-Object { $_ })) {
        $letter = "$($v.DriveLetter)"; if (-not $letter) { $letter = "$($letterOf["$($v.DeviceID)"])" }
        if (-not $letter) { continue }
        # 0 protection off, 1 on, 2 locked. Off is not the same as not encrypted:
        # the key may lie in the clear beside the data (1), or the disk be on
        # its way (2, 4). No answer is not "off".
        $crypt[$letter] = switch ("$($v.ProtectionStatus)") {
            '0' { switch ("$($v.ConversionStatus)") { '1' { 'paused' } '2' { 'busy' } '4' { 'busy' } default { 'off' } } }
            '1' { 'on' } '2' { 'locked' } default { 'unread' }
        }
    }
    $boot = ''
    if ($s.System) { $boot = "$(@($s.System)[0].SystemDrive)" }
    if (-not $boot) { $boot = 'C:' }
    $volumes = [ordered]@{}
    foreach ($v in @($s.Volumes | Where-Object { $_ })) {
        $state = 'unread'; $why = ''
        if ($crypt.ContainsKey("$($v.DeviceID)")) { $state = $crypt["$($v.DeviceID)"] }
        # Why it is not known: no answer at all, or this volume is not in it.
        if ($state -eq 'unread') { $why = if ($null -eq $s.Encryption) { 'refused' } else { 'unlisted' } }
        $size = $null; $free = $null
        if ($v.Size) { $size = & $gb $v.Size; $free = & $gb $v.FreeSpace }
        $volumes["$($v.DeviceID)"] = @{ letter = "$($v.DeviceID)"; label = "$($v.VolumeName)"; size = $size; free = $free; encryption = $state; why = $why; kind = [int]$v.DriveType; system = ("$($v.DeviceID)" -eq $boot) }
    }

    # Which letters stand on which disk, from the two lists of Windows.
    $on = @{}
    foreach ($p in @($s.Partitions | Where-Object { $_ })) { if ([int][char]$p.DriveLetter -gt 32) { $on["$([char]$p.DriveLetter):"] = [int]$p.DiskNumber } }
    foreach ($l in @($s.Links | Where-Object { $_ })) {
        $letter = "$($l.Dependent.DeviceID)"
        if ($letter -and -not $on.ContainsKey($letter) -and "$($l.Antecedent.DeviceID)" -match '#(\d+)') { $on[$letter] = [int]$Matches[1] }
    }

    # A dynamic disk: BitLocker asks for a basic one, so the volume is not in
    # its list. The identifiers are the same in every language, the words are not.
    $dynamic = @{}
    foreach ($p in @($s.Partitions | Where-Object { $_ })) { if ("$($p.GptType)" -match '5808C8AA-7E8F-42E0-85D2-E1E90434CFB3|AF9B60A0-1431-4F62-BC68-3311714A69AD' -or "$($p.MbrType)" -eq '66') { $dynamic[[int]$p.DiskNumber] = $true } }
    foreach ($p in @($s.Sectors | Where-Object { $_ })) { if ("$($p.Type)" -match 'Logical Disk Manager|Gestionnaire de disque') { $dynamic[[int]$p.DiskIndex] = $true } }
    foreach ($v in $volumes.Values) { if ($v.why -eq 'unlisted' -and $on.ContainsKey($v.letter) -and $dynamic.ContainsKey($on[$v.letter])) { $v.why = 'dynamic' } }

    $disks = $null; $seen = @{}
    $entry = {
        param([string]$Model, $Size, [string]$Kind, [bool]$Outside, [string]$Health, [string]$How, [string[]]$Letters, [bool]$System)
        $mine = @($Letters | Where-Object { $_ -and $volumes.Contains($_) } | Sort-Object)
        foreach ($x in $mine) { $seen[$x] = $true }
        @{
            model = ($Model -replace '\s{2,}', ' ').Trim(); size = $Size; kind = $Kind; outside = $Outside; health = $Health; how = $How
            own = [bool]($Outside -and $OwnLetter -and $mine -contains $OwnLetter); system = ($System -or $mine -contains $boot)
            volumes = [object[]]@($mine | ForEach-Object { $volumes[$_] })
        }
    }
    $status = { param($Code) switch ("$Code") { '0' { 'good' } '1' { 'warning' } '2' { 'bad' } default { 'unread' } } }
    if ($null -ne $s.Disks -or $null -ne $s.Drives) {
        $numbers = @{}
        $disks = @(foreach ($d in @($s.Disks | Where-Object { $_ } | Sort-Object Number)) {
            $n = [int]$d.Number; $bus = [int]$d.BusType; $numbers[$n] = $true
            $letters = @($on.Keys | Where-Object { $on[$_] -eq $n })
            # 15: a disk that is a file. 16: several disks as one; Windows then
            # lists this one only. Without a letter, nobody sees them.
            $how = switch ($bus) { 15 { 'file' } 16 { 'pool' } default { 'disk' } }
            if ($how -ne 'disk' -and @($letters | Where-Object { $volumes.Contains($_) }).Count -eq 0) { continue }
            # The disks of a pool have numbers of their own.
            $p = $null
            if ($how -eq 'disk') { $p = @($s.Physical | Where-Object { $_ -and "$($_.DeviceId)" -eq "$n" })[0] }
            $health = & $status $(if ($null -ne $p) { $p.HealthStatus } else { $d.HealthStatus }); $kind = ''
            if ($null -ne $p) { $kind = switch ("$($p.MediaType)") { '3' { 'HDD' } '4' { 'SSD' } default { '' } } }
            if ($bus -eq 17) { $kind = 'SSD NVMe' }
            # FireWire 4, USB 7, SD 12. The flash memory some tablets start from is 13.
            & $entry "$($d.FriendlyName)" (& $gb $d.Size) $kind ($bus -in @(4, 7, 12)) $health $how $letters ([bool]$d.IsBoot)
        })
        # Disks that only the older list knows, when a letter stands on them.
        $disks += @(foreach ($d in @($s.Drives | Where-Object { $_ -and -not $numbers.ContainsKey([int]$_.Index) } | Sort-Object Index)) {
            $letters = @($on.Keys | Where-Object { $on[$_] -eq [int]$d.Index -and $volumes.Contains($_) -and -not $seen.ContainsKey($_) })
            if ($letters.Count -eq 0) { continue }
            & $entry "$($d.Model)" (& $gb $d.Size) '' ("$($d.InterfaceType)" -in @('USB', '1394') -or "$($d.MediaType)" -match '^(External|Removable)') 'unread' 'drive' $letters $false
        })
    }
    # A letter without a disk behind it is still a drive the user sees. Not an
    # empty card reader, which has neither size nor lock.
    $alone = @($volumes.Values | Where-Object { -not $seen.ContainsKey($_.letter) -and ($_.kind -eq 3 -or ($_.kind -eq 2 -and ($null -ne $_.size -or $_.encryption -eq 'locked'))) })
    if ($alone.Count -gt 0) { $disks = @($disks | Where-Object { $_ }) + @($alone | ForEach-Object { & $entry '' $_.size '' ($_.kind -eq 2) 'unread' 'volume' @($_.letter) $false }) }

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
        schemaVersion = '1.1'; at = $At.ToString('o'); processor = $cpu; memory = $memory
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
    $key = { param($d) $(if ($d.model) { "$($d.model)" } else { @($d.volumes | Where-Object { $_ } | ForEach-Object { $_.letter }) -join ',' }) + "|$([math]::Round([double]$d.size))" }
    $left = New-Object System.Collections.ArrayList
    foreach ($d in @($Before.disks)) { [void]$left.Add($d) }
    $added = @(foreach ($d in @($Now.disks)) {
        $same = @($left | Where-Object { (& $key $_) -eq (& $key $d) })
        if ($same.Count -gt 0) { $left.Remove($same[0]) } else { $d }
    })
    # Records 1.0 left these drives out: they were not read, which does not say
    # that they were not there.
    if ("$($Before.schemaVersion)" -eq '1.0') { $added = @($added | Where-Object { -not $_.how -or $_.how -eq 'disk' }) }
    # Kivigi's own stick is not part of the PC.
    return [PSCustomObject]@{ Added = [object[]]@($added | Where-Object { -not $_.own }); Removed = [object[]]@($left | Where-Object { -not $_.own }) }
}

function Get-SpaceLevel {
    <#
    .SYNOPSIS
        "full", "tight" or "": whether the free space of a volume is a problem.
    .DESCRIPTION
        A share alone misleads: a tenth of 2 TB is plenty, and a tenth of 128 GB
        is not. So each level looks at the share and at the gigabytes.

        Windows volume   full   under 10 GB, or under 10 % and 50 GB
                         tight  under 20 GB, or under 15 % and 100 GB
        Other volume     full   under 5 % and 20 GB
                         tight  under 10 % and 100 GB

        Microsoft says that a feature update of Windows takes 6 to 11 GB or
        more: under 10 GB it may not fit, and 20 GB leaves a margin. Under 16 GB
        in all it is a recovery or service volume, full by design.
    #>
    param($Free, $Total, [bool]$System)
    if ($null -eq $Free -or -not $Total -or [double]$Total -lt 16) { return '' }
    $f = [double]$Free; $share = $f / [double]$Total
    if ($System) {
        if ($f -lt 10 -or ($share -lt 0.10 -and $f -lt 50)) { return 'full' }
        if ($f -lt 20 -or ($share -lt 0.15 -and $f -lt 100)) { return 'tight' }
        return ''
    }
    if ($share -lt 0.05 -and $f -lt 20) { return 'full' }
    if ($share -lt 0.10 -and $f -lt 100) { return 'tight' }
    return ''
}

function Get-DiskPace {
    <#
    .SYNOPSIS
        When each internal volume would be full if it went on filling as it did
        from scan to scan. An estimate, and only from enough of them.
    .DESCRIPTION
        Needs the free space at three different days, over two weeks or more,
        the last of them under 45 days old. The line that fits them best must
        fit them well (R2 of 0.8 or more), go down, and reach zero within 180
        days. Anything else says nothing.
    .PARAMETER Records
        At (the day of the scan) and Record, oldest first.
    .OUTPUTS
        Volume, Disk, Days (until it is full), PerWeek (GB), Scans, Since.
    #>
    param([AllowNull()][object[]]$Records = @(), [AllowNull()]$Now, [datetime]$Today = (Get-Date))
    if ($null -eq $Now) { return @() }
    return @(foreach ($d in @($Now.disks | Where-Object { $_ -and -not $_.outside })) {
        foreach ($v in @($d.volumes | Where-Object { $_ -and $_.size -ge 16 -and $null -ne $_.free })) {
            $points = @{}
            foreach ($r in @($Records | Where-Object { $_ -and $null -ne $_.Record })) {
                # The same volume: same letter, same size. One point a day.
                $w = @($r.Record.disks | Where-Object { $_ } | ForEach-Object { $_.volumes } | Where-Object { $_ -and $_.letter -eq $v.letter -and $null -ne $_.free -and [math]::Abs([double]$_.size - [double]$v.size) -lt 1 })[0]
                if ($null -ne $w) { $points[($r.At.Date - $Today.Date).TotalDays] = [double]$w.free }
            }
            if ($points.Count -lt 3) { continue }
            $days = @($points.Keys | Sort-Object)
            if (($days[-1] - $days[0]) -lt 14 -or $days[-1] -lt -45) { continue }
            $points[[double]0] = [double]$v.free
            $n = $points.Count; $mx = 0.0; $my = 0.0
            foreach ($x in $points.Keys) { $mx += $x / $n; $my += $points[$x] / $n }
            $xx = 0.0; $xy = 0.0; $yy = 0.0
            foreach ($x in $points.Keys) { $xx += ($x - $mx) * ($x - $mx); $xy += ($x - $mx) * ($points[$x] - $my); $yy += ($points[$x] - $my) * ($points[$x] - $my) }
            if ($xx -eq 0 -or $yy -eq 0) { continue }
            $slope = $xy / $xx
            if ($slope -ge 0 -or ($xy * $xy / ($xx * $yy)) -lt 0.8) { continue }
            $left = [int][math]::Floor([double]$v.free / -$slope)
            if ($left -gt 180) { continue }
            [PSCustomObject]@{ Volume = $v; Disk = $d; Days = $left; PerWeek = [math]::Round(-$slope * 7, 1); Scans = @($days | Where-Object { $_ -le 0 }).Count; Since = $Today.Date.AddDays($days[0]) }
        }
    })
}

function Get-HardwareAdvice {
    <#
    .SYNOPSIS
        What the record says that is worth a sentence, the most urgent first.
        Nothing when there is nothing to say.
    .DESCRIPTION
        fault   Windows reports a problem on a disk
        full    an internal volume is almost full, see Get-SpaceLevel
        tight   an internal volume has little room left
        own     the Kivigi drive is not encrypted: it holds the customers' scans
        open    an external drive is not encrypted
        added, removed   compared with the last scan
    #>
    param([AllowNull()]$Now, [AllowNull()]$Before)
    if ($null -eq $Now -or $null -eq $Now.disks) { return @() }
    $say = { param($Kind, $Disk, $Volume) [PSCustomObject]@{ Kind = $Kind; Disk = $Disk; Volume = $Volume } }
    $out = @()
    foreach ($d in @($Now.disks)) { if ($d.health -in @('warning', 'bad')) { $out += & $say 'fault' $d $null } }
    foreach ($level in @('full', 'tight')) {
        foreach ($d in @($Now.disks | Where-Object { -not $_.outside })) {
            foreach ($v in @($d.volumes | Where-Object { $_ } | Sort-Object { -not $_.system })) { if ((Get-SpaceLevel $v.free $v.size ([bool]$v.system)) -eq $level) { $out += & $say $level $d $v } }
        }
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
    Save-HardwareRecord, Read-HardwareRecord, Compare-HardwareDisk, Get-HardwareAdvice, Get-SpaceLevel, Get-DiskPace
