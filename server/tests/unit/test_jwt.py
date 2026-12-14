"""Jetons RS256 : émission, vérification, rotation de clés."""

from __future__ import annotations

import uuid
from datetime import timedelta
from typing import Any

import jwt
import pytest
from freezegun import freeze_time

from anima.core.exceptions import AuthenticationError
from anima.core.security import (
    KeyRing,
    TokenService,
    TokenType,
    hash_password,
    hash_refresh_token,
    password_needs_rehash,
    verify_password,
)


# ── Mots de passe ──────────────────────────────────────────────────────────
def test_hachage_et_verification() -> None:
    hashed = hash_password("un-mot-de-passe-assez-long")
    assert hashed != "un-mot-de-passe-assez-long"
    assert hashed.startswith("$argon2id$")
    assert verify_password("un-mot-de-passe-assez-long", hashed) is True
    assert verify_password("autre-chose", hashed) is False


def test_deux_hachages_du_meme_mot_de_passe_different() -> None:
    """Sel aléatoire : deux comptes au même mot de passe ne se voient pas."""
    assert hash_password("identique-partout") != hash_password("identique-partout")


def test_hachage_corrompu_ne_leve_pas() -> None:
    assert verify_password("x", "pas-un-hachage") is False
    assert password_needs_rehash("pas-un-hachage") is True


# ── Émission ───────────────────────────────────────────────────────────────
def test_jeton_d_acces_contient_les_revendications_attendues(
    token_service: TokenService, settings: Any
) -> None:
    subject, device = uuid.uuid4(), uuid.uuid4()
    issued = token_service.create_access_token(subject=subject, device_id=device, is_admin=True)
    payload = token_service.decode(issued.token, expected_type=TokenType.ACCESS)

    assert payload.subject == subject
    assert payload.device_id == device
    assert payload.is_admin is True
    assert payload.token_type is TokenType.ACCESS
    assert issued.expires_in == settings.access_token_ttl_seconds


def test_l_entete_porte_le_kid(token_service: TokenService, settings: Any) -> None:
    """Sans ``kid``, aucune rotation de clé n'est possible sans coupure."""
    issued = token_service.create_access_token(subject=uuid.uuid4())
    header = jwt.get_unverified_header(issued.token)
    assert header["kid"] == settings.jwt_key_id
    assert header["alg"] == "RS256"


def test_refresh_conserve_la_famille(token_service: TokenService) -> None:
    family = uuid.uuid4()
    issued = token_service.create_refresh_token(
        subject=uuid.uuid4(), device_id=uuid.uuid4(), family_id=family
    )
    assert token_service.decode(issued.token).family_id == family


# ── Vérification ───────────────────────────────────────────────────────────
def test_jeton_expire_est_refuse(token_service: TokenService, settings: Any) -> None:
    with freeze_time("2026-01-01 12:00:00"):
        issued = token_service.create_access_token(subject=uuid.uuid4())
    with freeze_time("2026-01-01 12:00:00") as frozen:
        frozen.tick(timedelta(seconds=settings.access_token_ttl_seconds + 10))
        with pytest.raises(AuthenticationError, match="expiré"):
            token_service.decode(issued.token)


def test_un_refresh_ne_passe_pas_pour_un_acces(token_service: TokenService) -> None:
    """Séparer les types empêche d'utiliser un jeton de 30 jours comme laissez-passer."""
    issued = token_service.create_refresh_token(
        subject=uuid.uuid4(), device_id=uuid.uuid4(), family_id=uuid.uuid4()
    )
    with pytest.raises(AuthenticationError, match="Type de jeton"):
        token_service.decode(issued.token, expected_type=TokenType.ACCESS)


def test_kid_inconnu_est_refuse(token_service: TokenService) -> None:
    issued = token_service.create_access_token(subject=uuid.uuid4())
    forged = jwt.encode(
        jwt.decode(issued.token, options={"verify_signature": False}),
        token_service.keyring.private_key,  # type: ignore[arg-type]
        algorithm="RS256",
        headers={"kid": "clé-inexistante"},
    )
    with pytest.raises(AuthenticationError, match="Clé de signature inconnue"):
        token_service.decode(forged)


def test_algorithme_none_est_refuse(token_service: TokenService, settings: Any) -> None:
    """L'attaque classique sur JWT : forcer ``alg: none``.

    Sans vérification explicite de l'en-tête, un jeton non signé — ou signé en
    HS256 avec la clé *publique* comme secret — serait accepté.
    """
    forged = jwt.encode(
        {
            "sub": str(uuid.uuid4()),
            "typ": "access",
            "jti": str(uuid.uuid4()),
            "exp": 9_999_999_999,
            "iat": 1,
            "iss": settings.jwt_issuer,
            "aud": settings.jwt_audience,
        },
        key="",
        algorithm="none",
        headers={"kid": settings.jwt_key_id},
    )
    with pytest.raises(AuthenticationError, match="Algorithme"):
        token_service.decode(forged)


def test_signature_falsifiee_est_refusee(token_service: TokenService) -> None:
    issued = token_service.create_access_token(subject=uuid.uuid4())
    head, body, _ = issued.token.split(".")
    with pytest.raises(AuthenticationError):
        token_service.decode(f"{head}.{body}.c2lnbmF0dXJlLWJpZG9u")


def test_mauvaise_audience_est_refusee(settings: Any, rsa_keys: Any) -> None:
    """Un jeton émis pour un autre service ne doit pas ouvrir cette API."""
    private_pem, _ = rsa_keys
    keyring = KeyRing(private_key_pem=private_pem, active_kid=settings.jwt_key_id)
    service = TokenService(settings, keyring)

    forged = jwt.encode(
        {
            "sub": str(uuid.uuid4()),
            "typ": "access",
            "jti": str(uuid.uuid4()),
            "exp": 9_999_999_999,
            "iat": 1,
            "iss": settings.jwt_issuer,
            "aud": "un.autre.service",
        },
        private_pem,
        algorithm="RS256",
        headers={"kid": settings.jwt_key_id},
    )
    with pytest.raises(AuthenticationError):
        service.decode(forged)


# ── Rotation de clés ───────────────────────────────────────────────────────
def test_une_ancienne_cle_publique_reste_acceptee(settings: Any, rsa_keys: Any) -> None:
    """Objectif de la rotation : ne déconnecter personne.

    Les jetons signés avec l'ancienne clé restent vérifiables jusqu'à leur
    expiration naturelle, pendant que les nouveaux utilisent déjà la nouvelle.
    """
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    ancienne_pem, _ = rsa_keys
    ancien = TokenService(settings, KeyRing(private_key_pem=ancienne_pem, active_kid="anima-k1"))
    jeton_ancien = ancien.create_access_token(subject=uuid.uuid4()).token

    nouvelle = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    nouvelle_pem = nouvelle.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    ancienne_pub = (
        serialization.load_pem_private_key(ancienne_pem, password=None)
        .public_key()
        .public_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PublicFormat.SubjectPublicKeyInfo,
        )
    )
    apres_rotation = TokenService(
        settings,
        KeyRing(
            private_key_pem=nouvelle_pem,
            active_kid="anima-k2",
            extra_public_keys={"anima-k1": ancienne_pub},
        ),
    )

    assert apres_rotation.decode(jeton_ancien).token_type is TokenType.ACCESS
    nouveau = apres_rotation.create_access_token(subject=uuid.uuid4()).token
    assert jwt.get_unverified_header(nouveau)["kid"] == "anima-k2"


def test_le_jwks_expose_toutes_les_cles_publiques(token_service: TokenService) -> None:
    jwks = token_service.keyring.jwks()
    assert len(jwks["keys"]) >= 1
    key = jwks["keys"][0]
    assert key["kty"] == "RSA"
    assert key["alg"] == "RS256"
    assert key["use"] == "sig"
    # Ni exposant privé, ni facteurs premiers : seule la partie publique sort.
    assert set(key) == {"kty", "use", "alg", "kid", "n", "e"}


def test_une_cle_trop_courte_est_refusee() -> None:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    # Clé volontairement faible : c'est précisément son rejet qu'on teste.
    faible = rsa.generate_private_key(public_exponent=65537, key_size=1024)  # noqa: S505
    pem = faible.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    with pytest.raises(ValueError, match="2048"):
        KeyRing(private_key_pem=pem, active_kid="faible")


# ── Stockage des refresh tokens ────────────────────────────────────────────
def test_l_empreinte_du_refresh_est_stable_et_irreversible() -> None:
    """Le jeton en clair n'est jamais stocké : une fuite de table ne rejoue rien."""
    empreinte = hash_refresh_token("jeton-secret")
    assert empreinte == hash_refresh_token("jeton-secret")
    assert empreinte != hash_refresh_token("jeton-secret-2")
    assert len(empreinte) == 64
    assert "jeton-secret" not in empreinte
