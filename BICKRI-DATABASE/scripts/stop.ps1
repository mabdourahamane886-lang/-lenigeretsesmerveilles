<# .SYNOPSIS  Arrete une instance (ou -All). Les donnees et volumes sont conserves. #>
param([string]$App = 'bickri-lib', [switch]$All)
. "$PSScriptRoot/common.ps1"
Assert-Docker | Out-Null
$list = @($App); if ($All) { $list = Get-RunningApps }
foreach ($a in $list) { Assert-Installed $a; Write-Step "Arret de '$a'"; Invoke-Compose $a @('stop') }
