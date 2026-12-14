"""Erreurs applicatives, rendues en RFC 7807 (``application/problem+json``)."""

from __future__ import annotations

from typing import Any


class AppError(Exception):
    """Base de toutes les erreurs métier volontaires."""

    status_code: int = 400
    code: str = "app_error"
    title: str = "Erreur applicative"

    def __init__(self, detail: str | None = None, **extra: Any) -> None:
        self.detail = detail or self.title
        self.extra = extra
        super().__init__(self.detail)

    def to_problem(self, instance: str | None = None) -> dict[str, Any]:
        problem: dict[str, Any] = {
            "type": f"https://anima.app/errors/{self.code}",
            "title": self.title,
            "status": self.status_code,
            "detail": self.detail,
            "code": self.code,
        }
        if instance:
            problem["instance"] = instance
        problem.update(self.extra)
        return problem


class NotFoundError(AppError):
    status_code = 404
    code = "not_found"
    title = "Ressource introuvable"


class NoEpisodeSourcesError(NotFoundError):
    code = "no_episode_sources"
    title = "Aucune source disponible pour cet épisode."


class ConflictError(AppError):
    status_code = 409
    code = "conflict"
    title = "Conflit"


class ValidationError(AppError):
    status_code = 422
    code = "validation_error"
    title = "Données invalides"


class AuthenticationError(AppError):
    status_code = 401
    code = "unauthenticated"
    title = "Authentification requise"


class TokenReuseError(AuthenticationError):
    code = "refresh_token_reuse"
    title = "Jeton de rafraîchissement rejoué"


class PermissionDeniedError(AppError):
    status_code = 403
    code = "forbidden"
    title = "Accès refusé"


class RateLimitedError(AppError):
    status_code = 429
    code = "rate_limited"
    title = "Trop de requêtes"


class QuotaExceededError(AppError):
    status_code = 409
    code = "quota_exceeded"
    title = "Quota dépassé"


class UnsafeUrlError(ValidationError):
    code = "unsafe_url"
    title = "URL refusée"


class FeedFetchError(AppError):
    status_code = 502
    code = "feed_fetch_failed"
    title = "Flux inaccessible"


class ServiceUnavailableError(AppError):
    """Une dépendance de fond manque, mais le reste du service fonctionne.

    Distinct d'une erreur 500 : rien n'est cassé, l'opération demandée est
    seulement impossible pour l'instant et mérite d'être retentée.
    """

    status_code = 503
    code = "service_unavailable"
    title = "Service momentanément indisponible"


class StreamSourceUnavailableError(ServiceUnavailableError):
    code = "stream_source_unavailable"
    title = "Cette source ne permet pas de démarrer la lecture."


class EpisodeSourceSearchPendingError(ServiceUnavailableError):
    code = "episode_source_search_pending"
    title = "La recherche de sources est en cours pour cet épisode."


class EpisodeSourceSearchUnavailableError(ServiceUnavailableError):
    code = "episode_source_search_unavailable"
    title = "Le serveur n’a pas pu terminer la recherche de sources pour cet épisode."


class ParseError(AppError):
    status_code = 422
    code = "parse_failed"
    title = "Titre non reconnu"
