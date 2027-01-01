#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Authenticode-sign every deployed script in a staged release (Phase 7, 7.3-D1).

.DESCRIPTION
    Run by RELEASE.md step 6 on the stripped staging tree, BEFORE
    New-ReleaseManifest.ps1: signing rewrites each file, so the manifest must
    hash the signed bytes.

    Signing happens at release build, never in the repository. A signature
    covers the file's content, so a committed one would be wrong after the
    next edit.

    Two ways to sign:

      ArtifactSigning  the release route (decided 2026-12-13): Azure
                       Artifact Signing through SignTool and its dlib. The
                       key never leaves Azure; the build signs in with
                       DefaultAzureCredential (for example `az login`).
      Certificate      a certificate in the Windows store, by thumbprint.
                       Used by the test suite with a throwaway self-signed
                       certificate, and the fallback if the route changes.

    Every signature is timestamped unless -TimestampUrl is empty. Without a
    timestamp a signature dies with its certificate, and every stick in the
    field with it.

    After signing, every file is checked against the repository's encoding
    laws: ASCII only (A1) and no BOM (A2). The signature block itself is
    ASCII, but if signing ever re-encodes a file this stops the release
    rather than shipping it.

.PARAMETER Root
    The staged release (a clean checkout with tests\ and Archive\ removed).

.PARAMETER Mode
    ArtifactSigning or Certificate.

.PARAMETER SignToolPath
    ArtifactSigning: signtool.exe from Windows SDK 10.0.2261.755 or later.

.PARAMETER DlibPath
    ArtifactSigning: Azure.CodeSigning.Dlib.dll (x64), matching SignTool.

.PARAMETER MetadataPath
    ArtifactSigning: metadata.json with Endpoint, CodeSigningAccountName and
    CertificateProfileName. It holds no secret; it is still kept off the stick.

.PARAMETER Thumbprint
    Certificate: thumbprint of a code-signing certificate in
    Cert:\CurrentUser\My or Cert:\LocalMachine\My.

.PARAMETER TimestampUrl
    RFC 3161 timestamp server. Defaults to Microsoft's, which Artifact
    Signing documents. Empty skips timestamping: tests only.

.EXAMPLE
    .\TOOLS\Invoke-ReleaseSigning.ps1 -Root $stage -Mode ArtifactSigning `
        -SignToolPath $signtool -DlibPath $dlib -MetadataPath $env:USERPROFILE\kivigi-signing.json
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][ValidateSet('ArtifactSigning', 'Certificate')][string]$Mode,
    [string]$SignToolPath = '',
    [string]$DlibPath = '',
    [string]$MetadataPath = '',
    [string]$Thumbprint = '',
    [string]$TimestampUrl = 'http://timestamp.acs.microsoft.com'
)
Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

$Root = (Resolve-Path -LiteralPath $Root).Path
if (Test-Path -LiteralPath (Join-Path $Root '.git')) {
    throw "Refusing to sign a repository checkout ($Root). Sign the staged release; signatures are never committed."
}

# What ships and runs: our scripts and modules. Third-party modules under
# TOOLS\PowerShellModules keep their publishers' own signatures.
$targets = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' |
    Where-Object { $_.FullName -notmatch '[\\/]TOOLS[\\/]PowerShellModules[\\/]' } |
    Sort-Object FullName)
if ($targets.Count -eq 0) { throw "No scripts found under $Root." }

switch ($Mode) {
    'ArtifactSigning' {
        foreach ($p in @($SignToolPath, $DlibPath, $MetadataPath)) {
            if (-not $p -or -not (Test-Path -LiteralPath $p)) {
                throw 'ArtifactSigning needs -SignToolPath, -DlibPath and -MetadataPath, and each must exist.'
            }
        }
        # SignTool takes many files per call; batches keep the command line short.
        $batch = 50
        for ($i = 0; $i -lt $targets.Count; $i += $batch) {
            $files = @($targets[$i..([Math]::Min($i + $batch, $targets.Count) - 1)] | ForEach-Object { $_.FullName })
            $args2 = @('sign', '/v', '/fd', 'SHA256')
            if ($TimestampUrl) { $args2 += @('/tr', $TimestampUrl, '/td', 'SHA256') }
            $args2 += @('/dlib', $DlibPath, '/dmdf', $MetadataPath) + $files
            & $SignToolPath @args2
            if ($LASTEXITCODE -ne 0) { throw "SignTool failed (exit $LASTEXITCODE) on files $($i + 1) to $($i + $files.Count)." }
        }
    }
    'Certificate' {
        $cert = @(Get-ChildItem -Path 'Cert:\CurrentUser\My', 'Cert:\LocalMachine\My' -CodeSigningCert -ErrorAction SilentlyContinue |
                  Where-Object { $_.Thumbprint -eq $Thumbprint }) | Select-Object -First 1
        if (-not $cert) { throw "No code-signing certificate with thumbprint '$Thumbprint' in CurrentUser\My or LocalMachine\My." }
        foreach ($t in $targets) {
            $splat = @{ FilePath = $t.FullName; Certificate = $cert; HashAlgorithm = 'SHA256' }
            if ($TimestampUrl) { $splat['TimestampServer'] = $TimestampUrl }
            $r = Set-AuthenticodeSignature @splat
            if (-not $r.SignerCertificate) { throw "Signing failed for $($t.FullName): $($r.StatusMessage)" }
        }
    }
}

# Every file signed, and still lawful.
$problems = @()
foreach ($t in $targets) {
    $sig = Get-AuthenticodeSignature -LiteralPath $t.FullName
    # A throwaway test certificate is untrusted (UnknownError); a real one is Valid.
    # Anything else (NotSigned, HashMismatch) is a failed release.
    if (-not $sig.SignerCertificate -or @('Valid', 'UnknownError') -notcontains [string]$sig.Status) {
        $problems += "not signed: $($t.FullName) ($($sig.Status))"
    }
    $bytes = [System.IO.File]::ReadAllBytes($t.FullName)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $problems += "BOM added (A2): $($t.FullName)"
    }
    foreach ($b in $bytes) { if ($b -gt 127) { $problems += "non-ASCII byte (A1): $($t.FullName)"; break } }
}
if ($problems.Count -gt 0) {
    $problems | ForEach-Object { Write-Host "  [X] $_" -ForegroundColor Red }
    throw "$($problems.Count) problem(s) after signing. Do not ship this stage."
}
Write-Host ("  Signed {0} scripts ({1}); all ASCII, no BOM." -f $targets.Count, $Mode) -ForegroundColor Green
