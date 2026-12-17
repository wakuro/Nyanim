"""Synchronisation autonome sur PostgreSQL, y compris reprise des suivis V1."""

import asyncio
from collections.abc import AsyncIterator
from datetime import timedelta
from typing import Any

import pytest
from alembic.config import Config
from alembic.migration import MigrationContext
from alembic.operations import Operations
from alembic.script import ScriptDirectory
from freezegun import freeze_time
from httpx import ASGITransport, AsyncClient
from sqlalchemy import delete, text
from sqlalchemy.engine import Connection

from anima.api.deps import get_app_settings
from anima.core.clock import utcnow
from anima.main import create_app
from anima.models import Anime, Episode, User, UserAnimeState, UserDevice, UserEpisodeProgress
from anima.models.sync import WatchSession
from anima.services.portable_sync import PortableSyncService

POST = "/api/sync/v2/state"
GET = "/api/sync/v2/delta"
NOW = "2025-01-01T00:00:00Z"
LATER = "2025-01-02T00:00:00Z"
PLUGIN = {
    "id": "nyaa",
    "kind": "nyaa",
    "enabled": True,
    "priority": 0,
    "uploader": "Tsundere-Raws",
    "is_deleted": False,
    "updated_at": NOW,
}
API = PLUGIN | {"id": "a" * 32, "kind": "api", "uploader": "", "priority": 1}
STATE = {"anime_id": "anilist:7", "status": "watching", "updated_at": NOW}
KEYS = {"anime_id": "anilist:7", "episode_id": "anilist:7:s0:e3"}
PROGRESS = KEYS | {"progress_seconds": 754, "updated_at": NOW}
WATCH = KEYS | {"started_at": NOW, "watched_seconds": 11, "client_session_id": "session-7"}


@pytest.fixture
async def clients(
    session: Any, session_factory: Any, redis: Any, token_service: Any, settings: Any
) -> AsyncIterator[tuple[AsyncClient, list[dict[str, str]], list[str]]]:
    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    app.dependency_overrides[get_app_settings] = lambda: settings
    headers, devices = [], []
    for email, installs in (("a@test.dev", ["iphone", "mac"]), ("b@test.dev", ["android"])):
        user = User(email=email, email_normalized=email, password_hash="x")
        session.add(user)
        await session.flush()
        for install in installs:
            device = UserDevice(user_id=user.id, install_id=install, platform=install)
            session.add(device)
            await session.flush()
            token = token_service.create_access_token(subject=user.id, device_id=device.id)
            headers.append({"Authorization": f"Bearer {token.token}"})
            devices.append(str(device.id))
    await session.commit()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        yield client, headers, devices


async def test_new_account_resumes_on_another_device(clients: Any) -> None:
    with freeze_time(utcnow().replace(microsecond=100000), real_asyncio=True) as clock:
        await _account_journey(clients, clock)


async def _account_journey(clients: Any, clock: Any) -> None:
    client, (_, _, other), _ = clients
    credentials = {"email": "viewer@example.org", "password": "mon exemple de test"}
    mobile = {"X-Device-Install-Id": "phone", "X-Device-Platform": "android"}
    created = await client.post("/api/auth/register", json=credentials, headers=mobile)
    assert created.status_code == 201
    assert created.json()["needs_onboarding"]
    tokens = created.json()["tokens"]
    phone = {"Authorization": f"Bearer {tokens['access_token']}"}
    favorites = ["anilist:154587", "anilist:151807", "anilist:21519"]
    for invalid in [favorites[:2], favorites[:2] * 2, [*favorites, "https://example.org"]]:
        rejected = await client.post(
            "/api/onboarding/preferences", headers=phone, json={"initial_likes": invalid}
        )
        assert rejected.status_code == 422
    setup = await client.post(
        "/api/onboarding/preferences",
        headers=phone,
        json={"preferred_langs": ["vf", "vostfr"], "initial_likes": favorites},
    )
    assert setup.status_code == 200 and setup.json()["onboarding_completed"]
    payload = {
        "device_id": tokens["device_id"],
        "anime_states": [STATE],
        "episode_progress": [PROGRESS],
        "plugins": [PLUGIN],
    }
    assert (await client.post(POST, headers=phone, json=payload)).status_code == 200
    desktop = {"X-Device-Install-Id": "desktop", "X-Device-Platform": "macos"}
    login = await client.post("/api/auth/login", json=credentials, headers=desktop)
    assert login.status_code == 200 and not login.json()["needs_onboarding"]
    second = login.json()["tokens"]
    assert second["device_id"] != tokens["device_id"]
    mac = {"Authorization": f"Bearer {second['access_token']}"}
    prefs = (await client.get("/api/onboarding/status", headers=mac)).json()
    assert prefs["preferred_langs"] == ["vf", "vostfr"]
    assert prefs["initial_likes"] == favorites
    assert not (await client.get("/api/onboarding/status", headers=other)).json()["initial_likes"]
    changes = (await client.get(GET, headers=mac)).json()["changes"]
    assert changes["episode_progress"][0]["progress_seconds"] == 754
    assert changes["plugins"][0]["id"] == "nyaa"
    assert not (await client.get(GET, headers=other)).json()["changes"]["episode_progress"]
    clock.tick(timedelta(milliseconds=100))
    logout = await client.post("/api/auth/logout", json={"refresh_token": tokens["refresh_token"]})
    assert logout.status_code == 204
    assert (await client.get(GET, headers=phone)).status_code == 401
    assert (await client.get(GET, headers=mac)).status_code == 200
    clock.tick(timedelta(milliseconds=100))
    again = await client.post("/api/auth/login", json=credentials, headers=mobile)
    fresh = {"Authorization": f"Bearer {again.json()['tokens']['access_token']}"}
    assert (await client.get(GET, headers=fresh)).status_code == 200
    assert (await client.get(GET, headers=phone)).status_code == 401
    assert (await client.post("/api/auth/logout-all", headers=fresh)).status_code == 204
    assert (await client.get(GET, headers=mac)).status_code == 401
    assert (await client.get(GET, headers=fresh)).status_code == 401


async def test_protection_isolation_and_atomic_validation(clients: Any, settings: Any) -> None:
    client, (phone, mac, other), devices = clients
    payload = {"device_id": devices[0], "plugins": [API, PLUGIN]}
    assert (await client.get(GET)).status_code == 401
    assert (await client.post(POST, json=payload)).status_code == 401
    assert (await client.post(POST, headers=mac, json=payload)).status_code == 422
    invalid = payload | {"episode_progress": [PROGRESS | {"preferred_release_id": None}]}
    assert (await client.post(POST, headers=phone, json=invalid)).status_code == 422
    settings.sync_max_batch_items = 1
    assert (await client.post(POST, headers=phone, json=payload)).status_code == 422
    assert (await client.get(GET, headers=mac)).json()["next_sync_token"] == 0
    settings.sync_max_batch_items = 2
    assert (await client.post(POST, headers=phone, json=payload)).status_code == 200
    assert (await client.get(GET, headers=other)).json()["changes"]["plugins"] == []


async def test_replay_under_concurrency_and_pagination(clients: Any, settings: Any) -> None:
    client, (phone, mac, _), devices = clients
    settings.sync_delta_page_size = 1
    payload = {
        "device_id": devices[0],
        "client_request_id": "request-1",
        "anime_states": [STATE],
        "episode_progress": [PROGRESS],
        "plugins": [PLUGIN, API],
        "watch_sessions": [WATCH],
    }
    replies = await asyncio.gather(
        *(client.post(POST, headers=phone, json=payload) for _ in range(2))
    )
    assert all(r.status_code == 200 for r in replies)
    first, replay = sorted((r.json() for r in replies), key=lambda r: r["replayed"])
    assert not first["replayed"] and replay["replayed"]
    assert first["next_sync_token"] == replay["next_sync_token"] == 1
    assert first["applied"]["watch_sessions_accepted"] == 1
    assert set(first["applied"]["plugins"]) == {"nyaa", API["id"]}
    changes = first["server_changes"]
    assert len(changes["plugins"]) == 2
    assert changes["episode_progress"][0]["progress_seconds"] == 754
    assert not any(k.startswith("preferred_") for k in changes["episode_progress"][0])
    assert all(set(p) == set(PLUGIN) | {"revision"} for p in changes["plugins"])
    second = {
        "device_id": devices[1],
        "watch_sessions": [WATCH],
        "plugins": [PLUGIN | {"updated_at": LATER, "is_deleted": True}],
    }
    page = (await client.post(POST, headers=mac, json=second)).json()
    assert page["applied"]["watch_sessions_duplicate"] == 1
    assert page["has_more"] and page["next_sync_token"] == 1
    assert [p["id"] for p in page["server_changes"]["plugins"]] == [API["id"]]
    pull = (await client.get(GET, headers=phone, params={"since": 999})).json()
    assert pull["changes"] == page["server_changes"] and pull["has_more"]
    last = (await client.get(GET, headers=phone, params={"since": 1})).json()
    assert last["next_sync_token"] == 2 and not last["has_more"]
    assert last["changes"]["plugins"][0]["is_deleted"]


async def test_conflict_after_lost_reply_and_sticky_fields(clients: Any) -> None:
    client, (phone, mac, _), devices = clients
    newer = {
        "device_id": devices[0],
        "plugins": [PLUGIN | {"is_deleted": True, "updated_at": LATER}],
        "anime_states": [STATE | {"updated_at": LATER, "is_deleted": True}],
        "episode_progress": [PROGRESS | {"updated_at": LATER}],
    }
    first = await client.post(POST, headers=phone, json=newer)
    assert first.status_code == 200
    stale = {
        "device_id": devices[1],
        "last_sync_token": 1,
        "client_request_id": "stale-update",
        "plugins": [PLUGIN],
        "anime_states": [STATE | {"total_watch_time_seconds": 8}],
        "episode_progress": [PROGRESS | {"is_completed": True, "progress_seconds": 22}],
    }
    for replay in (False, True):
        result = (await client.post(POST, headers=mac, json=stale)).json()
        assert result["replayed"] == replay
        assert result["server_changes"]["plugins"] == []
        conflicts = {c["entity"]: c for c in result["conflicts"]}
        assert conflicts["plugin"]["key"] == "nyaa"
        assert conflicts["plugin"]["reason"] == ("replayed" if replay else "stale_write")
        assert conflicts["plugin"]["server_value"]["is_deleted"]
        state = conflicts["anime_state"]["server_value"]
        assert state["is_deleted"] and state["total_watch_time_seconds"] == 8
        progress = conflicts["episode_progress"]["server_value"]
        assert progress["is_completed"] and progress["progress_seconds"] == 754


async def test_cumulative_sessions_do_not_count_replays(clients: Any) -> None:
    client, (phone, mac, _), devices = clients
    for seconds in (11, 25, 25, 11):
        payload = {
            "device_id": devices[0],
            "anime_states": [STATE],
            "episode_progress": [PROGRESS | {"is_completed": True}],
            "watch_sessions": [WATCH, WATCH | {"watched_seconds": seconds}],
        }
        assert (await client.post(POST, headers=phone, json=payload)).status_code == 200
    changes = (await client.get(GET, headers=mac)).json()["changes"]
    assert changes["anime_states"][0]["total_watch_time_seconds"] == 25
    assert changes["anime_states"][0]["episodes_watched"] == 1


async def test_offline_favorite_cannot_erase_another_devices_episode_count(clients: Any) -> None:
    client, (phone, mac, _), devices = clients
    completed = {"device_id": devices[0], "episode_progress": [PROGRESS | {"is_completed": True}]}
    assert (await client.post(POST, headers=phone, json=completed)).status_code == 200
    initial = (await client.get(GET, headers=mac)).json()["changes"]["anime_states"][0]
    assert initial["updated_at"] == NOW
    favorite = {
        "device_id": devices[1],
        "anime_states": [STATE | {"updated_at": LATER, "is_favorite": True, "episodes_watched": 0}],
    }
    assert (await client.post(POST, headers=mac, json=favorite)).status_code == 200
    state = (await client.get(GET, headers=phone)).json()["changes"]["anime_states"][0]
    assert state["is_favorite"] and state["episodes_watched"] == 1


async def test_offline_reset_and_resume_in_one_batch(clients: Any) -> None:
    client, (phone, mac, _), devices = clients
    completed = {"device_id": devices[0], "episode_progress": [PROGRESS | {"is_completed": True}]}
    assert (await client.post(POST, headers=phone, json=completed)).status_code == 200
    payload = {
        "device_id": devices[1],
        "episode_progress": [
            PROGRESS | {"is_deleted": True, "updated_at": LATER, "progress_seconds": 0},
            PROGRESS | {"updated_at": "2025-01-03T00:00:00Z"},
        ],
    }
    result = (await client.post(POST, headers=mac, json=payload)).json()["server_changes"]
    progress = result["episode_progress"][0]
    assert progress["progress_seconds"] == 754 and not progress["is_completed"]
    assert result["anime_states"][0]["episodes_watched"] == 0
    stale = (await client.post(POST, headers=phone, json=completed)).json()
    assert not stale["conflicts"][0]["server_value"]["is_completed"]
    assert stale["server_changes"]["anime_states"][0]["episodes_watched"] == 0
    newer = PROGRESS | {"updated_at": "2025-01-04T00:00:00Z", "is_completed": True}
    completed["episode_progress"] = [newer]
    changed = (await client.post(POST, headers=phone, json=completed)).json()["server_changes"]
    assert changed["anime_states"][0]["episodes_watched"] == 1


async def test_session_only_uses_playback_date(clients: Any) -> None:
    client, (phone, _, _), devices = clients
    payload = {"device_id": devices[0], "watch_sessions": [WATCH]}
    data = (await client.post(POST, headers=phone, json=payload)).json()["server_changes"]
    assert data["anime_states"][0]["updated_at"] == NOW


async def test_explicit_reset_clears_completion_and_allows_resume(clients: Any) -> None:
    client, (phone, mac, _), devices = clients
    seen = PROGRESS | {"is_completed": True, "completed_at": NOW}
    reset = PROGRESS | {"is_deleted": True, "progress_seconds": 0, "updated_at": LATER}
    for auth, device, item in [
        (phone, devices[0], seen),
        (mac, devices[1], reset),
        (phone, devices[0], seen),
    ]:
        response = await client.post(
            POST, headers=auth, json={"device_id": device, "episode_progress": [item]}
        )
        assert response.status_code == 200
    row = response.json()["conflicts"][0]["server_value"]
    assert row["is_deleted"] and not row["is_completed"] and row["completed_at"] is None
    resumed = PROGRESS | {"updated_at": "2026-03-01T10:00:00Z"}
    response = await client.post(
        POST, headers=phone, json={"device_id": devices[0], "episode_progress": [resumed]}
    )
    row = response.json()["server_changes"]["episode_progress"][0]
    assert not row["is_deleted"] and not row["is_completed"] and row["progress_seconds"] == 754
    assert response.json()["server_changes"]["anime_states"][0]["episodes_watched"] == 0


async def test_clock_skew_deduplication_and_server_wins_ties(clients: Any) -> None:
    client, (phone, mac, _), devices = clients
    payload = {
        "device_id": devices[0],
        "plugins": [PLUGIN | {"updated_at": "2099-01-01T00:00:00Z", "is_deleted": True}, PLUGIN],
    }
    first = (await client.post(POST, headers=phone, json=payload)).json()
    assert first["clock_skew_detected"] and first["applied"]["plugins"] == ["nyaa"]
    update = PLUGIN | {"updated_at": first["server_time"]}
    tie = {"device_id": devices[1], "plugins": [update], "last_sync_token": 1}
    result = (await client.post(POST, headers=mac, json=tie)).json()
    assert result["conflicts"][0]["server_value"]["is_deleted"]
    assert result["server_changes"]["plugins"] == []


async def test_migration_preserves_old_data_without_catalogue(session: Any, settings: Any) -> None:
    user = User(email="old@test.dev", email_normalized="old@test.dev", password_hash="x")
    tv = Anime(canonical_title="A", search_text="a", kind="tv", tmdb_id=123)
    movie = Anime(canonical_title="B", search_text="b", kind="movie", tmdb_id=123)
    legacy = Anime(canonical_title="C", search_text="c", kind="tv")
    session.add_all([user, tv, movie, legacy])
    await session.flush()
    episode = Episode(anime_id=tv.id, season_number=0, episode_number=9)
    session.add(episode)
    await session.flush()
    base = {"user_id": user.id, "updated_at": utcnow()}
    for anime in (tv, movie, legacy):
        # La base historique peut dépasser les bornes imposées aux lots entrants.
        session.add(
            UserAnimeState(**base, anime_id=anime.id, status="watching", episodes_watched=10_001)
        )
    session.add(
        UserEpisodeProgress(
            **base,
            anime_id=tv.id,
            episode_id=episode.id,
            progress_seconds=22,
            preferred_audio_lang="ja",
            is_deleted=True,
            revision=5,
        )
    )
    session.add(
        WatchSession(
            user_id=user.id,
            anime_id=tv.id,
            episode_id=episode.id,
            started_at=utcnow(),
            client_session_id="session-1",
        )
    )
    await session.flush()

    def migrate(conn: Connection) -> None:
        script = ScriptDirectory.from_config(Config("alembic.ini")).get_revision(
            "0016_portable_sync"
        )
        assert script
        with Operations.context(MigrationContext.configure(conn)):
            script.module.downgrade()
            script.module.upgrade()

    await (await session.connection()).run_sync(migrate)
    assert await session.scalar(text("SELECT count(*) FROM user_anime_states")) == 3
    await session.execute(delete(Anime))
    delta = await PortableSyncService(session, settings).fetch_delta(user.id, None)
    assert all(s.episodes_watched == 10_001 for s in delta.changes.anime_states)
    assert {s.anime_id for s in delta.changes.anime_states} == {
        "tmdb:tv:123",
        "tmdb:movie:123",
        f"legacy:{legacy.id}",
    }
    progress = delta.changes.episode_progress[0]
    assert progress.episode_id == "tmdb:tv:123:s0:e9"
    assert progress.is_deleted and progress.progress_seconds == 22
    assert progress.revision == delta.next_sync_token
    assert await session.scalar(text("SELECT count(*) FROM portable_watch_sessions")) == 1
