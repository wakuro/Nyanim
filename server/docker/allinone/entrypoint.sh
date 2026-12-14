#!/usr/bin/env bash
# Point d'entrée du conteneur tout-en-un.
#
# Root le temps de préparer les volumes et d'initialiser Postgres, puis
# abandon des privilèges avant tout ce qui touche à l'application ou aux
# données — rien ne tourne en root une fois supervisord lancé.
set -euo pipefail

: "${POSTGRES_USER:?POSTGRES_USER manquant}"
: "${POSTGRES_PASSWORD:?POSTGRES_PASSWORD manquant}"
: "${POSTGRES_DB:?POSTGRES_DB manquant}"

# Les volumes montés par Docker appartiennent à root au premier montage.
chown -R anima:anima /var/lib/anima /var/log/anima /run/pgbouncer /var/run/postgresql

run_as_anima() { gosu anima "$@"; }

# ── Premier démarrage : initialiser le cluster Postgres ────────────────────
if [ ! -s "${PGDATA}/PG_VERSION" ]; then
  echo "[entrypoint] premier démarrage : initialisation de Postgres"
  pwfile="$(mktemp)"
  echo "${POSTGRES_PASSWORD}" > "${pwfile}"
  chown anima:anima "${pwfile}"

  run_as_anima initdb -D "${PGDATA}" -U "${POSTGRES_USER}" \
    --pwfile="${pwfile}" --auth=scram-sha-256 --auth-local=scram-sha-256
  rm -f "${pwfile}"

  run_as_anima pg_ctl -D "${PGDATA}" -w start \
    -o "-c config_file=/app/infra/postgres/postgresql.conf -c listen_addresses=127.0.0.1"

  export PGPASSWORD="${POSTGRES_PASSWORD}"
  run_as_anima createdb -h 127.0.0.1 -U "${POSTGRES_USER}" "${POSTGRES_DB}"
  run_as_anima psql -h 127.0.0.1 -U "${POSTGRES_USER}" \
    -d "${POSTGRES_DB}" -f /app/infra/postgres/init.sql
  unset PGPASSWORD

  run_as_anima pg_ctl -D "${PGDATA}" -w -m fast stop
  echo "[entrypoint] cluster initialisé"
fi

# ── PgBouncer : configuration rendue depuis l'environnement ────────────────
# `auth_type = plain` plutôt que scram : générer un vérificateur SCRAM à la
# main en shell serait fragile pour un gain nul ici — ce port n'est jamais
# exposé hors du conteneur (voir docker-compose.allinone.yml).
export PGB_DB_USER="${POSTGRES_USER}" PGB_DB_PASSWORD="${POSTGRES_PASSWORD}" PGB_DB_NAME="${POSTGRES_DB}"
run_as_anima envsubst < /app/docker/allinone/pgbouncer.ini.template > /run/pgbouncer/pgbouncer.ini
printf '"%s" "%s"\n' "${POSTGRES_USER}" "${POSTGRES_PASSWORD}" > /run/pgbouncer/userlist.txt
chown anima:anima /run/pgbouncer/pgbouncer.ini /run/pgbouncer/userlist.txt
chmod 600 /run/pgbouncer/userlist.txt

# ── URLs internes : toujours 127.0.0.1, plus de nom de service à résoudre ──
export DATABASE_URL="postgresql+asyncpg://${POSTGRES_USER}:${POSTGRES_PASSWORD}@127.0.0.1:6432/${POSTGRES_DB}"
export DATABASE_DIRECT_URL="postgresql+asyncpg://${POSTGRES_USER}:${POSTGRES_PASSWORD}@127.0.0.1:5432/${POSTGRES_DB}"
export REDIS_URL="redis://127.0.0.1:6379/0"

# Un redémarrage de conteneur doit rejouer `alembic upgrade head` (sans
# risque : c'est idempotent) avant d'ouvrir l'API — jamais servir avec un
# schéma en retard sous prétexte que la marque du run précédent traîne.
rm -f "${ANIMA_MIGRATED_FLAG}"

exec gosu anima /usr/bin/supervisord -n -c /app/docker/allinone/supervisord.conf
