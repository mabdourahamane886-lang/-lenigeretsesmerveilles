# Architecture et sécurité

## Isolation

Chaque application est une instance Supabase complète et séparée : conteneurs, réseau, volumes, utilisateurs, clés et mots de passe propres.

| Option | Isolation | Décision |
|---|---|---|
| Instances séparées | Forte : une clé volée n'ouvre qu'une application | **Retenue** |
| Plusieurs bases dans un PostgreSQL | Moyenne : Auth, Storage et Studio ne visent qu'une base | Écartée |
| Schémas et rôles séparés | Faible : utilisateurs et clé `service_role` partagés | Écartée |

Contrepartie : environ 1,2 Go de RAM par instance (mesuré sous Linux). Sur 8 Go, une seule tourne à la fois.
Les dossiers `applications/` rangent la configuration ; ce sont les volumes, réseaux et secrets distincts qui isolent.

## Fichiers

- `supabase/` : fichiers officiels, téléchargés à une version fixe, jamais modifiés.
- `docker-compose.yml` : surcouche Bickri (plafonds mémoire, ports locaux, volumes nommés, passerelle Kong).
- `.env` : réglages communs, sans secret. `applications/<app>/.env` : secrets de l'application.
- `applications/<app>/volumes/functions/` : Edge Functions de l'application.

PostgreSQL et Storage sont dans des volumes Docker nommés et non dans des dossiers Windows, qui ne gèrent pas les permissions POSIX et attributs étendus dont ils ont besoin.

## Services

Actifs : PostgreSQL, Studio, Kong, Auth, PostgREST, Realtime, Storage, Edge Functions, postgres-meta.
Désactivés pour économiser la RAM : pooler Supavisor, imgproxy (redimensionnement d'images), journaux Logflare/Vector.
Kong est la variante officielle `docker-compose.kong.yml` ; Supabase utilise désormais Envoy par défaut.

## Sécurité

- Secrets créés par les générateurs officiels, dans un conteneur sans réseau, sans jamais être affichés.
- `start` refuse toute valeur d'exemple.
- Tous les ports sont liés à `127.0.0.1` : rien n'est joignable depuis le réseau ou Internet.
- Studio et la documentation de l'API sont protégés par mot de passe.
- Les nouvelles tables ne sont pas accessibles par l'API tant qu'un `GRANT` explicite n'est pas donné. Activez aussi RLS sur chaque table.

Avant un VPS : HTTPS (variante officielle Caddy ou Nginx), pare-feu, Studio derrière un VPN, `BICKRI_RESTART=unless-stopped`, SMTP réel, sauvegardes hors machine.

## Sauvegardes

Une sauvegarde complète arrête l'instance quelques instants, archive base, Storage et secrets dans un état cohérent, puis la relance.
Elle contient les secrets, sinon elle serait inutilisable : chiffrez le disque externe (BitLocker).
Rien n'est effacé automatiquement ; triez vous-même `backups\` pour préserver le SSD.

## Limites

- E-mails (vérification, mot de passe oublié) : à configurer avec les variables `SMTP_*`. Sans SMTP, seule la création de comptes par l'administrateur fonctionne.
- Fichiers limités à 50 Mo (valeur officielle) : insuffisant pour de longues vidéos.
- Pas de restauration à un instant précis (PITR) ni de gestion multi-projets dans Studio.
- L'export SQL sert à la portabilité ; la restauration automatisée utilise la copie complète.
- L'interface « Bickri Database Studio » n'est pas développée : elle viendra après validation des services.
