"""Routes d'authentification."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, Request, Response, status

from anima.api.deps import (
    CurrentUser,
    DeviceDep,
    RateLimitDep,
    SettingsDep,
    client_ip,
    get_auth_service,
)
from anima.core.security import TokenService
from anima.schemas.auth import (
    AuthResponse,
    LoginRequest,
    RefreshRequest,
    RegisterRequest,
    TokenResponse,
    UserPublic,
)
from anima.services.auth_service import AuthService

router = APIRouter(tags=["auth"])

AuthDep = Annotated[AuthService, Depends(get_auth_service)]


def _tokens_response(tokens: object) -> TokenResponse:
    return TokenResponse(
        access_token=tokens.access_token,  # type: ignore[attr-defined]
        refresh_token=tokens.refresh_token,  # type: ignore[attr-defined]
        expires_in=tokens.expires_in,  # type: ignore[attr-defined]
        device_id=tokens.device_id,  # type: ignore[attr-defined]
    )


@router.post("/register", response_model=AuthResponse, status_code=status.HTTP_201_CREATED)
async def register(
    payload: RegisterRequest,
    service: AuthDep,
    device: DeviceDep,
    limiter: RateLimitDep,
    request: Request,
) -> AuthResponse:
    # Limite sur l'IP : la création de comptes en masse est le premier usage
    # abusif d'une API publique.
    await limiter.enforce(f"register:{client_ip(request)}", limit=5, window_seconds=3600)
    user, tokens = await service.register(
        email=payload.email,
        password=payload.password,
        display_name=payload.display_name,
        device=device,
    )
    return AuthResponse(
        user=UserPublic.model_validate(user),
        tokens=_tokens_response(tokens),
        needs_onboarding=True,
    )


@router.post("/login", response_model=AuthResponse)
async def login(
    payload: LoginRequest,
    service: AuthDep,
    device: DeviceDep,
    limiter: RateLimitDep,
    request: Request,
) -> AuthResponse:
    # Double compartiment : par IP contre le balayage massif, par compte
    # contre le bourrage d'identifiants ciblé depuis un réseau distribué.
    await limiter.enforce(f"login:ip:{client_ip(request)}", limit=20, window_seconds=300)
    await limiter.enforce(f"login:acct:{payload.email.lower()}", limit=10, window_seconds=300)

    user, tokens = await service.login(
        email=payload.email, password=payload.password, device=device
    )
    return AuthResponse(
        user=UserPublic.model_validate(user),
        tokens=_tokens_response(tokens),
        needs_onboarding=not (user.preferences and user.preferences.onboarding_completed),
    )


@router.post("/refresh", response_model=TokenResponse)
async def refresh(payload: RefreshRequest, service: AuthDep, device: DeviceDep) -> TokenResponse:
    tokens = await service.refresh(refresh_token=payload.refresh_token, device=device)
    return _tokens_response(tokens)


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT)
async def logout(payload: RefreshRequest, service: AuthDep) -> Response:
    await service.logout(refresh_token=payload.refresh_token)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/logout-all", status_code=status.HTTP_204_NO_CONTENT)
async def logout_all(user: CurrentUser, service: AuthDep) -> Response:
    """Déconnecte tous les appareils — utile en cas d'appareil perdu."""
    await service.logout_all_devices(user.id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/me", response_model=UserPublic)
async def me(user: CurrentUser) -> UserPublic:
    return UserPublic.model_validate(user)


@router.get("/.well-known/jwks.json", include_in_schema=False)
async def jwks(request: Request, settings: SettingsDep) -> dict[str, object]:
    """Clés publiques de vérification des jetons.

    Publier le JWKS permet à une passerelle ou à un futur service de vérifier
    un jeton sans jamais détenir la clé privée — c'est tout l'intérêt de
    RS256 face à un secret partagé.
    """
    service: TokenService = request.app.state.token_service
    _ = settings
    return dict(service.keyring.jwks())
