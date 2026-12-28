<# .SYNOPSIS  Redemarre une instance en appliquant les changements de .env. #>
param([string]$App = 'bickri-lib', [switch]$Force)
& "$PSScriptRoot/stop.ps1" -App $App
& "$PSScriptRoot/start.ps1" -App $App -Force:$Force
