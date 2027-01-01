param([switch]$CI)
Import-Module "$PSScriptRoot\..\TOOLS\PowerShellModules\Pester\5.7.1\Pester.psd1"
$c=New-PesterConfiguration; $c.Run.Path="$PSScriptRoot\unit\Core\ChangeJournal.Core.Tests.ps1"; $c.Output.Verbosity='Detailed'; $c.Run.PassThru=$true
$r=Invoke-Pester -Configuration $c; exit $r.FailedCount
