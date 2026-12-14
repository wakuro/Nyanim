"""Assemblage des routeurs de l'API."""

from __future__ import annotations

from fastapi import APIRouter

from anima.api import portable_sync
from anima.api.v1 import auth, catalog, home, onboarding, settings, sync, taste, ws
from anima.api.v1.admin import feeds as admin_feeds
from anima.api.v1.admin import matches as admin_matches
from anima.api.v1.admin import stats as admin_stats

api_router = APIRouter()

api_router.include_router(auth.router, prefix="/auth")
api_router.include_router(sync.router)
api_router.include_router(portable_sync.router)
api_router.include_router(home.router)
api_router.include_router(catalog.router)
api_router.include_router(onboarding.router)
api_router.include_router(settings.router)
api_router.include_router(taste.router)

admin_router = APIRouter(prefix="/admin")
admin_router.include_router(admin_feeds.router)
admin_router.include_router(admin_matches.router)
admin_router.include_router(admin_stats.router)
api_router.include_router(admin_router)

# Le WebSocket est monté à la racine : son chemin (/ws/sync) n'appartient pas
# à l'espace de noms REST versionné.
ws_router = ws.router
