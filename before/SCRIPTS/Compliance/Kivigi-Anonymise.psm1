#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi -- the version of an ANSSI report that can be shared.
.DESCRIPTION
    Names are replaced in the report DATA, before anything is drawn, so every
    page, the file names and the PDF properties are made from data that no
    longer holds them. A search of the finished page for the original names
    (Find-IdentifierLeak) then has the last word.

    What each rule prints from the machine (a share, a VPN connection, a proxy,
    a device) is listed by the collector in the rule's own Private field. The
    prose is never searched for things that look like names: data without those
    lists is refused.

    This is pseudonymity, not anonymity: the model, the Windows version, the date
    and the findings stay, and can be enough to recognise a machine in a small
    fleet. The report says so.
#>

Set-StrictMode -Version 1.0

# Parts of a domain name that name nobody.
$script:PlainDomainParts = @('corp', 'local', 'intra', 'intranet', 'internal', 'interne', 'home', 'office', 'domain', 'domaine', 'workgroup', 'onmicrosoft')

function Get-Field {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return '' }
    $p = $Object.PSObject.Properties[$Name]
    if (-not $p -or $null -eq $p.Value) { return '' }
    return "$($p.Value)".Trim()
}

function Get-ReportLetter {
    <#
    .SYNOPSIS
        The letter of a machine: A for the first one shared, then B, and the same
        letter every time. The file that remembers it names the machines: it stays
        with the owner of the reports.
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Hostname, [string]$Serial = '')
    $list = @()
    if (Test-Path -LiteralPath $Path) {
        # An unreadable file stops here: starting again at A would give one
        # letter to two machines.
        $list = @((Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop).machines | Where-Object { $_ })
    }
    foreach ($m in $list) { if ("$($m.hostname)" -ieq $Hostname -and "$($m.serial)" -ieq $Serial) { return "$($m.letter)" } }
    $n = $list.Count
    $s = ''
    do { $s = [string][char][int](65 + ($n % 26)) + $s; $n = [int][math]::Floor($n / 26) - 1 } while ($n -ge 0)
    $list += [PSCustomObject]@{ letter = $s; hostname = $Hostname; serial = $Serial }
    [System.IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject ([PSCustomObject]@{ machines = @($list) }) -Depth 4), (New-Object System.Text.UTF8Encoding($true)))
    return $s
}

function Get-NamePattern {
    # A name as a whole word. Spaces also match the no-break spaces that French
    # typography puts in.
    param([string]$Name)
    return '(?<![\p{L}\p{Nd}_])' + ([regex]::Escape($Name) -replace '(\\ )+', '\s+') + '(?![\p{L}\p{Nd}_])'
}

function Set-NameLabels {
    # All names in one pass, the longest first: a label just written is never read
    # again, and "Compta" does not cut "Compta-2026" in two.
    param([string]$Text, [hashtable]$Labels, [switch]$MatchCase)
    if (-not $Text -or $Labels.Count -eq 0) { return $Text }
    $names = @($Labels.Keys | Sort-Object -Property @{ Expression = { "$_".Length }; Descending = $true })
    $opt = [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    if (-not $MatchCase) { $opt = $opt -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase }
    $rx = New-Object regex ((@($names | ForEach-Object { '(' + (Get-NamePattern $_) + ')' }) -join '|'), $opt)
    $sb = New-Object System.Text.StringBuilder
    $at = 0
    foreach ($m in $rx.Matches($Text)) {
        [void]$sb.Append($Text.Substring($at, $m.Index - $at))
        for ($i = 0; $i -lt $names.Count; $i++) { if ($m.Groups[$i + 1].Success) { [void]$sb.Append("$($Labels[$names[$i]])"); break } }
        $at = $m.Index + $m.Length
    }
    [void]$sb.Append($Text.Substring($at))
    return $sb.ToString()
}

function Hide-NameShapes {
    # Shapes that always name somebody or something: links, network paths, mail
    # addresses, account identifiers.
    param([string]$Text, [string]$Hidden)
    foreach ($rx in '\b[a-z][a-z0-9+.-]*://[^\s,;)]+', '\\\\[^\s\\,;)]+(\\[^\s,;)]*)?', '[\w.+-]+@[\w-]+(\.[\w-]+)+', '\bS-1-5-21(-\d+)+') {
        $Text = [regex]::Replace($Text, $rx, $Hidden.Replace('$', '$$'), 'IgnoreCase')
    }
    return $Text
}

function Test-ProductWord {
    # A word that Kivigi itself prints ("Public", "Test") proves nothing when it is
    # found on a page.
    param([string]$Name, [string]$ProductText)
    return ($Name.Length -lt 3 -or [regex]::IsMatch($ProductText, (Get-NamePattern $Name), 'IgnoreCase, CultureInvariant'))
}

function ConvertTo-AnonymisedReport {
    <#
    .SYNOPSIS
        A copy of the report data without its names. The original is not touched.
    .PARAMETER Texts
        The labels, in the report's language (report.anssi.anonymised).
    .PARAMETER ProductText
        Every text Kivigi can print by itself.
    .PARAMETER ExtraNames
        Names the data does not hold, such as the account running the tool.
    .OUTPUTS
        Data, Names (what must not be on any page) and Unchecked (the names that
        are also ordinary words of the report, for which a search proves nothing).
    #>
    param([Parameter(Mandatory)]$Data, [Parameter(Mandatory)][string]$Letter, [Parameter(Mandatory)]$Texts,
          [string]$ProductText = '', [string[]]$ExtraNames = @())

    if ((Get-Field $Data.Report 'PrivateMarks') -ne '1') {
        throw 'This report data was collected before v0.15.0 and does not say which of its words are names. Run the diagnostic again (Invoke-ANSSIReport.ps1 -Anonymize).'
    }
    $d = $Data | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $hidden = "$($Texts.hidden)"
    $label = "$($Texts.machine)".Replace('{letter}', $Letter)
    $hostname = Get-Field $Data.Machine 'Hostname'

    $names = @{}
    foreach ($n in @((Get-Field $Data.Machine 'Serial'), (Get-Field $Data.Machine 'Domain'), (Get-Field $Data.Machine 'Tenant'), (Get-Field $Data.Report 'Technician'),
                     (Get-Field $Data.Report 'CustomerContact'), (Get-Field $Data.Report 'Client')) + @($ExtraNames)) {
        if ($n -and $n -ne 'Non determine') { $names[$n] = $hidden }
    }
    # ad.cabinet-exemple.fr: "cabinet-exemple" alone names the customer as well.
    $parts = @((Get-Field $Data.Machine 'Domain') -split '\.')
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($parts.Count -gt 1 -and $i -eq ($parts.Count - 1)) { continue }
        if ($parts[$i].Length -ge 4 -and $script:PlainDomainParts -notcontains $parts[$i]) { $names[$parts[$i]] = $hidden }
    }
    if ($hostname) { $names[$hostname] = $label }
    # An ordinary word stays in the sentences: only the fields that hold it are emptied.
    $inText = @{}
    foreach ($n in $names.Keys) { if (-not (Test-ProductWord $n $ProductText)) { $inText[$n] = $names[$n] } }

    # One number per name and per kind, the same in every rule.
    $given = @{}
    $count = @{}
    $byRule = @{}
    foreach ($m in @($d.ModuleDetails)) {
        foreach ($r in @($m.Rules)) {
            $map = New-Object hashtable ([System.StringComparer]::Ordinal)
            if (@($r.PSObject.Properties.Name) -contains 'Private') {
                foreach ($p in @($r.Private | Where-Object { $_ -and "$($_.Value)" })) {
                    $k = "$($p.Kind)|$($p.Value)"
                    if (-not $given.ContainsKey($k)) {
                        $count["$($p.Kind)"] = 1 + [int]$count["$($p.Kind)"]
                        $t = Get-Field $Texts "$($p.Kind)"
                        if (-not $t) { $t = $hidden }
                        $given[$k] = $t.Replace('{n}', "$($count["$($p.Kind)"])")
                    }
                    $map["$($p.Value)"] = $given[$k]
                    if (-not $names.ContainsKey("$($p.Value)")) { $names["$($p.Value)"] = $given[$k] }
                }
                $r.Private = @()
            }
            $byRule["$($r.Id)"] = $map
        }
    }
    $clean = {
        param([string]$Text, [hashtable]$Map)
        $t = Set-NameLabels -Text $Text -Labels $Map -MatchCase
        $t = Set-NameLabels -Text $t -Labels $inText
        return (Hide-NameShapes -Text $t -Hidden $hidden)
    }
    $cleanField = {
        param($Object, [string]$Name, [hashtable]$Map)
        if (@($Object.PSObject.Properties.Name) -notcontains $Name -or $null -eq $Object.$Name) { return }
        if ($Object.$Name -is [string]) { $Object.$Name = (& $clean $Object.$Name $Map); return }
        foreach ($lang in @('fr', 'en')) {
            if (@($Object.$Name.PSObject.Properties.Name) -contains $lang) { $Object.$Name.$lang = (& $clean "$($Object.$Name.$lang)" $Map) }
        }
    }
    foreach ($m in @($d.ModuleDetails)) {
        foreach ($r in @($m.Rules)) {
            $map = $byRule["$($r.Id)"]
            foreach ($f in 'Meta', 'Detail', 'Evidence') { & $cleanField $r $f $map }
            if (@($r.PSObject.Properties.Name) -contains 'Targets') {
                $r.Targets = @($r.Targets | Where-Object { $_ } | ForEach-Object { if ($map.ContainsKey("$_")) { $map["$_"] } else { $hidden } })
            }
        }
    }
    foreach ($t in @($d.TopFindings | Where-Object { $_ })) {
        $map = $byRule["$($t.RuleId)"]
        if ($null -eq $map) { $map = @{} }
        & $cleanField $t 'RuleNote' $map
    }

    $code = "ANON-$Letter"
    foreach ($s in @($d.Report.Sources | Where-Object { $_ })) {
        # The name of a log is <engine>_<machine>_<date>_<time>.json.
        $stamp = [regex]::Match("$($s.File)", '_(\d{8}_\d{4,6})\.json$').Groups[1].Value
        $s.File = "$($s.Engine)_${code}"
        if ($stamp) { $s.File += "_$stamp" }
        $s.File += '.json'
    }
    $day = [regex]::Match("$($Data.Report.Id)", '^KVG-(\d{8})-').Groups[1].Value
    if (-not $day) { $day = 'REPORT' }
    $d.Report.Id = "KVG-$day-$code-001"
    foreach ($f in 'Technician', 'CustomerContact', 'Client', 'Classification') {
        if (@($d.Report.PSObject.Properties.Name) -contains $f) { $d.Report.$f = '' }
    }
    $d.Machine.Hostname = $label
    foreach ($f in 'Serial', 'Domain', 'Tenant') {
        if (@($d.Machine.PSObject.Properties.Name) -contains $f) { $d.Machine.$f = '' }
    }

    # The model and the system are kept, so their words are ordinary words too.
    $kept = "$ProductText $($d.Machine.MakeModel) $($d.Machine.Os)"
    $check = @(); $skip = @()
    foreach ($n in $names.Keys) { if (Test-ProductWord $n $kept) { $skip += $n } else { $check += $n } }
    return [PSCustomObject]@{ Data = $d; Label = $label; Names = $check; Unchecked = $skip }
}

function Find-IdentifierLeak {
    <#
    .SYNOPSIS
        The original names still present in a finished text. Empty is the only
        acceptable answer.
    #>
    param([string]$Text, [string[]]$Names = @())
    # Fonts and pictures are base64, fingerprints are hexadecimal: neither is read.
    $t = [regex]::Replace("$Text", 'data:[a-z/+.0-9-]+[;,][^"'')\s]+', ' ')
    $t = [regex]::Replace($t, '\b[0-9a-f]{64}\b', ' ')
    # Once as written, once as displayed: a name can be cut by a tag.
    $t = [System.Net.WebUtility]::HtmlDecode($t) + "`n" + [System.Net.WebUtility]::HtmlDecode(($t -replace '<[^>]+>', ''))
    return @($Names | Where-Object { $_ -and [regex]::IsMatch($t, (Get-NamePattern $_), 'IgnoreCase, CultureInvariant') })
}

Export-ModuleMember -Function Get-ReportLetter, ConvertTo-AnonymisedReport, Find-IdentifierLeak, Set-NameLabels
