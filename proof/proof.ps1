param([string]$Out)
$ErrorActionPreference='Stop'
"PS $($PSVersionTable.PSVersion) lang=$($ExecutionContext.SessionState.LanguageMode) apt=$([Threading.Thread]::CurrentThread.ApartmentState) session=$((Get-Process -Id $PID).SessionId) interactive=$([Environment]::UserInteractive) os=$([Environment]::OSVersion.Version)"
$sw=[Diagnostics.Stopwatch]::StartNew()
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms,System.Drawing
$x=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Width="900" Height="560" WindowStartupLocation="CenterScreen" Background="#E8EEF6" Title="Kivigi" UseLayoutRounding="True">
 <WindowChrome.WindowChrome><WindowChrome CaptionHeight="40" ResizeBorderThickness="6" CornerRadius="0" GlassFrameThickness="0,0,0,1" UseAeroCaptionButtons="False"/></WindowChrome.WindowChrome>
 <StackPanel Margin="40"><TextBlock x:Name="T" FontSize="30" FontWeight="SemiBold" Foreground="#0F1E36"/><TextBlock x:Name="U" FontSize="16" Margin="0,12"/>
 <Path Fill="#B4232A" Data="M100 0A100 100 0 0 1 200 100L160 100A60 60 0 0 0 100 40Z"/><Button x:Name="B" Content="OK" Width="120"/></StackPanel></Window>
'@
$w=[Windows.Markup.XamlReader]::Parse($x)
$base=New-Object Uri(((Join-Path $PSScriptRoot 'fonts') + '\'))
$ff=New-Object Windows.Media.FontFamily($base,'./#Inter, Segoe UI')
"families: " + ((([Windows.Media.Fonts]::GetFontFamilies($base)) | % { $_.Source }) -join '; ')
foreach($f in [Windows.Media.Fonts]::GetTypefaces($base)){ "face $($f.FontFamily.Source) $($f.Weight)" }
$w.FontFamily=$ff
$w.FindName('T').Text="Relevez ce poste. " + [char]0xC9 + 'carts, ' + [char]0xE9 + 't' + [char]0xE9
$w.FindName('U').Text='Le dernier relev' + [char]0xE9 + ' a 14 jours ' + [char]0x2192
$tm=New-Object Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromMilliseconds(900)
$tm.Add_Tick({ $tm.Stop()
 "shown after $($sw.ElapsedMilliseconds) ms, actual $($w.ActualWidth)x$($w.ActualHeight) visible=$($w.IsVisible)"
 $r=New-Object Windows.Media.Imaging.RenderTargetBitmap(900,560,96,96,[Windows.Media.PixelFormats]::Pbgra32); $r.Render($w)
 $e=New-Object Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($r)); $s=[IO.File]::Create("$Out\render.png"); $e.Save($s); $s.Close()
 try{ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; "screen $b"; $i=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($i); $g.CopyFromScreen(0,0,0,0,$i.Size); $i.Save("$Out\screen.png") }catch{"screen copy failed: $_"}
 $w.Close() })
$w.Add_ContentRendered({$tm.Start()})
$null=$w.ShowDialog(); 'closed'
