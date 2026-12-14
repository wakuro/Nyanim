# ── Étage de construction ──────────────────────────────────────────────────
FROM python:3.11-slim-bookworm AS builder

COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never

WORKDIR /app

# Les dépendances d'abord, le code ensuite : une modification du code
# n'invalide alors pas le cache d'installation, qui est de loin l'étape la
# plus lente.
COPY pyproject.toml uv.lock ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-install-project --no-dev

COPY anima ./anima
COPY migrations ./migrations
COPY scripts ./scripts
COPY alembic.ini gunicorn.conf.py ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-dev

# ── Étage d'exécution ──────────────────────────────────────────────────────
FROM python:3.11-slim-bookworm AS runtime

RUN apt-get update \
    && apt-get install -y --no-install-recommends libpq5 curl \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --system --gid 1001 anima \
    && useradd --system --uid 1001 --gid anima --create-home anima

WORKDIR /app
COPY --from=builder --chown=anima:anima /app /app

ENV PATH="/app/.venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

# Jamais en root : une exécution de code arbitraire dans le conteneur ne doit
# pas donner les pleins pouvoirs dessus.
USER anima

EXPOSE 8000
CMD ["gunicorn", "anima.main:app", "--config", "/app/gunicorn.conf.py"]
