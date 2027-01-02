#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - The drawings of the window: this PC with its parts and drives, and
    each defect before and after its correction.
.DESCRIPTION
    Dot-sourced by Kivigi-Window.ps1, whose variables and helpers it uses. The
    shapes come from SCRIPTS\Templates\kivigi-machine.xaml. They illustrate:
    every name, figure and state written beside them was read on this PC.
#>

# ============================================================
# PIECES
# ============================================================
# Where each drawing starts and how large it is, around its own origin.
$art = @{
    'laptop' = @(-225, -271, 593, 609)
    'desktop' = @(-227, -307, 596, 662)
    'board' = @(-199, 268, 528, 317)
    'cpu' = @(-199, 268, 528, 317)
    'memory' = @(-199, 268, 528, 317)
    'ssd' = @(-199, 268, 528, 317)
    'hdd' = @(-199, 268, 528, 317)
    'stick' = @(-33, -18, 139, 96)
    'drive' = @(-77, -23, 173, 125)
    'new' = @(-114, -24, 247, 149)
    'empty' = @(-77, -3, 173, 105)
    'wall' = @(-355, -196, 838, 606)
    'wall-open' = @(-355, 5, 490, 407)
    'wall-closed' = @(-365, 5, 500, 413)
    'arrows' = @(-337, 162, 379, 224)
}
$flat = @{ C = 0.866; S = 0.5 }
# The picture on the screen of the PC, rule by rule: in defect, then corrected.
$ruleIcon = @{
    8 = @('users', 'users'); 9 = @('folder-open', 'folder-open'); 10 = @('lock-open', 'lock-keyhole'); 11 = @('memory-stick', 'lock-keyhole'); 12 = @('power', 'lock-keyhole')
    14 = @('shield', 'shield-check'); 15 = @('usb', 'usb'); 17 = @('shield', 'shield-check'); 20 = @('network', 'network'); 21 = @('network', 'network')
    29 = @('lock-open', 'shield-check'); 31 = @('lock-open', 'lock-keyhole'); 32 = @('network', 'network'); 34 = @('refresh-cw', 'refresh-cw'); 35 = @('monitor', 'monitor-check'); 36 = @('scroll-text', 'scroll-text')
}

function Test-Motion { return ([bool][System.Windows.SystemParameters]::ClientAreaAnimation) }

function Start-Fade {
    # Comes in gently, when Windows allows animations.
    param($Element, [int]$After = 0, [int]$Length = 350)
    if (-not (Test-Motion)) { return }
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, (New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds($Length))))
    if ($After -gt 0) { $a.BeginTime = [TimeSpan]::FromMilliseconds($After); $Element.Opacity = 0 }
    $Element.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
}

function Start-Slide {
    # From a little way off to its place.
    param($Element, [double]$X, [double]$Y, [int]$Length = 700)
    if (-not (Test-Motion)) { return }
    $t = New-Object System.Windows.Media.TranslateTransform; $Element.RenderTransform = $t
    $time = New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds($Length))
    foreach ($m in @(@('X', $X), @('Y', $Y))) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation([double]$m[1], [double]0, $time)
        $a.EasingFunction = New-Object System.Windows.Media.Animation.CubicEase
        $what = if ($m[0] -eq 'X') { [System.Windows.Media.TranslateTransform]::XProperty } else { [System.Windows.Media.TranslateTransform]::YProperty }
        $t.BeginAnimation($what, $a)
    }
}

function Test-Laptop {
    # A PC with a screen of its own. Until it is read: as at the last scan.
    $h = if ($null -ne $App.Hardware) { $App.Hardware } else { $App.State.Hardware }
    if ($null -eq $h -or $null -eq $h.screens) { return $true }
    return (@($h.screens | Where-Object { $_ -and $_.inside }).Count -gt 0)
}

function Get-Spot {
    # A point of the drawing, in the flat picture.
    param([double]$X, [double]$Y, [double]$Z = 0)
    return @((($X - $Y) * $flat.C), (($X + $Y) * $flat.S - $Z))
}

function Add-At {
    param($Canvas, $Element, [double]$X, [double]$Y)
    [System.Windows.Controls.Canvas]::SetLeft($Element, $X); [System.Windows.Controls.Canvas]::SetTop($Element, $Y)
    [void]$Canvas.Children.Add($Element)
}

function Add-Art {
    # One drawing, its origin at X, Y.
    param($Canvas, [string]$Name, [double]$X, [double]$Y, [double]$Scale)
    $b = $art[$Name]; $i = New-Object System.Windows.Controls.Image
    $i.Source = $win.FindResource("m-$Name"); $i.Stretch = 'Fill'; $i.IsHitTestVisible = $false
    $i.Width = $b[2] * $Scale; $i.Height = $b[3] * $Scale
    Add-At $Canvas $i ($X + $b[0] * $Scale) ($Y + $b[1] * $Scale)
    return $i
}

function Add-Shade {
    param($Canvas, [double]$X, [double]$Y, [double]$Width, [double]$Height, [string]$Color = '#0F2746', [double]$Strength = 0.28)
    $c = (Get-Brush $Color).Color
    $e = New-Object System.Windows.Shapes.Ellipse; $e.Width = $Width; $e.Height = $Height; $e.IsHitTestVisible = $false
    $e.Fill = New-Object System.Windows.Media.RadialGradientBrush([System.Windows.Media.Color]::FromArgb([byte](255 * $Strength), $c.R, $c.G, $c.B), [System.Windows.Media.Color]::FromArgb(0, $c.R, $c.G, $c.B))
    Add-At $Canvas $e ($X - $Width / 2) ($Y - $Height / 2)
}

function Add-Line {
    # A path written as SVG does, in the coordinates of the canvas.
    param($Canvas, [string]$Data, [string]$Color, [double]$Width, [double[]]$Dash)
    $p = New-Object System.Windows.Shapes.Path
    $p.Data = [System.Windows.Media.Geometry]::Parse($Data); $p.Stroke = Get-Brush $Color; $p.StrokeThickness = $Width; $p.IsHitTestVisible = $false
    $p.StrokeStartLineCap = 'Round'; $p.StrokeEndLineCap = 'Round'; $p.StrokeLineJoin = 'Round'
    if ($Dash) { $p.StrokeDashArray = New-Object System.Windows.Media.DoubleCollection(, $Dash) }
    [void]$Canvas.Children.Add($p)
    return $p
}

function Format-Path {
    # Numbers and letters of a path, whatever the language of Windows.
    param([object[]]$Part)
    return (@($Part | ForEach-Object { if ($_ -is [string]) { $_ } else { ([double]$_).ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture) } }) -join ' ')
}

function Add-Cable {
    param($Canvas, [object[]]$Part, [string]$Color, [double]$Scale)
    $d = Format-Path $Part; $w = [math]::Max(3, 4.5 * $Scale)
    $a = Add-Line $Canvas $d '#FFFFFF' ($w + 4); $b = Add-Line $Canvas $d $Color $w
    return @($a, $b)
}

function Add-TopText {
    # Written flat on the top of a part, as it would be printed on it.
    param($Canvas, [string]$Text, [double]$X, [double]$Y, [double]$Scale, [double]$Size, [string]$Color)
    $t = New-Text $Text $Color $Size 'Semi'; $t.TextWrapping = 'NoWrap'; $t.IsHitTestVisible = $false
    $t.Measure((New-Object System.Windows.Size(400, 100)))
    $w = $t.DesiredSize.Width / 2; $h = $t.DesiredSize.Height / 2; $c = $flat.C * $Scale; $s = $flat.S * $Scale
    $t.RenderTransform = New-Object System.Windows.Media.MatrixTransform($c, $s, (-$c), $s, ($X - $w * $c + $h * $c), ($Y - $w * $s - $h * $s))
    [void]$Canvas.Children.Add($t)
}

function Get-GlassTransform {
    # The plane of the screen of a PC drawn at X, Y.
    param([double]$X, [double]$Y, [double]$Scale, [bool]$Laptop = $true)
    $z = 250 + $(if ($Laptop) { 11 } else { 46 })
    return (New-Object System.Windows.Media.MatrixTransform(($flat.C * $Scale), ($flat.S * $Scale), 0, $Scale, $X, ($Y - $z * $Scale)))
}

# ============================================================
# HOME: THIS PC, OPENED
# ============================================================
function New-Label {
    # What is written beside a part: name, gauge, figures, encryption.
    param([string]$Title, [string]$Sub = '', [string]$Mark = '', [string]$Note = '', [string]$Gauge = '', $Free, $Total, [string]$Lock = '', [double]$Width = 200, [string]$Tip = '', [object[]]$Points = @())
    $s = New-Object System.Windows.Controls.StackPanel; $s.Width = $Width
    if ($Mark) { [void]$s.Children.Add((New-Text $Mark '#0B6B52' 12.5 'Semi' '0,0,0,1' -OneLine)) }
    # The numbers of the list of what to do stand before the name of the part.
    $d = New-Object System.Windows.Controls.DockPanel
    if ($Points.Count -gt 0 -and $Width -ge 150) { $b = New-BadgeRow $Points 20; $b.Margin = '0,0,6,0'; [void]$d.Children.Add($b) }
    [void]$d.Children.Add((New-Text $Title '#0F1E36' 15 'Semi' -OneLine)); [void]$s.Children.Add($d)
    if ($Sub) { [void]$s.Children.Add((New-Text $Sub '#56647A' 12.5 -OneLine)) }
    if ($Gauge) {
        $line = New-Gauge -Key "s:$Gauge" -Words (New-Text '' '#56647A' 12.5) -Free $Free -Total $Total
        $line.Margin = '0,7,0,5'; $line.Width = [math]::Min($Width, 190); $line.HorizontalAlignment = 'Left'
        [void]$s.Children.Add($line); [void]$s.Children.Add($App.Gauge["s:$Gauge"].Text)
    }
    if ($Note) { [void]$s.Children.Add((New-Text $Note '#56647A' 13 'Body' '0,2,0,0' -OneLine)) }
    if ($Lock) { [void]$s.Children.Add((New-LockLine $Lock)) }
    $s.ToolTip = @(@($Title, $Sub, $Mark, $Tip) | Where-Object { $_ }) -join "`n"
    return $s
}

function New-DiskLabel {
    # A volume by the name Explorer gives it, then the disk it stands on.
    param($Disk, [double]$Width, $Volume, [string]$Mark = '', [object[]]$Below = @(), [int]$Short = 0)
    $v = @($Disk.volumes | Where-Object { $null -ne $_ })
    if ($null -eq $Volume) { $Volume = @($v | Sort-Object { -not $_.size })[0]; $Below = @(@($v | Where-Object { $_ -ne $Volume }) + $Below) }
    $a = @{ Title = (Get-DiskName $Disk); Mark = $Mark; Width = $Width; Tip = (Format-Size $Disk.size); Note = ''; Points = (Get-PartPoint (Get-PartKey $Disk) $Volume) }
    if ($null -ne $Volume) {
        $a.Title = Get-VolumeName $Volume ([bool]$Disk.outside); $a.Sub = Get-DiskModel $Disk
        if ($Volume.size) { $a.Gauge = $Volume.letter; $a.Free = $Volume.free; $a.Total = $Volume.size } else { $a.Note = L 'window.disk.nosize' 'Free space: not read' }
        $a.Lock = Get-LockKey $Volume
        # Shorter: without the model, then without the encryption.
        if ($Short -gt 1) { $a.Lock = '' }
        if ($Short) { $a.Tip = "$($a.Sub)`n$($a.Tip)"; $a.Sub = '' }
    } else { $a.Note = Format-Size $Disk.size }
    $s = New-Label @a
    $rest = @($Below | Where-Object { $_ } | ForEach-Object { if ($_.letter) { $_.letter } else { $_ } })
    if ($rest.Count -gt 0) { [void]$s.Children.Add((New-Text (L 'window.scene.more' 'Also, further down: {names}' @{ names = ($rest -join ', ') }) '#1A4F8A' 13 'Semi' '0,5,0,0' -OneLine)) }
    return $s
}

function Get-DriveSlot {
    # Two drives are drawn: Kivigi's own on the left, the latest plugged in on
    # the right. The others are counted there, and shown below.
    param($Record)
    $out = @($Record.disks | Where-Object { $_ -and $_.outside })
    $own = @($out | Where-Object { $_.own } | Select-Object -First 1)
    $rest = @($out | Where-Object { -not $_.own } | Sort-Object { if ($App.Plugged.ContainsKey((Get-DiskKey $_))) { $App.Plugged[(Get-DiskKey $_)] } else { [datetime]::MinValue } } -Descending)
    $left = $null; $right = $null
    if ($own.Count -gt 0) { $left = $own[0] } elseif ($rest.Count -gt 1) { $left = $rest[1]; $rest = @($rest | Where-Object { $_ -ne $left }) }
    if ($rest.Count -gt 0) { $right = $rest[0] }
    return @{ Left = $left; Right = $right; More = [object[]]@($rest | Select-Object -Skip 1 | ForEach-Object { $n = @($_.volumes | Where-Object { $_ }); if ($n.Count -gt 0) { $n } else { Get-DiskName $_ } }) }
}

function Get-PlugMark {
    param($Disk)
    if ($App.Plugged.ContainsKey((Get-DiskKey $Disk))) { return (L 'window.scene.plugged' 'Plugged in at {at}' @{ at = (Format-Time $App.Plugged[(Get-DiskKey $Disk)]) }) }
    if ($Disk.own) { return (L 'window.live.own' 'The Kivigi drive') }
    return ''
}

function Show-Glass {
    # What the screen of the drawn PC shows: the ring, and in words what its
    # colours mean when there is room to read them.
    param([bool]$Large)
    $s = @($App.State.Scans); $v = if ($s.Count -gt 0) { $s[-1].Verdicts } else { 'u' * 42 }
    $size = if ($Large) { 190 } else { 222 }
    $ui.RingBox.Width = $size; $ui.RingBox.Height = $size; $ui.RingCount.FontSize = if ($Large) { 54 } else { 76 }
    [System.Windows.Controls.Canvas]::SetLeft($ui.RingBox, $(if ($Large) { 28 } else { (410 - $size) / 2 })); [System.Windows.Controls.Canvas]::SetTop($ui.RingBox, (250 - $size) / 2)
    $ui.LegendBox.Visibility = if ($Large) { 'Visible' } else { 'Collapsed' }
    $ui.Legend.Children.Clear()
    foreach ($k in @('d', 'o', 'p', 'h', 'u')) {
        $n = $v.Length - $v.Replace($k, '').Length
        if ($n -eq 0) { continue }
        $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'; $row.Margin = '0,5'
        $dot = New-Object System.Windows.Controls.Border; $dot.Width = 12; $dot.Height = 12; $dot.CornerRadius = 3; $dot.Margin = '0,1,9,0'; $dot.Background = Get-Brush $ringDark[$k]
        $word = if ($k -ceq 'h') { L 'window.scene.hidden' '{count} outside this PC' @{ count = $n } } elseif ($s.Count -eq 0) { L 'window.scene.toread' '{count} rules to read' @{ count = $n } } else { Get-CountText $k $n }
        [void]$row.Children.Add($dot); [void]$row.Children.Add((New-Text $word '#FFFFFF' 14.5 'Medium')); [void]$ui.Legend.Children.Add($row)
    }
}

function Show-Strip {
    # The bar at the foot of the drawing: as much as fits, the most useful first.
    param([double]$Room, [bool]$Small)
    $ui.StripItems.Children.Clear(); $h = $App.Hardware; $s = @($App.State.Scans); $items = @()
    $chip = {
        param($Key, $Icon, $Title, $Note)
        $p = New-Object System.Windows.Controls.StackPanel; $p.Orientation = 'Horizontal'
        $i = New-Icon $Icon '#1A6BBC' 20; $i.Margin = '0,0,10,0'; [void]$p.Children.Add($i)
        $n = @(Get-PartPoint $Key); if ($n.Count -gt 0) { $b = New-BadgeRow $n 20; $b.Margin = '0,0,7,0'; [void]$p.Children.Add($b) }
        $t = New-Object System.Windows.Controls.StackPanel; $t.VerticalAlignment = 'Center'; $t.MaxWidth = 190
        [void]$t.Children.Add((New-Text $Title '#0F1E36' 13.5 'Medium' -OneLine)); if ($Note) { [void]$t.Children.Add((New-Text $Note '#56647A' 12.5 -OneLine)) }
        [void]$p.Children.Add($t)
        $b = New-PartButton $Key $p "$Title. $Note"; $b.Margin = '0,0,6,0'; $b
    }
    $f = $App.State.Fact
    $items += & $chip 'pc' $(if (Test-Laptop) { 'laptop' } else { 'monitor' }) (L 'window.pc' 'This PC') $(if ($f.Windows) { "Windows $($f.Windows)" } else { "$($f.Model)" })
    if ($Small -and $null -ne $h) {
        foreach ($d in @($h.disks | Where-Object { $_ } | Sort-Object { -not $_.outside })) {
            $v = @($d.volumes | Where-Object { $_ -and $_.size } | Select-Object -First 1)
            $mark = Get-PlugMark $d
            $items += & $chip (Get-PartKey $d) $(if ($d.outside) { 'usb' } else { 'hard-drive' }) (Get-DiskName $d) $(if ($mark) { $mark } elseif ($v.Count -gt 0) { L 'window.live.free' '{free} free of {total}' @{ free = (Format-Size $v[0].free); total = (Format-Size $v[0].size) } } else { Format-Size $d.size })
        }
    }
    if (-not $Small) {
        $keep = $App.MiniRing; $App.MiniRing = 50; $first = $true
        foreach ($x in @($s | Select-Object -Last 3)) {
            $p = New-Object System.Windows.Controls.StackPanel; $p.Orientation = 'Horizontal'; $p.Margin = '0,0,20,0'
            if (-not $first) { $l = New-Object System.Windows.Shapes.Rectangle; $l.Width = 26; $l.Height = 1.5; $l.Fill = Get-Brush '#C3D0E2'; $l.Margin = '0,0,20,0'; $l.VerticalAlignment = 'Center'; [void]$p.Children.Add($l) }
            $first = $false
            [void]$p.Children.Add((New-RingDisc $x.Verdicts "$($x.Defects)"))
            $t = New-Object System.Windows.Controls.StackPanel; $t.VerticalAlignment = 'Center'; $t.Margin = '11,0,0,0'
            [void]$t.Children.Add((New-Text (Format-Day $x.At) '#56647A' 12.5)); [void]$t.Children.Add((New-Text (Get-DefectText $x.Defects) '#0F1E36' 13.5 'Semi')); [void]$p.Children.Add($t)
            $items += $p
        }
        $App.MiniRing = $keep
    }
    if ($null -ne $h) {
        $screens = @($h.screens | Where-Object { $_ })
        if ($screens.Count -gt 0) {
            $names = @(Get-ScreenName $screens)
            $items += if ($names.Count -eq 1) { & $chip 'screens' 'monitor' $names[0] (L 'window.live.screen' 'Screen') } else { & $chip 'screens' 'monitor' (L 'window.live.screen.count' '{count} screens' @{ count = $names.Count }) ($names -join ', ') }
        }
        $printers = @($h.printers | Where-Object { $_ })
        if ($printers.Count -eq 1) { $items += & $chip 'printers' 'printer' $printers[0].name $(if ($printers[0].default) { L 'window.live.printer.default' 'Default printer' } else { L 'window.live.printer' 'Printer' }) }
        elseif ($printers.Count -gt 1) { $items += & $chip 'printers' 'printer' (L 'window.live.printer.count' '{count} printers' @{ count = $printers.Count }) (@($printers | ForEach-Object { $_.name }) -join ', ') }
        foreach ($x in @($h.shares | Where-Object { $_ })) { $items += & $chip 'shares' 'network' "$($x.letter) $($x.path)" (L 'window.scene.share' 'Network drive') }
    }
    $ui.MoreButton.Measure((New-Object System.Windows.Size(400, 100))); $left = $Room - 44 - $ui.MoreButton.DesiredSize.Width - 18
    # What does not fit is counted: nothing is left out in silence.
    $in = 0
    foreach ($e in $items) {
        $e.Measure((New-Object System.Windows.Size(600, 76))); $left -= $e.DesiredSize.Width
        if ($left -lt $(if ($in + 1 -lt $items.Count) { 44 } else { 0 })) { break }
        [void]$ui.StripItems.Children.Add($e); $in++
    }
    if ($in -lt $items.Count) { $t = New-Text "+$($items.Count - $in)" '#1A4F8A' 14 'Semi'; $t.VerticalAlignment = 'Center'; $t.ToolTip = L 'window.list.more' 'And {count} more.' @{ count = ($items.Count - $in) }; [void]$ui.StripItems.Children.Add($t) }
}

function Show-Scene {
    # The PC opened in front of its parts, and what is plugged into it. Laid out
    # for 1372 x 874, drawn to fit; the words keep their size. Too small for
    # the words: the PC alone, and its drives in the bar below.
    param([object[]]$Fresh = @())
    $w = $ui.Stage.ActualWidth; $h = $ui.Scene.MinHeight
    if ($w -le 50 -or $h -le 50 -or $null -eq $App.State) { return }
    $back = $ui.SceneBack; $front = $ui.SceneFront; $rec = $App.Hardware; $App.Spot = @{}
    $held = Get-HeldPart; $pins = New-Object System.Windows.Controls.Canvas; $pins.IsHitTestVisible = $false   # above everything drawn
    $back.Children.Clear(); $front.Children.Clear()
    foreach ($k in @($App.Gauge.Keys | Where-Object { "$_" -like 's:*' })) { $App.Gauge.Remove($k) }
    $laptop = Test-Laptop; $pc = if ($laptop) { 'laptop' } else { 'desktop' }
    $k = [math]::Min([double]1.1, [math]::Min($w / 1372, ($h - 108) / 874)); $small = $k -lt 0.56
    $ui.Head.FontSize = [math]::Max([double]26, [math]::Min([double]46, 46 * $k))
    Invoke-Part 'bar' { Show-Strip -Room ($w - 56) -Small $small }; $lid = $(if ($laptop) { 'M225,10 231,6.5 586,211.5 586,461.5 580,465 225,260Z' } else { 'M227,11 234.8,6.5 589.9,211.5 589.9,461.5 582,466 227,261Z' })

    if ($small) {
        $ui.Titles.MaxWidth = [math]::Max(220, $w - 250); $ui.Head.FontSize = 26
        $ui.Titles.Measure((New-Object System.Windows.Size(($w - 32), 1000)))
        $top = [math]::Max(70, $ui.Titles.DesiredSize.Height + 6); $s = [math]::Min([double]0.8, [math]::Min(($w - 60) / 640, ($h - $top - 112) / 640))
        if ($s -lt 0.15) { $ui.Glass.Visibility = 'Collapsed'; return }
        $x = $w / 2 - 71 * $s; $y = $top + 290 * $s
        Add-Shade $back $x ($y + 225 * $s) (760 * $s) (300 * $s)
        [void](Add-Art $back $pc $x $y $s); $ui.Glass.Visibility = 'Visible'
        $ui.Glass.RenderTransform = Get-GlassTransform $x $y $s $laptop; Show-Glass $false
        Add-Spot $back 'pc' $lid (L 'window.pc' 'This PC') ($x + $art[$pc][0] * $s) ($y + $art[$pc][1] * $s) $s
        Add-Pin $pins (Get-PartPoint 'pc') ($x + 340 * $s) ($y - 74 * $s); [void]$front.Children.Add($pins)
        Set-HeldPart $held
        return
    }

    $dx = [math]::Max(0, ($w - 1372 * $k) / 2); $dy = [math]::Max(0, ($h - 108 - 874 * $k) / 2)
    $s = 0.88 * $k; $x = $dx + 596 * $k; $y = $dy + 288 * $k; $left = 32
    $ui.Titles.MaxWidth = [math]::Max(220, $x - $left - 22)
    $at = { param($a, $b, $c) $p = Get-Spot $a $b $c; @(($x + $p[0] * $s), ($y + $p[1] * $s)) }
    Add-Shade $back ($x + 48 * $k) ($y + 440 * $k) (860 * $k) (290 * $k)

    # Cables first, so that they come out from under the PC.
    $slot = @{ Left = $null; Right = $null; More = @() }; $read = $null -ne $rec -and $null -ne $rec.disks
    if ($read) { $slot = Get-DriveSlot $rec }
    $drives = @(); $lx = $dx + 266 * $k; $ly = $dy + 604 * $k; $rx = $dx + 980 * $k; $ry = $dy + 720 * $k
    foreach ($side in @('Left', 'Right')) {
        $d = $slot[$side]; $ox = if ($side -eq 'Left') { $lx } else { $rx }; $oy = if ($side -eq 'Left') { $ly } else { $ry }
        if ($null -eq $d) { continue }
        $new = $App.Plugged.ContainsKey((Get-DiskKey $d)); $kind = if ($d.size -and [double]$d.size -gt 260) { 'drive' } else { 'stick' }
        $color = if ($new) { '#14A37F' } else { '#1A6BBC' }
        if ($side -eq 'Left') {
            $p = & $at 0 190 5; $end = if ($kind -eq 'stick') { @(($ox + 108 * $k), ($oy + 58 * $k)) } else { @(($ox + 78 * $k), ($oy + 34 * $k)) }
            $path = @('M', $p[0], $p[1], 'C', ($p[0] - 60 * $k), ($p[1] + 50 * $k), ($end[0] + 50 * $k), ($end[1] + 14 * $k), $end[0], $end[1])
        } else {
            $p = & $at 410 60 5; $end = if ($kind -eq 'stick') { @(($ox + 108 * $k), ($oy + 58 * $k)) } else { @(($ox + 14 * $k), ($oy + 8 * $k)) }
            $path = @('M', $p[0], $p[1], 'C', ($p[0] + 110 * $k), ($p[1] + 80 * $k), ($end[0] + $(if ($kind -eq 'stick') { -6 } else { 80 }) * $k), ($end[1] - 140 * $k), $end[0], $end[1])
        }
        $line = @(Add-Cable $back $path $color $k)
        $drives += @{ Disk = $d; Kind = $kind; X = $ox; Y = $oy; New = $new; Side = $side; Cable = $line; Fresh = ($Fresh -contains $d) }
    }

    # The parts, then the PC above them.
    $first = -not $App.Drawn
    $inside = @(); if ($read) { $inside = @($rec.disks | Where-Object { $_ -and -not $_.outside } | Sort-Object { -not $_.system }) }
    if ($null -ne $rec) {
        $board = New-Object System.Windows.Controls.Canvas; [void]$back.Children.Add($board)
        [void](Add-Art $board 'board' $x $y $s)
        $guides = foreach ($q in @(@(0, 262), @(410, 262), @(410, 0))) { $a = & $at $q[0] $q[1] 0; $b = & $at $q[0] $q[1] -262; Add-Line $back (Format-Path @('M', $a[0], $a[1], 'L', $b[0], $b[1])) '#8FA3BC' 1 @(3, 5) }
        # Each part by itself: the one chosen comes up from the board.
        Add-BoardPart $board 'memory' 'memory' @(200, 352, 22, 74, 26) @(0, 0) (L 'window.live.memory.name' 'Memory')
        Add-BoardPart $board 'cpu' 'cpu' @(72, 154, 48, 110, 19) @(0, 0) (L 'window.live.processor' 'Processor') 'CPU' @(125, 79, 18.5, 15, '#43566F')
        # Every disk inside has its place, up to four: a PC has rarely more.
        for ($i = [math]::Min($inside.Count, $diskSlot.Count) - 1; $i -ge 0; $i--) {
            $d = $inside[$i]; $o = $diskSlot[$i]; $shape = if ("$($d.kind)" -match 'HDD') { 'hdd' } else { 'ssd' }; $word = if ("$($d.kind)" -match 'SSD|HDD') { $Matches[0] } else { '' }
            $box = if ($shape -eq 'hdd') { @(258, 358, 116, 170, 20) } else { @(238, 376, 122, 164, 15) }
            Add-BoardPart $board (Get-PartKey $d) $shape $box $o (Get-DiskName $d) $word $(if ($shape -eq 'hdd') { @(338, 150, 20, 11, '#FFFFFF') } else { @(277, 143, 15, 12, '#DCE7F5') })
        }
    }
    [void](Add-Art $back $pc $x $y $s)
    $ui.Glass.Visibility = 'Visible'; $ui.Glass.RenderTransform = Get-GlassTransform $x $y $s $laptop; Show-Glass ($s -ge 0.74)
    Add-Spot $back 'pc' $lid (L 'window.pc' 'This PC') ($x + $art[$pc][0] * $s) ($y + $art[$pc][1] * $s) $s
    Add-Pin $pins (Get-PartPoint 'pc') ($x + 340 * $s) ($y - 74 * $s)

    foreach ($d in $drives) {
        Add-Shade $front ($d.X + 20 * $k) ($d.Y + 76 * $k) (230 * $k) (74 * $k) '#0F2746' 0.24
        $parts = @(); if ($d.New) { $parts += Add-Art $front 'new' ($d.X - $(if ($d.Kind -eq 'stick') { 6 * $k } else { 0 })) $d.Y ($k * $(if ($d.Kind -eq 'stick') { 0.9 } else { 1 })) }
        $key = Get-PartKey $d.Disk
        # The one chosen stands larger, and a little higher.
        $kk = $k; $ex = $d.X; $ey = $d.Y; if ($App.Part -eq $key) { $kk = 1.16 * $k; $ex -= 5 * $k; $ey -= 16 * $k }
        $halo = @($parts); $parts += Add-Art $front $d.Kind $ex $ey $kk
        $b = $art[$d.Kind]; Add-Spot $front $key $(if ($d.Kind -eq 'stick') { 'M6.7,21 9,18 27,8 33,6.5 39,8.5 107,47.5 133,72 133,80 115,90 84,79.5 77,77.5 9.6,38.5 6.7,35.7Z' } else { 'M6.2,46 11,41 67,9 77,6 87,9 162,52 167,57 167,79 162,84 106,116 96,119 86,116 11,73 6.2,68Z' }) (Get-DiskName $d.Disk) ($ex + $b[0] * $kk) ($ey + $b[1] * $kk) $kk
        Add-Pin $pins (Get-PartPoint $key) ($ex + $(if ($d.Kind -eq 'stick') { 30 } else { 20 }) * $kk) ($ey + $(if ($d.Kind -eq 'stick') { 2 } else { 0 }) * $kk)
        if ($d.Disk.own -and $d.Kind -eq 'stick') { $p = Get-Spot 46 17 14.5; Add-TopText $front 'K' ($ex + $p[0] * $kk) ($ey + $p[1] * $kk) $kk 14 '#FFFFFF' }
        if ($d.Fresh) {
            foreach ($e in $d.Cable) { Start-Fade $e 250 500 }
            foreach ($e in $halo) { Start-Fade $e 600 500 }
            Start-Fade $parts[-1]; Start-Slide $parts[-1] (70 * $k) (40 * $k)
        }
    }
    if ($null -ne $rec -and $null -eq $slot.Right) { [void](Add-Art $front 'empty' $rx $ry $k) }

    # Names and figures, each tied to its part.
    $tag = New-Object System.Windows.Controls.Canvas; [void]$front.Children.Add($tag); [void]$front.Children.Add($pins)
    $rightX = $dx + 1072 * $k; $rightW = [math]::Min([double]230, $w - $rightX - 14); $leftW = [math]::Max(110, [math]::Min([double]220, $lx - $left - 40 * $k))
    $none = L 'window.fact.unknown' 'not read'; $broken = L 'window.fact.broken' 'could not be shown'
    $lead = {
        param($From, $To, $Bend, [string]$Key)
        $on = $Key -and $Key -eq $App.Part; if ($on) { $From = @($From[0], ($From[1] - $liftBy * $s)) }
        [void](Add-Line $tag (Format-Path @('M', $From[0], $From[1], 'L', $Bend, $To[1], 'L', $To[0], $To[1])) $(if ($on) { '#1A6BBC' } else { '#6F8CB0' }) $(if ($on) { 2.4 } else { 1.4 }))
        $c = New-Object System.Windows.Shapes.Ellipse; $c.Width = 9; $c.Height = 9; $c.Fill = Get-Brush '#FFFFFF'; $c.Stroke = Get-Brush '#1A6BBC'; $c.StrokeThickness = 2.5
        Add-At $tag $c ($From[0] - 4.5) ($From[1] - 4.5)
    }
    if ($null -ne $rec) {
        $cpuY = $dy + 484 * $k; $memY = $dy + 222 * $k
        # Nothing stands between this name and the bend of its line.
        $bend = $x - 226 * $k; $cpuW = [math]::Max($leftW, [math]::Min([double]260, $bend - $left - 24))
        $cpu = Invoke-Part 'processor in the drawing' {
            if ($null -ne $rec.processor) { New-Label -Title $rec.processor.name -Note (L 'window.live.cores' '{count} {count|core|cores}' @{ count = [int]$rec.processor.cores }) -Width $cpuW }
            else { New-Label -Title (L 'window.live.processor' 'Processor') -Note $none -Width $cpuW }
        } { New-Label -Title (L 'window.live.processor' 'Processor') -Note $broken -Width $cpuW }
        Add-Name $tag 'cpu' $cpu $left $cpuY
        $cpu.Measure((New-Object System.Windows.Size($cpuW, 200))); $long = [double]0
        foreach ($e in $cpu.Children) { $long = [math]::Max($long, [math]::Min($cpuW, $e.DesiredSize.Width)) }
        & $lead (& $at 100 92 (-262 + 18)) @([math]::Min($bend - 6, $left + $long + 12), ($cpuY + 24)) $bend 'cpu'
        $mem = Invoke-Part 'memory in the drawing' {
            if ($null -ne $rec.memory) {
                $a = @{ Title = (L 'window.live.memory' 'Memory, {size}' @{ size = (Format-Size $rec.memory.total) }); Width = $rightW }
                if ($null -ne $rec.memory.free) { $a.Gauge = 'memory'; $a.Free = $rec.memory.free; $a.Total = $rec.memory.total }
                New-Label @a
            } else { New-Label -Title (L 'window.live.memory.name' 'Memory') -Note $none -Width $rightW }
        } { New-Label -Title (L 'window.live.memory.name' 'Memory') -Note $broken -Width $rightW }
        Add-Name $tag 'memory' $mem $rightX $memY
        & $lead (& $at 258 50 (-262 + 28)) @(($rightX - 12), ($memY + 10)) ($rightX - 40 * $k) 'memory'
        # Every volume inside, as many as there is room for; the others by letter.
        $diskY = [math]::Max($dy + 330 * $k, $memY + $mem.DesiredSize.Height + 14); $y2 = $diskY; $end = $ry - 15 * $k; $short = 0
        $todo = @($inside | ForEach-Object { $d = $_; $n = @($d.volumes | Where-Object { $_ }); if ($n.Count -eq 0) { @{ Disk = $d; Volume = $null } } else { foreach ($q in $n) { @{ Disk = $d; Volume = $q } } } })
        $todo = @($todo | Sort-Object { [array]::IndexOf($inside, $_.Disk) }, { -not ($_.Volume -and $_.Volume.system) }, { -not ($_.Volume -and $_.Volume.size) }); $tied = @()
        for ($i = 0; $i -lt [math]::Max(1, $todo.Count); $i++) {
            $make = {
                param([int]$From, [int]$Short)
                $below = @($todo | Select-Object -Skip ($From + 1) | ForEach-Object { if ($_.Volume) { $_.Volume } else { Get-DiskName $_.Disk } })
                Invoke-Part 'disk in the drawing' {
                    if ($todo.Count -eq 0) { New-Label -Title (L 'window.live.disks' 'Disks') -Note $none -Width $rightW }
                    elseif ($null -eq $todo[$From].Volume) { New-DiskLabel $todo[$From].Disk $rightW -Below $below }
                    else { New-DiskLabel $todo[$From].Disk $rightW -Volume $todo[$From].Volume -Below $below -Short $Short }
                } { New-Label -Title (L 'window.live.disks' 'Disks') -Note $broken -Width $rightW }
            }
            # In full, or without the model, or the name and the space only, or a
            # letter on the line before: what fits above the drive at the foot of the drawing.
            $size = { param($e) $e.Measure((New-Object System.Windows.Size($rightW, 400))); $e.DesiredSize.Height }
            $disk = & $make $i $short; $tall = & $size $disk
            if (($i + 1) -lt $todo.Count) {
                $bare = $tall - 22; $fits = $false
                foreach ($short in @(0, 1, 2)) { if (($y2 + $bare + 12 + (& $size (& $make ($i + 1) $short))) -le $end) { $fits = $true; break } }
                if ($fits) { $disk.Children.RemoveAt($disk.Children.Count - 1); $tall = $bare }
            } else { $fits = $false }
            $key = if ($todo.Count -gt 0) { Get-PartKey $todo[$i].Disk } else { '' }
            Add-Name $tag $key $disk $rightX $y2
            # A line from each disk to the first of its volumes.
            $n = if ($todo.Count -gt 0) { [array]::IndexOf($inside, $todo[$i].Disk) } else { 0 }
            if ($tied -notcontains $n -and $n -lt $diskSlot.Count) {
                $tied += $n; $o = $diskSlot[$n]
                & $lead (& $at $(if ($n -eq 0) { 356 } else { 366 + $o[0] }) $(if ($n -eq 0) { 143 } else { 130 + $o[1] }) (-262 + 14)) @(($rightX - 12), ($y2 + 10)) ($rightX - (28 - 9 * $n) * $k) $key
            }
            $y2 += $tall + 12
            if (-not $fits) { break }
        }
        foreach ($d in $drives) {
            Invoke-Part 'drive in the drawing' {
                $key = Get-PartKey $d.Disk; if ($d.Side -eq 'Left') { Add-Name $tag $key (New-DiskLabel $d.Disk $leftW -Mark (Get-PlugMark $d.Disk)) $left ($dy + 596 * $k) }
                else { $rw = [math]::Min([double]230, $w - $rx - 120 * $k - 14); Add-Name $tag $key (New-DiskLabel $d.Disk $rw -Mark (Get-PlugMark $d.Disk) -Below $slot.More) ($rx + 122 * $k) ($ry - 14 * $k) }
            }
        }
        if ($null -eq $slot.Right) {
            $t = New-Text $(if ($read) { L 'window.scene.empty' 'Plug in a drive: it appears here' } else { L 'window.scene.unread' 'External drives: not read' }) '#56647A' 13
            $t.Width = [math]::Min([double]170, $w - $rx - 120 * $k - 14); Add-At $tag $t ($rx + 118 * $k) ($ry + 18 * $k)
        }
    }
    if ($first -and $null -ne $rec) {
        # Once, when the window opens: the parts come out of the PC.
        $App.Drawn = $true
        Start-Slide $board 0 (-262 * $s) 900; Start-Fade $tag 800 500; Start-Fade $pins 1100 400
        foreach ($g in $guides) { Start-Fade $g 700 }
    }
    $App.Lift = ''; Set-HeldPart $held
}

function Show-Todo {
    # In the panel: what to do on this PC, the most urgent first. Defects, disks
    # and changes stand in one list. Each line: what, why, and where it leads.
    $held = ''
    if ($ui.Todo.IsKeyboardFocusWithin) { $f = [System.Windows.Input.Keyboard]::FocusedElement; if ($null -ne $f) { $held = "$($f.Tag)" } }
    $ui.Todo.Children.Clear()
    if ($App.BusyTool) { return }
    $all = @($App.Advice)
    $s = @($App.State.Scans); $diff = Get-WindowDifference -Scans $s
    if ($diff.Fixed.Count -gt 0) { [void]$ui.Todo.Children.Add((New-Text (L 'window.todo.fixed' 'Corrected since {date}: {rules}.' @{ date = (Format-Day $s[-2].At); rules = (@($diff.Fixed | ForEach-Object { "R$_" }) -join ', ') }) '#7FE3C2' 13.5 'Medium' '0,0,0,12')) }
    if ($all.Count -gt 0) { [void]$ui.Todo.Children.Add((New-Text (L 'window.todo.title' 'To do, in this order') '#A9C1E2' 13 'Semi' '0,0,0,8')) }
    $ui.Hero.Measure((New-Object System.Windows.Size($ui.PanelColumn.Width.Value, 4000)))
    $left = $ui.Scene.MinHeight - $ui.Hero.DesiredSize.Height - 40; $wide = $ui.PanelColumn.Width.Value - 64; $i = 0
    foreach ($x in $all) {
        $i++; $b = New-AdviceRow $x
        $b.Measure((New-Object System.Windows.Size($wide, 1000))); $left -= $b.DesiredSize.Height
        # The first two always; then as many as the first screen holds.
        if (-not $App.AllAdvice -and $i -gt 2 -and $left -lt 0) { $i--; break }
        [void]$ui.Todo.Children.Add($b)
    }
    if ($i -lt $all.Count -or $App.AllAdvice) {
        $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('LinkOnDark'); $b.Tag = 'advice'; $b.HorizontalAlignment = 'Left'; $b.Margin = '41,10,0,0'
        $b.Content = if ($App.AllAdvice) { L 'window.todo.less' 'Show fewer' } else { L 'window.todo.more' 'Show {count} more' @{ count = ($all.Count - $i) } }
        [void]$ui.Todo.Children.Add($b)
    }
    if ($s.Count -eq 0 -and $left -gt 190) { [void]$ui.Todo.Children.Add((New-Promise)) }
    if ($held) { foreach ($b in $ui.Todo.Children) { if ($b -is [System.Windows.Controls.Button] -and "$($b.Tag)" -eq $held) { [void]$b.Focus(); break } } }
}

# ============================================================
# CORRECT: ONE DEFECT, BEFORE AND AFTER
# ============================================================
function Get-Measure {
    # What the report says about the correction of a rule, in the language shown.
    param([int]$Rule)
    $base = "report.anssi.measures.R$Rule.defect"
    # A text that does not exist comes back as its own key.
    $get = { param($k) $t = Get-LocaleString -Key "$base.$k" -Default ''; if ($t -eq "$base.$k") { '' } else { $t } }
    $m = @{
        Title = (& $get 'card.t'); Before = (& $get 'card.b'); Risk = (& $get 'card.bt'); After = (& $get 'card.g'); Gain = (& $get 'card.gt')
        Act = (& $get 'act'); Time = (& $get 'eff'); Who = (& $get 'who'); Check = (& $get 'chk'); Care = (& $get 'pre'); Undo = (& $get 'card.rev')
    }
    # A few rules have no such card in the report: their name stands for it.
    if (-not $m.Title) { $m.Title = L 'window.fix.one' 'Correct rule {number}' @{ number = $Rule } }
    if (-not $m.Before) { $m.Before = Get-RuleName $Rule }
    if (-not $m.Risk) { $m.Risk = $m.Before }
    if (-not $m.After) { $m.After = L 'window.fix.after.default' 'The rule is verified' }
    return $m
}

function Get-Proof {
    # What a technician sees once it is corrected, without the command the report
    # asks them to run. Empty: the sentence of the report already says it.
    param([int]$Rule)
    switch ($Rule) {
        8  { return (L 'window.fix.proof.r8' 'The Guest account is disabled.') }
        9  { return (L 'window.fix.proof.r9' 'No share is open to "Everyone" any more.') }
        10 { return (L 'window.fix.proof.r10' 'A password needs 12 characters, and the account locks after 10 failures.') }
        11 { return (L 'window.fix.proof.r11' 'After a restart, LSA protection is on.') }
        17 { return (L 'window.fix.proof.r17' 'The firewall is on for the three kinds of network: domain, private and public.') }
        21 { return (L 'window.fix.proof.r21' 'The old protocols found by the scan are off.') }
        31 { return (L 'window.fix.proof.r31' 'BitLocker protects every volume.') }
        36 { return (L 'window.fix.proof.r36' 'Windows keeps a trace of every sign-in, accepted or refused.') }
    }
    return ''
}
function Get-Return {
    # How to go back. AutoFix keeps the previous state and key U puts it back,
    # except for what Invoke-AutoFix.ps1 marks NoUndo: the stored password of
    # SEC-006 and the antivirus of SEC-003. By hand, the report says it.
    param([int]$Rule, [bool]$Auto, [string]$Said)
    if (-not $Auto) { if (@(14, 17, 34) -contains $Rule) { return '' }; return $Said }
    switch ($Rule) {
        11 { return (L 'window.fix.undo.lock' 'Undo AutoFix (U), unless the PC firmware locked it') }
        12 { return (L 'window.fix.undo.none' 'None: the stored password is erased') }
        14 { return (L 'window.fix.undo.half' 'Undo AutoFix (U) for the firewall. The antivirus stays on') }
    }
    return (L 'window.fix.undo.key' 'Undo AutoFix (U)')
}
function Get-DefectRule {
    # The rules in defect at the last scan. Empty: there is nothing to correct.
    if ($null -eq $App.State -or @($App.State.Scans).Count -eq 0) { return @() }
    return @(@($App.State.Scans)[-1].Corrections | ForEach-Object { $_.Rule })
}

function Add-Case {
    # One PC and the state of one rule: in defect in red, corrected in green.
    param($Canvas, [double]$X, [double]$Y, [double]$Scale, [int]$Rule, [bool]$Good, [bool]$Laptop)
    $c = if ($Good) { '#14A37F' } else { '#E5484D' }
    Add-Shade $Canvas ($X + 64 * $Scale) ($Y + 170 * $Scale) (860 * $Scale) (430 * $Scale) $c 0.20
    if ($Rule -eq 17) {
        [void](Add-Art $Canvas 'wall' $X $Y $Scale)
    }
    if ($Rule -eq 15) {
        # The USB stick, and the cable it would act through.
        $p = Get-Spot 0 200 5; $q = @(($X - 300 * $Scale), ($Y + 250 * $Scale))
        $d = @('M', ($X + $p[0] * $Scale), ($Y + $p[1] * $Scale), 'C', ($X + ($p[0] - 40) * $Scale), ($Y + ($p[1] + 90) * $Scale), ($q[0] + 190 * $Scale), ($q[1] + 90 * $Scale), ($q[0] + 134 * $Scale), ($q[1] + 73 * $Scale))
        [void](Add-Cable $Canvas $d $(if ($Good) { '#8FA3BC' } else { $c }) ($Scale * 1.6))
        [void](Add-Art $Canvas 'stick' $q[0] $q[1] ($Scale * 1.25))
    }
    [void](Add-Art $Canvas $(if ($Laptop) { 'laptop' } else { 'desktop' }) $X $Y $Scale)
    $names = if ($ruleIcon.ContainsKey($Rule)) { $ruleIcon[$Rule] } else { @('triangle-alert', 'shield-check') }
    $g = New-Object System.Windows.Controls.Grid; $g.Width = 410; $g.Height = 250; $g.IsHitTestVisible = $false
    $i = New-Icon $names[[int]$Good] $(if ($Good) { '#57D9B0' } else { '#FF8A82' }) 132; $i.HorizontalAlignment = 'Center'; [void]$g.Children.Add($i)
    # A tick or a cross: the colour is not the only sign.
    $b = New-Object System.Windows.Controls.Border; $b.Width = 46; $b.Height = 46; $b.CornerRadius = 23; $b.Background = Get-Brush $c; $b.HorizontalAlignment = 'Right'; $b.VerticalAlignment = 'Top'; $b.Margin = '0,26,28,0'
    if ($Good) {
        $t = New-Object System.Windows.Shapes.Path; $t.Data = [System.Windows.Media.Geometry]::Parse('M0 9 7 16 21 2'); $t.Stroke = Get-Brush '#FFFFFF'; $t.StrokeThickness = 4
        $t.StrokeStartLineCap = 'Round'; $t.StrokeEndLineCap = 'Round'; $t.StrokeLineJoin = 'Round'; $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $b.Child = $t
    } else { $b.Child = New-Icon 'x' '#FFFFFF' 34 }
    [void]$g.Children.Add($b)
    $g.RenderTransform = Get-GlassTransform $X $Y $Scale $Laptop; [void]$Canvas.Children.Add($g)
    if ($Rule -eq 17) {
        if ($Good) { [void](Add-Art $Canvas 'wall-closed' $X $Y $Scale) }
        else { [void](Add-Art $Canvas 'wall-open' $X $Y $Scale); [void](Add-Art $Canvas 'arrows' $X $Y $Scale) }
    }
}

function Show-FixScene {
    # The chosen defect: the PC as the scan found it, and as it will be.
    $w = $ui.Stage.ActualWidth; $h = $ui.Scene.MinHeight
    $all = @(Get-DefectRule)
    if ($w -le 50 -or $h -le 50 -or $all.Count -eq 0) { return }
    if ($all -notcontains $App.Rule) { $App.Rule = $all[0] }
    $n = [int]$App.Rule; $m = Get-Measure $n; $at = [array]::IndexOf($all, $n)
    $found = Get-SaidText (@(@($App.State.Scans)[-1].Corrections | Where-Object { $_.Rule -eq $n })[0].Detail)

    # In words.
    $ui.FixTitles.Children.Clear()
    $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'
    $chip = New-Object System.Windows.Controls.Border; $chip.Background = Get-Brush '#D93A40'; $chip.CornerRadius = 7; $chip.Padding = '10,3'; $chip.Margin = '0,0,12,0'; $chip.Child = New-Text "R$n" '#FFFFFF' 14 'Semi'
    $place = New-Text (L 'window.fix.place' 'Defect {at} of {count}' @{ at = ($at + 1); count = $all.Count }) '#56647A' 14.5; $place.VerticalAlignment = 'Center'
    [void]$row.Children.Add($chip); [void]$row.Children.Add($place); [void]$ui.FixTitles.Children.Add($row)
    $title = New-Text "$($m.Before.TrimEnd('.'))." '#0F1E36' ([math]::Max([double]26, [math]::Min([double]42, $w / 30))) 'Semi' '0,10,0,0'
    [System.Windows.Automation.AutomationProperties]::SetLiveSetting($title, 'Polite'); [void]$ui.FixTitles.Children.Add($title)
    if ($found) { $t = New-Text $found '#3B4A60' 16 'Body' '0,9,0,0'; $t.LineHeight = 23; $t.MaxWidth = 900; $t.HorizontalAlignment = 'Left'; [void]$ui.FixTitles.Children.Add($t) }
    $ui.FixTitles.Measure((New-Object System.Windows.Size($w, 1000)))

    # In a picture, between the words and the other defects.
    $top = $ui.FixTitles.DesiredSize.Height + 6; $foot = $h - 102; $c = $ui.FixArt; $c.Children.Clear()
    $laptop = Test-Laptop
    $half = $w / 2; $capW = [math]::Min([double]360, $half - 50)
    $caps = foreach ($good in @($false, $true)) {
        $s = New-Object System.Windows.Controls.StackPanel; $s.Width = $capW
        $color = if ($good) { '#0B6B52' } else { '#B3261E' }
        [void]$s.Children.Add((New-Text $(if ($good) { L 'window.fix.then' 'After the correction' } else { L 'window.fix.now' 'At the last scan' }) $color 13.5 'Semi' -Center))
        [void]$s.Children.Add((New-Text $(if ($good) { $m.After } else { $m.Risk }) '#0F1E36' 16 'Semi' '0,2,0,0' -Center))
        if ($good -and $m.Gain) { [void]$s.Children.Add((New-Text $m.Gain '#56647A' 13.5 'Body' '0,2,0,0' -Center)) }
        $s.Measure((New-Object System.Windows.Size($capW, 400))); $s
    }
    $capH = [math]::Max($caps[0].DesiredSize.Height, $caps[1].DesiredSize.Height)
    $room = $foot - $top - $capH - 18
    # Box of the drawing around its origin: with its walls, with its stick, or alone.
    $box = if ($n -eq 17) { @(-365, -271, 848, 690) } elseif ($n -eq 15) { @(-345, -271, 730, 650) } else { @(-225, -271, 593, 650) }
    $scale = [math]::Min([double]0.95, [math]::Min(($half - 36) / $box[2], $room / $box[3]))
    if ($scale -gt 0.16) {
        $y = $top + ($room - $box[3] * $scale) / 2 - $box[1] * $scale
        for ($i = 0; $i -lt 2; $i++) { Add-Case $c ($half * ($i + 0.5) - ($box[0] + $box[2] / 2) * $scale) $y $scale $n ([bool]$i) $laptop }
        $disc = New-Object System.Windows.Controls.Border; $disc.Width = 44; $disc.Height = 44; $disc.CornerRadius = 22; $disc.Background = Get-Brush '#FFFFFF'
        $disc.Effect = New-Object System.Windows.Media.Effects.DropShadowEffect -Property @{ BlurRadius = 16; ShadowDepth = 3; Direction = 270; Opacity = 0.18; Color = (Get-Brush '#173658').Color }
        $disc.Child = New-Icon 'arrow-right' '#1A6BBC' 22; Add-At $c $disc ($half - 22) ($top + $room / 2 - 22)
    }
    for ($i = 0; $i -lt 2; $i++) { Add-At $c $caps[$i] ($half * ($i + 0.5) - $capW / 2) ($foot - $capH - 6) }

    # The other defects. When they do not all fit: those around this one.
    $g = $ui.FixTabs; $g.Children.Clear(); $g.ColumnDefinitions.Clear()
    $fit = [int][math]::Max(1, [math]::Min($all.Count, [math]::Floor(($w - 56) / 225)))
    $cut = $fit -lt $all.Count
    if ($cut) { $fit = [int][math]::Max(1, [math]::Floor(($w - 56 - 108) / 225)) }
    $from = [math]::Max(0, [math]::Min($all.Count - $fit, $at - [math]::Floor($fit / 2)))
    $cells = @(); $add = { param($Rule, $Child, $Width, $Name, $On)
        $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Tab'); $b.Tag = "rule:$Rule"; $b.Content = $Child; $b.Margin = '5,0'
        if ($On) { $b.BorderBrush = Get-Brush '#1A6BBC' }
        [System.Windows.Automation.AutomationProperties]::SetName($b, $Name)
        if ($On) { [System.Windows.Automation.AutomationProperties]::SetItemStatus($b, (L 'window.fix.current' 'shown')) }
        $d = New-Object System.Windows.Controls.ColumnDefinition; $d.Width = Get-Length $Width; $g.ColumnDefinitions.Add($d)
        [System.Windows.Controls.Grid]::SetColumn($b, $g.ColumnDefinitions.Count - 1); [void]$g.Children.Add($b) }
    if ($cut) { $i = New-Icon 'chevron-left' '#1A6BBC' 20; $i.HorizontalAlignment = 'Center'; & $add $all[($at - 1 + $all.Count) % $all.Count] $i '54' (L 'window.fix.previous' 'Previous defect') $false }
    foreach ($r in @($all | Select-Object -Skip $from -First $fit)) {
        $d = New-Object System.Windows.Controls.DockPanel; $on = $r -eq $n; $name = (Get-Measure $r).Before
        $k = New-Text "R$r" '#B3261E' 14.5 'Semi' '0,0,11,0'; $k.VerticalAlignment = 'Center'; [void]$d.Children.Add($k)
        $t = New-Text $name '#0F1E36' 13 $(if ($on) { 'Semi' } else { 'Body' }); $t.MaxHeight = 36; $t.TextTrimming = 'CharacterEllipsis'; $t.ToolTip = $name; $t.VerticalAlignment = 'Center'; [void]$d.Children.Add($t)
        & $add $r $d '1*' "R$r. $name" $on
    }
    if ($cut) { $i = New-Icon 'chevron-right' '#1A6BBC' 20; $i.HorizontalAlignment = 'Center'; & $add $all[($at + 1) % $all.Count] $i '54' (L 'window.fix.next' 'Next defect') $false }
    Show-FixPanel $n $m
}

function Show-FixPanel {
    # The tool that corrects it, how, and what proves it.
    param([int]$Rule, $Measure)
    $p = $ui.FixPanel; $p.Children.Clear(); $m = $Measure; $c = Get-Correction
    $fix = @($c.Auto | Where-Object { $_.Rule -eq $Rule }); $card = $c.Cards.ContainsKey($Rule)
    $report = @($App.State.Files | Where-Object { $_.Kind -eq 'pdf' -or $_.Kind -eq 'html' })
    [void]$p.Children.Add((New-Text (L 'window.fix.kicker' 'The correction') '#8FC0F7' 14 'Semi'))
    [void]$p.Children.Add((New-Text "$($m.Title.TrimEnd('.'))." '#FFFFFF' 29 'Semi' '0,7,0,18'))
    $go = if ($fix.Count -gt 0) { @('tool:A', (L 'window.fix.go.auto' 'Correct with AutoFix')) } elseif ($card) { @("guide:$Rule", (L 'window.fix.go.guide' 'Open its command card')) }
        elseif ($report.Count -gt 0) { @("open:$($report[0].Path)", (L 'window.fix.go.report' 'Open the report')) } else { @('page:prove', (L 'window.next.report.button' 'See the files')) }
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Hero'); $b.Tag = $go[0]; $b.HorizontalContentAlignment = 'Stretch'; $b.Padding = '20,14'; $b.Margin = '0,0,0,24'
    [System.Windows.Automation.AutomationProperties]::SetName($b, $go[1])
    $d = New-Object System.Windows.Controls.DockPanel; $i = New-Icon 'arrow-right' '#0F1E36' 19; [System.Windows.Controls.DockPanel]::SetDock($i, 'Right'); [void]$d.Children.Add($i)
    [void]$d.Children.Add((New-Text $go[1] '#0F1E36' 15 'Semi')); $b.Content = $d; [void]$p.Children.Add($b)
    $how = if ($fix.Count -gt 0) { L 'window.fix.step.auto' 'In AutoFix, choose {ids}. It asks before each change: without your yes, nothing changes.' @{ ids = ($fix[0].Fixes -join ', ') } }
        elseif ($card) { (L 'window.fix.step.guide' 'AutoFix has no correction here. The command guide gives the commands, one after the other.') + " $($m.Act)" }
        else { "$($m.Act)" }
    $seen = Get-Proof $Rule; if (-not $seen) { $seen = $m.Check }
    $back = Get-Return -Rule $Rule -Auto ($fix.Count -gt 0) -Said $m.Undo
    $check = (@($seen, (L 'window.fix.step.scan' 'Only a new scan confirms the correction.')) | Where-Object { $_ }) -join ' '
    $steps = @(
        @($(if ($fix.Count -gt 0) { L 'window.fix.step.agree' 'Agree' } else { L 'window.fix.step.do' 'Correct' }), $how),
        @((L 'window.prove.head' 'Prove'), $check))
    for ($i = 0; $i -lt 2; $i++) {
        $g = New-Object System.Windows.Controls.Grid
        foreach ($x in @('32', '1*')) { $d = New-Object System.Windows.Controls.ColumnDefinition; $d.Width = Get-Length $x; $g.ColumnDefinitions.Add($d) }
        if ($i -lt 1) { $l = New-Object System.Windows.Shapes.Rectangle; $l.Width = 2; $l.Fill = Get-Brush '#33558A'; $l.Margin = '0,32,0,0'; $l.HorizontalAlignment = 'Center'; [void]$g.Children.Add($l) }
        $b = New-Object System.Windows.Controls.Border; $b.Width = 32; $b.Height = 32; $b.CornerRadius = 16; $b.BorderBrush = Get-Brush '#5BA4F0'; $b.BorderThickness = 2; $b.VerticalAlignment = 'Top'
        $t = New-Text "$($i + 1)" '#FFFFFF' 14 'Semi' -Center; $t.VerticalAlignment = 'Center'; $b.Child = $t; [void]$g.Children.Add($b)
        $s = New-Object System.Windows.Controls.StackPanel; $s.Margin = '14,5,0,18'; [System.Windows.Controls.Grid]::SetColumn($s, 1)
        $text = New-Text $steps[$i][1] '#C5D5EA' 14 'Body' '0,3,0,0'; $text.LineHeight = 20.5
        [void]$s.Children.Add((New-Text $steps[$i][0] '#FFFFFF' 15.5 'Semi')); [void]$s.Children.Add($text); [void]$g.Children.Add($s)
        [void]$p.Children.Add($g)
    }
    $facts = New-Object System.Windows.Controls.WrapPanel; $facts.Margin = '0,2,0,18'
    foreach ($x in @(@((L 'window.fix.time' 'Time'), $m.Time), @((L 'window.fix.who' 'By'), $m.Who), @((L 'window.fix.undo' 'Undo'), $back))) {
        if (-not $x[1]) { continue }
        $s = New-Object System.Windows.Controls.StackPanel; $s.Margin = '0,0,26,6'
        [void]$s.Children.Add((New-Text $x[0] '#A9C1E2' 13)); [void]$s.Children.Add((New-Text $x[1] '#FFFFFF' 15 'Semi' '0,1,0,0')); [void]$facts.Children.Add($s)
    }
    [void]$p.Children.Add($facts)
    if ($m.Care) { $t = New-Text $m.Care '#C5D5EA' 13.5 'Body' '0,18,0,0'; $t.LineHeight = 20; [void]$p.Children.Add($t) }
    $l = New-Object System.Windows.Controls.Button; $l.Style = $win.FindResource('LinkOnDark'); $l.Tag = 'down'; $l.Content = L 'window.fix.all' 'All corrections and tools'; $l.HorizontalAlignment = 'Left'; $l.Margin = '6,16,0,0'
    [void]$p.Children.Add($l)
}
