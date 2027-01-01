# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - what every printed document shares: brand, fonts, content policy, PDF.
.DESCRIPTION
    Dot-sourced by the ANSSI report renderer and by the fleet dashboard, so that
    the two documents keep one identity and one way of writing a PDF.

    The caller provides $ProjectRoot and the functions Write-Step, Write-OK and
    Write-Warn. Nothing runs when this file is loaded; it only defines functions
    and the three variables they read.
#>

# --------------------------------------------------------------------------
# Identite de marque : une configuration, pas un litteral
# --------------------------------------------------------------------------
# Le nom du produit etait ecrit en dur dans le modele, dans l'en-tete courant,
# dans les metadonnees PDF et dans cinq chaines traduites par langue. Une
# livraison en marque blanche aurait affiche "Acme Audit" partout et
# "Kivigi" au detour de la regle R38 -- le genre d'incoherence qu'un
# client remarque avant tout le reste.
#
# CONFIG\brand.json porte ce qui ne se traduit pas : un nom, une couleur, une
# marque. Les bundles portent la prose et y renvoient par {product}. Le nom
# n'existe donc qu'a un seul endroit.
function Get-BrandProfile {
    param([string]$ConfigDir)
    # Valeurs de repli : le rapport doit sortir meme si le fichier manque.
    $brand = [PSCustomObject]@{
        ProductName = 'Kivigi'
        SealColor   = '#17365D'
        MarkSvg     = ''
    }
    $path = Join-Path $ConfigDir 'brand.json'
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Warn 'CONFIG\brand.json not found: the report carries the built-in identity.'
        return $brand
    }
    try {
        $j = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $names = @($j.PSObject.Properties.Name)
        if ($names -contains 'productName' -and $j.productName) { $brand.ProductName = "$($j.productName)" }
        if ($names -contains 'sealColor'   -and $j.sealColor)   { $brand.SealColor   = "$($j.sealColor)" }
        if ($names -contains 'markSvg'     -and $j.markSvg)     { $brand.MarkSvg     = "$($j.markSvg)" }
        if ($brand.SealColor -notmatch '^#[0-9A-Fa-f]{6}$') {
            Write-Warn "brand.json: sealColor '$($brand.SealColor)' is not a #rrggbb colour; the built-in one is used."
            $brand.SealColor = '#17365D'
        }
        Write-OK "Brand profile: $($brand.ProductName)"
    } catch {
        Write-Warn "brand.json could not be read ($($_.Exception.Message)): the built-in identity is used."
    }
    return $brand
}

# La marque, a la taille demandee. Un nom compose ne doit pas se couper en fin
# de ligne : l'espace interne devient insecable dans le HTML.
function Get-BrandMark {
    # -Inverse is the mark on a panel of the seal colour: the two colours swap.
    param($Brand, [int]$Size, [bool]$Inverse = $false)
    if (-not $Brand.MarkSvg) { return '' }
    $tile = $Brand.SealColor; $glyph = Get-OnColor $Brand.SealColor
    if ($Inverse) { $tile, $glyph = $glyph, $tile }
    return $Brand.MarkSvg.Replace('{size}', [string]$Size).Replace('{seal}', $tile).Replace('{on}', $glyph)
}
# What reads on the seal colour: white, or ink when a customer's colour is too
# light for white text (WCAG contrast below 4.5).
function Get-Luminance {
    param([string]$Hex)
    $lum = 0.0
    $w = @(0.2126, 0.7152, 0.0722)
    for ($i = 0; $i -lt 3; $i++) {
        $c = [Convert]::ToInt32($Hex.Substring(1 + 2 * $i, 2), 16) / 255.0
        if ($c -le 0.03928) { $c = $c / 12.92 } else { $c = [math]::Pow(($c + 0.055) / 1.055, 2.4) }
        $lum += $w[$i] * $c
    }
    return $lum
}
function Get-Contrast {
    param([string]$A, [string]$B)
    $x = Get-Luminance $A
    $y = Get-Luminance $B
    return (([math]::Max($x, $y) + 0.05) / ([math]::Min($x, $y) + 0.05))
}
function Get-OnColor {
    param([string]$Hex)
    if ((Get-Contrast $Hex '#FFFFFF') -ge 4.5) { return '#FFFFFF' }
    return '#141C28'
}
# The same hue at another lightness (0 to 1), a little more saturated.
function Get-Tone {
    param([string]$Hex, [double]$Light, [double]$Boost = 1.15)
    $c = @(1, 3, 5 | ForEach-Object { [Convert]::ToInt32($Hex.Substring($_, 2), 16) / 255.0 })
    $max = [math]::Max($c[0], [math]::Max($c[1], $c[2]))
    $min = [math]::Min($c[0], [math]::Min($c[1], $c[2]))
    $d = $max - $min
    $hue = 0.0; $sat = 0.0
    if ($d -gt 0) {
        $sat = $d / (1 - [math]::Abs($max + $min - 1))
        if     ($max -eq $c[0]) { $hue = (($c[1] - $c[2]) / $d) }
        elseif ($max -eq $c[1]) { $hue = (($c[2] - $c[0]) / $d) + 2 }
        else                    { $hue = (($c[0] - $c[1]) / $d) + 4 }
        if ($hue -lt 0) { $hue += 6 }
    }
    $sat = [math]::Min(1.0, $sat * $Boost)
    $out = '#'
    foreach ($n in @(0, 8, 4)) {
        $k = ($n + $hue * 2) % 12
        $v = $Light - ($sat * [math]::Min($Light, 1 - $Light)) * [math]::Max(-1, [math]::Min($k - 3, [math]::Min(9 - $k, 1)))
        $out += ([int][math]::Round(255 * $v)).ToString('X2')
    }
    return $out
}
# The tones of a report, all taken from the one brand colour. A tone on which
# the text would no longer read is dropped for the colour itself.
function Get-BrandTones {
    param([string]$Seal)
    $on = Get-OnColor $Seal
    if ($on -ne '#FFFFFF') {
        # A light colour stays flat, and what is written on white is written in ink.
        return @{ On = $on; Hi = $Seal; Mid = $Seal; Deep = $Seal; Accent = $on; Link = $on; Dark = $false }
    }
    $c = @(1, 3, 5 | ForEach-Object { [Convert]::ToInt32($Seal.Substring($_, 2), 16) / 255.0 })
    $l = ([math]::Max($c[0], [math]::Max($c[1], $c[2])) + [math]::Min($c[0], [math]::Min($c[1], $c[2]))) / 2
    $t = @{ On = $on; Hi = (Get-Tone $Seal ($l * 1.22)); Mid = (Get-Tone $Seal ($l * 0.76)); Deep = (Get-Tone $Seal ($l * 0.53)); Dark = $true }
    if ((Get-Contrast $t.Hi '#FFFFFF') -lt 7) { $t.Hi = Get-Tone $Seal ($l * 0.9) }
    $t.Accent = Get-Tone $Seal 0.73 1.7
    if ((Get-Contrast $t.Accent $t.Hi) -lt 4.5) { $t.Accent = $on }
    $t.Link = Get-Tone $Seal 0.42 1.25
    if ((Get-Contrast $t.Link '#FFFFFF') -lt 5) { $t.Link = $Seal }
    return $t
}
# --------------------------------------------------------------------------
# Fontes : l'identite typographique doit VOYAGER avec le rapport
# --------------------------------------------------------------------------
# Le modele demande Inter et JetBrains Mono. Aucune n'est installee
# sur un poste Windows courant, et aucune ne peut etre chargee depuis un CDN :
# l'outil travaille hors ligne. Sans embarquement, le navigateur retombait
# silencieusement sur Cambria, Segoe UI et Consolas -- verifie au pdffonts sur
# le tirage du 24/08, ou pas un seul glyphe n'etait celui du modele.
#
# Deux consequences, la seconde pire que la premiere : le document ne
# ressemblait pas a la maquette, et il ne ressemblait PAS AU MEME DOCUMENT d'un
# poste a l'autre, selon les fontes qui s'y trouvaient. Pour une piece signee
# dont deux exemplaires doivent etre comparables, c'est un defaut.
#
# Les fontes sont donc des ressources versionnees (ASSETS\fonts), sous-ensemble
# aux glyphes utiles, encodees en base64 dans le document. Le rapport devient
# identique partout et reste hors ligne. Leur absence est SIGNALEE, jamais
# subie : une degradation silencieuse est ce qui a permis au defaut de durer.
$script:ExpectedFaces = @(
    'inter-400-normal','inter-500-normal','inter-600-normal',
    'jetbrains-mono-400-normal','jetbrains-mono-700-normal'
)
$script:FontFamilyNames = @{
    'inter'          = 'Inter'
    'jetbrains-mono' = 'JetBrains Mono'
}

function Get-FontFaceCss {
    param([string]$FontDir, [string[]]$Only = $script:ExpectedFaces)
    if (-not (Test-Path -LiteralPath $FontDir)) {
        Write-Warn "Font directory not found: $FontDir"
        Write-Warn 'The report will render in system fallback fonts and will NOT look the same on another machine.'
        return ''
    }
    $sb = New-Object System.Text.StringBuilder
    $found = 0
    $bytes = 0
    foreach ($face in $Only) {
        $path = Join-Path $FontDir ($face + '.woff2')
        if (-not (Test-Path -LiteralPath $path)) {
            Write-Warn "Missing font face: $face.woff2 (this weight will fall back to a system font)"
            continue
        }
        # inter-600-normal -> famille 'inter', graisse 600, style normal
        if ($face -notmatch '^(.+)-(\d{3})-(normal|italic)$') {
            Write-Warn "Font file name not understood, skipped: $face.woff2"
            continue
        }
        $famKey = $Matches[1]; $weight = $Matches[2]; $style = $Matches[3]
        $family = $famKey
        if ($script:FontFamilyNames.ContainsKey($famKey)) { $family = $script:FontFamilyNames[$famKey] }
        $raw = [System.IO.File]::ReadAllBytes($path)
        $bytes += $raw.Length
        $b64 = [Convert]::ToBase64String($raw)
        [void]$sb.Append("@font-face{font-family:'$family';font-style:$style;font-weight:$weight;")
        # font-display:block -- l'impression sans interface ne doit jamais partir
        # sur une fonte de substitution en attendant la bonne.
        [void]$sb.Append("font-display:block;src:url(data:font/woff2;base64,$b64) format('woff2')}")
        [void]$sb.AppendLine()
        $found++
    }
    if ($found -eq 0) {
        Write-Warn 'No font embedded: the report falls back to system fonts.'
        return ''
    }
    Write-OK ("Fonts embedded: {0}/{1} faces, {2} KB" -f $found, @($Only).Count, [math]::Round($bytes / 1024))
    if ($found -lt @($Only).Count) {
        Write-Warn 'Some faces are missing: the document will not be typographically identical elsewhere.'
    }
    return $sb.ToString()
}

function Set-ContentPolicy {
    param([string]$Html)
    $cspScripts = @()
    foreach ($mm in [regex]::Matches($Html, '<script>([\s\S]*?)</script>')) {
        $sh = [System.Security.Cryptography.SHA256]::Create()
        $cspScripts += ("'sha256-" + [Convert]::ToBase64String($sh.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($mm.Groups[1].Value))) + "'")
    }
    $scriptSrc = "'none'"
    if ($cspScripts.Count -gt 0) { $scriptSrc = ($cspScripts -join ' ') }
    $csp = "default-src 'none'; style-src 'unsafe-inline'; font-src data:; img-src data:; script-src $scriptSrc; base-uri 'none'; form-action 'none'; connect-src 'none'"
    return $Html.Replace('{{CSP}}', $csp)
}

function Get-BrowserPath {
    param([ValidateSet('Portable', 'Edge', 'Chrome')] [string]$Name)
    if ($Name -eq 'Portable') {
        if ($env:KIVIGI_PDF_BROWSER -and (Test-Path -LiteralPath $env:KIVIGI_PDF_BROWSER)) { return "$env:KIVIGI_PDF_BROWSER" }
        return $null
    }
    $rel = 'Microsoft\Edge\Application\msedge.exe'
    if ($Name -eq 'Chrome') { $rel = 'Google\Chrome\Application\chrome.exe' }
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LocalAppData)) {
        if (-not $base) { continue }
        $c = Join-Path $base $rel
        if (Test-Path -LiteralPath $c) { return $c }
    }
    # Installed somewhere else: Windows keeps the path under App Paths.
    foreach ($hive in @('HKLM:', 'HKCU:')) {
        try {
            $k = Get-ItemProperty -LiteralPath "$hive\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$(Split-Path $rel -Leaf)" -ErrorAction Stop
            $p = "$($k.'(default)')".Trim('"')
            if ($p -and (Test-Path -LiteralPath $p)) { return $p }
        } catch { }
    }
    return $null
}

function Get-WkhtmltopdfPath {
    $bundled = Join-Path $ProjectRoot 'TOOLS\wkhtmltopdf\wkhtmltopdf.exe'
    if (Test-Path $bundled) { return $bundled }
    $cmd = Get-Command 'wkhtmltopdf.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        "${env:ProgramFiles}\wkhtmltopdf\bin\wkhtmltopdf.exe",
        "${env:ProgramFiles(x86)}\wkhtmltopdf\bin\wkhtmltopdf.exe"
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    return $null
}

# ===========================================================================
# PDF : IDENTITE DU DOCUMENT ET NAVIGATION
# ===========================================================================
# Chrome ecrit un PDF correct mais anonyme : Creator "HeadlessChrome", Producer
# "Skia/PDF", ni auteur, ni objet, ni mots-cles, et aucun signet sur 37 pages.
# Une piece d'audit qui se presente comme produite par un moteur de rendu, et
# qu'on ne peut parcourir qu'en faisant defiler, n'est pas une piece livrable.
#
# Chrome n'expose aucun moyen de renseigner ces champs. Ils sont donc ajoutes
# apres coup, par une MISE A JOUR INCREMENTALE : les octets existants ne sont
# jamais reecrits, on ajoute en fin de fichier une nouvelle version des objets
# concernes, une table xref pour eux seuls, et une bande-annonce qui pointe la
# precedente. C'est l'operation prevue par le format pour cela.
#
# Le procede a ete valide octet a octet sur un tirage reel avant d'etre ecrit
# ici : neuf signets pointant chacun sur la feuille dont le folio imprime
# correspond, et qpdf --check sans erreur. En cas de doute, la fonction ne
# touche a rien : un PDF sans metadonnees vaut infiniment mieux qu'un PDF casse.

$script:Latin1 = [System.Text.Encoding]::GetEncoding('ISO-8859-1')

# Chaine PDF en UTF-16BE avec BOM : sans cela "Conformite" perd ses accents
# dans le panneau Proprietes du lecteur.
function ConvertTo-PdfString {
    param([string]$Text)
    if ($null -eq $Text) { $Text = '' }
    $bytes = [System.Text.Encoding]::BigEndianUnicode.GetBytes($Text)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('(')
    [void]$sb.Append([char]0xFE); [void]$sb.Append([char]0xFF)
    foreach ($b in $bytes) {
        if ($b -eq 0x28 -or $b -eq 0x29 -or $b -eq 0x5C) { [void]$sb.Append('\') }
        [void]$sb.Append([char]$b)
    }
    [void]$sb.Append(')')
    return $sb.ToString()
}

# Derniere definition d'un objet : une mise a jour incrementale peut en contenir
# plusieurs, et c'est la derniere qui fait foi.
function Get-PdfObjectBody {
    param([string]$Doc, [int]$Num)
    $ms = [regex]::Matches($Doc, "(?m)^\s*$Num\s+0\s+obj")
    if ($ms.Count -eq 0) { return $null }
    $m = $ms[$ms.Count - 1]
    $e = $Doc.IndexOf('endobj', $m.Index)
    if ($e -lt 0) { return $null }
    return $Doc.Substring($m.Index, $e - $m.Index)
}

# Numeros des objets Page, dans l'ordre du document.
function Get-PdfPageObjects {
    param([string]$Doc, [int]$PagesRoot)
    $order = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack
    $stack.Push(@{ N = $PagesRoot; D = 0 })
    $seen = @{}
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        if ($cur.D -gt 12) { continue }
        if ($seen.ContainsKey($cur.N)) { continue }
        $seen[$cur.N] = $true
        $body = Get-PdfObjectBody -Doc $Doc -Num $cur.N
        if (-not $body) { continue }
        if ($body -match '/Type\s*/Page[^s]') { [void]$order.Add($cur.N); continue }
        $km = [regex]::Match($body, '/Kids\s*\[(.*?)\]', 'Singleline')
        if (-not $km.Success) { continue }
        $kids = @([regex]::Matches($km.Groups[1].Value, '(\d+)\s+0\s+R') | ForEach-Object { [int]$_.Groups[1].Value })
        [array]::Reverse($kids)
        foreach ($k in $kids) { $stack.Push(@{ N = $k; D = $cur.D + 1 }) }
    }
    return ,@($order.ToArray())
}

function Add-PdfMetadataAndOutline {
    param([string]$PdfPath, $Info, $Bookmarks)
    if (-not (Test-Path -LiteralPath $PdfPath)) { return $false }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($PdfPath)
        $doc   = $script:Latin1.GetString($bytes)

        $sx = [regex]::Match($doc, 'startxref\s+(\d+)\s*%%EOF\s*$')
        if (-not $sx.Success) { Write-Warn 'PDF: no final startxref; metadata left untouched.'; return $false }
        $prev = [int]$sx.Groups[1].Value
        if ($doc.Substring($prev, 4) -ne 'xref') {
            Write-Warn 'PDF: cross-reference stream (not a classic table); metadata left untouched.'
            return $false
        }
        $ti = $doc.LastIndexOf('trailer')
        if ($ti -lt 0) { Write-Warn 'PDF: no trailer; metadata left untouched.'; return $false }
        $tail = $doc.Substring($ti)
        $mInfo = [regex]::Match($tail, '/Info\s+(\d+)\s+0\s+R')
        $mRoot = [regex]::Match($tail, '/Root\s+(\d+)\s+0\s+R')
        $mSize = [regex]::Match($tail, '/Size\s+(\d+)')
        if (-not ($mInfo.Success -and $mRoot.Success -and $mSize.Success)) {
            Write-Warn 'PDF: trailer incomplete; metadata left untouched.'; return $false
        }
        $infoNo = [int]$mInfo.Groups[1].Value
        $rootNo = [int]$mRoot.Groups[1].Value
        $size   = [int]$mSize.Groups[1].Value

        $cat = Get-PdfObjectBody -Doc $doc -Num $rootNo
        if (-not $cat) { Write-Warn 'PDF: catalog not found; metadata left untouched.'; return $false }
        $mPages = [regex]::Match($cat, '/Pages\s+(\d+)\s+0\s+R')
        if (-not $mPages.Success) { Write-Warn 'PDF: page tree not found; metadata left untouched.'; return $false }
        $pages = Get-PdfPageObjects -Doc $doc -PagesRoot ([int]$mPages.Groups[1].Value)

        $marks = @($Bookmarks | Where-Object { [int]$_.Page -ge 1 -and [int]$_.Page -le @($pages).Count })
        if (@($marks).Count -ne @($Bookmarks).Count) {
            Write-Warn ('PDF: {0} of {1} bookmarks fall outside the {2} pages found; outline skipped.' -f `
                        (@($Bookmarks).Count - @($marks).Count), @($Bookmarks).Count, @($pages).Count)
            $marks = @()
        }

        $sb = New-Object System.Text.StringBuilder
        $newNums = New-Object System.Collections.ArrayList
        $newBody = @{}

        $infoStr = New-Object System.Text.StringBuilder
        [void]$infoStr.Append('<<')
        foreach ($k in @('Title','Author','Subject','Keywords','Creator','Producer')) {
            if ($Info.ContainsKey($k) -and $Info[$k]) {
                [void]$infoStr.Append('/').Append($k).Append(' ').Append((ConvertTo-PdfString $Info[$k]))
            }
        }
        [void]$infoStr.Append('>>')
        $newBody[$infoNo] = $infoStr.ToString()
        [void]$newNums.Add($infoNo)

        if (@($marks).Count -gt 0) {
            $firstItem = $size
            $outlineNo = $firstItem + @($marks).Count
            for ($i = 0; $i -lt @($marks).Count; $i++) {
                $n = $firstItem + $i
                $s = New-Object System.Text.StringBuilder
                [void]$s.Append('<</Title ').Append((ConvertTo-PdfString $marks[$i].Title))
                [void]$s.Append('/Parent ').Append($outlineNo).Append(' 0 R')
                if ($i -gt 0) { [void]$s.Append('/Prev ').Append($firstItem + $i - 1).Append(' 0 R') }
                if ($i -lt (@($marks).Count - 1)) { [void]$s.Append('/Next ').Append($firstItem + $i + 1).Append(' 0 R') }
                [void]$s.Append('/Dest [').Append($pages[[int]$marks[$i].Page - 1]).Append(' 0 R /XYZ null null null]>>')
                $newBody[$n] = $s.ToString()
                [void]$newNums.Add($n)
            }
            $newBody[$outlineNo] = ('<</Type /Outlines/First {0} 0 R/Last {1} 0 R/Count {2}>>' -f `
                                    $firstItem, ($firstItem + @($marks).Count - 1), @($marks).Count)
            [void]$newNums.Add($outlineNo)

            $inner = [regex]::Match($cat, 'obj\s*(<<.*>>)\s*$', 'Singleline')
            if ($inner.Success) {
                $c = $inner.Groups[1].Value
                $c = $c.Substring(0, $c.Length - 2) + ('/Outlines {0} 0 R/PageMode /UseOutlines>>' -f $outlineNo)
                $newBody[$rootNo] = $c
                [void]$newNums.Add($rootNo)
            } else {
                Write-Warn 'PDF: catalog body not parsed; bookmarks omitted.'
                foreach ($n in @($newNums)) { if ($n -ge $size) { $newBody.Remove($n) } }
                $newNums = New-Object System.Collections.ArrayList
                [void]$newNums.Add($infoNo)
            }
        }

        $out = New-Object System.Text.StringBuilder
        [void]$out.Append($doc)
        if (-not $doc.EndsWith("`n")) { [void]$out.Append("`n") }
        $sorted = @($newNums | Sort-Object)
        $offsets = @{}
        foreach ($n in $sorted) {
            $offsets[$n] = $out.Length
            [void]$out.Append($n).Append(" 0 obj`n").Append($newBody[$n]).Append("`nendobj`n")
        }
        $xrefAt = $out.Length
        [void]$out.Append("xref`n")
        foreach ($n in $sorted) {
            [void]$out.Append($n).Append(" 1`n")
            [void]$out.Append(('{0:D10} 00000 n ' -f $offsets[$n])).Append("`n")
        }
        $maxNo = ($sorted | Measure-Object -Maximum).Maximum
        $newSize = [math]::Max($size, $maxNo + 1)
        [void]$out.Append("trailer`n<</Size ").Append($newSize)
        [void]$out.Append("`n/Root ").Append($rootNo).Append(' 0 R')
        [void]$out.Append("`n/Info ").Append($infoNo).Append(' 0 R')
        [void]$out.Append("`n/Prev ").Append($prev).Append(">>`nstartxref`n").Append($xrefAt).Append("`n%%EOF`n")

        $tmp = $PdfPath + '.tmp'
        [System.IO.File]::WriteAllBytes($tmp, $script:Latin1.GetBytes($out.ToString()))

        # Relire ce qui a ete ecrit plutot que faire confiance a ce qui a ete
        # calcule : un PDF illisible produit en silence serait pire que l'absence
        # de metadonnees.
        $check = $script:Latin1.GetString([System.IO.File]::ReadAllBytes($tmp))
        $cx = [regex]::Match($check, 'startxref\s+(\d+)\s*%%EOF\s*$')
        if (-not $cx.Success -or $check.Substring([int]$cx.Groups[1].Value, 4) -ne 'xref') {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Write-Warn 'PDF: verification of the rewritten file failed; the original is kept as is.'
            return $false
        }
        Move-Item -LiteralPath $tmp -Destination $PdfPath -Force
        if (@($marks).Count -gt 0) {
            Write-OK ("PDF identity set and {0} bookmarks added" -f @($marks).Count)
        } else {
            Write-OK 'PDF identity set (no bookmarks)'
        }
        return $true
    } catch {
        Write-Warn "PDF metadata step skipped: $($_.Exception.Message)"
        return $false
    }
}

# ===========================================================================
# PDF CONVERSION
# ===========================================================================
# Re-running a diagnostic with the previous PDF still open in a viewer is the
# normal case in the field, not an edge case. Deleting the target then throws
# and the run dies after every expensive step has already succeeded. Losing a
# completed diagnostic to a file lock is not an acceptable outcome, so if the
# target cannot be cleared the report is written alongside it and the technician
# is told which file to open.
function Clear-PdfTarget {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $Path }
    try {
        Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        return $Path
    } catch {
        $dir  = Split-Path -Parent $Path
        $base = [System.IO.Path]::GetFileNameWithoutExtension($Path)
        $alt  = Join-Path $dir ("{0}-{1}.pdf" -f $base, (Get-Date -Format 'HHmmss'))
        Write-Warn "The existing PDF is open in another program and cannot be replaced."
        Write-Warn "Writing to $(Split-Path -Leaf $alt) instead. Close the open copy to reuse the original name."
        return $alt
    }
}

# A PDF ends with %%EOF. A file that merely exists may still be being written,
# or be what a killed browser left behind.
function Test-PdfComplete {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -lt 100) { return $false }
            $n = [int][Math]::Min(1024, $fs.Length)
            $buf = New-Object byte[] $n
            [void]$fs.Seek(-$n, 'End')
            $read = $fs.Read($buf, 0, $n)
            return ([System.Text.Encoding]::ASCII.GetString($buf, 0, $read) -match '%%EOF\s*$')
        } finally { $fs.Dispose() }
    } catch { return $false }
}

function ConvertTo-PdfWithBrowser {
    param([string]$Browser, [string]$HtmlPath, [string]$PdfPath, [int]$TimeoutSec = 120)
    if (-not $Browser) { return $false }
    $full = $HtmlPath
    if ($full.StartsWith('/')) { $full = 'file://' + $full }   # PowerShell 7 off Windows
    $uri = ([System.Uri]$full).AbsoluteUri
    # With no address the browser prints its start page, and that is a valid PDF.
    if (-not $uri) { Write-Warn "No file address for $HtmlPath"; return $false }
    Write-Step "Browser: $Browser"

    $tempRoot   = [System.IO.Path]::GetTempPath()
    $stamp      = [guid]::NewGuid().ToString('N').Substring(0,8)
    $profileDir = Join-Path $tempRoot "fo-edge-profile-$stamp"
    $errLog     = Join-Path $tempRoot "fo-edge-$stamp.log"

    # Start-Process joins these with spaces and does not quote them. A Windows
    # account named "Jean Dupont", or a folder with a space, split the path in
    # two and the browser wrote no PDF.
    $browserArgs = @(
        '--headless=new'
        '--disable-gpu'
        '--no-first-run'
        '--no-default-browser-check'
        '--disable-extensions'
        # Started elevated, Edge relaunches itself without the elevation and
        # the process waited on here ends at once.
        '--do-not-de-elevate'
        '--no-pdf-header-footer'
        # A private profile directory is not optional. When headless Edge shares
        # the default profile with a running Edge it attaches to that instance,
        # returns exit code 0 and writes nothing -- a success code and no file,
        # which is precisely the silent failure this function used to report.
        "--user-data-dir=`"$profileDir`""
        # The conclusion page describes a fingerprint that the template draws
        # from the report hash in script. Printing before script has run yields
        # a document whose own text refers to something not on the page.
        '--virtual-time-budget=15000'
        "--print-to-pdf=`"$PdfPath`""
        "`"$uri`""
    )

    $exitCode = 'unknown'
    try {
        $proc = Start-Process -FilePath $Browser -ArgumentList $browserArgs -NoNewWindow -PassThru `
                              -RedirectStandardError $errLog -ErrorAction Stop
        # Without a cached handle, PowerShell 5.1 loses the exit code.
        $null = $proc.Handle
        if ($proc.WaitForExit($TimeoutSec * 1000)) { $exitCode = $proc.ExitCode }
        else {
            Write-Warn "The browser did not finish within $TimeoutSec seconds and was stopped."
            try { $proc.Kill(); [void]$proc.WaitForExit(5000) } catch { }
        }
    } catch {
        Write-Warn "The browser could not be started: $($_.Exception.Message)"
        Remove-Item -LiteralPath $profileDir -Recurse -Force -ErrorAction SilentlyContinue
        return $false
    }

    # Edge can return before the write has landed, so completion is read from
    # the file. Thirty seconds at most after the process ends.
    $limit = (Get-Date).AddSeconds(30)
    if ($exitCode -eq 'unknown') { $limit = (Get-Date).AddSeconds(2) }
    while (-not ($ok = Test-PdfComplete -Path $PdfPath) -and ((Get-Date) -lt $limit)) { Start-Sleep -Milliseconds 250 }

    if (-not $ok) {
        Write-Warn "The browser exited with code $exitCode and wrote no complete PDF."
        Remove-Item -LiteralPath $PdfPath -Force -ErrorAction SilentlyContinue
        # Report what the browser said. An earlier version piped stderr to
        # Out-Null, so every failure looked identical and none could be diagnosed.
        if (Test-Path -LiteralPath $errLog) {
            $text = Get-Content -LiteralPath $errLog -Raw -ErrorAction SilentlyContinue
            if ($text) {
                $lines = @($text -split "`r?`n" | Where-Object { $_ -match '\S' })
                if ($lines.Count -gt 0) {
                    $tail = ($lines | Select-Object -Last 4) -join ' | '
                    Write-Warn "The browser reported: $tail"
                }
            }
        }
    }

    Remove-Item -LiteralPath $profileDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $errLog -Force -ErrorAction SilentlyContinue
    return $ok
}

function ConvertTo-ReportPdf {
    # The first engine that writes a complete PDF. The path can change: a PDF that is
    # open in a reader is left alone, and the new one takes a suffix.
    param([string]$HtmlPath, [string]$PdfPath, [string]$Engine)
    foreach ($b in @('Portable', 'Edge', 'Chrome')) {
        if ($Engine -ne 'Auto' -and $Engine -ne $b) { continue }
        $browser = Get-BrowserPath -Name $b
        if (-not $browser) { continue }
        $PdfPath = Clear-PdfTarget -Path $PdfPath
        if (ConvertTo-PdfWithBrowser -Browser $browser -HtmlPath $HtmlPath -PdfPath $PdfPath) {
            return [PSCustomObject]@{ Ok = $true; Engine = "$b headless"; Path = $PdfPath }
        }
    }
    if ($Engine -eq 'Wkhtmltopdf' -or $Engine -eq 'Auto') {
        Write-Warn 'No browser produced the PDF, trying wkhtmltopdf...'
        $PdfPath = Clear-PdfTarget -Path $PdfPath
        if (ConvertTo-PdfWithWkhtmltopdf -HtmlPath $HtmlPath -PdfPath $PdfPath) {
            return [PSCustomObject]@{ Ok = $true; Engine = 'wkhtmltopdf'; Path = $PdfPath }
        }
    }
    return [PSCustomObject]@{ Ok = $false; Engine = ''; Path = $PdfPath }
}

function ConvertTo-PdfWithWkhtmltopdf {
    param([string]$HtmlPath, [string]$PdfPath)
    $wk = Get-WkhtmltopdfPath
    if (-not $wk) { return $false }
    Write-Step "wkhtmltopdf: $wk"
    & $wk --enable-local-file-access `
          --page-size A4 `
          --margin-top 14mm --margin-bottom 14mm --margin-left 14mm --margin-right 14mm `
          --print-media-type --encoding UTF-8 `
          $HtmlPath $PdfPath 2>&1 | Out-Null
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0 -and $exitCode -ne 1) {
        Write-Warn "wkhtmltopdf exited with code $exitCode"
        if (-not (Test-Path $PdfPath)) { return $false }
    }
    return (Test-Path $PdfPath)
}
