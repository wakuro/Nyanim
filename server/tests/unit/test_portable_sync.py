"""Frontière des données portables : aucun paramètre local sur le fil."""

import uuid

import pytest
from pydantic import ValidationError

from anima.main import create_app
from anima.schemas.portable_sync import PortableStateRequest

NOW = "2026-01-01T10:00:00Z"
INSTANCE = "abcd" * 8
UUID = str(uuid.uuid4())
PLUGIN = {
    "id": "nyaa",
    "kind": "nyaa",
    "enabled": True,
    "priority": 0,
    "uploader": "Tsundere-Raws",
    "is_deleted": False,
    "updated_at": NOW,
}
PROGRESS = {"anime_id": "anilist:1", "episode_id": "anilist:1:s0:e2", "updated_at": NOW}
WATCH = {
    "anime_id": "anilist:1",
    "started_at": NOW,
    "watched_seconds": 1,
    "client_session_id": "session-1",
}


def test_historical_counts_can_be_sent_back_when_editing_a_favorite() -> None:
    state = {
        "anime_id": "tmdb:tv:123",
        "status": "watching",
        "updated_at": NOW,
        "episodes_watched": 10_001,
        "total_watch_time_seconds": 32_000_000,
        "is_favorite": True,
    }
    request = PortableStateRequest.model_validate({"device_id": UUID, "anime_states": [state]})
    assert request.anime_states[0].episodes_watched == 10_001


def test_openapi_declares_both_authenticated_protocols() -> None:
    schema = create_app().openapi()
    paths = schema["paths"]
    for prefix in ("/api/sync", "/api/sync/v2"):
        assert paths[f"{prefix}/state"]["post"]["security"] == [{"HTTPBearer": []}]
        assert paths[f"{prefix}/delta"]["get"]["security"] == [{"HTTPBearer": []}]
    for model in ("PortableAnimeOut", "PortableProgressOut", "PortablePluginOut"):
        output = schema["components"]["schemas"][model]
        assert set(output["properties"]) == set(output["required"])


@pytest.mark.parametrize(
    "invalid",
    [
        {"url": "https://example.org"},
        {"plugins": [PLUGIN | {"url": "https://example.org"}]},
        {"plugins": [PLUGIN | {"token": None}]},
        {"plugins": [PLUGIN | {"revision": 1}]},
        {"plugins": [PLUGIN | {"kind": "api"}]},
        {"plugins": [PLUGIN | {"id": "https://example.org", "kind": "api"}]},
        {"plugins": [PLUGIN | {"uploader": "a@private"}]},
        {"plugins": [PLUGIN | {"enabled": 1}]},
        {"plugins": [PLUGIN | {"priority": "0"}]},
        {"plugins": [PLUGIN | {"updated_at": 10}]},
        {"episode_progress": [PROGRESS | {"preferred_release_id": None}]},
        {"episode_progress": [PROGRESS | {"preferred_audio_lang": "ja"}]},
        {"episode_progress": [PROGRESS | {"preferred_sub_lang": None}]},
        {"episode_progress": [PROGRESS | {"episode_id": "anilist:2:s0:e2"}]},
        {"episode_progress": [PROGRESS | {"episode_id": "magnet:?xt=abc"}]},
        {
            "episode_progress": [
                PROGRESS
                | {
                    "anime_id": f"api:{INSTANCE}:{UUID}",
                    "episode_id": f"api:{'0' * 32}:{UUID}",
                }
            ]
        },
        {"watch_sessions": [WATCH | {"release_id": None}]},
        {"watch_sessions": [WATCH | {"episode_id": "anilist:1"}]},
        {"anime_states": [{"anime_id": "tmdb:1", "status": "watching", "updated_at": NOW}]},
    ],
)
def test_rejects_non_portable_data(invalid: dict[str, object]) -> None:
    with pytest.raises(ValidationError):
        PortableStateRequest.model_validate({"device_id": UUID, **invalid})


@pytest.mark.parametrize(
    ("anime", "episode"),
    [
        ("anilist:1", "anilist:1:s0:e2"),
        ("tmdb:tv:1", "tmdb:tv:1:s1:e1"),
        ("tmdb:movie:1", "tmdb:movie:1:s1:e1"),
        (f"legacy:{UUID}", f"legacy:{UUID}:s2:e33"),
        (UUID, str(uuid.uuid4())),
        (f"api:{INSTANCE}:{UUID}", f"api:{INSTANCE}:{uuid.uuid4()}"),
    ],
)
def test_accepts_portable_keys(anime: str, episode: str) -> None:
    keys = {"anime_id": anime, "episode_id": episode}
    request = PortableStateRequest.model_validate(
        {
            "device_id": UUID,
            "anime_states": [{"anime_id": anime, "status": "watching", "updated_at": NOW}],
            "episode_progress": [PROGRESS | keys],
            "watch_sessions": [WATCH | keys],
        }
    )
    assert request.episode_progress[0].episode_id == episode
