<#
.SYNOPSIS  Met a jour Supabase vers une version officielle, apres sauvegarde verifiee.
.EXAMPLE   .\bickri.cmd update                      # affiche la derniere version disponible
           .\bickri.cmd update -Ref self-hosted/v0.8.7
#>
param([string]$Ref)
. "$PSScriptRoot/common.ps1"
Assert-Docker | Out-Null
$cur = (Read-EnvFile $RootEnv)['SUPABASE_REF']
if (-not $Ref) {
    $r = Invoke-Capture 'git' @('ls-remote','--tags','--refs','https://github.com/supabase/supabase.git','self-hosted/v*')
    if ($r.Code -ne 0) { throw $r.Text }
    $last = $r.Text -split "`n" | ForEach-Object { if ($_ -match 'refs/tags/(self-hosted/v([\d.]+))$') { [pscustomobject]@{ n = $Matches[1]; v = [version]$Matches[2] } } } | Sort-Object v | Select-Object -Last 1
    Write-Host "Version installee : $cur`nDerniere version  : $($last.n)"
    if ($last.n -ne $cur) { Write-Host "Notes : https://github.com/supabase/supabase/blob/$($last.n)/docker/CHANGELOG.md`nPuis  : .\bickri.cmd update -Ref $($last.n)" }
    return
}
if ($Ref -eq $cur) { Write-Host "Deja en $Ref."; return }
if ((Get-RunningApps).Count) { throw 'Arretez les instances avant la mise a jour (.\bickri.cmd stop -All).' }
$new = Join-Path $Root 'supabase.new'
if (Test-Path $new) { throw "$new existe deja (mise a jour interrompue ?). Examinez-le puis supprimez-le." }
& "$PSScriptRoot/fetch-supabase.ps1" -Ref $Ref -Destination $new
$rx = 'image:\s*supabase/postgres:(\d+)\.'
$a = [regex]::Match([IO.File]::ReadAllText((Join-Path $SupabaseDir 'docker-compose.yml')), $rx).Groups[1].Value
$b = [regex]::Match([IO.File]::ReadAllText((Join-Path $new 'docker-compose.yml')), $rx).Groups[1].Value
if ($a -ne $b) { throw "PostgreSQL passe de la version $a a $b : une migration dediee est necessaire (guide officiel Supabase). Rien n'a ete modifie ; fichiers examines dans supabase.new." }
$apps = @((Get-Projects) | Where-Object { Test-Path (Join-Path (Get-AppDir $_.name) '.env') } | ForEach-Object { $_.name })
$exNew = Read-EnvFile (Join-Path $new '.env.example')
foreach ($x in $apps) {
    $have = Read-EnvFile (Join-Path (Get-AppDir $x) '.env')
    $miss = @($exNew.Keys | Where-Object { -not $have.ContainsKey($_) -and $_ -notin 'COMPOSE_FILE','FUNCTIONS_MEMORY_LIMIT' })
    if ($miss.Count) { Write-Warn2 "$x : nouvelles variables a examiner : $($miss -join ', ')" }
    if (Invoke-Docker @('volume','ls','-q','--filter',"name=$(Get-ProjectName $x)_db-data")) { & "$PSScriptRoot/backup.ps1" -App $x -Verify }
}
$oldDir = Join-Path $Root "supabase.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
Move-Item $SupabaseDir $oldDir; Move-Item $new $SupabaseDir
Set-EnvValues $RootEnv @{ SUPABASE_REF = $Ref }
foreach ($x in $apps) {
    # Fichiers de configuration officiels seulement ; vos fonctions restent en place.
    foreach ($s in 'api','db','realtime','pooler','logs','functions/main') {
        $from = Join-Path $SupabaseDir "volumes/$s"; $to = Join-Path (Get-AppDir $x) "volumes/$s"
        if (Test-Path $from) { New-Item -ItemType Directory $to -Force | Out-Null; Copy-Item (Join-Path $from '*') $to -Recurse -Force }
    }
    Invoke-Compose $x @('pull')
}
Write-Host "`nMise a jour vers $Ref preparee. Anciens fichiers : $oldDir" -ForegroundColor Green
Write-Host 'Demarrez puis validez chaque application : .\bickri.cmd start / validate'
