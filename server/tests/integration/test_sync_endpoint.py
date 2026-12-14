"""Moteur de synchronisation, contre un vrai Postgres.

Les tests unitaires vérifient la *forme* du SQL. Ceux-ci vérifient son
*comportement* : c'est Postgres qui arbitre les conflits, donc c'est Postgres
qui doit être interrogé. Le scénario central reproduit le cas réel qui motive
tout ce module — pause sur iPhone, reprise sur macOS.

Ignorés automatiquement si aucune base n'est disponible (voir ``conftest.py``).
"""

from __future__ import annotations

import asyncio
import uuid
from datetime import timedelta
from typing import Any

import pytest
from httpx import ASGITransport, AsyncClient

from anima.core.clock import utcnow
from anima.db.types import AnimeKind, WatchStatus
from anima.main import create_app
from anima.models.catalog import Anime, Episode
from anima.models.user import User, UserDevice, UserPreferences
from anima.schemas.sync import (
    AnimeStateIn,
    EpisodeProgressIn,
    SyncStateRequest,
    WatchSessionIn,
)
from anima.services.sync_service import SyncService

pytestmark = pytest.mark.asyncio


async def _seed(session: Any) -> tuple[User, UserDevice, UserDevice, Anime, Episode]:
    # Adresse unique par test : les tests partagent la même base.
    email = f"{uuid.uuid4().hex[:12]}@anima.test"
    user = User(email=email, email_normalized=email, password_hash="x")
    user.preferences = UserPreferences()
    session.add(user)
    await session.flush()

    iphone = UserDevice(user_id=user.id, install_id="iphone", platform="ios")
    mac = UserDevice(user_id=user.id, install_id="mac", platform="macos")
    anime = Anime(canonical_title="Test Anime", kind=AnimeKind.TV, search_text="test")
    session.add_all([iphone, mac, anime])
    await session.flush()

    episode = Episode(anime_id=anime.id, season_number=1, episode_number=9)
    session.add(episode)
    await session.commit()
    return user, iphone, mac, anime, episode


# ── Le scénario qui motive tout le module ──────────────────────────────────
async def test_pause_sur_iphone_reprise_sur_mac(session: Any, settings: Any) -> None:
    """iPhone met en pause à 754 s ; le Mac, plus ancien, doit se corriger."""
    user, iphone, mac, anime, episode = await _seed(session)
    service = SyncService(session, settings)
    now = utcnow()

    # L'iPhone pousse la position la plus récente.
    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=754,
                    updated_at=now,
                )
            ],
        ),
    )

    # Le Mac pousse une valeur plus ancienne — il était hors-ligne.
    response = await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=mac.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=300,
                    updated_at=now - timedelta(minutes=20),
                )
            ],
        ),
    )

    assert response.applied.episode_progress == []
    assert len(response.conflicts) == 1
    conflit = response.conflicts[0]
    assert conflit.reason == "stale_write"
    # La valeur serveur accompagne le conflit : le Mac se corrige sans
    # requête supplémentaire.
    assert conflit.server_value.progress_seconds == 754

    # La valeur du conflit précède déjà le curseur du client : seul le rejeu
    # de l'arbitrage peut la rendre après une réponse perdue.
    payload = SyncStateRequest(
        device_id=mac.id,
        client_request_id="test-stale-replay",
        last_sync_token=response.next_sync_token,
        episode_progress=[
            EpisodeProgressIn(
                episode_id=episode.id,
                anime_id=anime.id,
                progress_seconds=10,
                updated_at=now - timedelta(minutes=20),
            )
        ],
    )
    await service.apply_batch(user_id=user.id, payload=payload)
    replay = await service.apply_batch(user_id=user.id, payload=payload)
    assert replay.replayed
    assert not replay.server_changes.episode_progress
    assert replay.conflicts[0].reason == "replayed"
    assert replay.conflicts[0].server_value.progress_seconds == 754


async def test_un_appareil_ne_recoit_pas_l_echo_de_sa_propre_ecriture(
    session: Any, settings: Any
) -> None:
    user, iphone, mac, anime, episode = await _seed(session)
    service = SyncService(session, settings)

    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=754,
                    updated_at=utcnow(),
                )
            ],
        ),
    )

    # L'iPhone ne doit rien voir revenir…
    depuis_iphone = await service.fetch_delta(
        user_id=user.id, since_revision=0, exclude_device_id=iphone.id
    )
    assert depuis_iphone.changes.episode_progress == []

    # …mais le Mac, si.
    depuis_mac = await service.fetch_delta(
        user_id=user.id, since_revision=0, exclude_device_id=mac.id
    )
    assert len(depuis_mac.changes.episode_progress) == 1
    assert depuis_mac.changes.episode_progress[0].progress_seconds == 754


async def test_une_ecriture_hors_ligne_ancienne_reste_visible_au_delta(
    session: Any, settings: Any
) -> None:
    """Le point le plus subtil du protocole.

    Le Mac écrit un état daté de deux heures. Si le delta filtrait sur
    ``updated_at``, l'iPhone — dont le curseur est plus récent — ne verrait
    jamais cette ligne. Le filtre porte sur ``revision``, donc sur l'ordre
    d'écriture : rien ne peut être manqué.
    """
    user, iphone, mac, anime, episode = await _seed(session)
    service = SyncService(session, settings)

    premiere = await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            anime_states=[
                AnimeStateIn(anime_id=anime.id, status=WatchStatus.WATCHING, updated_at=utcnow())
            ],
        ),
    )
    curseur = premiere.next_sync_token

    # Le Mac pousse un état ANCIEN, mais MAINTENANT.
    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=mac.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=42,
                    updated_at=utcnow() - timedelta(hours=2),
                )
            ],
        ),
    )

    delta = await service.fetch_delta(
        user_id=user.id, since_revision=curseur, exclude_device_id=iphone.id
    )
    assert len(delta.changes.episode_progress) == 1, (
        "une écriture hors-ligne datée dans le passé a été perdue"
    )


# ── Compteurs et drapeaux ──────────────────────────────────────────────────
async def test_le_temps_de_visionnage_ne_regresse_jamais(session: Any, settings: Any) -> None:
    """Deux appareils accumulent chacun de leur côté ; rien ne doit s'effacer."""
    user, iphone, mac, anime, _ = await _seed(session)
    service = SyncService(session, settings)
    now = utcnow()

    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            anime_states=[
                AnimeStateIn(
                    anime_id=anime.id,
                    status=WatchStatus.WATCHING,
                    total_watch_time_seconds=3_600,
                    updated_at=now,
                )
            ],
        ),
    )
    # Le Mac écrit PLUS TARD mais avec un total PLUS FAIBLE.
    response = await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=mac.id,
            anime_states=[
                AnimeStateIn(
                    anime_id=anime.id,
                    status=WatchStatus.COMPLETED,
                    total_watch_time_seconds=600,
                    updated_at=now + timedelta(minutes=1),
                )
            ],
        ),
    )
    assert response.applied.anime_states == [anime.id]
    assert response.server_changes.anime_states[0].total_watch_time_seconds == 3_600

    delta = await service.fetch_delta(user_id=user.id, since_revision=0)
    etat = delta.changes.anime_states[0]
    # Le statut suit le LWW…
    assert etat.status is WatchStatus.COMPLETED
    # …mais le compteur, lui, a fusionné.
    assert etat.total_watch_time_seconds == 3_600


async def test_l_achevement_est_collant(session: Any, settings: Any) -> None:
    user, iphone, mac, anime, episode = await _seed(session)
    service = SyncService(session, settings)
    now = utcnow()

    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=1_400,
                    is_completed=True,
                    updated_at=now,
                )
            ],
        ),
    )
    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=mac.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=30,
                    is_completed=False,
                    updated_at=now + timedelta(minutes=5),
                )
            ],
        ),
    )
    delta = await service.fetch_delta(user_id=user.id, since_revision=0)
    progression = delta.changes.episode_progress[0]
    # La position suit le client le plus récent (l'utilisateur a rembobiné)…
    assert progression.progress_seconds == 30
    # …mais l'épisode reste marqué comme terminé.
    assert progression.is_completed is True


# ── Idempotence et concurrence ─────────────────────────────────────────────
async def test_le_rejeu_d_un_lot_ne_double_pas_le_temps_de_visionnage(
    session: Any, settings: Any
) -> None:
    """Un client qui perd le réseau après l'envoi rejoue son lot."""
    user, iphone, _, anime, episode = await _seed(session)
    service = SyncService(session, settings)

    payload = SyncStateRequest(
        device_id=iphone.id,
        client_request_id="lot-" + uuid.uuid4().hex[:12],
        watch_sessions=[
            WatchSessionIn(
                client_session_id="session-abcdef123456",
                anime_id=anime.id,
                episode_id=episode.id,
                started_at=utcnow(),
                watched_seconds=1_200,
            )
        ],
    )
    premiere = await service.apply_batch(user_id=user.id, payload=payload)
    seconde = await service.apply_batch(user_id=user.id, payload=payload)

    assert premiere.applied.watch_sessions_accepted == 1
    assert seconde.replayed is True
    assert seconde.applied.watch_sessions_accepted == 0

    from sqlalchemy import func, select

    from anima.models.sync import WatchSession

    total = await session.scalar(
        select(func.sum(WatchSession.watched_seconds)).where(WatchSession.user_id == user.id)
    )
    assert total == 1_200, "le rejeu a gonflé le temps de visionnage"


async def test_ecritures_concurrentes_sans_perte(session_factory: Any, settings: Any) -> None:
    """Deux appareils écrivent en même temps : les révisions restent distinctes.

    C'est le cas qu'une implémentation « lire puis réécrire » perd
    silencieusement. Le verrou sur le curseur de révision sérialise les lots
    d'un même utilisateur, donc aucune écriture ne peut en écraser une autre.
    """
    async with session_factory() as seed_session:
        user, iphone, mac, anime, episode = await _seed(seed_session)

    async def pousser(device_id: uuid.UUID, seconds: int) -> int:
        async with session_factory() as s:
            service = SyncService(s, settings)
            response = await service.apply_batch(
                user_id=user.id,
                payload=SyncStateRequest(
                    device_id=device_id,
                    episode_progress=[
                        EpisodeProgressIn(
                            episode_id=episode.id,
                            anime_id=anime.id,
                            progress_seconds=seconds,
                            updated_at=utcnow(),
                        )
                    ],
                ),
            )
            return response.next_sync_token

    jetons = await asyncio.gather(pousser(iphone.id, 100), pousser(mac.id, 200))
    assert len(set(jetons)) == 2, "deux lots ont reçu la même révision"

    async with session_factory() as s:
        delta = await SyncService(s, settings).fetch_delta(user_id=user.id, since_revision=0)
    assert len(delta.changes.episode_progress) == 1
    assert delta.changes.episode_progress[0].progress_seconds in (100, 200)


async def test_une_horloge_folle_ne_bloque_pas_les_autres_appareils(
    session: Any, settings: Any
) -> None:
    """Sans clamp, cet appareil gagnerait tous les conflits pour toujours."""
    user, iphone, mac, anime, episode = await _seed(session)
    service = SyncService(session, settings)

    reponse = await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=10,
                    updated_at=utcnow() + timedelta(days=365 * 4),
                )
            ],
        ),
    )
    assert reponse.clock_skew_detected is True
    assert reponse.server_changes.episode_progress[0].updated_at == reponse.server_time

    # Le Mac, à l'heure, doit pouvoir écrire par-dessus.
    suite = await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=mac.id,
            episode_progress=[
                EpisodeProgressIn(
                    episode_id=episode.id,
                    anime_id=anime.id,
                    progress_seconds=900,
                    updated_at=utcnow() + timedelta(seconds=1),
                )
            ],
        ),
    )
    assert suite.applied.episode_progress == [episode.id]


@pytest.mark.parametrize("via_post", [False, True])
async def test_delta_pages_gardent_une_revision_entiere(
    session: Any, settings: Any, via_post: bool
) -> None:
    user, iphone, mac, anime, episode = await _seed(session)
    second = Episode(anime_id=anime.id, season_number=1, episode_number=10)
    session.add(second)
    await session.commit()
    service = SyncService(session, settings.model_copy(update={"sync_delta_page_size": 1}))
    now = utcnow()
    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            anime_states=[
                AnimeStateIn(anime_id=anime.id, status=WatchStatus.WATCHING, updated_at=now)
            ],
            episode_progress=[
                EpisodeProgressIn(episode_id=ep.id, anime_id=anime.id, updated_at=now)
                for ep in (episode, second)
            ],
        ),
    )
    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            anime_states=[
                AnimeStateIn(
                    anime_id=anime.id,
                    status=WatchStatus.COMPLETED,
                    updated_at=now + timedelta(seconds=1),
                )
            ],
        ),
    )

    if via_post:
        payload = SyncStateRequest(device_id=mac.id, client_request_id="test-page-replay")
        first = await service.apply_batch(user_id=user.id, payload=payload)
        replay = await service.apply_batch(user_id=user.id, payload=payload)
        assert replay.replayed
        assert replay.next_sync_token == first.next_sync_token
        assert replay.server_changes == first.server_changes
        changes = first.server_changes
    else:
        first = await service.fetch_delta(user_id=user.id, since_revision=None)
        changes = first.changes
    assert first.next_sync_token == 1
    assert first.has_more
    assert not changes.anime_states
    assert {p.episode_id for p in changes.episode_progress} == {episode.id, second.id}

    last = await service.fetch_delta(user_id=user.id, since_revision=first.next_sync_token)
    assert [a.status for a in last.changes.anime_states] == [WatchStatus.COMPLETED]
    assert not last.changes.episode_progress
    assert not last.has_more

    recovery = await service.fetch_delta(user_id=user.id, since_revision=10_000)
    assert recovery.next_sync_token == first.next_sync_token
    assert recovery.changes == changes


async def test_rejeu_garde_le_rattrapage_du_curseur_en_avance(session: Any, settings: Any) -> None:
    user, iphone, mac, anime, episode = await _seed(session)
    service = SyncService(session, settings)
    await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            episode_progress=[
                EpisodeProgressIn(episode_id=episode.id, anime_id=anime.id, updated_at=utcnow())
            ],
        ),
    )
    payload = SyncStateRequest(
        device_id=mac.id, client_request_id="test-future-replay", last_sync_token=2
    )
    first = await service.apply_batch(user_id=user.id, payload=payload)
    assert first.server_changes.episode_progress
    await service.apply_batch(user_id=user.id, payload=SyncStateRequest(device_id=iphone.id))

    replay = await service.apply_batch(user_id=user.id, payload=payload)
    assert replay.replayed
    assert replay.server_changes == first.server_changes


async def test_agregation_de_visionnage_est_visible_au_delta(
    session: Any, session_factory: Any, settings: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    from anima.workers.tasks import ingestion_tasks

    class Engine:
        async def dispose(self) -> None:
            pass

    async def factory() -> tuple[Any, Engine]:
        return session_factory, Engine()

    monkeypatch.setattr(ingestion_tasks, "_session_factory", factory)
    user, iphone, _, anime, episode = await _seed(session)
    service = SyncService(session, settings)
    now = utcnow()
    first = await service.apply_batch(
        user_id=user.id,
        payload=SyncStateRequest(
            device_id=iphone.id,
            anime_states=[
                AnimeStateIn(anime_id=anime.id, status=WatchStatus.WATCHING, updated_at=now)
            ],
            watch_sessions=[
                WatchSessionIn(
                    client_session_id="aggregation-test",
                    anime_id=anime.id,
                    episode_id=episode.id,
                    started_at=now,
                    watched_seconds=100,
                )
            ],
        ),
    )
    assert await ingestion_tasks.reconcile_watch_time({}) == 1
    delta = await service.fetch_delta(
        user_id=user.id, since_revision=first.next_sync_token, exclude_device_id=iphone.id
    )
    assert delta.next_sync_token > first.next_sync_token
    assert delta.changes.anime_states[0].total_watch_time_seconds == 100
    assert delta.changes.anime_states[0].updated_at == now


async def test_http_sync_utilise_l_appareil_de_la_session(
    session: Any, session_factory: Any, redis: Any, token_service: Any
) -> None:
    user, iphone, mac, anime, episode = await _seed(session)
    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    app.state.sync_publisher = None
    token = token_service.create_access_token(subject=user.id, device_id=iphone.id)
    payload = SyncStateRequest(
        device_id=iphone.id,
        episode_progress=[
            EpisodeProgressIn(episode_id=episode.id, anime_id=anime.id, updated_at=utcnow())
        ],
    ).model_dump(mode="json")
    async with AsyncClient(
        transport=ASGITransport(app=app),
        base_url="http://anima.test",
        headers={"Authorization": f"Bearer {token.token}"},
    ) as client:
        response = await client.post("/api/sync/state", json={**payload, "device_id": str(mac.id)})
        assert response.status_code == 422
        response = await client.post("/api/sync/state", json=payload)
        assert response.status_code == 200
        response = await client.get("/api/sync/delta")
        assert response.status_code == 200
        assert response.json()["changes"]["episode_progress"][0]["episode_id"] == str(episode.id)
