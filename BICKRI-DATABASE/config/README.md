# Où se trouve la configuration

Les chemins officiels de Supabase sont conservés ; ce dossier ne contient volontairement aucune copie.

- Base : `docker-compose.yml` (service `db`) et `applications/<app>/volumes/db/`
- Auth et Storage : `applications/<app>/.env`
- Passerelle : `applications/<app>/volumes/api/kong.yml`
