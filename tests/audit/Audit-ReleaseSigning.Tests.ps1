#Requires -Version 5.1
<#
    Kivigi - continuous validation

    Audit: signing a release keeps every script lawful (Phase 7, 7.3-D1).

    WHY THIS EXISTS

    The design names two risks that must be tested rather than assumed. This
    file tests the first: Set-AuthenticodeSignature rewrites each file, and
    if it ever re-encoded one (a BOM, a non-ASCII byte) audits A1 and A2
    would be broken on the shipped stick while the repository stayed green.

    It signs real scripts from the tree with a throwaway self-signed
    certificate, without a timestamp (no network in a test), and checks:
    every file carries a signature, stays ASCII with no BOM and still
    parses; the manifest written after signing verifies; an edit after
    signing is detected by Windows itself.

    The second risk, revocation checking on an air-gapped machine, needs a
    genuinely offline machine and the real certificate. It is a manual
    step in RELEASE.md, not something a CI runner can prove.

    Windows only: certificates and Authenticode do not exist elsewhere. CI
    runs on Windows PowerShell 5.1, so this always runs there.
#>

BeforeDiscovery {
    $script:OnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
    $script:Samples = @(
        'SCRIPTS\Kivigi-Launcher.ps1'
        'SCRIPTS\Core\Test-Installation.ps1'
        'SCRIPTS\Core\Kivigi-Manifest.psm1'
        'SCRIPTS\Core\Logger.psm1'
        'SCRIPTS\Core\Config.psd1'
        'SCRIPTS\Network\Invoke-NetRepair.ps1'
    )
}

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:Signer   = Join-Path $script:RepoRoot 'TOOLS\Invoke-ReleaseSigning.ps1'
}

Describe 'Release signing keeps scripts lawful (7.3-D1)' -Tag 'Slow' -Skip:(-not $script:OnWindows) -ForEach @(@{ Samples = $script:Samples }) {

    BeforeAll {
        $script:Stage = Join-Path ([System.IO.Path]::GetTempPath()) ('fosign-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        foreach ($rel in $Samples) {
            $dst = Join-Path $script:Stage $rel
            New-Item -ItemType Directory -Path (Split-Path $dst -Parent) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $script:RepoRoot $rel) -Destination $dst -Force
        }
        # Two different failures, kept apart on purpose. A machine that cannot
        # create a throwaway certificate (policy, a locked-down store) cannot
        # run this test at all: that is a SKIP with the reason, never a FAIL.
        # Signing that breaks a law is the very defect this file exists to
        # catch: that stays a FAIL, reported once with the signer's own words
        # rather than as a crash of the whole block.
        $script:NoCert    = $null
        $script:SignError = $null
        $script:SignLog   = New-Object System.Collections.ArrayList
        $script:Cert      = $null
        try {
            $script:Cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Kivigi test signing (throwaway)' `
                -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddDays(1) -ErrorAction Stop
        } catch {
            $script:NoCert = "this machine cannot create a throwaway code-signing certificate ($($_.Exception.Message))"
        }
        if ($script:Cert) {
            try {
                & $script:Signer -Root $script:Stage -Mode Certificate -Thumbprint $script:Cert.Thumbprint -TimestampUrl '' *>&1 |
                    ForEach-Object { [void]$script:SignLog.Add("$_") }
            } catch {
                $script:SignError = $_.Exception.Message + ' ' + ((@($script:SignLog) | Where-Object { $_ -match '\[X\]' }) -join '; ')
            }
        }
    }

    AfterAll {
        if ($script:Cert) { Remove-Item -LiteralPath ('Cert:\CurrentUser\My\' + $script:Cert.Thumbprint) -Force -ErrorAction SilentlyContinue }
        if ($script:Stage -and (Test-Path -LiteralPath $script:Stage)) { Remove-Item -LiteralPath $script:Stage -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'signs the stage without breaking a law' {
        if ($script:NoCert) { Set-ItResult -Skipped -Because $script:NoCert }
        $script:SignError | Should -BeNullOrEmpty
    }

    It '<_> carries a signature by the signing certificate' -ForEach $Samples {
        if ($script:NoCert) { Set-ItResult -Skipped -Because $script:NoCert }
        $sig = Get-AuthenticodeSignature -LiteralPath (Join-Path $script:Stage $_)
        $sig.SignerCertificate.Thumbprint | Should -Be $script:Cert.Thumbprint
    }

    It '<_> is still ASCII with no BOM (A1, A2)' -ForEach $Samples {
        if ($script:NoCert) { Set-ItResult -Skipped -Because $script:NoCert }
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:Stage $_))
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It '<_> still parses' -ForEach @($Samples | Where-Object { $_ -notlike '*.psd1' }) {
        if ($script:NoCert) { Set-ItResult -Skipped -Because $script:NoCert }
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Stage $_), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
    }

    It 'the manifest written after signing verifies the signed bytes' {
        if ($script:NoCert) { Set-ItResult -Skipped -Because $script:NoCert }
        Import-Module (Join-Path $script:Stage 'SCRIPTS\Core\Kivigi-Manifest.psm1') -Force -DisableNameChecking
        $null = New-ReleaseManifest -Root $script:Stage -Version '0.0.0-test'
        (Test-ReleaseManifest -Root $script:Stage).State | Should -Be 'Verified'
    }

    It 'an edit after signing breaks the signature' {
        if ($script:NoCert) { Set-ItResult -Skipped -Because $script:NoCert }
        $f = Join-Path $script:Stage 'SCRIPTS\Core\Logger.psm1'
        $text = [System.IO.File]::ReadAllText($f)
        [System.IO.File]::WriteAllText($f, $text.Replace('GDPR-compliant', 'GDPR compliant'), (New-Object System.Text.UTF8Encoding($false)))
        (Get-AuthenticodeSignature -LiteralPath $f).Status | Should -Be 'HashMismatch'
    }
}

Describe 'Release signing refuses what it must not do (7.3-D1)' -Tag 'Slow' {

    It 'never signs a repository checkout' {
        $repo = Join-Path ([System.IO.Path]::GetTempPath()) ('fosigngit-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force | Out-Null
        try {
            { & $script:Signer -Root $repo -Mode Certificate -Thumbprint 'none' } |
                Should -Throw '*Refusing to sign a repository checkout*'
        } finally { Remove-Item -LiteralPath $repo -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'ArtifactSigning without its three paths stops before touching a file' {
        $empty = Join-Path ([System.IO.Path]::GetTempPath()) ('fosign0-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path (Join-Path $empty 'SCRIPTS') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $empty 'SCRIPTS\A.ps1') -Value '# a'
        try {
            { & $script:Signer -Root $empty -Mode ArtifactSigning } | Should -Throw '*needs -SignToolPath*'
            Get-Content -LiteralPath (Join-Path $empty 'SCRIPTS\A.ps1') -Raw | Should -Not -Match 'SIG # Begin'
        } finally { Remove-Item -LiteralPath $empty -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
