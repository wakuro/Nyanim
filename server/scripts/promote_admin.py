"""Donne le rôle administrateur à un compte existant.

Pourquoi un script plutôt qu'un endpoint
-----------------------------------------
Une route HTTP « devenir admin » serait une porte dérobée par construction :
n'importe qui pourrait l'appeler. Le premier administrateur ne peut être
désigné que par quelqu'un qui a déjà un accès direct au serveur — ici, celui
qui exploite le NAS. Une fois ce premier compte promu, la gestion des rôles
suivants se fait normalement depuis le panel d'administration.

Usage
-----
    uv run python scripts/promote_admin.py vous@exemple.com

Se connecte en direct à Postgres (``DATABASE_DIRECT_URL``), jamais via
PgBouncer : c'est une opération ponctuelle, pas un chemin chaud.
"""

from __future__ import annotations

import asyncio
import sys

from sqlalchemy import select

from anima.core.config import get_settings
from anima.db.session import build_direct_engine, build_session_factory
from anima.db.types import UserRole
from anima.models.user import User


async def main(email: str) -> int:
    settings = get_settings()
    engine = build_direct_engine(settings, application_name="anima-promote-admin")
    try:
        async with build_session_factory(engine)() as session:
            # `email_normalized` et non `email` : l'inscription conserve la
            # casse saisie dans `email` et ne replie que cette colonne-ci.
            # Comparer sur `email` faisait échouer la promotion de toute
            # adresse comportant une majuscule, avec le message trompeur
            # « aucun compte avec cette adresse » — alors que c'est la seule
            # voie documentée pour créer le premier administrateur.
            user = await session.scalar(
                select(User).where(User.email_normalized == email.strip().lower())
            )
            if user is None:
                print(f"Aucun compte avec l'adresse « {email} ».")
                print("Créez d'abord le compte depuis l'application, puis relancez ce script.")
                return 1

            if user.is_admin:
                print(f"« {email} » est déjà administrateur.")
                return 0

            user.role = UserRole.ADMIN
            await session.commit()
            print(f"« {email} » est maintenant administrateur.")
            return 0
    finally:
        await engine.dispose()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("Usage : uv run python scripts/promote_admin.py <email>")
        raise SystemExit(2)
    raise SystemExit(asyncio.run(main(sys.argv[1])))
