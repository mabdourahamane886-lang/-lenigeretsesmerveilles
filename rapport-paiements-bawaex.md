# Rapport : paiements BawaEX (badges partenaires et Histoire Premium)

Date : 21 décembre 2026. Aucun paiement réel n'a été lancé. Rien n'a été fusionné ni déployé sans validation.

## 1. Constat de départ

| Élément | État constaté |
| --- | --- |
| Passerelle BawaEX (`lib/marketplace/bawaex-gateway.mjs`) | Contrôles déjà en place : montant, référence, mode live ou test, lien à usage unique, reçu unique, propriétaire de la commande. |
| **Cloudflare (production)** | **Bloquant.** `fetch(…, { redirect: 'error' })` lève une exception dans workerd. Tous les appels BawaEX finissaient en `BAWAEX_REDIRECT`, et les e-mails Resend en `network`. Reproduit avec `wrangler dev`. Corrigé par la PR 116. |
| Neon (`muddy-base-27967743`) | Offres de badge à 2 000, 5 000 et 10 000 FCFA (1 mois). Boosts à 500, 2 000 et 5 000 FCFA. Pass Histoire à 1 000 FCFA (30 jours) et 5 000 FCFA (1 an). Fonctions de réservation, confirmation, attribution, expiration et contrôles automatiques présentes. Index uniques sur le reçu (`payment_id`, `receipt`) et sur le lien. |
| Cloudflare `wrangler.jsonc` | `NIGER_MARKET_BAWAEX_BADGES_LIVE=1` et `NIGER_HISTOIRE_PREMIUM_LIVE=1`. Les secrets `BAWAEX_API_*`, `NIGER_MARKET_BAWAEX_LIVE` et `NEON_DATABASE_URL` sont des secrets du tableau de bord, illisibles d'ici. La page `/histoire/premium` affiche bien les formules en production, donc Neon et les clés live sont présents. |
| Vercel | Accès MCP refusé (403) et quota de déploiements gratuit atteint. Réglages non vérifiables d'ici. |
| Supabase | Le projet de production (`okdohokhlkxrmxpevees`) n'est pas accessible par le connecteur. Les deux projets visibles (« cyclamen-basket », « aquamarine-dog ») sont **en pause (INACTIVE)**. |
| Parcours badge | Deux clics (espace, puis formule), numéro du partenaire non prérempli. |
| Parcours Histoire | Le récit renvoyait à la page des formules, sans retour au récit après paiement. |
| Double débit | Un paiement par le lien **et** un paiement par le formulaire sur la même commande n'étaient pas détectés : le lien suffisait à confirmer. |

## 2. Changements (PR 116, puis PR 117)

**Cloudflare (PR 116)**
- `redirect: 'manual'` partout. Toute réponse 3xx de BawaEX lève `BAWAEX_REDIRECT` : une redirection n'est jamais suivie.

**Badge partenaire**
- Les boutons s'appellent « Acheter le badge ». Le bouton d'une formule réserve la commande au prix lu côté serveur et ouvre directement la page de paiement.
- Le nom de l'entreprise et le numéro de la fiche (`niger_partner_contacts`) sont **préremplis côté serveur**, et seulement si la personne connectée est encore membre actif de l'entreprise approuvée (`lib/marketplace/badge-buyer.ts`). Le numéro reste modifiable.
- Après confirmation officielle, les règles actuelles s'appliquent sans changement :
  - envoi de la carte d'identité, recto et verso ;
  - contrôles automatiques ;
  - attribution automatique 24 h après le paiement si tous les critères sont remplis, sinon décision de l'équipe ;
  - badge valable 1 mois, ajouté à la suite d'un badge encore actif ;
  - retrait à l'expiration (`niger_partner_badges_expire`), recopie dans Supabase et affichage de la date de fin.

**Histoire Premium**
- Sur un récit verrouillé, un clic sur « Débloquer · 1 000 FCFA pour 30 jours » réserve le pass et ouvre directement le paiement. Le lien « Voir toutes les formules » reste disponible.
- Le récit d'origine (`?histoire=slug`, contrôlé dans le catalogue et transmis dans le `return_url` BawaEX) permet, après confirmation, d'afficher « Lire « … » ».
- Les droits sont attachés au compte (`actor`) dans Neon : ils sont conservés après déconnexion et reconnexion.
- Le premier chapitre gratuit, les dossiers gratuits et les Boosts ne changent pas.

**Le client confirme lui-même le débit**
- Le clic n'envoie aucune demande de paiement. Le client choisit son moyen (MyNita, AmanaTa, Mobile Money ou carte), puis valide la demande sur son téléphone ou sur la page de la carte.

**Contrôles serveur auprès de BawaEX**
- Montant égal au prix de la commande, devise `XOF`, référence de la commande ou de la tentative, mode live, identifiant de reçu valide, statut `succeeded`, commande appartenant au compte connecté.
- **Nouveau** : un reçu par le lien **et** un reçu par le formulaire sur la même commande déclenchent un contrôle manuel, sans activation automatique.
- Le blocage du double débit était déjà en place : une demande en attente n'en crée pas une deuxième, même avec un autre moyen de paiement.

## 3. Tests

**Unitaires et simulés (`pnpm test`) : 104 réussis, 0 échec**
- `tests/bawaex-simulation.test.mjs` : faux BawaEX à état, sans réseau. Il couvre :
  - le retour vers le récit ;
  - un récit invalide refusé ;
  - le paiement confirmé avec le bon reçu ;
  - aucune deuxième demande quand une demande est en attente ;
  - le double reçu lien + formulaire envoyé en contrôle manuel ;
  - les montants, devises et modes test non conformes envoyés en contrôle manuel ;
  - un montant qui ne peut pas venir du navigateur.
- `tests/workers-fetch-options.test.mjs` : interdit `redirect: 'error'` dans le code serveur.
- `tests/marketplace-bawaex-gateway.test.mjs` : une redirection 302 est refusée.

**Base de données** : sur une branche Neon temporaire `test-bawaex-simulation`, sans toucher la production.
- Badge : 14 scénarios sur 14 réussis :
  - prix lu côté serveur ;
  - pas de commande en double ;
  - un non-membre est refusé ;
  - confirmation refusée si le montant, le propriétaire ou le lien est faux ;
  - rejeu idempotent ;
  - deuxième reçu refusé ;
  - badge attribué pour environ 1 mois, sans prolongation en double ;
  - expiration retirée ;
  - reçu réutilisé refusé.
- Histoire : 12 scénarios sur 12 réussis :
  - prix lu côté serveur ;
  - même commande au deuxième clic ;
  - offre inconnue refusée ;
  - confirmation refusée pour un autre compte ou un mauvais montant ;
  - rejeu idempotent ;
  - deuxième reçu refusé ;
  - accès de 30 jours conservé par compte ;
  - reçu réutilisé refusé ;
  - pass annuel ajouté à la suite du pass en cours.

**Build et vérifications** : `tsc` sans erreur, `eslint` sans erreur (avertissements déjà présents), `next build` réussi.

## 4. Points à valider avant mise en service

1. Fusionner la **PR 116**, puis la **PR 117**. Le build Cloudflare se fait au moment de la fusion.
2. Faire un **petit paiement réel** de 2 000 FCFA (badge) et de 1 000 FCFA (pass), par une personne de l'équipe, puis vérifier le reçu dans le journal BawaEX du bénéficiaire.
3. Côté Vercel, vérifier les mêmes variables : `BAWAEX_API_KEY`, `BAWAEX_API_SECRET`, `NIGER_MARKET_BAWAEX_LIVE`, `NIGER_MARKET_BAWAEX_BADGES_LIVE`, `NIGER_HISTOIRE_PREMIUM_LIVE` et `NEON_DATABASE_URL`.
4. **Choix à confirmer** : Histoire Premium fonctionne par **pass** (tous les récits pendant 30 jours ou 1 an), pas par achat à l'unité. Le clic depuis un récit propose le pass de 30 jours. Un achat par récit demanderait une nouvelle table.
5. L'expiration des badges est appliquée lors des visites des pages de badge, au plus toutes les 10 minutes. L'affichage public tient déjà compte de la date de fin. Une tâche planifiée Cloudflare peut être ajoutée si besoin.
6. La branche Neon temporaire `test-bawaex-simulation` est à supprimer après validation.
