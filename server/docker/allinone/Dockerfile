# Image « tout-en-un » : Postgres, Redis, PgBouncer, l'API et les deux
# workers dans le même conteneur, supervisés par supervisord.
#
# Ce n'est PAS la topologie recommandée (voir ../../Dockerfile et
# docker-compose.prod.yml pour la version à un processus par conteneur,
# qui met à jour chaque brique indépendamment et isole les pannes). Celle-ci
# existe pour une seule raison : n'afficher qu'une seule entrée dans un
# gestionnaire comme Portainer, au prix de perdre ces garanties.
#
# ── Étage de construction (application Python) ─────────────────────────────
FROM python:3.11-slim-bookworm AS builder

COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never

WORKDIR /app

COPY pyproject.toml uv.lock ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-install-project --no-dev

COPY anima ./anima
COPY migrations ./migrations
COPY scripts ./scripts
COPY alembic.ini gunicorn.conf.py ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-dev

# ── Étage d'exécution ────────────────────────────────────────────────────
FROM python:3.11-slim-bookworm AS runtime

# PostgreSQL 16 par cohérence avec `postgres:16-alpine` (ce qu'utilise la
# topologie à plusieurs conteneurs) : Debian bookworm ne fournit que la 15
# dans ses dépôts par défaut, d'où l'ajout du dépôt PGDG.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        curl gnupg ca-certificates lsb-release \
    && install -d /usr/share/postgresql-common/pgdg \
    && curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc \
        -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc \
    && echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] http://apt.postgresql.org/pub/repos/apt $(lsb_release -cs)-pgdg main" \
        > /etc/apt/sources.list.d/pgdg.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        postgresql-16 \
        postgresql-contrib-16 \
        redis-server \
        pgbouncer \
        supervisor \
        gosu \
        gettext-base \
    && rm -rf /var/lib/apt/lists/* \
    # Les paquets Debian démarrent leurs propres services au boot et créent
    # déjà un utilisateur système `postgres` / `redis` : on les désactive,
    # supervisord est seul responsable du cycle de vie ici.
    && rm -f /etc/systemd/system/*.wants/postgresql.service \
             /etc/systemd/system/*.wants/redis-server.service \
    && groupadd --system --gid 1001 anima \
    && useradd --system --uid 1001 --gid anima --create-home anima \
    && mkdir -p /var/lib/anima/postgres /var/lib/anima/redis /var/lib/anima/media /var/log/anima /run/pgbouncer \
    # Le paquet postgresql crée /var/run/postgresql pour l'utilisateur Debian
    # `postgres` : Postgres tourne ici en `anima` et doit pouvoir y déposer son
    # socket + lock, sinon FATAL "could not create lock file".
    && install -d -o anima -g anima /var/run/postgresql \
    && chown -R anima:anima /var/lib/anima /var/log/anima /run/pgbouncer

WORKDIR /app
COPY --from=builder --chown=anima:anima /app /app

COPY --chown=anima:anima docker/allinone/supervisord.conf /app/docker/allinone/supervisord.conf
COPY --chown=anima:anima docker/allinone/pgbouncer.ini.template /app/docker/allinone/pgbouncer.ini.template
COPY --chown=anima:anima docker/allinone/entrypoint.sh /app/docker/allinone/entrypoint.sh
COPY --chown=anima:anima docker/allinone/wait-for.sh /app/docker/allinone/wait-for.sh
COPY --chown=anima:anima docker/allinone/run-migrate.sh /app/docker/allinone/run-migrate.sh
COPY --chown=anima:anima docker/allinone/run-api.sh /app/docker/allinone/run-api.sh
COPY --chown=anima:anima docker/allinone/run-worker.sh /app/docker/allinone/run-worker.sh
COPY --chown=anima:anima infra/postgres/postgresql.conf /app/infra/postgres/postgresql.conf
COPY --chown=anima:anima infra/postgres/init.sql /app/infra/postgres/init.sql
COPY --chown=anima:anima infra/redis/redis.conf /app/infra/redis/redis.conf
RUN chmod +x /app/docker/allinone/*.sh

ENV PATH="/app/.venv/bin:/usr/lib/postgresql/16/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PGDATA=/var/lib/anima/postgres \
    ANIMA_MIGRATED_FLAG=/tmp/.anima-migrated

# Le conteneur démarre root (l'entrypoint doit pouvoir corriger la
# propriété des volumes montés au premier lancement), puis abandonne les
# privilèges avec gosu avant d'exécuter quoi que ce soit d'applicatif —
# supervisord et tous ses programmes tournent en tant que `anima`.
USER root
ENTRYPOINT ["/app/docker/allinone/entrypoint.sh"]

EXPOSE 8000
