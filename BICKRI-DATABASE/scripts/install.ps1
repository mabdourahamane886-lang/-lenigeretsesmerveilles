<#
.SYNOPSIS  Prepare une instance Supabase isolee pour une application. Ne la demarre pas.
.EXAMPLE   .\bickri.cmd install -App bickri-lib
.NOTES     Relancable sans risque : ne remplace jamais un .env ni un volume existant.
#>
param([string]$App = 'bickri-lib', [switch]$CheckOnly, [switch]$SkipPull)
. "$PSScriptRoot/common.ps1"
$p = Get-Project $App

Write-Step 'Verification de l''environnement'
Write-Ok "Docker Engine $(Assert-Docker)"
Write-Ok "Docker Compose $(Invoke-Docker @('compose','version','--short'))"
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git est introuvable (https://git-scm.com).' }
Write-Ok 'Git present'
$vm = [math]::Round([double](Invoke-Docker @('info','--format','{{.MemTotal}}')) / 1GB, 2)
if ($vm -lt 2.7) { Write-Warn2 "Docker ne dispose que de $vm Go (3 Go conseilles : %USERPROFILE%\.wslconfig)" } else { Write-Ok "Memoire allouee a Docker : $vm Go" }
$free = Get-FreeRamGB
if ($free -lt 2) { Write-Warn2 "RAM libre : $free Go. Fermez des applications avant 'start'." } else { Write-Ok "RAM libre : $free Go" }
$disk = [math]::Round((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Root))).AvailableFreeSpace / 1GB, 1)
if ($disk -lt 20) { throw "Espace disque insuffisant : $disk Go libres, 20 Go requis." }
Write-Ok "Espace disque libre : $disk Go"
foreach ($f in 'docker-compose.yml','.env.example','applications/projects.json') { if (-not (Test-Path (Join-Path $Root $f))) { throw "Fichier manquant : $f" } }
Write-Ok 'Fichiers du projet presents'
if ($CheckOnly) { return }

if (-not (Test-Path $RootEnv)) { Copy-Item (Join-Path $Root '.env.example') $RootEnv; Write-Ok '.env commun cree' }
$ref = (Read-EnvFile $RootEnv)['SUPABASE_REF']

Write-Step "Fichiers officiels Supabase ($ref)"
if (Test-Path (Join-Path $SupabaseDir 'docker-compose.yml')) { Write-Ok 'Deja presents' }
else { & "$PSScriptRoot/fetch-supabase.ps1" -Ref $ref -Destination $SupabaseDir }

Write-Step "Instance '$App'"
$dir = Get-AppDir $App; $envFile = Join-Path $dir '.env'
if (Test-Path $envFile) { Write-Ok 'Secrets existants conserves' }
else {
    if ((Invoke-Docker @('volume','ls','-q','--filter',"name=$(Get-ProjectName $App)_db-data"))) {
        throw "Un volume de donnees existe pour '$App' mais son .env manque. De nouveaux secrets rendraient ces donnees inutilisables : restaurez d'abord applications/$App/.env depuis une sauvegarde."
    }
    $yml = [IO.File]::ReadAllText((Join-Path $SupabaseDir 'docker-compose.yml'))
    $img = [regex]::Match($yml, 'image:\s*(supabase/postgres-meta:\S+)').Groups[1].Value
    # Generateurs officiels (openssl + node) dans une image deja requise par la pile, sans reseau.
    # Leur sortie contient les secrets : elle n'est jamais affichee.
    $sh = 'set -e; mkdir /tmp/k; cd /tmp/k; cp /src/.env.example .env; cp /src/docker-compose.yml .; sh /src/utils/generate-keys.sh --update-env; sh /src/utils/add-new-auth-keys.sh --update-env; cp .env /out/.env.new'
    Write-Host "  Preparation de $img ..."
    & docker pull -q $img | Out-Null
    $r = Invoke-Capture 'docker' @('run','--rm','--network','none','--user','0','-v',"${SupabaseDir}:/src:ro",'-v',"${dir}:/out",'--entrypoint','sh',$img,'-c',$sh)
    $new = Join-Path $dir '.env.new'
    if ($r.Code -ne 0 -or -not (Test-Path $new)) { throw "Generation des secrets echouee (code $($r.Code))." }
    $api = "http://localhost:$($p.apiPort)"
    Set-EnvValues $new @{
        SUPABASE_PUBLIC_URL = $api; API_EXTERNAL_URL = "$api/auth/v1"
        API_GW_HTTP_PORT = $p.apiPort; DB_HOST_PORT = $p.dbPort; POOLER_HOST_PORT = ($p.dbPort + 1)
        STUDIO_DEFAULT_ORGANIZATION = '"Bickri Database Cloud"'; STUDIO_DEFAULT_PROJECT = "`"$($p.title)`""
        DASHBOARD_USERNAME = 'bickri'; POOLER_TENANT_ID = $App; OPENAI_API_KEY = ''
        GLOBAL_S3_BUCKET = $App; STORAGE_TENANT_ID = $App; REGION = 'local'
    }
    # Le plafond memoire des fonctions est regle dans le .env commun.
    $t = [IO.File]::ReadAllText($new) -replace '(?m)^FUNCTIONS_MEMORY_LIMIT=.*\n', '' -replace '(?m)^COMPOSE_FILE=.*\n', ''
    [IO.File]::WriteAllText($new, $t, (New-Object Text.UTF8Encoding($false)))
    Move-Item $new $envFile
    Protect-Path $envFile
    Write-Ok 'Secrets uniques generes (applications/<app>/.env, acces restreint)'
}
if (-not (Test-Path (Join-Path $dir 'volumes'))) { Copy-Item (Join-Path $SupabaseDir 'volumes') $dir -Recurse; Write-Ok 'Fichiers de configuration de l''instance copies' }
Assert-Installed $App
Invoke-Docker ((Get-ComposeArgs $App) + @('config','-q')) 'Validation Compose' | Out-Null
Write-Ok 'Configuration Compose valide'
if (-not $SkipPull) { Write-Step 'Telechargement des images (plusieurs Go la premiere fois)'; Invoke-Compose $App @('pull') }
Write-Host "`nInstallation prete. Demarrage : .\bickri.cmd start -App $App" -ForegroundColor Green
