#!/usr/bin/env bash
# run-worker.sh arq|procrastinate
set -euo pipefail

kind="$1"

if [ "${kind}" = "arq" ]; then
  /app/docker/allinone/wait-for.sh 127.0.0.1 6432 60
else
  # Procrastinate utilise LISTEN/NOTIFY : connexion directe à Postgres,
  # jamais via PgBouncer en mode transaction (voir gunicorn/pgbouncer.ini).
  /app/docker/allinone/wait-for.sh 127.0.0.1 5432 60
fi

while [ ! -f "${ANIMA_MIGRATED_FLAG}" ]; do sleep 1; done

cd /app
if [ "${kind}" = "arq" ]; then
  exec arq anima.workers.arq_worker.WorkerSettings
elif [ "${kind}" = "procrastinate" ]; then
  exec procrastinate --app anima.workers.procrastinate_app.app worker --concurrency 4
else
  echo "[run-worker] type inconnu : ${kind}" >&2
  exit 1
fi
