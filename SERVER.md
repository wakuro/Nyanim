# Héberger le serveur Nyanim

Ce guide concerne la synchronisation entre appareils et l’hébergement d’une API personnelle.
Pour utiliser [Nyanim](README.md) en invité sur Mac, il suffit d’installer l’application.
Toutes les commandes ci-dessous se lancent depuis la racine du dépôt.

```
Nyanim-public/
├── contracts/   ← frontière serveur ⟷ application (OpenAPI + protocole)
├── docs/        ← architecture, montée en charge, ingestion, guide admin
├── server/      ← FastAPI · PostgreSQL · Redis · PgBouncer · arq
└── app/         ← clients Flutter (macOS, Windows, iOS, Android)
```

---

## Développement local

Prérequis : Python 3.11 ou plus récent, `uv`, OpenSSL et Docker Compose.

```bash
cp .env.example .env
make install && make keys
make up && make migrate && make dev
```

L'API écoute sur `http://localhost:8000`, la documentation interactive sur
`/docs`. Cette voie est pour développer sur le code — pour l'installation
réelle sur ton NAS, va directement à la section suivante.

Lance `make lint` et `make test-unit` pour les vérifications serveur sans
base de données. Pour toute la suite, configure `TEST_DATABASE_URL` et
`TEST_REDIS_URL` vers des bases réservées aux tests : les fixtures effacent
leur contenu. Avec la pile de développement ci-dessus :

```bash
docker compose -f server/docker-compose.dev.yml exec postgres createdb -U anima anima_test
TEST_DATABASE_URL=postgresql+asyncpg://anima:anima@localhost:5432/anima_test \
TEST_REDIS_URL=redis://localhost:6379/15 make test
```

Pour le client, voir la [mise en route Flutter](app/README.md#mise-en-route).

---

## Installer sur ton NAS

Huit services (API, base, cache, deux workers, supervision) démarrés par une
seule commande. Le HTTPS est géré par **Nginx Proxy Manager**, comme le reste
de tes services déjà en place — Nyanim ne réintroduit pas son propre reverse
proxy.

### 0. Prérequis

- Docker + le plugin Compose (`docker compose version` doit répondre).
- Nginx Proxy Manager déjà installé et son couple de ports 80/443 déjà
  redirigé depuis ta box.
- Un nom de domaine qui pointe vers ton NAS. Avec DuckDNS (gratuit) : crée un
  sous-domaine sur [duckdns.org](https://www.duckdns.org) (par exemple
  `<ton-sous-domaine>.duckdns.org`) et configure sa mise à jour automatique —
  beaucoup de NAS savent parler DuckDNS nativement (Synology : *Panneau de
  configuration → Accès externe → DDNS*), sinon un conteneur suffit :
  ```bash
  docker run -d --name duckdns --restart unless-stopped \
    -e SUBDOMAINS="$DUCKDNS_SUBDOMAIN" -e TOKEN="$DUCKDNS_TOKEN" \
    linuxserver/duckdns
  ```

### 1. Cloner le dépôt

Copie l’URL HTTPS du dépôt dans le menu **Code**.

```bash
git clone <url-du-depot> Nyanim-public
cd Nyanim-public
```

### 2. Configurer

```bash
cp .env.example .env
```

Édite `.env` — au minimum `POSTGRES_PASSWORD` : un mot de passe fort et
unique, jamais la valeur d'exemple.

Deux variables commandent la lecture vidéo :

| Variable | Rôle |
| --- | --- |
| `STREAMER_SECRET` | Signe les URL de lecture. **Obligatoire** : sans elle, la passerelle relaierait n'importe quel torrent pour qui devine un `info_hash`. `openssl rand -hex 32` fait l'affaire. |
| `STREAMER_PUBLIC_URL` | L'adresse par laquelle le **lecteur** joint la passerelle, ex. `https://stream.mondomaine.tld`. C'est le client qui télécharge la vidéo, pas l'API : l'adresse interne du réseau Docker ne lui est pas joignable. |

`STREAMER_PUBLIC_URL` suppose une entrée dédiée dans Nginx Proxy Manager,
pointant vers le port `8002` du conteneur `streamer`. Comme pour l'API, seuls
80/443 doivent être redirigés depuis la box.

> Pourquoi une passerelle plutôt qu'un moteur torrent dans l'application :
> mpv, qui fait la lecture, ne sait pas résoudre un lien `magnet:`. Le NAS
> rejoint l'essaim et sert le fichier en HTTP. Aucun transcodage — mpv lit
> nativement le MKV, le H.264 et le HEVC ; convertir brûlerait le processeur
> pour rien.

### 3. Générer les clés JWT

```bash
make keys
```

Écrit `server/secrets/jwt_private.pem` et `jwt_public.pem` — jamais
versionnés (`.gitignore` les exclut), à sauvegarder ailleurs : les perdre
déconnecte tous les appareils déjà authentifiés.

### 4. Démarrer

```bash
make deploy
```

Construit les images puis lance la pile. Ordre automatique, sans étape
manuelle : `postgres` → `migrate` (applique le schéma, puis s'arrête) →
`api` + les deux workers. Le conteneur `api` publie le port `8000` sur le
NAS — c'est ce port que NPM va relayer, à l'étape suivante.

### 5. Brancher Nginx Proxy Manager

Dans NPM, *Proxy Hosts → Add Proxy Host* :

| Champ | Valeur |
|---|---|
| Domain Names | ton domaine (ex. `api.example.org`) |
| Scheme | `http` |
| Forward Hostname / IP | l'IP du NAS sur le réseau local |
| Forward Port | `8000` |
| **Websockets Support** | **activé** — indispensable, `/ws/sync` en dépend |

Onglet *SSL* : demande un nouveau certificat Let's Encrypt, active *Force
SSL*. NPM renouvellera seul.

> Si NPM tourne lui-même en conteneur Docker sur ce NAS, une variante plus
> isolée est possible : attacher le conteneur `api` au réseau Docker de NPM
> et utiliser `api` comme *Forward Hostname* au lieu de l'IP du NAS — le
> trafic ne sort alors jamais du réseau Docker interne. Optionnel, l'IP du
> NAS fonctionne tout aussi bien.

### 6. Devenir administrateur

Crée un compte normalement depuis l'application, puis promeus-le en une
commande :

```bash
make promote-admin email=toi@exemple.com
```

Le panel d'administration (gestion des flux, voir
[`docs/ADMIN_GUIDE.md`](docs/ADMIN_GUIDE.md)) devient accessible avec ce
compte.

---

## Mettre à jour

```bash
make update
```

Une seule commande : récupère le code, reconstruit les images, redémarre.
**Les migrations s'appliquent toutes seules** — `migrate` fait partie du
démarrage normal de la pile, `api` et les workers attendent qu'il ait fini
avant de repartir. Aucune étape à retenir, aucun risque d'oublier une
migration après un `git pull`.

---

## Comment les applications se connectent

L’archive publique utilise le profil invité par défaut. Au premier lancement
ou depuis le profil, choisis la création de compte ou la connexion et saisis
l’origine HTTPS du serveur, par exemple `https://api.example.org`, sans chemin.
L’adresse est mémorisée sur l’appareil et modifiable depuis le formulaire.
Tu peux aussi fixer le serveur à la compilation avec
`--dart-define=API_BASE_URL=https://api.example.org`.
Le [protocole de synchronisation](contracts/sync-protocol.md) permet de retrouver
le suivi et les plugins sur les appareils connectés au même compte.

À l’inscription, une case permet de reprendre la langue et les coups de cœur
du profil invité. Elle est cochée à la suite du premier démarrage et décochée
si tu changes de serveur ou crées un compte plus tard. Le serveur conserve
trois à cinq identifiants d’œuvres dans `initial_likes`. Sur un nouvel appareil,
Nyanim les récupère via `/api/onboarding/status`. Si une ancienne version du
serveur refuse ce champ, seule la langue lui est envoyée au second essai et
tes goûts restent sur l’appareil. Un profil déjà configuré conserve ses choix
locaux. L’import de la bibliothèque invitée reste une action distincte.
Les API personnelles de lecture se configurent dans l’application.

Le test `tests/integration/test_portable_endpoint.py::test_new_account_resumes_on_another_device`
exerce l’inscription, les préférences, la reprise à 12 min 34 s et les plugins
sur deux sessions HTTP avec PostgreSQL et Redis. Il vérifie aussi l’isolation
des comptes, la déconnexion d’un appareil, une reconnexion dans la même
seconde et la déconnexion globale. Le canal temps réel contrôle la révocation
à l’ouverture, avant chaque notification et lors du renouvellement du bail.
Le test utilise des clients simulés, sans hébergement public.

---

## Fonctionnement du serveur et de son catalogue facultatif

**Synchronisation multi-appareils.** Pause à 12 min 34 s sur iPhone dans le
métro, reprise sur macOS : rien n'est perdu, même si deux appareils ont écrit
en parallèle hors-ligne. Arbitrage Last-Write-Wins dans Postgres, poussé par
WebSocket, rattrapable par delta-pull.

**Regroupement du catalogue.** Le flux de référence publie 75 fichiers pour
35 épisodes et 32 œuvres — un même épisode existe en 1080p/720p, VOSTFR/MULTi,
x264/H.265/AV1. L'utilisateur voit **une fiche par anime**, avec une source
choisie pour lui ; les autres versions n'apparaissent qu'au sélecteur du
lecteur.

**Sélection de source adaptée au P2P.** Le défaut n'est pas la meilleure
qualité mais le meilleur compromis qualité × santé du swarm : une release AV1
à 26 pairs se lit moins bien qu'une x264 à 82.

**Enrichissement TMDB intégral (FR natif, HD, logos, notes).** Chaque anime
est hydraté via `api.themoviedb.org/3` avec `language=fr-FR` — pas de
traduction automatique : `overview` FR natif, repli `translations[en]` uniquement
« sauf si vraiment y'a pas de FR ». Images en `original` (cover `w342`→`original`,
banner `w780`→`original`, profils `w185`→`original`), logos via
`append_to_response=images` + `include_image_language=en,ja` tri `vote_average`
→ `logo_image_url`. Toute métadonnée utile est stockée même si pas encore
affichée : `tagline`, `homepage`, `vote_count`, `popularity`,
`origin_country`, `languages`, `episode_run_time`, `number_of_episodes/seasons`,
`in_production`, `networks`, `created_by`, `type`, `last_air_date`,
`origin/created_by` + `synopsis_fr/synopsis_en` (API renvoie `synopsis_fr or synopsis_en`).
Le Top 10 « en ce moment » reste **AniList `trending` (`POPULARITY_DESC`)** en
filet quand le catalogue est vide — TMDB fait le catalogue, AniList le palmarès.

**Épisodes TMDB et mise à jour à la demande.** Au-delà des releases Nyaa
(`NyaaScrapeClient` + RSS, backfill 5 pages/query + nightly 02h00 40 pages,
idempotent `info_hash`), chaque saison TMDB est fetchée (`/tv/{id}/season/{n}`
`language=fr-FR`) et chaque épisode upserté **même sans torrent** :
`still_path` HD (`original`), `vote_average/vote_count`, `overview`/`overview_fr`,
`air_date`, `runtime`. La fiche `GET /api/anime/{id}` inclut déjà ces épisodes ;
si l'anime arrive avec 0 épisode et un `tmdb_id`, le `CatalogService`
déclenche un `_hydrate_missing_episodes` best-effort (TMDB → DB → re-lecture) puis
une recherche sur deux pages Nyaa si nécessaire. Le [client Flutter](app/README.md)
gère son propre catalogue local et ses correspondances entre œuvres.

---

## Documentation

| Document | Pour qui |
|---|---|
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | vue d'ensemble et décisions |
| [`docs/SCALING.md`](docs/SCALING.md) | PgBouncer, budget de connexions, quoi surveiller |
| [`docs/INGESTION.md`](docs/INGESTION.md) | parsing, rapprochement, dédoublonnage |
| [`docs/ADMIN_GUIDE.md`](docs/ADMIN_GUIDE.md) | **gérer les flux sans rien connaître aux bases de données** |
| [`contracts/sync-protocol.md`](contracts/sync-protocol.md) | intégrer un client |
| [`app/README.md`](app/README.md) | architecture du client Flutter |
| [`app/DESIGN.md`](app/DESIGN.md) | **système de design** : palette, claymorphisme, profondeur |

---

## Commandes

```bash
make help
```

| | |
|---|---|
| `make test` | toute la suite |
| `make test-unit` | unitaires seuls (aucune base requise) |
| `make lint` | ruff + mypy strict |
| `make openapi` | régénère `contracts/openapi.json` |
| `make prod-config` | valide `docker-compose.prod.yml` |
| `make deploy` | premier déploiement sur le NAS |
| `make update` | met à jour une installation existante |
| `make prod-logs` | suit les journaux de la pile en production |
| `make promote-admin email=…` | donne le rôle admin à un compte |

---

## Supervision

Grafana et Prometheus ne sont **jamais exposés publiquement** — ils ne sont
pas branchés dans NPM, c'est délibéré : ce sont des tableaux de bord
d'exploitation, pas une fonctionnalité pour les utilisateurs. Depuis le NAS
lui-même, ou via un tunnel SSH :

```bash
ssh -L 3001:localhost:3001 -L 9090:localhost:9090 toi@ton-nas
```

Grafana sur `http://localhost:3001` (identifiant `admin`, mot de passe
`GRAFANA_PASSWORD`), Prometheus sur `http://localhost:9090`. Le tableau de
bord provisionné suit notamment `pgbouncer_pools_client_waiting_connections`
— tant qu'elle reste à zéro, le pool de connexions n'est pas le facteur
limitant (voir [`docs/SCALING.md`](docs/SCALING.md)).

---

## Sauvegarde

Toute la donnée qui compte tient dans un seul volume Docker :

```bash
docker run --rm -v anima_postgres_data:/data -v "$PWD":/backup alpine \
  tar czf /backup/anima-backup-$(date +%Y%m%d).tar.gz -C /data .
```
