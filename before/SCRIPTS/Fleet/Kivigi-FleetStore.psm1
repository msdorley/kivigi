# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - fleet scan history store (Phase 8.2a, after design 6.3-R1).
.DESCRIPTION
    Build-ANSSIData writes one report-data.json and overwrites it on the next
    run, so the toolkit had no memory: drift needs history. This module keeps
    every ANSSI scan of every machine in a plain folder tree, so a stick that
    visits fifty machines comes home with the fleet's history on it.

        <Store>\
          fleet-manifest.json        machines: label, status, first/last seen
          fleet-secret.json          the fleet salt; never leaves the store
          machines\<id>\scans\<yyyy-MM-ddTHH-mm-ssZ>.json

    A scan file is the report-data.json byte for byte. Nothing is re-encoded,
    so a stored scan still verifies against its VerdictDigest.

    Machine id = SHA-256(salt ":" hostname ":" serial), lower-case hex, as
    design 6.3.4.1 sets it out. The salt is drawn once per store, so the
    same machine has unrelated ids in two customers' stores, and an exported
    dashboard cannot be joined with another one on the id.

    The store holds hostnames and serials (in the manifest and in the scans):
    it is as sensitive as the reports themselves and lives with them under
    REPORTS\, which is never committed.
#>

Set-StrictMode -Version 1.0

$script:ManifestName = 'fleet-manifest.json'
$script:SecretName   = 'fleet-secret.json'
$script:Statuses     = @('active', 'paused', 'decommissioned')
$script:Utf8NoBom    = New-Object System.Text.UTF8Encoding($false)
$script:Invariant    = [System.Globalization.CultureInfo]::InvariantCulture

function Get-FleetSha256Hex {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
        return (([BitConverter]::ToString($bytes)) -replace '-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Write-FleetJson {
    # Write to a temporary file and move it into place, so an interrupted
    # write (stick pulled out) leaves the old manifest rather than half a new
    # one.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Object)
    $json = $Object | ConvertTo-Json -Depth 8
    $tmp  = $Path + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $json, $script:Utf8NoBom)
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function ConvertTo-FleetUtc {
    <#
    .SYNOPSIS
        Parses an ISO 8601 timestamp (report-data's Report.GeneratedAt) to UTC.
        Culture-invariant: a French machine must read the same instant.
    #>
    param([Parameter(Mandatory)][string]$Value)
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal
    $dto = [DateTimeOffset]::Parse($Value, $script:Invariant, $styles)
    return $dto.UtcDateTime
}

function Format-FleetStamp {
    # File-name form: colons are not legal in Windows file names.
    param([Parameter(Mandatory)][datetime]$Utc)
    return $Utc.ToString('yyyy-MM-ddTHH-mm-ssZ', $script:Invariant)
}

function ConvertFrom-FleetStamp {
    param([Parameter(Mandatory)][string]$Stamp)
    $dt = [datetime]::ParseExact($Stamp, 'yyyy-MM-ddTHH-mm-ssZ', $script:Invariant,
        ([System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal))
    return $dt
}

function Initialize-FleetStore {
    <#
    .SYNOPSIS
        Creates the store if needed and returns its salt and manifest.
    #>
    param([Parameter(Mandatory)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) { New-Item -ItemType Directory -Path $Root -Force | Out-Null }
    $machines = Join-Path $Root 'machines'
    if (-not (Test-Path -LiteralPath $machines)) { New-Item -ItemType Directory -Path $machines -Force | Out-Null }

    $secretPath = Join-Path $Root $script:SecretName
    if (-not (Test-Path -LiteralPath $secretPath)) {
        $bytes = New-Object byte[] 32
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
        $salt = (([BitConverter]::ToString($bytes)) -replace '-', '').ToLowerInvariant()
        Write-FleetJson -Path $secretPath -Object ([PSCustomObject]@{
            schemaVersion = '1.0'
            salt          = $salt
            note          = 'Keep this file with the store. Without it, the same machine gets a new id and its history splits in two.'
        })
    }

    $manifestPath = Join-Path $Root $script:ManifestName
    if (-not (Test-Path -LiteralPath $manifestPath)) {
        Write-FleetJson -Path $manifestPath -Object ([PSCustomObject]@{ schemaVersion = '1.0'; machines = @() })
    }
    return [PSCustomObject]@{
        Root     = $Root
        Salt     = (Get-FleetSalt -Root $Root)
        Manifest = (Get-FleetManifest -Root $Root)
    }
}

function Get-FleetSalt {
    param([Parameter(Mandatory)][string]$Root)
    $p = Join-Path $Root $script:SecretName
    if (-not (Test-Path -LiteralPath $p)) { throw "Fleet store has no salt: $p" }
    $s = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $s.salt -or "$($s.salt)" -notmatch '^[0-9a-f]{64}$') { throw "Fleet salt is malformed: $p" }
    return "$($s.salt)"
}

function Get-FleetManifest {
    param([Parameter(Mandatory)][string]$Root)
    $p = Join-Path $Root $script:ManifestName
    if (-not (Test-Path -LiteralPath $p)) { return [PSCustomObject]@{ schemaVersion = '1.0'; machines = @() } }
    $m = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
    # ConvertFrom-Json hands back $null for an empty array and a bare object
    # for a single element; normalise to an array either way.
    $list = @()
    if ($null -ne $m.machines) { $list = @($m.machines) }
    # PowerShell 7's ConvertFrom-Json turns ISO strings into DateTime; 5.1
    # does not. Put them back to the one string form, so ordering and
    # equality behave the same on both.
    foreach ($e in $list) {
        foreach ($f in @('firstSeen', 'lastSeen')) {
            $v = $e.$f
            if ($v -is [datetime]) { $e.$f = $v.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant) }
        }
    }
    return [PSCustomObject]@{ schemaVersion = "$($m.schemaVersion)"; machines = $list }
}

function Get-MachineIdHash {
    <#
    .SYNOPSIS
        Stable, salted machine id (design 6.3.4.1). Case and surrounding
        spaces in hostname and serial do not change it.
    #>
    param(
        [Parameter(Mandatory)][string]$Salt,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Hostname,
        [AllowEmptyString()][string]$Serial = ''
    )
    $h = $Hostname.Trim().ToUpperInvariant()
    $s = $Serial.Trim().ToUpperInvariant()
    if (-not $h) { throw 'A machine id needs a hostname.' }
    return (Get-FleetSha256Hex -Text ($Salt + ':' + $h + ':' + $s))
}

function Read-ReportData {
    param([Parameter(Mandatory)][string]$Path)
    $raw = [System.IO.File]::ReadAllText($Path)
    if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) { $raw = $raw.Substring(1) }
    $data = $raw | ConvertFrom-Json
    foreach ($k in @('Report', 'Machine', 'ModuleDetails')) {
        if (-not ($data.PSObject.Properties.Name -contains $k)) { throw "Not a report-data.json (no $k): $Path" }
    }
    if (-not $data.Report.GeneratedAt) { throw "report-data.json has no Report.GeneratedAt: $Path" }
    return $data
}

function Add-FleetScan {
    <#
    .SYNOPSIS
        Files one report-data.json into the store.
    .OUTPUTS
        PSCustomObject: MachineId, ScanUtc, Path, Added ($false when the
        same scan was already filed).
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Path
    )
    $data  = Read-ReportData -Path $Path
    $store = Initialize-FleetStore -Root $Root

    $hostname = "$($data.Machine.Hostname)"
    $serial   = ''
    if ($data.Machine.PSObject.Properties.Name -contains 'Serial') { $serial = "$($data.Machine.Serial)" }
    $id    = Get-MachineIdHash -Salt $store.Salt -Hostname $hostname -Serial $serial
    $gen   = $data.Report.GeneratedAt
    # A string on Windows PowerShell 5.1; PowerShell 7 hands back a DateTime.
    if ($gen -is [datetime]) { $utc = $gen.ToUniversalTime() }
    else { $utc = ConvertTo-FleetUtc -Value "$gen" }
    $stamp = Format-FleetStamp -Utc $utc

    $scanDir = Join-Path (Join-Path (Join-Path $Root 'machines') $id) 'scans'
    if (-not (Test-Path -LiteralPath $scanDir)) { New-Item -ItemType Directory -Path $scanDir -Force | Out-Null }
    $dest  = Join-Path $scanDir ($stamp + '.json')
    $added = $false
    if (-not (Test-Path -LiteralPath $dest)) {
        Copy-Item -LiteralPath $Path -Destination $dest -Force
        $added = $true
    }

    # Manifest entry: create, or widen first/last seen. Status is the
    # operator's call and is never changed by a scan.
    $manifest = Get-FleetManifest -Root $Root
    $list  = @($manifest.machines)
    $entry = $list | Where-Object { $_.id -eq $id } | Select-Object -First 1
    $iso   = $utc.ToString('yyyy-MM-ddTHH:mm:ssZ', $script:Invariant)
    $count = @(Get-ChildItem -LiteralPath $scanDir -Filter '*.json' -File).Count
    if ($null -eq $entry) {
        $list += [PSCustomObject]@{
            id = $id; hostname = $hostname; serial = $serial; status = 'active'
            firstSeen = $iso; lastSeen = $iso; scanCount = $count
        }
    } else {
        if ([string]::CompareOrdinal($iso, "$($entry.firstSeen)") -lt 0) { $entry.firstSeen = $iso }
        if ([string]::CompareOrdinal($iso, "$($entry.lastSeen)") -gt 0)  { $entry.lastSeen  = $iso }
        $entry.scanCount = $count
        $entry.hostname  = $hostname
    }
    $list = @($list | Sort-Object { "$($_.hostname)" }, { "$($_.id)" })
    Write-FleetJson -Path (Join-Path $Root $script:ManifestName) -Object ([PSCustomObject]@{ schemaVersion = '1.0'; machines = $list })

    return [PSCustomObject]@{ MachineId = $id; ScanUtc = $utc; Path = $dest; Added = $added }
}

function Set-FleetMachineStatus {
    <#
    .SYNOPSIS
        Marks a machine active, paused or decommissioned (design 6.3-R14).
        Matches the id, an id prefix of 8+ characters, or the hostname.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Machine,
        [Parameter(Mandatory)][ValidateSet('active', 'paused', 'decommissioned')][string]$Status
    )
    $manifest = Get-FleetManifest -Root $Root
    $list = @($manifest.machines)
    $key  = $Machine.Trim()
    $hits = @($list | Where-Object {
        ($_.id -eq $key.ToLowerInvariant()) -or
        ($key.Length -ge 8 -and "$($_.id)".StartsWith($key.ToLowerInvariant())) -or
        ("$($_.hostname)".ToUpperInvariant() -eq $key.ToUpperInvariant())
    })
    if ($hits.Count -eq 0) { throw "No machine in the fleet matches '$Machine'." }
    if ($hits.Count -gt 1) { throw "'$Machine' matches $($hits.Count) machines; give more of the id." }
    $hits[0].status = $Status
    Write-FleetJson -Path (Join-Path $Root $script:ManifestName) -Object ([PSCustomObject]@{ schemaVersion = '1.0'; machines = $list })
    return $hits[0]
}

function Get-FleetScans {
    <#
    .SYNOPSIS
        The stored scans of one machine, oldest first, with parsed data.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$MachineId
    )
    $dir = Join-Path (Join-Path (Join-Path $Root 'machines') $MachineId) 'scans'
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File | Sort-Object Name)) {
        $stamp = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        try { $utc = ConvertFrom-FleetStamp -Stamp $stamp } catch { continue }
        $out += [PSCustomObject]@{
            MachineId = $MachineId
            ScanUtc   = $utc
            Path      = $f.FullName
            Data      = (Read-ReportData -Path $f.FullName)
        }
    }
    return $out
}

function Get-FleetStoreStamp {
    <#
    .SYNOPSIS
        A text that changes when a scan is filed or a status is set. Reads
        names and sizes only, so it is cheap to ask for again and again.
    #>
    param([Parameter(Mandatory)][string]$Root)
    $out = @()
    $p = Join-Path $Root $script:ManifestName
    if (Test-Path -LiteralPath $p) { $i = Get-Item -LiteralPath $p; $out += "$($i.Length) $($i.LastWriteTimeUtc.Ticks)" }
    $dir = Join-Path $Root 'machines'
    if (Test-Path -LiteralPath $dir) {
        $out += @(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter '*.json' | Sort-Object FullName | ForEach-Object { "$($_.Directory.Parent.Name) $($_.Name) $($_.Length)" })
    }
    return ($out -join '|')
}

function Get-FleetStoreFolderName {
    <#
    .SYNOPSIS
        Folder of a customer's history under REPORTS: Fleet-<name>, or Fleet
        when no customer is named. The ANSSI report files scans there and the
        dashboard reads them back, so both ask here.
    #>
    param([AllowEmptyString()][string]$Client = '')
    $safe = ($Client -replace '[^\p{L}\p{Nd}]+', '-').Trim('-')
    if ($safe.Length -gt 60) { $safe = $safe.Substring(0, 60).Trim('-') }
    if ($safe) { return "Fleet-$safe" }
    return 'Fleet'
}

function Get-FleetClientNames {
    <#
    .SYNOPSIS
        The customers named in the latest scan of each machine of a store.
    #>
    param([Parameter(Mandatory)][string]$Root)
    $names = @()
    foreach ($m in @((Get-FleetManifest -Root $Root).machines)) {
        $dir = Join-Path (Join-Path (Join-Path $Root 'machines') "$($m.id)") 'scans'
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $f = Get-ChildItem -LiteralPath $dir -Filter '*.json' -File | Sort-Object Name | Select-Object -Last 1
        if ($null -eq $f) { continue }
        try {
            $r = (Read-ReportData -Path $f.FullName).Report
            if (@($r.PSObject.Properties.Name) -contains 'Client' -and "$($r.Client)".Trim()) { $names += "$($r.Client)".Trim() }
        } catch { continue }
    }
    return @($names | Sort-Object -Unique)
}

function Get-FleetStoreList {
    <#
    .SYNOPSIS
        The histories under a REPORTS folder that hold at least one machine,
        the one scanned last first.
    .OUTPUTS
        PSCustomObject: Path, Name, Machines, LastSeen. Name is the customer
        named in the scans, or the end of the folder name.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir)
    if (-not (Test-Path -LiteralPath $ReportsDir)) { return @() }
    $out = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $ReportsDir -Directory | Where-Object { $_.Name -eq 'Fleet' -or $_.Name -like 'Fleet-*' })) {
        try { $machines = @((Get-FleetManifest -Root $d.FullName).machines) } catch { continue }
        if ($machines.Count -eq 0) { continue }
        $clients = @(Get-FleetClientNames -Root $d.FullName)
        $name = ''
        if ($d.Name -ne 'Fleet') { $name = $d.Name.Substring(6) }
        if ($clients.Count -eq 1) { $name = $clients[0] }
        $last = @($machines | ForEach-Object { "$($_.lastSeen)" } | Sort-Object)[-1]
        $out += [PSCustomObject]@{ Path = $d.FullName; Name = $name; Machines = $machines.Count; LastSeen = $last }
    }
    return @($out | Sort-Object @{ Expression = { $_.LastSeen }; Descending = $true }, @{ Expression = { $_.Path } })
}

Export-ModuleMember -Function Initialize-FleetStore, Get-FleetStoreFolderName, Get-FleetStoreStamp, Get-FleetClientNames, Get-FleetStoreList, Get-FleetSalt, Get-FleetManifest,
    Get-MachineIdHash, Add-FleetScan, Set-FleetMachineStatus, Get-FleetScans,
    ConvertTo-FleetUtc, Format-FleetStamp, ConvertFrom-FleetStamp, Read-ReportData
