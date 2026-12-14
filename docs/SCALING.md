# Tenir des milliers de connexions

Ce document explique **où passe la capacité** et quoi régler en premier.

---

## Le goulot d'étranglement réel : les connexions Postgres

Postgres alloue **un processus par connexion**, environ 10 Mo chacun. Un
serveur réglé à `max_connections = 100` ne tient donc pas mille clients
mobiles — et un client mobile ouvre, ferme et rouvre sa connexion au gré du
réseau.

C'est pour cela que **PgBouncer n'est pas optionnel** ici.

```
5 000 clients mobiles
        │
        ▼
   ┌─────────┐  max_client_conn = 10 000
   │PgBouncer│  ← accepte tout le monde, très peu de mémoire par client
   └────┬────┘  default_pool_size = 25
        │
        ▼        ← 25 connexions serveur seulement
   ┌─────────┐
   │Postgres │  max_connections = 100
   └─────────┘
```

Rapport **400:1**. Il tient parce que deux conditions sont réunies :

1. **Mode `transaction`** — la connexion serveur est rendue au pool à chaque
   `COMMIT`, pas à la fin de la session. Une connexion sert donc des dizaines
   de clients par seconde.
2. **API 100 % asynchrone** — un worker n'immobilise pas une connexion en
   attendant le réseau.

### Le piège à connaître

Le mode `transaction` **interdit les prepared statements**. asyncpg en crée
par défaut ; sous charge, on obtient :

```
asyncpg.exceptions.DuplicatePreparedStatementError:
prepared statement "__asyncpg_stmt_1__" already exists
```

D'où, dans `anima/db/session.py`, trois réglages non négociables :

```python
poolclass=NullPool,                    # PgBouncer EST le pool
connect_args={"statement_cache_size": 0,
              "prepared_statement_cache_size": 0}
```

`NullPool` est contre-intuitif mais correct : empiler un pool SQLAlchemy
par-dessus PgBouncer **multiplierait** les connexions au lieu de les
économiser.

### Deux DSN, et pourquoi

| Variable | Cible | Utilisée par |
|---|---|---|
| `DATABASE_URL` | PgBouncer `:6432` | l'API |
| `DATABASE_DIRECT_URL` | Postgres `:5432` | Alembic, Procrastinate |

Alembic a besoin d'une connexion stable (DDL, advisory locks) ; Procrastinate
utilise `LISTEN/NOTIFY`, que le mode transaction casse. Les faire passer par
PgBouncer produirait des pannes intermittentes très difficiles à diagnostiquer.

---

## Budget de connexions

```
Postgres max_connections           100
  − superuser_reserved               5
  − PgBouncer (default_pool_size)   25
  − worker-arq                       5
  − worker-procrastinate             5
  − exportateurs de métriques        3
  ─────────────────────────────────────
  marge disponible                  57
```

La marge sert aux migrations et aux interventions manuelles. Augmenter
`default_pool_size` sans augmenter `max_connections` mange cette marge : le
jour d'un incident, plus personne ne peut se connecter pour diagnostiquer.

**Règle de dimensionnement** : `default_pool_size ≈ 2 à 4 × cœurs Postgres`.
Au-delà, on n'ajoute pas de débit, on ajoute de la contention.

---

## Que surveiller, dans l'ordre

### 1. `pgbouncer_pools_client_waiting_connections`

**La métrique la plus importante de toute la pile.** Doit rester à zéro. Toute
valeur non nulle signifie que des utilisateurs attendent déjà, avant même que
Postgres ne montre le moindre signe de charge.

Alerte configurée : `> 5 pendant 2 minutes`.

Causes, par ordre de fréquence :
1. une requête lente monopolise des connexions serveur (`pg_stat_statements`) ;
2. `default_pool_size` trop petit pour le trafic ;
3. un worker qui tient une transaction ouverte trop longtemps.

### 2. `pg_stat_activity_count`

Si ce nombre dépasse largement `default_pool_size`, quelque chose **contourne
PgBouncer**. Vérifier les workers et les tâches de migration.

### 3. `anima_sync_conflict_resolution_seconds`

p95 au-delà d'une seconde : soit les lots sont trop gros, soit l'index
`(user_id, revision)` n'est plus utilisé. C'est l'index qui sert *tous* les
delta-pull.

### 4. `anima_cache_operations_total`

Le taux de succès sur `/api/home` doit dépasser 95 %. En dessous, le TTL est
trop court ou l'invalidation trop agressive.

---

## Chemins de mise à l'échelle, dans l'ordre

**1. Répliquer `api`.** Sans état (JWT asymétrique, Redis partagé) : il suffit
d'ajouter des conteneurs derrière un répartiteur. C'est le levier le moins
cher.

**2. Augmenter le cache.** `/api/home` est identique pour tous les visiteurs
anonymes. Un CDN devant cette route absorbe l'essentiel du trafic de
démarrage.

**3. Réplicas de lecture.** Le catalogue est en lecture écrasante ; la
synchronisation est en écriture. Router les lectures vers un réplica soulage
le primaire. À faire **après** les deux premiers points.

**4. Partitionner.** `watch_sessions` grossit sans limite. Un partitionnement
mensuel par `started_at` garde les index utiles. À envisager au-delà d'une
dizaine de millions de lignes.

---

## Ce qui ne mettra pas à l'échelle

- **Le WebSocket** — chaque connexion coûte de la mémoire dans un worker. Le
  plafond de 8 par compte protège ; au-delà de quelques dizaines de milliers
  de connexions simultanées, il faudra une passerelle dédiée.
- **`worker-arq` en exemplaire unique.** C'est voulu : dupliquer les tâches
  cron les ferait s'exécuter deux fois. Monter en charge se fait par
  `max_jobs`, pas par réplication.
- **Le rapprochement AniList.** Limité à ~90 requêtes/minute par AniList. Le
  système ne l'appelle que sur échec du cache d'alias — après quelques jours,
  la quasi-totalité des titres se résout sans réseau.
