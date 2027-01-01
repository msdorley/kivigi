# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi -- Localization Engine v1.0
.DESCRIPTION
    Reusable module that provides automatic language detection and string
    localization for all Kivigi scripts.

    LANGUAGE DETECTION CASCADE (highest wins):
        1. Explicit -Language parameter passed to Initialize-Locale
        2. ui.locale in technician.json (schema 2.0; flat "Locale" also read)
        3. Windows UI culture (Get-Culture)
        4. Fallback: English ("en")

    USAGE IN ANY SCRIPT:
        # At the top of your script:
        Import-Module (Join-Path $PSScriptRoot 'Kivigi-Locale.psm1') -Force
        Initialize-Locale

        # Then anywhere in the script:
        $msg = Get-LocaleString 'dashboard.title'
        # => "OPERATIONS DASHBOARD" (en) or "TABLEAU DE BORD" (fr)

        # With variable substitution:
        $msg = Get-LocaleString 'snapshot.saved' @{ Size='4.4 MB'; Time='32s' }
        # => "Snapshot saved: 4.4 MB in 32s" or "Instantane sauvegarde : 4.4 MB en 32s"

    ADDING A NEW LANGUAGE:
        1. Copy E:\CONFIG\lang\en.json to E:\CONFIG\lang\XX.json
        2. Translate all values (keep keys identical)
        3. Set "ui": { "locale": "XX" } in technician.json (or pass -Language XX)

.NOTES
    File: Kivigi-Locale.psm1
    Path: E:\SCRIPTS\Core\Kivigi-Locale.psm1
#>

# Module-scope state
$script:CurrentLocale = 'en'
$script:Strings = @{}
$script:FallbackStrings = @{}
$script:LocaleInitialized = $false
# The bundle files in memory and the time each was written. A PowerShell window
# outlives an update of the program: without this, it kept the texts of the old
# version and showed the new messages in English.
$script:BundleStamps = @{}

function Sync-LocaleBundle {
    # Reads a bundle again when its file has changed. A file that is gone (the
    # stick was removed) or unreadable (half written) leaves the texts in place.
    foreach ($path in @($script:BundleStamps.Keys)) {
        $file = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
        if ($null -eq $file) { continue }
        $stamp = $file.LastWriteTimeUtc
        if ($stamp -eq $script:BundleStamps[$path]) { continue }
        $script:BundleStamps[$path] = $stamp
        try { $fresh = Load-StringFile $path } catch { continue }
        if ((Split-Path -Leaf $path) -eq 'en.json') {
            $script:FallbackStrings = $fresh
            if ($script:CurrentLocale -eq 'en') { $script:Strings = $fresh }
        } else { $script:Strings = $fresh }
    }
}

function Initialize-Locale {
    <#
    .SYNOPSIS
        Detect language and load translation strings. Call once per script.
    .PARAMETER Language
        Explicit language code override (e.g. 'fr', 'en', 'es').
    .PARAMETER ConfigDir
        Path to E:\CONFIG (auto-detected if not specified).
    #>
    [CmdletBinding()]
    param(
        [string]$Language = '',
        [string]$ConfigDir = ''
    )

    # Auto-detect config dir from module location
    if ($ConfigDir -eq '') {
        $modDir = Split-Path -Parent $PSScriptRoot
        if (-not $modDir) { $modDir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
        # Navigate: Core -> SCRIPTS -> USB root -> CONFIG
        $usbRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
        $ConfigDir = Join-Path $usbRoot 'CONFIG'
    }

    $langDir = Join-Path $ConfigDir 'lang'

    # === DETECTION CASCADE ===

    # Priority 1: Explicit parameter
    $detected = $Language

    # Priority 2: Config file
    if ($detected -eq '') {
        $cfgCandidates = @(
            (Join-Path $ConfigDir 'technician.json'),
            (Join-Path $ConfigDir 'Kivigi.config.json')
        )
        foreach ($cfgPath in $cfgCandidates) {
            if (Test-Path $cfgPath) {
                try {
                    $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
                    # technician.json schema 2.0 (the shipped template and
                    # DOCS/INSTALL.md) keeps the language in ui.locale. Only the
                    # old flat names were read, so a 2.0 file never set the
                    # language and Windows' culture decided instead.
                    $v = Get-TechnicianValue -Object $cfg -Paths @('ui.locale','Locale','Language','Lang','Culture')
                    if ($v) { $detected = $v.ToLower() }
                } catch { }
                if ($detected -ne '') { break }
            }
        }
    }

    # Priority 3: Windows UI culture
    if ($detected -eq '') {
        try {
            $culture = (Get-Culture).TwoLetterISOLanguageName
            # 'iv' is the invariant culture (a stripped-down host): not a
            # language, and there is no iv.json to load.
            if ($culture -and $culture -ne 'iv') { $detected = $culture.ToLower() }
        } catch { }
    }

    # Priority 4: Fallback
    if ($detected -eq '') { $detected = 'en' }

    # Normalize: accept 'fr-FR', 'fr_FR', 'fra' -> 'fr'
    $detected = ($detected -split '[-_]')[0].ToLower()
    if ($detected.Length -gt 3) { $detected = $detected.Substring(0, 2) }

    $script:CurrentLocale = $detected

    # === LOAD STRINGS ===

    # Always load English as fallback
    $script:BundleStamps = @{}
    $enFile = Join-Path $langDir 'en.json'
    if (Test-Path $enFile) {
        $enFile = (Get-Item -LiteralPath $enFile).FullName
        $script:BundleStamps[$enFile] = (Get-Item -LiteralPath $enFile).LastWriteTimeUtc
        try {
            $script:FallbackStrings = Load-StringFile $enFile
        } catch {
            Write-Warning "Kivigi-Locale: Failed to load en.json: $_"
            $script:FallbackStrings = @{}
        }
    }

    # Load target language
    if ($detected -ne 'en') {
        $langFile = Join-Path $langDir "$detected.json"
        if (Test-Path $langFile) {
            $langFile = (Get-Item -LiteralPath $langFile).FullName
            $script:BundleStamps[$langFile] = (Get-Item -LiteralPath $langFile).LastWriteTimeUtc
            try {
                $script:Strings = Load-StringFile $langFile
            } catch {
                Write-Warning "Kivigi-Locale: Failed to load $detected.json: $_"
                $script:Strings = @{}
            }
        } else {
            # Language file not found -- fall back to English
            Write-Warning "Kivigi-Locale: $detected.json not found in $langDir, falling back to English"
            $script:Strings = @{}
            $script:CurrentLocale = 'en'
        }
    } else {
        $script:Strings = $script:FallbackStrings
    }

    $script:LocaleInitialized = $true

    return $script:CurrentLocale
}

function Load-StringFile {
    <#
    .SYNOPSIS
        Load a JSON translation file and flatten nested keys with dot notation.
        { "dashboard": { "title": "Hello" } } becomes { "dashboard.title" = "Hello" }
    #>
    param([string]$Path)

    $raw = Get-Content $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $flat = @{}
    Flatten-Object -Obj $raw -Prefix '' -Output $flat
    return $flat
}

function Render-RichTextValue {
    <#
    .SYNOPSIS
        Render a structured rich-text bundle value (Phase 6.1 Option B) to an
        HTML string. The value has a parts array and a separator; presentation
        lives here, not in the translation, so translators see plain text only.
    .NOTES
        Separators: br (visual line break), para (each part in its own <p>),
        space (single space), none (direct concatenation). Unknown separators
        fall back to br. Never throws; degrades to empty string on bad input.
    #>
    param($Value)
    if ($null -eq $Value) { return '' }
    $names = @($Value.PSObject.Properties.Name)
    if (($names -notcontains 'parts') -or ($names -notcontains 'separator')) { return '' }
    $parts = @($Value.parts)
    $sep   = "$($Value.separator)"
    # Normalize parts to strings
    $parts = @($parts | ForEach-Object { "$_" })
    if ($parts.Count -eq 0) { return '' }
    switch ($sep) {
        'br'    { return ($parts -join '<br>') }
        'space' { return ($parts -join ' ') }
        'none'  { return ($parts -join '') }
        'para'  { return (($parts | ForEach-Object { "<p>$_</p>" }) -join '') }
        default  { return ($parts -join '<br>') }
    }
}

function Flatten-Object {
    param($Obj, [string]$Prefix, [hashtable]$Output)

    if ($null -eq $Obj) { return }

    $props = @()
    if ($Obj -is [System.Management.Automation.PSCustomObject]) {
        $props = @($Obj.PSObject.Properties)
    } elseif ($Obj -is [System.Collections.IDictionary]) {
        $props = @($Obj.GetEnumerator() | ForEach-Object {
            [PSCustomObject]@{ Name = $_.Key; Value = $_.Value }
        })
    }

    foreach ($p in $props) {
        $key = if ($Prefix) { "$Prefix.$($p.Name)" } else { $p.Name }
        $val = $p.Value

        if ($null -eq $val) {
            $Output[$key] = ''
        } elseif ($val -is [string] -or $val -is [int] -or $val -is [bool] -or $val -is [double]) {
            $Output[$key] = "$val"
        } elseif ($val -is [System.Management.Automation.PSCustomObject] -or $val -is [System.Collections.IDictionary]) {
            # Rich-text leaf: an object with both 'parts' and 'separator' is a
            # structured value (Phase 6.1 Option B), NOT a namespace to flatten.
            $isRich = $false
            if ($val -is [System.Management.Automation.PSCustomObject]) {
                $vn = @($val.PSObject.Properties.Name)
                if (($vn -contains 'parts') -and ($vn -contains 'separator')) { $isRich = $true }
            }
            if ($isRich) {
                $Output[$key] = Render-RichTextValue -Value $val
            } else {
                Flatten-Object -Obj $val -Prefix $key -Output $Output
            }
        } elseif ($val -is [array]) {
            # Arrays stored as joined string (for lists of items)
            $Output[$key] = ($val -join '|')
        } else {
            $Output[$key] = "$val"
        }
    }
}

function Resolve-PluralForms {
    <#
    .SYNOPSIS
        Resolve {name|singular|plural} in a string by the number in Vars[name].
    #>
    param([string]$Text, [hashtable]$Vars, [string]$Language = 'en')
    if (-not $Text -or $Text.IndexOf('|') -lt 0) { return $Text }
    foreach ($m in @([regex]::Matches($Text, '\{(\w+)\|([^|{}]*)\|([^|{}]*)\}'))) {
        $name = $m.Groups[1].Value
        if (-not $Vars.ContainsKey($name)) { continue }
        # The renderer passes some numbers already wrapped in markup.
        $raw = [regex]::Replace("$($Vars[$name])", '<[^>]*>', '')
        # No TryParse: a PC whose policy limits PowerShell refuses [ref].
        $n = if ($raw.Trim() -match '^-?\d{1,9}$') { [int]$raw } else { 2 }
        $one = ($n -eq 1) -or ($Language -eq 'fr' -and $n -eq 0)
        $form = $m.Groups[3].Value
        if ($one) { $form = $m.Groups[2].Value }
        $Text = $Text.Replace($m.Value, $form)
    }
    return $Text
}

function Get-LocaleString {
    <#
    .SYNOPSIS
        Get a localized string by key, with optional variable substitution.
    .PARAMETER Key
        Dot-notation key (e.g. "dashboard.title").
    .PARAMETER Vars
        Hashtable of variables to substitute. {Name} in the string becomes
        the value of $Vars['Name'].
    .PARAMETER Default
        Fallback if key is not found in any language file.
    .EXAMPLE
        Get-LocaleString 'snap.saved' @{ Size='4.4 MB' }
        # "Snapshot saved: 4.4 MB"
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Key,
        [hashtable]$Vars = @{},
        [string]$Default = ''
    )

    if (-not $script:LocaleInitialized) {
        Initialize-Locale | Out-Null
    }
    Sync-LocaleBundle

    # Try current locale first, then English fallback
    $str = ''
    if ($script:Strings.ContainsKey($Key)) {
        $str = $script:Strings[$Key]
    } elseif ($script:FallbackStrings.ContainsKey($Key)) {
        $str = $script:FallbackStrings[$Key]
    }

    # If still empty, use default or key itself
    if ($str -eq '') {
        $str = if ($Default) { $Default } else { $Key }
    }

    # Singular or plural: {count|one form|other form}, chosen by the value of
    # $Vars['count']. French takes the singular below 2, English for 1 only.
    # Keys.Count: with a value named "count", $Vars.Count is that value, and 0
    # of something left the raw {count} on screen.
    if ($Vars.Keys.Count -gt 0) {
        $str = Resolve-PluralForms -Text $str -Vars $Vars -Language $script:CurrentLocale
    }

    # Variable substitution: replace {VarName} with $Vars['VarName']
    if ($Vars.Keys.Count -gt 0) {
        foreach ($vk in $Vars.Keys) {
            # A "$" in a value (a share named Data$) is text, not a regex group.
            $str = $str -replace "\{$vk\}", "$($Vars[$vk])".Replace('$', '$$')
        }
    }

    return $str
}

function Get-LocaleGap {
    <#
    .SYNOPSIS
        Keys under a prefix that the current language lacks, or words with
        other {values} than the English text. An empty list: the language can
        be shown without mixing it with English.
    #>
    param([Parameter(Mandatory)][string]$Prefix)
    if (-not $script:LocaleInitialized) { Initialize-Locale | Out-Null }
    Sync-LocaleBundle
    if ($script:CurrentLocale -eq 'en') { return @() }
    $names = { param($t) (@([regex]::Matches("$t", '\{(\w+)(?:\|[^{}]*)?\}') | ForEach-Object { $_.Groups[1].Value }) | Sort-Object -Unique) -join ',' }
    $gap = @()
    foreach ($k in $script:FallbackStrings.Keys) {
        if (-not $k.StartsWith($Prefix, [System.StringComparison]::Ordinal)) { continue }
        if (-not $script:Strings.ContainsKey($k)) { $gap += $k; continue }
        if ((& $names $script:FallbackStrings[$k]) -cne (& $names $script:Strings[$k])) { $gap += $k }
    }
    return $gap
}

function Get-TechnicianValue {
    <#
    .SYNOPSIS
        First non-empty value found at one of the given paths of a parsed
        technician.json object ('' when none).
    .DESCRIPTION
        technician.json schema 2.0 nests its fields (operator.name,
        operator.employeeId, deployment.region, ui.locale ...); files written
        before 2.0 used flat names (Name, EmployeeId, Region, Locale). Callers
        pass the 2.0 path first and the flat name after it, so both shapes
        work. A value still holding a template placeholder ('<Your Full
        Name>') counts as empty: it is not a name to print in a report.
    #>
    param($Object, [string[]]$Paths)
    if ($null -eq $Object) { return '' }
    foreach ($path in $Paths) {
        $v = $Object
        foreach ($part in $path.Split('.')) {
            if ($null -eq $v -or $null -eq $v.PSObject) { $v = $null; break }
            $prop = $v.PSObject.Properties[$part]
            $v = if ($prop) { $prop.Value } else { $null }
        }
        if ($null -eq $v -or -not ($v -is [string] -or $v -is [ValueType])) { continue }
        $t = ([string]$v).Trim()
        if ($t -and -not $t.StartsWith('<')) { return $t }
    }
    return ''
}

function Get-TechnicianSetting {
    <#
    .SYNOPSIS
        Reads one setting from CONFIG\technician.json, either schema shape.
    .EXAMPLE
        Get-TechnicianSetting -Paths 'operator.name','Name'
    #>
    param(
        [Parameter(Mandatory)] [string[]]$Paths,
        [string]$ConfigDir = ''
    )
    if ($ConfigDir -eq '') {
        $ConfigDir = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'CONFIG'
    }
    $file = Join-Path $ConfigDir 'technician.json'
    if (-not (Test-Path -LiteralPath $file)) { return '' }
    try {
        $cfg = Get-Content -LiteralPath $file -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch { return '' }
    return (Get-TechnicianValue -Object $cfg -Paths $Paths)
}

function Get-CurrentLocale {
    <#
    .SYNOPSIS
        Returns the currently active locale code (e.g. 'en', 'fr').
    #>
    if (-not $script:LocaleInitialized) { Initialize-Locale | Out-Null }
    return $script:CurrentLocale
}

function Get-AvailableLocales {
    <#
    .SYNOPSIS
        Returns an array of available locale codes based on files in E:\CONFIG\lang\.
    #>
    $usbRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $langDir = Join-Path (Join-Path $usbRoot 'CONFIG') 'lang'
    if (-not (Test-Path $langDir)) { return @('en') }
    $files = @(Get-ChildItem -Path $langDir -Filter '*.json' -ErrorAction SilentlyContinue)
    return @($files | ForEach-Object { $_.BaseName })
}

function Enter-ReportLocale {
    <#
    .SYNOPSIS
        Switches to the report language before an engine writes its HTML.
    .DESCRIPTION
        Invoke-Kivigi runs each engine with KIVIGI_CONSOLE_LANGUAGE=en so
        it can read the engine's console text ('Grade:', 'Pass: | Warn:'). The
        report is for the customer, so the master also passes the operator's
        language in KIVIGI_REPORT_LANGUAGE. When that differs from the
        current locale, this switches to it and returns the language to go
        back to; otherwise it returns '' and changes nothing.
        Call Exit-ReportLocale with the result once the HTML is built.
    #>
    $want = "$env:KIVIGI_REPORT_LANGUAGE".Trim().ToLower()
    if ($want -eq '') { return '' }
    $current = ''
    try { $current = Get-CurrentLocale } catch { return '' }
    if ($want -eq $current) { return '' }
    if (@(Get-AvailableLocales) -notcontains $want) { return '' }
    try { $null = Initialize-Locale -Language $want } catch { return '' }
    return $current
}

function Exit-ReportLocale {
    <#
    .SYNOPSIS
        Returns to the console language after Enter-ReportLocale.
    #>
    param([string]$Previous = '')
    if ($Previous -eq '') { return }
    try { $null = Initialize-Locale -Language $Previous } catch { }
}

# Export module members
Export-ModuleMember -Function Initialize-Locale, Get-LocaleString, Get-LocaleGap, Resolve-PluralForms, Get-CurrentLocale, Get-AvailableLocales, Get-TechnicianSetting, Get-TechnicianValue, Enter-ReportLocale, Exit-ReportLocale
