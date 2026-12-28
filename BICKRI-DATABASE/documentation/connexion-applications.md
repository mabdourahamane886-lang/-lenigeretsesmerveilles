# Connecter une application

Les valeurs sont dans `applications/<app>/.env`.

| Variable | Usage | Dans le navigateur ou le mobile ? |
|---|---|---|
| `SUPABASE_PUBLIC_URL` | Adresse de l'API | Oui |
| `SUPABASE_PUBLISHABLE_KEY` | Clé publique, limitée par RLS | Oui |
| `SUPABASE_SECRET_KEY` | Contourne RLS | **Jamais** : serveur uniquement |
| `POSTGRES_PASSWORD` | Administration de la base | **Jamais** |

```js
import { createClient } from '@supabase/supabase-js'
const supabase = createClient('http://localhost:8050', 'sb_publishable_...')
```

Connexion SQL directe : hôte `127.0.0.1`, port `54x0` de l'application, base et utilisateur `postgres`.

## Modèle de table sécurisée

```sql
create table public.notes (
  id bigint generated always as identity primary key,
  owner uuid not null default auth.uid() references auth.users(id) on delete cascade,
  contenu text not null
);
create index on public.notes (owner);
alter table public.notes enable row level security;
create policy "proprietaire" on public.notes to authenticated
  using (owner = (select auth.uid())) with check (owner = (select auth.uid()));
grant select, insert, update, delete on public.notes to authenticated;
-- Temps réel, si nécessaire :
alter publication supabase_realtime add table public.notes;
```

## Edge Function

Créez `applications/<app>/volumes/functions/<nom>/index.ts`. Elle répond sur `/functions/v1/<nom>`.
Par défaut, `FUNCTIONS_VERIFY_JWT=false` : passez-la à `true` ou vérifiez l'utilisateur dans le code.
