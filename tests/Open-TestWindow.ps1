#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Opens the real Kivigi window for a test, clicks through it, and writes
    down what it says. Starts no tool.
.PARAMETER Steps
    One after the other, separated by |:
      page:tools, client:Name, ...   what a button does (its Tag)
      type:text                      what is typed in the open dialog
      size:1093x614                  size of the window
      view:1920x1040                 size of the page, even larger than this screen
      say:name                       note every text shown now
      shot:name                      picture in -Pictures, when given
.PARAMETER Out
    JSON file with the notes, by name.
#>
param(
    [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Steps, [Parameter(Mandatory)][string]$Out,
    [string]$Language = 'en', [string]$Hostname = 'PC-VENTES-03', [string]$Serial = 'SN-1', [switch]$NotAdmin, [string]$Domain = '', [string]$Pictures = ''
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $Root 'SCRIPTS\Core\Kivigi-Locale.psm1') -DisableNameChecking
$null = Initialize-Locale -Language $Language -ConfigDir (Join-Path $Root 'CONFIG')
$fact = [PSCustomObject]@{
    Hostname = $Hostname; Serial = $Serial; Model = 'Exemple 14'; Bios = '1.0'; Windows = '11 Pro'; Build = '26100'
    Address = '192.168.1.43'; FreeMemory = 9.4; IsAdmin = (-not $NotAdmin); Clues = @()
}
Import-Module (Join-Path $Root 'SCRIPTS\Core\Kivigi-WindowModel.psm1') -DisableNameChecking
$fact.Clues = [object[]]@(ConvertTo-WindowClue -Domain $Domain)
$global:KwNotes = [ordered]@{}; $global:KwQueue = New-Object System.Collections.Queue; $global:KwPictures = $Pictures; $global:KwWait = 0
foreach ($s in $Steps.Split('|')) { $global:KwQueue.Enqueue($s.Trim()) }

function global:Get-ShownText {
    param($Element)
    $out = @()
    if ($Element -is [System.Windows.UIElement] -and $Element.Visibility -ne 'Visible') { return $out }
    if ($Element -is [System.Windows.Controls.TextBlock]) { if ($Element.Text) { $out += $Element.Text }; return $out }
    for ($i = 0; $i -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($Element); $i++) { $out += Get-ShownText ([System.Windows.Media.VisualTreeHelper]::GetChild($Element, $i)) }
    return $out
}
$ready = {
    param($App)
    $global:KwApp = $App
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(250)
    $t.Add_Tick({
        $a = $global:KwApp
        try {
            # A reading in progress ends first.
            if ($null -ne $a.Job -and $global:KwWait++ -lt 80) { return }
            $global:KwWait = 0
            if ($global:KwQueue.Count -eq 0) { $this.Stop(); $a.Window.Close(); return }
            $step = $global:KwQueue.Dequeue(); $verb, $rest = $step.Split([char[]]':', 2)
            switch ($verb) {
                'type' { $a.Ui.DialogInput.Text = $rest }
                'size' { $w, $h = $rest.Split('x'); $a.Window.Width = [double]$w; $a.Window.Height = [double]$h }
                'view' {
                    $w, $h = $rest.Split('x'); $r = $a.Ui.Root
                    if ($r.Parent -is [System.Windows.Window]) { $c = New-Object System.Windows.Controls.Canvas; $a.Window.Content = $c; [void]$c.Children.Add($r) }
                    $r.Width = [double]$w; $r.Height = [double]$h; $a.Window.UpdateLayout()
                }
                'say'  {
                    $a.Window.UpdateLayout()
                    $global:KwNotes[$rest] = [ordered]@{
                        Head = $a.Ui.Head.Text; Hero = $a.Ui.HeroTitle.Text; Button = "$($a.Ui.HeroButton.Tag)"; Ring = $a.Ui.RingCount.Text
                        Text = [object[]]@(Get-ShownText $a.Ui.Root); Started = [object[]]@($a.Started)
                        Wide = ($a.Ui.PageHome.ActualWidth -gt $a.Ui.Scroll.ViewportWidth -or $a.Ui.PageStep.ActualWidth -gt $a.Ui.Scroll.ViewportWidth)
                    }
                }
                'shot' {
                    if ($global:KwPictures) {
                        $a.Window.UpdateLayout(); $r = $a.Ui.Root; $k = 1.25
                        $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]($r.ActualWidth * $k), [int]($r.ActualHeight * $k), (96 * $k), (96 * $k), [System.Windows.Media.PixelFormats]::Pbgra32)
                        $back = New-Object System.Windows.Media.DrawingVisual; $dc = $back.RenderOpen()
                        $dc.DrawRectangle($a.Window.Background, $null, (New-Object System.Windows.Rect(0, 0, $r.ActualWidth, $r.ActualHeight))); $dc.Close()
                        $bmp.Render($back); $bmp.Render($r)
                        $png = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
                        $png.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
                        $f = [System.IO.File]::Create((Join-Path $global:KwPictures "$rest.png")); try { $png.Save($f) } finally { $f.Close() }
                    }
                }
                default { & $a.Act $step }
            }
        } catch { $global:KwNotes['error'] = "$step : $($_.Exception.Message)"; $this.Stop(); $a.Window.Close() }
    })
    $t.Start()
}
& (Join-Path $Root 'SCRIPTS\Core\Kivigi-Window.ps1') -Root $Root -Version 'test' -Fact $fact -NoRun -OnReady $ready | Out-Null
[System.IO.File]::WriteAllText($Out, ($global:KwNotes | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
