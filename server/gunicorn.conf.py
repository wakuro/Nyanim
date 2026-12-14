"""Configuration Gunicorn pour l'API.

Gunicorn gère les processus (redémarrage, arrêt progressif), Uvicorn gère
l'ASGI dans chacun. Uvicorn seul ne sait pas superviser plusieurs workers de
façon robuste ; Gunicorn seul ne parle pas ASGI. D'où la combinaison.
"""

from __future__ import annotations

import multiprocessing
import os

bind = os.getenv("GUNICORN_BIND", "0.0.0.0:8000")

# L'application est asynchrone et essentiellement en attente d'entrées-sorties
# (Postgres, Redis, HTTP). La règle « 2 × cœurs + 1 » vient du monde
# synchrone ; ici chaque worker gère déjà des milliers de connexions
# concurrentes, donc on reste proche du nombre de cœurs. Trop de workers
# multiplierait surtout les connexions ouvertes vers PgBouncer.
workers = int(os.getenv("GUNICORN_WORKERS", str(multiprocessing.cpu_count())))
worker_class = "uvicorn.workers.UvicornWorker"

# 0 = pas de limite. Une limite arbitraire couperait les WebSockets de
# synchronisation, qui sont volontairement des connexions longues.
worker_connections = 2000
timeout = 60
graceful_timeout = 30
# Doit rester supérieur au keep-alive du reverse proxy, sinon celui-ci
# réutilise une connexion que Gunicorn vient de fermer → 502 sporadiques.
keepalive = 65

max_requests = 10_000
max_requests_jitter = 1_000  # évite que tous les workers se recyclent ensemble

accesslog = "-"
errorlog = "-"
loglevel = os.getenv("LOG_LEVEL", "info").lower()
access_log_format = (
    '{"remote":"%(h)s","method":"%(m)s","path":"%(U)s",'
    '"status":"%(s)s","duration_ms":"%(M)s","request_id":"%({x-request-id}o)s"}'
)

preload_app = False  # sinon les pools créés au lifespan seraient partagés par fork
forwarded_allow_ips = "*"
proxy_protocol = False
