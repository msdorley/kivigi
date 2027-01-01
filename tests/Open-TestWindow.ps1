#Requires -Version 5.1
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Ousman Dorley. See LICENSE at the repository root.
<#
.SYNOPSIS
    Opens the real Kivigi window for a test, clicks through it, and writes
    down what it says. Starts no tool.
.PARAMETER Steps
    One after the other, separated by |:
      page:tools, client:Name, ...   what a button does (its Tag), such as part:C:
      type:text                      what is typed in the open dialog
      size:1093x614                  size of the window
      view:1920x1040                 size of the page, even larger than this screen
      wait:20                        waits that many quarters of a second
      say:name                       note every text shown now
      shot:name                      picture in -Pictures, when given
      scan:running                   the scan says it is at its third step, and two
                                     tools have written what they read
      scan:rules                     the 42 rules are judged, the report is next
      scan:done|failed|stopped       the scan ends that way
      plug:USB name                  an external drive is plugged in
      plug:USB name,E:,LABEL,117,80  the same, with its letter, label, size and free space
      unplug:USB name                and taken out
      spoil:processor                an answer of Windows that cannot be drawn
.PARAMETER Culture
    The language Windows writes numbers and dates in, such as fr-FR. Apart from
    -Language, the language of the texts: a French PC has both.
.PARAMETER Live
    Reads the hardware of the PC the test runs on, instead of a made-up one.
.PARAMETER Desk
    Another made-up PC: two disks inside, little room on the first, and no
    external drive until one is plugged in. -DataLock is the encryption of the
    second, such as unread-dynamic.
.PARAMETER Out
    JSON file with the notes, by name.
#>
param(
    [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Steps, [Parameter(Mandatory)][string]$Out,
    [string]$Language = 'en', [string]$Hostname = 'PC-VENTES-03', [string]$Serial = 'SN-1', [switch]$NotAdmin, [string]$Domain = '', [string]$Pictures = '', [switch]$Live, [switch]$Desk, [string]$DataLock = 'off', [string]$Culture = 'en-US'
)
$ErrorActionPreference = 'Stop'
# This thread, and the ones the window starts to read the PC.
$c = [System.Globalization.CultureInfo]::GetCultureInfo($Culture)
[System.Globalization.CultureInfo]::DefaultThreadCurrentCulture = $c; [System.Threading.Thread]::CurrentThread.CurrentCulture = $c
Import-Module (Join-Path $Root 'SCRIPTS\Core\Kivigi-Locale.psm1') -DisableNameChecking
$null = Initialize-Locale -Language $Language -ConfigDir (Join-Path $Root 'CONFIG')
$fact = [PSCustomObject]@{
    Hostname = $Hostname; Serial = $Serial; Model = 'Exemple 14'; Bios = '1.0'; Windows = '11 Pro'; Build = '26100'
    Address = '192.168.1.43'; FreeMemory = 9.4; IsAdmin = (-not $NotAdmin); Clues = @()
}
Import-Module (Join-Path $Root 'SCRIPTS\Core\Kivigi-WindowModel.psm1') -DisableNameChecking
$fact.Clues = [object[]]@(ConvertTo-WindowClue -Domain $Domain)
# A made-up PC and what is connected to it.
$global:KwDisk = { param($Model, $Size, $Kind, $Outside, $Letter, $Free, $Crypt, $Own, $Label = '')
    @{ model = $Model; size = $Size; kind = $Kind; outside = $Outside; health = 'good'; own = $Own; system = ($Letter -eq 'C:')
        volumes = [object[]]@(@{ letter = $Letter; label = $Label; size = $Size; free = $Free; encryption = $Crypt.Split('-')[0]; why = "$($Crypt.Split('-')[1])"; kind = 3; system = ($Letter -eq 'C:') }) } }
$global:KwHardware = [PSCustomObject]@{
    processor = @{ name = 'Intel Core i5-1340P'; cores = 12 }; memory = [PSCustomObject]@{ total = 16; free = 9.4 }
    disks = [object[]]@((& $global:KwDisk 'Samsung PM9A1' 476.9 'SSD NVMe' $false 'C:' 212.4 'on' $false), (& $global:KwDisk 'SanDisk Ultra' 57.3 '' $true 'E:' 41.8 'off' $true))
    screens = [object[]]@(@{ name = ''; inside = $true }, @{ name = 'DELL P2422H'; inside = $false }); printers = [object[]]@(@{ name = 'HP LaserJet M404'; default = $true })
    shares = [object[]]@(@{ letter = 'S:'; path = '\\serveur\commun' })
}
if ($Desk) {
    $global:KwHardware.processor = @{ name = 'Intel Core i7-13620H'; cores = 10 }; $global:KwHardware.memory = [PSCustomObject]@{ total = 64; free = 43.7 }
    $global:KwHardware.disks = [object[]]@((& $global:KwDisk 'NVMe HFS512GEJ9X125N' 476 'SSD NVMe' $false 'C:' 52.4 'on' $false 'Acer'), (& $global:KwDisk 'ST2000LM015' 1863 'HDD' $false 'D:' 464 $DataLock $false 'PISO'))
    $global:KwHardware.screens = [object[]]@(@{ name = ''; inside = $true }); $global:KwHardware.shares = [object[]]@()
}
# What the three tools write, by the names they really use.
$global:KwLogs = { param($Name, [datetime]$At, [int]$Count)
    $c = { param($Key, $List) [object[]]@(foreach ($x in $List) { @{ $Key = $x[0]; Status = $x[1]; Value = "$($x[2])"; Detail = "$($x[2])" } }) }
    $all = @(
        @('SecurityScan', (& $c 'Check' @(@('Secure Boot', 'Pass'), @('Real-Time Protection', 'Pass'), @('BitLocker C: (OperatingSystem)', 'Fail'), @('Guest Account', 'Pass'), @('Audit Policy', 'Undetermined')))),
        @('PCHealth', (& $c 'Item' @(@('SMART - Disk 0', 'Pass'), @('Battery Health', 'Pass', '88% capacity'), @('Uptime', 'Pass', '6.2 days')))),
        @('NetRepair', (& $c 'Check' @(@('Internet (HTTP)', 'Pass'), @('Firewall (Domain)', 'Pass'), @('Firewall (Private)', 'Pass'), @('Firewall (Public)', 'Fail'), @('DNS - www.microsoft.com', 'Pass')))))
    $null = New-Item -ItemType Directory -Path (Join-Path $Root 'LOGS') -Force
    foreach ($x in @($all | Select-Object -First $Count)) { @{ Hostname = $Name; Checks = $x[1] } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $Root "LOGS\$($x[0])_${Name}_$($At.ToString('yyyyMMdd_HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)).json") -Encoding UTF8 }
}
$global:KwNotes = [ordered]@{}; $global:KwQueue = New-Object System.Collections.Queue; $global:KwPictures = $Pictures; $global:KwWait = 0; $global:KwEnding = $false
$global:KwPause = $(if ($Pictures) { 8 } else { 0 })   # the first drawing comes in gently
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
            if ($global:KwPause -gt 0) { $global:KwPause--; return }
            # A reading in progress ends first.
            if (($null -ne $a.Job -or ($global:KwEnding -and $a.BusyTool)) -and $global:KwWait++ -lt 80) { return }
            $global:KwWait = 0; $global:KwEnding = $false
            if ($global:KwQueue.Count -eq 0) { $this.Stop(); $a.Window.Close(); return }
            $step = $global:KwQueue.Dequeue(); $verb, $rest = $step.Split([char[]]':', 2)
            switch ($verb) {
                'wait' { $global:KwPause = [int]$rest }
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
                        Head = $a.Ui.Head.Text; Hero = $a.Ui.HeroTitle.Text; Button = "$($a.Ui.HeroButton.Tag)"; Ring = $a.Ui.RingCount.Text; Said = $a.Ui.ToastText.Text; Drawn = [object[]]@(Get-ShownText $a.Ui.SceneFront); Todo = [object[]]@($a.Ui.Todo.Children | Where-Object { $_ -is [System.Windows.Controls.Button] } | ForEach-Object { "$($_.Tag)" })
                        Part = $a.Part; Page = $a.Page; Pick = $a.Pick; Panel = [object[]]@(Get-ShownText $a.Ui.ReadPanel); Board = [object[]]@(Get-ShownText $a.Ui.StageRead); Blocks = @($a.Ui.ReadArt.Children | ForEach-Object { if ($_ -is [System.Windows.Controls.Canvas]) { $_.Children } } | Where-Object { $_ -is [System.Windows.Controls.Button] -and "$($_.Tag)" -like 'pick:*' }).Count; Parts = [object[]]@($a.Spot.Keys | Where-Object { $a.Spot[$_].Name.Count -gt 0 } | ForEach-Object { "part:$_" }); Pins = [object[]]@($a.Advice | Where-Object { $_.Part } | ForEach-Object { "$($_.Part) $($_.Number)" })
                        Text = [object[]]@(Get-ShownText $a.Ui.Root); Culture = [System.Globalization.CultureInfo]::CurrentCulture.Name; Bars = [object[]]@($a.Gauge.Values | Where-Object { $_.Bar } | ForEach-Object { [math]::Round($_.Full.ActualWidth / [math]::Max(1, $_.Full.ActualWidth + $_.Rest.ActualWidth), 2) }); Started = [object[]]@($a.Started)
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
                { $_ -in @('plug', 'unplug') } {
                    $r = $global:KwHardware | ConvertTo-Json -Depth 6 | ConvertFrom-Json
                    $p = $rest.Split(',')
                    if ($p.Count -gt 1) { $r.disks = [object[]](@($r.disks) + ([PSCustomObject](& $global:KwDisk $p[0] ([int]$p[3]) '' $true $p[1] ([int]$p[4]) 'off' $false $p[2]))) }
                    elseif ($verb -eq 'plug') { $r.disks = [object[]](@($r.disks) + ([PSCustomObject](& $global:KwDisk $rest 931.5 '' $true 'F:' 388.1 'off' $false))) }
                    else { $r.disks = [object[]]@($r.disks | Where-Object { $_.model -ne $rest }) }
                    $global:KwHardware = $r; & $a.Plug $r; $global:KwPause = 5
                }
                'spoil' {
                    $r = $global:KwHardware | ConvertTo-Json -Depth 6 | ConvertFrom-Json; $r.processor.cores = 'many'
                    & $a.Plug $r; $global:KwPause = 5
                }
                'scan' {
                    # What Invoke-ANSSIReport.ps1 writes, without a scan.
                    $now = Get-Date; $ended = $rest -notin @('running', 'rules')
                    $gone = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c exit' -WindowStyle Hidden -PassThru; $gone.WaitForExit()
                    $states = if ($rest -eq 'rules') { @('done', 'done', 'done', 'done', 'running') } elseif ($rest -eq 'done') { @('done', 'done', 'done', 'done', 'done') } elseif ($rest -eq 'failed') { @('done', 'failed', 'done', 'failed', 'waiting') } else { @('done', 'done', 'running', 'waiting', 'waiting') }
                    & $global:KwLogs ([Environment]::MachineName) $now $(if ($rest -eq 'running') { 2 } else { 3 })
                    if ($rest -eq 'rules') {
                        $k = 0; $rules = @(foreach ($x in '---po-pppdppodpod-popp------opop-ppo-o---p'.ToCharArray()) { $k++; $y = switch ("$x") { 'o' { 'cv', 'ok' } 'd' { 'pv', 'defect' } 'p' { 'pv', 'gap' } default { 'hp', 'hp' } }; @{ Id = "R$k"; Status = $y[0]; FindingClass = $y[1] } })
                        @{ Report = @{ GeneratedAt = $now.ToString('o') }; Machine = @{ Hostname = [Environment]::MachineName }; ModuleDetails = @(@{ Rules = $rules }) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $Root 'REPORTS\report-data.json') -Encoding UTF8
                    }
                    $i = 0; $log = Join-Path $Root 'REPORTS\scan-test.log'; Set-Content -LiteralPath $log -Value 'test'
                    @{
                        hostname = [Environment]::MachineName; process = $(if ($ended) { $gone.Id } else { $PID }); startedAt = $now.AddSeconds(-95).ToString('o')
                        endedAt = $(if ($rest -in @('done', 'failed')) { $now.ToString('o') } else { '' }); state = $(if ($rest -in @('stopped', 'rules')) { 'running' } else { $rest }); log = $log
                        steps = @(foreach ($id in @('security', 'health', 'network', 'rules', 'report')) { @{ id = $id; state = $states[$i++]; at = ''; seconds = 41 } })
                    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $Root 'REPORTS\window-scan.json') -Encoding UTF8
                    if ($ended) { $a.Busy = $gone; $global:KwEnding = $true } else { $global:KwEnding = $false; $a.LookAt = [datetime]::MinValue; $global:KwPause = 6 }
                }
                default { & $a.Act $step }
            }
        } catch { $global:KwNotes['error'] = "$step : $($_.Exception.Message)"; $this.Stop(); $a.Window.Close() }
    })
    $t.Start()
}
$more = @{}; if (-not $Live) { $more.Hardware = $global:KwHardware }
& (Join-Path $Root 'SCRIPTS\Core\Kivigi-Window.ps1') -Root $Root -Version 'test' -Fact $fact -NoRun -OnReady $ready @more | Out-Null
[System.IO.File]::WriteAllText($Out, ($global:KwNotes | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
