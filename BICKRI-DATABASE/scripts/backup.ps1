<#
.SYNOPSIS  Sauvegarde complete : PostgreSQL + fichiers Storage + secrets + fonctions, et export SQL.
.DESCRIPTION
  L'instance est arretee quelques instants pour que base et fichiers soient coherents entre eux,
  puis remise dans son etat initial. -SqlOnly fait seulement l'export SQL, sans interruption.
.PARAMETER Verify  Restaure la copie dans des volumes temporaires isoles et relit toute la base.
.PARAMETER CopyTo  Copie vers un disque externe et controle les empreintes.
#>
param([string]$App = 'bickri-lib', [switch]$Verify, [switch]$SqlOnly, [string]$CopyTo)
. "$PSScriptRoot/common.ps1"
Assert-Docker | Out-Null; Assert-Installed $App
if ($CopyTo -and -not (Test-Path $CopyTo)) { throw "Destination introuvable : $CopyTo" }
$proj = Get-ProjectName $App; $dir = Get-AppDir $App
$running = (Get-RunningContainers $App).Count -gt 0
$name = Get-Date -Format 'yyyyMMdd-HHmmss'; if ($SqlOnly) { $name += '-sql' }
$dest = Join-Path (Join-Path $BackupRoot $App) $name
New-Item -ItemType Directory $dest -Force | Out-Null
Protect-Path $dest
$tools = Get-ServiceImage $App 'api-gw'   # GNU tar : conserve les attributs etendus de Storage
$dbImg = Get-ServiceImage $App 'db'
Write-Step "Sauvegarde de '$App' vers $dest"

if ($running) {
    $db = Get-ContainerId $App 'db'
    Invoke-Docker @('exec',$db,'sh','-c','set -e; pg_dump -U supabase_admin -d postgres | gzip > /tmp/d.sql.gz; pg_dumpall -U supabase_admin --roles-only --no-role-passwords | gzip > /tmp/r.sql.gz; gzip -t /tmp/d.sql.gz') 'Export SQL' | Out-Null
    Invoke-Docker @('cp','-q',"${db}:/tmp/d.sql.gz",(Join-Path $dest 'export.sql.gz')) | Out-Null
    Invoke-Docker @('cp','-q',"${db}:/tmp/r.sql.gz",(Join-Path $dest 'roles.sql.gz')) | Out-Null
    Invoke-Docker @('exec',$db,'rm','/tmp/d.sql.gz','/tmp/r.sql.gz') | Out-Null
    Write-Ok 'Export SQL (export.sql.gz, roles.sql.gz)'
} elseif ($SqlOnly) { throw 'L''export SQL exige une instance demarree.' }
else { Write-Warn2 'Instance arretee : pas d''export SQL, copie physique uniquement' }

if (-not $SqlOnly) {
    try {
        if ($running) { Invoke-Compose $App @('stop') }
        foreach ($v in 'db-data','db-config','storage-data') {
            Invoke-Docker @('run','--rm','--network','none','--user','0','--entrypoint','tar','-v',"${proj}_${v}:/v:ro",'-v',"${dest}:/b",$tools,'--xattrs','--xattrs-include=*','--numeric-owner','-czf',"/b/$v.tar.gz",'-C','/v','.') "Archive $v" | Out-Null
        }
        Write-Ok 'Volumes (PostgreSQL, configuration, Storage)'
    } finally { if ($running) { Invoke-Compose $App @('up','-d','--wait','--wait-timeout','420') } }
    Copy-Item (Join-Path $dir '.env') (Join-Path $dest 'app.env')
    foreach ($s in 'functions','snippets') { Copy-Item (Join-Path $dir "volumes/$s") (Join-Path $dest $s) -Recurse }
    Write-Ok 'Secrets (.env), fonctions et requetes enregistrees'
}

$files = Get-ChildItem $dest -File | ForEach-Object { [pscustomobject]@{ file = $_.Name; bytes = $_.Length; sha256 = (Get-Sha256 $_.FullName) } }
$kind = 'complete'; if ($SqlOnly) { $kind = 'sql' }
[pscustomobject]@{ app = $App; date = (Get-Date).ToString('s'); kind = $kind; postgres = $dbImg; files = @($files) } | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $dest 'manifest.json') -Encoding UTF8

$verified = 'non'
if ($Verify -and -not $SqlOnly) {
    Write-Step 'Verification par restauration temporaire'
    & "$PSScriptRoot/verify-backup.ps1" -App $App -Backup $name
    $verified = 'oui'
}
$external = 'non'
if ($CopyTo) {
    $target = Join-Path (Join-Path $CopyTo 'bickri-backups') "$App/$name"
    New-Item -ItemType Directory (Split-Path $target) -Force | Out-Null
    Copy-Item $dest $target -Recurse
    foreach ($f in $files) { if ((Get-Sha256 (Join-Path $target $f.file)) -ne $f.sha256) { throw "Copie externe corrompue : $($f.file)" } }
    Write-Ok "Copie externe controlee : $target"; $external = $target
}
$mb = [math]::Round((Get-ChildItem $dest -File | Measure-Object Length -Sum).Sum / 1MB, 1)
$hist = Join-Path $BackupRoot 'historique.csv'
[pscustomobject]@{ date = (Get-Date).ToString('s'); app = $App; sauvegarde = $name; type = $kind; taille_mo = $mb; verifiee = $verified; copie_externe = $external } | Export-Csv $hist -Append -NoTypeInformation -Encoding UTF8
Write-Host "`nSauvegarde $name terminee ($mb Mo)." -ForegroundColor Green
if (-not $CopyTo) { Write-Warn2 'Copie sur le meme SSD : elle ne protege pas d''une panne du disque. Utilisez -CopyTo E:\' }
