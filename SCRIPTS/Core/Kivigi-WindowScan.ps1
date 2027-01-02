#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - The screen of the scan: what is being read, then the 42 rules, what
    changed and what comes first.
.DESCRIPTION
    Dot-sourced by Kivigi-Window.ps1, whose variables and helpers it uses. While
    the scan runs it shows its steps and the facts each tool really wrote. The
    rules are judged once the three readings are done: no verdict is shown
    before, and none is made up.
#>

# The five steps of a scan, in order, each with its icon.
$readIcon = [ordered]@{ security = 'shield-check'; health = 'laptop'; network = 'network'; rules = 'scroll-text'; report = 'file-text' }
# Each verdict as a block: top, side to the left, side to the right, height.
$blockLook = @{
    d = @('#FF7C78', '#D93A40', '#B32A30', 46); o = @('#4CCFA4', '#159A76', '#0F7A5D', 26); p = @('#7FB2EA', '#3C79B9', '#2F639B', 12)
    h = @('#3E648F', '#274A72', '#1F3E62', 3); u = @('#1E4672', '#8FB0DA', '#8FB0DA', 0)
}

# ============================================================
# WHERE THE SCAN IS
# ============================================================
function Test-Scanning { return ($App.BusyTool -eq 'SCAN') }

function Get-StepName {
    param([string]$Id)
    switch ($Id) {
        'security' { return (L 'window.first.security' 'Security') }
        'health'   { return (L 'window.first.health' 'Health') }
        'network'  { return (L 'window.first.network' 'Network') }
        'rules'    { return (L 'window.read.step.rules' '42 rules') }
        default    { return (L 'window.step.report' 'Report') }
    }
}

function Get-StepState {
    # One step of a scan, as the scan itself wrote it.
    param($Run, [string]$Id)
    $x = $null; if ($null -ne $Run) { $x = @($Run.Steps | Where-Object { $_.Id -eq $Id })[0] }
    if ($null -eq $x) { return [PSCustomObject]@{ Id = $Id; State = 'waiting'; Seconds = 0 } }
    return $x
}

function Get-RunningStep {
    $x = @($App.Progress.Steps | Where-Object { $_ -and $_.State -eq 'running' })[0]
    if ($null -ne $x) { return $x.Id }
    return ''
}

function Get-FreshVerdict {
    # The verdicts of the scan in progress, from the moment they are given.
    if (-not (Test-Scanning) -or (Get-StepState $App.Progress 'rules').State -ne 'done') { return '' }
    if (-not $App.Fresh) { $App.Fresh = Get-WindowFreshVerdict -Path (Join-Path $reportsDir 'report-data.json') -Since $App.Progress.Started }
    return $App.Fresh
}

function Get-ReadMode {
    # live: the tools read. board: judged, the report is being written.
    # result: the last complete scan. never: there is none.
    if (Test-Scanning) { if (Get-FreshVerdict) { return 'board' }; return 'live' }
    if (@($App.State.Scans).Count -gt 0) { return 'result' }
    return 'never'
}

function Get-ReadSign { return ((@($App.Progress.Steps | Where-Object { $_ } | ForEach-Object { $_.State }) -join ' ') + " $($App.Halt) $(Get-ReadMode)") }

# ============================================================
# WHAT A TOOL READ
# ============================================================
function Get-FactText {
    # A fact in words: what, and how it is. No verdict.
    param($Fact)
    $v = $Fact.Value; $on = $Fact.State -eq 'on'
    $name = switch ($Fact.Id) {
        'secureboot' { L 'window.reading.secureboot' 'Secure Boot' }
        'antivirus'  { L 'window.reading.antivirus' 'Antivirus in real time' }
        'encryption' { L 'window.reading.encryption' 'Disk of Windows' }
        'smart'      { L 'window.reading.smart' 'Disk failure (SMART)' }
        'battery'    { L 'window.reading.battery' 'Battery' }
        'uptime'     { L 'window.reading.uptime' 'Last restart' }
        'internet'   { L 'window.reading.internet' 'Internet' }
        'firewall'   { L 'window.reading.firewall' 'Firewall' }
        'dns'        { L 'window.reading.dns' 'Names (DNS)' }
    }
    if ($Fact.State -eq 'unread') { return @($name, (L 'window.fact.unknown' 'not read')) }
    $text = switch ($Fact.Id) {
        { $_ -in @('secureboot', 'antivirus') } { if ($Fact.State -eq 'other') { L 'window.reading.other' 'another antivirus' } elseif ($on) { L 'window.reading.on' 'on' } else { L 'window.reading.off' 'off' } }
        'encryption' { if ($on) { L 'window.reading.encrypted' 'encrypted' } else { L 'window.reading.open' 'not encrypted' } }
        'smart'      { if ($on) { L 'window.reading.nofault' 'none predicted' } else { L 'window.reading.fault' 'predicted' } }
        'battery'    { if ($on) { L 'window.reading.capacity' '{value}% of its capacity' @{ value = $v } } else { L 'window.reading.nobattery' 'none' } }
        'uptime'     { if ([int]$v -lt 1) { L 'window.reading.today' 'less than a day ago' } else { L 'window.reading.days' '{count} {count|day|days} ago' @{ count = [int]$v } } }
        'internet'   { if ($on) { L 'window.reading.reached' 'reached' } else { L 'window.reading.cut' 'not reached' } }
        'firewall'   { $a = "$v".Split('/'); L 'window.reading.profiles' 'on for {on} of {total} networks' @{ on = $a[0]; total = $a[1] } }
        'dns'        { if ($on) { L 'window.reading.found' 'found' } else { L 'window.reading.lost' 'not all found' } }
    }
    return @($name, $text)
}

function New-ReadCard {
    # One of the three readings. -Level: 0 in full, 1 without its count, 2 with
    # its name and its state only.
    param([string]$Id, [string]$State, [string]$Word, $Reading, [double]$Width, [int]$Level = 0)
    $note = switch ($Id) { 'security' { L 'window.first.security.note' 'The protections of this PC' } 'health' { L 'window.first.health.note' 'Hardware, disks, updates' } default { L 'window.first.network.note' 'Addresses, DNS, connection' } }
    $b = New-Object System.Windows.Controls.Border; $b.Width = $Width; $b.CornerRadius = 14; $b.Padding = '18,14'; $b.BorderThickness = 2
    $live = $State -eq 'running'
    $b.Background = Get-Brush $(if ($State -eq 'waiting') { '#A8FFFFFF' } else { '#FFFFFF' }); $b.BorderBrush = Get-Brush $(if ($live) { '#1A6BBC' } else { '#D3DEEB' })
    $s = New-Object System.Windows.Controls.StackPanel; $b.Child = $s
    $d = New-Object System.Windows.Controls.DockPanel; [void]$s.Children.Add($d)
    $i = New-Icon $readIcon[$Id] '#1A6BBC' 22; $i.Margin = '0,0,12,0'; [void]$d.Children.Add($i)
    if ($State -in @('done', 'failed')) { $k = New-Icon $(if ($State -eq 'done') { 'badge-check' } else { 'triangle-alert' }) $(if ($State -eq 'done') { '#0B6B52' } else { '#8A5200' }) 17; $k.Margin = '7,0,0,0'; [System.Windows.Controls.DockPanel]::SetDock($k, 'Right'); [void]$d.Children.Add($k) }
    if ($Word) { $t = New-Text $Word $(switch ($State) { 'done' { '#0B6B52' } 'failed' { '#8A5200' } 'running' { '#1A4F8A' } default { '#56647A' } }) 13 'Medium' '10,0,0,0'; $t.VerticalAlignment = 'Center'; [System.Windows.Controls.DockPanel]::SetDock($t, 'Right'); [void]$d.Children.Add($t) }
    $t = New-Text (Get-StepName $Id) '#0F1E36' 16 'Semi'; $t.VerticalAlignment = 'Center'; [void]$d.Children.Add($t)
    if ($live) {
        $x = New-Object System.Windows.Controls.ProgressBar; $x.Height = 3; $x.Margin = '0,11,0,2'; $x.Background = Get-Brush '#D9E6F4'; $x.Foreground = Get-Brush '#1A6BBC'; $x.BorderThickness = 0; $x.IsIndeterminate = Test-Motion; [void]$s.Children.Add($x)
    }
    if ($Level -ge 2) { return $b }
    if ($null -eq $Reading) { [void]$s.Children.Add((New-Text $note '#56647A' 13.5 'Body' '0,7,0,0')); return $b }
    $first = $true
    foreach ($f in $Reading.Facts) {
        $a = Get-FactText $f; $d = New-Object System.Windows.Controls.DockPanel; $d.Margin = if ($first) { '0,10,0,0' } else { '0,5,0,0' }; $first = $false
        $v = New-Text $a[1] $(if ($f.State -eq 'unread') { '#56647A' } else { '#0F1E36' }) 13.5 'Semi' '12,0,0,0'; $v.TextAlignment = 'Right'; [System.Windows.Controls.DockPanel]::SetDock($v, 'Right'); [void]$d.Children.Add($v)
        [void]$d.Children.Add((New-Text $a[0] '#3B4A60' 13.5 -OneLine)); [void]$s.Children.Add($d)
    }
    if ($Level -lt 1) {
        $n = $Reading.Total - $Reading.Unread
        $text = L 'window.reading.points' '{count} {count|point|points} read' @{ count = $n }
        if ($Reading.Unread -gt 0) { $text += ', ' + (L 'window.reading.missed' '{count} not read' @{ count = $Reading.Unread }) }
        [void]$s.Children.Add((New-Text $text '#56647A' 13 'Body' '0,10,0,0'))
    }
    return $b
}

# ============================================================
# THE DRAWING WHILE IT READS
# ============================================================
function Add-ReadPc {
    # The PC opened, as on the home page, with what is being read on its screen.
    param($Canvas, [double]$X, [double]$Y, [double]$Scale, [string]$Step, [bool]$Moving)
    $laptop = Test-Laptop
    Add-Shade $Canvas ($X + 50 * $Scale) ($Y + 440 * $Scale) (900 * $Scale) (310 * $Scale)
    foreach ($q in @(@(0, 262), @(410, 262), @(410, 0))) { $a = Get-Spot $q[0] $q[1] 0; $e = Get-Spot $q[0] $q[1] -262; [void](Add-Line $Canvas (Format-Path @('M', ($X + $a[0] * $Scale), ($Y + $a[1] * $Scale), 'L', ($X + $e[0] * $Scale), ($Y + $e[1] * $Scale))) '#8FA3BC' 1 @(3, 5)) }
    foreach ($n in @('board', 'memory', 'cpu', 'ssd')) { [void](Add-Art $Canvas $n $X $Y $Scale) }
    [void](Add-Art $Canvas $(if ($laptop) { 'laptop' } else { 'desktop' }) $X $Y $Scale)
    $g = New-Object System.Windows.Controls.Canvas; $g.Width = 410; $g.Height = 250; $g.ClipToBounds = $true; $g.IsHitTestVisible = $false
    $s = New-Object System.Windows.Controls.StackPanel; $s.Width = 410
    $i = New-Icon $(if ($Step) { $readIcon[$Step] } else { 'search' }) '#8FC4FF' 104; $i.HorizontalAlignment = 'Center'; [void]$s.Children.Add($i)
    [void]$s.Children.Add((New-Text $(if ($Step) { Get-StepName $Step } else { $App.State.Fact.Hostname }) '#FFFFFF' 25 'Semi' '0,14,0,0' -Center))
    Add-At $g $s 0 46
    if ($Moving -and (Test-Motion)) {
        # The light of a scanner. It shows that Kivigi works, not how far it is.
        $r = New-Object System.Windows.Shapes.Rectangle; $r.Width = 410; $r.Height = 84
        $clear = [System.Windows.Media.Color]::FromArgb(0, 117, 186, 255); $light = [System.Windows.Media.Color]::FromArgb(95, 117, 186, 255)
        $r.Fill = New-Object System.Windows.Media.LinearGradientBrush($clear, $light, [double]90); Add-At $g $r 0 0
        $t = New-Object System.Windows.Media.TranslateTransform; $r.RenderTransform = $t
        $m = New-Object System.Windows.Media.Animation.DoubleAnimation([double]-84, [double]250, (New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds(2600)))); $m.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $t.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $m)
    }
    $g.RenderTransform = Get-GlassTransform $X $Y $Scale $laptop; [void]$Canvas.Children.Add($g)
}

function Show-ReadLive {
    # The PC, and beside it the three readings, each filled when its tool ends.
    param([double]$W, [double]$H, [double]$Top, [bool]$Never)
    $c = $ui.ReadArt; $run = $App.Progress; $now = Get-RunningStep; $foot = $H - 118; $narrow = $W -lt 760
    $cardW = if ($narrow) { [math]::Min([double]520, $W - 56) } else { [math]::Min([double]350, $W * 0.4) }
    $logs = @{}; if (-not $Never -and $null -ne $run) { $logs = Get-WindowLog -LogsDir $logsDir -Hostname ([Environment]::MachineName) -Since $run.Started }
    $from = if ($narrow) { $Top } else { 34 }; $cards = @()
    foreach ($level in @(0, 1, 2)) {
        $tall = [double]0
        $cards = @(foreach ($id in @('security', 'health', 'network')) {
            $x = Get-StepState $run $id; $state = if ($Never) { 'waiting' } else { $x.State }
            $word = switch ($state) { 'done' { L 'window.step.done' 'done in {time}' @{ time = (Format-Length $x.Seconds) } } 'failed' { L 'window.step.failed' 'no result' } 'running' { L 'window.step.running' 'in progress' } default { if ($Never) { '' } else { L 'window.read.waiting' 'waiting' } } }
            $got = $null; if ($state -eq 'done' -and $logs[$id]) { $got = Get-WindowReading -Id $id -Path $logs[$id] }
            $e = New-ReadCard -Id $id -State $state -Word $word -Reading $got -Width $cardW -Level $level
            $e.Measure((New-Object System.Windows.Size($cardW, 600))); $tall += $e.DesiredSize.Height + 14; $e
        })
        if ($tall - 14 -le $foot - $from) { break }
    }
    $left = if ($narrow) { 28 } else { $W - $cardW - 32 }; $y = if ($narrow) { $from } else { $from + [math]::Max([double]0, ($foot - $from - $tall + 14) / 2) }
    $spots = @{}
    if (-not $narrow) {
        $roomW = $W - $cardW - 64; $roomH = $foot - $Top; $size = [math]::Min([double]0.95, [math]::Min($roomW / 660, $roomH / 880))
        if ($size -gt 0.2) {
            $ox = 30 + $roomW / 2 - 71 * $size; $oy = $Top + ($roomH - 870 * $size) / 2 + 276 * $size
            Add-ReadPc $c $ox $oy $size $now (-not $Never)
            $m = Get-Spot 300 60 -240; $q = Get-Spot 410 200 -250
            $spots = @{ security = @(($ox + 356 * $size), ($oy + 20 * $size)); health = @(($ox + $m[0] * $size), ($oy + $m[1] * $size)); network = @(($ox + $q[0] * $size), ($oy + $q[1] * $size)) }
        }
    }
    $i = 0
    foreach ($id in @('security', 'health', 'network')) {
        $e = $cards[$i]; $i++
        if ($spots[$id]) {
            $on = $id -eq $now; $p = $spots[$id]; $ty = $y + 27
            $bend = [math]::Max($p[0] + 8, $left - 34)
            $line = Add-Line $c (Format-Path @('M', $p[0], $p[1], 'L', $bend, $ty, 'L', ($left - 6), $ty)) $(if ($on) { '#1A6BBC' } else { '#9DB0C8' }) $(if ($on) { 2.6 } else { 1.4 }) $(if ($on) { @(2.2, 2.6) } else { $null })
            if ($on -and (Test-Motion)) {
                $m = New-Object System.Windows.Media.Animation.DoubleAnimation([double]4.8, [double]0, (New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds(700)))); $m.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
                $line.BeginAnimation([System.Windows.Shapes.Shape]::StrokeDashOffsetProperty, $m)
            }
            $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 10; $dot.Height = 10; $dot.Fill = Get-Brush '#FFFFFF'; $dot.Stroke = Get-Brush $(if ($on) { '#1A6BBC' } else { '#7F96B3' }); $dot.StrokeThickness = 2.5; Add-At $c $dot ($p[0] - 5) ($p[1] - 5)
        }
        Add-At $c $e $left $y; $y += $e.DesiredSize.Height + 14
    }
}

# ============================================================
# THE 42 RULES, AS A BOARD
# ============================================================
function Add-Block {
    # One rule: its height and its colour say the verdict, its words do too.
    param($Canvas, [int]$Number, [string]$Letter, [double]$X, [double]$Y, [double]$Scale, [object[]]$Cell, [bool]$Open, [bool]$Chosen)
    $look = $blockLook[$Letter]; $low = if ($Chosen) { 16 } else { 0 }; $z = $low + $look[3]; $x0, $x1, $y0, $y1 = $Cell
    $face = { param($List, $Color) $a = @('M'); foreach ($q in $List) { $f = Get-Spot $q[0] $q[1] $q[2]; $a += @(($X + $f[0] * $Scale), ($Y + $f[1] * $Scale), 'L') }; $a[-1] = 'Z'
        $p = New-Object System.Windows.Shapes.Path; $p.Data = [System.Windows.Media.Geometry]::Parse((Format-Path $a)); $p.Fill = Get-Brush $Color; $p }
    $g = New-Object System.Windows.Controls.Canvas
    $lid = & $face @(@($x0, $y0, $z), @($x1, $y0, $z), @($x1, $y1, $z), @($x0, $y1, $z)) $look[0]
    if ($z -gt 0) {
        [void]$g.Children.Add((& $face @(@($x0, $y1, $z), @($x1, $y1, $z), @($x1, $y1, 0), @($x0, $y1, 0)) $look[1]))
        [void]$g.Children.Add((& $face @(@($x1, $y0, $z), @($x1, $y1, $z), @($x1, $y1, 0), @($x1, $y0, 0)) $look[2]))
    }
    if ($Letter -ceq 'u') { $lid.Stroke = Get-Brush $look[1]; $lid.StrokeThickness = 1.3; $lid.StrokeDashArray = New-Object System.Windows.Media.DoubleCollection(, [double[]]@(2.5, 2)) }
    if ($Chosen) { $lid.Stroke = Get-Brush '#FFFFFF'; $lid.StrokeThickness = 2.4; $lid.StrokeDashArray = $null }
    [void]$g.Children.Add($lid)
    if (-not $Open) { $g.IsHitTestVisible = $false; [void]$Canvas.Children.Add($g); return $g }
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Spot'); $b.Tag = "pick:$Number"; $b.Content = $g; $b.ToolTip = Get-RuleTip -Number $Number -Letter $Letter
    [System.Windows.Automation.AutomationProperties]::SetName($b, $b.ToolTip)
    $b.Add_MouseEnter({ $this.Content.Opacity = 0.78 }); $b.Add_MouseLeave({ $this.Content.Opacity = 1 })
    [void]$Canvas.Children.Add($b)
    return $b
}

function Show-Board {
    # A row for each chapter of the guide, a block for each rule.
    param([string]$Verdicts, [double]$W, [double]$H, [double]$Top, [bool]$Open, [bool]$Rise)
    $c = $ui.ReadArt; $foot = $H - 112; $cellW = 44; $rowW = 64; $chapters = @(Get-WindowChapter); $longX = 8 * $cellW; $longY = $chapters.Count * $rowW
    # The names stand on the right of the rows, when there is room to read them.
    $names = @(); $named = $W -ge 760; $i = 0; $need = [double]0
    foreach ($m in $chapters) {
        $t = New-Text (Get-LocaleString -Key "report.anssi.modules.$($m.Id).title" -Default $m.Id) '#0F1E36' 13 'Medium' -OneLine
        $t.Measure((New-Object System.Windows.Size(400, 40))); $names += $t
        $need = [math]::Max($need, ($t.DesiredSize.Width - $flat.C * $rowW * $i * 0.62)); $i++
    }
    $wide = ($longX + $longY + 30) * $flat.C; $high = ($longX + $longY) * $flat.S + 66
    $size = [math]::Min([double]1.3, [math]::Min(($W - 60 - $(if ($named) { $need + 54 } else { 0 })) / $wide, ($foot - $Top + 30) / $high))
    if ($size -le 0.1) { return }
    $ox = 30 + ($longY + 22) * $flat.C * $size; if ($named) { $ox += ($W - 60 - $need - 54 - $wide * $size) / 2 } else { $ox += ($W - 60 - $wide * $size) / 2 }
    $oy = $Top - 30 + 52 * $size + [math]::Max([double]0, ($foot - $Top + 30 - $high * $size) / 2)
    $slab = { param([double[]]$Box, [string]$Color) $a = @('M'); foreach ($q in @(@($Box[0], $Box[2]), @($Box[1], $Box[2]), @($Box[1], $Box[3]), @($Box[0], $Box[3]))) { $f = Get-Spot $q[0] $q[1] $Box[4]; $a += @(($ox + $f[0] * $size), ($oy + $f[1] * $size), 'L') }; $a[-1] = 'Z'; $p = Add-Line $c (Format-Path $a) $Color 6; $p.Fill = Get-Brush $Color }
    $mid = Get-Spot ($longX / 2) ($longY / 2) -60
    Add-Shade $c ($ox + $mid[0] * $size) ($oy + $mid[1] * $size) ($wide * 0.98 * $size) ($high * 0.9 * $size) '#0F2746' 0.3
    & $slab @(-12, ($longX + 12), -10, ($longY + 10), -18) '#0B2140'; & $slab @(-12, ($longX + 12), -10, ($longY + 10), 0) '#12305A'
    $at = 0; $row = 0; $pills = New-Object System.Windows.Controls.Canvas; $pick = $(if ($Open) { [int]$App.Pick } else { 0 })
    foreach ($m in $chapters) {
        $y0 = $row * $rowW + 10; $y1 = $y0 + $rowW - 20; $n = $m.Last - $at
        # The lane leads from the blocks of a chapter to its name.
        & $slab @(3, ($longX - 3), ($y0 - 2), ($y1 + 2), 0) '#173865'; & $slab @(3, ($n * $cellW - 3), ($y0 - 2), ($y1 + 2), 0) '#20487D'
        $line = New-Object System.Windows.Controls.Canvas; [void]$c.Children.Add($line)
        for ($k = 0; $k -lt $n; $k++) {
            $number = $at + $k + 1; $letter = [string]$Verdicts[$number - 1]; $x0 = $k * $cellW + 6; $x1 = $x0 + $cellW - 12
            [void](Add-Block $line $number $letter $ox $oy $size @($x0, $x1, $y0, $y1) $Open ($number -eq $pick))
            if ($letter -ceq 'd' -or $number -eq $pick) {
                $f = Get-Spot (($x0 + $x1) / 2) (($y0 + $y1) / 2) ($blockLook[$letter][3] + $(if ($number -eq $pick) { 16 } else { 0 }))
                $b = New-Object System.Windows.Controls.Border; $b.CornerRadius = 9; $b.Padding = '6,1'; $b.BorderThickness = 2; $b.BorderBrush = Get-Brush '#FFFFFF'; $b.Background = Get-Brush $(if ($number -eq $pick) { '#1A6BBC' } else { '#B3262C' }); $b.IsHitTestVisible = $false
                $b.Child = New-Text "R$number" '#FFFFFF' 12 'Semi'; $b.Measure((New-Object System.Windows.Size(100, 40)))
                Add-At $pills $b ($ox + $f[0] * $size - $b.DesiredSize.Width / 2) ($oy + $f[1] * $size - $b.DesiredSize.Height * 0.8)
            }
        }
        if ($Rise) { Start-Fade $line (90 * $row) 420; Start-Slide $line 0 (26 * $size) 620 }
        if ($named) {
            $f = Get-Spot ($longX + 12) (($y0 + $y1) / 2) 0; $t = $names[$row]
            if ($pick -gt $at -and $pick -le $m.Last) { $t.SetResourceReference([System.Windows.Controls.TextBlock]::FontFamilyProperty, 'Semi'); $t.Foreground = Get-Brush '#1A4F8A' }
            $tx = $ox + $f[0] * $size + 22 + 32 * $size; $ty = $oy + $f[1] * $size
            [void](Add-Line $c (Format-Path @('M', ($tx - 24), $ty, 'L', ($tx - 7), $ty)) $(if ($pick -gt $at -and $pick -le $m.Last) { '#1A6BBC' } else { '#8FA3BC' }) 1.4)
            $t.MaxWidth = [math]::Max([double]60, $W - $tx - 20); $t.ToolTip = $t.Text
            Add-At $c $t $tx ($ty - 9)
        }
        $at = $m.Last; $row++
    }
    [void]$c.Children.Add($pills); if ($Rise) { Start-Fade $pills 1000 400 }
}

# ============================================================
# WORDS ABOVE, BAR BELOW
# ============================================================
function Show-ReadTitle {
    param([string]$Mode, [string]$Verdicts, [double]$Width)
    $p = $ui.ReadTitles; $p.Children.Clear(); $s = @($App.State.Scans); $last = $null; if ($s.Count -gt 0) { $last = $s[-1] }
    $n = $Verdicts.Length - $Verdicts.Replace('d', '').Length; $found = if ($n -gt 0) { L 'window.read.found' '{count} {count|defect|defects} found.' @{ count = $n } } else { L 'window.read.clean' 'No defect found.' }
    $sub = "$($App.State.Fact.Hostname). $(Get-ClientLabel)"
    switch ($Mode) {
        'live'  { $head = L 'window.busy.scan' 'Kivigi is reading this PC.' }
        'board' { $head = $found }
        'never' { $head = L 'window.read.none' 'This PC has not been read yet.' }
        default {
            $sub = L 'window.read.last' 'Last complete scan: {date} at {time}. {client}' @{ date = (Format-Day $last.At); time = (Format-Time $last.At); client = (Get-ClientLabel) }
            # A scan that gave nothing must not pass for the one shown.
            $head = if ($null -ne $App.LastRun -and $App.LastRun.State -ne 'done') { L 'window.read.older' 'This result is from {date}.' @{ date = (Format-Day $last.At) } } else { $found }
        }
    }
    $p.MaxWidth = [math]::Max([double]220, $Width); $p.HorizontalAlignment = 'Left'
    [void]$p.Children.Add((New-Text $sub '#56647A' 14))
    $t = New-Text $head '#0F1E36' ([math]::Max([double]26, [math]::Min([double]40, $ui.Stage.ActualWidth / 32))) 'Semi' '0,8,0,0'; [System.Windows.Automation.AutomationProperties]::SetLiveSetting($t, 'Polite'); [void]$p.Children.Add($t)
    $p.Measure((New-Object System.Windows.Size(($p.MaxWidth + 32), 600)))
    return ($p.DesiredSize.Height + 14)
}

function New-Track {
    # The five steps, with the time each one really took.
    $g = New-Object System.Windows.Controls.Primitives.UniformGrid; $g.Rows = 1; $i = 0
    foreach ($id in $readIcon.Keys) {
        $i++; $x = Get-StepState $App.Progress $id
        $d = New-Object System.Windows.Controls.DockPanel; $d.VerticalAlignment = 'Center'; $d.Margin = '0,0,3,0'
        $b = New-Object System.Windows.Controls.Border; $b.Width = 24; $b.Height = 24; $b.CornerRadius = 12; $b.BorderThickness = 2; $b.Margin = '0,0,6,0'; $b.VerticalAlignment = 'Center'
        $c = switch ($x.State) { 'done' { '#0B6B52' } 'failed' { '#8A5200' } 'running' { '#1A6BBC' } default { '#8FA3BC' } }; $b.BorderBrush = Get-Brush $c
        if ($x.State -ne 'waiting') { $b.Background = Get-Brush $c }
        if ($x.State -eq 'failed') { $b.Child = New-Icon 'x' '#FFFFFF' 15 }
        elseif ($x.State -eq 'done') { $t = New-Object System.Windows.Shapes.Path; $t.Data = [System.Windows.Media.Geometry]::Parse('M0 5 4 9 11 1'); $t.Stroke = Get-Brush '#FFFFFF'; $t.StrokeThickness = 2.2; $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $b.Child = $t }
        else { $t = New-Text "$i" $(if ($x.State -eq 'running') { '#FFFFFF' } else { '#56647A' }) 12.5 'Semi' -Center; $t.VerticalAlignment = 'Center'; $b.Child = $t }
        [void]$d.Children.Add($b); $s = New-Object System.Windows.Controls.StackPanel; $s.VerticalAlignment = 'Center'
        [void]$s.Children.Add((New-Text (Get-StepName $id) $(if ($x.State -eq 'waiting') { '#56647A' } else { '#0F1E36' }) 13.5 $(if ($x.State -eq 'running') { 'Semi' } else { 'Medium' }) -OneLine))
        $word = switch ($x.State) { 'done' { Format-Length $x.Seconds } 'failed' { L 'window.step.failed' 'no result' } 'running' { L 'window.step.running' 'in progress' } default { '' } }
        if ($word) { $t = New-Text $word '#56647A' 12.5 -OneLine; $t.ToolTip = $word; [void]$s.Children.Add($t) }
        [void]$d.Children.Add($s); [void]$g.Children.Add($d)
    }
    return $g
}

function New-ResultBar {
    # The scan before, this one, and how many rules of each verdict.
    param([string]$Verdicts, [double]$Room)
    $d = New-Object System.Windows.Controls.DockPanel; $s = New-Object System.Windows.Controls.StackPanel; $s.Orientation = 'Horizontal'; $s.VerticalAlignment = 'Center'
    $l = New-Object System.Windows.Controls.Button; $l.Style = $win.FindResource('Link'); $l.Tag = 'down'; $l.Content = L 'window.read.below' 'What was read'; $l.VerticalAlignment = 'Center'; $l.Margin = '14,0,4,0'; [System.Windows.Controls.DockPanel]::SetDock($l, 'Right'); [void]$d.Children.Add($l)
    [void]$d.Children.Add($s); $items = @(); $rings = $null
    foreach ($k in @('d', 'o', 'p', 'h', 'u')) {
        $n = $Verdicts.Length - $Verdicts.Replace($k, '').Length; if ($n -eq 0) { continue }
        $r = New-Object System.Windows.Controls.StackPanel; $r.Orientation = 'Horizontal'; $r.Margin = '0,0,18,0'
        $b = New-Object System.Windows.Controls.Border; $b.Width = 13; $b.Height = 13; $b.CornerRadius = 3; $b.Margin = '0,1,8,0'; $b.VerticalAlignment = 'Center'; $b.Background = Get-Brush $(if ($k -ceq 'u') { '#FFFFFF' } else { $blockLook[$k][0] })
        if ($k -ceq 'u') { $b.BorderBrush = Get-Brush '#56647A'; $b.BorderThickness = 1.5 }
        $t = New-Text $(if ($k -ceq 'h') { L 'window.scene.hidden' '{count} outside this PC' @{ count = $n } } else { Get-CountText $k $n }) '#0F1E36' 13.5 'Medium'; $t.VerticalAlignment = 'Center'; [void]$r.Children.Add($b); [void]$r.Children.Add($t); $items += $r
    }
    $scans = @($App.State.Scans | Select-Object -Last 2)
    if (-not (Test-Scanning) -and $scans.Count -eq 2) {
        $keep = $App.MiniRing; $App.MiniRing = 50; $r = New-Object System.Windows.Controls.StackPanel; $r.Orientation = 'Horizontal'; $r.Margin = '0,0,24,0'; $i = 0
        foreach ($x in $scans) {
            if ($i++ -gt 0) { $a = New-Icon 'arrow-right' '#8FA3BC' 18; $a.Margin = '12,0'; [void]$r.Children.Add($a) }
            $e = New-RingDisc $x.Verdicts "$($x.Defects)"; $e.ToolTip = (Format-Day $x.At) + "`n" + (Get-DefectText $x.Defects); [void]$r.Children.Add($e)
        }
        $App.MiniRing = $keep; $rings = $r
    }
    $l.Measure((New-Object System.Windows.Size(400, 100))); $left = $Room - $l.DesiredSize.Width - 12; $sum = [double]0; $most = [double]0
    foreach ($e in $items) { $e.Measure((New-Object System.Windows.Size(800, 76))); $sum += $e.DesiredSize.Width; $most = [math]::Max($most, $e.DesiredSize.Width) }
    # The colours are always explained: on two lines when one is too short, and
    # before the two rings when there is no room for both.
    $two = [math]::Ceiling($items.Count / 2) * $most; $ring = [double]0
    if ($null -ne $rings) { $rings.Measure((New-Object System.Windows.Size(800, 76))); $ring = $rings.DesiredSize.Width }
    if ($null -ne $rings -and $ring + [math]::Min($sum, $two) -le $left) { [void]$s.Children.Add($rings); $left -= $ring }
    if ($sum -le $left) { foreach ($e in $items) { [void]$s.Children.Add($e) } }
    else {
        $g = New-Object System.Windows.Controls.Primitives.UniformGrid; $g.Rows = 2; $g.VerticalAlignment = 'Center'
        foreach ($e in $items) { $e.Margin = '0,4,14,4'; [void]$g.Children.Add($e) }; [void]$s.Children.Add($g)
    }
    return $d
}

# ============================================================
# THE PANEL
# ============================================================
function New-DarkLink {
    param([string]$Tag, [string]$Text, [string]$Margin = '0,14,0,0')
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('LinkOnDark'); $b.Tag = $Tag; $b.Content = $Text; $b.HorizontalAlignment = 'Left'; $b.Margin = $Margin
    return $b
}

function New-DarkButton {
    param([string]$Tag, [string]$Text, [string]$Icon = 'arrow-right', [string]$Margin = '0,18,0,0')
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Hero'); $b.Tag = $Tag; $b.HorizontalContentAlignment = 'Stretch'; $b.Padding = '20,14'; $b.Margin = $Margin
    [System.Windows.Automation.AutomationProperties]::SetName($b, $Text)
    $d = New-Object System.Windows.Controls.DockPanel; $i = New-Icon $Icon '#0F1E36' 19; $i.Margin = '9,1,0,0'; [System.Windows.Controls.DockPanel]::SetDock($i, 'Right'); [void]$d.Children.Add($i)
    [void]$d.Children.Add((New-Text $Text '#0F1E36' 15 'Semi')); $b.Content = $d
    return $b
}

function New-DarkBox {
    param([string]$Icon, [string]$Color, [string]$Text, [string]$Margin = '0,18,0,0')
    $b = New-Object System.Windows.Controls.Border; $b.Background = Get-Brush '#1E4270'; $b.CornerRadius = 10; $b.Padding = '14,11'; $b.Margin = $Margin
    $d = New-Object System.Windows.Controls.DockPanel; $i = New-Icon $Icon $Color 19; $i.Margin = '0,1,12,0'; $i.VerticalAlignment = 'Top'; [void]$d.Children.Add($i)
    $s = New-Object System.Windows.Controls.StackPanel; [void]$s.Children.Add((New-Text $Text '#FFFFFF' 14)); [void]$d.Children.Add($s); $b.Child = $d
    return $b
}

function New-PickRow {
    # A rule in the panel: its number, its name, what happened to it.
    param([int]$Number, [string]$Note, [string]$Color)
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('RowOnDark'); $b.Tag = "pick:$Number"; $b.Padding = '0,9'
    [System.Windows.Automation.AutomationProperties]::SetName($b, "R$Number. $(Get-RuleName $Number). $Note")
    $d = New-Object System.Windows.Controls.DockPanel
    $r = New-Object System.Windows.Controls.Border; $r.Width = 38; $r.CornerRadius = 6; $r.Padding = '0,2'; $r.Margin = '0,1,12,0'; $r.VerticalAlignment = 'Top'; $r.Background = Get-Brush '#1E4270'; $r.Child = New-Text "R$Number" '#FFFFFF' 12.5 'Semi' -Center; [void]$d.Children.Add($r)
    $s = New-Object System.Windows.Controls.StackPanel; $t = New-Text (Get-RuleName $Number) '#FFFFFF' 13.5 'Medium' -OneLine; $t.ToolTip = $t.Text
    [void]$s.Children.Add($t); [void]$s.Children.Add((New-Text $Note $Color 13 'Medium' '0,2,0,0')); [void]$d.Children.Add($s); $b.Content = $d
    return $b
}

function Add-ReadNote {
    # How the last scan ended, and which of its readings gave nothing new.
    param($Panel)
    $n = $App.Note; $run = $App.LastRun
    if ($null -eq $n -or $null -eq $run) { return }
    $good = $n.Kind -eq 'good'; $b = New-DarkBox $(if ($good) { 'badge-check' } else { 'triangle-alert' }) $(if ($good) { '#7FE3C2' } else { '#FFC978' }) $n.Text '0,0,0,20'; $s = $b.Child.Children[1]
    [System.Windows.Automation.AutomationProperties]::SetLiveSetting($s.Children[0], 'Assertive')
    $three = @('security', 'health', 'network'); $none = @($three | Where-Object { (Get-StepState $run $_).State -eq 'failed' } | ForEach-Object { Get-StepName $_ }); $read = @($three | Where-Object { (Get-StepState $run $_).State -eq 'done' } | ForEach-Object { Get-StepName $_ })
    if ($run.State -eq 'done') { if ($none.Count -gt 0) { [void]$s.Children.Add((New-Text (L 'window.read.partial' 'No new result for: {names}. The report says which older result it used, or leaves those rules not read.' @{ names = ($none -join ', ') }) '#FFC978' 13.5 'Body' '0,6,0,0')) } }
    elseif ($read.Count -gt 0) { [void]$s.Children.Add((New-Text (L 'window.read.before' 'Read before the end: {names}. The 42 rules need the whole scan.' @{ names = ($read -join ', ') }) '#C5D5EA' 13.5 'Body' '0,6,0,0')) }
    if ($n.Log -and (Test-Path -LiteralPath $n.Log)) { [void]$s.Children.Add((New-DarkLink "open:$($n.Log)" (L 'window.note.log' 'Open the log') '0,7,0,0')) }
    [void]$Panel.Children.Add($b)
}

function Show-ReadBusy {
    param($Panel, [string]$Mode)
    $id = Get-RunningStep
    [void]$Panel.Children.Add((New-Text (L 'window.busy' 'In progress') '#8FC0F7' 14 'Semi'))
    $title = switch ($id) {
        'security' { L 'window.read.now.security' 'It reads the protections.' }
        'health'   { L 'window.read.now.health' 'It reads the hardware.' }
        'network'  { L 'window.read.now.network' 'It reads the network.' }
        'rules'    { L 'window.read.now.rules' 'It judges the 42 rules.' }
        'report'   { L 'window.read.now.report' 'It writes the report.' }
        default    { L 'window.read.now.start' 'The scan is starting.' }
    }
    $t = New-Text $title '#FFFFFF' 29 'Semi' '0,7,0,9'; [System.Windows.Automation.AutomationProperties]::SetLiveSetting($t, 'Polite'); [void]$Panel.Children.Add($t)
    $App.ReadClock = New-Text '' '#C5D5EA' 15; $App.ReadClock.LineHeight = 23; [void]$Panel.Children.Add($App.ReadClock); Update-ReadClock
    $x = New-Object System.Windows.Controls.ProgressBar; $x.Height = 4; $x.Margin = '0,18,0,0'; $x.Background = Get-Brush '#2B4D74'; $x.Foreground = Get-Brush '#75BAFF'; $x.BorderThickness = 0; $x.IsIndeterminate = Test-Motion; [void]$Panel.Children.Add($x)
    if ($Mode -eq 'board') { [void]$Panel.Children.Add((New-DarkBox 'scroll-text' '#8FC4FF' (L 'window.read.judged' 'The 42 rules are judged. The report and the command guide come next.'))) }
    else { [void]$Panel.Children.Add((New-DarkBox 'scroll-text' '#8FC4FF' (L 'window.read.noverdict' 'The 42 rules are judged when the three readings are done. No verdict is shown before.'))) }
    if (-not $App.State.Fact.IsAdmin) { [void]$Panel.Children.Add((New-DarkBox 'triangle-alert' '#FFC978' (L 'window.read.rights' 'Without administrator rights, encryption, accounts and audit settings cannot be read. Their rules will stay unread.') '0,10,0,0')) }
    [void]$Panel.Children.Add((New-Text (L 'window.read.free' 'You can open the other pages meanwhile: the scan goes on.') '#A9C1E2' 13.5 'Body' '0,16,0,0'))
    if ($App.Halt -eq 'sent') { [void]$Panel.Children.Add((New-Text (L 'window.read.stopping' 'Stopping...') '#FFFFFF' 14 'Semi' '0,18,0,0')) }
    elseif ($App.Halt -eq 'ask') {
        [void]$Panel.Children.Add((New-Text (L 'window.read.ask' 'Stop the scan? It will have no result.') '#FFFFFF' 15 'Semi' '0,24,0,0'))
        [void]$Panel.Children.Add((New-DarkButton 'stop:no' (L 'window.read.goon' 'Go on with the scan') 'arrow-right' '0,12,0,0')); [void]$Panel.Children.Add((New-DarkLink 'stop:yes' (L 'window.read.stop' 'Stop the scan')))
    } else { [void]$Panel.Children.Add((New-DarkLink 'stop:ask' (L 'window.read.stop' 'Stop the scan') '0,22,0,0')) }
}

function Update-ReadClock { if ($null -ne $App.ReadClock) { $since = if ($null -ne $App.Progress) { $App.Progress.Started } else { $App.BusySince }; $App.ReadClock.Text = L 'window.busy.scan.text' 'Running for {time}. Nothing is changed on this PC.' @{ time = (Format-Length ((Get-Date) - $since).TotalSeconds) } } }

function Show-ReadResult {
    # What comes first, what changed since the scan before, what was not read.
    param($Panel)
    Add-ReadNote $Panel; $s = @($App.State.Scans); $t = Get-NextText
    [void]$Panel.Children.Add((New-Text (L 'window.next' 'Next step') '#8FC0F7' 14 'Semi')); [void]$Panel.Children.Add((New-Text $t[0] '#FFFFFF' 29 'Semi' '0,7,0,9'))
    $x = New-Text $t[1] '#C5D5EA' 15; $x.LineHeight = 23; [void]$Panel.Children.Add($x)
    [void]$Panel.Children.Add((New-DarkButton $t[3] $t[2]))
    if ($s.Count -eq 0) { [void]$Panel.Children.Add((New-Promise)); return }
    if ($t[3] -ne 'tool:SCAN') { [void]$Panel.Children.Add((New-DarkLink 'tool:SCAN' (L 'window.read.again' 'Scan this PC again'))) }
    $head = { param($Text) [void]$Panel.Children.Add((New-Text $Text '#A9C1E2' 13 'Semi' '0,24,0,8')) }
    Update-Advice; $first = @($App.Advice | Where-Object { @($_.Rules | Where-Object { $_ }).Count -gt 0 })[0]
    if ($null -ne $first) { & $head (L 'window.read.first' 'The first thing to do'); [void]$Panel.Children.Add((New-AdviceRow $first)) }
    if ($s.Count -gt 1) {
        & $head (L 'window.read.since' 'Since the scan of {date}' @{ date = (Format-Day $s[-2].At) })
        $diff = Get-WindowDifference -Scans $s; $rows = @(); $old = "$($s[-2].Verdicts)"; $new = "$($s[-1].Verdicts)"
        foreach ($n in $diff.Lost)  { $rows += New-PickRow $n (L 'window.read.lost' 'New defect') '#FF9E98' }
        foreach ($n in $diff.Fixed) { $rows += New-PickRow $n (L 'window.read.fixed' 'Corrected') '#7FE3C2' }
        foreach ($n in $diff.Other) { $rows += New-PickRow $n (L 'window.read.moved' '{from}, now {to}' @{ from = (Get-VerdictName ([string]$old[$n - 1])); to = (Get-VerdictName ([string]$new[$n - 1])) }) '#C5D5EA' }
        if ($rows.Count -eq 0) { [void]$Panel.Children.Add((New-Text (L 'window.read.same' 'No verdict changed.') '#FFFFFF' 14)) }
        foreach ($r in @($rows | Select-Object -First 6)) { [void]$Panel.Children.Add($r) }
        if ($rows.Count -gt 6) { [void]$Panel.Children.Add((New-Text (L 'window.list.more' 'And {count} more.' @{ count = ($rows.Count - 6) }) '#C5D5EA' 13.5 'Body' '0,6,0,0')) }
    }
    $v = "$($s[-1].Verdicts)"; $n = $v.Length - $v.Replace('u', '').Length
    if ($n -gt 0) {
        & $head (L 'window.read.unread' '{count} {count|rule|rules} not read' @{ count = $n })
        if (-not $App.State.Fact.IsAdmin) {
            [void]$Panel.Children.Add((New-Text (L 'window.read.rights.why' 'Kivigi has no administrator rights here. With them, a new scan can read more.') '#C5D5EA' 14)); [void]$Panel.Children.Add((New-DarkLink 'elevate' (L 'window.next.admin.button' 'Reopen as administrator') '0,8,0,0'))
        } else { [void]$Panel.Children.Add((New-PickRow ($v.IndexOf('u') + 1) (L 'window.read.why' 'See why') '#C5D5EA')) }
    }
    [void]$Panel.Children.Add((New-Text (L 'window.read.hint' 'Click a block, or use the left and right keys: each rule opens here.') '#A9C1E2' 13.5 'Body' '0,20,0,0'))
}

function Show-ReadRule {
    # One rule of the last scan: its verdict, and what the scan wrote.
    param($Panel, [int]$Number)
    $s = @($App.State.Scans); $last = $s[-1]; $letter = [string]$last.Verdicts[$Number - 1]; $at = 0; $chapter = ''
    foreach ($m in @(Get-WindowChapter)) { if ($Number -gt $at -and $Number -le $m.Last) { $chapter = Get-LocaleString -Key "report.anssi.modules.$($m.Id).title" -Default $m.Id }; $at = $m.Last }
    [void]$Panel.Children.Add((New-DarkLink 'pick:0' (L 'window.read.back' 'Back to the result') '0,0,0,20'))
    [void]$Panel.Children.Add((New-Text $chapter '#8FC0F7' 14 'Semi'))
    $t = New-Text "R$Number. $(Get-RuleName $Number)" '#FFFFFF' 24 'Semi' '0,7,0,0'; [System.Windows.Automation.AutomationProperties]::SetLiveSetting($t, 'Polite'); [void]$Panel.Children.Add($t)
    $look = switch -CaseSensitive ($letter) { 'd' { @('triangle-alert', '#FF9E98') } 'o' { @('badge-check', '#7FE3C2') } 'p' { @('file-text', '#A8CDF5') } 'h' { @('users', '#C5D5EA') } default { @('search', '#C5D5EA') } }
    $name = Get-VerdictName $letter; [void]$Panel.Children.Add((New-DarkBox $look[0] $look[1] ($name.Substring(0, 1).ToUpper($script:Culture) + $name.Substring(1)) '0,16,0,0'))
    $said = Get-SaidText (@($last.Details)[$Number - 1])
    [void]$Panel.Children.Add((New-Text (L 'window.read.said' 'What the scan of {date} says' @{ date = (Format-Day $last.At) }) '#A9C1E2' 13 'Semi' '0,20,0,6'))
    $x = New-Text $(if ($said) { $said } elseif ($letter -ceq 'h') { L 'window.read.ask.customer' 'A PC cannot show it. Ask the customer.' } else { L 'window.read.nothing' 'It wrote nothing about this rule. The report has the detail.' }) '#FFFFFF' 15; $x.LineHeight = 23; [void]$Panel.Children.Add($x)
    if ($s.Count -gt 1) {
        $old = [string]$s[-2].Verdicts[$Number - 1]
        [void]$Panel.Children.Add((New-Text $(if ($old -ceq $letter) { L 'window.read.was.same' 'Same verdict on {date}.' @{ date = (Format-Day $s[-2].At) } } else { L 'window.read.was' 'On {date}: {verdict}.' @{ date = (Format-Day $s[-2].At); verdict = (Get-VerdictName $old) } }) '#C5D5EA' 14 'Body' '0,12,0,0'))
    }
    if ($letter -ceq 'd') { [void]$Panel.Children.Add((New-DarkButton "rule:$Number" (L 'window.read.correct' 'See how to correct it'))) }
    if ($letter -ceq 'u' -and -not $App.State.Fact.IsAdmin) { [void]$Panel.Children.Add((New-DarkButton 'elevate' (L 'window.next.admin.button' 'Reopen as administrator'))) }
    $d = New-Object System.Windows.Controls.DockPanel; $d.Margin = '0,26,0,0'; $d.LastChildFill = $false
    $a = New-DarkLink "pick:$(($Number + 40) % 42 + 1)" (L 'window.read.previous' 'Previous rule') '0'; $b = New-DarkLink "pick:$($Number % 42 + 1)" (L 'window.read.next' 'Next rule') '0'; [System.Windows.Controls.DockPanel]::SetDock($b, 'Right'); [void]$d.Children.Add($a); [void]$d.Children.Add($b); [void]$Panel.Children.Add($d)
}

function Show-ReadPanel {
    $p = $ui.ReadPanel; $held = ''
    if ($p.IsKeyboardFocusWithin) { $f = [System.Windows.Input.Keyboard]::FocusedElement; $held = if ($null -ne $f -and "$($f.Tag)") { "$($f.Tag)" } else { 'panel' } }
    $p.Children.Clear(); $App.ReadClock = $null; $mode = Get-ReadMode
    if (Test-Scanning) { Show-ReadBusy $p $mode } elseif ($App.Pick -and $mode -eq 'result') { Show-ReadRule $p $App.Pick } else { Show-ReadResult $p }
    if (-not $held) { return }
    # It was drawn again: the keyboard stays where it was, or at the top.
    $all = @(Get-PanelButton $p); $to = @($all | Where-Object { "$($_.Tag)" -eq $held })[0]; if ($null -eq $to) { $to = $all[0] }
    if ($null -ne $to) { $p.UpdateLayout(); [void]$to.Focus() }
}

function Get-PanelButton {
    param($Element)
    foreach ($e in @($Element.Children)) { if ($e -is [System.Windows.Controls.Button]) { $e } elseif ($e -is [System.Windows.Controls.Panel]) { Get-PanelButton $e } }
}

# ============================================================
# THE WHOLE SCREEN
# ============================================================
function Show-ReadScene {
    param([bool]$Rise = $false)
    $w = $ui.Stage.ActualWidth; $h = $ui.Scene.MinHeight
    if ($w -le 50 -or $h -le 50 -or $null -eq $App.State) { return }
    $mode = Get-ReadMode; $v = 'u' * 42; if ($mode -eq 'board') { $v = Get-FreshVerdict } elseif ($mode -eq 'result') { $v = $App.State.Scans[-1].Verdicts }
    $ui.ReadArt.Children.Clear(); $App.ReadSign = Get-ReadSign
    $wide = if ($mode -in @('live', 'never')) { if ($w -lt 760) { $w - 64 } else { $w - [math]::Min([double]350, $w * 0.4) - 90 } } else { $w - 64 }
    $top = Show-ReadTitle $mode $v $wide
    Invoke-Part 'drawing of the scan' { if ($mode -in @('live', 'never')) { Show-ReadLive -W $w -H $h -Top $top -Never ($mode -eq 'never') } else { Show-Board -Verdicts $v -W $w -H $h -Top $top -Open ($mode -eq 'result') -Rise $Rise } }
    $ui.ReadStrip.Child = Invoke-Part 'bar of the scan' { if ($mode -in @('live', 'board', 'never')) { New-Track } else { New-ResultBar $v ($w - 56 - 44) } }
}

function Show-Read {
    param([bool]$Rise = $false)
    Show-ReadScene $Rise; Invoke-Part 'panel of the scan' { Show-ReadPanel }
}

function Update-Read {
    # Once a second while the scan runs: drawn again only when a step moved.
    if ((Get-ReadSign) -eq $App.ReadSign) { Update-ReadClock; return }
    $was = "$($App.ReadSign)"; Show-Read ((Get-ReadMode) -eq 'board' -and $was -notlike '*board')
}

function New-ReadingCard {
    # Below: what each tool read for the last scan, from the files it names.
    $s = @($App.State.Scans); if ($s.Count -eq 0) { return }
    $g = New-Object System.Windows.Controls.Primitives.UniformGrid; $g.Columns = if ($App.Wide) { 3 } else { 1 }; $g.Margin = '-6,4,-6,-6'; $any = $false
    foreach ($x in @(@('security', 'SecurityScan'), @('health', 'PCHealth'), @('network', 'NetRepair'))) {
        $f = @($s[-1].Sources | Where-Object { $_ -match "^$($x[1])_[\w.-]+\.json$" })[0]; $got = $null
        if ($f) { $got = Get-WindowReading -Id $x[0] -Path (Join-Path $logsDir $f) }
        $state = 'done'; $word = ''
        if ($null -ne $got) { $any = $true; $word = Format-Time $got.At } elseif ($f) { $state = 'waiting'; $word = L 'window.reading.gone' 'no longer on the stick' } else { $state = 'failed'; $word = L 'window.step.failed' 'no result' }
        $e = New-ReadCard -Id $x[0] -State $state -Word $word -Reading $got -Width 100; $e.Width = [double]::NaN; $e.Margin = '6'; $e.BorderThickness = 1; [void]$g.Children.Add($e)
    }
    if (-not $any) { return }
    return (New-Card (L 'window.read.facts' 'What the scan of {date} read' @{ date = (Format-Day $s[-1].At) }) @($g))
}

# ============================================================
# CHOOSING A RULE, STOPPING A SCAN
# ============================================================
function Select-Pick {
    # A block comes up and its rule opens. Chosen again, or 0: the result.
    param([int]$Number)
    if ((Get-ReadMode) -ne 'result') { return }
    $App.Pick = if ($Number -eq $App.Pick -or $Number -lt 1 -or $Number -gt 42) { 0 } else { $Number }
    if ($App.Page -ne 'read') { Show-Page 'read' } else { Show-Read }
    $ui.Scroll.ScrollToTop(); Start-Fade $ui.ReadPanel 0 220
}

function Stop-Scan {
    # Asks first. Then ends what Kivigi started, and what that started.
    param([string]$Answer)
    if (-not (Test-Scanning) -or $App.Halt -eq 'sent') { return }
    if ($Answer -ne 'yes') { $App.Halt = if ($Answer -eq 'ask') { 'ask' } else { '' }; Show-Read; return }
    $id = if ($null -ne $App.Busy) { $App.Busy.Id } elseif ($null -ne $App.Progress) { $App.Progress.Process } else { 0 }
    $App.Halt = 'sent'; Show-Read
    if ($NoRun) { $App.Started += 'stop'; return }
    if (-not $id) { $App.Halt = ''; return }
    $i = New-Object System.Diagnostics.ProcessStartInfo('taskkill.exe', "/PID $id /T /F"); $i.UseShellExecute = $false; $i.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($i)
    if ($p.WaitForExit(8000) -and $p.ExitCode -ne 0 -and (Test-ToolRunning)) { $App.Halt = ''; Show-Toast (L 'window.read.nostop' 'Windows did not let Kivigi stop the scan. Close its console in the taskbar.'); Show-Read }
}
