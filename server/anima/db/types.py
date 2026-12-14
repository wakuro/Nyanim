"""Types et énumérations partagés par les modèles."""

from __future__ import annotations

from enum import StrEnum


class WatchStatus(StrEnum):
    """État d'une œuvre dans la bibliothèque d'un utilisateur."""

    WATCHING = "watching"
    PLAN_TO_WATCH = "plan_to_watch"
    COMPLETED = "completed"
    DROPPED = "dropped"
    ON_HOLD = "on_hold"


class TasteSentiment(StrEnum):
    """Goût déclaré sur une œuvre de référence.

    Deux valeurs seulement, et pas de note sur dix : on demande des repères
    (« ça, j'adore »), pas une évaluation. Une échelle inviterait à noter
    finement, ce que personne ne fait de façon cohérente d'une œuvre à
    l'autre, et le profil en deviendrait plus bruyant que précis.
    """

    LOVED = "loved"
    DISLIKED = "disliked"


class AnimeKind(StrEnum):
    TV = "tv"
    MOVIE = "movie"
    OVA = "ova"
    ONA = "ona"
    SPECIAL = "special"


class AnimeStatus(StrEnum):
    RELEASING = "releasing"
    FINISHED = "finished"
    NOT_YET_RELEASED = "not_yet_released"
    CANCELLED = "cancelled"


class SeasonName(StrEnum):
    WINTER = "winter"
    SPRING = "spring"
    SUMMER = "summer"
    FALL = "fall"


class LanguageKind(StrEnum):
    """Nature linguistique d'une release, telle qu'annoncée par le releaser.

    ``MULTI`` est le cas subtil : ce n'est pas « une autre langue » mais un
    conteneur **multi-pistes**. Seules les langues explicitement annoncées
    sont retenues. Sur un MULTI confirmé, changer de langue est une bascule de piste
    audio locale et instantanée, alors que passer de SUBFRENCH à VF impose de
    changer de torrent. Les deux gestes ne doivent pas être confondus.
    """

    MULTI = "multi"
    SUBFRENCH = "subfrench"
    VOSTFR = "vostfr"
    VF = "vf"
    VOSTA = "vosta"
    RAW = "raw"
    UNKNOWN = "unknown"


class AudioLanguage(StrEnum):
    FR = "fr"
    JA = "ja"
    EN = "en"
    UNKNOWN = "unknown"


class SubtitleLanguage(StrEnum):
    FR = "fr"
    EN = "en"
    NONE = "none"


class Resolution(StrEnum):
    R_2160P = "2160p"
    R_1080P = "1080p"
    R_720P = "720p"
    R_480P = "480p"
    UNKNOWN = "unknown"

    @property
    def height(self) -> int:
        return {"2160p": 2160, "1080p": 1080, "720p": 720, "480p": 480}.get(self.value, 0)


class VideoCodec(StrEnum):
    """Codecs normalisés.

    Le flux écrit indifféremment ``x264`` et ``H.264`` pour la même chose (de
    même ``x265``/``H.265``/``HEVC``). Sans normalisation, la même release
    apparaîtrait comme deux variantes distinctes dans le sélecteur de source.
    """

    H264 = "h264"
    H265 = "h265"
    AV1 = "av1"
    VP9 = "vp9"
    UNKNOWN = "unknown"


class AudioCodec(StrEnum):
    AAC = "aac"
    EAC3 = "eac3"
    AC3 = "ac3"
    FLAC = "flac"
    OPUS = "opus"
    UNKNOWN = "unknown"


class SourcePlatform(StrEnum):
    CRUNCHYROLL = "crunchyroll"
    ADN = "adn"
    NETFLIX = "netflix"
    DISNEY_PLUS = "disney_plus"
    AMAZON = "amazon"
    HIDIVE = "hidive"
    BLURAY = "bluray"
    UNKNOWN = "unknown"


class ReleaseFlag(StrEnum):
    AUDIO_DESCRIPTION = "ad"
    REPACK = "repack"
    READNFO = "readnfo"
    UNCENSORED = "uncensored"
    BATCH = "batch"


class FeedKind(StrEnum):
    NYAA_RSS = "nyaa_rss"
    #: Lecture paginée des pages de listing. Seul mode capable de remonter
    #: au-delà des 75 dernières publications — voir
    #: :mod:`anima.integrations.nyaa_scrape`.
    NYAA_SCRAPE = "nyaa_scrape"
    GENERIC_RSS = "generic_rss"


class FeedScope(StrEnum):
    GLOBAL = "global"
    USER = "user"


class FeedStatus(StrEnum):
    NEVER_RUN = "never_run"
    OK = "ok"
    UNREACHABLE = "unreachable"
    PARSE_FAILED = "parse_failed"
    REJECTED = "rejected"


class MatchStatus(StrEnum):
    PENDING = "pending"
    RESOLVED = "resolved"
    IGNORED = "ignored"


class TakedownStatus(StrEnum):
    ACTIVE = "active"
    HIDDEN = "hidden"
    REMOVED = "removed"


class ReleaseVisibility(StrEnum):
    PUBLIC = "public"
    OWNER_ONLY = "owner_only"


class UserRole(StrEnum):
    USER = "user"
    MODERATOR = "moderator"
    ADMIN = "admin"


# ── Helper de mapping ──────────────────────────────────────────────────────
from enum import Enum as _Enum  # noqa: E402
from typing import TypeVar as _TypeVar  # noqa: E402

from sqlalchemy import Enum as SAEnum  # noqa: E402

_E = _TypeVar("_E", bound=_Enum)


def pg_enum(enum_cls: type[_E], name: str) -> SAEnum:
    """Type ENUM Postgres natif à partir d'une ``StrEnum`` Python.

    ``values_callable`` est indispensable : par défaut SQLAlchemy persiste le
    *nom* du membre (``R_1080P``) et non sa valeur (``1080p``), ce qui rend le
    contenu de la base illisible et les requêtes SQL manuelles piégeuses.
    """
    return SAEnum(
        enum_cls,
        name=name,
        native_enum=True,
        create_constraint=False,
        validate_strings=True,
        values_callable=lambda e: [m.value for m in e],
    )
