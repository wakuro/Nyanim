"""Authentification : hachage de mots de passe et JWT asymétriques RS256.

Pourquoi RS256 plutôt que HS256
-------------------------------
Avec un secret partagé (HS256), tout service capable de *vérifier* un jeton est
aussi capable d'en *forger*. En RS256, seule l'API détient la clé privée ; le
reste du monde (passerelle, futurs microservices, clients) vérifie avec la clé
publique exposée en JWKS. C'est la seule façon d'ouvrir la vérification sans
ouvrir l'émission.

Rotation de clés
----------------
Chaque jeton porte un ``kid`` dans son en-tête. Le trousseau accepte plusieurs
clés publiques simultanément : on peut donc introduire une nouvelle clé de
signature sans invalider les jetons déjà en circulation — sinon toute rotation
déconnecterait l'intégralité du parc d'un coup.
"""

from __future__ import annotations

import base64
import uuid
from dataclasses import dataclass
from datetime import timedelta
from enum import StrEnum
from pathlib import Path
from typing import Any, Final

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerifyMismatchError
from argon2.low_level import Type as Argon2Type
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.core.exceptions import AuthenticationError

# ── Mots de passe ──────────────────────────────────────────────────────────
# Argon2id : résistant GPU/ASIC, recommandé par l'OWASP. Paramètres calibrés
# pour ~50-100 ms sur un cœur serveur — assez lent pour décourager le
# cassage hors-ligne, assez rapide pour ne pas devenir un vecteur de déni de
# service sur la route de connexion.
_hasher: Final = PasswordHasher(
    time_cost=3,
    memory_cost=64 * 1024,
    parallelism=4,
    hash_len=32,
    salt_len=16,
    type=Argon2Type.ID,
)


def hash_password(plain: str) -> str:
    return _hasher.hash(plain)


def verify_password(plain: str, hashed: str) -> bool:
    try:
        _hasher.verify(hashed, plain)
    except (VerifyMismatchError, InvalidHashError, ValueError):
        return False
    return True


def password_needs_rehash(hashed: str) -> bool:
    """Vrai si le hachage utilise des paramètres obsolètes.

    Permet de remonter silencieusement le coût Argon2 à la connexion suivante,
    sans jamais demander à l'utilisateur de changer de mot de passe.
    """
    try:
        return _hasher.check_needs_rehash(hashed)
    except (InvalidHashError, ValueError):
        return True


# ── Jetons ─────────────────────────────────────────────────────────────────
class TokenType(StrEnum):
    ACCESS = "access"
    REFRESH = "refresh"


@dataclass(frozen=True, slots=True)
class TokenPayload:
    """Vue typée d'un jeton vérifié."""

    subject: uuid.UUID
    token_type: TokenType
    jti: uuid.UUID
    device_id: uuid.UUID | None
    is_admin: bool
    expires_at: int
    issued_at: float
    #: Identifiant de famille : partagé par toute la chaîne de rafraîchissement
    #: d'un même appareil. Sert à révoquer d'un coup une lignée compromise.
    family_id: uuid.UUID | None = None
    raw: dict[str, Any] | None = None


@dataclass(frozen=True, slots=True)
class IssuedToken:
    token: str
    jti: uuid.UUID
    expires_in: int


def _b64url_uint(value: int) -> str:
    raw = value.to_bytes((value.bit_length() + 7) // 8, "big")
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


class KeyRing:
    """Trousseau de clés RSA : une clé de signature, N clés de vérification."""

    def __init__(
        self,
        *,
        private_key_pem: bytes,
        active_kid: str,
        extra_public_keys: dict[str, bytes] | None = None,
    ) -> None:
        loaded = serialization.load_pem_private_key(private_key_pem, password=None)
        if not isinstance(loaded, rsa.RSAPrivateKey):
            raise ValueError("La clé privée JWT doit être une clé RSA.")
        if loaded.key_size < 2048:
            raise ValueError("La clé RSA doit faire au moins 2048 bits.")
        self._private_key: rsa.RSAPrivateKey = loaded

        self.active_kid = active_kid
        self._public_keys: dict[str, rsa.RSAPublicKey] = {
            active_kid: self._private_key.public_key()
        }
        for kid, pem in (extra_public_keys or {}).items():
            pub = serialization.load_pem_public_key(pem)
            if not isinstance(pub, rsa.RSAPublicKey):
                raise ValueError(f"La clé publique « {kid} » n'est pas RSA.")
            self._public_keys[kid] = pub

    @classmethod
    def from_settings(cls, settings: Settings) -> KeyRing:
        private_path = Path(settings.jwt_private_key_path)
        if not private_path.is_file():
            raise FileNotFoundError(
                f"Clé privée JWT introuvable : {private_path}. "
                "Générez-la avec `make keys` (scripts/gen_jwt_keys.sh)."
            )
        extra: dict[str, bytes] = {}
        # Convention de rotation : toute clé publique déposée à côté sous la
        # forme `jwt_public.<kid>.pem` reste acceptée en vérification.
        for pem_file in private_path.parent.glob("jwt_public.*.pem"):
            kid = pem_file.name.removeprefix("jwt_public.").removesuffix(".pem")
            if kid and kid != settings.jwt_key_id:
                extra[kid] = pem_file.read_bytes()
        return cls(
            private_key_pem=private_path.read_bytes(),
            active_kid=settings.jwt_key_id,
            extra_public_keys=extra,
        )

    @property
    def private_key(self) -> rsa.RSAPrivateKey:
        return self._private_key

    def public_key(self, kid: str) -> rsa.RSAPublicKey:
        try:
            return self._public_keys[kid]
        except KeyError as exc:
            raise AuthenticationError(f"Clé de signature inconnue : {kid}") from exc

    def jwks(self) -> dict[str, list[dict[str, str]]]:
        """Document JWKS public, servi sur /.well-known/jwks.json."""
        keys = []
        for kid, pub in self._public_keys.items():
            numbers = pub.public_numbers()
            keys.append(
                {
                    "kty": "RSA",
                    "use": "sig",
                    "alg": "RS256",
                    "kid": kid,
                    "n": _b64url_uint(numbers.n),
                    "e": _b64url_uint(numbers.e),
                }
            )
        return {"keys": keys}


class TokenService:
    """Émission et vérification des jetons."""

    def __init__(self, settings: Settings, keyring: KeyRing) -> None:
        self._settings = settings
        self._keyring = keyring

    @property
    def keyring(self) -> KeyRing:
        return self._keyring

    # ── Émission ───────────────────────────────────────────────────────────
    def _issue(
        self,
        *,
        subject: uuid.UUID,
        token_type: TokenType,
        ttl: timedelta,
        device_id: uuid.UUID | None,
        is_admin: bool,
        family_id: uuid.UUID | None,
        extra_claims: dict[str, Any] | None = None,
    ) -> IssuedToken:
        now = utcnow()
        expires = now + ttl
        jti = uuid.uuid4()
        claims: dict[str, Any] = {
            "sub": str(subject),
            "iss": self._settings.jwt_issuer,
            "aud": self._settings.jwt_audience,
            # Deux connexions séparées par une déconnexion peuvent partager
            # la même seconde. NumericDate autorise la partie fractionnaire.
            "iat": now.timestamp(),
            "nbf": int(now.timestamp()),
            "exp": int(expires.timestamp()),
            "jti": str(jti),
            "typ": token_type.value,
            "adm": is_admin,
        }
        if device_id is not None:
            claims["did"] = str(device_id)
        if family_id is not None:
            claims["fam"] = str(family_id)
        if extra_claims:
            claims.update(extra_claims)

        token = jwt.encode(
            claims,
            self._keyring.private_key,
            algorithm=self._settings.jwt_algorithm,
            headers={"kid": self._keyring.active_kid},
        )
        return IssuedToken(token=token, jti=jti, expires_in=int(ttl.total_seconds()))

    def create_access_token(
        self,
        *,
        subject: uuid.UUID,
        device_id: uuid.UUID | None = None,
        is_admin: bool = False,
    ) -> IssuedToken:
        return self._issue(
            subject=subject,
            token_type=TokenType.ACCESS,
            ttl=timedelta(seconds=self._settings.access_token_ttl_seconds),
            device_id=device_id,
            is_admin=is_admin,
            family_id=None,
        )

    def create_refresh_token(
        self,
        *,
        subject: uuid.UUID,
        device_id: uuid.UUID,
        family_id: uuid.UUID,
        is_admin: bool = False,
    ) -> IssuedToken:
        return self._issue(
            subject=subject,
            token_type=TokenType.REFRESH,
            ttl=timedelta(seconds=self._settings.refresh_token_ttl_seconds),
            device_id=device_id,
            is_admin=is_admin,
            family_id=family_id,
        )

    # ── Vérification ───────────────────────────────────────────────────────
    def decode(self, token: str, *, expected_type: TokenType | None = None) -> TokenPayload:
        try:
            header = jwt.get_unverified_header(token)
        except jwt.PyJWTError as exc:
            raise AuthenticationError("Jeton illisible.") from exc

        kid = header.get("kid")
        if not kid:
            raise AuthenticationError("Jeton sans identifiant de clé (kid).")
        if header.get("alg") != self._settings.jwt_algorithm:
            # Refus explicite : sans cette vérification, un jeton « alg: none »
            # ou signé en HS256 avec la clé publique comme secret passerait.
            raise AuthenticationError("Algorithme de signature non autorisé.")

        try:
            claims = jwt.decode(
                token,
                self._keyring.public_key(kid),
                algorithms=[self._settings.jwt_algorithm],
                issuer=self._settings.jwt_issuer,
                audience=self._settings.jwt_audience,
                options={"require": ["exp", "iat", "sub", "jti", "typ"]},
            )
        except jwt.ExpiredSignatureError as exc:
            raise AuthenticationError("Jeton expiré.") from exc
        except jwt.InvalidTokenError as exc:
            raise AuthenticationError("Jeton invalide.") from exc

        token_type = TokenType(claims["typ"])
        if expected_type is not None and token_type is not expected_type:
            raise AuthenticationError(
                f"Type de jeton inattendu : {token_type.value} (attendu : {expected_type.value})."
            )

        return TokenPayload(
            subject=uuid.UUID(claims["sub"]),
            token_type=token_type,
            jti=uuid.UUID(claims["jti"]),
            device_id=uuid.UUID(claims["did"]) if claims.get("did") else None,
            is_admin=bool(claims.get("adm", False)),
            expires_at=int(claims["exp"]),
            issued_at=float(claims["iat"]),
            family_id=uuid.UUID(claims["fam"]) if claims.get("fam") else None,
            raw=claims,
        )


def hash_refresh_token(token: str) -> str:
    """Empreinte d'un refresh token, pour stockage en base.

    On ne stocke jamais le jeton en clair : une fuite de la table permettrait
    de rejouer chaque session active. SHA-256 suffit ici (le jeton est déjà
    une valeur aléatoire de haute entropie, pas un mot de passe).
    """
    import hashlib

    return hashlib.sha256(token.encode("utf-8")).hexdigest()
