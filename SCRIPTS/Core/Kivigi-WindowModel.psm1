# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - What the Kivigi window shows, and how it chooses the next step.
.DESCRIPTION
    Everything the window knows is worked out here, without drawing anything,
    so that it can be tested without a screen: this PC, its customer, its past
    scans, what AutoFix changed since, and the next step.

    RULES THIS MODULE KEEPS

    1. Only what was read. A figure comes from a scan filed on the stick or
       from Windows; what could not be read is empty, never guessed.
    2. Reading creates nothing. No history folder is made by looking for one.
    3. A PC is tied to a customer by its name AND its serial number. With the
       name alone, the customer is asked.
    4. A customer is never created from a stray key: see Test-WindowClientName.
#>
Set-StrictMode -Version 1.0

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'Fleet\Kivigi-FleetStore.psm1') -DisableNameChecking -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Kivigi-Hardware.psm1') -DisableNameChecking -ErrorAction Stop

$script:Invariant   = [System.Globalization.CultureInfo]::InvariantCulture
$script:ChoiceFile  = 'window.json'
$script:StaleDays   = 7
$script:ShownScans  = 4
# What the engines write when a PC gives no serial number.
$script:NoSerial    = @('', '?', 'Non determine', 'System Serial Number', 'To Be Filled By O.E.M.', 'Default string', 'None')

# ============================================================
# CAN A WINDOW OPEN HERE
# ============================================================
function Get-WindowBlocker {
    <#
    .SYNOPSIS
        Why a window cannot open in this PowerShell: language, thread, or
        nothing ('') when it can be tried.
    #>
    [CmdletBinding()]
    param(
        [string]$LanguageMode = "$($ExecutionContext.SessionState.LanguageMode)",
        [string]$Apartment = "$([System.Threading.Thread]::CurrentThread.GetApartmentState())"
    )
    # A company policy (AppLocker, App Control) puts PowerShell in Constrained
    # Language: no window type may be used there.
    if ($LanguageMode -ne 'FullLanguage') { return 'language' }
    if ($Apartment -ne 'STA') { return 'thread' }
    return ''
}

# ============================================================
# CUSTOMERS
# ============================================================
function ConvertTo-WindowSearchText {
    <#
    .SYNOPSIS
        Lower case, no accents, single spaces: what two names are compared on.
    #>
    param([AllowEmptyString()][string]$Text = '')
    $out = New-Object System.Text.StringBuilder
    foreach ($c in $Text.Normalize([System.Text.NormalizationForm]::FormD).ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($c) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) { [void]$out.Append($c) }
    }
    return ($out.ToString().ToLowerInvariant() -replace '\s+', ' ').Trim()
}

function Format-WindowClientName {
    <#
    .SYNOPSIS
        A typed name made safe to file under and to pass to another window:
        single spaces, and none of the characters a command line reads.
    #>
    param([AllowEmptyString()][string]$Name = '')
    return (($Name -replace '[\x00-\x1F"\\/<>|?*:`$;]', ' ') -replace '\s+', ' ').Trim()
}

function Test-WindowClientName {
    <#
    .SYNOPSIS
        True when a typed name may become a new customer: it starts with a
        letter or a digit and holds at least three of them.
    #>
    param([AllowEmptyString()][string]$Name = '')
    $n = Format-WindowClientName $Name
    return (($n -match '^[\p{L}\p{Nd}]') -and (($n -replace '[^\p{L}\p{Nd}]', '').Length -ge 3))
}

function Get-WindowClientList {
    <#
    .SYNOPSIS
        The customers with a history on this stick, the last one seen first.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir)
    $seen = @{}; $out = @()
    foreach ($s in @(Get-FleetStoreList -ReportsDir $ReportsDir)) {
        $name = Format-WindowClientName "$($s.Name)"
        $key = ConvertTo-WindowSearchText $name
        if (-not $key -or $seen[$key]) { continue }
        $seen[$key] = $true
        $last = $null
        try { $last = (ConvertTo-FleetUtc -Value "$($s.LastSeen)").ToLocalTime() } catch { $last = $null }
        $out += [PSCustomObject]@{ Name = $name; Machines = [int]$s.Machines; LastScan = $last }
    }
    return $out
}

function Find-WindowClient {
    <#
    .SYNOPSIS
        What the customer box shows for what is typed.
    .OUTPUTS
        Matches: customers with a word starting with the text. Exact: one
        already has that name, or would share its folder. CanCreate: the text
        may become a new customer.
    #>
    param([AllowNull()][object[]]$Clients = @(), [AllowEmptyString()][string]$Query = '')
    $all = @($Clients | Where-Object { $null -ne $_ })
    $q = ConvertTo-WindowSearchText $Query
    if (-not $q) { return [PSCustomObject]@{ Matches = $all; Exact = $false; CanCreate = $false; Name = '' } }
    $hits = @($all | Where-Object {
        $n = ConvertTo-WindowSearchText $_.Name
        $n.StartsWith($q, [StringComparison]::Ordinal) -or $n.Contains(" $q")
    })
    $clean = Format-WindowClientName $Query
    $folder = ConvertTo-WindowSearchText (Get-FleetStoreFolderName -Client $clean)
    $same = @($all | Where-Object { (ConvertTo-WindowSearchText (Get-FleetStoreFolderName -Client $_.Name)) -eq $folder })
    if ($same.Count -gt 0 -and $hits.Count -eq 0) { $hits = $same }
    return [PSCustomObject]@{
        Matches = $hits; Exact = ($same.Count -gt 0); Name = $clean
        CanCreate = (($same.Count -eq 0) -and (Test-WindowClientName $Query))
    }
}

function Get-WindowChoice {
    <#
    .SYNOPSIS
        The customer chosen in the window for this PC, or $null.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir, [Parameter(Mandatory)][string]$Hostname, [AllowEmptyString()][string]$Serial = '')
    $p = Join-Path $ReportsDir $script:ChoiceFile
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { $d = Get-Content -LiteralPath $p -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { return $null }
    foreach ($c in @($d.choices)) {
        if ($null -ne $c -and "$($c.hostname)" -eq $Hostname -and "$($c.serial)" -eq $Serial.Trim()) {
            return [PSCustomObject]@{ Client = (Format-WindowClientName "$($c.client)") }
        }
    }
    return $null
}

function Save-WindowChoice {
    <#
    .SYNOPSIS
        Remembers the customer of this PC on the stick. An empty name means
        "no customer", which is a choice too.
    #>
    param(
        [Parameter(Mandatory)][string]$ReportsDir, [Parameter(Mandatory)][string]$Hostname,
        [AllowEmptyString()][string]$Serial = '', [AllowEmptyString()][string]$Client = '',
        [AllowNull()][object[]]$Clues = @()
    )
    $p = Join-Path $ReportsDir $script:ChoiceFile
    $keep = @()
    if (Test-Path -LiteralPath $p) {
        try {
            $d = Get-Content -LiteralPath $p -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
            $keep = @($d.choices | Where-Object { $null -ne $_ -and -not ("$($_.hostname)" -eq $Hostname -and "$($_.serial)" -eq $Serial.Trim()) })
        } catch { $keep = @() }
    }
    if (-not (Test-Path -LiteralPath $ReportsDir)) { $null = New-Item -ItemType Directory -Path $ReportsDir -Force -ErrorAction Stop }
    $keep += [PSCustomObject][ordered]@{ hostname = $Hostname; serial = $Serial.Trim(); client = (Format-WindowClientName $Client); clues = [object[]]@($Clues | Where-Object { $_ } | ForEach-Object { "$($_.Kind):$($_.Value)".ToLowerInvariant() }) }
    $text = [PSCustomObject][ordered]@{ schemaVersion = '1.0'; choices = [object[]]$keep } | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText($p, $text, (New-Object System.Text.UTF8Encoding($false)))
}

# ============================================================
# WHOSE PC IS THIS?
# ============================================================
function ConvertTo-WindowClue {
    <#
    .SYNOPSIS
        What Windows says of the company that owns this PC, the surest first.
        Names every PC may carry are left out: they would prove nothing.
    .OUTPUTS
        Kind (domain, tenant, owner), Value, and Name: the customer it reads as.
    #>
    param([AllowEmptyString()][string]$Domain = '', [AllowEmptyString()][string]$Tenant = '', [AllowEmptyString()][string]$Owner = '', [AllowEmptyString()][string]$Maker = '')
    $out = @()
    $parts = @($Domain.Trim().Trim('.').ToLowerInvariant().Split('.') | Where-Object { $_ })
    if ($parts.Count -gt 0) {
        # corp.contoso.com and contoso.local both read as Contoso.
        $at = [math]::Max(0, $parts.Count - 2)
        if ($at -gt 0 -and @('co', 'com', 'org', 'net', 'gov', 'gouv', 'ac', 'asso') -contains $parts[$at]) { $at-- }
        $word = $parts[$at]
        if (@('workgroup', 'domain', 'domaine', 'corp', 'ad', 'local', 'localdomain', 'internal', 'intra', 'intranet', 'lan', 'home', 'office', 'company', 'entreprise', 'test', 'example', 'onmicrosoft') -notcontains $word) {
            $name = (@($word.Split('-') | Where-Object { $_ } | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }) -join ' ')
            $out += [PSCustomObject]@{ Kind = 'domain'; Value = ($parts -join '.'); Name = $name }
        }
    }
    foreach ($x in @(@('tenant', $Tenant), @('owner', $Owner))) {
        $value = Format-WindowClientName $x[1]
        $key = ConvertTo-WindowSearchText $value
        if (@('', 'default directory', 'repertoire par defaut', 'microsoft', 'microsoft corporation', 'windows', 'windows user', 'utilisateur windows', 'organization', 'organization name', 'organisation',
                'company', 'company name', 'entreprise', 'home', 'maison', 'user', 'utilisateur', 'owner', 'none', 'n/a', 'n a', 'na', 'oem', 'test', 'hp', 'hp inc.', 'hewlett-packard', 'hewlett-packard company',
                'dell', 'dell inc.', 'lenovo', 'acer', 'asus', 'asustek computer inc.', 'toshiba', 'samsung', 'msi', 'fujitsu', 'sony') -contains $key) { continue }
        if ($Maker.Trim() -and $key -eq (ConvertTo-WindowSearchText $Maker)) { continue }
        $out += [PSCustomObject]@{ Kind = $x[0]; Value = $value; Name = $value }
    }
    return $out
}

function Get-WindowClue {
    <#
    .SYNOPSIS
        Reads those clues from Windows. Nothing is sent and nothing is changed.
        A work account added to a personal PC (workplace join) is not read: it
        does not say who owns the PC.
    #>
    $domain = ''; $tenant = ''; $owner = ''; $maker = ''
    try { $c = @(Get-CimInstance Win32_ComputerSystem -ErrorAction Stop)[0]; $maker = "$($c.Manufacturer)"; if ($c.PartOfDomain) { $domain = "$($c.Domain)" } } catch { Write-Verbose "$_" }
    try {
        $d = & dsregcmd.exe /status 2>$null | Out-String
        if ($d -match '(?m)^\s*AzureAdJoined\s*:\s*YES' -and $d -match '(?m)^[^\S\r\n]*TenantName[^\S\r\n]*:[^\S\r\n]*(\S[^\r\n]*)') { $tenant = $Matches[1].Trim() }
    } catch { Write-Verbose "$_" }
    try { $owner = "$((Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).RegisteredOrganization)" } catch { Write-Verbose "$_" }
    return @(ConvertTo-WindowClue -Domain $domain -Tenant $tenant -Owner $owner -Maker $maker)
}

function Get-WindowSuggestion {
    <#
    .SYNOPSIS
        The customer this PC seems to belong to, or $null. Only ever a
        suggestion: the technician confirms it.
    .OUTPUTS
        Client, the clue (Kind, Value), and Why: seen (another PC of that
        customer has the same clue), name (a customer of the stick has that
        name) or new.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir, [AllowNull()][object[]]$Clues = @(), [AllowNull()][object[]]$Clients = @())
    $choices = @()
    $p = Join-Path $ReportsDir $script:ChoiceFile
    if (Test-Path -LiteralPath $p) {
        try { $choices = @((Get-Content -LiteralPath $p -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).choices | Where-Object { $null -ne $_ -and $_.client }) } catch { $choices = @() }
    }
    foreach ($c in @($Clues | Where-Object { $null -ne $_ })) {
        $make = { param($Client, $Why) [PSCustomObject]@{ Client = (Format-WindowClientName $Client); Kind = $c.Kind; Value = $c.Value; Why = $Why } }
        $mark = "$($c.Kind):$($c.Value)".ToLowerInvariant()
        $seen = @($choices | Where-Object { @($_.clues) -contains $mark } | ForEach-Object { "$($_.client)" } | Sort-Object -Unique)
        if ($seen.Count -eq 1) { return (& $make $seen[0] 'seen') }
        if ($seen.Count -gt 1) { continue }   # shared by several customers: it says nothing
        if (-not (Test-WindowClientName $c.Name)) { continue }
        $r = Find-WindowClient -Clients $Clients -Query $c.Name
        $hits = @($r.Matches)
        if ($r.Exact) {
            $folder = Get-FleetStoreFolderName -Client $r.Name
            $hits = @($Clients | Where-Object { (Get-FleetStoreFolderName -Client $_.Name) -eq $folder })
        }
        if ($hits.Count -eq 1) { return (& $make $hits[0].Name 'name') }
        if ($hits.Count -eq 0) { return (& $make $c.Name 'new') }
    }
    return $null
}

# ============================================================
# WHO CORRECTS WHAT
# ============================================================
# The AutoFix corrections that end a defect, by rule. Any other rule in defect
# is for the command guide, and any other AutoFix proposal is maintenance or
# extra hardening: it ends no defect. tests\evaluators\AutoFixMap.Tests.ps1
# proves each line against the code that judges the rules.
$script:FixMap = @{
    8 = @('SEC-001'); 11 = @('SEC-011'); 12 = @('SEC-006'); 14 = @('NET-003', 'SEC-003')
    17 = @('NET-003'); 21 = @('SEC-002'); 36 = @('SEC-017')
}
function Get-WindowFixMap { return $script:FixMap }

function Get-RuleText {
    # What a scan wrote for a rule. It writes both languages; a text alone is
    # the same in both.
    param($Detail)
    if ($null -eq $Detail) { return $null }
    if ($Detail -is [string]) { return [PSCustomObject]@{ fr = $Detail; en = $Detail } }
    $names = @($Detail.PSObject.Properties.Name)
    if ($names -notcontains 'fr' -or $names -notcontains 'en') { return $null }
    return [PSCustomObject]@{ fr = "$($Detail.fr)"; en = "$($Detail.en)" }
}

function Get-WindowCorrection {
    <#
    .SYNOPSIS
        Every rule in defect of a scan, and the AutoFix corrections that end it.
    .OUTPUTS
        Rule (number), Fixes (AutoFix numbers, none for the command guide) and
        Detail (what the scan found: fr and en, or nothing).
    #>
    param([Parameter(Mandatory)]$Data, [Parameter(Mandatory)][string]$Verdicts)
    $said = Get-WindowDetail -Data $Data; $old = ''
    if ($null -ne $said[20]) { $old = "$($said[20].fr) $($said[20].en)" }
    return @(foreach ($n in @(1..42 | Where-Object { $Verdicts[$_ - 1] -ceq 'd' })) {
        $fix = if ($script:FixMap.ContainsKey($n)) { $script:FixMap[$n] } else { @() }
        # AutoFix does not encrypt a disk: rule 14 stays in defect when the
        # system volume is not encrypted, and rule 31 is then in defect too.
        if ($n -eq 14 -and $Verdicts[30] -ceq 'd') { $fix = @() }
        # Of the old protocols of rule 21, AutoFix switches off SMBv1 only.
        if ($n -eq 21 -and ($old -notmatch 'SMBv1' -or $old -match 'NTLMv1|TLS 1\.[01]')) { $fix = @() }
        [PSCustomObject]@{ Rule = $n; Fixes = [object[]]@($fix); Detail = $said[$n - 1] }
    })
}

function Get-WindowGuideCard {
    <#
    .SYNOPSIS
        Where the command guide handles each rule: rule number -> card.
    #>
    param([AllowEmptyString()][string]$Path = '')
    $out = @{}
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $out }
    $html = [System.IO.File]::ReadAllText($Path)
    foreach ($m in [regex]::Matches($html, '(?s)id="(c\d{2,3})">(?:(?!id="c\d).)*?class="gr">R(\d{1,2})\b')) {
        $n = [int]$m.Groups[2].Value
        if (-not $out.ContainsKey($n)) { $out[$n] = $m.Groups[1].Value }
    }
    return $out
}

# ============================================================
# A SCAN IN PROGRESS
# ============================================================
function Get-WindowProgress {
    <#
    .SYNOPSIS
        Where the scan of this PC is, from the file it writes, or $null.
    .OUTPUTS
        State: running, done, failed, or stopped when its process is gone
        before the end. Steps (Id, State, Seconds), Started, Ended, Log, Process.
    #>
    param([Parameter(Mandatory)][string]$Path, [string]$Hostname = [Environment]::MachineName)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { $d = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { return $null }   # half written: read again later
    if ($null -eq $d -or "$($d.hostname)" -ne $Hostname -or -not $d.startedAt) { return $null }
    $read = { param($Text) if ($Text -is [datetime]) { $Text.ToLocalTime() } elseif ($Text) { [datetime]::Parse("$Text", $script:Invariant, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } else { $null } }
    try { $start = & $read $d.startedAt; $end = & $read $d.endedAt } catch { return $null }
    $state = "$($d.state)"
    if ($state -eq 'running') {
        # A number is given again to another process: this one began before the scan.
        $p = Get-Process -Id ([int]$d.process) -ErrorAction SilentlyContinue
        $same = $null -ne $p
        try { if ($same -and $p.StartTime -gt $start.AddSeconds(5)) { $same = $false } } catch { Write-Verbose "$_" }
        if (-not $same) { $state = 'stopped' }
    }
    $steps = @(foreach ($s in @($d.steps)) { [PSCustomObject]@{ Id = "$($s.id)"; State = "$($s.state)"; Seconds = [int]$s.seconds } })
    return [PSCustomObject]@{ State = $state; Steps = [object[]]$steps; Started = $start; Ended = $end; Log = "$($d.log)"; Process = [int]$d.process }
}

function Get-WindowLog {
    <#
    .SYNOPSIS
        The latest result of each of the three tools for one PC: security,
        health, network -> path. Nothing older than -Since.
    #>
    param([Parameter(Mandatory)][string]$LogsDir, [Parameter(Mandatory)][string]$Hostname, [datetime]$Since = [datetime]::MinValue)
    $out = @{}
    foreach ($x in @(@('security', 'SecurityScan'), @('health', 'PCHealth'), @('network', 'NetRepair'))) {
        $rx = '^' + $x[1] + '_' + [regex]::Escape($Hostname) + '_\d{8}_\d{6}\.json$'
        $f = @(Get-ChildItem -LiteralPath $LogsDir -Filter "$($x[1])_*.json" -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $rx -and $_.LastWriteTime -ge $Since } | Sort-Object LastWriteTime -Descending)
        if ($f.Count -gt 0) { $out[$x[0]] = $f[0].FullName }
    }
    return $out
}

function Get-WindowReading {
    <#
    .SYNOPSIS
        What one of the three tools read, as facts and without a verdict.
    .OUTPUTS
        Total and Unread (how many points), and Facts: Id, State (on, off,
        other, none, unread) and Value, a number or a text, when there is one.
        $null when the file is not there, or not written to its end.
    #>
    param([Parameter(Mandatory)][ValidateSet('security', 'health', 'network')][string]$Id, [AllowEmptyString()][string]$Path = '')
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try { $d = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { return $null }
    if ($null -eq $d -or @($d.PSObject.Properties.Name) -notcontains 'Checks') { return $null }
    $all = @($d.Checks | Where-Object { $null -ne $_ })
    $name = if ($Id -eq 'health') { 'Item' } else { 'Check' }
    $find = { param([string]$Like) @($all | Where-Object { "$($_.$name)" -like $Like }) }
    $fact = { param([string]$Key, [string]$State, $Value = $null) [PSCustomObject]@{ Id = $Key; State = $State; Value = $Value } }
    # Pass and the named bad status are a yes and a no. Anything else was not read.
    $yes = { param([string]$Key, $Hit, [string[]]$Bad) & $fact $Key $(if ($null -eq $Hit) { 'unread' } elseif ($Hit.Status -eq 'Pass') { 'on' } elseif ($Bad -contains $Hit.Status) { 'off' } else { 'unread' }) }
    $facts = @(switch ($Id) {
        'security' {
            & $yes 'secureboot' (@(& $find 'Secure Boot')[0]) @('Fail')
            $a = @(& $find 'Real-Time Protection')[0]
            if ($null -ne $a -and $a.Status -eq 'Info') { & $fact 'antivirus' 'other' } else { & $yes 'antivirus' $a @('Fail') }
            & $yes 'encryption' (@(& $find 'BitLocker *(OperatingSystem)')[0]) @('Fail')
        }
        'health' {
            $s = @(& $find 'SMART*')
            & $fact 'smart' $(if (@($s | Where-Object { $_.Status -eq 'Critical' }).Count -gt 0) { 'off' } elseif (@($s | Where-Object { $_.Status -eq 'Pass' }).Count -gt 0) { 'on' } else { 'unread' })
            $b = @(& $find 'Battery Health')[0]
            if (@(& $find 'Battery').Count -gt 0) { & $fact 'battery' 'none' }
            elseif ("$($b.Detail)" -match '(\d+)(?:[.,]\d+)?% capacity') { & $fact 'battery' 'on' ([int]$Matches[1]) } else { & $fact 'battery' 'unread' }
            if ("$(@(& $find 'Uptime')[0].Detail)" -match '^(\d+)(?:[.,]\d+)? days') { & $fact 'uptime' 'on' ([int]$Matches[1]) } else { & $fact 'uptime' 'unread' }
        }
        'network' {
            & $yes 'internet' (@(& $find 'Internet (HTTP)')[0]) @('Fail')
            $w = @(& $find 'Firewall (*')
            if ($w.Count -gt 0) { & $fact 'firewall' $(if (@($w | Where-Object { $_.Status -ne 'Pass' }).Count -eq 0) { 'on' } else { 'off' }) "$(@($w | Where-Object { $_.Status -eq 'Pass' }).Count)/$($w.Count)" } else { & $fact 'firewall' 'unread' }
            $n = @(& $find 'DNS - *')
            & $fact 'dns' $(if ($n.Count -eq 0) { 'unread' } elseif (@($n | Where-Object { $_.Status -eq 'Fail' }).Count -eq 0) { 'on' } else { 'off' })
        }
    })
    return [PSCustomObject]@{ Id = $Id; Total = $all.Count; Unread = @($all | Where-Object { $_.Status -eq 'Undetermined' }).Count; Facts = [object[]]$facts; At = (Get-Item -LiteralPath $Path).LastWriteTime }
}

function Get-WindowFreshVerdict {
    <#
    .SYNOPSIS
        The verdicts of the scan in progress once they are really given, before
        its report is written: the data file, when it is newer than the start.
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][datetime]$Since)
    if (-not (Test-Path -LiteralPath $Path) -or (Get-Item -LiteralPath $Path).LastWriteTime -lt $Since) { return '' }
    try { return (Get-WindowVerdict -Data (Read-ReportData -Path $Path)) } catch { return '' }
}

# ============================================================
# PAST SCANS OF THIS PC
# ============================================================
function Get-WindowVerdict {
    <#
    .SYNOPSIS
        One letter per rule, R1 to R42: o verified, p to complete, d defect,
        h not visible from a workstation, u not read.
    #>
    param([Parameter(Mandatory)]$Data)
    $letters = @('u') * 42
    foreach ($m in @($Data.ModuleDetails)) {
        foreach ($r in @($m.Rules)) {
            if ("$($r.Id)" -notmatch '^R(\d{1,2})$') { continue }
            $i = [int]$Matches[1] - 1
            if ($i -lt 0 -or $i -gt 41) { continue }
            $class = ''
            if (@($r.PSObject.Properties.Name) -contains 'FindingClass') { $class = "$($r.FindingClass)" }
            $letters[$i] = switch ("$($r.Status)") {
                'cv'    { 'o' }
                'hp'    { if ($class -eq 'blind') { 'u' } else { 'h' } }
                'pv'    { switch ($class) { 'defect' { 'd' } 'blind' { 'u' } default { 'p' } } }
                default { 'u' }
            }
        }
    }
    return ($letters -join '')
}

function Get-WindowDetail {
    <#
    .SYNOPSIS
        What the scan wrote for each rule: 42 entries with fr and en, or nothing.
    #>
    param([Parameter(Mandatory)]$Data)
    $out = New-Object object[] 42
    foreach ($r in @($Data.ModuleDetails | ForEach-Object { $_.Rules })) {
        if ("$($r.Id)" -notmatch '^R(\d{1,2})$') { continue }
        $i = [int]$Matches[1] - 1
        if ($i -ge 0 -and $i -le 41 -and @($r.PSObject.Properties.Name) -contains 'Meta' -and $null -ne (Get-RuleText $r.Meta)) { $out[$i] = Get-RuleText $r.Meta }
        elseif ($i -ge 0 -and $i -le 41 -and @($r.PSObject.Properties.Name) -contains 'Detail') { $out[$i] = Get-RuleText $r.Detail }
    }
    return , $out
}

function Get-WindowScanList {
    <#
    .SYNOPSIS
        The scans of this PC for one customer, oldest first.
    .OUTPUTS
        Scans: the last ones, read. Count: how many are on the stick. Files:
        where each one is, and when it was made.
    #>
    param([AllowNull()][object[]]$Hits = @(), [int]$Last = $script:ShownScans)
    $files = @()
    foreach ($h in @($Hits | Where-Object { $null -ne $_ })) {
        $dir = Join-Path (Join-Path (Join-Path $h.Path 'machines') $h.MachineId) 'scans'
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File)) {
            try { $utc = ConvertFrom-FleetStamp -Stamp $f.BaseName } catch { continue }
            $files += [PSCustomObject]@{ Path = $f.FullName; Utc = $utc }
        }
    }
    # The same scan may be filed in two histories.
    $files = @($files | Sort-Object Utc, Path | Group-Object Utc | ForEach-Object { $_.Group[0] } | Sort-Object Utc)
    $scans = @()
    foreach ($f in @($files | Select-Object -Last $Last)) {
        try { $d = Read-ReportData -Path $f.Path } catch { continue }
        $v = Get-WindowVerdict -Data $d
        $scans += [PSCustomObject]@{
            At = $f.Utc.ToLocalTime(); Verdicts = $v; ReportId = "$($d.Report.Id)"; Path = $f.Path
            Corrections = [object[]]@(Get-WindowCorrection -Data $d -Verdicts $v)
            Details = (Get-WindowDetail -Data $d)
            Sources = [object[]]@($d.Report.Sources | Where-Object { $_ } | ForEach-Object { "$($_.File)" }); Missing = [object[]]@($d.Report.MissingSources | Where-Object { $_ } | ForEach-Object { "$_" })
            Defects = ($v.ToCharArray() | Where-Object { $_ -eq 'd' } | Measure-Object).Count
            Read    = ($v.ToCharArray() | Where-Object { 'opd'.IndexOf($_) -ge 0 } | Measure-Object).Count
        }
    }
    return [PSCustomObject]@{ Scans = [object[]]$scans; Count = $files.Count; Files = [object[]]$files }
}

function Find-WindowMachine {
    <#
    .SYNOPSIS
        The histories on the stick that hold this PC, the latest scan first.
    .OUTPUTS
        Sure: the name and the serial number agree. False when one of the two
        serial numbers is unknown: the name alone does not say whose PC it is.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir, [Parameter(Mandatory)][string]$Hostname, [AllowEmptyString()][string]$Serial = '')
    $live = $Serial.Trim()
    $out = @()
    foreach ($s in @(Get-FleetStoreList -ReportsDir $ReportsDir)) {
        foreach ($m in @((Get-FleetManifest -Root $s.Path).machines)) {
            if ("$($m.hostname)".Trim() -ne $Hostname) { continue }
            $known = "$($m.serial)".Trim()
            $blind = ($script:NoSerial -contains $known) -or ($script:NoSerial -contains $live)
            if (-not $blind -and $known -ne $live) { continue }   # another PC with the same name
            $out += [PSCustomObject]@{
                Path = $s.Path; Client = (Format-WindowClientName "$($s.Name)"); MachineId = "$($m.id)"
                LastSeen = "$($m.lastSeen)"; Sure = (-not $blind)
            }
        }
    }
    return @($out | Sort-Object LastSeen -Descending)
}

function Get-WindowTrend {
    <#
    .SYNOPSIS
        better, worse, same, first, none; or unclear when the last scan read
        fewer rules than the one before, since fewer defects would then prove
        nothing.
    #>
    param([AllowNull()][object[]]$Scans = @())
    $s = @($Scans | Where-Object { $null -ne $_ })
    if ($s.Count -eq 0) { return 'none' }
    if ($s.Count -eq 1) { return 'first' }
    $a = $s[-2]; $b = $s[-1]
    if ($b.Defects -gt $a.Defects) { return 'worse' }
    if ($b.Read -lt $a.Read) { return 'unclear' }
    if ($b.Defects -lt $a.Defects) { return 'better' }
    return 'same'
}

function Get-WindowChange {
    <#
    .SYNOPSIS
        When AutoFix last changed this PC or put it back, from its own records
        in REPORTS\Undo. An empty list when nothing is recorded.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir)
    $dir = Join-Path $ReportsDir 'Undo'
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    Import-Module (Join-Path $PSScriptRoot 'Kivigi-ChangeJournal.psm1') -DisableNameChecking -ErrorAction Stop
    $times = @()
    foreach ($r in @(Get-ChangeRecord -Folder $dir -Machine (Get-PcIdentity) | Where-Object { $_.State -eq 'Pending' -or $_.State -eq 'Done' })) {
        foreach ($e in @($r.Record.Entries)) {
            foreach ($t in @("$($e.At)", "$($e.UndoneAt)")) {
                $at = [datetime]::MinValue
                if ($t -and [datetime]::TryParseExact($t, 'yyyy-MM-dd HH:mm:ss', $script:Invariant, [System.Globalization.DateTimeStyles]::None, [ref]$at)) { $times += $at }
            }
        }
    }
    return @($times | Sort-Object)
}

# ============================================================
# NEXT STEP
# ============================================================
# Defects that add up on one PC: what opens the way, then what it leads to.
# The first seven are the ones of the fleet dashboard (Kivigi-FleetInsight.psm1,
# where each is explained). The last: a share open to "Everyone" still asks for
# an account of this PC, and its password can be guessed.
$script:Chains = @(
    @(15, 29, 11), @(12, 29, 11), @(15, 29), @(12, 29), @(8, 9), @(21, 10), @(29, 11), @(10, 9)
)
# Defects on their own, the shortest way into the PC first. Kivigi's own order.
$script:DefectOrder = @(8, 12, 17, 14, 29, 15, 10, 9, 34, 31, 21, 11, 36)

function Get-WindowChain { return $script:Chains }

function Get-WindowDifference {
    <#
    .SYNOPSIS
        What the last scan says differently from the one before, rule by rule.
    .OUTPUTS
        Lost: rules read before and not in defect then, in defect now.
        Fixed: rules in defect then, verified now. A rule that one of the two
        scans did not read is in neither.
        Other: rules read both times, with another verdict that is neither.
    #>
    param([AllowNull()][object[]]$Scans = @())
    $s = @($Scans | Where-Object { $null -ne $_ }); $lost = @(); $fixed = @(); $other = @()
    if ($s.Count -ge 2) {
        $a = "$($s[-2].Verdicts)"; $b = "$($s[-1].Verdicts)"
        for ($i = 0; $i -lt [math]::Min($a.Length, $b.Length); $i++) {
            if ($b[$i] -ceq 'd' -and ($a[$i] -ceq 'o' -or $a[$i] -ceq 'p')) { $lost += $i + 1 }
            elseif ($a[$i] -ceq 'd' -and $b[$i] -ceq 'o') { $fixed += $i + 1 }
            elseif ($a[$i] -cne $b[$i] -and 'opd'.IndexOf($a[$i]) -ge 0 -and 'opd'.IndexOf($b[$i]) -ge 0) { $other += $i + 1 }
        }
    }
    return [PSCustomObject]@{ Lost = [object[]]$lost; Fixed = [object[]]$fixed; Other = [object[]]$other }
}

function Get-WindowAdvice {
    <#
    .SYNOPSIS
        One list of what to do on this PC, the most urgent first: the defects of
        the last scan, what Windows says of the disks now, and what changed.
    .DESCRIPTION
        Written rules, in this order:
          10 fault    Windows reports a problem on a disk: its data first
          20 full     an internal volume is almost full
          30 stick    rule 15 in defect, and an external drive is plugged in now
          35 chain    defects that add up, see $script:Chains
          40 defect   a defect the scan before did not have
          45 tight    an internal volume has little room left
          48 open     an external drive plugged in since the window opened, not encrypted
          50 defect   the other defects, in the order of $script:DefectOrder
          60 open     another external drive that is not encrypted
          65 own      the Kivigi drive is not encrypted
          70 pace     a volume that fills up from scan to scan (an estimate)
          80 added, 81 removed
        A defect stands in one line only, and so does a drive that is not
        encrypted. Nothing to say gives an empty list.
    .PARAMETER Plugged
        The letters plugged in since the window opened.
    .OUTPUTS
        Kind, Rank, Rules, Disk, Volume, Room (another volume of this PC with
        plenty of space), Pace, New (the defect is new since the scan before).
    #>
    param([AllowNull()][object[]]$Scans = @(), [AllowNull()]$Now, [AllowNull()]$Before, [AllowNull()][object[]]$Records = @(), [string[]]$Plugged = @(), [datetime]$Today = (Get-Date))
    $item = {
        param([string]$Kind, [double]$Rank, [object[]]$Rules, $Disk, $Volume)
        [PSCustomObject]@{ Kind = $Kind; Rank = $Rank; Rules = [object[]]@($Rules | Where-Object { $_ }); Disk = $Disk; Volume = $Volume; Room = $null; Pace = $null; New = $false }
    }
    $s = @($Scans | Where-Object { $null -ne $_ }); $out = @()
    $open = @(); if ($s.Count -gt 0) { $v = "$($s[-1].Verdicts)"; $open = @(1..42 | Where-Object { $v.Length -ge $_ -and $v[$_ - 1] -ceq 'd' }) }
    $lost = @((Get-WindowDifference -Scans $s).Lost); $done = @()
    $fresh = { param($d) @($d.volumes | Where-Object { $_ -and $Plugged -contains $_.letter }).Count -gt 0 }

    # A stick plugged in now, on a PC that lets a stick start a program.
    $told = $null
    if ($open -contains 15 -and $null -ne $Now) {
        $out15 = @($Now.disks | Where-Object { $_ -and $_.outside -and -not $_.own } |
            Sort-Object { -not (& $fresh $_) }, { @($_.volumes | Where-Object { $_ -and $_.encryption -eq 'off' }).Count -eq 0 })
        if ($out15.Count -gt 0) {
            $told = $out15[0]
            $out += & $item 'stick' 30 @(15) $told (@($told.volumes | Where-Object { $_ })[0])
            $done += 15
        }
    }
    foreach ($c in $script:Chains) {
        if (@($c | Where-Object { $open -notcontains $_ -or $done -contains $_ }).Count -gt 0) { continue }
        $out += & $item 'chain' (35 - $c.Count / 10) $c $null $null
        $done += $c
    }
    foreach ($n in @($open | Where-Object { $done -notcontains $_ })) {
        $at = [array]::IndexOf($script:DefectOrder, [int]$n); if ($at -lt 0) { $at = 20 + $n }
        $out += & $item 'defect' ($(if ($lost -contains $n) { 40 } else { 50 }) + $at / 100) @($n) $null $null
    }
    foreach ($i in $out) { $i.New = @($i.Rules | Where-Object { $lost -contains $_ }).Count -gt 0 }

    $rank = @{ fault = 10; full = 20; tight = 45; open = 60; own = 65; added = 80; removed = 81 }
    foreach ($a in @(Get-HardwareAdvice -Now $Now -Before $Before)) {
        if ($a.Kind -eq 'open' -and $null -ne $told -and [object]::ReferenceEquals($a.Disk, $told)) { continue }
        $r = $rank[$a.Kind]; if ($a.Kind -eq 'open' -and (& $fresh $a.Disk)) { $r = 48 }
        # Just plugged in: the line about it says more than "was not there".
        if ($a.Kind -eq 'added' -and $a.Disk.outside -and @($a.Disk.volumes | Where-Object { $_ -and $_.encryption -eq 'off' }).Count -gt 0) { continue }
        $i = & $item $a.Kind $r @() $a.Disk $a.Volume
        if ($a.Kind -in @('full', 'tight')) {
            # Somewhere to move files to, in the same PC.
            $i.Room = @($Now.disks | Where-Object { $_ -and -not $_.outside -and $_.health -notin @('warning', 'bad') } | ForEach-Object { $_.volumes } |
                Where-Object { $_ -and $_.letter -ne $a.Volume.letter -and $_.size -and [double]$_.free -ge 100 -and -not (Get-SpaceLevel $_.free $_.size ([bool]$_.system)) } | Sort-Object { -[double]$_.free })[0]
        }
        $out += $i
    }
    foreach ($p in @(Get-DiskPace -Records $Records -Now $Now -Today $Today)) {
        $same = @($out | Where-Object { $_.Kind -in @('full', 'tight') -and $_.Volume.letter -eq $p.Volume.letter })
        if ($same.Count -gt 0) { $same[0].Pace = $p; continue }
        $i = & $item 'pace' 70 @() $p.Disk $p.Volume; $i.Pace = $p; $out += $i
    }
    return @($out | Sort-Object Rank)
}

function Get-WindowNextStep {
    <#
    .SYNOPSIS
        The next step, by six plain rules read in this order.
    .OUTPUTS
        Rule (1 to 6), Step (admin, client, scan, fix, report) and Why, which
        says which sentence goes with it.
    #>
    param(
        [Parameter(Mandatory)][bool]$IsAdmin,
        [Parameter(Mandatory)][bool]$HasClient,
        [AllowNull()][object[]]$Scans = @(),
        [AllowNull()][object[]]$Changes = @(),
        [datetime]$Now = (Get-Date)
    )
    $s = @($Scans | Where-Object { $null -ne $_ }); $c = @($Changes | Where-Object { $null -ne $_ })
    $step = { param($Rule, $Name, $Why, $Days) [PSCustomObject]@{ Rule = $Rule; Step = $Name; Why = $Why; Days = $Days } }

    if (-not $IsAdmin)   { return (& $step 1 'admin' 'admin' 0) }
    if (-not $HasClient) { return (& $step 2 'client' 'client' 0) }
    if ($s.Count -eq 0)  { return (& $step 3 'scan' 'first' 0) }
    $last = $s[-1]
    $days = [int][math]::Floor(($Now.Date - $last.At.Date).TotalDays)
    if (@($c | Where-Object { $_ -gt $last.At }).Count -gt 0) { return (& $step 4 'scan' 'changed' $days) }
    if ($days -gt $script:StaleDays) { return (& $step 3 'scan' 'old' $days) }
    if ($last.Defects -eq 0) { return (& $step 6 'report' 'clean' $days) }
    # Corrections made between the last two scans were read again: what is
    # left is not for AutoFix.
    $since = [datetime]::MinValue
    if ($s.Count -gt 1) { $since = $s[-2].At }
    $reread = ($s.Count -gt 1) -and (@($c | Where-Object { $_ -gt $since -and $_ -le $last.At }).Count -gt 0)
    if ($reread) { return (& $step 6 'report' 'reread' $days) }
    return (& $step 5 'fix' 'defects' $days)
}

# ============================================================
# THIS PC
# ============================================================
function Test-WindowAdmin {
    <#
    .SYNOPSIS
        True when this PowerShell runs as administrator.
    #>
    try { return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
    catch { return $false }
}

function Get-WindowFact {
    <#
    .SYNOPSIS
        What Windows says of this PC. Empty where it does not answer.
    #>
    $f = [ordered]@{ Hostname = [Environment]::MachineName; Serial = ''; Model = ''; Bios = ''; Windows = ''; Build = ''; Address = ''; FreeMemory = $null; IsAdmin = (Test-WindowAdmin) }
    try { $b = @(Get-CimInstance Win32_BIOS -ErrorAction Stop)[0]; $f.Serial = "$($b.SerialNumber)".Trim(); $f.Bios = "$($b.SMBIOSBIOSVersion)".Trim() } catch { Write-Verbose "$_" }
    try { $c = @(Get-CimInstance Win32_ComputerSystem -ErrorAction Stop)[0]; $f.Model = ("$($c.Manufacturer) $($c.Model)" -replace '\s+', ' ').Trim() } catch { Write-Verbose "$_" }
    try {
        $o = @(Get-CimInstance Win32_OperatingSystem -ErrorAction Stop)[0]
        $f.Windows = ("$($o.Caption)" -replace '^Microsoft\s+', '' -replace '^Windows\s+', '').Trim()
        $f.Build = "$($o.BuildNumber)"; $f.FreeMemory = [math]::Round($o.FreePhysicalMemory / 1MB, 1)
    } catch { Write-Verbose "$_" }
    try {
        # The adapter that leads somewhere first: a virtual switch has no gateway.
        $a = @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE' -ErrorAction Stop | Sort-Object { if ($_.DefaultIPGateway) { 0 } else { 1 } })
        if ($a.Count -gt 0) { $f.Address = "$(@($a[0].IPAddress | Where-Object { $_ -match '^\d+(\.\d+){3}$' })[0])" }
    } catch { Write-Verbose "$_" }
    $f.Clues = [object[]]@(Get-WindowClue)
    return [PSCustomObject]$f
}

function Get-WindowReportFile {
    <#
    .SYNOPSIS
        The files written for one scan that are still on the stick.
    .OUTPUTS
        Kind: pdf, html, guide, cards (the guide as a page), commands. Newest first in each kind.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir, [AllowEmptyString()][string]$ReportId = '')
    if ($ReportId -notmatch '^[\w.-]+$' -or -not (Test-Path -LiteralPath $ReportsDir)) { return @() }
    $rx = '^' + [regex]::Escape($ReportId) + '(?<rest>$|[-_ (].*$)'
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $ReportsDir -Filter "$ReportId*" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        if ($f.BaseName -notmatch $rx) { continue }
        $rest = "$($Matches['rest'])"
        $kind = switch ($f.Extension) {
            '.pdf'  { if ($rest -match '^-guide') { 'guide' } else { 'pdf' } }
            '.html' { if ($rest -match '^-guide') { 'cards' } else { 'html' } }
            '.txt'  { 'commands' }
            default { '' }
        }
        if ($kind -and @($out | Where-Object { $_.Kind -eq $kind }).Count -eq 0) { $out += [PSCustomObject]@{ Kind = $kind; Path = $f.FullName; Name = $f.Name } }
    }
    return $out
}

function Get-WindowState {
    <#
    .SYNOPSIS
        Everything the home screen shows, read now.
    .PARAMETER Fact
        What Get-WindowFact returned. Tests give their own.
    #>
    param([Parameter(Mandatory)][string]$ReportsDir, [AllowNull()]$Fact, [AllowNull()][object[]]$Changes, [datetime]$Now = (Get-Date))
    if ($null -eq $Fact) { $Fact = Get-WindowFact }
    $warning = ''
    $hits = @(Find-WindowMachine -ReportsDir $ReportsDir -Hostname $Fact.Hostname -Serial $Fact.Serial)
    $choice = Get-WindowChoice -ReportsDir $ReportsDir -Hostname $Fact.Hostname -Serial $Fact.Serial
    $client = ''; $has = $false; $known = $false
    if ($null -ne $choice) { $client = $choice.Client; $has = $true }
    else {
        $sure = @($hits | Where-Object { $_.Sure })
        if ($sure.Count -gt 0) { $client = $sure[0].Client; $has = $true; $known = $true }
    }
    $clients = [object[]]@(Get-WindowClientList -ReportsDir $ReportsDir)
    $suggestion = $null
    if (-not $has) { $suggestion = Get-WindowSuggestion -ReportsDir $ReportsDir -Clues $Fact.Clues -Clients $clients }
    $mine = @()
    if ($has) {
        $folder = Get-FleetStoreFolderName -Client $client
        $key = ConvertTo-WindowSearchText $client
        $mine = @($hits | Where-Object { (Split-Path $_.Path -Leaf) -eq $folder -or (ConvertTo-WindowSearchText $_.Client) -eq $key })
    }
    $list = Get-WindowScanList -Hits $mine
    if (-not $PSBoundParameters.ContainsKey('Changes')) {
        # Unreadable records must not hide the PC; the window says it instead.
        try { $Changes = @(Get-WindowChange -ReportsDir $ReportsDir) } catch { $Changes = @(); $warning = $_.Exception.Message }
    }
    $files = @(); $hardware = $null
    # How the disks filled up: the records of the last dozen scans.
    $records = [object[]]@(foreach ($f in @($list.Files | Where-Object { $_ } | Select-Object -Last 12)) {
        $r = Read-HardwareRecord -ScanPath $f.Path
        if ($null -ne $r) { [PSCustomObject]@{ At = $f.Utc.ToLocalTime(); Record = $r } }
    })
    if ($list.Scans.Count -gt 0) { $hardware = Read-HardwareRecord -ScanPath $list.Scans[-1].Path; $files = @(Get-WindowReportFile -ReportsDir $ReportsDir -ReportId $list.Scans[-1].ReportId) }
    return [PSCustomObject]@{
        Fact = $Fact; Client = $client; HasClient = $has; Known = $known
        Clients = $clients; Suggestion = $suggestion
        Scans = $list.Scans; ScanCount = $list.Count; Trend = (Get-WindowTrend -Scans $list.Scans)
        Next = (Get-WindowNextStep -IsAdmin $Fact.IsAdmin -HasClient $has -Scans $list.Scans -Changes $Changes -Now $Now)
        Files = [object[]]$files; Warning = $warning; Hardware = $hardware; Records = $records
    }
}

# ============================================================
# TOOLS AND RING
# ============================================================
function Get-WindowToolGroup {
    <#
    .SYNOPSIS
        Every tool of the black menu, by group, with its key and its icon.
    #>
    $t = { param($Key, $Icon) [PSCustomObject]@{ Key = $Key; Icon = $Icon } }
    return @(
        [PSCustomObject]@{ Id = 'read';    Tools = @((& $t 'H' 'file-text'), (& $t '3' 'shield-check'), (& $t '1' 'laptop'), (& $t '2' 'network'), (& $t '4' 'hard-drive'), (& $t '9' 'split')) }
        [PSCustomObject]@{ Id = 'fix';     Tools = @((& $t 'A' 'wrench'), (& $t 'N' 'route'), (& $t 'U' 'undo-2'), (& $t 'P' 'zap')) }
        [PSCustomObject]@{ Id = 'install'; Tools = @((& $t '5' 'monitor-cog'), (& $t '6' 'users'), (& $t '7' 'lock-keyhole')) }
        [PSCustomObject]@{ Id = 'report';  Tools = @((& $t 'R' 'monitor-check'), (& $t 'F' 'building-2'), (& $t 'D' 'monitor'), (& $t '8' 'triangle-alert'), (& $t 'L' 'scroll-text'), (& $t 'T' 'usb'), (& $t 'Q' 'power')) }
    )
}

function Get-WindowChapter {
    <#
    .SYNOPSIS
        The ten chapters of the ANSSI guide, each with its last rule.
    #>
    $id = @('I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X'); $last = @(3, 7, 13, 18, 26, 29, 33, 35, 40, 42)
    return @(0..9 | ForEach-Object { [PSCustomObject]@{ Id = $id[$_]; Last = $last[$_] } })
}

function Get-WindowRingArc {
    <#
    .SYNOPSIS
        The 42 segments of the ring, as path data in a 200 by 200 square: the
        same drawing as the fleet dashboard.
    #>
    $ends = @(Get-WindowChapter | ForEach-Object { $_.Last })
    $gap = 3.0; $w = (360.0 - 10 * $gap) / 42; $at = $gap / 2
    $pt = {
        param([double]$R, [double]$Deg)
        $a = ($Deg - 90) * [math]::PI / 180
        ([math]::Round(100 + $R * [math]::Cos($a), 2)).ToString($script:Invariant) + ' ' + ([math]::Round(100 + $R * [math]::Sin($a), 2)).ToString($script:Invariant)
    }
    $out = @()
    for ($i = 1; $i -le 42; $i++) {
        $a = $at + 0.6; $b = $at + $w - 0.6
        $out += "M$(& $pt 97 $a) A97 97 0 0 1 $(& $pt 97 $b) L$(& $pt 73 $b) A73 73 0 0 0 $(& $pt 73 $a) Z"
        $at += $w; if ($ends -contains $i) { $at += $gap }
    }
    return $out
}

Export-ModuleMember -Function Get-WindowBlocker, ConvertTo-WindowSearchText, Format-WindowClientName, Test-WindowClientName,
    Get-WindowClientList, Find-WindowClient, Get-WindowChoice, Save-WindowChoice, ConvertTo-WindowClue, Get-WindowClue, Get-WindowSuggestion, Get-WindowProgress, Get-WindowLog, Get-WindowReading, Get-WindowFreshVerdict, Get-WindowDetail, Get-WindowFixMap, Get-WindowCorrection, Get-WindowGuideCard, Get-WindowVerdict, Get-WindowScanList,
    Find-WindowMachine, Get-WindowTrend, Get-WindowChange, Get-WindowChain, Get-WindowDifference, Get-WindowAdvice, Get-WindowNextStep, Test-WindowAdmin, Get-WindowFact,
    Get-WindowReportFile, Get-WindowState, Get-WindowToolGroup, Get-WindowChapter, Get-WindowRingArc
