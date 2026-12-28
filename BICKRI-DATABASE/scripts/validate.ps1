<#
.SYNOPSIS  Execute les tests fonctionnels reels et ecrit un rapport dans logs/.
.DESCRIPTION
  Les objets de test sont prefixes "bickri_validation" et supprimes a la fin.
.PARAMETER WithRestore  Ajoute le cycle sauvegarde, suppression, restauration (l'instance redemarre).
#>
param([string]$App = 'bickri-lib', [switch]$WithRestore)
. "$PSScriptRoot/common.ps1"
Assert-Docker | Out-Null; Assert-Installed $App
$e = Read-EnvFile (Join-Path (Get-AppDir $App) '.env')
$u = $e.SUPABASE_PUBLIC_URL; $anon = $e.SUPABASE_PUBLISHABLE_KEY; $svc = $e.SUPABASE_SECRET_KEY
$results = New-Object Collections.ArrayList
$tag = "bickri-validation-$(Get-Random -Minimum 100000 -Maximum 999999)"
$users = @()

function Test-Case([string]$Name, [scriptblock]$Body) {
    try { $d = (& $Body | Select-Object -Last 1); $s = 'REUSSI'; Write-Ok "$Name : $d" }
    catch { $d = $_.Exception.Message; $s = 'ECHEC'; Write-Bad "$Name : $d" }
    [void]$results.Add([pscustomobject]@{ Test = $Name; Resultat = $s; Detail = ("$d" -replace '[\r\n|]+', ' ') })
}
function Assert-That($Cond, [string]$Msg) { if (-not $Cond) { throw $Msg } }
function Invoke-Api([string]$Method, [string]$Path, [string]$Key, [string]$Token, $Body, [hashtable]$Extra) {
    $h = @{}; if ($Key) { $h.apikey = $Key }; if ($Token) { $h.Authorization = "Bearer $Token" }
    if ($Extra) { foreach ($k in $Extra.Keys) { $h[$k] = $Extra[$k] } }
    $p = @{ Uri = "$u$Path"; Method = $Method; Headers = $h; UseBasicParsing = $true; TimeoutSec = 30 }
    if ($null -ne $Body) {
        if ($Body -is [byte[]]) { $p.Body = $Body; $p.ContentType = 'image/png' }
        else { $p.Body = (ConvertTo-Json $Body -Depth 6 -Compress); $p.ContentType = 'application/json' }
    }
    try {
        $r = Invoke-WebRequest @p; $c = $r.Content; $code = [int]$r.StatusCode
        if ($c -is [byte[]] -and "$($r.Headers['Content-Type'])" -match 'json|text') { $c = [Text.Encoding]::UTF8.GetString($c) }
    } catch {
        if (-not $_.Exception.Response) { throw }
        $code = [int]$_.Exception.Response.StatusCode; $c = "$($_.ErrorDetails.Message)"
    }
    $j = $null; if ($c -is [string] -and $c -match '^\s*[\[{]') { $j = $c | ConvertFrom-Json }
    [pscustomobject]@{ Code = $code; Json = $j; Raw = $c }
}
function New-TestUser([string]$Id) {
    $mail = "$tag-$Id@example.com"; $pw = "Aa1-$([guid]::NewGuid())"
    $r = Invoke-Api POST '/auth/v1/admin/users' $svc '' @{ email = $mail; password = $pw; email_confirm = $true }
    Assert-That ($r.Code -eq 200) "creation HTTP $($r.Code) $($r.Raw)"
    $l = Invoke-Api POST '/auth/v1/token?grant_type=password' $anon '' @{ email = $mail; password = $pw }
    Assert-That ($l.Code -eq 200 -and $l.Json.access_token) "connexion HTTP $($l.Code) $($l.Raw)"
    [pscustomobject]@{ id = $r.Json.id; mail = $mail; pw = $pw; token = $l.Json.access_token; refresh = $l.Json.refresh_token }
}
function Send-Ws($Ws, $Obj) {
    $b = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $Obj -Depth 8 -Compress))
    $Ws.SendAsync((New-Object 'ArraySegment[byte]' (,$b)), 'Text', $true, [Threading.CancellationToken]::None).Wait()
}
function Wait-Ws($Ws, [string]$Pattern, [int]$Seconds) {
    $end = (Get-Date).AddSeconds($Seconds); $buf = New-Object byte[] 65536; $seen = ''
    while ((Get-Date) -lt $end) {
        $ms = New-Object IO.MemoryStream
        do {
            $t = $Ws.ReceiveAsync((New-Object 'ArraySegment[byte]' (,$buf)), [Threading.CancellationToken]::None)
            if (-not $t.Wait([math]::Max(1, [int]($end - (Get-Date)).TotalMilliseconds))) { throw "aucun message '$Pattern' en $Seconds s. Recu : $seen" }
            $ms.Write($buf, 0, $t.Result.Count)
        } until ($t.Result.EndOfMessage)
        if ($t.Result.MessageType -eq 'Close') { throw 'connexion fermee par le serveur' }
        $m = [Text.Encoding]::UTF8.GetString($ms.ToArray()); $seen = $m
        if ($m -match $Pattern) { return $m }
    }
    throw "aucun message '$Pattern' en $Seconds s. Recu : $seen"
}

Write-Step "Validation de '$App' ($u)"
try {
    Test-Case '1. Conteneurs Docker' {
        $n = (Get-RunningContainers $App).Count
        $h = @((Invoke-Docker @('ps','--filter',"label=com.docker.compose.project=$(Get-ProjectName $App)",'--filter','health=healthy','-q')) -split "`n" | Where-Object { $_ }).Count
        Assert-That ($n -ge 9 -and $n -eq $h) "$h sains sur $n demarres (9 attendus)"; "$h/$n conteneurs sains"
    }
    Test-Case '2. Connexion PostgreSQL' {
        $c = New-Object Net.Sockets.TcpClient; $c.Connect('127.0.0.1', [int]$e.DB_HOST_PORT); $c.Close()
        $r = Invoke-Capture 'docker' @('exec','-e',"PGPASSWORD=$($e.POSTGRES_PASSWORD)",(Get-ContainerId $App 'db'),'psql','-h','db','-U','postgres','-XAtqc','show server_version')
        Assert-That ($r.Code -eq 0) $r.Text
        $w = Invoke-Capture 'docker' @('exec','-e','PGPASSWORD=faux',(Get-ContainerId $App 'db'),'psql','-h','db','-U','postgres','-XAtqc','select 1')
        Assert-That ($w.Code -ne 0) 'un mauvais mot de passe est accepte'
        "PostgreSQL $($r.Text), port local $($e.DB_HOST_PORT), mauvais mot de passe refuse"
    }
    Test-Case '3. Studio et protection administrateur' {
        $r = Invoke-Api GET '/api/platform/profile' '' '' $null; Assert-That ($r.Code -eq 401) "sans mot de passe : HTTP $($r.Code)"
        $b = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($e.DASHBOARD_USERNAME):$($e.DASHBOARD_PASSWORD)"))
        $r = Invoke-Api GET '/project/default' '' '' $null @{ Authorization = $b }; Assert-That ($r.Code -eq 200) "avec mot de passe : HTTP $($r.Code)"
        'HTTP 401 sans mot de passe, 200 avec'
    }
    Test-Case '4. Creation de table, index, vue, fonction, trigger, RLS' {
        Invoke-Sql $App @'
drop table if exists public.bickri_validation cascade;
create table public.bickri_validation (id bigint generated always as identity primary key, owner uuid not null default auth.uid() references auth.users(id) on delete cascade, note text not null, maj timestamptz);
create index on public.bickri_validation(owner);
create view public.bickri_validation_v with (security_invoker=on) as select id, note from public.bickri_validation;
create or replace function public.bickri_validation_f() returns trigger language plpgsql set search_path='' as $f$ begin new.maj := now(); return new; end $f$;
create trigger t before insert on public.bickri_validation for each row execute function public.bickri_validation_f();
alter table public.bickri_validation enable row level security;
create policy p on public.bickri_validation to authenticated using (owner = (select auth.uid())) with check (owner = (select auth.uid()));
grant select, insert, update, delete on public.bickri_validation to authenticated, service_role;
grant select on public.bickri_validation to anon;
alter publication supabase_realtime add table public.bickri_validation;
notify pgrst, 'reload schema';
'@ | Out-Null
        Start-Sleep 2
        $n = Invoke-Sql $App 'select count(*) from pg_policies where tablename=''bickri_validation'''; Assert-That ($n -eq '1') "politiques : $n"; 'objets crees'
    }
    Test-Case '5. Auth : creation, connexion, JWT' {
        $script:users += New-TestUser 'a'; $script:users += New-TestUser 'b'
        $r = Invoke-Api GET '/auth/v1/user' $anon $users[0].token $null; Assert-That ($r.Json.id -eq $users[0].id) "HTTP $($r.Code)"
        $r = Invoke-Api POST '/auth/v1/token?grant_type=password' $anon '' @{ email = $users[0].mail; password = 'faux' }; Assert-That ($r.Code -eq 400) "mauvais mot de passe : HTTP $($r.Code)"
        '2 utilisateurs connectes, mauvais mot de passe refuse'
    }
    Test-Case '6. API REST : insertion et lecture' {
        $r = Invoke-Api POST '/rest/v1/bickri_validation' $anon $users[0].token @{ note = $tag } @{ Prefer = 'return=representation' }
        Assert-That ($r.Code -eq 201) "HTTP $($r.Code) $($r.Raw)"
        $r = Invoke-Api GET '/rest/v1/bickri_validation?select=note,maj' $anon $users[0].token $null
        Assert-That (@($r.Json).Count -eq 1 -and @($r.Json)[0].note -eq $tag -and @($r.Json)[0].maj) "HTTP $($r.Code) $($r.Raw)"; 'ligne inseree, relue, trigger execute'
    }
    Test-Case '7. Permissions RLS' {
        $r = Invoke-Api GET '/rest/v1/bickri_validation' $anon $users[1].token $null; Assert-That ($r.Code -eq 200 -and "$($r.Raw)".Trim() -eq '[]') "B voit : $($r.Raw)"
        $r = Invoke-Api GET '/rest/v1/bickri_validation' $anon '' $null; Assert-That ($r.Code -eq 200 -and "$($r.Raw)".Trim() -eq '[]') "anonyme : HTTP $($r.Code) $($r.Raw)"
        $r = Invoke-Api POST '/rest/v1/bickri_validation' $anon $users[1].token @{ note = 'x'; owner = $users[0].id }; Assert-That ($r.Code -eq 403) "usurpation : HTTP $($r.Code)"
        $r = Invoke-Api GET '/rest/v1/bickri_validation' '' '' $null; Assert-That ($r.Code -eq 401) "sans cle : HTTP $($r.Code)"
        $r = Invoke-Api GET '/rest/v1/bickri_validation' $svc '' $null; Assert-That (@($r.Json).Count -eq 1) "service : $($r.Raw)"
        'B et anonyme ne voient rien, usurpation 403, sans cle 401'
    }
    Test-Case '8. Storage : bucket prive, fichier, URL signee' {
        [byte[]]$png = [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')
        $r = Invoke-Api POST '/storage/v1/bucket' $svc '' @{ id = $tag; name = $tag; public = $false }; Assert-That ($r.Code -eq 200) "bucket HTTP $($r.Code) $($r.Raw)"
        $r = Invoke-Api POST "/storage/v1/object/$tag/t.png" $svc '' $png; Assert-That ($r.Code -eq 200) "envoi HTTP $($r.Code) $($r.Raw)"
        $r = Invoke-Api POST "/storage/v1/object/$tag/x.png" $anon $users[0].token $png; Assert-That ($r.Code -ge 400) 'envoi sans politique accepte'
        $r = Invoke-Api GET "/storage/v1/object/public/$tag/t.png" '' '' $null; Assert-That ($r.Code -ge 400) 'fichier prive lisible publiquement'
        $r = Invoke-Api POST "/storage/v1/object/sign/$tag/t.png" $svc '' @{ expiresIn = 60 }; Assert-That ($r.Json.signedURL) "signature HTTP $($r.Code)"
        $f = Invoke-Api GET "/storage/v1$($r.Json.signedURL)" '' '' $null
        Assert-That ($f.Code -eq 200 -and [Convert]::ToBase64String([byte[]]$f.Raw) -eq [Convert]::ToBase64String($png)) "contenu different (HTTP $($f.Code))"
        'envoi, acces public refuse, URL signee identique octet par octet'
    }
    Test-Case '9. Realtime : evenement PostgreSQL' {
        $ws = New-Object Net.WebSockets.ClientWebSocket
        $cts = New-Object Threading.CancellationTokenSource 20000
        $ws.ConnectAsync([Uri]("$u/realtime/v1/websocket?apikey=$anon&vsn=1.0.0" -replace '^http', 'ws'), $cts.Token).Wait()
        try {
            Send-Ws $ws @{ topic = 'realtime:validation'; event = 'phx_join'; ref = '1'; join_ref = '1'; payload = @{ access_token = $users[0].token; config = @{ postgres_changes = @(@{ event = 'INSERT'; schema = 'public'; table = 'bickri_validation' }) } } }
            Wait-Ws $ws 'Subscribed to PostgreSQL' 40 | Out-Null
            $r = Invoke-Api POST '/rest/v1/bickri_validation' $anon $users[0].token @{ note = "$tag-rt" }; Assert-That ($r.Code -eq 201) "insertion HTTP $($r.Code)"
            Wait-Ws $ws "$tag-rt" 20 | Out-Null
        } finally { $ws.Dispose() }
        'INSERT recu par WebSocket'
    }
    Test-Case '10. Edge Functions' {
        $r = Invoke-Api GET '/functions/v1/hello' $anon '' $null; Assert-That ($r.Code -eq 200) "HTTP $($r.Code) $($r.Raw)"; "reponse : $($r.Raw)"
    }
    Test-Case '11. Auth : rafraichissement et deconnexion' {
        $r = Invoke-Api POST '/auth/v1/token?grant_type=refresh_token' $anon '' @{ refresh_token = $users[1].refresh }; Assert-That ($r.Code -eq 200) "rafraichissement HTTP $($r.Code)"
        $n = $r.Json; $r = Invoke-Api POST '/auth/v1/logout' $anon $n.access_token $null; Assert-That ($r.Code -eq 204) "deconnexion HTTP $($r.Code)"
        $r = Invoke-Api POST '/auth/v1/token?grant_type=refresh_token' $anon '' @{ refresh_token = $n.refresh_token }; Assert-That ($r.Code -ge 400) 'session encore valide apres deconnexion'; 'session renouvelee puis revoquee'
    }
    Test-Case '12. Exposition reseau' {
        $p = (Invoke-Docker @('ps','--filter',"label=com.docker.compose.project=$(Get-ProjectName $App)",'--format','{{.Ports}}')) -split "`n|, " | Where-Object { $_ -match '->' }
        $b = @($p | Where-Object { $_ -notmatch '^127\.0\.0\.1:' }); Assert-That ($b.Count -eq 0) "exposes : $($b -join ', ')"; "$(@($p).Count) ports, tous sur 127.0.0.1"
    }
    if ($WithRestore) {
        Test-Case '13. Sauvegarde, suppression, restauration' {
            & "$PSScriptRoot/backup.ps1" -App $App -Verify | Out-Host
            $bk = (Get-ChildItem (Join-Path $BackupRoot $App) -Directory | Where-Object { $_.Name -notmatch 'sql' } | Sort-Object Name | Select-Object -Last 1).Name
            Invoke-Sql $App 'drop table public.bickri_validation cascade' | Out-Null
            $r = Invoke-Api DELETE "/storage/v1/object/$tag/t.png" $svc '' $null; Assert-That ($r.Code -eq 200) "suppression fichier HTTP $($r.Code)"
            & "$PSScriptRoot/restore.ps1" -App $App -Backup $bk -Yes | Out-Host
            $n = Invoke-Sql $App "select count(*) from public.bickri_validation where note like '$tag%'"; Assert-That ($n -eq '2') "lignes restaurees : $n"
            $r = Invoke-Api GET "/storage/v1/object/$tag/t.png" $svc '' $null; Assert-That ($r.Code -eq 200) "fichier restaure : HTTP $($r.Code)"
            $r = Invoke-Api POST '/auth/v1/token?grant_type=password' $anon '' @{ email = $users[0].mail; password = $users[0].pw }; Assert-That ($r.Code -eq 200) "connexion apres restauration : HTTP $($r.Code)"
            'table, fichier et compte supprimes puis retrouves'
        }
    }
} finally {
    Write-Step 'Nettoyage des objets de test'
    try {
        Invoke-Api POST "/storage/v1/bucket/$tag/empty" $svc '' @{} | Out-Null
        Invoke-Api DELETE "/storage/v1/bucket/$tag" $svc '' $null | Out-Null
        Invoke-Sql $App 'drop table if exists public.bickri_validation cascade; drop function if exists public.bickri_validation_f()' | Out-Null
        foreach ($x in $users) { Invoke-Api DELETE "/auth/v1/admin/users/$($x.id)" $svc '' $null | Out-Null }
        Write-Ok 'Termine'
    } catch { Write-Warn2 "Nettoyage incomplet : $($_.Exception.Message)" }
}
$fail = @($results | Where-Object { $_.Resultat -eq 'ECHEC' }).Count
$file = Join-Path $LogDir "validation-$App-$(Get-Date -Format 'yyyyMMdd-HHmmss').md"
$md = @("# Rapport de validation : $App", '', "- Date : $(Get-Date -Format 's')", "- Supabase : $((Read-EnvFile $RootEnv).SUPABASE_REF)", "- Resultat : $($results.Count - $fail) reussis, $fail echecs", '', '| Test | Resultat | Detail |', '|---|---|---|')
$md += $results | ForEach-Object { "| $($_.Test) | $($_.Resultat) | $($_.Detail) |" }
$md += '', 'Non testes automatiquement : e-mails (verification, mot de passe oublie), qui exigent un serveur SMTP reel.'
if (-not $WithRestore) { $md += 'Non teste ici : sauvegarde et restauration (option -WithRestore).' }
[IO.File]::WriteAllLines($file, $md, (New-Object Text.UTF8Encoding($true)))
Write-Host "`nRapport : $file"
if ($fail) { Write-Host "$fail test(s) en echec." -ForegroundColor Red; exit 1 }
Write-Host 'Tous les tests executes sont reussis.' -ForegroundColor Green
