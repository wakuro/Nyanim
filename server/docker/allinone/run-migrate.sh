#!/usr/bin/env bash
# En direct sur Postgres, jamais via PgBouncer (DDL + advisory locks).
set -euo pipefail

/app/docker/allinone/wait-for.sh 127.0.0.1 5432 60

cd /app
alembic upgrade head
# Le dépôt n'applique jamais le schéma procrastinate (ni migration ni
# entrypoint) : sans lui le worker crashloop sur
# "function procrastinate_prune_stalled_workers_v1(double precision) does not exist".
# Idempotent : on n'applique que s'il manque, sinon les redémarrages sur une
# DB existante échoueraient ("type procrastinate_job_status already exists").
if ! PGPASSWORD="${POSTGRES_PASSWORD}" psql -h 127.0.0.1 -U "${POSTGRES_USER}" \
    -d "${POSTGRES_DB}" -tAc "SELECT to_regclass('public.procrastinate_jobs')" \
    | grep -q procrastinate_jobs; then
  python -m procrastinate --app anima.workers.procrastinate_app.app schema --apply
fi
touch "${ANIMA_MIGRATED_FLAG}"
echo "[migrate] migrations appliquées"
