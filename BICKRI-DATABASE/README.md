# BICKRI DATABASE CLOUD

Backend privé auto-hébergé : PostgreSQL 17 + Supabase officiel, une instance isolée par application, sous Docker.
Conçu pour un PC Windows 11 avec 8 Go de RAM, transférable sur un VPS.

## Démarrage

Dans PowerShell, depuis `C:\BICKRI-DATABASE` :

```powershell
.\bickri.cmd install -App bickri-lib
.\bickri.cmd start -App bickri-lib
.\bickri.cmd validate -App bickri-lib -WithRestore
```

Studio s'ouvre ensuite sur l'adresse affichée (`http://localhost:8050` pour `bickri-lib`). L'identifiant est `bickri` ; le mot de passe est `DASHBOARD_PASSWORD` dans `applications\bickri-lib\.env`.

Le premier `install` télécharge plusieurs Go d'images. Le premier `start` exige aussi Internet : les Edge Functions y téléchargent leurs dépendances.

## Commandes

| Commande | Effet |
|---|---|
| `install -App x` | Vérifie le PC, récupère Supabase, génère des secrets uniques. `-CheckOnly` : vérification seule |
| `start` / `stop` / `restart -App x` | Gère l'instance. `stop` conserve toutes les données ; `stop -All` arrête tout |
| `health-check -App x` | Santé, ports exposés, mémoire |
| `validate -App x` | Tests réels et rapport dans `logs\`. `-WithRestore` : ajoute le cycle de restauration |
| `backup -App x` | Sauvegarde complète. `-Verify` : la restaure à blanc ; `-CopyTo E:\` : copie externe ; `-SqlOnly` : export sans interruption |
| `restore -App x -Backup nom` | Restaure, après une sauvegarde de sécurité et une confirmation |
| `update` | Affiche la dernière version ; `-Ref ...` l'installe après sauvegarde vérifiée |

## Applications

| Application | API et Studio | PostgreSQL |
|---|---|---|
| `kaocen-ai` | 8010 | 5410 |
| `bcx` | 8020 | 5420 |
| `le-niger-et-ses-merveilles` | 8030 | 5430 |
| `bickri-service-agency` | 8040 | 5440 |
| `bickri-lib` | 8050 | 5450 |

Pour en ajouter une : une ligne dans `applications/projects.json`, puis `install -App <nom>`.
`start` refuse de lancer deux instances à la fois (contournable avec `-Force`).

## À ne jamais faire

- `docker compose down -v` ou « Clean / Purge data » dans Docker Desktop : cela efface les bases.
- Publier un `.env` ou un dossier `backups\` : ils contiennent tous les secrets.
- Mettre `SUPABASE_SECRET_KEY` ou `SERVICE_ROLE_KEY` dans un site ou une application mobile.

Voir [l'architecture et la sécurité](documentation/architecture.md) et [la connexion des applications](documentation/connexion-applications.md).
