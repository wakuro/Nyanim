#!/usr/bin/env bash
set -euo pipefail

/app/docker/allinone/wait-for.sh 127.0.0.1 6432 60

# Attend la fin des migrations plutôt qu'un délai fixe : sur un premier
# démarrage avec beaucoup à migrer, un timeout arbitraire ferait échouer le
# conteneur pour la mauvaise raison. supervisord relance ce programme s'il
# sort en erreur ; ici il ne sort jamais tant que le fichier n'existe pas.
while [ ! -f "${ANIMA_MIGRATED_FLAG}" ]; do sleep 1; done

cd /app
exec gunicorn anima.main:app --config /app/gunicorn.conf.py
