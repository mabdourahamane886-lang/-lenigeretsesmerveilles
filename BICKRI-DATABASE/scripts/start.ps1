<#
.SYNOPSIS  Demarre l'instance d'une application et attend qu'elle soit saine.
.PARAMETER Force  Ignore le controle de RAM et la limite d'une instance a la fois.
#>
param([string]$App = 'bickri-lib', [switch]$Force)
. "$PSScriptRoot/common.ps1"
Assert-Docker | Out-Null; Assert-Installed $App
$others = @((Get-RunningApps) | Where-Object { $_ -ne $App })
if ($others.Count -and -not $Force) { throw "Deja en cours : $($others -join ', '). Arretez d'abord cette instance (.\bickri.cmd stop -App $($others[0])) ou utilisez -Force." }
$free = Get-FreeRamGB
if ((Get-RunningContainers $App).Count -eq 0 -and $free -lt 1.5 -and -not $Force) {
    throw "Seulement $free Go de RAM libre : Windows risque de se figer. Fermez des applications (navigateur...), ou utilisez -Force."
}
Write-Step "Demarrage de '$App'"
Invoke-Compose $App @('up','-d','--wait','--wait-timeout','420')
$e = Read-EnvFile (Join-Path (Get-AppDir $App) '.env')
Write-Host "`nStudio     : $($e.SUPABASE_PUBLIC_URL)  (identifiants DASHBOARD_* dans applications/$App/.env)" -ForegroundColor Green
Write-Host "PostgreSQL : 127.0.0.1:$($e.DB_HOST_PORT)"
