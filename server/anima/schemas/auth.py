"""Schémas d'authentification."""

from __future__ import annotations

import uuid
from typing import Annotated

from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator

#: 12 caractères minimum, sans exigence de composition. La longueur protège
#: bien mieux qu'une règle « une majuscule et un chiffre », qui pousse surtout
#: les utilisateurs vers « Password1! ».
PasswordStr = Annotated[str, Field(min_length=12, max_length=256)]


class RegisterRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: EmailStr
    password: PasswordStr
    display_name: Annotated[str | None, Field(max_length=64)] = None

    @field_validator("password")
    @classmethod
    def _reject_trivial(cls, value: str) -> str:
        lowered = value.lower()
        if lowered in {"motdepasse123", "password1234", "azertyuiop12"}:
            raise ValueError("Ce mot de passe est trop courant.")
        return value


class LoginRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: EmailStr
    password: Annotated[str, Field(min_length=1, max_length=256)]


class RefreshRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    refresh_token: Annotated[str, Field(min_length=16, max_length=4096)]


class TokenResponse(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "Bearer"  # noqa: S105 - schéma d'authentification, pas un secret
    expires_in: int
    device_id: uuid.UUID


class UserPublic(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    email: EmailStr
    display_name: str | None
    avatar_url: str | None
    role: str
    is_email_verified: bool


class AuthResponse(BaseModel):
    user: UserPublic
    tokens: TokenResponse
    #: Vrai tant que l'utilisateur n'a pas choisi ses préférences de lecture.
    #: Le client s'en sert pour déclencher l'onboarding.
    needs_onboarding: bool = False
