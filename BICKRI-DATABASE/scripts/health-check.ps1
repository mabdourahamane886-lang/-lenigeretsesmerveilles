<# .SYNOPSIS  Etat des services, exposition reseau et ressources d'une instance. Code de sortie 1 si anomalie. #>
param([string]$App = 'bickri-lib')
. "$PSScriptRoot/common.ps1"
Assert-Docker | Out-Null; Assert-Installed $App
$bad = 0; $proj = Get-ProjectName $App
Write-Step "Conteneurs de '$App'"
$expected = (Invoke-Docker ((Get-ComposeArgs $App) + @('config','--services'))) -split "`n" | Where-Object { $_ }
foreach ($s in $expected) {
    $st = Invoke-Docker @('ps','-a','--filter',"label=com.docker.compose.project=$proj",'--filter',"label=com.docker.compose.service=$s",'--format','{{.Status}}')
    if ($st -match '^Up' -and $st -match '\(healthy\)') { Write-Ok "$s : $st" } else { if (-not $st) { $st = 'absent' }; Write-Bad "$s : $st"; $bad++ }
}
if ((Get-RunningContainers $App).Count -eq 0) { Write-Host 'Instance arretee.'; exit 1 }
Write-Step 'Ports publies'
$ports = (Invoke-Docker @('ps','--filter',"label=com.docker.compose.project=$proj",'--format','{{.Ports}}')) -split "`n|, " | Where-Object { $_ -match '->' }
foreach ($x in $ports) { if ($x -match '^127\.0\.0\.1:') { Write-Ok "$x (local uniquement)" } else { Write-Bad "$x est expose sur le reseau"; $bad++ } }
Write-Step 'Points d''acces'
$e = Read-EnvFile (Join-Path (Get-AppDir $App) '.env'); $u = $e.SUPABASE_PUBLIC_URL
foreach ($t in @(@('Auth','/auth/v1/health'),@('Storage','/storage/v1/bucket'),@('REST','/rest/v1/'))) {
    try { $c = [int](Invoke-WebRequest "$u$($t[1])" -Headers @{ apikey = $e.SERVICE_ROLE_KEY; Authorization = "Bearer $($e.SERVICE_ROLE_KEY)" } -UseBasicParsing -TimeoutSec 15).StatusCode; Write-Ok "$($t[0]) : HTTP $c" }
    catch { Write-Bad "$($t[0]) : $($_.Exception.Message)"; $bad++ }
}
Write-Step 'Ressources'
$ids = Get-RunningContainers $App
Invoke-Docker (@('stats','--no-stream','--format','table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}') + $ids) | Out-Host
Write-Host "  RAM libre de l'hote : $(Get-FreeRamGB) Go"
Write-Host "  Base de donnees     : $(Invoke-Sql $App 'select pg_size_pretty(sum(pg_database_size(oid))) from pg_database')"
$last = Get-ChildItem (Join-Path $BackupRoot $App) -Directory -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
if ($last) { Write-Host "  Derniere sauvegarde : $($last.Name)" } else { Write-Warn2 'Aucune sauvegarde pour cette application' }
if ($bad) { Write-Host "`n$bad anomalie(s)." -ForegroundColor Red; exit 1 }
Write-Host "`nTout est sain." -ForegroundColor Green
