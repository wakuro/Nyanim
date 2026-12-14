# Protocole de synchronisation Nyanim

Contrat entre les clients Flutter et le backend. Le schéma des messages vit
dans [`openapi.json`](openapi.json) ; ce document décrit la **sémantique**,
qu'un schéma ne peut pas exprimer.

## V2 — synchronisation portable du compte

Les nouveaux clients utilisent `POST /api/sync/v2/state` et
`GET /api/sync/v2/delta?since=<next_sync_token>` avec le jeton Bearer du compte.
Le `device_id` du POST doit correspondre à celui du jeton. Garder un curseur et
une file par **compte et version**. Pour le premier appel, omettre `since` ou
envoyer `last_sync_token: null`. En cas de `has_more`, rappeler le GET avec le
jeton reçu jusqu'à épuisement. Les trois collections partagent la même page ;
une révision est toujours livrée en entier, y compris les suppressions.

La structure des lots et les règles de fusion V1 décrites ci-dessous restent
valables avec les différences suivantes :

- `anime_id` : `anilist:1`, `tmdb:tv:123`, `tmdb:movie:123`, `legacy:<uuid>`,
  UUID historique brut ou `api:<instance>:<uuid>`. `episode_id` : clé de
  l'œuvre suffixée par `:s1:e1` (saison 0 comprise), UUID brut ou
  `api:<instance>:<uuid>`. L'instance est un identifiant opaque de 32 chiffres
  hexadécimaux. Le compte ne consulte pas le catalogue.
- `episode_progress` exclut `preferred_release_id`, `preferred_audio_lang`
  et `preferred_sub_lang` ; `watch_sessions` exclut `release_id`. Un champ
  inconnu, même à `null`, invalide le lot entier (HTTP 422). Les sessions
  sont dédupliquées par compte et `client_session_id`, sans retour dans les deltas.
- `watched_seconds` est le **cumul joué** de la session, hors pauses et tampon.
  Une même session conserve son œuvre, son épisode et son identifiant lors d'un
  changement de version. Le serveur retient le maximum dans le lot et n'ajoute
  que la différence positive avec le maximum déjà enregistré. Les envois
  `11, 25, 25, 11` valent donc 25 secondes. Le total de l'œuvre est le maximum
  entre le cumul reçu dans l'état et l'ancien total augmenté des différences.
- Le nombre d'épisodes vus est initialisé à partir du suivi historique et des
  progressions reçues. Ensuite, seules les transitions effectives après fusion
  le modifient : un favori hors ligne ne peut pas écraser le compteur. Une
  première activité sans état crée un suivi `watching` daté de l'activité.
- « Non vu » envoie `is_deleted: true` sur la progression. Quand cette écriture
  gagne, elle efface `is_completed` et `completed_at`. Une reprise ultérieure
  peut être incomplète. Le serveur conserve la date de remise à zéro même si
  les deux gestes arrivent dans un seul lot : un ancien achèvement reçu en
  retard ne doit pas marquer la nouvelle lecture comme terminée.
- `plugins` est une liste dans le POST, dans `server_changes` (POST) et dans
  `changes` (GET). `applied.plugins` contient les identifiants acceptés.
  Exemple d'entrée complète, à laquelle le serveur ajoute seulement `revision` :

  ```json
  {"id":"nyaa","kind":"nyaa","enabled":true,"priority":0,"uploader":"Tsundere-Raws","is_deleted":false,"updated_at":"2026-01-01T10:00:00Z"}
  ```

  Pour `kind: "api"`, `id` est l'identifiant d'instance. `uploader` accepte
  0 à 64 caractères ASCII parmi lettres, chiffres, `_` et `-`. Ce champ reste
  présent pour la compatibilité V2 ; sa valeur reçue ne change pas la priorité
  intégrée de Nyaa.si. La préférence VOSTFR/VF est locale au profil. Trier les
  instances actives par `priority` croissante puis par `id`. La suppression
  est un état LWW à conserver : ne pas réinstaller les valeurs par défaut
  par-dessus `is_deleted: true`. Un conflit renvoie `entity: "plugin"`, `key`
  égal à l'identifiant, `reason` et le `server_value` complet avec `revision`.
- Rejouer le même lot avec son `client_request_id` ne crée aucune révision.
  Appliquer aussi les `conflicts` de raison `replayed` : la valeur canonique
  peut être antérieure au curseur du client.

La migration `0016_portable_sync` copie une fois les suivis, suppressions et
sessions V1, selon le type TMDB ou sous `legacy:<uuid>` sans correspondance.
Ensuite V1 et V2 évoluent séparément. Le WebSocket V1 ne transporte pas la V2 ;
utiliser le GET V2 pour le rattrapage. En cas de serveur ancien, conserver la
file et signaler la mise à jour requise, sans repli sur le POST V1.

---

## V1 — le problème

Un utilisateur met un épisode en pause à 12 min 34 s sur son iPhone dans le
métro, hors-ligne. Vingt minutes plus tard il ouvre macOS. Entre-temps, la
tablette du salon a peut-être écrit autre chose.

Trois appareils, trois copies divergentes, aucune autorité au moment de
l'écriture : c'est une **réplication multi-maîtres**. Il faut la réconcilier
sans jamais rien perdre.

---

## Vue d'ensemble

```
Appareil A                    Serveur                    Appareil B
    │                            │                            │
    ├── POST /api/sync/state ───►│                            │
    │   { device_id, last_sync_token, états modifiés }        │
    │                            │                            │
    │                       arbitrage LWW                     │
    │                       (dans Postgres)                   │
    │                            │                            │
    │◄── { applied, conflicts, ──┤                            │
    │      server_changes,       │── Redis Pub/Sub ──────────►│
    │      next_sync_token }     │   sync.delta (WebSocket)   │
```

Deux canaux, deux rôles :

| Canal | Rôle | Garantie |
|---|---|---|
| `POST /api/sync/state` | Écriture + réconciliation | **Fait foi** |
| `GET /api/sync/delta` | Rattrapage | **Fait foi** |
| `WS /ws/sync` | Accélération | *Aucune* |

Le WebSocket supprime l'attente entre deux cycles. Il ne remplace jamais le
pull : **à chaque reconnexion, le client doit appeler `/api/sync/delta`**.

---

## Trois règles de fusion, pas une

Traiter tout l'état en Last-Write-Wins uniforme serait une erreur de
conception.

### 1. État → LWW pur

`status`, `score`, `is_favorite`, `progress_seconds`, `preferred_release_id`…

La valeur dont l'`updated_at` client est le plus récent l'emporte. En cas
d'égalité stricte, **le serveur gagne** (comportement déterministe).

`progress_seconds` n'est délibérément **pas** monotone : rembobiner est un
geste légitime.

### 2. Compteur cumulé → `GREATEST`

`total_watch_time_seconds`.

Un total n'est pas un état : c'est une somme. En LWW pur, le dernier appareil
à écrire effacerait les heures visionnées sur l'autre, et la gamification
deviendrait fausse. Le serveur applique donc
`GREATEST(existant, reçu)` — une **borne inférieure sûre**.

La valeur exacte est reconstruite à partir des `watch_sessions` par une tâche
d'agrégation. Le client **ne doit jamais** recalculer ce total lui-même.

### 3. Drapeau d'achèvement → collant

`is_completed` ne redescend jamais à `false` par synchronisation. Un épisode
terminé sur un appareil l'est partout ; l'inverse produirait des
« déterminaisons » fantômes très visibles.

---

## Le curseur : `next_sync_token`

**Entier opaque**, à conserver **en base locale** (pas en mémoire) et à
renvoyer tel quel.

Ce n'est pas un horodatage, et c'est essentiel :

> Un appareil hors-ligne depuis deux heures pousse des états portant des
> horodatages **passés**. Si le delta filtrait sur `updated_at`, l'autre
> appareil — dont le curseur est plus récent — ne verrait jamais ces lignes :
> elles sont plus anciennes que son curseur, alors qu'elles viennent d'être
> écrites. Des données seraient perdues **en silence**.

Le curseur suit donc l'ordre d'**écriture** (une révision monotone par
utilisateur), jamais l'ordre des horloges.

`last_sync_token: null` demande un rattrapage complet.
Un curseur supérieur à la révision du compte déclenche aussi un rattrapage.
La taille de page cible s'applique aux deux types de lignes ensemble. Une
révision est toujours livrée intégralement, quitte à dépasser cette taille.
Quand `has_more` vaut `true`, le jeton désigne la dernière révision livrée.

---

## Requête

```jsonc
POST /api/sync/state
Authorization: Bearer <access_token>

{
  "device_id": "…",              // UUID de l'appareil (rendu à la connexion)
  "client_request_id": "…",      // idempotence — voir plus bas
  "last_sync_token": 1042,
  "client_time": "2026-08-30T14:03:11Z",

  "anime_states": [ {
    "anime_id": "…",
    "status": "watching",
    "total_watch_time_seconds": 5400,
    "episodes_watched": 9,
    "updated_at": "2026-08-30T14:02:58Z"   // horodatage CLIENT — l'arbitre
  } ],

  "episode_progress": [ {
    "episode_id": "…",
    "anime_id": "…",
    "progress_seconds": 754,
    "is_completed": false,
    "updated_at": "2026-08-30T14:02:58Z"
  } ],

  "watch_sessions": [ {
    "client_session_id": "iphone-8f3a91c0",  // clé d'idempotence, stable
    "anime_id": "…",
    "episode_id": "…",
    "started_at": "2026-08-30T13:50:00Z",
    "watched_seconds": 780
  } ]
}
```

Le `device_id` doit correspondre à celui du jeton d'accès. Lot borné à
**500 éléments** ; au-delà, découper (`422`).

---

## Réponse

```jsonc
{
  "server_time": "2026-08-30T14:03:12Z",
  "next_sync_token": 1043,

  "applied": {
    "anime_states": ["…"],
    "episode_progress": [],
    "watch_sessions_accepted": 1,
    "watch_sessions_duplicate": 0
  },

  "conflicts": [ {
    "entity": "episode_progress",
    "key": "…",
    "reason": "stale_write",
    "server_value": { "progress_seconds": 754, "…": "…" }
  } ],

  "server_changes": { "anime_states": [], "episode_progress": [ … ] },

  "has_more": false,
  "clock_skew_detected": false,
  "replayed": false
}
```

**`server_value` accompagne chaque conflit.** Le client l'applique tel quel :
la réconciliation tient en un seul aller-retour. Sans lui, chaque conflit
imposerait une requête supplémentaire — coûteux sur un réseau mobile
instable.

| `reason` | Signification |
|---|---|
| `stale_write` | Le serveur détenait plus récent ; l'écriture est ignorée. |
| `counter_merged` | La ligne a bougé (compteur fusionné, achèvement collant) mais les champs d'état viennent du serveur. |
| `replayed` | Le lot a déjà été traité. La réponse rend la valeur canonique actuelle de cette clé. |

`has_more: true` : d'autres révisions restent à récupérer. Continuer avec
`GET /api/sync/delta?since=<next_sync_token>` même si l'outbox est vide.
Les deltas HTTP incluent les valeurs canoniques des écritures de l'appareil
émetteur : une fusion ou un horodatage corrigé peut différer de l'état local.

---

## Idempotence

`client_request_id` rend un lot rejouable sans risque. Un client mobile qui
perd le réseau juste après l'envoi ne sait pas si le serveur a reçu ; il
rejoue. Le serveur reconnaît l'identifiant et répond `replayed: true` sans
rien réappliquer. Il renvoie le delta paginé et les valeurs serveur des clés
du lot, y compris si elles précèdent déjà le curseur du client. Si le premier
envoi a déclenché un rattrapage complet, le rejeu repart lui aussi de zéro.

Les `watch_sessions` ont leur propre clé, `client_session_id` : un rejeu ne
peut pas gonfler le temps de visionnage.

> Les deux mécanismes sont nécessaires. `client_request_id` protège le lot,
> `client_session_id` protège la donnée même si elle est renvoyée dans un
> autre lot.

---

## Horloges

Chaque `updated_at` client est **borné à `heure_serveur + 60 s`**. Au-delà, le
serveur retient sa propre heure et positionne `clock_skew_detected: true`.

Sans ce garde-fou, un appareil réglé en 2030 gagnerait tous les conflits —
et pas une fois : plus aucun autre appareil ne pourrait jamais mettre l'état à
jour.

Le client doit **avertir l'utilisateur**, jamais compenser en trichant sur les
horodatages.

---

## WebSocket

```
WS /ws/sync?token=<access_token>&since=<curseur>
```

```jsonc
// à l'ouverture — rattrapage immédiat
{ "type": "sync.ready", "revision": 1043, "changes": { … } }

// à chaque écriture d'un AUTRE appareil du compte
{ "type": "sync.delta", "origin_device_id": "…", "revision": 1044, "changes": { … } }

// battement, toutes les 30 s
{ "type": "ping", "at": "…" }
```

Le serveur ne renvoie **jamais** à un appareil l'écho de sa propre écriture
(`origin_device_id`) : il la réappliquerait, avec un risque de boucle.

Codes de fermeture : `4401` jeton invalide · `4429` trop de connexions
(8 maximum par compte).

---

## Boucle client recommandée

```
Démarrage
  ├─ lire drift → afficher (jamais d'attente réseau)
  ├─ ouvrir le WebSocket avec le curseur stocké
  └─ vider l'outbox → POST /api/sync/state

Mutation
  ├─ écrire drift + outbox (même transaction locale)
  └─ synchro différée (~2 s d'anti-rebond)

Notification WebSocket → planifier une synchronisation HTTP

Page HTTP → appliquer le delta et les conflits, acquitter le lot et écrire
            le curseur dans la même transaction → l'UI se rafraîchit

Reconnexion → TOUJOURS GET /api/sync/delta?since=<curseur>
```

---

## Erreurs

Format RFC 7807 (`application/problem+json`) :

```jsonc
{
  "type": "https://anima.app/errors/rate_limited",
  "title": "Trop de requêtes",
  "status": 429,
  "detail": "Trop de requêtes. Réessayez dans 12 seconde(s).",
  "code": "rate_limited"
}
```

| Code | Signification | Conduite du client |
|---|---|---|
| `401` `unauthenticated` | Jeton expiré | Rafraîchir, puis réessayer une fois |
| `401` `refresh_token_reuse` | Rejeu détecté | **Déconnexion complète**, reconnexion |
| `422` `validation_error` | Lot trop gros / champ invalide | Découper ; ne pas boucler |
| `429` `rate_limited` | Débit dépassé | Respecter `Retry-After` |

Limite de synchronisation : **60 lots par minute et par compte**.
