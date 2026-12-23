#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Write MANIFEST.json for a staged release (Phase 7, 7.3-D2).
.DESCRIPTION
    Run by RELEASE.md step 6 on the stripped staging tree, after any step
    that changes a file (signing included) and immediately before
    Compress-Archive. Test-Installation.ps1 checks the stick against it.
.EXAMPLE
    .\TOOLS\New-ReleaseManifest.ps1 -Root $stage -Version 0.10.1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Version
)
Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

$mod = Join-Path $Root 'SCRIPTS\Core\Kivigi-Manifest.psm1'
if (-not (Test-Path -LiteralPath $mod)) { throw "Not a staged release: $mod is missing." }
Import-Module $mod -Force -DisableNameChecking

$out = New-ReleaseManifest -Root $Root -Version ($Version.TrimStart('v'))
$check = Test-ReleaseManifest -Root $Root
if ($check.State -ne 'Verified') { throw "The manifest just written does not verify: $($check.State)" }
Write-Host ("  MANIFEST.json: {0} files, release v{1}" -f $check.FileCount, $check.Product)
Write-Host ("  {0}" -f $out)
