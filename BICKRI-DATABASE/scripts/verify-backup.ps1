<# .SYNOPSIS  Prouve qu'une sauvegarde est restaurable, sans toucher a l'instance. #>
param([Parameter(Mandatory)][string]$App, [Parameter(Mandatory)][string]$Backup)
. "$PSScriptRoot/common.ps1"
$src = Join-Path (Join-Path $BackupRoot $App) $Backup
if (-not (Test-Path (Join-Path $src 'manifest.json'))) { throw "Sauvegarde introuvable : $src" }
$m = Get-Content (Join-Path $src 'manifest.json') -Raw | ConvertFrom-Json
foreach ($f in $m.files) { if ((Get-Sha256 (Join-Path $src $f.file)) -ne $f.sha256) { throw "Fichier altere : $($f.file)" } }
Write-Ok "$(@($m.files).Count) empreintes SHA-256 conformes"
if ($m.kind -ne 'complete') { return }
$tools = Get-ServiceImage $App 'api-gw'; $t = "bickri-verif-$PID"
try {
    foreach ($v in 'db-data','db-config') {
        Invoke-Docker @('volume','create',"$t-$v") | Out-Null
        Invoke-Docker @('run','--rm','--network','none','--user','0','--entrypoint','tar','-v',"$t-${v}:/v",'-v',"${src}:/b:ro",$tools,'--numeric-owner','-xzf',"/b/$v.tar.gz",'-C','/v') "Extraction $v" | Out-Null
    }
    Invoke-Docker @('run','--rm','--network','none','--user','0','--entrypoint','tar','-v',"${src}:/b:ro",$tools,'-tzf','/b/storage-data.tar.gz') 'Lecture de l''archive Storage' | Out-Null
    Invoke-Docker @('run','-d','--name',$t,'--network','none','--memory','512m','-v',"$t-db-data:/var/lib/postgresql/data",'-v',"$t-db-config:/etc/postgresql-custom",$m.postgres,'postgres','-c','config_file=/etc/postgresql/postgresql.conf','-c','cron.launch_active_jobs=off') | Out-Null
    $ok = $false
    foreach ($i in 1..60) { if ((Invoke-Capture 'docker' @('exec',$t,'pg_isready','-U','supabase_admin','-h','localhost')).Code -eq 0) { $ok = $true; break }; Start-Sleep 1 }
    if (-not $ok) { throw 'PostgreSQL ne demarre pas depuis cette sauvegarde.' }
    Invoke-Docker @('exec',$t,'sh','-c','pg_dumpall -U supabase_admin > /dev/null') 'Relecture integrale' | Out-Null
    Write-Ok 'PostgreSQL a demarre sur la copie et toutes les bases ont ete relues'
} finally {
    # Ne supprime que les objets temporaires crees ci-dessus.
    Invoke-Capture 'docker' @('rm','-f',$t) | Out-Null
    foreach ($v in 'db-data','db-config') { Invoke-Capture 'docker' @('volume','rm',"$t-$v") | Out-Null }
}
