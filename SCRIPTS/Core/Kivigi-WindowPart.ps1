#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - The parts of this PC in the window: the one chosen in the drawing,
    what it is, how it is, and what to do about it.
.DESCRIPTION
    Dot-sourced by Kivigi-Window.ps1, whose variables and helpers it uses.

    A part has a key: pc, cpu, memory, screens, printers, shares, or for a disk
    its first letter ("C:"), or its model when it has none ("#Model"). The tag
    "part:<key>" opens it, from the drawing, the bar or the list.
#>

$partName = @('pc', 'cpu', 'memory', 'screens', 'printers', 'shares')
# Where the disks inside stand on the board, from the place of the first one.
$diskSlot = @(@(0, 0), @(0, 62), @(-148, 62), @(-148, 0))
# How far the chosen part comes up from the board.
$liftBy = 30

function Get-PartKey {
    param($Disk)
    $v = @($Disk.volumes | Where-Object { $_ -and $_.letter })
    if ($v.Count -gt 0) { return "$($v[0].letter)" }
    return "#$($Disk.model)"
}

function Get-PartDisk {
    # The disk of a key. Any of its letters will do.
    param([string]$Key)
    return @($App.Hardware.disks | Where-Object { $_ -and ((Get-PartKey $_) -eq $Key -or @($_.volumes | Where-Object { $_ -and $_.letter -eq $Key }).Count -gt 0) })[0]
}

# ============================================================
# WHAT TO DO, AND WHERE
# ============================================================
function Update-Advice {
    # One numbered list for the panel, the drawing and the parts.
    $App.Advice = @()
    if ($App.BusyTool -or $null -eq $App.State) { return }
    $here = @($App.Hardware.disks | Where-Object { $_ -and $App.Plugged.ContainsKey((Get-DiskKey $_)) } | ForEach-Object { $_.volumes } | Where-Object { $_ } | ForEach-Object { $_.letter })
    $i = 0
    $App.Advice = @(foreach ($x in @(Get-WindowAdvice -Scans $App.State.Scans -Now $App.Hardware -Before $App.State.Hardware -Records $App.State.Records -Plugged $here)) {
        $i++
        # A setting of Windows belongs to the PC. A disk that left has no place.
        $key = if ($x.Kind -eq 'removed') { '' } elseif ($null -ne $x.Disk) { Get-PartKey $x.Disk } else { 'pc' }
        $x | Add-Member -NotePropertyName 'Number' -NotePropertyValue $i -Force
        $x | Add-Member -NotePropertyName 'Part' -NotePropertyValue $key -Force
        $x
    })
}

function Get-PartPoint {
    # The lines of the list about one part, or about one volume of it.
    param([string]$Key, $Volume)
    return @($App.Advice | Where-Object { $_.Part -eq $Key -and ($null -eq $Volume -or $null -eq $_.Volume -or $_.Volume.letter -eq $Volume.letter) })
}

function Get-PointColor {
    param($Point)
    if ($Point.Rank -lt 40) { return '#D93A40' }
    if ($Point.Rank -lt 70) { return '#9A5B00' }
    return '#2F6DB3'
}

function New-Badge {
    # The number of a line of the list, the same wherever it stands.
    param($Point, [double]$Size = 28)
    $r = New-Object System.Windows.Controls.Border
    $r.Width = $Size; $r.Height = $Size; $r.CornerRadius = $Size / 2; $r.Background = Get-Brush (Get-PointColor $Point)
    $c = New-Text "$($Point.Number)" '#FFFFFF' ($Size / 2) 'Semi' -Center; $c.VerticalAlignment = 'Center'; $r.Child = $c
    return $r
}

function New-BadgeRow {
    # Up to three numbers side by side; beyond, how many more.
    param([object[]]$Point, [double]$Size, [double]$Edge = 0)
    $n = @($Point | Where-Object { $_ }); $s = New-Object System.Windows.Controls.StackPanel; $s.Orientation = 'Horizontal'; $s.VerticalAlignment = 'Center'
    $add = { param($Child) $r = New-Object System.Windows.Controls.Border; $r.CornerRadius = $Size / 2 + $Edge; $r.Padding = "$([int]$Edge)"; $r.Margin = $(if ($Edge) { '-1,0' } else { '0,0,2,0' }); if ($Edge) { $r.Background = Get-Brush '#FFFFFF' }; $r.Child = $Child; [void]$s.Children.Add($r) }
    foreach ($one in @($n | Select-Object -First $(if ($n.Count -gt 3) { 2 } else { 3 }))) { & $add (New-Badge $one $Size) }
    if ($n.Count -gt 3) {
        $b = New-Object System.Windows.Controls.Border; $b.Width = $Size * 1.25; $b.Height = $Size; $b.CornerRadius = $Size / 2; $b.Background = Get-Brush '#3B4A60'
        $t = New-Text "+$($n.Count - 2)" '#FFFFFF' ($Size / 2) 'Semi' -Center; $t.VerticalAlignment = 'Center'; $b.Child = $t; & $add $b
    }
    return $s
}

function New-AdviceRow {
    # One line: what, why, and where it leads. Under the mouse or the keyboard,
    # its part lights up in the drawing.
    param($Advice)
    $t = Get-AdviceText $Advice
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('RowOnDark'); $b.Tag = $t.Go
    # Nothing to open: read, not pressed.
    if (-not $t.Go) { $b.Focusable = $false; $b.Cursor = [System.Windows.Input.Cursors]::Arrow }
    [System.Windows.Automation.AutomationProperties]::SetName($b, "$($Advice.Number). $($t.Title). $($t.Why) $($t.Action)")
    Add-Glow $b $Advice.Part
    $d = New-Object System.Windows.Controls.DockPanel
    $r = New-Badge $Advice; $r.Margin = '0,1,13,0'; $r.VerticalAlignment = 'Top'
    $p = New-Object System.Windows.Controls.StackPanel
    [void]$p.Children.Add((New-Text $t.Title '#FFFFFF' 14.5 'Semi')); [void]$p.Children.Add((New-Text $t.Why '#C5D5EA' 13 'Body' '0,3,0,0'))
    if ($t.Action) { [void]$p.Children.Add((New-Text $t.Action $(if ($t.Go) { '#8FC4FF' } else { '#A9C1E2' }) 13 'Semi' '0,4,0,0')) }
    [void]$d.Children.Add($r)
    if ($t.Go) { $k = New-Icon 'chevron-right' '#8FB0DA' 16; $k.Margin = '8,0,0,0'; [System.Windows.Controls.DockPanel]::SetDock($k, 'Right'); [void]$d.Children.Add($k) }
    [void]$d.Children.Add($p); $b.Content = $d
    return $b
}

# ============================================================
# A PART IN THE DRAWING
# ============================================================
function Set-Glow {
    # Lights a part up, and its name. The chosen one stays lit.
    param([string]$Key, [bool]$On)
    $x = $App.Spot[$Key]; if (-not $Key -or $null -eq $x) { return }
    $chosen = $Key -eq $App.Part
    foreach ($p in $x.Shape) {
        $p.Stroke = Get-Brush $(if ($chosen -or $On) { '#3D9BFF' } else { '#00FFFFFF' })
        $p.Fill = Get-Brush $(if ($On -and -not $chosen) { '#333D9BFF' } else { '#01FFFFFF' })
    }
    foreach ($b in $x.Name) {
        $b.Background = Get-Brush $(if ($chosen -or $On) { '#FFFFFF' } else { '#00FFFFFF' })
        $b.BorderBrush = Get-Brush $(if ($chosen) { '#1A6BBC' } else { '#00FFFFFF' })
    }
}

function Add-Glow {
    param($Element, [string]$Key)
    if (-not $Key) { return }
    $Element.Uid = $Key
    $Element.Add_MouseEnter({ Set-Glow "$($this.Uid)" $true }); $Element.Add_MouseLeave({ Set-Glow "$($this.Uid)" $false })
    $Element.Add_GotKeyboardFocus({ Set-Glow "$($this.Uid)" $true }); $Element.Add_LostKeyboardFocus({ Set-Glow "$($this.Uid)" $false })
}

function Get-PartSpot { param([string]$Key) if ($null -eq $App.Spot[$Key]) { $App.Spot[$Key] = @{ Shape = New-Object System.Collections.ArrayList; Name = New-Object System.Collections.ArrayList } }; return $App.Spot[$Key] }

function New-PartButton {
    # What is written beside a part, as a button. The keyboard stops here.
    param([string]$Key, $Content, [string]$Name)
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Part'); $b.Tag = "part:$Key"; $b.Content = $Content
    if ($null -ne $Content.ToolTip) { $b.ToolTip = $Content.ToolTip; $Content.ToolTip = $null }
    if (-not $Name) { $Name = "$($b.ToolTip)" -replace "`n", '. ' }
    $n = @(Get-PartPoint $Key)
    if ($n.Count -gt 0) { $Name += '. ' + (L 'window.part.todo' '{count} {count|point|points} to handle' @{ count = $n.Count }) }
    [System.Windows.Automation.AutomationProperties]::SetName($b, $Name)
    if ($Key -eq $App.Part) { [System.Windows.Automation.AutomationProperties]::SetItemStatus($b, (L 'window.fix.current' 'shown')) }
    Add-Glow $b $Key
    [void](Get-PartSpot $Key).Name.Add($b); Set-Glow $Key $false
    return $b
}

function Add-Name {
    # Places the words of a part so that their left edge stands at X.
    param($Canvas, [string]$Key, $Element, [double]$X, [double]$Y)
    $Element.Measure((New-Object System.Windows.Size($Element.Width, 400)))
    if (-not $Key) { Add-At $Canvas $Element $X $Y; return }
    $b = New-PartButton $Key $Element; $b.Padding = '10,5'
    Add-At $Canvas $b ($X - 12) ($Y - 7)
}

function Add-Spot {
    # The shape of a part, for the mouse. Its words serve the keyboard.
    param($Canvas, [string]$Key, [string]$Data, [string]$Name, [double]$X, [double]$Y, [double]$Scale)
    $p = New-Object System.Windows.Shapes.Path
    $g = [System.Windows.Media.Geometry]::Parse($Data).Clone()
    $g.Transform = New-Object System.Windows.Media.MatrixTransform($Scale, 0, 0, $Scale, $X, $Y)
    $p.Data = $g; $p.StrokeThickness = 3; $p.StrokeLineJoin = 'Round'
    $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Spot'); $b.Tag = "part:$Key"; $b.Content = $p; $b.ToolTip = $Name
    [System.Windows.Automation.AutomationProperties]::SetName($b, $Name)
    $b.Uid = $Key; $b.Add_MouseEnter({ Set-Glow "$($this.Uid)" $true }); $b.Add_MouseLeave({ Set-Glow "$($this.Uid)" $false })
    [void]$Canvas.Children.Add($b); [void](Get-PartSpot $Key).Shape.Add($p); Set-Glow $Key $false
}

function Add-Pin {
    # The numbers of a part, on a stem above the point X, Y.
    param($Canvas, [object[]]$Point, [double]$X, [double]$Y)
    $n = @($Point | Where-Object { $_ }); if ($n.Count -eq 0) { return }
    [void](Add-Line $Canvas (Format-Path @('M', $X, $Y, 'L', $X, ($Y - 20))) '#FFFFFF' 5)
    [void](Add-Line $Canvas (Format-Path @('M', $X, $Y, 'L', $X, ($Y - 20))) (Get-PointColor $n[0]) 2.4)
    $s = New-BadgeRow $n 24 2
    $s.Measure((New-Object System.Windows.Size(200, 60)))
    Add-At $Canvas $s ($X - $s.DesiredSize.Width / 2) ($Y - 20 - $s.DesiredSize.Height)
}

function Add-BoardPart {
    # One part on the board: its drawing, its place for the mouse, its numbers.
    # -Box: from x to x, from y to y, height. Called by Show-Scene, whose $at,
    # $x, $y, $s and $pins it uses.
    param($Canvas, [string]$Key, [string]$Shape, [double[]]$Box, [object[]]$Slot, [string]$Name, [string]$Word = '', [object[]]$WordAt)
    $up = if ($Key -eq $App.Part) { $liftBy } else { 0 }
    $x0, $x1, $y0, $y1, $z = $Box; $x0 += $Slot[0]; $x1 += $Slot[0]; $y0 += $Slot[1]; $y1 += $Slot[1]; $low = -262 + $up; $z += $low
    $out = { param($List) $a = @('M'); foreach ($q in $List) { $a += & $at $q[0] $q[1] $q[2]; $a += 'L' }; $a[-1] = 'Z'; Format-Path $a }
    if ($up) {
        # Its place on the board, left open below it.
        $hole = Add-Line $Canvas (& $out @(@($x0, $y0, -262), @($x1, $y0, -262), @($x1, $y1, -262), @($x0, $y1, -262))) '#8FC4FF' 1.6 @(3, 2.5); $hole.Fill = Get-Brush '#66061A33'
    }
    $c = New-Object System.Windows.Controls.Canvas; [void]$Canvas.Children.Add($c)
    if ($App.Part -and -not $up -and $null -ne (Get-BoardKey $App.Part)) { $c.Opacity = 0.6 }
    $p = Get-Spot $Slot[0] $Slot[1] $up
    [void](Add-Art $c $Shape ($x + $p[0] * $s) ($y + $p[1] * $s) $s)
    if ($Word) { $p = & $at ($WordAt[0] + $Slot[0]) ($WordAt[1] + $Slot[1]) ($low + $WordAt[2]); Add-TopText $c $Word $p[0] $p[1] $s $WordAt[3] $WordAt[4] }
    Add-Spot $c $Key (& $out @(@($x0, $y0, $z), @($x1, $y0, $z), @($x1, $y0, $low), @($x1, $y1, $low), @($x0, $y1, $low), @($x0, $y1, $z))) $Name 0 0 1
    $p = & $at (($x0 + $x1 * 3) / 4) (($y0 + $y1) / 2) $z; Add-Pin $pins (Get-PartPoint $Key) $p[0] $p[1]
    if ($up -and $App.Lift -eq $Key) { Start-Slide $c 0 ($up * $s) 420 }
}

function Get-BoardKey {
    # The key of a part that stands on the board, or nothing.
    param([string]$Key)
    if ($Key -in @('cpu', 'memory')) { return $Key }
    $d = Get-PartDisk $Key; if ($null -ne $d -and -not $d.outside) { return $Key }
}

function Get-HeldPart {
    # The part that has the keyboard, before the drawing is made again.
    if (-not $ui.StageHome.IsKeyboardFocusWithin) { return '' }
    $f = [System.Windows.Input.Keyboard]::FocusedElement
    if ($null -ne $f -and "$($f.Tag)" -like 'part:*') { return "$($f.Tag)".Substring(5) }
    return ''
}

function Set-HeldPart {
    param([string]$Key)
    if (-not $Key -or $null -eq $App.Spot[$Key]) { return }
    $b = @($App.Spot[$Key].Name)[0]; if ($null -ne $b) { [void]$b.Focus() }
}

# ============================================================
# WHAT A PART IS
# ============================================================
function Get-PartRecord {
    # Icon, Kind, Title and Rows (label, text, key of a live figure) of a part.
    param([string]$Key)
    $h = $App.Hardware; $f = $App.State.Fact; $none = L 'window.fact.unknown' 'not read'
    $r = @{ Key = $Key; Icon = 'monitor'; Kind = ''; Title = $none; Rows = @(); Mark = '' }
    $row = { param($Label, $Text, $Live = '') if ($Text) { , @($Label, "$Text", $Live) } }
    switch ($Key) {
        'pc' {
            $r.Icon = if (Test-Laptop) { 'laptop' } else { 'monitor' }; $r.Kind = L 'window.pc' 'This PC'; $r.Title = $f.Hostname
            $r.Rows = @(
                @((L 'window.fact.model' 'Model'), $f.Model), @((L 'window.fact.windows' 'Windows'), $(if ($f.Windows -and $f.Build) { "$($f.Windows) ($($f.Build))" } else { $f.Windows })),
                @((L 'window.fact.serial' 'Serial number'), $f.Serial), @((L 'window.fact.bios' 'BIOS'), $f.Bios), @((L 'window.fact.address' 'Address'), $f.Address),
                @((L 'window.fact.rights' 'Rights'), $(if ($f.IsAdmin) { L 'window.fact.admin' 'Administrator' } else { L 'window.fact.user' 'Standard user' })))
            foreach ($x in $r.Rows) { if (-not $x[1]) { $x[1] = $none } }
        }
        'cpu' {
            $r.Icon = 'cpu'; $r.Kind = L 'window.live.processor' 'Processor'; $p = $h.processor
            if ($null -ne $p) {
                $r.Title = $p.name; $r.Rows = @(& $row (L 'window.part.cores' 'Cores') ([int]$p.cores))
                $r.Rows += @(& $row (L 'window.part.threads' 'Logical processors') $p.threads)
                if ($p.ghz) { $r.Rows += @(& $row (L 'window.part.speed' 'Speed') (L 'window.part.ghz' '{speed} GHz' @{ speed = ([double]$p.ghz).ToString('0.#', $script:Culture) })) }
            }
        }
        'memory' {
            $r.Icon = 'memory-stick'; $r.Kind = L 'window.live.memory.name' 'Memory'; $m = $h.memory
            if ($null -ne $m) {
                $r.Title = Format-Size $m.total
                if ($null -ne $m.free) { $r.Rows = @(& $row (L 'window.part.free' 'Free') (L 'window.live.free' '{free} free of {total}' @{ free = (Format-Size $m.free); total = (Format-Size $m.total) }) 'memory') }
                foreach ($g in @($m.modules | Where-Object { $_ } | Group-Object { "$($_.size)|$($_.speed)" })) {
                    $x = $g.Group[0]; $t = L 'window.part.module' '{count} x {size}' @{ count = $g.Count; size = (Format-Size $x.size) }
                    if ($x.speed) { $t += ", $($x.speed) MT/s" }
                    $r.Rows += @(& $row (L 'window.part.modules' 'Modules') $t)
                }
            }
        }
        'screens' {
            $n = @(Get-ScreenName @($h.screens | Where-Object { $_ })); $r.Kind = L 'window.live.screens' 'Screens'
            if ($null -ne $h.screens) { $r.Title = if ($n.Count -eq 1) { $n[0] } else { L 'window.live.screen.count' '{count} screens' @{ count = $n.Count } } }
            $i = 0; $r.Rows = @(foreach ($x in $n) { $i++; & $row (L 'window.part.screen' 'Screen {number}' @{ number = $i }) $x })
        }
        'printers' {
            $r.Icon = 'printer'; $n = @($h.printers | Where-Object { $_ }); $r.Kind = L 'window.live.printers' 'Printers'
            if ($null -ne $h.printers) { $r.Title = if ($n.Count -eq 1) { $n[0].name } else { L 'window.live.printer.count' '{count} printers' @{ count = $n.Count } } }
            $r.Rows = @(foreach ($x in $n) { & $row $(if ($x.default) { L 'window.live.printer.default' 'Default printer' } else { L 'window.live.printer' 'Printer' }) $x.name })
        }
        'shares' {
            $r.Icon = 'network'; $n = @($h.shares | Where-Object { $_ }); $r.Kind = L 'window.part.shares' 'Network drives'
            $r.Title = L 'window.live.shares' '{count} network {count|drive|drives}' @{ count = $n.Count }
            $r.Rows = @(foreach ($x in $n) { & $row $x.letter $x.path })
        }
        default {
            $d = Get-PartDisk $Key; if ($null -eq $d) { return $r }
            $v = @($d.volumes | Where-Object { $_ }); $r.Title = Get-DiskName $d
            $r.Icon = if ($d.outside) { 'usb' } else { 'hard-drive' }; $r.Kind = if ($d.outside) { L 'window.part.outside' 'External drive' } else { L 'window.part.inside' 'Disk inside' }
            $new = if (@($App.Added | Where-Object { [object]::ReferenceEquals($_, $d) }).Count -gt 0) { L 'window.live.new' 'New since the scan' }
            $r.Mark = if ($d.own) { L 'window.live.own' 'The Kivigi drive' } else { @(@((Get-PlugMark $d), $new) | Where-Object { $_ }) -join '. ' }
            foreach ($x in $v) {
                $label = if ($v.Count -gt 1) { $x.letter } else { L 'window.part.free' 'Free' }
                if ($x.size) { $r.Rows += @(& $row $label (L 'window.live.free' '{free} free of {total}' @{ free = (Format-Size $x.free); total = (Format-Size $x.size) }) $x.letter) }
            }
            $r.Rows += @(& $row (L 'window.part.health' 'Health, says Windows') $(switch ($d.health) {
                'good' { L 'window.live.health.good' 'healthy' } 'warning' { L 'window.live.health.warning' 'Windows warns about it' } 'bad' { L 'window.live.health.bad' 'faulty' } default { L 'window.live.health.unread' 'not read' } }))
            $r.Rows += @(& $row (L 'window.fact.model' 'Model') (Get-DiskModel $d))
            $r.Rows += @(& $row (L 'window.part.size' 'Size') (@($d.kind, (Format-Size $d.size) | Where-Object { $_ }) -join ', '))
        }
    }
    return $r
}

function Get-PartOrder {
    # Every part there is now, in the order of the list.
    $h = $App.Hardware; $k = @('pc')
    if ($null -eq $h) { return $k }
    $k += @('cpu', 'memory')
    $k += @($h.disks | Where-Object { $_ } | Sort-Object { [bool]$_.outside }, { -not $_.system } | ForEach-Object { Get-PartKey $_ })
    $k += @('screens', 'printers'); if (@($h.shares | Where-Object { $_ }).Count -gt 0) { $k += 'shares' }
    return $k
}

# ============================================================
# THE PANEL OF THE CHOSEN PART
# ============================================================
function Show-Panel {
    # The chosen part, or the next step and what to do.
    $on = $App.Page -eq 'home'
    $ui.Hero.Visibility = if ($on -and -not $App.Part) { 'Visible' } else { 'Collapsed' }
    $ui.PartPanel.Visibility = if ($on -and $App.Part) { 'Visible' } else { 'Collapsed' }
    if ($App.Part) { Show-PartPanel } else { Show-Todo }
}

function Select-Part {
    # One part comes forward. Chosen again, or an empty key: back to the PC.
    param([string]$Key)
    if ($Key -and $Key -notin $partName) { $d = Get-PartDisk $Key; if ($null -eq $d) { return }; $Key = Get-PartKey $d }
    $was = $App.Part; $inPanel = $ui.PartPanel.IsKeyboardFocusWithin
    $App.Part = if ($Key -eq $was) { '' } else { $Key }; $App.Lift = $App.Part
    if ($App.Page -ne 'home') { Show-Page 'home' } else { Show-Panel; Show-Scene }
    $ui.Scroll.ScrollToTop()
    if ($App.Part) { Start-Fade $ui.PartPanel 0 260 } else { Start-Fade $ui.Hero 0 260; if ($inPanel) { Set-HeldPart $was } }
}

function New-DarkRow {
    param([string]$Label, [string]$Text, [string]$Live)
    $b = New-Object System.Windows.Controls.Border; $b.BorderBrush = Get-Brush '#2B4A77'; $b.BorderThickness = '0,1,0,0'; $b.Padding = '0,8'
    $d = New-Object System.Windows.Controls.DockPanel
    $k = New-Text $Label '#A9C1E2' 13.5 'Body' '0,0,14,0'; [System.Windows.Controls.DockPanel]::SetDock($k, 'Left')
    $v = New-Text $Text '#FFFFFF' 13.5 'Semi'; $v.TextAlignment = 'Right'
    if ($Live) { $App.Gauge["t:$Live"] = @{ Text = $v } }
    [void]$d.Children.Add($k); [void]$d.Children.Add($v); $b.Child = $d
    return $b
}

function Show-PartPanel {
    $p = $ui.PartPanel; $held = $p.IsKeyboardFocusWithin; $p.Children.Clear(); $key = $App.Part
    foreach ($k in @($App.Gauge.Keys | Where-Object { "$_" -like 'p:*' })) { $App.Gauge.Remove($k) }
    $back = New-Object System.Windows.Controls.Button; $back.Style = $win.FindResource('LinkOnDark'); $back.Tag = 'part:'; $back.HorizontalAlignment = 'Left'; $back.Margin = '0,0,0,20'
    $back.Content = L 'window.part.back' 'Back to the next step'; [void]$p.Children.Add($back)
    $r = Invoke-Part "details of $key" { Get-PartRecord $key }
    if ($null -eq $r) { [void]$p.Children.Add((New-Text (L 'window.fact.broken' 'could not be shown') '#FFFFFF' 16)); return }
    $d = New-Object System.Windows.Controls.DockPanel
    $i = New-Icon $r.Icon '#8FC0F7' 22; $i.Margin = '0,0,10,0'; [System.Windows.Controls.DockPanel]::SetDock($i, 'Left'); [void]$d.Children.Add($i)
    [void]$d.Children.Add((New-Text $r.Kind '#8FC0F7' 14 'Semi')); [void]$p.Children.Add($d)
    $t = New-Text $r.Title '#FFFFFF' 27 'Semi' '0,7,0,0'; [System.Windows.Automation.AutomationProperties]::SetLiveSetting($t, 'Polite'); [void]$p.Children.Add($t)
    if ($r.Mark) { [void]$p.Children.Add((New-Text $r.Mark '#7FE3C2' 13.5 'Medium' '0,3,0,0')) }

    # How it is, in one line: a sign and words, not a colour alone.
    $points = @(Get-PartPoint $key); $disk = $null; if ($key -notin $partName) { $disk = Get-PartDisk $key }
    $m = $App.Hardware.memory; $tight = $key -eq 'memory' -and $null -ne $m -and $null -ne $m.free -and $m.total -and [double]$m.free / [double]$m.total -lt 0.1
    # An open disk is not in the list, which a scan decides. It is said here.
    $open = $null -ne $disk -and @($disk.volumes | Where-Object { $_ -and $_.encryption -ne 'on' }).Count -gt 0
    $say = if ($points.Count -gt 0) { @('triangle-alert', '#FFC978', (L 'window.part.todo' '{count} {count|point|points} to handle' @{ count = $points.Count })) }
        elseif ($tight) { @('triangle-alert', '#FFC978', (L 'window.part.memory.tight' 'Almost full now')) }
        elseif ($key -eq 'pc' -and @($App.State.Scans).Count -eq 0) { @('search', '#C5D5EA', (L 'window.part.noscan' 'Its settings are not read yet: that is the scan')) }
        elseif ($key -in @('cpu', 'screens', 'printers', 'shares') -or $open -or ($null -ne $disk -and $disk.health -ne 'good')) { $null }
        else { @('shield-check', '#7FE3C2', (L 'window.part.fine' 'Nothing to handle here')) }
    if ($null -ne $say -and -not $App.BusyTool) {
        $b = New-Object System.Windows.Controls.Border; $b.Background = Get-Brush '#1E4270'; $b.CornerRadius = 9; $b.Padding = '12,8'; $b.Margin = '0,14,0,0'; $b.HorizontalAlignment = 'Left'
        $d = New-Object System.Windows.Controls.DockPanel; $i = New-Icon $say[0] $say[1] 17; $i.Margin = '0,0,9,0'; [void]$d.Children.Add($i); [void]$d.Children.Add((New-Text $say[2] '#FFFFFF' 14 'Medium')); $b.Child = $d; [void]$p.Children.Add($b)
    }
    if ($tight) { [void]$p.Children.Add((New-Text (L 'window.part.memory.do' 'Close what you do not need. The Task Manager of Windows shows what uses it.') '#C5D5EA' 13.5 'Body' '0,9,0,0')) }

    # Its room, drawn.
    $shown = @(); $space = New-Object System.Windows.Controls.StackPanel; $space.Margin = '0,18,0,0'
    $bar = { param($Id, $Name, $Free, $Total)
        if ($Name) { [void]$space.Children.Add((New-Text $Name '#FFFFFF' 14.5 'Semi' '0,4,0,0')) }
        $w = New-Text '' '#FFFFFF' 14 'Medium'; $g = New-Gauge -Key "p:$Id" -Words $w -Free $Free -Total $Total; $g.Height = 10; $g.Margin = '0,7,0,6'
        foreach ($e in $g.Children) { $e.CornerRadius = 5 }
        [void]$space.Children.Add($g); [void]$space.Children.Add($w) }
    if ($key -eq 'memory' -and $null -ne $m -and $null -ne $m.free) { & $bar 'memory' '' $m.free $m.total; $shown += 'memory' }
    if ($null -ne $disk) {
        $v = @($disk.volumes | Where-Object { $_ })
        foreach ($x in $v) {
            $name = if ($v.Count -gt 1) { Get-VolumeName $x ([bool]$disk.outside) } else { '' }
            if ($x.size) { & $bar $x.letter $name $x.free $x.size; $shown += $x.letter } elseif ($name) { [void]$space.Children.Add((New-Text $name '#FFFFFF' 14.5 'Semi' '0,4,0,0')) }
            # The same volume at the last scan that recorded it.
            $then = @($App.State.Hardware.disks | Where-Object { $_ } | ForEach-Object { $_.volumes } | Where-Object { $_ -and $_.letter -eq $x.letter -and $_.size -and $x.size -and [math]::Abs([double]$_.size - [double]$x.size) -lt 1 })[0]
            if ($null -ne $then) { [void]$space.Children.Add((New-Text (L 'window.part.then' 'On {date}: {free} free' @{ date = (Format-Day $App.State.Scans[-1].At); free = (Format-Size $then.free) }) '#A9C1E2' 13)) }
            $l = New-LockLine (Get-LockKey $x) -Dark; $l.Margin = '0,5,0,10'; [void]$space.Children.Add($l)
        }
    }
    if ($space.Children.Count -gt 0) { [void]$p.Children.Add($space) }
    if ($points.Count -eq 0 -and $null -ne $disk -and @($disk.volumes | Where-Object { $_ -and $_.encryption -eq 'off' }).Count -gt 0) {
        [void]$p.Children.Add((New-Text (L 'window.part.open' 'Whoever takes this disk out of the PC can read it.') '#C5D5EA' 13.5))
        if (Test-CanEncrypt) { $l = New-Object System.Windows.Controls.Button; $l.Style = $win.FindResource('LinkOnDark'); $l.Tag = 'windows:bitlocker'; $l.Content = L 'window.do.bitlocker' 'Open BitLocker'; $l.HorizontalAlignment = 'Left'; $l.Margin = '0,8,0,0'; [void]$p.Children.Add($l) }
    }
    $rows = New-Object System.Windows.Controls.StackPanel; $rows.Margin = '0,14,0,0'
    foreach ($x in @($r.Rows | Where-Object { $_ -and $shown -notcontains $_[2] })) { [void]$rows.Children.Add((New-DarkRow $x[0] $x[1])) }
    [void]$p.Children.Add($rows)
    if ($points.Count -gt 0) {
        [void]$p.Children.Add((New-Text (L 'window.todo.title' 'To do, in this order') '#A9C1E2' 13 'Semi' '0,16,0,8'))
        foreach ($x in $points) { [void]$p.Children.Add((New-AdviceRow $x)) }
    }
    if ($key -eq 'pc') {
        $l = New-Object System.Windows.Controls.Button; $l.Style = $win.FindResource('LinkOnDark'); $l.Tag = 'copy'; $l.Content = L 'window.sheet' 'Copy the details'; $l.HorizontalAlignment = 'Left'; $l.Margin = '0,16,0,0'; [void]$p.Children.Add($l)
    }
    if ($held) { [void]$back.Focus() }
}

# ============================================================
# BELOW: EVERYTHING, AS A PLAIN LIST
# ============================================================
function Show-Full {
    $g = $ui.Full; $g.Children.Clear(); $g.ColumnDefinitions.Clear()
    $columns = if ($App.Huge) { 4 } elseif ($App.Wide) { 3 } else { 2 }; $stacks = @(); $heights = @()
    for ($i = 0; $i -lt $columns; $i++) {
        if ($i -gt 0) { $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = Get-Length '28'; $g.ColumnDefinitions.Add($c) }
        $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
        $s = New-Object System.Windows.Controls.StackPanel; [System.Windows.Controls.Grid]::SetColumn($s, 2 * $i); [void]$g.Children.Add($s); $stacks += $s; $heights += 0
    }
    foreach ($key in @(Get-PartOrder)) {
        $name = switch ($key) { 'cpu' { 'processor' } default { $key } }
        $r = Invoke-Part "$name in the list" { Get-PartRecord $key }
        $s = New-Object System.Windows.Controls.StackPanel; $s.Margin = '0,8,0,14'
        if ($null -eq $r) {
            $r = @{ Kind = $(if ($key -eq 'cpu') { L 'window.live.processor' 'Processor' } else { $key }); Title = ''; Mark = ''; Rows = @(, @((L 'window.fact.broken' 'could not be shown'), '', '')) }
        }
        $d = New-Object System.Windows.Controls.DockPanel; $d.Margin = '0,0,0,4'
        $b = New-Object System.Windows.Controls.Button; $b.Style = $win.FindResource('Link'); $b.Tag = "part:$key"; $b.Content = L 'window.part.see' 'See'; $b.Margin = '12,0,6,0'; $b.VerticalAlignment = 'Top'
        [System.Windows.Automation.AutomationProperties]::SetName($b, (L 'window.part.see' 'See') + " $($r.Title)"); [System.Windows.Controls.DockPanel]::SetDock($b, 'Right'); [void]$d.Children.Add($b)
        $h = New-Object System.Windows.Controls.StackPanel; [void]$h.Children.Add((New-Text $r.Kind '#56647A' 12.5)); if ($r.Title) { [void]$h.Children.Add((New-Text $r.Title '#0F1E36' 14 'Semi')) }
        if ($r.Mark) { [void]$h.Children.Add((New-Text $r.Mark '#0B6B52' 12.5 'Semi')) }
        [void]$d.Children.Add($h); [void]$s.Children.Add($d)
        $rows = @($r.Rows | Where-Object { $_ })
        $disk = $null; if ($key -notin $partName) { $disk = Get-PartDisk $key }
        foreach ($x in $rows) {
            $line = New-Object System.Windows.Controls.Border; $line.BorderBrush = Get-Brush '#E2E8F1'; $line.BorderThickness = '0,1,0,0'; $line.Padding = '0,5'
            $d = New-Object System.Windows.Controls.DockPanel
            $k = New-Text $x[0] '#3B4A60' 13 'Body' '0,0,14,0'; [System.Windows.Controls.DockPanel]::SetDock($k, 'Left')
            $v = New-Text $x[1] '#0F1E36' 13 'Medium'; $v.TextAlignment = 'Right'; if ($x[2]) { $App.Gauge["t:$($x[2])"] = @{ Text = $v } }
            [void]$d.Children.Add($k); [void]$d.Children.Add($v); $line.Child = $d; [void]$s.Children.Add($line)
        }
        foreach ($x in @($disk.volumes | Where-Object { $_ })) { [void]$s.Children.Add((New-LockLine (Get-LockKey $x))) }
        $to = 0; for ($i = 1; $i -lt $columns; $i++) { if ($heights[$i] -lt $heights[$to]) { $to = $i } }
        $s.Measure((New-Object System.Windows.Size(280, 2000))); $heights[$to] += $s.DesiredSize.Height
        [void]$stacks[$to].Children.Add($s)
    }
}

# ============================================================
# BEFORE THE FIRST SCAN
# ============================================================
function New-Promise {
    # In the panel, when there is room: what the first scan brings.
    $s = New-Object System.Windows.Controls.StackPanel; $s.Margin = '0,20,0,0'
    [void]$s.Children.Add((New-Text (L 'window.first.title' 'What the first scan brings') '#A9C1E2' 13 'Semi' '0,0,0,8'))
    foreach ($x in @(
            @('shield-check', (L 'window.first.judge' 'The 42 ANSSI rules, one verdict each')),
            @('wrench', (L 'window.first.order' 'What to correct, the most urgent first')),
            @('file-text', (L 'window.first.files' 'A report and a command guide, ready to hand over')))) {
        $d = New-Object System.Windows.Controls.DockPanel; $d.Margin = '0,5'
        $i = New-Icon $x[0] '#8FC0F7' 19; $i.Margin = '4,0,18,0'; [void]$d.Children.Add($i)
        $t = New-Text $x[1] '#FFFFFF' 14; $t.VerticalAlignment = 'Center'; [void]$d.Children.Add($t); [void]$s.Children.Add($d)
    }
    return $s
}

function Show-FirstScan {
    # Below the drawing: reads, judges, gives. What a scan does, without a result.
    $g = $ui.FirstScan; $g.Children.Clear(); $g.ColumnDefinitions.Clear()
    $ui.FirstTitle.Text = L 'window.first.title' 'What the first scan brings'
    $ui.FirstNote.Text = L 'window.first.note' 'A few minutes. It only reads: nothing is changed on this PC.'
    $reads = @(
        @('shield-check', (L 'window.first.security' 'Security'), (L 'window.first.security.note' 'The protections of this PC')),
        @('laptop', (L 'window.first.health' 'Health'), (L 'window.first.health.note' 'Hardware, disks, updates')),
        @('network', (L 'window.first.network' 'Network'), (L 'window.first.network.note' 'Addresses, DNS, connection')))
    $gives = @(
        @('wrench', (L 'window.first.todo' 'What to correct'), (L 'window.first.todo.note' 'In order, with what corrects it')),
        @('file-text', (L 'window.first.report' 'Report'), (L 'window.first.report.note' 'PDF, web page, command guide')),
        @('refresh-cw', (L 'window.first.past' 'A starting point'), (L 'window.first.past.note' 'The next scan shows what changed')))
    $list = { param($Items)
        foreach ($x in $Items) {
            $d = New-Object System.Windows.Controls.DockPanel; $d.Margin = '0,8'
            $b = New-Object System.Windows.Controls.Border; $b.Width = 42; $b.Height = 42; $b.CornerRadius = 11; $b.Background = Get-Brush '#EAF1F8'; $b.Margin = '0,0,13,0'; $i = New-Icon $x[0] '#1A6BBC' 22; $i.HorizontalAlignment = 'Center'; $b.Child = $i; [void]$d.Children.Add($b)
            $s = New-Object System.Windows.Controls.StackPanel; $s.VerticalAlignment = 'Center'; [void]$s.Children.Add((New-Text $x[1] '#0F1E36' 14 'Semi')); [void]$s.Children.Add((New-Text $x[2] '#56647A' 13)); [void]$d.Children.Add($s); $d
        } }
    $themes = New-Object System.Windows.Controls.WrapPanel; $themes.Margin = '0,4,0,0'; $from = 0
    foreach ($c in @(Get-WindowChapter)) {
        $b = New-Object System.Windows.Controls.Border; $b.Background = Get-Brush '#EAF1F8'; $b.CornerRadius = 8; $b.Padding = '10,5'; $b.Margin = '0,4,7,4'
        $s = New-Object System.Windows.Controls.StackPanel; $s.Orientation = 'Horizontal'
        [void]$s.Children.Add((New-Text (Get-LocaleString -Key "report.anssi.modules.$($c.Id).title" -Default $c.Id) '#0F1E36' 13)); [void]$s.Children.Add((New-Text "$($c.Last - $from)" '#1A6BBC' 13 'Semi' '8,0,0,0')); $b.Child = $s; [void]$themes.Children.Add($b); $from = $c.Last
    }
    $n = 0
    foreach ($x in @(@((L 'window.first.1' 'It reads'), @(& $list $reads)), @((L 'window.first.2' 'It judges 42 rules, in 10 themes'), @($themes)), @((L 'window.first.3' 'It gives you'), @(& $list $gives)))) {
        if ($n -gt 0) {
            $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = Get-Length '60'; $g.ColumnDefinitions.Add($c)
            $i = New-Icon 'arrow-right' '#8FA3BC' 24; $i.HorizontalAlignment = 'Center'; [System.Windows.Controls.Grid]::SetColumn($i, 2 * $n - 1); [void]$g.Children.Add($i)
        }
        $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = Get-Length $(if ($n -eq 1) { '1.4*' } else { '1*' }); $g.ColumnDefinitions.Add($c)
        $s = New-Object System.Windows.Controls.StackPanel; [System.Windows.Controls.Grid]::SetColumn($s, 2 * $n); $n++
        [void]$s.Children.Add((New-Text "$n.  $($x[0])" '#0F1E36' 14.5 'Semi' '0,0,0,8')); foreach ($e in $x[1]) { [void]$s.Children.Add($e) }; [void]$g.Children.Add($s)
    }
}
