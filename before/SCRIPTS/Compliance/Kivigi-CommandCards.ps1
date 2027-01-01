# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    The command cards: one per finding in the report, one per command in the guide.
.DESCRIPTION
    Dot-sourced by Invoke-ANSSIDiagnostic-POC.ps1, whose helpers it uses (TX,
    New-Block, Get-TextMm, New-CommandHtml). The pictures come from
    CONFIG/command-cards.json, the words from CONFIG/lang.
.NOTES
    File: Kivigi-CommandCards.ps1
    Path: E:\SCRIPTS\Compliance\Kivigi-CommandCards.ps1
#>

# The inner width of a card, and the part of it the steps have.
$script:CardMm = 164.0
$script:StepMm = 153.6
$script:CardCpl = 85

function Get-IconHtml {
    # A drawing inherits the colour of the text around it.
    param([string]$Name, [int]$Size = 16, [string]$Stroke = '1.8')
    $inner = "$($script:CardData.icons.$Name)"
    if (-not $inner) { return '' }
    return "<svg class=`"ic`" width=`"$Size`" height=`"$Size`" viewBox=`"0 0 24 24`" fill=`"none`" stroke=`"currentColor`" stroke-width=`"$Stroke`" stroke-linecap=`"round`" stroke-linejoin=`"round`" aria-hidden=`"true`">$inner</svg>"
}

function Get-CardScene {
    # The picture of a measure: null when it carries no command.
    param($F)
    if (-not $F.Measure -or @($F.Measure.PSObject.Properties.Name) -notcontains 'card') { return $null }
    foreach ($k in @($F.MeasureKey, $F.FindingClass)) {
        if (-not $k) { continue }
        $s = $script:CardData.cards."$($F.Rule.Id).$k"
        if ($s) { return $s }
    }
    return $null
}

function Get-RuleIcon {
    param($F)
    $s = Get-CardScene $F
    if ($s) { return "$($s.icon)" }
    $n = "$($script:CardData.rules."$($F.Rule.Id)")"
    if ($n) { return $n }
    return 'search'
}

function Get-ShortTitle {
    # What the measure does, in a few words; the ANSSI title when it has none.
    param($F)
    if (Get-CardScene $F) { return (Format-Typography "$($F.Measure.card.t)") }
    return "$($F.Name)"
}

function New-SceneHtml {
    param($Pair, [bool]$Cut)
    $cls = 'ln'; $x = ''
    if ($Cut) { $cls = 'ln cut'; $x = Get-IconHtml 'x' 11 '3' }
    return "<div class=`"sg`"><i class=`"nd`">$(Get-IconHtml "$($Pair[0])" 26 '1.6')</i><i class=`"$cls`">$x</i><i class=`"nd`">$(Get-IconHtml "$($Pair[1])" 26 '1.6')</i></div>"
}

function New-StepHtml {
    param([string]$Mark, [string]$Kind, [string]$Title, [string]$Body)
    return "<div class=`"st $Kind`"><i class=`"sn`">$Mark</i><div><h5>$(ConvertTo-HtmlSafe $Title)</h5>$Body</div></div>"
}

function Get-StepMm {
    # A step without its body: its title, and the space under it.
    param([string]$Title)
    return (5.3 + (Get-TextMm -Text $Title -Pt 9.6 -Lh 1.3 -Cpl (Get-Cpl $script:StepMm 9.6 $true)))
}

function Get-CardTermMm {
    param([string]$Cmd)
    return (8.4 + 5.8 + ((Get-CommandLines -Cmd $Cmd -Cpl $script:CardCpl) * 8.1 * 1.65 * $script:PtMm))
}

function Get-CardNoteMm {
    param([string]$Text)
    return (5.6 + (Get-TextMm -Text $Text -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 125 9)))
}

# One card. In the report the two panels carry what was found and what to do; in
# the guide, which a technician works from, they carry a few words. A card that
# does not fit crosses a page between two steps, never inside one.
function New-CardBlock {
    param($F, [int]$Index, [bool]$InGuide = $false, [string]$Anchor = '')
    $r = $F.Rule
    $m = $F.Measure
    $st = Get-RuleState $r
    $num = '{0:D2}' -f $Index
    if (-not $Anchor) { $Anchor = "f$num" }
    $scene = Get-CardScene $F
    $card = $null
    if ($scene) { $card = $m.card }
    $say = { param($k) if ($card) { Format-Typography "$($card.$k)" } else { '' } }
    $dot = ' ' + [char]0x00B7 + ' '

    # Header.
    $kick = "$($r.Id)" + $dot + (TX 'guide.finding' @{ n = $num })
    $title = Get-ShortTitle $F
    $sub = ''
    if ($card) { $sub = "$($F.Name)" }
    $right = "<label class=`"dn`"><input type=`"checkbox`" data-k=`"$Anchor`"> <span>$(ConvertTo-HtmlSafe (TX 'guide.done'))</span></label>"
    if (-not $InGuide) {
        $kick += $dot + (TX 'modulePage.label') + ' ' + $F.ModuleNumber
        $src = Get-SourceText $r
        if ($src) { if ($sub) { $sub += "`n" + $src } else { $sub = $src } }
        $right = Get-StatePill $st 'Long'
    }
    $wide = 112.0
    $head = 8.8 + [math]::Max(17.0, 5.4 + (Get-TextMm -Text $title -Pt 14 -Lh 1.2 -Cpl (Get-Cpl $wide 14 $true)) + (Get-TextMm -Text $sub -Pt 8.4 -Lh 1.4 -Cpl (Get-Cpl $wide 8.4)))
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<div class=`"gh`"><div class=`"gi`">$(Get-IconHtml (Get-RuleIcon $F) 30 '1.6')</div><div class=`"gt`"><p class=`"gr`">$(ConvertTo-HtmlSafe $kick)</p><h4>$((ConvertTo-HtmlSafe $title) -replace '([^\s-]+(?:-[^\s-]+)+)', '<span class=`"nw`">$1</span>')</h4>")
    if ($sub) { [void]$sb.Append("<p class=`"go`">$((ConvertTo-HtmlSafe $sub) -replace "`n", '<br>')</p>") }
    [void]$sb.Append("</div>$right</div>")
    $h = 0.3 + $head

    # Who, how long, restart, and whether it can be undone.
    if ($m) {
        $chips = "<span>$(Get-IconHtml 'user-cog' 12 '2')$(ConvertTo-HtmlSafe $m.who)</span><span>$(Get-IconHtml 'clock-3' 12 '2')$(ConvertTo-HtmlSafe (Get-EffortText $F))</span>"
        if ($scene) {
            $hot = ''; $rk = 'guide.noRestart'
            if ($scene.restart) { $hot = ' class="hot"'; $rk = 'guide.restart' }
            $chips += "<span$hot>$(Get-IconHtml 'power' 12 '2')$(ConvertTo-HtmlSafe (TX $rk))</span><span>$(Get-IconHtml 'undo-2' 12 '2')$(ConvertTo-HtmlSafe (& $say 'rev'))</span>"
        }
        [void]$sb.Append("<div class=`"ch`">$chips</div>")
        $h += 8.3
    }

    # Before and after.
    $la = TX 'actionPlan.findingLabel'; $lb = TX 'actionPlan.measureLabel'
    $ta = "$($F.Body)"; $tb = "$($F.Act)"
    if ($InGuide) { $la = TX 'guide.today'; $lb = TX 'guide.after'; $ta = & $say 'bt'; $tb = & $say 'gt' }
    $cpl = Get-Cpl 69 8.8
    $side = 0.0
    foreach ($p in @(@((& $say 'b'), $ta), @((& $say 'g'), $tb))) {
        $x = (Get-TextMm -Text $p[0] -Pt 9.4 -Lh 1.35 -Cpl (Get-Cpl 69 9.4 $true)) + (Get-TextMm -Text $p[1] -Pt 8.8 -Lh 1.45 -Cpl $cpl)
        if ($x -gt $side) { $side = $x }
    }
    $pic = @('', ''); $ttl = @('', '')
    if ($scene) {
        $pic = @((New-SceneHtml $scene.before $false), (New-SceneHtml $scene.after ([bool]$scene.cut)))
        $ttl = @("<b>$(ConvertTo-HtmlSafe (& $say 'b'))</b>", "<b>$(ConvertTo-HtmlSafe (& $say 'g'))</b>")
        $h += 4.0 + 10.7 + 17.4
    } else { $h += 4.0 + 10.1 }
    $tone = 'sn2'
    if (-not $scene) { $tone = 'sn2 np' }
    [void]$sb.Append("<div class=`"$tone`"><div class=`"sc $st`"><span class=`"sl`">$(ConvertTo-HtmlSafe $la)</span>$($pic[0])$($ttl[0])<p>$(ConvertTo-HtmlSafe $ta)</p></div><div class=`"ar`">$(Get-IconHtml 'arrow-right' 18 '2')</div><div class=`"sc ok`"><span class=`"sl`">$(ConvertTo-HtmlSafe $lb)</span>$($pic[1])$($ttl[1])<p>$(ConvertTo-HtmlSafe $tb)</p></div></div>")
    $h += $side

    # The steps.
    $first = @(); $rest = @(); $last = @()
    $firstMm = 0.0; $restMm = 0.0; $lastMm = 0.0
    if ($m) {
        $see = Get-MeasureText $m 'see'; $cmd = Get-MeasureText $m 'cmd'; $chk = Get-MeasureText $m 'chk'
        $pre = Get-MeasureText $m 'pre'; $undo = Get-MeasureText $m 'undo'
        $shell = TX 'terminal.shellAdmin'
        if ($script:IsSample) { $shell = TX 'terminal.shellSample' }
        $warn = ''
        if ($pre) { $warn = "<div class=`"wr`"><b>$(ConvertTo-HtmlSafe (TX 'actionPlan.cautionLabel'))</b><p>$((ConvertTo-HtmlSafe $pre) -replace '(?<=\s)(-\w+)', '<span class="nw">$1</span>')</p></div>" }
        $n = 1
        if ($see) {
            $t = & $say 's1'
            if (-not $t) { $t = TX 'guide.seeTitle' }
            $body = New-CommandHtml -Cmd $see -Label (TX 'actionPlan.inspectLabel') -Note (TX 'terminal.readOnly') -Shell $shell
            $firstMm += (Get-StepMm $t) + (Get-CardTermMm $see)
            if ($warn -and -not $cmd -and -not $chk) { $body = $warn + $body; $firstMm += Get-CardNoteMm $pre; $warn = '' }
            $first += New-StepHtml "$n" '' $t $body
            $n++
        }
        if ($cmd) {
            $t = & $say 's2'
            if (-not $t) { $t = TX 'actionPlan.commandLabel' }
            $restMm += (Get-StepMm $t) + (Get-CardTermMm $cmd)
            if ($warn) { $restMm += Get-CardNoteMm $pre }
            $rest += New-StepHtml "$n" 'w' $t ($warn + (New-CommandHtml -Cmd $cmd -Label (TX 'actionPlan.commandLabel') -Note (TX 'terminal.changes') -Shell $shell -Kind 'cmd'))
            $n++
            $warn = ''
        }
        if ($chk) {
            $t = TX 'guide.control'
            if ($scene -and $scene.restart) { $t = TX 'guide.restartControl' }
            $body = "<p class=`"t`">$(ConvertTo-HtmlSafe $chk)</p>"
            $mm = (Get-StepMm $t) + (Get-TextMm -Text $chk -Pt 9 -Lh 1.5 -Cpl (Get-Cpl $script:StepMm 9))
            if ($warn) { $body = $warn + $body; $mm += Get-CardNoteMm $pre }
            $rest += New-StepHtml "$n" 'k' $t $body
            $restMm += $mm
        }
        $note = & $say 'un'
        if ($undo -or $note) {
            $t = TX 'guide.undoTitle'
            $body = ''
            $lastMm += Get-StepMm $t
            if ($undo) {
                $body += New-CommandHtml -Cmd $undo -Label (TX 'guide.undo') -Note (TX 'terminal.changes') -Shell $shell -Kind 'undo'
                $lastMm += Get-CardTermMm $undo
            }
            if ($note) {
                $body += "<p class=`"t`">$(ConvertTo-HtmlSafe $note)</p>"
                $lastMm += Get-TextMm -Text $note -Pt 9 -Lh 1.5 -Cpl (Get-Cpl $script:StepMm 9)
                if ($undo) { $lastMm += 2.0 }
            }
            $last += New-StepHtml (Get-IconHtml 'undo-2' 12 '2.4') 'u' $t $body
        }
    }
    $steps = @($first) + @($rest) + @($last)
    if ($steps.Count -eq 0) { return (New-Block -Html "<div class=`"gc`" id=`"$Anchor`">$($sb.ToString())<div class=`"ss`"></div></div>" -HeightMm ($h + 13.8)) }
    $whole = $h + 5.8 + $firstMm + $restMm + $lastMm + 5.0
    # One card, one sheet, whenever it fits. The first of the report starts under the
    # banner of its section, and may run on. The space under a card (5 mm) can be lost
    # at the foot of a page.
    if ($whole -gt $script:UsablePageMm -and ($whole - 5.0) -le $script:UsablePageMm) { $whole = $script:UsablePageMm }
    if (-not $cmd -or (($InGuide -or $Index -gt 1) -and $whole -le $script:UsablePageMm)) {
        return (New-Block -Html "<div class=`"gc`" id=`"$Anchor`">$($sb.ToString())<div class=`"ss`">$($steps -join '')</div></div>" -HeightMm $whole)
    }
    # Three parts: what is read, what is applied and checked, how to go back.
    $again = New-Block -Html "<div class=`"gcc`">$(Get-RuleBadge "$($r.Id)" $st)<b>$(ConvertTo-HtmlSafe (TX 'findings.continued' @{ n = $num }))</b></div>" -HeightMm 14.0
    if ($first.Count -eq 0) { $first = $rest; $firstMm = $restMm; $rest = @() }
    $parts = @(New-Block -Html "<div class=`"gc a`" id=`"$Anchor`">$($sb.ToString())<div class=`"ss`">$($first -join '')</div></div>" -HeightMm ($h + 4.0 + $firstMm))
    if ($rest.Count -gt 0) {
        $cls = 'gc b'; $foot = 9.6
        if ($last.Count -gt 0) { $cls = 'gc b a'; $foot = 4.2 }
        $parts += New-Block -Html "<div class=`"$cls`"><div class=`"ss`">$($rest -join '')</div></div>" -HeightMm ($restMm + $foot) -Again $again
    }
    if ($last.Count -gt 0) { $parts += New-Block -Html "<div class=`"gc b`"><div class=`"ss`">$($last -join '')</div></div>" -HeightMm ($lastMm + 11.0) -Again $again }
    return $parts
}

# --------------------------------------------------------------------------
# The path to a fix: what comes first, sorted by how long it takes
# --------------------------------------------------------------------------
function Get-PathBlock {
    param($Items, [double]$RoomMm)
    $lanes = @(
        [PSCustomObject]@{ Key = 'now';  Rows = @() }
        [PSCustomObject]@{ Key = 'week'; Rows = @() }
        [PSCustomObject]@{ Key = 'plan'; Rows = @() }
    )
    foreach ($f in @($Items)) {
        $min = -1
        if ($f.Measure) { $min = ConvertTo-EffortMinutes "$($f.Measure.eff)" }
        $i = 2
        if ($min -ge 0 -and $min -le 15) { $i = 0 } elseif ($min -gt 15 -and $min -lt 60) { $i = 1 }
        $lanes[$i].Rows += $f
    }
    $cpl = Get-Cpl 36.0 8.6
    $html = ''
    $tall = 0.0
    foreach ($l in $lanes) {
        $rows = ''
        $used = 9.4
        $shown = 0
        foreach ($f in $l.Rows) {
            $eff = '-'
            if ($f.Measure) { $eff = Get-EffortText $f }
            $t = Get-ShortTitle $f
            $mm = 3.6 + [math]::Max(4.4, (Get-TextMm -Text "$t  $($eff -replace '\s', '_')" -Pt 8.6 -Lh 1.35 -Cpl $cpl))
            # The last line is kept for what does not fit: nothing is dropped in silence.
            $keep = 9.0
            if (($shown + 1) -eq @($l.Rows).Count) { $keep = 1.0 }
            if (($used + $mm + $keep) -gt $RoomMm) { break }
            $rows += "<p>$(Get-RuleBadge "$($f.Rule.Id)" (Get-RuleState $f.Rule))<span>$((ConvertTo-HtmlSafe $t) -replace '(\w+(?:-\w+)+)', '<span class="nw">$1</span>') <u>$(ConvertTo-HtmlSafe $eff)</u></span></p>"
            $used += $mm
            $shown++
        }
        $left = @($l.Rows).Count - $shown
        if ($left -gt 0) { $rows += "<p class=`"mo`">$(ConvertTo-HtmlSafe (TX 'summary.path.more' @{ count = $left }))</p>"; $used += 8.0 }
        if (@($l.Rows).Count -eq 0) { $rows = "<p class=`"mo`">$(ConvertTo-HtmlSafe (TX 'summary.path.none'))</p>"; $used += 5.6 }
        if ($used -gt $tall) { $tall = $used }
        $html += "<div class=`"$($l.Key)`"><h4>$(ConvertTo-HtmlSafe (TX "summary.path.$($l.Key)"))<em>$(ConvertTo-HtmlSafe (TX "summary.path.$($l.Key)Span"))</em></h4>$rows</div>"
    }
    return (New-Block -Html "<div class=`"day`">$html</div>" -HeightMm ($tall + 0.6))
}

# --------------------------------------------------------------------------
# The guide: a document of its own, made with the pages and tones of the report
# --------------------------------------------------------------------------
function Get-GuideHtml {
    param($Ranked, [string]$Template, [string]$ReportTemplate, [hashtable]$Tokens, [string]$ReportId,
          [string]$Hostname, [string]$Os, [string]$Verify, [string]$Language)
    $cards = @(); $reads = @()
    $n = 0
    foreach ($f in @($Ranked)) {
        $n++
        if (-not $f.Measure) { continue }
        $x = [PSCustomObject]@{ F = $f; No = $n }
        if ((Get-CardScene $f) -and (Get-MeasureText $f.Measure 'cmd')) { $cards += $x }
        elseif (Get-MeasureText $f.Measure 'see') { $reads += $x }
    }
    if ($cards.Count -eq 0) { return $null }
    # One technician works through the cards of one role: they stand together.
    $order = @(); $by = @{}
    foreach ($c in $cards) {
        $w = "$($c.F.Measure.who)"
        if (-not $by.ContainsKey($w)) { $by[$w] = @(); $order += $w }
        $by[$w] += $c
    }
    $mins = 0; $restarts = 0
    foreach ($c in $cards) {
        $mins += [math]::Max(0, (ConvertTo-EffortMinutes "$($c.F.Measure.eff)"))
        if ((Get-CardScene $c.F).restart) { $restarts++ }
    }

    $howTitle = TX 'guide.howTitle' @{ n = $cards.Count }
    if ($cards.Count -eq 1) { $howTitle = TX 'guide.howTitleOne' }

    # How to use it, and the list of the cards.
    Register-TableWrap -Name 'gx' -Class 'gx' -Headers @()
    $script:WrapOpen['gx'] = '<table class="gx"><tbody>'
    $b = @(New-IntroBlock -Section 'how' -Eyebrow (TX 'guide.howEyebrow') -Title $howTitle -Lead (TX 'guide.howLead'))
    $way = ''; $wayMm = 0.0
    foreach ($k in @(@('see', 'eye'), @('cmd', 'zap'), @('chk', 'circle-check'))) {
        $t = TX "guide.$($k[0])Body"
        $way += "<div class=`"$($k[0])`"><h4>$(Get-IconHtml $k[1] 16 '2')$(ConvertTo-HtmlSafe (TX "guide.$($k[0])"))</h4><p>$(ConvertTo-HtmlSafe $t)</p></div>"
        $wayMm = [math]::Max($wayMm, (Get-TextMm -Text $t -Pt 8.8 -Lh 1.45 -Cpl (Get-Cpl 47 8.8)))
    }
    $b += New-Block -Html "<div class=`"way`">$way</div>" -HeightMm (20.5 + $wayMm)
    $seq = @()
    foreach ($w in $order) {
        $sum = 0
        foreach ($c in $by[$w]) { $sum += [math]::Max(0, (ConvertTo-EffortMinutes "$($c.F.Measure.eff)")) }
        $cnt = $by[$w].Count
        $tail = "$cnt $(TX 'guide.cards' @{ count = $cnt })" + ' ' + [char]0x00B7 + ' ' + (Format-EffortTotal -Minutes $sum -Language $Language)
        $b += New-Block -Html "<h3 class=`"ln3`">$(Get-IconHtml 'user-cog' 18 '1.9')$(ConvertTo-HtmlSafe $w)<em>$(ConvertTo-HtmlSafe $tail)</em></h3>" -HeightMm 12.4 -IsHead $true
        foreach ($c in $by[$w]) {
            $seq += $c
            $id = 'c{0:D2}' -f $seq.Count
            $s = Get-CardScene $c.F
            $rs = ''
            if ($s.restart) { $rs = ConvertTo-HtmlSafe (TX 'guide.restart') }
            $b += New-Block -Html "<tr><td><span class=`"bi`">$(Get-IconHtml "$($s.icon)" 17 '1.8')</span></td><td>$(Get-RuleBadge "$($c.F.Rule.Id)" (Get-RuleState $c.F.Rule))</td><td><a href=`"#$id`">$(ConvertTo-HtmlSafe (Get-ShortTitle $c.F))</a></td><td>$rs</td><td>$(ConvertTo-HtmlSafe $c.F.Measure.eff)</td></tr>" -HeightMm 11.3 -Wrap 'gx'
        }
    }
    $howPages = Split-IntoPages -Items $b -Budget $script:UsablePageMm

    # The cards.
    $b = @(); $i = 0
    foreach ($c in $seq) { $i++; $b += New-CardBlock -F $c.F -Index $c.No -InGuide $true -Anchor ('c{0:D2}' -f $i) }
    $cardPages = Split-IntoPages -Items $b -Budget $script:UsablePageMm

    # What is read only, and the report itself.
    $shell = TX 'terminal.shellAdmin'
    if ($script:IsSample) { $shell = TX 'terminal.shellSample' }
    $b = @(New-IntroBlock -Section 'more' -Eyebrow (TX 'guide.moreEyebrow') -Title (TX 'guide.moreTitle') -Lead (TX 'guide.moreLead'))
    foreach ($c in $reads) {
        $see = Get-MeasureText $c.F.Measure 'see'; $chk = Get-MeasureText $c.F.Measure 'chk'
        $b += New-ReadBlock -Badge (Get-RuleBadge "$($c.F.Rule.Id)" (Get-RuleState $c.F.Rule)) -Title "$($c.F.Name)" -Cmd $see -Text $chk -Shell $shell
    }
    $b += New-ReadBlock -Badge (Get-IconHtml 'shield-check' 20 '1.8') -Title (TX 'guide.verifyTitle') -Cmd $Verify -Text (TX 'guide.verifyBody') -Shell (TX 'terminal.shellAdmin').Split(' ')[0]
    $morePages = Split-IntoPages -Items $b -Budget $script:UsablePageMm

    $nHow = @($howPages).Count; $nCard = @($cardPages).Count
    $total = 1 + $nHow + $nCard + @($morePages).Count
    $script:DocLine = TX 'guide.docLine'
    try {
        $body  = Out-Section -RhKey 'how'   -Anchor 'how'   -Pages $howPages  -PageStart 2 -Total $total
        $body += Out-Section -RhKey 'cards' -Anchor 'cards' -Pages $cardPages -PageStart (2 + $nHow) -Total $total -Plain $true
        $body += Out-Section -RhKey 'more'  -Anchor 'more'  -Pages $morePages -PageStart (2 + $nHow + $nCard) -Total $total
    } finally { $script:DocLine = '' }

    # Hours, not days: this is time at a keyboard.
    $time = "$mins min"
    if ($mins -ge 60) { $time = "$([math]::Floor($mins / 60)) h"; if ($mins % 60) { $time += ' {0:D2}' -f [int]($mins % 60) } }
    $fig = ''
    foreach ($p in @(@("$($cards.Count)", (TX 'guide.figCards' @{ count = $cards.Count })), @($time, (TX 'guide.figTime')),
                     @("$restarts", (TX 'guide.figRestart' @{ count = $restarts })))) {
        $fig += "<div><b>$(ConvertTo-HtmlSafe $p[0])</b><span>$(ConvertTo-HtmlSafe $p[1])</span></div>"
    }
    # The page look and the copy buttons are those of the report: one source.
    foreach ($mm in @([regex]::Matches($Template, '\{\{t:report\.anssi\.([\w.]+)\}\}'))) { $Template = $Template.Replace($mm.Value, (ConvertTo-HtmlSafe (TX $mm.Groups[1].Value))) }
    $css = [regex]::Match($ReportTemplate, '(?s)<style>(.*?)</style>').Groups[1].Value
    $js  = [regex]::Match($ReportTemplate, '(?s)<script>(.*?)</script>').Groups[1].Value
    $html = $Template.Replace('{{REPORT_STYLE}}', $css).Replace('{{REPORT_SCRIPT}}', $js)
    foreach ($k in @('title', 'subtitle', 'docLine', 'before', 'beforeBody')) { $html = $html.Replace("{{G_$k}}", (ConvertTo-HtmlSafe (TX "guide.$k"))) }
    foreach ($k in @('eye', 'zap', 'circle-check')) { $html = $html.Replace("{{I_$k}}", (Get-IconHtml $k 25)) }
    $html = $html.Replace('{{G_FIGURES}}', $fig).Replace('{{G_MACHINE}}', ((ConvertTo-HtmlSafe (TX 'guide.machineLine' @{ os = $Os; id = $ReportId })).Replace($ReportId, "<span class=`"nw`">$ReportId</span>"))).Replace('{{G_BODY}}', $body)
    $html = $html.Replace('{{SEC_how}}', '1').Replace('{{SEC_more}}', '2')
    foreach ($pass in 1..2) { foreach ($k in $Tokens.Keys) { $html = $html.Replace($k, $Tokens[$k]) } }
    return [PSCustomObject]@{ Html = $html; Pages = $total; Bookmarks = @(
        [PSCustomObject]@{ Title = (TX 'guide.howEyebrow'); Page = 2 }
        [PSCustomObject]@{ Title = (TX 'rh.cards'); Page = 2 + $nHow }
        [PSCustomObject]@{ Title = (TX 'guide.moreTitle'); Page = 2 + $nHow + $nCard }) }
}

function New-ReadBlock {
    param([string]$Badge, [string]$Title, [string]$Cmd, [string]$Text, [string]$Shell)
    $h = 12.6 + (Get-TextMm -Text $Title -Pt 10 -Lh 1.35 -Cpl (Get-Cpl 160 10 $true)) + 8.4 + 5.8 + ((Get-CommandLines -Cmd $Cmd -Cpl 92) * 8.1 * 1.65 * $script:PtMm)
    $t = ''
    if ($Text) { $t = "<p class=`"t`">$(ConvertTo-HtmlSafe $Text)</p>"; $h += 1.6 + (Get-TextMm -Text $Text -Pt 9 -Lh 1.5 -Cpl (Get-Cpl 174 9)) }
    return (New-Block -Html "<div class=`"mc`"><h4>$Badge$(ConvertTo-HtmlSafe $Title)</h4>$(New-CommandHtml -Cmd $Cmd -Label (TX 'actionPlan.inspectLabel') -Note (TX 'terminal.readOnly') -Shell $Shell)$t</div>" -HeightMm ($h - 4.0))
}
