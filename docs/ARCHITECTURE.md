# Architecture

## Ce que le backend est — et n'est pas

Nyanim **ne stocke ni ne diffuse aucune vidéo**. L'octet vidéo transite en
pair-à-pair entre clients. Le serveur est un service de métadonnées léger :
il distribue des liens magnet, authentifie, et surtout **synchronise l'état
utilisateur entre appareils**.

C'est ce choix qui permet de tenir des milliers d'utilisateurs sur une infra
modeste : le coût par utilisateur est celui de quelques kilo-octets de JSON,
pas de plusieurs mégabits de vidéo.

---

## Vue d'ensemble

```
   iOS · Android · macOS · Windows  (Flutter, offline-first)
                    │
        ┌───────────┼───────────┐
        │           │           │
     REST      WebSocket    P2P (hors serveur)
        │           │           │
        ▼           ▼           ▼
   ┌──────────────────────┐  ┌────────────┐
   │      API FastAPI     │  │  Pairs BT  │
   │  gunicorn + uvicorn  │  └────────────┘
   └──────┬────────┬──────┘
          │        │
     PgBouncer   Redis ─── Pub/Sub, cache, files, rate-limit
          │        │
      Postgres  ┌──┴──────────────┐
                │ worker-arq      │  scraping Nyaa / TMDB / AniList
                │ worker-procras. │  tâches liées à une transaction
                └─────────────────┘
```

---

## Les deux problèmes difficiles

### 1. Réconcilier trois appareils

Pause à 12 min 34 s sur iPhone hors-ligne, reprise sur macOS vingt minutes
plus tard. C'est une réplication multi-maîtres.

**Last-Write-Wins arbitré par Postgres**, dans un seul
`INSERT … ON CONFLICT DO UPDATE`. Pas de lecture préalable, donc pas de
fenêtre de *lost update*.

Trois sémantiques de fusion, pas une :

| Nature | Règle | Pourquoi |
|---|---|---|
| État | LWW pur | la valeur la plus récente fait foi |
| Compteur | `GREATEST` | un total ne s'écrase pas, sinon on perd des heures visionnées |
| Achèvement | collant (`OR`) | un épisode terminé l'est partout |

Détail complet : [`../contracts/sync-protocol.md`](../contracts/sync-protocol.md).

### 2. Regrouper les releases

75 fichiers publiés → 35 épisodes → 32 fiches. Garanti par trois contraintes
d'unicité en base, pas par du code applicatif.

Détail complet : [`INGESTION.md`](INGESTION.md).

---

## Décisions structurantes

| Décision | Raison |
|---|---|
| **PgBouncer en mode transaction** | 10 000 connexions clientes pour 25 connexions serveur. Voir [`SCALING.md`](SCALING.md). |
| **JWT RS256** (et non HS256) | avec un secret partagé, tout service capable de vérifier peut aussi forger. |
| **Refresh rotatif + détection de rejeu** | un jeton volé devient inexploitable dès sa première réutilisation. |
| **`revision` comme curseur de delta** | un horodatage ferait manquer les écritures hors-ligne datées dans le passé. |
| **arq + Procrastinate** | arq pour l'idempotent (Redis suffit), Procrastinate pour ce qui doit vivre et mourir avec une transaction Postgres. |
| **WebSocket sans garantie** | le temps réel accélère ; c'est le delta-pull qui assure la cohérence. |
| **Règles de parsing en base** | ajouter un releaser ne doit pas demander un déploiement. |

---

## Organisation du code

```
server/anima/
├── core/           config, sécurité, horloge, journalisation, métriques
├── db/             base déclarative, sessions (compatibles PgBouncer)
├── models/         SQLAlchemy 2.0
├── schemas/        Pydantic v2 (contrat d'API)
├── services/       logique métier
├── ingestion/      parsing → rapprochement → pipeline
├── integrations/   clients HTTP (Nyaa, AniList, TMDB) + garde-fous SSRF
├── api/v1/         routes
└── workers/        arq, Procrastinate
```

Règle de dépendance, à sens unique :

```
api → services → repositories/models → db
        ↓
   ingestion / integrations
```

Une route ne contient jamais de logique métier ; un service ne connaît jamais
FastAPI. C'est ce qui rend le moteur de synchronisation testable sans serveur
HTTP — les tests unitaires l'exercent directement.

---

## Sécurité

- **Argon2id** pour les mots de passe, avec remontée transparente du coût.
- **RS256 avec `kid`** : rotation de clés sans déconnecter le parc ; clés
  publiques exposées en JWKS.
- **Détection de rejeu de refresh** : révocation de toute la lignée d'un
  appareil.
- **Garde-fous SSRF** sur les flux ajoutés par les utilisateurs : allowlist de
  domaines, vérification des IP après résolution DNS, pas de redirection,
  timeouts stricts.
- **Limitation de débit** en fenêtre glissante Lua, par IP *et* par compte —
  la seconde protège du bourrage d'identifiants distribué.
- **Erreurs RFC 7807** uniformes.

---

## Observabilité

Métriques applicatives (`/metrics`) plus trois exportateurs : Postgres, Redis,
PgBouncer. Le tableau de bord Grafana est provisionné.

La métrique à regarder en premier :
`pgbouncer_pools_client_waiting_connections`. Elle doit rester à zéro ; toute
valeur non nulle signifie que des utilisateurs attendent déjà.
