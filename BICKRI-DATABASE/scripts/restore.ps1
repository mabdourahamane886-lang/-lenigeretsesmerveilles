<#
.SYNOPSIS  Restaure une sauvegarde complete (base, Storage, secrets).
.DESCRIPTION
  1. controle les empreintes et teste la sauvegarde ; 2. sauvegarde l'etat actuel ;
  3. remplace le contenu des volumes ; 4. redemarre. L'operation demande une confirmation.
#>
param([string]$App = 'bickri-lib', [string]$Backup, [switch]$Yes)
. "$PSScriptRoot/common.ps1"
Assert-Docker | Out-Null; Assert-Installed $App
$base = Join-Path $BackupRoot $App
$all = @(Get-ChildItem $base -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName 'db-data.tar.gz') } | Sort-Object Name)
if (-not $Backup) {
    Write-Host "Sauvegardes disponibles pour '$App' :"; $all | ForEach-Object { Write-Host "  $($_.Name)" }
    Write-Host "Usage : .\bickri.cmd restore -App $App -Backup <nom>"; return
}
if (@($all | Where-Object { $_.Name -eq $Backup }).Count -ne 1) { throw "Sauvegarde complete introuvable : $Backup" }
$src = Join-Path $base $Backup; $proj = Get-ProjectName $App; $dir = Get-AppDir $App
if (-not $Yes) {
    Write-Warn2 "Les donnees actuelles de '$App' vont etre remplacees par celles de $Backup."
    if ((Read-Host "Tapez le nom de l'application pour confirmer") -ne $App) { throw 'Restauration annulee.' }
}
Write-Step 'Controle de la sauvegarde'
& "$PSScriptRoot/verify-backup.ps1" -App $App -Backup $Backup
if (Invoke-Docker @('volume','ls','-q','--filter',"name=${proj}_db-data")) {
    Write-Step 'Sauvegarde de securite de l''etat actuel'
    & "$PSScriptRoot/backup.ps1" -App $App
}
Write-Step 'Restauration'
# Cree conteneurs et volumes au besoin, sans demarrer
Invoke-Compose $App @('up','--no-start')
Invoke-Compose $App @('stop')
$tools = Get-ServiceImage $App 'api-gw'
foreach ($v in 'db-data','db-config','storage-data') {
    $sh = "set -e; find /v -mindepth 1 -delete; tar --xattrs --xattrs-include='*' --numeric-owner -xzf /b/$v.tar.gz -C /v"
    Invoke-Docker @('run','--rm','--network','none','--user','0','--entrypoint','sh','-v',"${proj}_${v}:/v",'-v',"${src}:/b:ro",$tools,'-c',$sh) "Restauration $v" | Out-Null
    Write-Ok $v
}
Copy-Item (Join-Path $src 'app.env') (Join-Path $dir '.env') -Force
Protect-Path (Join-Path $dir '.env')
foreach ($s in 'functions','snippets') { Copy-Item (Join-Path $src "$s/*") (Join-Path $dir "volumes/$s") -Recurse -Force }
Invoke-Compose $App @('up','-d','--wait','--wait-timeout','420')
Write-Host "`nRestauration de $Backup terminee." -ForegroundColor Green
