"""Fixtures partagées.

Les tests unitaires ne touchent ni Postgres ni Redis : ils portent sur la
logique d'arbitrage, l'analyse des titres et la cryptographie, qui sont
précisément les parties où une régression serait la plus coûteuse et la plus
silencieuse.
"""

from __future__ import annotations

import os
import uuid
from pathlib import Path

import pytest

os.environ.setdefault("DATABASE_URL", "postgresql+asyncpg://anima:anima@localhost:6432/anima_test")
os.environ.setdefault(
    "DATABASE_DIRECT_URL", "postgresql+asyncpg://anima:anima@localhost:5432/anima_test"
)
os.environ.setdefault("REDIS_URL", "redis://localhost:6379/15")

FIXTURES = Path(__file__).parent / "fixtures"


@pytest.fixture(scope="session")
def nyaa_listing_html() -> str:
    """Une page de listing Nyaa réelle, figée.

    Le RSS et le listing ne portent pas la même information : le listing sait
    paginer, le RSS non. Figer les deux permet de vérifier que les deux
    chemins produisent des ``FeedItem`` identiques.
    """
    return (FIXTURES / "nyaa_user_page.html").read_text(encoding="utf-8")


@pytest.fixture(scope="session")
def nyaa_feed_xml() -> str:
    """Le flux Tsundere-Raws réel, figé.

    Figer un échantillon réel plutôt que d'inventer des titres garantit que
    les tests couvrent les cas tordus qui existent vraiment — numérotation
    absolue, films millésimés, mentions techniques glissées parmi les
    synonymes — plutôt que ceux qu'on aurait imaginés.
    """
    return (FIXTURES / "nyaa_tsundere.xml").read_text(encoding="utf-8")


@pytest.fixture(scope="session")
def rsa_keys(tmp_path_factory: pytest.TempPathFactory) -> tuple[bytes, bytes]:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    # 2048 bits en test : une clé de 4096 coûte plusieurs secondes à générer,
    # pour une couverture strictement identique.
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    private_pem = key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    public_pem = key.public_key().public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    )
    _ = tmp_path_factory
    return private_pem, public_pem


@pytest.fixture
def settings():  # type: ignore[no-untyped-def]
    from anima.core.config import Settings

    return Settings(
        database_url=os.environ["DATABASE_URL"],  # type: ignore[arg-type]
        database_direct_url=os.environ["DATABASE_DIRECT_URL"],  # type: ignore[arg-type]
        redis_url=os.environ["REDIS_URL"],  # type: ignore[arg-type]
    )


@pytest.fixture
def token_service(settings, rsa_keys):  # type: ignore[no-untyped-def]
    from anima.core.security import KeyRing, TokenService

    private_pem, _ = rsa_keys
    keyring = KeyRing(private_key_pem=private_pem, active_kid=settings.jwt_key_id)
    return TokenService(settings, keyring)


@pytest.fixture
def user_id() -> uuid.UUID:
    return uuid.uuid4()


@pytest.fixture
def device_id() -> uuid.UUID:
    return uuid.uuid4()


@pytest.fixture
def preferences():  # type: ignore[no-untyped-def]
    """Préférences par défaut : 1080p VOSTFR, comme après un onboarding passé."""
    from anima.models.user import UserPreferences

    return UserPreferences(
        preferred_langs=["vostfr", "vf"],
        preferred_resolutions=["1080p", "720p"],
        preferred_codecs=["h264", "h265", "av1"],
        max_file_size_mb=None,
        min_seeders=5,
        data_saver=False,
        prefer_multi_audio=True,
        onboarding_completed=True,
    )
