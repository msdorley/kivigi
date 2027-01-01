#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Kivigi - The window: this PC, its customer, its past scans, the next step.
.DESCRIPTION
    Opened by Kivigi-Launcher.ps1 and closed before it goes on. It reads this
    PC and the scans filed on the stick, says which step comes next and why,
    and opens the same tools as the black menu, each in a console of its own.

    The window changes nothing on the PC by itself. It throws when it cannot
    open or stops working, and the launcher then shows the black menu.
.PARAMETER Root
    The root of the stick.
.PARAMETER Version
    The product version, as the launcher shows it.
.PARAMETER OutputRoot
    Handed on to the tools, as the launcher received it.
.PARAMETER OnReady
    Called once, when the first reading of the PC is shown.
.PARAMETER Fact
    For the tests: what Get-WindowFact would have read.
.PARAMETER Hardware
    For the tests: what Get-Hardware would have read. The PC is then not followed.
.PARAMETER NoRun
    For the tests: tools are noted, not started.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [string]$Version = '',
    [string]$OutputRoot = '',
    [scriptblock]$OnReady,
    $Fact,
    $Hardware,
    [switch]$NoRun
)
Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$coreDir    = Join-Path $Root 'SCRIPTS\Core'
$reportsDir = Join-Path $Root 'REPORTS'   # where every tool writes
$progressFile = Join-Path $reportsDir 'window-scan.json'
$faultLog   = Join-Path $(if ($OutputRoot) { $OutputRoot } else { $Root }) 'LOGS\window.log'
$modelPath  = Join-Path $coreDir 'Kivigi-WindowModel.psm1'
Import-Module $modelPath -DisableNameChecking
Import-Module (Join-Path $coreDir 'Kivigi-Hardware.psm1') -DisableNameChecking
if (-not (Get-Module Kivigi-Locale)) {
    Import-Module (Join-Path $coreDir 'Kivigi-Locale.psm1') -DisableNameChecking
    $null = Initialize-Locale -ConfigDir (Join-Path $Root 'CONFIG')
}

function L {
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Default, [hashtable]$Vars = @{})
    return (Get-LocaleString -Key $Key -Default $Default -Vars $Vars)
}
$script:French  = "$(Get-CurrentLocale)" -like 'fr*'
$script:Culture = [System.Globalization.CultureInfo]::GetCultureInfo($(if ($script:French) { 'fr-FR' } else { 'en-US' }))

# ============================================================
# STATE
# ============================================================
$App = @{
    State = $null; Page = 'home'; Busy = $null; BusyTool = ''; BusyCount = 0; Job = $null; Ready = $false
    Dialog = ''; Started = @(); ReadAt = [datetime]::MinValue; Back = $null; Window = $null; WhyOpen = $false; Failure = ''
    Wide = $false; Tall = $false; Huge = $false; Layout = ''; MiniRing = 84; Rule = 0; Plugged = @{}; AllAdvice = $false; Levels = ''; Drawn = $false
    Note = $null; Progress = $null; BusySince = [datetime]::MinValue; LookAt = [datetime]::MinValue; Admin = $null
    Live = $null; LiveSpace = $null; LiveKey = ''; LiveAt = [datetime]::MinValue; FullAt = [datetime]::MinValue; Hardware = $null; HardwareAt = $null; Gauge = @{}; Seen = $null; Faults = @{}
}

# ============================================================
# DRAWING HELPERS
# ============================================================
$reader = New-Object System.Xml.XmlTextReader((Join-Path $Root 'SCRIPTS\Templates\kivigi-window.xaml'))
try { $win = [System.Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Close() }
$App.Window = $win
$reader = New-Object System.Xml.XmlTextReader((Join-Path $Root 'SCRIPTS\Templates\kivigi-machine.xaml'))
try { $win.Resources.MergedDictionaries.Add([System.Windows.Markup.XamlReader]::Load($reader)) } finally { $reader.Close() }

$ui = @{}
foreach ($n in @('Root', 'Version', 'Test', 'TestText', 'FindTool', 'FindText', 'CapMin', 'CapMax', 'CapClose', 'Who', 'WhoPc', 'WhoClient', 'Body', 'NavHome',
        'NavHomeTitle', 'NavRead', 'NavReadTitle', 'NavFix', 'NavFixTitle', 'NavProve', 'NavProveTitle', 'NavTools', 'NavToolsTitle', 'Scroll', 'Scene',
        'PanelColumn', 'Stage', 'StageHome', 'SceneBack', 'Glass', 'RingBox', 'Ring', 'RingCount', 'LegendBox', 'RingText', 'Legend', 'SceneFront', 'Titles', 'Sub',
        'Head', 'LiveDot', 'LiveText', 'Strip', 'MoreButton', 'StripItems', 'StageFix', 'FixArt', 'FixTitles', 'FixTabs', 'Hero', 'Note', 'NoteDot', 'NoteText',
        'NoteLog', 'HeroKicker', 'HeroTitle', 'HeroText', 'HeroBusy', 'HeroSteps', 'HeroAct', 'HeroButton', 'HeroButtonText', 'OtherButton', 'WhyButton', 'Why',
        'WhyList', 'Todo', 'FixPanel', 'Below', 'StepTitles', 'StepHead', 'StepSub', 'PageHome', 'LiveTitle', 'Cable', 'Inside', 'PcPicture', 'Outside',
        'ThenText', 'PastTitle', 'PastNone', 'PastBox', 'Past', 'FirstScan', 'ListCard', 'ListTitle', 'List', 'Rules', 'CopySheet', 'PcTitle', 'PcFacts',
        'PageStep', 'Toast', 'ToastText', 'Veil', 'Dialog', 'DialogTitle', 'DialogText', 'DialogInput', 'DialogFoot', 'NoClient', 'DialogClose', 'DialogList')) {
    $ui[$n] = $win.FindName($n)
    if ($null -eq $ui[$n]) { throw "kivigi-window.xaml has no $n." }
}

# Inter, from the stick, as on the report and the dashboard. Segoe UI stands in.
$fontDir = Join-Path $Root 'ASSETS\fonts'
if (Test-Path -LiteralPath (Join-Path $fontDir 'inter-400-normal.ttf')) {
    $base = New-Object Uri($fontDir + '\')
    # A resource takes the font itself, not the PowerShell object around it.
    foreach ($f in @(@('Body', './#Inter, Segoe UI'), @('Medium', './#Inter Medium, Segoe UI'), @('Semi', './#Inter SemiBold, Segoe UI Semibold'))) {
        $win.Resources[$f[0]] = (New-Object System.Windows.Media.FontFamily($base, $f[1])).PSObject.BaseObject
    }
}
$win.SetResourceReference([System.Windows.Controls.Control]::FontFamilyProperty, 'Body')

$brushes = @{}
function Get-Brush {
    param([string]$Hex)
    if (-not $brushes[$Hex]) { $b = (New-Object System.Windows.Media.BrushConverter).ConvertFromInvariantString($Hex); $b.Freeze(); $brushes[$Hex] = $b }
    return $brushes[$Hex]
}

function New-Text {
    param([string]$Text, [string]$Color = '#3B4A60', [double]$Size = 14, [string]$Font = 'Body', [string]$Margin = '0', [switch]$Center, [switch]$OneLine)
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text; $t.Foreground = Get-Brush $Color; $t.FontSize = $Size; $t.Margin = $Margin
    $t.SetResourceReference([System.Windows.Controls.TextBlock]::FontFamilyProperty, $Font)
    if ($OneLine) { $t.TextTrimming = 'CharacterEllipsis' } else { $t.TextWrapping = 'Wrap' }
    if ($Center) { $t.TextAlignment = 'Center'; $t.HorizontalAlignment = 'Center' }
    return $t
}

function New-Icon {
    param([string]$Name, [string]$Color = '#1A6BBC', [double]$Size = 20)
    $p = New-Object System.Windows.Shapes.Path
    $p.Data = $win.FindResource("i-$Name"); $p.Stroke = Get-Brush $Color; $p.StrokeThickness = 1.8
    $p.StrokeStartLineCap = 'Round'; $p.StrokeEndLineCap = 'Round'; $p.StrokeLineJoin = 'Round'
    $c = New-Object System.Windows.Controls.Canvas
    $c.Width = 24; $c.Height = 24; [void]$c.Children.Add($p)
    $v = New-Object System.Windows.Controls.Viewbox
    $v.Width = $Size; $v.Height = $Size; $v.Child = $c; $v.VerticalAlignment = 'Center'
    return $v
}

$arcs = @(Get-WindowRingArc | ForEach-Object { $g = [System.Windows.Media.Geometry]::Parse($_); $g.Freeze(); $g })
$ringLight = @{ o = '#14A37F'; p = '#C3D0E2'; d = '#E5484D'; h = '#EAEFF6'; u = '#DCE5F0' }
$ringDark  = @{ o = '#57D9B0'; p = '#4475A7'; d = '#FF8A82'; h = '#244566'; u = '#2B4D74' }

function Get-VerdictName {
    param([string]$Letter)
    switch -CaseSensitive ($Letter) {
        'o' { return (L 'window.verdict.ok' 'verified') }
        'p' { return (L 'window.verdict.partial' 'to complete') }
        'd' { return (L 'window.verdict.defect' 'defect') }
        'h' { return (L 'window.verdict.hidden' 'not visible from a workstation') }
        default { return (L 'window.verdict.unread' 'not read') }
    }
}

function Get-RuleName { param([int]$Number) return (Get-LocaleString -Key "report.anssi.rules.R$Number.name" -Default "R$Number") }

function Get-RuleTip {
    param([int]$Number, [string]$Letter)
    return (L 'window.ring.rule' '{rule}, {verdict}' @{ rule = "R$Number"; verdict = (Get-VerdictName $Letter) }) + "`n" + (Get-RuleName $Number)
}

function Get-CountText {
    param([string]$Letter, [int]$Count)
    switch -CaseSensitive ($Letter) {
        'd' { return (L 'window.count.defect' '{count} {count|defect|defects}' @{ count = $Count }) }
        'o' { return (L 'window.count.ok' '{count} verified' @{ count = $Count }) }
        'p' { return (L 'window.count.partial' '{count} to complete' @{ count = $Count }) }
        'h' { return (L 'window.count.hidden' '{count} not visible from a PC' @{ count = $Count }) }
        default { return (L 'window.count.unread' '{count} not read' @{ count = $Count }) }
    }
}

function New-Chapters {
    # The ring, laid out by chapter of the ANSSI guide, and what its colours
    # mean. Before the first scan every rule stands there as not read.
    param([string]$Verdicts)
    $colors = $ringLight; $quiet = '#3B4A60'; $strong = '#0F1E36'
    $cell = if ($App.Tall) { 16 } else { 13 }; $size = if ($App.Tall) { 14 } else { 13 }
    $panel = New-Object System.Windows.Controls.StackPanel
    [void]$panel.Children.Add((New-Text (L 'window.rules' 'The 42 ANSSI rules, by theme') $strong ($size + 1) 'Semi' '0,0,0,9'))
    $from = 0
    foreach ($c in @(Get-WindowChapter)) {
        $part = $Verdicts.Substring($from, $c.Last - $from)
        $row = New-Object System.Windows.Controls.DockPanel
        $row.Margin = if ($App.Tall) { '0,5' } else { '0,3' }
        $cells = New-Object System.Windows.Controls.StackPanel
        $cells.Orientation = 'Horizontal'; $cells.Width = 8 * ($cell + 4); $cells.VerticalAlignment = 'Center'
        for ($i = 0; $i -lt $part.Length; $i++) {
            $b = New-Object System.Windows.Controls.Border
            $b.Width = $cell; $b.Height = $cell; $b.CornerRadius = 4; $b.Margin = '0,0,4,0'; $b.Background = Get-Brush $colors[[string]$part[$i]]
            $b.ToolTip = Get-RuleTip -Number ($from + $i + 1) -Letter ([string]$part[$i])
            [void]$cells.Children.Add($b)
        }
        [System.Windows.Controls.DockPanel]::SetDock($cells, 'Right'); [void]$row.Children.Add($cells)
        $hit = $part.IndexOf('d') -ge 0
        $name = Get-LocaleString -Key "report.anssi.modules.$($c.Id).title" -Default $c.Id
        $t = New-Text $name $(if ($hit) { $strong } else { $quiet }) $size $(if ($hit) { 'Semi' } else { 'Body' }) '0,0,14,0' -OneLine
        $t.ToolTip = $name; $t.VerticalAlignment = 'Center'; [void]$row.Children.Add($t)
        [void]$panel.Children.Add($row); $from = $c.Last
    }
    $legend = New-Object System.Windows.Controls.WrapPanel
    $legend.Margin = '0,11,0,0'
    foreach ($k in @('d', 'o', 'p', 'h', 'u')) {
        $n = $Verdicts.Length - $Verdicts.Replace($k, '').Length
        if ($n -eq 0) { continue }
        $item = New-Object System.Windows.Controls.StackPanel
        $item.Orientation = 'Horizontal'; $item.Margin = '0,3,16,0'
        $dot = New-Object System.Windows.Controls.Border
        $dot.Width = 10; $dot.Height = 10; $dot.CornerRadius = 3; $dot.Margin = '0,1,6,0'; $dot.Background = Get-Brush $colors[$k]; $dot.VerticalAlignment = 'Center'
        $word = Get-CountText $k $n
        [void]$item.Children.Add($dot); [void]$item.Children.Add((New-Text $word $quiet 12.5)); [void]$legend.Children.Add($item)
    }
    [void]$panel.Children.Add($legend)
    return $panel
}

function New-DefectList {
    # The rules in defect at the last scan, by number: what is to be handled.
    param([string]$Verdicts, [int]$Most = 42)
    $hits = @(1..42 | Where-Object { $Verdicts[$_ - 1] -ceq 'd' })
    $shown = if ($hits.Count -gt $Most) { @($hits | Select-Object -First ($Most - 1)) } else { $hits }
    $panel = New-Object System.Windows.Controls.StackPanel
    foreach ($n in $shown) {
        $d = New-Object System.Windows.Controls.DockPanel
        $d.Margin = '0,5'
        $tag = New-Object System.Windows.Controls.Border
        $tag.Background = Get-Brush '#FDE8E8'; $tag.CornerRadius = 5; $tag.Width = 38; $tag.Padding = '0,2'; $tag.Margin = '0,0,11,0'; $tag.VerticalAlignment = 'Top'
        $tag.Child = New-Text "R$n" '#A3262A' 12 'Semi' -Center
        $t = New-Text (Get-RuleName $n) '#0F1E36' 13 -OneLine; $t.ToolTip = $t.Text; $t.VerticalAlignment = 'Center'
        [void]$d.Children.Add($tag); [void]$d.Children.Add($t); [void]$panel.Children.Add($d)
    }
    if ($hits.Count -gt $shown.Count) { [void]$panel.Children.Add((New-Text (L 'window.list.more' 'And {count} more.' @{ count = ($hits.Count - $shown.Count) }) '#56647A' 13 'Body' '0,5,0,0')) }
    return $panel
}

function Add-Ring {
    # Draws the 42 segments into a canvas. With -Explain, each one says its rule.
    param($Canvas, [string]$Verdicts, [switch]$Dark, [switch]$Explain)
    $colors = if ($Dark) { $ringDark } else { $ringLight }
    $Canvas.Children.Clear()
    for ($i = 0; $i -lt 42; $i++) {
        $letter = [string]$Verdicts[$i]
        $p = New-Object System.Windows.Shapes.Path
        $p.Data = $arcs[$i]; $p.Fill = Get-Brush $colors[$letter]
        if ($letter -ceq 'd') { $p.Stroke = $p.Fill; $p.StrokeThickness = 1 }
        if ($Explain) {
            $p.ToolTip = Get-RuleTip -Number ($i + 1) -Letter $letter
        }
        [void]$Canvas.Children.Add($p)
    }
}

function New-RingDisc {
    # A small ring with its number of defects inside.
    param([string]$Verdicts, [string]$Count)
    $canvas = New-Object System.Windows.Controls.Canvas
    $canvas.Width = 200; $canvas.Height = 200
    Add-Ring -Canvas $canvas -Verdicts $Verdicts
    $v = New-Object System.Windows.Controls.Viewbox
    $v.Child = $canvas
    $disc = New-Object System.Windows.Shapes.Ellipse
    $disc.Fill = Get-Brush '#FFFFFF'
    $g = New-Object System.Windows.Controls.Grid
    $g.Width = $App.MiniRing; $g.Height = $App.MiniRing
    $n = New-Text $Count '#0F1E36' ($App.MiniRing * 0.3) 'Semi' -Center
    $n.VerticalAlignment = 'Center'
    foreach ($e in @($disc, $v, $n)) { [void]$g.Children.Add($e) }
    return $g
}

function New-MiniRing {
    param([string]$Verdicts, [string]$Count, [string]$Day, [string]$Note)
    $s = New-Object System.Windows.Controls.StackPanel
    [void]$s.Children.Add((New-RingDisc $Verdicts $Count))
    [void]$s.Children.Add((New-Text $Day '#0F1E36' 12.5 'Semi' '0,6,0,0' -Center))
    [void]$s.Children.Add((New-Text $Note '#3B4A60' 12.5 -Center))
    return $s
}

function Format-Time { param([datetime]$At) return $At.ToString($(if ($script:French) { 'HH:mm' } else { 'h:mm tt' }), $script:Culture) }

function Format-Day {
    # The year is said once a day and a month alone could mislead.
    param([datetime]$At)
    $f = if ($script:French) { if ($At.Day -eq 1) { "'1er' MMMM" } else { 'd MMMM' } } else { 'MMMM d' }
    if (((Get-Date) - $At).TotalDays -gt 180) { $f += if ($script:French) { ' yyyy' } else { ', yyyy' } }
    # A day and its month stay on one line.
    return $At.ToString($f, $script:Culture).Replace(' ', [string][char]0x00A0)
}

# ============================================================
# TEXT OF THE TOOLS
# ============================================================
$toolText = @{
    'H' = @((L 'window.tool.h' 'ANSSI report'), (L 'window.tool.h.note' '42 rules, HTML and PDF'))
    '3' = @((L 'window.tool.3' 'Security scan'), (L 'window.tool.3.note' 'Reads the protections of this PC'))
    '1' = @((L 'window.tool.1' 'PC health'), (L 'window.tool.1.note' 'Hardware, disks, updates'))
    '2' = @((L 'window.tool.2' 'Network: test and repair'), (L 'window.tool.2.note' 'May change this PC, with your agreement'))
    '4' = @((L 'window.tool.4' 'Disks and SMART health'), (L 'window.tool.4.note' 'Space, wear, errors'))
    '9' = @((L 'window.tool.9' 'Compare two states of this PC'), (L 'window.tool.9.note' '16 categories'))
    'A' = @((L 'window.tool.a' 'Guided correction (AutoFix)'), (L 'window.tool.a.note' 'Changes this PC, with your agreement'))
    'N' = @((L 'window.tool.n' 'AutoFix with a plan'), (L 'window.tool.n.note' 'Changes this PC. The plan needs the Internet'))
    'U' = @((L 'window.tool.u' 'Undo AutoFix'), (L 'window.tool.u.note' 'Puts this PC back as it was'))
    'P' = @((L 'window.tool.p' 'Run a procedure'), (L 'window.tool.p.note' 'Hardening, maintenance, new starter'))
    '5' = @((L 'window.tool.5' 'Install software'), (L 'window.tool.5.note' 'Changes this PC'))
    '6' = @((L 'window.tool.6' 'Join Azure AD'), (L 'window.tool.6.note' 'Changes this PC'))
    '7' = @((L 'window.tool.7' 'GlobalProtect VPN'), (L 'window.tool.7.note' 'Changes this PC'))
    'R' = @((L 'window.tool.r' 'Fleet dashboard'), (L 'window.tool.r.note' 'Every PC of a customer, over time'))
    'F' = @((L 'window.tool.f' 'Fleet report'), (L 'window.tool.f.note' 'The last 90 days together'))
    'D' = @((L 'window.tool.d' 'Dashboard of this PC'), (L 'window.tool.d.note' 'From the latest results'))
    '8' = @((L 'window.tool.8' 'Incident report'), (L 'window.tool.8.note' 'One HTML page'))
    'L' = @((L 'window.tool.l' 'Logs'), (L 'window.tool.l.note' 'Files on the stick'))
    'T' = @((L 'window.tool.t' 'Portable tools'), (L 'window.tool.t.note' 'HWiNFO64, CrystalDiskInfo, Nmap, Wireshark'))
    'Q' = @((L 'window.tool.q' 'Restart or shut down'), (L 'window.tool.q.note' 'Asks before it acts'))
    'SCAN' = @((L 'window.tool.scan' 'Scan of this PC'), (L 'window.tool.scan.note' 'Read-only: nothing is changed'))
}
$groups = @(Get-WindowToolGroup)
$groupText = @{
    read = (L 'window.group.read' 'Diagnose'); fix = (L 'window.group.fix' 'Correct')
    install = (L 'window.group.install' 'Install'); report = (L 'window.group.report' 'Follow up and report')
}

function New-RowButton {
    # Icon, title, note, and what stands on the right.
    param([string]$Tag, [string]$Icon, [string]$Title, [string]$Note, $Right, [string]$Initial = '')
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $win.FindResource('Row'); $b.Tag = $Tag
    [System.Windows.Automation.AutomationProperties]::SetName($b, "$Title. $Note")
    $d = New-Object System.Windows.Controls.DockPanel
    if ($Initial) {
        $box = New-Object System.Windows.Controls.Border
        $box.Width = 40; $box.Height = 40; $box.CornerRadius = 11
        $plus = $Initial -eq '+'
        $box.Background = Get-Brush $(if ($plus) { '#EAF1F8' } else { '#17365D' })
        $i = New-Text $Initial $(if ($plus) { '#1A6BBC' } else { '#FFFFFF' }) 15 'Semi' -Center
        $i.VerticalAlignment = 'Center'; $box.Child = $i; $box.Margin = '0,0,13,0'
    } else { $box = New-Icon $Icon; $box.Margin = '3,0,14,0' }
    [System.Windows.Controls.DockPanel]::SetDock($box, 'Left'); [void]$d.Children.Add($box)
    if ($null -ne $Right) { [System.Windows.Controls.DockPanel]::SetDock($Right, 'Right'); $Right.VerticalAlignment = 'Center'; [void]$d.Children.Add($Right) }
    $s = New-Object System.Windows.Controls.StackPanel
    $s.VerticalAlignment = 'Center'
    [void]$s.Children.Add((New-Text $Title '#0F1E36' 14 'Medium'))
    if ($Note) { [void]$s.Children.Add((New-Text $Note '#56647A' 12)) }
    [void]$d.Children.Add($s)
    $b.Content = $d
    return $b
}

function New-KeyCap {
    param([string]$Key)
    $b = New-Object System.Windows.Controls.Border
    $b.Background = Get-Brush '#E8EEF6'; $b.CornerRadius = 5; $b.Padding = '7,2'; $b.Margin = '10,0,0,0'
    $t = New-Text $Key '#40516A' 11.5; $t.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas'); $b.Child = $t
    return $b
}

function New-ToolRow {
    param($Item)
    $text = $toolText[$Item.Key]
    return (New-RowButton -Tag "tool:$($Item.Key)" -Icon $Item.Icon -Title $text[0] -Note $text[1] -Right (New-KeyCap $Item.Key))
}

function New-Card {
    param([string]$Title, [object[]]$Children, [string]$Margin = '0,0,0,16')
    $c = New-Object System.Windows.Controls.ContentControl
    $c.Style = $win.FindResource('Card'); $c.Margin = $Margin
    $s = New-Object System.Windows.Controls.StackPanel
    if ($Title) { $t = New-Text $Title '#0F1E36' 15 'Semi' '0,0,0,6'; [void]$s.Children.Add($t) }
    foreach ($e in @($Children | Where-Object { $null -ne $_ })) { [void]$s.Children.Add($e) }
    $c.Content = $s
    return $c
}

function Get-Length {
    # '16' or '1*'. Invariant: ConvertFromString reads numbers in the language of
    # the PC, and a French Windows refuses the point of 0.43.
    param([string]$Text)
    return [System.Windows.GridLength](New-Object System.Windows.GridLengthConverter).ConvertFromInvariantString($Text)
}

function New-Columns {
    # One stack of cards for each list given.
    param([object[]]$Stacks)
    $g = New-Object System.Windows.Controls.Grid
    foreach ($side in $Stacks) {
        foreach ($w in @('16', '1*')) {
            if ($w -eq '16' -and $g.ColumnDefinitions.Count -eq 0) { continue }
            $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = Get-Length $w; [void]$g.ColumnDefinitions.Add($c)
        }
        $s = New-Object System.Windows.Controls.StackPanel
        foreach ($e in @($side)) { [void]$s.Children.Add($e) }
        [System.Windows.Controls.Grid]::SetColumn($s, $g.ColumnDefinitions.Count - 1); [void]$g.Children.Add($s)
    }
    return $g
}

# ============================================================
# WHAT THE WINDOW SAYS
# ============================================================
$toastTimer = New-Object System.Windows.Threading.DispatcherTimer
$toastTimer.Add_Tick({ $toastTimer.Stop(); $ui.Toast.Visibility = 'Collapsed' })
function Show-Toast {
    param([string]$Text, [int]$Seconds = 6)
    $toastTimer.Interval = [TimeSpan]::FromSeconds($Seconds)
    $ui.ToastText.Text = $Text; $ui.Toast.Visibility = 'Visible'; $toastTimer.Stop(); $toastTimer.Start()
}

# ============================================================
# WHEN SOMETHING FAILS
# ============================================================
function Write-Fault {
    # The technical detail goes to the log. Returns where to find it, in words.
    param([string]$Place, $Record)
    try {
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $faultLog) -Force
        $line = '{0} [{1}] {2} | {3}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture), $Place, $Record.Exception.Message, ("$($Record.ScriptStackTrace)" -replace '\s*[\r\n]+\s*', ' < ')
        [System.IO.File]::AppendAllText($faultLog, "$line`r`n", (New-Object System.Text.UTF8Encoding($true)))
        return (L 'window.fault.log' 'The detail is in {file}.' @{ file = 'LOGS\window.log' })
    } catch { return (L 'window.fault.nolog' 'The detail could not be written to the stick: {error}' @{ error = $Record.Exception.Message }) }
}

function Invoke-Part {
    # Draws one part of a page. If it fails, the others are still drawn: the
    # fault is said once in plain words, and -PartElse stands in its place.
    param([string]$PartName, [scriptblock]$PartDo, [scriptblock]$PartElse)
    try { return (& $PartDo) } catch {
        $fault = "$PartName $($_.Exception.Message)"
        if (-not $App.Faults.ContainsKey($fault)) {
            $App.Faults[$fault] = $true
            Show-Toast ((L 'window.fault.part' 'Part of this page could not be shown. The rest works.') + ' ' + (Write-Fault $PartName $_)) 15
        }
    }
    if ($PartElse) { return (& $PartElse) }
}

function Get-ClueText {
    param($Suggestion)
    switch ($Suggestion.Kind) {
        'domain' { return (L 'window.clue.domain' 'domain {value}' @{ value = $Suggestion.Value }) }
        'tenant' { return (L 'window.clue.tenant' 'Microsoft Entra organisation "{value}"' @{ value = $Suggestion.Value }) }
        default  { return (L 'window.clue.owner' 'organisation registered in Windows, "{value}"' @{ value = $Suggestion.Value }) }
    }
}

function Get-SuggestionNote {
    param($Suggestion)
    switch ($Suggestion.Why) {
        'seen' { return (L 'window.suggest.seen' 'Another PC of this customer has the same clue.') }
        'name' { return (L 'window.suggest.name' 'This customer is already on the stick.') }
        default { return (L 'window.suggest.new' 'This would be a new customer.') }
    }
}

function Format-Rules {
    # "rule 9" or "rules 9, 10 and 15".
    param([object[]]$Number)
    $n = @($Number)
    $list = if ($n.Count -lt 2) { "$($n -join '')" } else { (@($n | Select-Object -First ($n.Count - 1)) -join ', ') + ' ' + (L 'window.and' 'and') + ' ' + $n[-1] }
    return (L 'window.rulelist' '{count|rule|rules} {list}' @{ count = $n.Count; list = $list })
}

function Get-Correction {
    # The defects of the last scan: those AutoFix can end, and the others.
    $all = @(); $cards = @{}
    if (@($App.State.Scans).Count -gt 0) { $all = @($App.State.Scans[-1].Corrections) }
    $page = @($App.State.Files | Where-Object { $_.Kind -eq 'cards' })
    if ($page.Count -gt 0) { $cards = Get-WindowGuideCard -Path $page[0].Path }
    return @{
        Auto = @($all | Where-Object { @($_.Fixes).Count -gt 0 }); Hand = @($all | Where-Object { @($_.Fixes).Count -eq 0 })
        Cards = $cards; Page = $(if ($page.Count -gt 0) { $page[0].Path } else { '' })
    }
}

function Open-Guide {
    # The guide, at the card of one rule. Windows drops the "#card" of a file it
    # opens by itself, so the browser is called by its name first.
    param([string]$Rule)
    $c = Get-Correction
    if (-not $c.Page) { Show-Page 'fix'; return }
    $card = ''
    if ($Rule -and $c.Cards.ContainsKey([int]$Rule)) { $card = '#' + $c.Cards[[int]$Rule] }
    if ($NoRun) { $App.Started += "guide $card"; return }
    try { Start-Process -FilePath 'msedge.exe' -ArgumentList ('"' + ([uri]$c.Page).AbsoluteUri + $card + '"') -ErrorAction Stop }
    catch { Start-Process -FilePath $c.Page }
}

function Open-Windows {
    # A page of Windows itself. Kivigi changes nothing there.
    param([string]$Place)
    if ($NoRun) { $App.Started += "windows $Place"; return }
    switch ($Place) {
        'storage'   { Start-Process -FilePath 'ms-settings:storagesense' }
        'bitlocker' { Start-Process -FilePath 'control.exe' -ArgumentList '/name Microsoft.BitLockerDriveEncryption' }
    }
}

function Get-DefectStep {
    # AutoFix is offered only for what it can end on this PC.
    $c = Get-Correction; $d = $App.State.Scans[-1].Defects
    $title = L 'window.next.defects' 'Correct {count} {count|defect|defects}.' @{ count = $d }
    $a = @($c.Auto | ForEach-Object { $_.Rule }); $h = @($c.Hand | ForEach-Object { $_.Rule })
    if ($a.Count -gt 0) {
        $text = if ($h.Count -eq 0) { L 'window.next.defects.auto' 'AutoFix can correct {rules}. Nothing changes without your agreement.' @{ rules = (Format-Rules $a) } }
                else { L 'window.next.defects.both' '{fix} with AutoFix ({rules}), {hand} with the command guide ({others}). Nothing changes without your agreement.' @{ fix = $a.Count; rules = (Format-Rules $a); hand = $h.Count; others = (Format-Rules $h) } }
        $go = if ($h.Count -eq 0) { 'tool:A' } else { 'page:fix' }
        $button = if ($h.Count -eq 0) { L 'window.next.defects.button' 'Open guided correction' } else { L 'window.next.defects.see' 'See the corrections' }
        return @($title, $text, $button, $go)
    }
    $first = @($h | Where-Object { $c.Cards.ContainsKey($_) })
    if ($first.Count -gt 0) {
        return @($title, (L 'window.next.defects.hand' 'AutoFix has no correction for {rules}. The command guide gives the steps, rule by rule. Then scan again.' @{ rules = (Format-Rules $h) }), (L 'window.next.defects.guide' 'Open the command guide'), "guide:$($first[0])")
    }
    return @($title, (L 'window.next.defects.report' 'AutoFix has no correction for {rules}. The report says what to do.' @{ rules = (Format-Rules $h) }), (L 'window.next.report.button' 'See the files'), 'page:prove')
}

function New-CorrectionCards {
    # One row per defect, with what corrects it.
    $c = Get-Correction; $out = @()
    $name = { param($n) (L 'window.fix.rule' 'Rule {number}: {name}' @{ number = $n; name = (Get-RuleName $n) }) }
    if ($c.Auto.Count -gt 0) {
        $out += New-Card (L 'window.fix.auto' '{count} {count|defect|defects} with AutoFix' @{ count = $c.Auto.Count }) @($c.Auto | ForEach-Object {
            New-RowButton -Tag 'tool:A' -Icon 'wrench' -Title (& $name $_.Rule) -Note (L 'window.fix.pick' 'In AutoFix, choose {ids}' @{ ids = ($_.Fixes -join ', ') }) })
    }
    if ($c.Hand.Count -gt 0) {
        $report = @($App.State.Files | Where-Object { $_.Kind -eq 'pdf' -or $_.Kind -eq 'html' })
        $out += New-Card (L 'window.fix.hand' '{count} {count|defect|defects} by hand: AutoFix has no correction' @{ count = $c.Hand.Count }) @($c.Hand | ForEach-Object {
            if ($c.Cards.ContainsKey($_.Rule)) { New-RowButton -Tag "guide:$($_.Rule)" -Icon 'square-terminal' -Title (& $name $_.Rule) -Note (L 'window.fix.card' 'Opens its card in the command guide') }
            else { New-RowButton -Tag $(if ($report.Count -gt 0) { "open:$($report[0].Path)" } else { 'page:prove' }) -Icon 'file-text' -Title (& $name $_.Rule) -Note (L 'window.fix.report' 'The report says what to do') }
        })
    }
    return $out
}

function Get-NextText {
    # Title, sentence, button, and what the button does.
    $n = $App.State.Next; $s = @($App.State.Scans); $d = 0
    if ($s.Count -gt 0) { $d = $s[-1].Defects }
    $scan = L 'window.next.scan.button' 'Scan this PC'
    switch ($n.Why) {
        'admin'   { return @((L 'window.next.admin' 'Reopen as administrator.'), (L 'window.next.admin.text' 'Without these rights, encryption, accounts and audit settings cannot be read. Their rules would stay unread.'), (L 'window.next.admin.button' 'Reopen as administrator'), 'elevate') }
        'client'  {
            $g = $App.State.Suggestion
            if ($null -ne $g) { return @((L 'window.next.suggest' 'Is this {client}?' @{ client = $g.Client }), ((L 'window.next.suggest.found' 'Found on this PC: {clue}.' @{ clue = (Get-ClueText $g) }) + ' ' + (Get-SuggestionNote $g)), (L 'window.next.suggest.button' 'Yes, choose {client}' @{ client = $g.Client }), "client:$($g.Client)") }
            $why = if (@($App.State.Fact.Clues | Where-Object { $_ }).Count -eq 0) { L 'window.next.client.noclue' 'Windows does not say which company owns this PC. Choose the customer once: Kivigi will then recognise this PC.' }
                   else { L 'window.next.client.text' 'This PC is not known yet. Its history will be filed under the customer you choose.' }
            return @((L 'window.next.client' 'Choose the customer.'), $why, (L 'window.next.client.button' 'Choose the customer'), 'client')
        }
        'first'   { return @((L 'window.next.first' 'Make the first scan.'), (L 'window.next.first.text' 'It will be the starting point. Nothing is changed during a scan.'), $scan, 'tool:SCAN') }
        'old'     { return @((L 'window.next.old' 'Scan this PC.'), (L 'window.next.old.text' 'The last scan is {count} days old. Nothing is changed during a scan.' @{ count = $n.Days }), $scan, 'tool:SCAN') }
        'changed' { return @((L 'window.next.changed' 'Scan again to confirm.'), (L 'window.next.changed.text' 'AutoFix changed this PC after the last scan. Only a new scan says whether the corrections hold.'), $scan, 'tool:SCAN') }
        'defects' { return (Get-DefectStep) }
        'reread'  { return @((L 'window.next.report' 'Hand over the report.'), (L 'window.next.reread.text' 'The corrections were read again. {count} {count|defect remains|defects remain}, to be handled with the command guide.' @{ count = $d }), (L 'window.next.report.button' 'See the files'), 'page:prove') }
        default   { return @((L 'window.next.report' 'Hand over the report.'), (L 'window.next.clean.text' 'The last scan found no defect on this PC.'), (L 'window.next.report.button' 'See the files'), 'page:prove') }
    }
}

function Get-ClientLabel {
    if (-not $App.State.HasClient) { return (L 'window.client.none' 'No customer chosen') }
    if (-not $App.State.Client) { return (L 'window.client.without' 'Without a customer') }
    return $App.State.Client
}

function Get-DefectText { param([int]$Count) return (L 'window.defects' '{count} {count|defect|defects}' @{ count = $Count }) }

function Show-Head {
    $pc = $App.State.Fact.Hostname; $s = @($App.State.Scans)
    $ui.Head.Text = switch ($App.State.Trend) {
        'none'   { L 'window.head.new' '{pc} is new here.' @{ pc = $pc } }
        'worse'  { L 'window.head.worse' '{pc} has got worse since {date}.' @{ pc = $pc; date = (Format-Day $s[-2].At) } }
        'better' { L 'window.head.better' '{pc} is better than on {date}.' @{ pc = $pc; date = (Format-Day $s[-2].At) } }
        'same'   { L 'window.head.same' '{pc} has not changed since {date}.' @{ pc = $pc; date = (Format-Day $s[-2].At) } }
        default  { L 'window.head.count' '{pc}: {defects} on {date}.' @{ pc = $pc; defects = (Get-DefectText $s[-1].Defects); date = (Format-Day $s[-1].At) } }
    }
    $ui.Sub.Text = if (-not $App.State.HasClient) { Get-ClientLabel }
        elseif ($s.Count -eq 0) { L 'window.sub.none' '{client}. No scan of this PC on the stick.' @{ client = (Get-ClientLabel) } }
        else { L 'window.sub.known' 'PC recognised: {count} {count|scan|scans} on the stick. {client}.' @{ count = $App.State.ScanCount; client = (Get-ClientLabel) } }
    if ($App.State.Warning) { $ui.Sub.Text += ' ' + (L 'window.sub.warning' 'The AutoFix records could not be read: {error}' @{ error = $App.State.Warning }) }
}

function Format-Length {
    param([double]$Seconds)
    $t = [TimeSpan]::FromSeconds([math]::Max(0, [math]::Floor($Seconds)))
    if ($t.TotalMinutes -lt 1) { return (L 'window.time.seconds' '{s} s' @{ s = $t.Seconds }) }
    return (L 'window.time.minutes' '{m} min {s} s' @{ m = [int][math]::Floor($t.TotalMinutes); s = $t.Seconds })
}

function Set-Note {
    # How the last thing ended. It stays until the next one starts.
    param([string]$Kind = '', [string]$Text = '', [string]$Log = '')
    $App.Note = if ($Text) { @{ Kind = $Kind; Text = $Text; Log = $Log } } else { $null }
    $win.TaskbarItemInfo.ProgressState = if ($Kind -eq 'bad') { 'Error' } else { 'None' }
    $win.TaskbarItemInfo.ProgressValue = 1
}

function Show-Note {
    $n = $App.Note
    $ui.Note.Visibility = if ($null -ne $n) { 'Visible' } else { 'Collapsed' }
    if ($null -eq $n) { return }
    $ui.NoteDot.Fill = Get-Brush $(if ($n.Kind -eq 'bad') { '#FFB45C' } else { '#57D9B0' })
    $ui.NoteText.Text = $n.Text
    $log = $n.Log -and (Test-Path -LiteralPath $n.Log)
    $ui.NoteLog.Visibility = if ($log) { 'Visible' } else { 'Collapsed' }
    $ui.NoteLog.Tag = if ($log) { "open:$($n.Log)" } else { '' }
}

function Show-Progress {
    # The five steps of the scan, as the scan itself reports them.
    $names = @{
        security = (L 'window.step.security' 'Security'); health = (L 'window.step.health' 'Health of the PC'); network = (L 'window.step.network' 'Network')
        rules = (L 'window.step.rules' 'The 42 ANSSI rules'); report = (L 'window.step.report' 'Report')
    }
    $p = $App.Progress
    $since = if ($null -ne $p) { $p.Started } else { $App.BusySince }
    $ui.HeroText.Text = L 'window.busy.scan.text' 'Running for {time}. Nothing is changed on this PC.' @{ time = (Format-Length ((Get-Date) - $since).TotalSeconds) }
    $ui.HeroSteps.Children.Clear()
    foreach ($id in @('security', 'health', 'network', 'rules', 'report')) {
        $s = $null
        if ($null -ne $p) { $s = @($p.Steps | Where-Object { $_.Id -eq $id })[0] }
        $state = if ($null -ne $s) { $s.State } else { 'waiting' }
        $row = New-Object System.Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'; $row.Margin = '0,3'
        $dot = New-Object System.Windows.Shapes.Ellipse
        $dot.Width = 11; $dot.Height = 11; $dot.Margin = '0,1,11,0'; $dot.VerticalAlignment = 'Center'; $dot.StrokeThickness = 2
        $dot.Stroke = Get-Brush $(switch ($state) { 'done' { '#57D9B0' } 'failed' { '#FFB45C' } 'running' { '#75BAFF' } default { '#4475A7' } })
        if ($state -ne 'waiting') { $dot.Fill = $dot.Stroke }
        $word = switch ($state) {
            'done'    { L 'window.step.done' 'done in {time}' @{ time = (Format-Length $s.Seconds) } }
            'failed'  { L 'window.step.failed' 'no result' }
            'running' { L 'window.step.running' 'in progress' }
            default   { '' }
        }
        [void]$row.Children.Add($dot)
        [void]$row.Children.Add((New-Text $names[$id] $(if ($state -eq 'waiting') { '#9DB6D3' } else { '#FFFFFF' }) 14 $(if ($state -eq 'running') { 'Semi' } else { 'Body' }) '0,0,10,0'))
        [void]$row.Children.Add((New-Text $word '#CADBED' 13))
        [void]$ui.HeroSteps.Children.Add($row)
    }
}

function Show-Hero {
    $busy = [bool]$App.BusyTool
    Show-Note
    $ui.HeroSteps.Visibility = if ($App.BusyTool -eq 'SCAN') { 'Visible' } else { 'Collapsed' }
    $ui.HeroBusy.Visibility = if ($busy) { 'Visible' } else { 'Collapsed' }
    $ui.HeroAct.Visibility  = if ($busy) { 'Collapsed' } else { 'Visible' }
    if ($busy) {
        $ui.Why.Visibility = 'Collapsed'
        $ui.HeroKicker.Text = L 'window.busy' 'In progress'
        if ($App.BusyTool -eq 'SCAN') {
            $ui.HeroTitle.Text = L 'window.busy.scan' 'Kivigi is reading this PC.'
            Show-Progress
        } else {
            $ui.HeroTitle.Text = L 'window.busy.tool' '{tool} is open.' @{ tool = $toolText[$App.BusyTool][0] }
            $ui.HeroText.Text  = L 'window.busy.tool.text' 'Go on in the other window. This one reads the PC again when you close it.'
        }
        return
    }
    $t = Get-NextText
    $ui.HeroKicker.Text = L 'window.next' 'Next step'
    $ui.OtherButton.Visibility = if ($App.State.Next.Why -eq 'client' -and $null -ne $App.State.Suggestion) { 'Visible' } else { 'Collapsed' }
    $ui.HeroTitle.Text = $t[0]; $ui.HeroText.Text = $t[1]; $ui.HeroButtonText.Text = $t[2]; $ui.HeroButton.Tag = $t[3]
    [System.Windows.Automation.AutomationProperties]::SetName($ui.HeroButton, $t[2])
    $ui.Why.Visibility = if ($App.WhyOpen) { 'Visible' } else { 'Collapsed' }
    $ui.WhyList.Children.Clear()
    [void]$ui.WhyList.Children.Add((New-Text (L 'window.why.intro' 'Kivigi follows six rules, in this order:') '#CADBED' 13 'Body' '0,0,0,3'))
    $rules = @(
        (L 'window.why.1' 'Not administrator: reopen Kivigi'), (L 'window.why.2' 'No customer: choose one'),
        (L 'window.why.3' 'No scan, or more than 7 days old: scan'), (L 'window.why.4' 'Changed by AutoFix since the scan: scan again'),
        (L 'window.why.5' 'Defects not yet handled: correct'), (L 'window.why.6' 'Otherwise: hand over the report'))
    for ($i = 1; $i -le 6; $i++) {
        $now = $App.State.Next.Rule -eq $i
        [void]$ui.WhyList.Children.Add((New-Text ("$i.  " + $rules[$i - 1]) $(if ($now) { '#FFFFFF' } else { '#CADBED' }) 13 $(if ($now) { 'Semi' } else { 'Body' }) '0,1'))
    }
}

# The drawings have a file of their own.
. (Join-Path $coreDir 'Kivigi-WindowScene.ps1')

# ============================================================
# THIS PC AND WHAT IS CONNECTED TO IT, LIVE
# ============================================================
function Format-Size {
    param($Gb)
    if ($null -eq $Gb) { return (L 'window.fact.unknown' 'not read') }
    # As Explorer writes it: 1 TB is 1024 GB, and nothing is rounded up.
    if ([double]$Gb -ge 1000) { return (L 'window.size.tb' '{size} TB' @{ size = ([math]::Floor([double]$Gb / 10.24) / 100).ToString('0.##', $script:Culture) }) }
    if ([double]$Gb -ge 100) { $Gb = [math]::Floor([double]$Gb) }
    return (L 'window.fact.gb' '{size} GB' @{ size = ([double]$Gb).ToString($(if ([double]$Gb -ge 100) { '0' } else { '0.#' }), $script:Culture) })
}

function Get-VolumeName {
    # As Explorer names it: "PISO (D:)", or what it is when it has no name.
    param($Volume, [bool]$Outside)
    $label = "$($Volume.label)".Trim()
    if ($label) { return "$label ($($Volume.letter))" }
    if ($Outside) { return (L 'window.disk.usb' 'USB drive ({letter})' @{ letter = $Volume.letter }) }
    return (L 'window.disk.local' 'Local disk ({letter})' @{ letter = $Volume.letter })
}

function Get-DiskName {
    # The names of its volumes, and its model when it has no letter.
    param($Disk)
    $v = @($Disk.volumes | Where-Object { $_ -and $_.letter })
    if ($v.Count -gt 0) { return (@($v | ForEach-Object { Get-VolumeName $_ ([bool]$Disk.outside) }) -join ', ') }
    if ($Disk.model) { return "$($Disk.model)" }
    return (L 'window.disk.noname' 'Disk without a name')
}

function Get-DiskModel {
    # What stands behind the letter, or that it was not read.
    param($Disk)
    switch ("$($Disk.how)") {
        'volume' { return (L 'window.disk.behind' 'Disk behind it: not read') }
        'pool'   { return (L 'window.disk.pool' 'Several disks joined as one') }
        'file'   { return (L 'window.disk.file' 'A file mounted as a disk') }
    }
    return "$($Disk.model)"
}

function Get-DiskKey { param($Disk) return "$($Disk.model)|$(@($Disk.volumes | Where-Object { $_ } | ForEach-Object { $_.letter }) -join ',')" }

function Get-GaugeColor {
    # The same rule as the advice. Memory has no such rule: nine tenths.
    param([string]$Key, $Free, $Total)
    $v = $null; if ($null -ne $App.Hardware) { $v = @($App.Hardware.disks | Where-Object { $_ -and -not $_.outside } | ForEach-Object { $_.volumes } | Where-Object { $_ -and $_.letter -eq $Key })[0] }
    if ($null -eq $v) { return $(if ([double]$Free / [double]$Total -lt 0.1) { '#E5484D' } else { '#1A6BBC' }) }
    switch (Get-SpaceLevel $Free $Total ([bool]$v.system)) { 'full' { return '#E5484D' } 'tight' { return '#D98A00' } }
    return '#1A6BBC'
}

function Set-Gauge {
    # The bar and the words of one tile. They change in place, every few seconds.
    param([string]$Key, $Free, $Total)
    if ($null -eq $Free -or -not $Total) { return }
    $used = [math]::Max([double]0, [math]::Min([double]1, 1 - [double]$Free / [double]$Total))
    # The same figure may stand twice: in the drawing and on its card.
    foreach ($g in @($App.Gauge[$Key], $App.Gauge["s:$Key"])) {
        if ($null -eq $g) { continue }
        $g.Text.Text = L 'window.live.free' '{free} free of {total}' @{ free = (Format-Size $Free); total = (Format-Size $Total) }
        $g.Full.Width = New-Object System.Windows.GridLength([math]::Max([double]0.001, $used), [System.Windows.GridUnitType]::Star)
        $g.Rest.Width = New-Object System.Windows.GridLength([math]::Max([double]0.001, 1 - $used), [System.Windows.GridUnitType]::Star)
        $g.Bar.Background = Get-Brush (Get-GaugeColor $Key $Free $Total)
    }
}

function New-Gauge {
    # The bar. Its words are placed by the caller.
    param([string]$Key, $Words, $Free, $Total)
    $line = New-Object System.Windows.Controls.Grid; $line.Height = 5; $line.Margin = '0,6,0,3'
    $full = New-Object System.Windows.Controls.ColumnDefinition; $rest = New-Object System.Windows.Controls.ColumnDefinition
    $line.ColumnDefinitions.Add($full); $line.ColumnDefinitions.Add($rest)
    $back = New-Object System.Windows.Controls.Border; $back.Background = Get-Brush '#C9D6E6'; $back.CornerRadius = 2.5; [System.Windows.Controls.Grid]::SetColumnSpan($back, 2)
    $bar = New-Object System.Windows.Controls.Border; $bar.CornerRadius = 2.5
    [void]$line.Children.Add($back); [void]$line.Children.Add($bar)
    $App.Gauge[$Key] = @{ Text = $Words; Full = $full; Rest = $rest; Bar = $bar }
    Set-Gauge $Key $Free $Total
    return $line
}

function Get-LockKey {
    # The encryption of a volume, and why it is not known when it is not.
    param($Volume)
    $why = "$($Volume.why)"
    if ($Volume.encryption -ne 'unread' -or -not $why) { return "$($Volume.encryption)" }
    if ($why -eq 'refused' -and -not $App.State.Fact.IsAdmin) { $why = 'rights' }
    return "unread-$why"
}

function New-LockLine {
    param([string]$Lock)
    $text = switch ($Lock) {
        'on'     { L 'window.live.crypt.on' 'Encrypted' }
        'off'    { L 'window.live.crypt.off' 'Not encrypted' }
        'locked' { L 'window.live.crypt.locked' 'Encrypted and locked' }
        'paused' { L 'window.live.crypt.paused' 'Encrypted, protection suspended' }
        'busy'   { L 'window.live.crypt.busy' 'Encryption not finished' }
        'unread-rights'   { L 'window.live.crypt.rights' 'Encryption not read: needs administrator rights' }
        'unread-refused'  { L 'window.live.crypt.refused' 'Encryption not read: Windows did not answer' }
        'unread-dynamic'  { L 'window.live.crypt.dynamic' 'No BitLocker here: it does not work on a dynamic disk' }
        'unread-unlisted' { L 'window.live.crypt.unlisted' 'Encryption not read: BitLocker does not list this drive' }
        default  { L 'window.live.crypt.unread' 'Encryption not read' }
    }
    $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = '0,3,0,0'
    $color = $(if ($Lock -in @('off', 'paused', 'busy', 'unread-dynamic')) { '#8A5200' } elseif ($Lock -in @('on', 'locked')) { '#0B6B52' } else { '#56647A' })
    $k = New-Icon $(if ($Lock -eq 'off') { 'lock-open' } else { 'lock-keyhole' }) $color 13; $k.Margin = '0,2,5,0'; $k.VerticalAlignment = 'Top'; [System.Windows.Controls.DockPanel]::SetDock($k, 'Left')
    [void]$row.Children.Add($k); [void]$row.Children.Add((New-Text $text $color 12.5))
    return $row
}

function Get-ScreenName {
    param([object[]]$Screen)
    return @($Screen | ForEach-Object { if ($_.inside) { L 'window.live.screen.inside' 'Built-in screen' } elseif ($_.name) { $_.name } else { L 'window.live.screen.noname' 'Screen without a name' } })
}

function New-Tile {
    # One thing in the PC or connected to it. Gauges: key, prefix, free, total.
    param([string]$Icon, [string]$Title, [string]$Note, [string]$Sub = '', [object[]]$Gauges = @(), [string]$Lock = '', [string]$Mark = '', [switch]$Fresh, [switch]$Bad)
    $b = New-Object System.Windows.Controls.Border
    $b.Background = Get-Brush '#F4F7FB'; $b.CornerRadius = 11; $b.Padding = '12,9'; $b.Margin = '5'; $b.BorderThickness = 1.5
    $b.BorderBrush = Get-Brush $(if ($Bad) { '#E5484D' } elseif ($Fresh) { '#14A37F' } else { '#E2E8F1' })
    $d = New-Object System.Windows.Controls.DockPanel
    $i = New-Icon $Icon '#1A6BBC' 24; $i.Margin = '0,1,11,0'; $i.VerticalAlignment = 'Top'
    [System.Windows.Controls.DockPanel]::SetDock($i, 'Left'); [void]$d.Children.Add($i)
    $s = New-Object System.Windows.Controls.StackPanel
    $t = New-Text $Title '#0F1E36' 13.5 'Semi' -OneLine
    [void]$s.Children.Add($t)
    if ($Mark) { [void]$s.Children.Add((New-Text $Mark '#0B6B52' 12 'Semi' '0,1,0,0' -OneLine)) }
    foreach ($x in @($Sub, $Note)) { if ($x) { [void]$s.Children.Add((New-Text $x '#56647A' 12.5 'Body' '0,1,0,0' -OneLine)) } }
    foreach ($g in $Gauges) {
        $words = New-Text '' '#56647A' 12.5 -OneLine
        [void]$s.Children.Add((New-Gauge -Key $g.Key -Words $words -Free $g.Free -Total $g.Total))
        $row = New-Object System.Windows.Controls.DockPanel
        if ($g.Name) { $n = New-Text $g.Name '#0F1E36' 12.5 'Semi' '0,0,6,0'; [System.Windows.Controls.DockPanel]::SetDock($n, 'Left'); [void]$row.Children.Add($n) }
        [void]$row.Children.Add($words); [void]$s.Children.Add($row)
    }
    if ($Lock) { [void]$s.Children.Add((New-LockLine $Lock)) }
    [void]$d.Children.Add($s); $b.Child = $d
    $b.ToolTip = @(@($Title, $Mark, $Sub, $Note) | Where-Object { $_ }) -join "`n"
    if ($Fresh) { Start-Fade $b 0 600 }
    return $b
}

function New-DiskTile {
    param($Disk, [object[]]$Added = @(), [object[]]$Fresh = @())
    $v = @($Disk.volumes | Where-Object { $null -ne $_ })
    $read = @($v | Where-Object { $_.size })
    $gauges = @($read | ForEach-Object { @{ Key = $_.letter; Name = $(if ($v.Count -gt 1) { $_.letter } else { '' }); Free = $_.free; Total = $_.size } })
    # One word for the disk: the weakest of its volumes.
    $lock = ''
    foreach ($x in @('on', 'locked', 'unread', 'busy', 'paused', 'off')) { $q = @($v | Where-Object { $_.encryption -eq $x }); if ($q.Count -gt 0) { $lock = Get-LockKey $q[0] } }
    $mark = ''
    if ($Disk.own) { $mark = L 'window.live.own' 'The Kivigi drive' }
    elseif ($Added -contains $Disk) { $mark = L 'window.live.new' 'New since the scan' }
    $kind = if ($Disk.outside) { L 'window.live.kind.outside' 'External' } else { $Disk.kind }
    $health = switch ($Disk.health) {
        'good'    { L 'window.live.health.good' 'healthy' }
        'warning' { L 'window.live.health.warning' 'Windows warns about it' }
        'bad'     { L 'window.live.health.bad' 'faulty' }
        default   { L 'window.live.health.unread' 'health not read' }
    }
    return (New-Tile -Icon $(if ($Disk.outside) { 'usb' } else { 'hard-drive' }) -Title (Get-DiskName $Disk) -Mark $mark -Sub $(if ($v.Count -gt 0) { Get-DiskModel $Disk } else { '' }) -Note (@(@($kind, (Format-Size $Disk.size), $health) | Where-Object { $_ }) -join ', ') `
        -Gauges $gauges -Lock $lock -Fresh:($Fresh -contains $Disk) -Bad:($Disk.health -in @('warning', 'bad')))
}

function Get-PlugText {
    # One sentence when a drive is plugged in: what matters about it here.
    param($Disk)
    $name = Get-DiskName $Disk; $v = @($Disk.volumes | Where-Object { $_ })
    $has = { param($State) @($v | Where-Object { $_.encryption -eq $State }).Count -gt 0 }
    if (@(Get-DefectRule) -contains 15) { return (L 'window.plug.run' '{disk} is plugged in. On this PC a USB stick can start a program: correct rule 15 before you use it.' @{ disk = $name }) }
    if (& $has 'off') { return (L 'window.plug.open' '{disk} is not encrypted: put no customer data on it.' @{ disk = $name }) }
    if (& $has 'locked') { return (L 'window.plug.locked' '{disk} is encrypted and locked. Open it in Explorer to type its password.' @{ disk = $name }) }
    $free = @($v | Where-Object { $_.size })[0]
    if ($null -eq $free) { return (L 'window.plug.plain' '{disk} is plugged in.' @{ disk = $name }) }
    if (& $has 'on') { return (L 'window.plug.safe' '{disk} is encrypted. {free} free.' @{ disk = $name; free = (Format-Size $free.free) }) }
    return (L 'window.plug.free' '{disk} is plugged in, {free} free. Its encryption was not read.' @{ disk = $name; free = (Format-Size $free.free) })
}

function Test-CanEncrypt { return ("$($App.State.Fact.Windows)" -and "$($App.State.Fact.Windows)" -notmatch '(?i)\b(home|famille|core)\b') }

function Get-AdviceText {
    # What to do, why, and the action that opens the right place.
    param($Advice)
    $d = $Advice.Disk; $v = $Advice.Volume; $n = @($Advice.Rules)
    $where = if ($null -ne $d) { Get-DiskName $d } else { '' }
    $one = if ($null -ne $v) { Get-VolumeName $v ([bool]$d.outside) } else { $where }
    $day = ''; if (@($App.State.Scans).Count -gt 0) { $day = Format-Day $App.State.Scans[-1].At }
    # Whole gigabytes: the exact figure moves every few seconds beside it.
    $gb = { param($x) Format-Size $(if ([double]$x -ge 10) { [math]::Floor([double]$x) } else { $x }) }
    $space = @((L 'window.do.storage' 'Open the storage settings of Windows'), 'windows:storage')
    $lock = if (Test-CanEncrypt) { @((L 'window.do.bitlocker' 'Open BitLocker'), 'windows:bitlocker') } else { @((L 'window.do.noencrypt' 'This edition of Windows cannot encrypt it'), '') }
    $pace = ''
    if ($null -ne $Advice.Pace) { $pace = L 'window.advice.pace.why' 'Estimate from {count} scans since {date}: about {size} less each week.' @{ count = $Advice.Pace.Scans; date = (Format-Day $Advice.Pace.Since); size = (Format-Size $Advice.Pace.PerWeek) } }
    $title = ''; $why = ''; $go = @('', '')
    if ($n.Count -gt 0) {
        # A correction that AutoFix can make comes first, when there is one.
        $c = Get-Correction; $auto = @($c.Auto | ForEach-Object { $_.Rule }); $first = @(@($n | Where-Object { $auto -contains $_ }) + $n)[0]
        $m = Get-Measure $first
        $how = if ($auto -contains $first) { L 'window.fix.by.auto' 'AutoFix' } elseif ($c.Cards.ContainsKey([int]$first)) { L 'window.fix.by.guide' 'Command guide' } else { L 'window.fix.by.report' 'By hand, see the report' }
        if ($m.Time) { $how = L 'window.fix.about' '{how}, about {time}' @{ how = $how; time = ($m.Time -replace ' ', [string][char]0xA0) } }
        $go = @((L 'window.advice.go' '{rule}: {how}' @{ rule = "R$first"; how = $how }), "rule:$first")
        $title = $m.Before; $why = $m.Risk; if ($why -notmatch '[.!?]$') { $why += '.' }
    }
    switch ($Advice.Kind) {
        'stick' {
            $title = L 'window.advice.stick' '{disk} is plugged in, and a USB stick can start a program here' @{ disk = $where }
            $why = if (@($d.volumes | Where-Object { $_ -and $_.encryption -eq 'off' }).Count -gt 0) { L 'window.advice.stick.open' 'It is not encrypted: whoever had it in hand could put a program on it.' } else { L 'window.advice.stick.why' 'What it holds can start as soon as it is plugged in.' }
        }
        'chain' {
            $title = switch ($n -join '-') {
                '15-29-11' { L 'window.chain.15.29.11' 'A USB stick can reach the passwords' }
                '12-29-11' { L 'window.chain.12.29.11' 'Whoever switches this PC on can reach the passwords' }
                '15-29'    { L 'window.chain.15.29' 'A USB stick can start a program with every right' }
                '12-29'    { L 'window.chain.12.29' 'Whoever switches this PC on can get every right' }
                '8-9'      { L 'window.chain.8.9' 'The shares open to someone without a name' }
                '21-10'    { L 'window.chain.21.10' 'A password captured on the network is quickly guessed' }
                '29-11'    { L 'window.chain.29.11' 'A program can read the passwords in silence' }
                '10-9'     { L 'window.chain.10.9' 'One guessed password opens the shared folders' }
            }
            $parts = @($n | ForEach-Object { "$((Get-Measure $_).Before) (R$_)" }) -join ', '
            $why = L 'window.chain.why' '{parts}. Correcting one of them breaks the chain.' @{ parts = $parts }
        }
        'fault' {
            $title = L 'window.advice.fault' 'Copy the data of {disk}' @{ disk = $where }
            $why = L 'window.advice.fault.why' 'Windows reports a problem on this disk. It may stop without warning.'
            $go = @((L 'window.do.smart' 'Read its SMART health'), 'tool:4')
        }
        { $_ -in @('full', 'tight') } {
            $title = if ($_ -eq 'full') { L 'window.advice.full' '{disk} is almost full: {free} free of {total}' @{ disk = $one; free = (& $gb $v.free); total = (Format-Size $v.size) } }
                     else { L 'window.advice.tight' 'Little room left on {disk}: {free} free of {total}' @{ disk = $one; free = (& $gb $v.free); total = (Format-Size $v.size) } }
            $why = if (-not $v.system) { L 'window.advice.room.data' 'Nothing more can be saved there once it is full.' }
                   elseif ([double]$v.free -lt 12) { L 'window.advice.room.update' 'A large Windows update takes 6 to 11 GB or more: it may fail.' }
                   else { L 'window.advice.room.system' 'Windows needs room to work and to update: a large update takes 6 to 11 GB or more.' }
            if ($pace) { $why = (L 'window.advice.pace' '{disk} would be full around {date}' @{ disk = $one; date = (Format-Day (Get-Date).AddDays($Advice.Pace.Days)) }) + '. ' + $pace }
            $r = $Advice.Room
            if ($null -ne $r) {
                $a = @{ disk = (Get-VolumeName $r $false); free = (& $gb $r.free) }
                # Files must not leave an encrypted disk for an open one unnoticed.
                $why += ' ' + $(if ($v.encryption -eq 'on' -and $r.why -eq 'dynamic') { L 'window.advice.room.dynamic' '{disk} has {free} free, but BitLocker cannot protect it.' $a }
                    elseif ($v.encryption -eq 'on' -and $r.encryption -eq 'off') { L 'window.advice.room.open' '{disk} has {free} free, but it is not encrypted.' $a }
                    elseif ($v.encryption -eq 'on' -and $r.encryption -eq 'unread') { L 'window.advice.room.unread' '{disk} has {free} free, but Kivigi does not know if it is encrypted.' $a } else { L 'window.advice.room.other' '{disk} has {free} free: files can move there.' $a })
            }
            $go = $space
        }
        'pace'    { $title = L 'window.advice.pace' '{disk} would be full around {date}' @{ disk = $one; date = (Format-Day (Get-Date).AddDays($Advice.Pace.Days)) }; $why = $pace; $go = $space }
        'own'     { $title = L 'window.advice.own' 'Encrypt the Kivigi drive, {disk}' @{ disk = $one }; $why = L 'window.advice.own.why' 'It holds the scans of your customers, and whoever finds it can read them.'; $go = $lock }
        'open'    { $title = L 'window.advice.open' '{disk} is not encrypted' @{ disk = $one }; $why = L 'window.advice.open.why' 'Whoever finds this drive can read it.'; $go = $lock }
        'added'   { $title = L 'window.advice.added' '{disk} is new here' @{ disk = $where }; $why = L 'window.advice.added.why' 'It was not there at the scan of {date}.' @{ date = $day } }
        'removed' { $title = L 'window.advice.removed' '{disk} is gone' @{ disk = $where }; $why = L 'window.advice.removed.why' 'It was there at the scan of {date}.' @{ date = $day } }
    }
    if ($Advice.New) { $why = (L 'window.advice.new' 'New since {date}.' @{ date = (Format-Day $App.State.Scans[-2].At) }) + ' ' + $why }
    return [PSCustomObject]@{ Title = $title; Why = $why; Action = $go[0]; Go = $go[1] }
}

function Get-SpaceKey {
    # Changes when the free space of a volume becomes a problem, or stops being one.
    param($Record)
    return (@($Record.disks | Where-Object { $_ -and -not $_.outside } | ForEach-Object { $_.volumes } | Where-Object { $_ } | ForEach-Object { "$($_.letter)$(Get-SpaceLevel $_.free $_.size ([bool]$_.system))" }) -join ' ')
}

function Show-Live {
    # Draws the PC again, when something came, went, or the page changed size.
    $h = $App.Hardware
    $ui.LiveTitle.Text = L 'window.live.title' 'This PC and what is connected to it'
    foreach ($p in @($ui.Inside, $ui.Outside, $ui.PcPicture)) { $p.Children.Clear() }
    $App.Gauge = @{}
    if ($null -eq $h) {
        $ui.LiveText.Text = L 'window.live.wait' 'Reading...'; $ui.Cable.Visibility = 'Collapsed'; $ui.ThenText.Visibility = 'Collapsed'
        Show-Scene; Show-Todo
        return
    }
    $ui.Cable.Visibility = 'Visible'
    $then = $App.State.Hardware
    $diff = Compare-HardwareDisk -Before $then -Now $h
    # What was plugged in while the window was open comes in gently.
    $fresh = @(); if ($null -ne $App.Seen) { $fresh = @((Compare-HardwareDisk -Before $App.Seen -Now $h).Added) }
    $App.Seen = $h
    foreach ($d in @($fresh | Where-Object { $_.outside })) { $App.Plugged[(Get-DiskKey $d)] = $App.HardwareAt }
    foreach ($k in @($App.Plugged.Keys)) { if (@($h.disks | Where-Object { $_ -and $_.outside -and (Get-DiskKey $_) -eq $k }).Count -eq 0) { $App.Plugged.Remove($k) } }
    if (-not $App.BusyTool) { foreach ($d in @($fresh | Where-Object { $_.outside } | Select-Object -First 1)) { Show-Toast (Get-PlugText $d) 12 } }

    # Inside.
    $none = L 'window.fact.unknown' 'not read'; $broken = L 'window.fact.broken' 'could not be shown'
    $in = @(); $out = @()
    $in += @(Invoke-Part 'processor' {
        if ($null -ne $h.processor) { New-Tile -Icon 'cpu' -Title $h.processor.name -Note (L 'window.live.cores' '{count} {count|core|cores}' @{ count = [int]$h.processor.cores }) }
        else { New-Tile -Icon 'cpu' -Title (L 'window.live.processor' 'Processor') -Note $none }
    } { New-Tile -Icon 'cpu' -Title (L 'window.live.processor' 'Processor') -Note $broken })
    $in += @(Invoke-Part 'memory' {
        if ($null -ne $h.memory) {
            $g = @(); if ($null -ne $h.memory.free) { $g = @(@{ Key = 'memory'; Name = ''; Free = $h.memory.free; Total = $h.memory.total }) }
            New-Tile -Icon 'memory-stick' -Title (L 'window.live.memory' 'Memory, {size}' @{ size = (Format-Size $h.memory.total) }) -Gauges $g
        } else { New-Tile -Icon 'memory-stick' -Title (L 'window.live.memory.name' 'Memory') -Note $none }
    } { New-Tile -Icon 'memory-stick' -Title (L 'window.live.memory.name' 'Memory') -Note $broken })
    if ($null -eq $h.disks) { $in += New-Tile -Icon 'hard-drive' -Title (L 'window.live.disks' 'Disks') -Note $none }
    foreach ($d in @($h.disks | Where-Object { $_ -and -not $_.outside })) { $in += @(Invoke-Part 'internal disk' { New-DiskTile $d $diff.Added $fresh } { New-Tile -Icon 'hard-drive' -Title "$($d.model)" -Note $broken }) }

    # Connected.
    foreach ($d in @($h.disks | Where-Object { $_ -and $_.outside })) { $out += @(Invoke-Part 'external drive' { New-DiskTile $d $diff.Added $fresh } { New-Tile -Icon 'usb' -Title "$($d.model)" -Note $broken }) }
    if ($null -eq $h.disks) { $out += New-Tile -Icon 'usb' -Title (L 'window.live.external' 'External drives') -Note $none }
    elseif (@($h.disks | Where-Object { $_.outside }).Count -eq 0) { $out += New-Tile -Icon 'usb' -Title (L 'window.live.nousb' 'No external drive') -Note (L 'window.live.nousb.note' 'One plugged in now would show here') }
    $out += @(Invoke-Part 'screens' {
        if ($null -eq $h.screens) { New-Tile -Icon 'monitor' -Title (L 'window.live.screens' 'Screens') -Note $none }
        else {
            $names = @(Get-ScreenName @($h.screens | Where-Object { $_ }))
            if ($names.Count -eq 1) { New-Tile -Icon 'monitor' -Title $names[0] -Note (L 'window.live.screen' 'Screen') }
            elseif ($names.Count -gt 1) { New-Tile -Icon 'monitor' -Title (L 'window.live.screen.count' '{count} screens' @{ count = $names.Count }) -Note ($names -join ', ') }
        }
    } { New-Tile -Icon 'monitor' -Title (L 'window.live.screens' 'Screens') -Note $broken })
    $out += @(Invoke-Part 'printers' {
        if ($null -eq $h.printers) { New-Tile -Icon 'printer' -Title (L 'window.live.printers' 'Printers') -Note $none }
        else {
            $names = @($h.printers | Where-Object { $_ } | ForEach-Object { $_.name })
            if ($names.Count -eq 1) { New-Tile -Icon 'printer' -Title $names[0] -Note $(if ($h.printers[0].default) { L 'window.live.printer.default' 'Default printer' } else { L 'window.live.printer' 'Printer' }) }
            elseif ($names.Count -gt 1) { New-Tile -Icon 'printer' -Title (L 'window.live.printer.count' '{count} printers' @{ count = $names.Count }) -Note ($names -join ', ') }
        }
    } { New-Tile -Icon 'printer' -Title (L 'window.live.printers' 'Printers') -Note $broken })
    $out += @(Invoke-Part 'network drives' {
        $shares = @($h.shares | Where-Object { $_ })
        if ($shares.Count -gt 0) { New-Tile -Icon 'network' -Title (L 'window.live.shares' '{count} network {count|drive|drives}' @{ count = $shares.Count }) -Note (@($shares | ForEach-Object { "$($_.letter) $($_.path)" }) -join ', ') }
    })
    foreach ($x in @(@($ui.Inside, $in), @($ui.Outside, $out))) {
        $n = @($x[1]).Count
        $columns = if (-not $App.Wide) { 1 } elseif ($n -in @(1, 2, 4)) { [math]::Min(2, $n) } elseif ($App.Huge) { 3 } else { 2 }
        # Each tile keeps its own height and goes to the column with the most room.
        $x[0].ColumnDefinitions.Clear(); $stacks = @(); $heights = @()
        for ($i = 0; $i -lt $columns; $i++) {
            $x[0].ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
            $s = New-Object System.Windows.Controls.StackPanel; $s.VerticalAlignment = 'Center'; [System.Windows.Controls.Grid]::SetColumn($s, $i)
            [void]$x[0].Children.Add($s); $stacks += $s; $heights += [double]0
        }
        foreach ($e in $x[1]) {
            $to = 0; for ($i = 1; $i -lt $columns; $i++) { if ($heights[$i] -lt $heights[$to]) { $to = $i } }
            $e.Measure((New-Object System.Windows.Size(240, 1000))); $heights[$to] += $e.DesiredSize.Height
            [void]$stacks[$to].Children.Add($e)
        }
    }

    # The PC in the middle: a laptop when it has a screen of its own.
    $laptop = @($h.screens | Where-Object { $_ -and $_.inside }).Count -gt 0
    $disc = New-Object System.Windows.Controls.Border
    $disc.Width = 92; $disc.Height = 92; $disc.CornerRadius = 46; $disc.Background = Get-Brush '#17365D'; $disc.BorderBrush = Get-Brush '#FFFFFF'; $disc.BorderThickness = 5
    $disc.Child = New-Icon $(if ($laptop) { 'laptop' } else { 'monitor' }) '#FFFFFF' 44
    [void]$ui.PcPicture.Children.Add($disc)
    [void]$ui.PcPicture.Children.Add((New-Text $App.State.Fact.Hostname '#0F1E36' 13.5 'Semi' '4,7,4,0' -Center))
    if ($App.State.Fact.Model) { [void]$ui.PcPicture.Children.Add((New-Text $App.State.Fact.Model '#56647A' 12 'Body' '4,0' -Center)) }

    Invoke-Part 'advice' { Show-Todo }
    $App.Levels = Get-SpaceKey $h

    # What the last scan saw, apart from what is there now.
    $ui.ThenText.Visibility = 'Collapsed'
    Invoke-Part 'last scan' {
        if (@($App.State.Scans).Count -gt 0) {
            $date = Format-Day $App.State.Scans[-1].At
            $ui.ThenText.Text = if ($null -eq $then -or $null -eq $then.disks) { L 'window.then.none' 'The scan of {date} did not record the drives. The next one will.' @{ date = $date } }
                else { L 'window.then.seen' 'At the scan of {date}: {inside} internal {inside|disk|disks}, {outside} external {outside|drive|drives}.' @{ date = $date; inside = @($then.disks | Where-Object { -not $_.outside }).Count; outside = @($then.disks | Where-Object { $_.outside -and -not $_.own }).Count } }
            $ui.ThenText.Visibility = 'Visible'
        }
    }
    Invoke-Part 'drawing' { Show-Scene -Fresh $fresh }
    Show-LiveTime
}

function Show-LiveTime {
    # The dot blinks once for each reading that really came in.
    if (Test-Motion) {
        $ui.LiveDot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation(0.25, 1, (New-Object System.Windows.Duration([TimeSpan]::FromMilliseconds(900))))))
    }
    if ($null -ne $App.HardwareAt) { $ui.LiveText.Text = L 'window.live.at' 'Live, read at {time}' @{ time = $App.HardwareAt.ToString($(if ($script:French) { 'HH:mm:ss' } else { 'h:mm:ss tt' }), $script:Culture) } }
}

function Set-Hardware {
    param($Record)
    $App.Hardware = $Record; $App.HardwareAt = Get-Date
    if ($App.Ready -and $App.Page -eq 'home') { Show-Live }
}

function Set-Pulse {
    # Free space and memory move in place: nothing jumps under the mouse.
    param($Pulse)
    $App.HardwareAt = $Pulse.At; $h = $App.Hardware
    if ($null -eq $h) { return }
    if ($null -ne $h.memory -and $null -ne $Pulse.Memory) { $h.memory.free = $Pulse.Memory; if ($App.Page -eq 'home') { Set-Gauge 'memory' $Pulse.Memory $h.memory.total } }
    foreach ($v in @($h.disks | Where-Object { $_ } | ForEach-Object { $_.volumes } | Where-Object { $_ -and $_.size })) {
        if ($Pulse.Free.ContainsKey($v.letter)) { $v.free = $Pulse.Free[$v.letter]; if ($App.Page -eq 'home') { Set-Gauge $v.letter $v.free $v.size } }
    }
    if ($App.Page -eq 'home') {
        Show-LiveTime; $levels = Get-SpaceKey $h
        if ($levels -ne $App.Levels) { $App.Levels = $levels; Invoke-Part 'advice' { Show-Todo } }
    }
}

function Watch-Hardware {
    # Every 3 seconds, a quick look away from the window's own thread. All is
    # read again when a drive came or went, and otherwise every two minutes.
    $job = $App.Live
    if ($null -ne $job) {
        if (-not $job.Handle.IsCompleted) { return }
        $App.Live = $null; $App.LiveAt = Get-Date
        $got = $null
        try { $got = @($job.Shell.EndInvoke($job.Handle))[-1] } catch {
            if (-not $App.Faults.ContainsKey('reading')) { $App.Faults['reading'] = $true; $null = Write-Fault 'reading this PC' $_ }
        } finally { $job.Shell.Dispose() }
        if ($null -eq $got) {
            if ($null -eq $App.Hardware) { $ui.LiveText.Text = L 'window.live.failed' 'This PC could not be read. Trying again...' }
            return
        }
        if ($null -ne $got.Record) { $App.LiveKey = $got.Pulse.Key; $App.FullAt = Get-Date; Set-Hardware $got.Record } else { Set-Pulse $got.Pulse }
        return
    }
    if ($win.WindowState -eq 'Minimized' -or $App.Page -ne 'home' -or ((Get-Date) - $App.LiveAt).TotalSeconds -lt 3) { return }
    if ($null -eq $App.LiveSpace) { $App.LiveSpace = [runspacefactory]::CreateRunspace(); $App.LiveSpace.Open() }
    $ps = [System.Management.Automation.PowerShell]::Create(); $ps.Runspace = $App.LiveSpace
    # A scan reads the same PC: leave it the time.
    $old = $null -eq $App.Hardware -or ($null -eq $App.Busy -and ((Get-Date) - $App.FullAt).TotalSeconds -gt 120)
    [void]$ps.AddScript({
        param($Module, $Root, $Key, $Old)
        if (-not (Get-Module Kivigi-Hardware)) { Import-Module $Module -DisableNameChecking -ErrorAction Stop }
        $p = Get-HardwarePulse; $r = $null
        if ($Old -or $p.Key -ne $Key) { $r = Get-Hardware -Root $Root }
        [PSCustomObject]@{ Pulse = $p; Record = $r }
    }).AddArgument((Join-Path $coreDir 'Kivigi-Hardware.psm1')).AddArgument($Root).AddArgument($App.LiveKey).AddArgument($old)
    $App.Live = @{ Shell = $ps; Handle = $ps.BeginInvoke() }
}

function Show-Home {
    $st = $App.State; $s = @($st.Scans); $f = $st.Fact
    Show-Head; Show-Hero
    if ($s.Count -gt 0) {
        Add-Ring -Canvas $ui.Ring -Verdicts $s[-1].Verdicts -Dark -Explain
        $ui.RingCount.Text = "$($s[-1].Defects)"
        $ui.RingText.Text = L 'window.ring.text' 'Scan of {date}' @{ date = (Format-Day $s[-1].At) }
    } else {
        Add-Ring -Canvas $ui.Ring -Verdicts ('u' * 42) -Dark
        $ui.RingCount.Text = '?'
        $ui.RingText.Text = L 'window.ring.never' 'never scanned'
    }
    [System.Windows.Automation.AutomationProperties]::SetName($ui.Ring, "$($ui.RingCount.Text) $($ui.RingText.Text)")

    Show-Detail; Show-Live
    $ui.Past.Children.Clear()
    $none = $s.Count -eq 0
    $ui.PastNone.Visibility = if ($none) { 'Visible' } else { 'Collapsed' }
    $ui.PastBox.Visibility  = if ($none) { 'Collapsed' } else { 'Visible' }
    $days = @($s | ForEach-Object { $_.At.Date })
    foreach ($x in $s) {
        $day = Format-Day $x.At
        if (@($days | Where-Object { $_ -eq $x.At.Date }).Count -gt 1) { $day = $x.At.ToString('d MMM HH:mm', $script:Culture) }
        [void]$ui.Past.Children.Add((New-MiniRing $x.Verdicts "$($x.Defects)" $day (Get-DefectText $x.Defects)))
    }
    if (-not $none -and $s.Count -lt 4 -and $st.Next.Step -eq 'scan') {
        [void]$ui.Past.Children.Add((New-MiniRing ('u' * 42) '' (L 'window.past.today' 'Today') (L 'window.past.todo' 'to scan')))
    }
    # The line joins the first ring to the last.
    $n = [math]::Max(1, $ui.Past.Children.Count)
    $half = [math]::Max(0, $ui.PastBox.ActualWidth / (2 * $n))
    $ui.PastBox.Children[0].Margin = New-Object System.Windows.Thickness($half, ($App.MiniRing / 2 - 1), $half, 0)
    $ui.PastBox.Children[0].Visibility = if ($n -gt 1) { 'Visible' } else { 'Hidden' }

    $ui.PcFacts.Children.Clear()
    $unknown = L 'window.fact.unknown' 'not read'
    $more = @()
    if ($App.Tall) { $more = @(@((L 'window.fact.model' 'Model'), $f.Model), @((L 'window.fact.serial' 'Serial number'), $f.Serial), @((L 'window.fact.bios' 'BIOS'), $f.Bios)) }
    foreach ($r in $more + @(
            @((L 'window.fact.windows' 'Windows'), $(if ($App.Tall -and $f.Windows -and $f.Build) { "$($f.Windows) ($($f.Build))" } else { $f.Windows })), @((L 'window.fact.address' 'Address'), $f.Address),
            @((L 'window.fact.rights' 'Rights'), $(if ($f.IsAdmin) { L 'window.fact.admin' 'Administrator' } else { L 'window.fact.user' 'Standard user' })))) {
        $line = New-Object System.Windows.Controls.Border
        $line.BorderBrush = Get-Brush '#E2E8F1'; $line.BorderThickness = '0,1,0,0'; $line.Padding = '0,7'
        $d = New-Object System.Windows.Controls.DockPanel
        $k = New-Text $r[0] '#3B4A60' 13 'Body' '0,0,14,0'; [System.Windows.Controls.DockPanel]::SetDock($k, 'Left')
        $v = New-Text $(if ($r[1]) { $r[1] } else { $unknown }) '#0F1E36' 13 'Semi' -OneLine; $v.TextAlignment = 'Right'; $v.ToolTip = $v.Text
        [void]$d.Children.Add($k); [void]$d.Children.Add($v); $line.Child = $d; [void]$ui.PcFacts.Children.Add($line)
    }
}

function New-FileRows {
    param([int]$Most = 9)
    $names = @{
        pdf = @((L 'window.file.pdf' 'Report (PDF)'), 'file-text'); html = @((L 'window.file.html' 'Report (web page)'), 'monitor')
        guide = @((L 'window.file.guide' 'Command guide (PDF)'), 'square-terminal'); commands = @((L 'window.file.commands' 'Commands as text'), 'terminal')
    }
    $rows = @()
    foreach ($k in @('pdf', 'html', 'guide', 'commands')) {
        foreach ($x in @($App.State.Files | Where-Object { $_.Kind -eq $k })) { $rows += New-RowButton -Tag "open:$($x.Path)" -Icon $names[$k][1] -Title $names[$k][0] -Note $x.Name }
    }
    return @($rows | Select-Object -First $Most)
}

function Show-Detail {
    # Below the drawing: the rules by theme, then the defects by name, or the
    # files to hand over.
    $s = @($App.State.Scans); $last = if ($s.Count -gt 0) { $s[-1] } else { $null }
    foreach ($p in @($ui.Rules, $ui.List, $ui.FirstScan)) { $p.Children.Clear() }
    $ui.ListCard.Visibility = 'Collapsed'; $ui.FirstScan.Visibility = 'Collapsed'
    [void]$ui.Rules.Children.Add((New-Chapters -Verdicts $(if ($null -ne $last) { $last.Verdicts } else { 'u' * 42 })))
    if ($null -eq $last) {
        foreach ($x in @(
                @('shield-check', (L 'window.first.security' 'Security'), (L 'window.first.security.note' 'The protections of this PC')),
                @('laptop', (L 'window.first.health' 'Health'), (L 'window.first.health.note' 'Hardware, disks, updates')),
                @('network', (L 'window.first.network' 'Network'), (L 'window.first.network.note' 'Addresses, DNS, connection')),
                @('file-text', (L 'window.first.report' 'Report'), (L 'window.first.report.note' 'PDF, web page, command guide')))) {
            $b = New-Object System.Windows.Controls.StackPanel
            $b.Margin = '0,0,14,0'
            $i = New-Icon $x[0] '#1A6BBC' 26; $i.HorizontalAlignment = 'Left'
            [void]$b.Children.Add($i); [void]$b.Children.Add((New-Text $x[1] '#0F1E36' 14 'Semi' '0,9,0,1')); [void]$b.Children.Add((New-Text $x[2] '#56647A' 13))
            [void]$ui.FirstScan.Children.Add($b)
        }
        $ui.FirstScan.Visibility = 'Visible'
        return
    }
    if ($last.Defects -gt 0) {
        $ui.ListTitle.Text = L 'window.list.defects' 'What the last scan found'
        [void]$ui.List.Children.Add((New-DefectList -Verdicts $last.Verdicts -Most 9))
    } else {
        $rows = @(New-FileRows -Most $(if ($App.Tall) { 4 } else { 3 }))
        if ($rows.Count -eq 0) { return }
        $ui.ListTitle.Text = L 'window.prove.files' 'Files of the last scan'
        foreach ($r in $rows) { [void]$ui.List.Children.Add($r) }
    }
    $ui.ListCard.Visibility = 'Visible'
}

function Set-Layout {
    # The first screen fills the window. Up to 1920 wide the words keep their
    # size and the drawing follows; above, the page grows as a whole.
    $w = $ui.Root.ActualWidth; $h = $ui.Root.ActualHeight - 40
    if ($w -le 0 -or $h -le 0) { return }
    $k = [math]::Round([math]::Max([double]1, [math]::Min([double]1.6, [math]::Min($w / 1920, $h / 1000))), 2)
    $ui.Scene.MinHeight = [math]::Floor($h / $k)
    $wide = ($w / $k) -ge 1400; $huge = ($w / $k) -ge 1750; $tall = $huge -and ($h / $k) -ge 900
    $panel = if (($w / $k) -ge 1700) { 452 } elseif (($w / $k) -ge 1250) { 396 } else { 344 }
    $now = "$k $wide $tall $huge $panel"
    if ($now -eq $App.Layout) { return }
    $App.Layout = $now; $App.Wide = $wide; $App.Tall = $tall; $App.Huge = $huge
    $ui.Body.LayoutTransform = New-Object System.Windows.Media.ScaleTransform($k, $k)
    $App.MiniRing = if ($tall) { 104 } else { 84 }
    $ui.PanelColumn.Width = Get-Length "$panel"
    # A message stands over the drawing, never over the list of what to do.
    $ui.Toast.Margin = New-Object System.Windows.Thickness(116, 0, ($panel + 20), 118)
    if ($null -ne $App.State) { Show-Page }
}

function Show-Step {
    # A step of the path whose own screen is not built yet: what the last scan
    # says, then the tools of today. Nothing is made up here.
    param([string]$Page)
    $ui.PageStep.Children.Clear()
    $main = @(); $side = @()
    $s = @($App.State.Scans); $last = if ($s.Count -gt 0) { $s[-1] } else { $null }
    $lastText = if ($null -ne $last) { L 'window.step.last' 'Last scan: {defects} on {date}.' @{ defects = (Get-DefectText $last.Defects); date = (Format-Day $last.At) } } else { L 'window.step.never' 'This PC has no scan on the stick yet.' }
    switch ($Page) {
        'read' {
            $ui.StepHead.Text = L 'window.read.head' 'Diagnose'; $ui.StepSub.Text = $lastText
            $go = New-RowButton -Tag 'tool:SCAN' -Icon 'search' -Title $toolText['SCAN'][0] -Note (L 'window.read.scan' 'Security, health and network in one go, filed under {client}' @{ client = (Get-ClientLabel) })
            $main += New-Card (L 'window.read.main' 'The full scan') @($go)
            $main += New-Card (L 'window.read.tools' 'One reading at a time') @($groups[0].Tools | ForEach-Object { New-ToolRow $_ })
            if ($App.Wide) { $side += New-Card '' @(New-Chapters -Verdicts $(if ($null -ne $last) { $last.Verdicts } else { 'u' * 42 })) }
        }
        'fix' {
            $ui.StepHead.Text = L 'window.fix.head' 'Correct'; $ui.StepSub.Text = $lastText
            $found = @(New-CorrectionCards); $main += $found
            $main += New-Card $(if ($found.Count -gt 0) { L 'window.fix.other' 'AutoFix: also maintenance and extra hardening' } else { L 'window.fix.tools' 'Corrections' }) @($groups[1].Tools | ForEach-Object { New-ToolRow $_ })
            if ($found.Count -gt 0) { $main += (New-Text (L 'window.fix.extra' 'AutoFix may also offer to clean files or harden Windows. Those corrections do not change the defects above.') '#56647A' 13 'Body' '4,0,0,8') }
            $main += (New-Text (L 'window.fix.note' 'AutoFix keeps the previous setting on the stick, so most changes can be undone. Scan again afterwards: only a new scan confirms a correction.') '#56647A' 13 'Body' '4,0,0,0')
            if ($App.Wide -and $null -ne $last -and $last.Defects -gt 0) { $side += New-Card '' @(New-Chapters -Verdicts $last.Verdicts) }
        }
        'prove' {
            $ui.StepHead.Text = L 'window.prove.head' 'Prove'; $ui.StepSub.Text = $lastText
            $rows = @(New-FileRows)
            if ($rows.Count -eq 0) { $rows += New-Text (L 'window.prove.none' 'No report of the last scan on the stick.') '#3B4A60' 14 'Body' '0,2,0,6' }
            $rows += New-RowButton -Tag "open:$reportsDir" -Icon 'folder-open' -Title (L 'window.prove.folder' 'Reports folder') -Note $reportsDir
            $main += New-Card (L 'window.prove.files' 'Files of the last scan') $rows
            $main += New-Card (L 'window.prove.tools' 'For the customer') @($groups[3].Tools | Where-Object { $_.Key -eq 'R' } | ForEach-Object { New-ToolRow $_ })
            if ($App.Wide -and $null -ne $last) { $side += New-Card '' @(New-Chapters -Verdicts $last.Verdicts) }
        }
        'tools' {
            $ui.StepHead.Text = L 'window.tools.head' 'All tools'; $ui.StepSub.Text = L 'window.tools.sub' 'The same as in the black menu. On this page, its keys work too.'
            $cards = @{}
            foreach ($g in $groups) { $cards[$g.Id] = New-Card $groupText[$g.Id] @($g.Tools | ForEach-Object { New-ToolRow $_ }) }
            $stacks = if ($App.Huge) { @(@($cards.read), @($cards.fix, $cards.install), @($cards.report)) } else { @(@($cards.read, $cards.install), @($cards.fix, $cards.report)) }
            $main += New-Columns $stacks
            $main += (New-RowButton -Tag 'console' -Icon 'terminal' -Title (L 'window.tools.console' 'Open the black menu') -Note (L 'window.tools.console.note' 'In a console of its own'))
        }
    }
    if ($side.Count -gt 0) { [void]$ui.PageStep.Children.Add((New-Columns @($main, $side))) }
    else { foreach ($e in $main) { [void]$ui.PageStep.Children.Add($e) } }
}

function Show-Page {
    param([string]$Page = $App.Page)
    $App.Page = $Page
    foreach ($p in @(@('home', 'NavHome'), @('read', 'NavRead'), @('fix', 'NavFix'), @('prove', 'NavProve'), @('tools', 'NavTools'))) {
        $on = $p[0] -eq $Page; $b = $ui[$p[1]]
        $b.Background = Get-Brush $(if ($on) { '#1C3B63' } else { '#00FFFFFF' }); $b.BorderBrush = Get-Brush $(if ($on) { '#5BA4F0' } else { '#00FFFFFF' }); $b.Foreground = Get-Brush $(if ($on) { '#FFFFFF' } else { '#A9BBD3' })
        [System.Windows.Automation.AutomationProperties]::SetItemStatus($b, $(if ($on) { L 'window.nav.current' 'current page' } else { '' }))
    }
    $ui.WhoClient.Text = Get-ClientLabel; $ui.WhoPc.Text = $App.State.Fact.Hostname
    $change = if ($App.State.HasClient) { L 'window.client.change' 'Change the customer' } else { L 'window.client.choose' 'Choose the customer' }
    $ui.Who.ToolTip = "$($ui.WhoClient.Text)`n$change"
    [System.Windows.Automation.AutomationProperties]::SetName($ui.Who, "$($ui.WhoPc.Text). $($ui.WhoClient.Text). $change")
    # Two pages open on a drawing: home, and a defect to correct.
    $isHome = $Page -eq 'home'; $isFix = $Page -eq 'fix' -and @(Get-DefectRule).Count -gt 0
    $show = { param($Element, $On) $Element.Visibility = if ($On) { 'Visible' } else { 'Collapsed' } }
    & $show $ui.Scene ($isHome -or $isFix); & $show $ui.StageHome $isHome; & $show $ui.Hero $isHome; & $show $ui.StageFix $isFix; & $show $ui.FixPanel $isFix
    & $show $ui.StepTitles (-not $isHome -and -not $isFix); & $show $ui.PageHome $isHome; & $show $ui.PageStep (-not $isHome)
    if ($isHome) { Show-Home } else { Show-Step $Page; if ($isFix) { Show-FixScene } }
}

# ============================================================
# DIALOGS: CUSTOMER, FIND A TOOL
# ============================================================
function Show-DialogList {
    $q = $ui.DialogInput.Text; $ui.DialogList.Children.Clear()
    if ($App.Dialog -eq 'palette') {
        $k = ConvertTo-WindowSearchText $q; $found = 0
        foreach ($t in @($groups | ForEach-Object { $_.Tools })) {
            $hay = ConvertTo-WindowSearchText ("$($toolText[$t.Key][0]) $($toolText[$t.Key][1])")
            if ($k -and -not $hay.Contains($k) -and $t.Key.ToLowerInvariant() -ne $k) { continue }
            [void]$ui.DialogList.Children.Add((New-ToolRow $t)); $found++
        }
        if ($found -eq 0) { [void]$ui.DialogList.Children.Add((New-Notice (L 'window.find.none' 'No tool matches. Try "network" or "disk".'))) }
        return
    }
    $r = Find-WindowClient -Clients $App.State.Clients -Query $q
    $g = $App.State.Suggestion; $first = ''
    if (-not $q.Trim() -and $null -ne $g) {
        # The suggestion stands first. It is picked like any other, with a click.
        $first = $g.Client
        $right = New-Text (L 'window.suggest.tag' 'Suggestion') '#0B6B52' 12 'Semi' '10,0,4,0'
        $note = (L 'window.next.suggest.found' 'Found on this PC: {clue}.' @{ clue = (Get-ClueText $g) }) + ' ' + (Get-SuggestionNote $g)
        [void]$ui.DialogList.Children.Add((New-RowButton -Tag "client:$first" -Title $first -Note $note -Right $right -Initial $first.Substring(0, 1).ToUpperInvariant()))
    }
    foreach ($c in @($r.Matches | Where-Object { $_.Name -ne $first })) {
        $note = L 'window.client.machines' '{count} {count|PC|PCs}' @{ count = $c.Machines }
        if ($null -ne $c.LastScan) { $note = L 'window.client.seen' '{machines}, last scan on {date}' @{ machines = $note; date = (Format-Day $c.LastScan) } }
        $right = $null
        if ($App.State.HasClient -and $c.Name -eq $App.State.Client) { $right = New-Text (L 'window.client.current' 'Current') '#0B6B52' 12 'Semi' '10,0,4,0' }
        [void]$ui.DialogList.Children.Add((New-RowButton -Tag "client:$($c.Name)" -Title $c.Name -Note $note -Right $right -Initial $c.Name.Substring(0, 1).ToUpperInvariant()))
    }
    if ($r.CanCreate) {
        $note = if (@($r.Matches).Count -gt 0) { L 'window.client.check' 'Check that it is not already in the list.' } else { L 'window.client.free' 'No customer has this name.' }
        [void]$ui.DialogList.Children.Add((New-RowButton -Tag "client:$($r.Name)" -Title (L 'window.client.create' 'Create the customer "{name}"' @{ name = $r.Name }) -Note $note -Initial '+'))
    } elseif ($q.Trim() -and -not $r.Exact) {
        [void]$ui.DialogList.Children.Add((New-Notice (L 'window.client.short' '"{name}" cannot become a customer: at least 3 letters or digits are needed.' @{ name = $q.Trim() })))
    } elseif (-not $q.Trim() -and -not $first -and @($r.Matches).Count -eq 0) {
        [void]$ui.DialogList.Children.Add((New-Notice (L 'window.client.empty' 'No customer on this stick yet. Type a name to create the first one.')))
    }
}

function New-Notice {
    param([string]$Text)
    $b = New-Object System.Windows.Controls.Border
    $b.Background = Get-Brush '#FFF4DF'; $b.CornerRadius = 10; $b.Padding = '14,10'; $b.Margin = '0,6'
    $b.Child = New-Text $Text '#5E3B07' 13
    return $b
}

function Open-Dialog {
    param([string]$Name)
    if (-not $App.State) { return }
    $App.Dialog = $Name; $App.Back = [System.Windows.Input.Keyboard]::FocusedElement
    $isClient = $Name -eq 'client'
    $ui.DialogFoot.Visibility = if ($isClient) { 'Visible' } else { 'Collapsed' }
    $ui.DialogText.Visibility = if ($isClient) { 'Visible' } else { 'Collapsed' }
    $ui.Dialog.VerticalAlignment = if ($isClient) { 'Center' } else { 'Top' }
    if ($isClient) {
        $ui.DialogTitle.Text = L 'window.client.title' 'Which customer?'; $ui.DialogText.Text = L 'window.client.text' 'The scans and the history of this PC will be filed there.'
        $ui.DialogInput.Tag = L 'window.client.hint' 'Find or create a customer'
    } else { $ui.DialogTitle.Text = L 'window.find' 'Find a tool'; $ui.DialogInput.Tag = L 'window.find.hint' 'Name of the tool, or its key' }
    [System.Windows.Automation.AutomationProperties]::SetName($ui.DialogInput, "$($ui.DialogInput.Tag)")
    $ui.DialogInput.Text = ''; Show-DialogList
    $ui.Veil.Visibility = 'Visible'; $win.UpdateLayout(); [void]$ui.DialogInput.Focus()
}

function Close-Dialog {
    if (-not $App.Dialog) { return }
    $App.Dialog = ''; $ui.Veil.Visibility = 'Collapsed'
    if ($null -ne $App.Back -and $App.Back.IsVisible) { [void]$App.Back.Focus() } else { [void]$ui.HeroButton.Focus() }
}

# ============================================================
# READING THE PC, IN THE BACKGROUND
# ============================================================
function Start-Reading {
    if ($null -ne $App.Job) { return }
    $ps = [System.Management.Automation.PowerShell]::Create()
    [void]$ps.AddScript({
        param($Module, $Reports, $Given)
        $ErrorActionPreference = 'Stop'
        Import-Module $Module -DisableNameChecking
        Get-WindowState -ReportsDir $Reports -Fact $Given
    }).AddArgument($modelPath).AddArgument($reportsDir).AddArgument($Fact)
    $App.Job = @{ Shell = $ps; Handle = $ps.BeginInvoke() }
}

function Receive-Reading {
    $job = $App.Job
    if ($null -eq $job -or -not $job.Handle.IsCompleted) { return $false }
    $App.Job = $null
    try { $got = @($job.Shell.EndInvoke($job.Handle)) } finally { $job.Shell.Dispose() }
    $App.State = $got[-1]; $App.ReadAt = Get-Date
    return $true
}

# ============================================================
# ACTIONS
# ============================================================
function Get-LauncherArgument {
    # A name from Format-WindowClientName holds no quote and no backslash.
    param([string[]]$More = @())
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $Root 'SCRIPTS\Kivigi-Launcher.ps1') + '"'), '-Language', "$(Get-CurrentLocale)")
    if ($OutputRoot) { $a += @('-OutputRoot', ('"' + $OutputRoot.TrimEnd('\') + '"')) }
    return (($a + $More) -join ' ')
}

function Start-Tool {
    param([string]$Key)
    if (-not $toolText.ContainsKey($Key)) { return }
    if ($App.BusyTool) { Show-Toast (L 'window.busy.wait' '{tool} is still open. Finish it in the other window first.' @{ tool = $toolText[$App.BusyTool][0] }); return }
    if ($Key -eq 'SCAN' -and -not $App.State.HasClient) { Open-Dialog 'client'; return }
    $more = @('-Tool', $Key)
    if ($App.State.HasClient -and $App.State.Client) { $more += @('-Client', ('"' + $App.State.Client + '"')) }
    $line = Get-LauncherArgument $more
    $App.Started += $line; $App.Progress = $null; $App.Busy = $null
    Set-Note
    if (-not $NoRun) {
        # The window shows a scan step by step, so its console stays out of the
        # way. The other tools ask questions: theirs is shown.
        $scan = $Key -eq 'SCAN'
        try {
            if ($scan) {
                if (Test-Path -LiteralPath $progressFile) { Remove-Item -LiteralPath $progressFile -ErrorAction SilentlyContinue }
                $env:KIVIGI_PROGRESS_FILE = $progressFile
            }
            $App.Busy = Start-Process -FilePath 'powershell.exe' -ArgumentList $line -WindowStyle $(if ($scan) { 'Minimized' } else { 'Normal' }) -PassThru -ErrorAction Stop
        } catch {
            Set-Note 'bad' (L 'window.note.nostart' '{tool} did not start: {error}' @{ tool = $toolText[$Key][0]; error = $_.Exception.Message })
            Show-Page 'home'
            return
        } finally { $env:KIVIGI_PROGRESS_FILE = $null }
    }
    $App.BusyTool = $Key; $App.BusyCount = $App.State.ScanCount; $App.BusySince = Get-Date
    if ($Key -eq 'SCAN') { $win.TaskbarItemInfo.ProgressState = 'Indeterminate' }
    Show-Page 'home'
}

function Test-ToolRunning {
    try { return (-not $App.Busy.HasExited) }
    catch { return ($null -ne (Get-Process -Id $App.Busy.Id -ErrorAction SilentlyContinue)) }   # started as administrator: Windows does not say
}

function Set-ScanNote {
    # After a scan: finished, or stopped, and when.
    param($Progress)
    if ($null -ne $Progress -and $Progress.State -eq 'done') {
        Set-Note 'good' (L 'window.note.done' 'Scan finished at {at}, in {time}.' @{ at = (Format-Time $Progress.Ended); time = (Format-Length ($Progress.Ended - $Progress.Started).TotalSeconds) })
        return
    }
    $log = if ($null -ne $Progress) { $Progress.Log } else { '' }
    if ($null -ne $Progress -and $Progress.State -eq 'failed') {
        Set-Note 'bad' (L 'window.note.failed' 'The scan failed at {at}: no new report was written. Nothing was changed on this PC.' @{ at = (Format-Time $Progress.Ended) }) $log
    } else {
        Set-Note 'bad' (L 'window.note.stopped' 'The scan was stopped before the end, so it has no result. Nothing was changed on this PC. You can start it again.') $log
    }
}

function Resume-Scan {
    # The window was closed during a scan: find it again, or say how it ended.
    $p = Get-WindowProgress -Path $progressFile
    if ($null -eq $p -or ((Get-Date) - $p.Started).TotalHours -gt 12) { return }
    if ($p.State -eq 'running') {
        $App.Progress = $p; $App.Busy = Get-Process -Id $p.Process -ErrorAction SilentlyContinue
        $App.BusyTool = 'SCAN'; $App.BusySince = $p.Started; $App.BusyCount = $App.State.ScanCount
        $win.TaskbarItemInfo.ProgressState = 'Indeterminate'
    } elseif ($p.State -ne 'done') { Set-ScanNote $p; Remove-Item -LiteralPath $progressFile -ErrorAction SilentlyContinue }
}

function Complete-Tool {
    if ($App.BusyTool -eq 'SCAN') { Set-ScanNote (Get-WindowProgress -Path $progressFile) }
    $App.Busy = $null; $App.BusyTool = ''; $App.Progress = $null
    Show-Hero; Start-Reading
}

function Invoke-Elevate {
    # This window stays until the other one is open.
    if ($null -ne $App.Admin) { return }
    $name = 'Kivigi-admin-' + [guid]::NewGuid().ToString('N')
    $open = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, "Local\$name")
    try {
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList ('-STA ' + (Get-LauncherArgument @('-Window', '-Signal', $name))) -Verb RunAs -WindowStyle Minimized -PassThru -ErrorAction Stop
        $App.Admin = @{ Process = $p; Open = $open; Since = (Get-Date) }
        Show-Toast (L 'window.elevate.wait' 'Kivigi is opening again with administrator rights...')
    } catch {
        $open.Dispose()
        Show-Toast (L 'window.elevate.no' 'Windows did not give administrator rights. Kivigi stays open without them.') }
}

function Copy-Sheet {
    $f = $App.State.Fact
    $lines = @(
        (L 'window.sheet.name' 'Name: {value}' @{ value = $f.Hostname }), (L 'window.sheet.model' 'Model: {value}' @{ value = $f.Model }),
        (L 'window.sheet.serial' 'Serial number: {value}' @{ value = $f.Serial }), (L 'window.sheet.bios' 'BIOS: {value}' @{ value = $f.Bios }),
        (L 'window.sheet.windows' 'Windows: {value} (build {build})' @{ value = $f.Windows; build = $f.Build }), (L 'window.sheet.address' 'Address: {value}' @{ value = $f.Address }))
    [System.Windows.Clipboard]::SetText(($lines -join "`r`n"))
    Show-Toast (L 'window.sheet.copied' 'Copied: name, model, serial number, BIOS, Windows and address.')
}

function Select-Rule {
    param([int]$Rule)
    $App.Rule = $Rule; $inside = $ui.FixTabs.IsKeyboardFocusWithin; $new = $App.Page -ne 'fix'
    if ($new) { Show-Page 'fix'; Start-Fade $ui.Scroll 0 220 } else { Show-FixScene; Start-Fade $ui.FixArt 0 300 }
    $ui.Scroll.ScrollToTop()
    # The choice was redrawn: the keyboard stays on it.
    if ($inside) { foreach ($b in $ui.FixTabs.Children) { if ("$($b.Tag)" -eq "rule:$($App.Rule)" -and $b.Content -is [System.Windows.Controls.DockPanel]) { [void]$b.Focus(); break } } }
}

function Invoke-Action {
    param([string]$Tag)
    if (-not $Tag) { return }
    $verb, $value = $Tag.Split([char[]]@(':'), 2)
    if ($verb -eq 'window') {
        switch ($value) {
            'min'   { $win.WindowState = 'Minimized' }
            'max'   { $win.WindowState = if ($win.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' } }
            'close' { $win.Close() }
        }
        return
    }
    if ($verb -eq 'close') { Close-Dialog; return }
    if ($null -eq $App.State) { return }
    switch ($verb) {
        'page'    { $new = $value -ne $App.Page; Show-Page $value; $ui.Scroll.ScrollToTop(); if ($new) { Start-Fade $ui.Scroll 0 220 } }
        'down'    { $ui.Scroll.ScrollToVerticalOffset($ui.Scene.ActualHeight) }
        'rule'    { Select-Rule ([int]$value) }
        'tool'    { Close-Dialog; Start-Tool $value }
        'guide'   { Open-Guide $value }
        'advice'  { $App.AllAdvice = -not $App.AllAdvice; Show-Todo }
        'windows' { Open-Windows $value }
        'why'     { $App.WhyOpen = -not $App.WhyOpen; Show-Hero }
        'palette' { Open-Dialog 'palette' }
        'copy'    { Copy-Sheet }
        'elevate' { Invoke-Elevate }
        'open'    { if (Test-Path -LiteralPath $value) { Start-Process -FilePath $value } else { Show-Toast (L 'window.file.gone' 'This file is no longer on the stick.') } }
        'console' { Start-Process -FilePath 'powershell.exe' -ArgumentList (Get-LauncherArgument @('-Console')) }
        'client'  {
            if ($null -eq $value) { Open-Dialog 'client'; return }
            Save-WindowChoice -ReportsDir $reportsDir -Hostname $App.State.Fact.Hostname -Serial $App.State.Fact.Serial -Client $value -Clues $App.State.Fact.Clues
            Close-Dialog; Start-Reading
        }
    }
}

function Invoke-Safely {
    # One failed click is said, and the window stays. It must not close on the
    # technician in the middle of a visit.
    param([scriptblock]$Do)
    try { & $Do } catch { Show-Toast ((L 'window.error' 'That did not work.') + ' ' + (Write-Fault 'action' $_)) 15 }
}

function Watch-Elevate {
    $a = $App.Admin
    $gone = $false
    try { $gone = $a.Process.HasExited } catch { $gone = $null -eq (Get-Process -Id $a.Process.Id -ErrorAction SilentlyContinue) }
    $open = $a.Open.WaitOne(0)
    # Another administrator's account may not be allowed to signal this one.
    if (-not $open -and -not $gone -and ((Get-Date) - $a.Since).TotalSeconds -lt 30) { return }
    $App.Admin = $null; $a.Open.Dispose()
    if ($open -or -not $gone) { $win.Close() }
    else { Show-Toast (L 'window.elevate.failed' 'The window with administrator rights did not open. This one stays open.') }
}

# ============================================================
# FIXED TEXT AND EVENTS
# ============================================================
$win.TaskbarItemInfo    = New-Object System.Windows.Shell.TaskbarItemInfo
$ui.NoteLog.Content    = L 'window.note.log' 'Open the log'
$ui.Version.Text       = $Version
# A release carries its manifest. Anything else is a copy of the code, which may
# be newer than the version it names.
if (-not (Test-Path -LiteralPath (Join-Path $Root 'MANIFEST.json'))) {
    $ui.TestText.Text = L 'window.test' 'test copy'
    $ui.Test.ToolTip = L 'window.test.note' 'This copy is not a published release. It may contain changes made after the version shown.'
    $ui.Test.Visibility = 'Visible'
}
$ui.NavHomeTitle.Text  = L 'window.nav.home' 'Home'
$ui.NavReadTitle.Text  = $groupText.read;  $ui.NavRead.ToolTip  = L 'window.nav.read' 'Read this PC'
$ui.NavFixTitle.Text   = $groupText.fix;   $ui.NavFix.ToolTip   = L 'window.nav.fix' 'After the scan'
$ui.NavProveTitle.Text = L 'window.prove.head' 'Prove'; $ui.NavProve.ToolTip = L 'window.nav.prove' 'Reports to hand over'
$ui.NavToolsTitle.Text = L 'window.nav.tools' 'Tools'; $ui.NavTools.ToolTip = L 'window.tools.head' 'All tools'
$ui.MoreButton.Content = L 'window.scene.details' 'All the details'
$ui.FindText.Text      = L 'window.find' 'Find a tool'
$ui.OtherButton.Content = L 'window.next.suggest.other' 'Choose another customer'
$ui.WhyButton.Content  = L 'window.why' 'Why this step?'
$ui.PastTitle.Text     = L 'window.past' 'This PC, scan after scan'
$ui.PastNone.Text      = L 'window.past.none' 'Nothing yet. The first scan will show here, then each new one beside it.'
$ui.PcTitle.Text       = L 'window.pc' 'This PC'
$ui.CopySheet.Content  = L 'window.sheet' 'Copy the details'
$ui.NoClient.Content   = L 'window.client.skip' 'Go on without a customer'
$ui.DialogClose.Content = L 'window.close' 'Close'
foreach ($p in @(@('CapMin', (L 'window.cap.min' 'Minimise')), @('CapMax', (L 'window.cap.max' 'Maximise')), @('CapClose', (L 'window.close' 'Close')),
        @('NavHome', $ui.NavHomeTitle.Text), @('NavRead', $ui.NavReadTitle.Text), @('NavFix', $ui.NavFixTitle.Text), @('NavProve', $ui.NavProveTitle.Text),
        @('NavTools', $ui.NavToolsTitle.Text), @('FindTool', $ui.FindText.Text))) { [System.Windows.Automation.AutomationProperties]::SetName($ui[$p[0]], $p[1]) }
# While the PC answers.
$ui.Head.Text = [Environment]::MachineName; $ui.Sub.Text = L 'window.loading' 'Reading this PC...'
$ui.HeroTitle.Text = L 'window.loading' 'Reading this PC...'; $ui.HeroAct.Visibility = 'Collapsed'; $ui.HeroBusy.Visibility = 'Visible'
$ui.PastNone.Visibility = 'Collapsed'; $ui.PastBox.Visibility = 'Collapsed'; $ui.WhoPc.Text = [Environment]::MachineName
Add-Ring -Canvas $ui.Ring -Verdicts ('u' * 42) -Dark

$win.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($from, $e)
    Invoke-Safely { Invoke-Action "$($e.OriginalSource.Tag)" }
})
$ui.DialogInput.Add_TextChanged({ if ($App.Dialog) { Invoke-Safely { Show-DialogList } } })
$ui.Veil.Add_MouseLeftButtonDown({ param($from, $e) if ($e.OriginalSource -eq $ui.Veil) { Invoke-Safely { Close-Dialog } } })
# The drawing is laid out again once the window stops changing size.
$drawTimer = New-Object System.Windows.Threading.DispatcherTimer
$drawTimer.Interval = [TimeSpan]::FromMilliseconds(70)
$drawTimer.Add_Tick({
    $drawTimer.Stop()
    if ($null -eq $App.State) { return }
    Invoke-Safely { if ($App.Page -eq 'home') { Show-Todo; Show-Scene } elseif ($ui.StageFix.IsVisible) { Show-FixScene } }
})
$ui.Stage.Add_SizeChanged({ $drawTimer.Stop(); $drawTimer.Start() })
$ui.PastBox.Add_SizeChanged({
    $n = [math]::Max(1, $ui.Past.Children.Count); $half = $ui.PastBox.ActualWidth / (2 * $n)
    $ui.PastBox.Children[0].Margin = New-Object System.Windows.Thickness($half, ($App.MiniRing / 2 - 1), $half, 0)
})
$ui.Root.Add_SizeChanged({ Invoke-Safely { Set-Layout } })
$win.Add_StateChanged({ $ui.Root.Margin = if ($win.WindowState -eq 'Maximized') { '7' } else { '0' } })
$win.Add_PreviewKeyDown({
    param($from, $e)
    Invoke-Safely {
        $key = "$($e.Key)"
        $ctrl = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0
        if ($ctrl -and $key -eq 'K') { Open-Dialog 'palette'; $e.Handled = $true; return }
        if ($key -eq 'F5' -and -not $App.Dialog) { Start-Reading; $e.Handled = $true; return }
        if ($App.Dialog) {
            if ($key -eq 'Escape') { Close-Dialog; $e.Handled = $true }
            elseif ($key -eq 'Down' -or $key -eq 'Up') {
                $way = if ($key -eq 'Down') { 'Next' } else { 'Previous' }
                $at = [System.Windows.Input.Keyboard]::FocusedElement
                if ($at -is [System.Windows.UIElement]) { [void]$at.MoveFocus((New-Object System.Windows.Input.TraversalRequest($way))); $e.Handled = $true }
            }
            elseif ($key -eq 'Return' -and $ui.DialogInput.IsKeyboardFocused) {
                # Enter opens the first tool found. It never picks or creates a customer.
                if ($App.Dialog -eq 'palette' -and $ui.DialogInput.Text.Trim()) {
                    $first = @($ui.DialogList.Children | Where-Object { $_ -is [System.Windows.Controls.Button] })
                    if ($first.Count -gt 0) { Invoke-Action "$($first[0].Tag)" }
                }
                $e.Handled = $true
            }
            return
        }
        # Left and right: the other defects.
        if ($App.Page -eq 'fix' -and -not $ctrl -and $key -in @('Left', 'Right') -and $ui.StageFix.IsVisible) {
            $all = @(Get-DefectRule); $i = [array]::IndexOf($all, [int]$App.Rule) + $(if ($key -eq 'Right') { 1 } else { -1 })
            Select-Rule $all[($i + $all.Count) % $all.Count]; $e.Handled = $true; return
        }
        # The keys of the black menu, on the page that shows them.
        if ($App.Page -eq 'tools' -and -not $ctrl) {
            $letter = $key -replace '^(D|NumPad)(?=\d$)', ''
            if ($letter -match '^[A-Z0-9]$' -and $toolText.ContainsKey($letter)) { Start-Tool $letter; $e.Handled = $true }
        }
    }
})

$clock = New-Object System.Windows.Threading.DispatcherTimer
$clock.Interval = [TimeSpan]::FromMilliseconds(200)
$clock.Add_Tick({
    try {
        if ($null -ne $App.Admin) { Watch-Elevate }
        if ($App.Ready -and $null -eq $Hardware) { Watch-Hardware }
        if ($App.BusyTool -eq 'SCAN' -and $App.Ready -and ((Get-Date) - $App.LookAt).TotalMilliseconds -ge 1000) {
            $App.LookAt = Get-Date
            $p = Get-WindowProgress -Path $progressFile
            if ($null -ne $p) { $App.Progress = $p }
            if ($App.Page -eq 'home') { Show-Progress }
        }
        if ($App.BusyTool -and $null -ne $App.Busy -and -not (Test-ToolRunning)) { $App.LastTool = $App.BusyTool; Complete-Tool }
        if (Receive-Reading) {
            if (-not $App.Ready) { Resume-Scan; if ($null -ne $Hardware) { $App.Hardware = $Hardware; $App.HardwareAt = Get-Date } }
            if ($App.LastTool -eq 'SCAN' -and $App.State.ScanCount -le $App.BusyCount -and $null -ne $App.Note -and $App.Note.Kind -eq 'good') {
                Set-Note 'bad' (L 'window.scan.nothing' 'The scan finished, but its result is not in the history of this customer.')
            }
            Show-Page
            $App.LastTool = ''
            if (-not $App.Ready) {
                $App.Ready = $true
                if (-not $win.IsKeyboardFocusWithin) { [void]$ui.HeroButton.Focus() }
                if ($OnReady) { $App.Act = ${function:Invoke-Action}; $App.Ui = $ui; $App.Plug = ${function:Set-Hardware}; & $OnReady $App }
            }
        }
    } catch {
        # The first reading decides whether the window can be used at all.
        if (-not $App.Ready) { $App.Failure = $_.Exception.Message; $win.Close() }
        else { $failed = $_; Invoke-Part 'page' { throw $failed } }
    }
})
$App.LastTool = ''

# A small screen gets a window that fits.
$area = [System.Windows.SystemParameters]::WorkArea
$win.Width = [math]::Min($win.Width, $area.Width); $win.Height = [math]::Min($win.Height, $area.Height)
$win.MinWidth = [math]::Min($win.MinWidth, $area.Width); $win.MinHeight = [math]::Min($win.MinHeight, $area.Height)

Start-Reading
$clock.Start()
try { $null = $win.ShowDialog() }
finally {
    $clock.Stop(); $toastTimer.Stop(); $drawTimer.Stop()
    if ($null -ne $App.Live) { $null = $App.Live.Shell.BeginStop($null, $null) }   # not waited for: Windows may be slow to answer
    elseif ($null -ne $App.LiveSpace) { $App.LiveSpace.Dispose() }
    if ($null -ne $App.Job) { try { $App.Job.Shell.Stop(); $App.Job.Shell.Dispose() } catch { Write-Verbose "$_" } }
}
if ($App.Failure) { throw $App.Failure }
