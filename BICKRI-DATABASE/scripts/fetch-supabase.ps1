# Usage interne : recupere le dossier docker/ officiel d'une version Supabase.
param([Parameter(Mandatory)][string]$Ref, [Parameter(Mandatory)][string]$Destination)
. "$PSScriptRoot/common.ps1"
if (Test-Path $Destination) { throw "$Destination existe deja." }
$tmp = Join-Path $Root "supabase.tmp-$PID"
try {
    $r = Invoke-Capture 'git' @('clone','--quiet','--depth','1','--filter=blob:none','--sparse','--branch',$Ref,'https://github.com/supabase/supabase.git',$tmp)
    if ($r.Code -ne 0) { throw "Clonage impossible : $($r.Text)" }
    $r = Invoke-Capture 'git' @('-C',$tmp,'sparse-checkout','set','docker')
    if ($r.Code -ne 0) { throw "Extraction impossible : $($r.Text)" }
    if (-not (Test-Path (Join-Path $tmp 'docker/docker-compose.yml'))) { throw 'docker-compose.yml officiel introuvable.' }
    Move-Item (Join-Path $tmp 'docker') $Destination
    [IO.File]::WriteAllText((Join-Path $Destination '.bickri-ref'), $Ref)
    Write-Ok "Fichiers officiels $Ref recuperes"
} finally { if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force } }
