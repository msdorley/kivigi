#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
    Audit-NoMachineIdentifiersInAIPrompts.Tests.ps1 -- Kivigi Phase 8.2c
    (design 6.3-R12, 6.3-D16, 6.3-SC-7)

    The fleet drift narrative is the one place where data about a customer's
    whole fleet could leave the machine. The product claims that only
    aggregate figures do: no hostname, no serial, no machine id. This audit
    is that claim, tested.

    It builds a 20-machine fleet whose names are chosen to be awkward
    (department names, an IP address as a hostname, an e-mail-shaped name,
    serials, lower case, spaces), builds the prompt the narrative would send,
    and checks that none of them is in it. It then checks that the guard
    refuses a prompt that does carry one, that a refused prompt is never
    handed to the AI client, and that no other fleet code calls the client.

    No call is made to any API: the client is replaced by a recorder.
#>

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetDrift.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetDashboard.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $script:RepoRoot 'SCRIPTS\Fleet\Kivigi-FleetNarration.psm1') -Force -DisableNameChecking
    Set-FleetDashboardLookup -Lookup $null

    $script:Hostnames = @(
        'WS-PAYROLL-01', 'WS-PAYROLL-02', 'ceo-laptop', 'SRV2019DC01', '10.20.30.40',
        'admin.desk@corp.example', 'RECEPTION', 'Finance PC 3', 'LAB-7F3A9C21', 'DIRECTION-GENERALE',
        'KIOSK', 'PC-MEDECIN', 'HR-CONFIDENTIAL', 'LT-0042', 'BUILD-AGENT-9',
        'SALLE-REUNION', 'TABLET-01', 'VM-TEST-OLD', 'COMPTABILITE', 'STAGIAIRE-2'
    )
    $script:Serials = @(0..19 | ForEach-Object { 'SN{0:D6}X{1}' -f (734211 + $_), ($_ % 7) })
    $script:T0 = [datetime]'2026-06-01T00:00:00'

    function New-Snap {
        param([System.Random]$Rng)
        $classes = @('ok', 'ok', 'ok', 'partial', 'gap', 'defect', 'blind', 'hp')
        $a = @{}; $sev = @{}
        for ($r = 1; $r -le 42; $r++) {
            $c = $classes[$Rng.Next(0, $classes.Count)]
            $a["R$r"] = $c
            $sev["R$r"] = switch ($c) { 'defect' { 3 } 'blind' { 3 } 'gap' { 2 } 'partial' { 1 } default { 0 } }
        }
        return @{ anssi = $a; nis2 = @{ 'Art21-2-a' = 'clear'; 'Art21-2-b' = 'issue' }; iso27001 = @{ 'A.8.8' = 'partial' }; Severity = $sev }
    }

    $rng = New-Object System.Random(6312)
    $script:Manifest = [PSCustomObject]@{ machines = @() }
    $machines = @()
    for ($i = 0; $i -lt 20; $i++) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $id = (([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("salt:$i")))) -replace '-', '').ToLowerInvariant()
        $sha.Dispose()
        $script:Manifest.machines += [PSCustomObject]@{ id = $id; hostname = $script:Hostnames[$i]; serial = $script:Serials[$i]; status = 'active' }
        $scans = @(
            [PSCustomObject]@{ ScanUtc = $script:T0.AddDays(2); Snapshot = (New-Snap $rng) },
            [PSCustomObject]@{ ScanUtc = $script:T0.AddDays(20); Snapshot = (New-Snap $rng) }
        )
        $machines += [PSCustomObject]@{ Id = $id; Label = $script:Hostnames[$i]; Status = 'active'; Scans = $scans }
    }
    $agg = New-FleetAggregation -Machines $machines -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28)
    $script:Model = (New-FleetDriftModel -Aggregation $agg -GeneratedAtUtc '2026-06-29T00:00:00Z').Model
    $script:Ids = Get-FleetIdentifiers -Manifest $script:Manifest -Model $script:Model
    $script:Prompt = ConvertTo-FleetNarrationInput -Model $script:Model -Language 'fr'
}

AfterAll {
    foreach ($m in @('Kivigi-FleetNarration', 'Kivigi-FleetDashboard', 'Kivigi-FleetDrift')) {
        Remove-Module $m -Force -ErrorAction SilentlyContinue
    }
}

Describe 'No machine identifier reaches an AI prompt (6.3-R12)' -Tag 'Slow' {

    It 'the fleet under test carries real-looking identifiers' {
        $script:Ids.Count | Should -BeGreaterOrEqual 60
        # The model itself does name the machines: the guard is not vacuous.
        ($script:Model | ConvertTo-Json -Depth 12) | Should -Match 'WS-PAYROLL-01'
    }

    It 'the prompt carries aggregate figures' {
        $script:Prompt | Should -Match 'Fleet size: 20 active machines'
        $script:Prompt | Should -Match 'Target language: French'
    }

    It 'the prompt names no hostname, serial or machine id' {
        $hits = @()
        foreach ($v in @($script:Hostnames + $script:Serials)) {
            if ($script:Prompt.IndexOf($v, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits += $v }
        }
        foreach ($m in $script:Manifest.machines) {
            if ($script:Prompt.IndexOf($m.id.Substring(0, 8), [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits += $m.id.Substring(0, 8) }
        }
        $hits | Should -BeNullOrEmpty
    }

    It 'the prompt passes the guard' {
        { Assert-NoMachineIdentifiersInInput -Text $script:Prompt -Identifiers $script:Ids } | Should -Not -Throw
    }

    It 'the guard refuses a prompt that carries a fleet identifier, in any case' {
        { Assert-NoMachineIdentifiersInInput -Text ($script:Prompt + "`nworst: ws-payroll-02") -Identifiers $script:Ids } | Should -Throw
        { Assert-NoMachineIdentifiersInInput -Text ($script:Prompt + "`n" + $script:Serials[3]) -Identifiers $script:Ids } | Should -Throw
    }

    It 'the guard refuses what no list names: <Kind>' -ForEach @(
        @{ Kind = 'an IPv4 address'; Extra = 'seen at 192.168.1.77' }
        @{ Kind = 'an e-mail address'; Extra = 'contact jean.dupont@client.example' }
        @{ Kind = 'a hex run'; Extra = 'machine 9f2acce1' }
        @{ Kind = 'a serial-like token'; Extra = 'serial 5CG7212XYZ' }
    ) {
        { Assert-NoMachineIdentifiersInInput -Text ($script:Prompt + "`n" + $Extra) } | Should -Throw
    }

    It 'a token inside a word is not a match: a host named KIOSK does not block "kiosks"' {
        { Assert-NoMachineIdentifiersInInput -Text 'shared kiosks are common' -Identifiers @('KIOSK') } | Should -Not -Throw
    }
}

Describe 'The client only ever sees a checked prompt' -Tag 'Slow' {

    It 'what is handed to the client is the checked prompt, with the narrative system prompt' {
        $script:Seen = $null
        $rec = { param($Prompt, $SystemPrompt, $CallingContext, $TaskTier, $MaxCostUSD, $OutputMultiplier, $MaxTokens, $ConfigDir, $LogsDir)
            $script:Seen = @{ Prompt = $Prompt; System = $SystemPrompt; Tier = $TaskTier; Max = $MaxCostUSD }
            [PSCustomObject]@{ Success = $true; Response = 'Texte.'; Model = 'test-model'; CostUSD = 0.01; FailureReason = ''; AuditRecordPath = $null } }
        $r = Invoke-FleetNarration -Model $script:Model -Identifiers $script:Ids -Language 'fr' -Invoker $rec
        $r.Success | Should -BeTrue
        $script:Seen.Prompt | Should -Be $script:Prompt
        $script:Seen.Tier | Should -Be 'Narration'
        $script:Seen.Max | Should -Be 1
        $script:Seen.System | Should -Match 'Do not name machines'
    }

    It 'a prompt that fails the guard is never handed to the client' {
        $script:Called = $false
        $rec = { param($Prompt) $script:Called = $true; [PSCustomObject]@{ Success = $true; Response = 'x' } }
        # A host named like a rule id collides with the prompt's own text: the
        # guard cannot tell them apart, so it must refuse rather than guess.
        $r = Invoke-FleetNarration -Model $script:Model -Identifiers @($script:Ids + @(1..42 | ForEach-Object { "R$_" }) + 'Art21-2-b') -Invoker $rec
        $r.Success | Should -BeFalse
        $r.FailureReason | Should -Be 'PrivacyCheck'
        $script:Called | Should -BeFalse
    }

    It 'a window with no scans calls nothing and costs nothing' {
        $script:Called = $false
        $rec = { param($Prompt) $script:Called = $true }
        $empty = (New-FleetDriftModel -Aggregation (New-FleetAggregation -Machines @() -WindowStart $script:T0 -WindowEnd $script:T0.AddDays(28))).Model
        $r = Invoke-FleetNarration -Model $empty -Invoker $rec
        $r.FailureReason | Should -Be 'NoScansInWindow'
        $script:Called | Should -BeFalse
    }
}

Describe 'No other fleet code talks to the AI client' -Tag 'Slow' {

    It 'Invoke-KivigiAI is called from the narration module only, after the guard' {
        $fleet = Join-Path $script:RepoRoot 'SCRIPTS\Fleet'
        $callers = @()
        foreach ($f in @(Get-ChildItem -LiteralPath $fleet -File | Where-Object { $_.Extension -in @('.ps1', '.psm1') })) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Invoke-KivigiAI' }, $true)
            if (@($calls).Count -gt 0) { $callers += $f.Name }
        }
        $callers | Should -Be @('Kivigi-FleetNarration.psm1')

        $src = Get-Content -LiteralPath (Join-Path $fleet 'Kivigi-FleetNarration.psm1') -Raw
        $body = $src.Substring($src.IndexOf('function Invoke-FleetNarration'))
        $body.IndexOf('Assert-NoMachineIdentifiersInInput') | Should -BeGreaterThan 0
        $body.IndexOf('Assert-NoMachineIdentifiersInInput') | Should -BeLessThan $body.IndexOf('Invoke-KivigiAI @')
    }
}
