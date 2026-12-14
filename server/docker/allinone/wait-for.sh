#!/usr/bin/env bash
# wait-for.sh host port [timeout_seconds]
#
# Sondage TCP minimal — pas de netcat dans l'image, `/dev/tcp` de bash
# suffit et évite un paquet de plus.
set -euo pipefail

host="$1"
port="$2"
timeout="${3:-60}"
elapsed=0

until (exec 3<>"/dev/tcp/${host}/${port}") 2>/dev/null; do
  exec 3<&- 2>/dev/null || true
  exec 3>&- 2>/dev/null || true
  elapsed=$((elapsed + 1))
  if [ "${elapsed}" -ge "${timeout}" ]; then
    echo "[wait-for] délai dépassé en attendant ${host}:${port}" >&2
    exit 1
  fi
  sleep 1
done
exec 3<&- 2>/dev/null || true
exec 3>&- 2>/dev/null || true
