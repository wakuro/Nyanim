"""Onboarding : les préférences de lecture, à la première connexion."""

from __future__ import annotations

from fastapi import APIRouter

from anima.api.deps import PreferencesDep, SessionDep
from anima.core.clock import utcnow
from anima.schemas.ingestion import OnboardingRequest, OnboardingStatus, PreferencesOut

router = APIRouter(prefix="/onboarding", tags=["onboarding"])


@router.get("/status", response_model=OnboardingStatus)
async def onboarding_status(prefs: PreferencesDep) -> OnboardingStatus:
    return OnboardingStatus.model_validate(
        {
            **PreferencesOut.model_validate(prefs).model_dump(),
            "initial_likes": prefs.ui.get("initial_likes", []),
        }
    )


@router.post("/preferences", response_model=PreferencesOut)
async def complete_onboarding(
    payload: OnboardingRequest, prefs: PreferencesDep, session: SessionDep
) -> PreferencesOut:
    """Enregistre les choix initiaux — langue, qualité, économie de données.

    Trois questions, pas une de plus : chaque écran supplémentaire fait
    abandonner des utilisateurs, et tout reste modifiable ensuite dans les
    paramètres. Si l'utilisateur passe l'étape sans répondre, les valeurs par
    défaut du modèle s'appliquent : **1080p VOSTFR**.
    """
    prefs.preferred_langs = list(payload.preferred_langs)
    prefs.preferred_resolutions = list(payload.preferred_resolutions)
    prefs.data_saver = payload.data_saver
    if payload.initial_likes is not None:
        # Identifiants portables, sans création d'épisodes ou de suivi fictif.
        prefs.ui = {**prefs.ui, "initial_likes": payload.initial_likes}

    if payload.data_saver:
        # Cohérence : le mode économie privilégie les codecs modernes, dont
        # les fichiers sont deux à quatre fois plus légers à qualité perçue
        # comparable.
        prefs.preferred_codecs = ["h265", "av1", "h264"]

    prefs.onboarding_completed = True
    prefs.onboarding_completed_at = utcnow()
    await session.commit()
    return PreferencesOut.model_validate(prefs)
