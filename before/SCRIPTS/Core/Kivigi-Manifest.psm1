# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - release manifest (Phase 7, 7.3-D2).
.DESCRIPTION
    The release build writes MANIFEST.json at the root of the stick: a SHA-256
    for every file it ships. Test-Installation reads it back, so a technician
    can see that a stick is complete and unmodified, including a stick handed
    over by someone else, with no network and no credentials.

    It also catches what extracting a release over an older one leaves behind:
    a script that the new release no longer ships still sits in SCRIPTS\ and
    nothing used to notice.

    Until the release is signed (7.3-D1), the manifest proves the files match
    each other and the build, not who built it: anyone who edits a file can
    also edit the manifest. Signing closes that.
#>

Set-StrictMode -Version 1.0

$script:ManifestName = 'MANIFEST.json'

# Paths written at run time or added by the operator. They are never hashed
# and never reported as unexpected. Compared case-insensitively, with '/'.
$script:RuntimePrefixes = @(
    'LOGS/', 'REPORTS/', 'SNAPSHOTS/', 'SCRIPTS/LOGS/', 'SCRIPTS/REPORTS/',
    'DRIVERS/', 'ISO/', 'ISOs/', 'System Volume Information/', '$RECYCLE.BIN/'
)
$script:RuntimeFiles = @('CONFIG/technician.json', 'CONFIG/secrets.json')
# Shipped files the operator is invited to edit (free white-label branding).
# They stay in the manifest, so a re-extract restores them, but an edit is
# reported as Customised, not as a change that fails verification. A missing
# one is still Missing: the renderer needs it.
$script:CustomisableFiles = @('CONFIG/brand.json')
$script:RuntimePatterns = @('^CONFIG/[^/]+\.local\.json$', '^\.kivigi-write-probe-', '(^|/)desktop\.ini$', '(^|/)Thumbs\.db$')

# Where a file the manifest does not list means something is wrong: code,
# language bundles, fonts and playbooks. TOOLS\ is left out on purpose,
# because operators add their own portable tools there.
$script:StrictPrefixes = @('SCRIPTS/', 'CONFIG/lang/', 'ASSETS/', 'PLAYBOOKS/')

function ConvertTo-ManifestPath {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$FullName)
    $r = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $f = [System.IO.Path]::GetFullPath($FullName)
    return $f.Substring($r.Length + 1).Replace('\', '/')
}

function Test-ManifestRuntimePath {
    param([Parameter(Mandatory)][string]$Path)
    if ($Path -ieq $script:ManifestName) { return $true }
    foreach ($p in $script:RuntimePrefixes) { if ($Path.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)) { return $true } }
    foreach ($f in $script:RuntimeFiles) { if ($Path -ieq $f) { return $true } }
    foreach ($rx in $script:RuntimePatterns) { if ($Path -imatch $rx) { return $true } }
    return $false
}

function Get-ManifestFileHash {
    param([Parameter(Mandatory)][string]$LiteralPath)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($LiteralPath)
    try {
        $bytes = $sha.ComputeHash($stream)
    } finally {
        $stream.Dispose(); $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}

function Get-ManifestCandidateFiles {
    param([Parameter(Mandatory)][string]$Root)
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $rel = ConvertTo-ManifestPath -Root $Root -FullName $f.FullName
        if (-not (Test-ManifestRuntimePath -Path $rel)) {
            $out += [PSCustomObject]@{ Path = $rel; FullName = $f.FullName; Length = $f.Length }
        }
    }
    return @($out | Sort-Object Path)
}

function New-ReleaseManifest {
    <#
    .SYNOPSIS
        Write MANIFEST.json for the release staged at -Root. Run it on the
        stripped staging tree, after anything that changes a file (signing
        included) and before compressing.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Version
    )
    $files = @(Get-ManifestCandidateFiles -Root $Root | ForEach-Object {
        [ordered]@{ path = $_.Path; sha256 = (Get-ManifestFileHash -LiteralPath $_.FullName); bytes = $_.Length }
    })
    $manifest = [ordered]@{
        schemaVersion = '1.0'
        product       = $Version
        algorithm     = 'SHA-256'
        generated     = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        fileCount     = $files.Count
        files         = $files
    }
    $out = Join-Path $Root $script:ManifestName
    $json = $manifest | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($out, $json, (New-Object System.Text.UTF8Encoding($false)))
    return $out
}

function Test-ReleaseManifest {
    <#
    .SYNOPSIS
        Compare the tree at -Root with its MANIFEST.json.
    .OUTPUTS
        State: Verified, Modified, Absent or Unreadable; Changed and Missing
        (listed files that differ or are gone); Customised (operator-editable
        files such as CONFIG/brand.json that differ: reported, not a failure);
        Unexpected (files in a code directory that the release does not ship);
        Product; FileCount.
    #>
    param([Parameter(Mandatory)][string]$Root)
    $result = [PSCustomObject]@{
        State = 'Absent'; Product = ''; FileCount = 0
        Changed = @(); Missing = @(); Customised = @(); Unexpected = @(); Error = ''
    }
    $path = Join-Path $Root $script:ManifestName
    if (-not (Test-Path -LiteralPath $path)) { return $result }
    try {
        $m = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json
        if (-not $m.files) { throw 'no file list' }
    } catch {
        $result.State = 'Unreadable'; $result.Error = [string]$_
        return $result
    }
    $result.Product = [string]$m.product
    $listed = @{}
    foreach ($e in @($m.files)) {
        $listed[([string]$e.path).ToLowerInvariant()] = $true
        $full = Join-Path $Root ([string]$e.path)
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { $result.Missing += [string]$e.path; continue }
        if ((Get-ManifestFileHash -LiteralPath $full) -ne ([string]$e.sha256).ToLowerInvariant()) {
            $isCustom = $false
            foreach ($cf in $script:CustomisableFiles) { if ([string]$e.path -ieq $cf) { $isCustom = $true } }
            if ($isCustom) { $result.Customised += [string]$e.path } else { $result.Changed += [string]$e.path }
        }
    }
    $result.FileCount = $listed.Count
    foreach ($c in @(Get-ManifestCandidateFiles -Root $Root)) {
        if ($listed.ContainsKey($c.Path.ToLowerInvariant())) { continue }
        foreach ($p in $script:StrictPrefixes) {
            if ($c.Path.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)) { $result.Unexpected += $c.Path; break }
        }
    }
    $result.State = if ($result.Changed.Count -gt 0 -or $result.Missing.Count -gt 0) { 'Modified' } else { 'Verified' }
    return $result
}

Export-ModuleMember -Function New-ReleaseManifest, Test-ReleaseManifest
