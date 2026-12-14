.DEFAULT_GOAL := help
SERVER := server
UV := uv --directory $(SERVER)
# Charge le .env documenté à la racine, avec repli sur la config de server/.
PROD_ENV := $(wildcard .env)
PROD_COMPOSE = docker compose $(if $(PROD_ENV),--env-file ../$(PROD_ENV)) -f docker-compose.prod.yml

.PHONY: help
help: ## Affiche cette aide
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
	  | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

.PHONY: install
install: ## Installe les dépendances Python
	$(UV) sync --locked --all-groups

.PHONY: keys
keys: ## Génère la paire de clés RSA pour les JWT
	cd $(SERVER) && ./scripts/gen_jwt_keys.sh ./secrets

.PHONY: up
up: ## Démarre Postgres + Redis (développement)
	cd $(SERVER) && docker compose -f docker-compose.dev.yml up -d --wait

.PHONY: down
down: ## Arrête la pile de développement
	cd $(SERVER) && docker compose -f docker-compose.dev.yml down

.PHONY: migrate
migrate: ## Applique les migrations
	$(UV) run alembic upgrade head

.PHONY: migration
migration: ## Crée une migration (make migration m="message")
	$(UV) run alembic revision --autogenerate -m "$(m)"

.PHONY: dev
dev: ## Lance l'API en rechargement à chaud
	$(UV) run uvicorn anima.main:app --reload --port 8000

.PHONY: worker
worker: ## Lance le worker arq
	$(UV) run arq anima.workers.arq_worker.WorkerSettings

.PHONY: test
test: ## Lance toute la suite de tests
	$(UV) run pytest -v

.PHONY: test-unit
test-unit: ## Tests unitaires seuls (aucune base requise)
	$(UV) run pytest tests/unit -v

.PHONY: lint
lint: ## Ruff + mypy
	$(UV) run ruff check .
	$(UV) run mypy anima

.PHONY: fmt
fmt: ## Corrige et formate
	$(UV) run ruff check --fix .
	$(UV) run ruff format .

.PHONY: openapi
openapi: ## Régénère contracts/openapi.json
	$(UV) run python -c "import json,pathlib; from anima.main import create_app; \
	  pathlib.Path('../contracts/openapi.json').write_text(json.dumps(create_app().openapi(), indent=2, ensure_ascii=False))"
	@echo "✅ contracts/openapi.json à jour"

.PHONY: prod-config
prod-config: ## Valide docker-compose.prod.yml
	cd $(SERVER) && $(PROD_COMPOSE) config --quiet && echo "✅ compose valide"

# ── Production (NAS) ─────────────────────────────────────────────────────
# `migrate` fait déjà partie du démarrage normal de la pile (il bloque `api`
# et les workers via `condition: service_completed_successfully`) : ces deux
# cibles n'ont donc jamais besoin d'une étape de migration séparée.

.PHONY: deploy
deploy: ## Premier déploiement sur le NAS (construit les images, démarre tout)
	cd $(SERVER) && $(PROD_COMPOSE) up -d --build

.PHONY: update
update: ## Met à jour une installation existante (récupère le code, reconstruit, redémarre)
	git pull
	cd $(SERVER) && $(PROD_COMPOSE) up -d --build

.PHONY: prod-logs
prod-logs: ## Suit les journaux de la pile de production
	cd $(SERVER) && $(PROD_COMPOSE) logs -f

.PHONY: prod-down
prod-down: ## Arrête la pile de production (conserve les données)
	cd $(SERVER) && $(PROD_COMPOSE) down

.PHONY: promote-admin
promote-admin: ## Donne le rôle admin à un compte existant (make promote-admin email=vous@exemple.com)
	cd $(SERVER) && $(PROD_COMPOSE) exec api python scripts/promote_admin.py "$(email)"
