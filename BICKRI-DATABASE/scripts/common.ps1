# Fonctions partagees. Compatible Windows PowerShell 5.1 et PowerShell 7.
$ErrorActionPreference = 'Stop'
$Root         = Split-Path -Parent $PSScriptRoot
$SupabaseDir  = Join-Path $Root 'supabase'
$RootEnv      = Join-Path $Root '.env'
$OnWindows    = ($env:OS -eq 'Windows_NT')
$BackupRoot   = Join-Path $Root 'backups'
$LogDir       = Join-Path $Root 'logs'
$ProgressPreference = 'SilentlyContinue'

function Write-Step($m) { Write-Host "`n== $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "  [OK]     $m" -ForegroundColor Green }
function Write-Warn2($m){ Write-Host "  [ALERTE] $m" -ForegroundColor Yellow }
function Write-Bad($m)  { Write-Host "  [ECHEC]  $m" -ForegroundColor Red }

function Get-Projects { ,@((Get-Content (Join-Path $Root 'applications/projects.json') -Raw | ConvertFrom-Json) | ForEach-Object { $_ }) }

function Get-Project([string]$App) {
    $p = (Get-Projects) | Where-Object { $_.name -eq $App }
    if (-not $p) { throw "Application inconnue : '$App'. Voir applications/projects.json : $(((Get-Projects) | ForEach-Object { $_.name }) -join ', ')" }
    $p
}
function Get-AppDir([string]$App) { Join-Path (Join-Path $Root 'applications') $App }
function Get-ProjectName([string]$App) { "bickri-$App" }

# Execute un programme en capturant sa sortie, sans que stderr leve une exception (PS 5.1).
function Invoke-Capture([string]$Exe, [string[]]$Arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" } } finally { $ErrorActionPreference = $old }
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out -join "`n") }
}
function Invoke-Docker([string[]]$Arguments, [string]$What = 'docker') {
    $r = Invoke-Capture 'docker' $Arguments
    if ($r.Code -ne 0) { throw "$What a echoue (code $($r.Code)) :`n$($r.Text)" }
    $r.Text
}

function Read-EnvFile([string]$Path) {
    $h = @{}
    foreach ($l in [IO.File]::ReadAllLines($Path)) {
        if ($l -match '^([A-Za-z_][A-Za-z_0-9]*)=(.*)$') { $h[$Matches[1]] = $Matches[2].Trim('"') }
    }
    $h
}
function Set-EnvValues([string]$Path, [hashtable]$Values) {
    $left = @{}; foreach ($k in $Values.Keys) { $left[$k] = $Values[$k] }
    $lines = foreach ($l in [IO.File]::ReadAllLines($Path)) {
        if ($l -match '^([A-Za-z_][A-Za-z_0-9]*)=' -and $left.ContainsKey($Matches[1])) {
            $k = $Matches[1]; "$k=$($left[$k])"; $left.Remove($k)
        } else { $l }
    }
    foreach ($k in $left.Keys) { $lines += "$k=$($left[$k])" }
    # LF et UTF-8 sans BOM : exige par Docker Compose et les scripts officiels
    [IO.File]::WriteAllText($Path, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
}

function Protect-Path([string]$Path) {
    if ($OnWindows) {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $f = ''; if (Test-Path $Path -PathType Container) { $f = '(OI)(CI)' }
        # Utilisateur courant, SYSTEM, Administrateurs (SID : independants de la langue)
        $r = Invoke-Capture 'icacls' @($Path, '/inheritance:r', '/grant:r', "*${me}:${f}F", "*S-1-5-18:${f}F", "*S-1-5-32-544:${f}F")
    } else {
        $mode = '600'; if (Test-Path $Path -PathType Container) { $mode = '700' }
        $r = Invoke-Capture 'chmod' @($mode, $Path)
    }
    if ($r.Code -ne 0) { throw "Impossible de proteger $Path : $($r.Text)" }
}

function Assert-Installed([string]$App) {
    Get-Project $App | Out-Null
    if (-not (Test-Path (Join-Path $SupabaseDir 'docker-compose.yml')) -or -not (Test-Path (Join-Path (Get-AppDir $App) '.env'))) {
        throw "'$App' n'est pas installe. Lancez : .\bickri.cmd install -App $App"
    }
    # Interdit tout demarrage avec une valeur d'exemple officielle.
    $ex = Read-EnvFile (Join-Path $SupabaseDir '.env.example'); $cur = Read-EnvFile (Join-Path (Get-AppDir $App) '.env')
    foreach ($k in 'POSTGRES_PASSWORD','JWT_SECRET','ANON_KEY','SERVICE_ROLE_KEY','DASHBOARD_PASSWORD','SECRET_KEY_BASE','REALTIME_DB_ENC_KEY','VAULT_ENC_KEY','PG_META_CRYPTO_KEY','S3_PROTOCOL_ACCESS_KEY_ID','S3_PROTOCOL_ACCESS_KEY_SECRET') {
        if (-not $cur[$k] -or $cur[$k] -eq $ex[$k]) { throw "$k est vide ou contient encore la valeur d'exemple dans applications/$App/.env. Demarrage refuse." }
    }
}

function Get-ComposeArgs([string]$App) {
    $d = Get-AppDir $App
    @('compose', '-p', (Get-ProjectName $App), '--project-directory', $d,
      '--env-file', $RootEnv, '--env-file', (Join-Path $d '.env'),
      '-f', (Join-Path $SupabaseDir 'docker-compose.yml'),
      '-f', (Join-Path $SupabaseDir 'docker-compose.kong.yml'),
      '-f', (Join-Path $Root 'docker-compose.yml'))
}
function Invoke-Compose([string]$App, [string[]]$Arguments) {
    $all = (Get-ComposeArgs $App) + $Arguments
    & docker @all | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "docker compose $($Arguments -join ' ') a echoue pour $App (code $LASTEXITCODE)." }
}
function Get-RunningContainers([string]$App) {
    ,@((Invoke-Docker @('ps','--filter',"label=com.docker.compose.project=$(Get-ProjectName $App)",'--format','{{.Names}}')) -split "`n" | Where-Object { $_ })
}
function Get-RunningApps { ,@((Get-Projects) | Where-Object { (Get-RunningContainers $_.name).Count -gt 0 } | ForEach-Object { $_.name }) }
function Get-ContainerId([string]$App, [string]$Service) {
    $id = Invoke-Docker @('ps','-q','--filter',"label=com.docker.compose.project=$(Get-ProjectName $App)",'--filter',"label=com.docker.compose.service=$Service")
    if (-not $id) { throw "Le service '$Service' de '$App' n'est pas demarre." }
    ($id -split "`n")[0]
}
function Invoke-Sql([string]$App, [string]$Sql) {
    # Administrateur local, via la socket interne du conteneur. Pas de guillemets doubles dans $Sql (PS 5.1).
    (Invoke-Docker @('exec',(Get-ContainerId $App 'db'),'psql','-U','supabase_admin','-d','postgres','-v','ON_ERROR_STOP=1','-XAtqc',$Sql) 'SQL').Trim()
}
function Get-ServiceImage([string]$App, [string]$Service) {
    $r = Invoke-Capture 'docker' ((Get-ComposeArgs $App) + @('config','--format','json'))
    if ($r.Code -ne 0) { throw $r.Text }
    ($r.Text.Substring($r.Text.IndexOf('{')) | ConvertFrom-Json).services.$Service.image
}

function Get-FreeRamGB {
    if ($OnWindows) { [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 2) }
    else { [math]::Round(([regex]::Match([IO.File]::ReadAllText('/proc/meminfo'), 'MemAvailable:\s+(\d+)').Groups[1].Value) / 1MB, 2) }
}
function Assert-Docker {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker est introuvable. Installez Docker Desktop.' }
    $r = Invoke-Capture 'docker' @('version','--format','{{.Server.Version}} {{.Server.Os}}')
    if ($r.Code -ne 0) { throw "Docker Engine ne repond pas. Demarrez Docker Desktop.`n$($r.Text)" }
    if ($r.Text -notmatch 'linux') { throw 'Docker utilise des conteneurs Windows. Passez aux conteneurs Linux.' }
    $r.Text.Trim()
}
function Get-Sha256([string]$Path) { (Get-FileHash $Path -Algorithm SHA256).Hash.ToLower() }
