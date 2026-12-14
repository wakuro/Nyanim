"""Arbitrage Last-Write-Wins du moteur de synchronisation.

Ces tests portent sur le SQL réellement émis et sur la classification
appliqué / conflit. Ils tournent **sans base de données** : on capture les
requêtes produites et on les compile pour le dialecte Postgres.

Ce que cela couvre — et ce que cela ne couvre pas
--------------------------------------------------
Couvert : la forme des requêtes (prédicat de fraîcheur, ``GREATEST`` sur les
compteurs, ``OR`` collant sur l'achèvement, dédoublonnage intra-lot,
classification des conflits, clamp d'horloge).

Non couvert : le comportement réel de Postgres sous concurrence. C'est l'objet
de ``tests/integration/test_sync_endpoint.py``, qui exige une vraie base.
"""

from __future__ import annotations

import uuid
from datetime import timedelta
from typing import Any

import pytest
from sqlalchemy.dialects import postgresql

from anima.core.clock import clamp_client_timestamp, utcnow
from anima.db.types import WatchStatus
from anima.schemas.sync import AnimeStateIn, EpisodeProgressIn, SyncStateRequest
from anima.services.sync_service import SyncService


# ── Session factice ────────────────────────────────────────────────────────
class _Result:
    def __init__(self, rows: list[dict[str, Any]] | None = None, scalar: Any = 1) -> None:
        self._rows = rows or []
        self._scalar = scalar

    def mappings(self) -> _Result:
        return self

    def all(self) -> list[Any]:
        return self._rows

    def scalar_one(self) -> Any:
        return self._scalar

    def scalar_one_or_none(self) -> Any:
        return self._scalar

    def one(self) -> Any:
        return self._rows[0] if self._rows else None


class StubSession:
    """Capture les requêtes au lieu de les exécuter."""

    def __init__(self, responses: list[_Result] | None = None) -> None:
        self.statements: list[Any] = []
        self._responses = responses or []

    async def execute(self, statement: Any, *_: Any, **__: Any) -> _Result:
        self.statements.append(statement)
        if self._responses:
            return self._responses.pop(0)
        return _Result()

    async def commit(self) -> None:
        return None

    def compiled(self, index: int = -1) -> str:
        return str(
            self.statements[index].compile(
                dialect=postgresql.dialect(),
                compile_kwargs={"literal_binds": False},
            )
        )

    def find_sql(self, needle: str) -> str:
        for statement in self.statements:
            sql = str(statement.compile(dialect=postgresql.dialect()))
            if needle in sql:
                return sql
        raise AssertionError(f"Aucune requête ne contient « {needle} »")


def _service(settings: Any, session: StubSession) -> SyncService:
    return SyncService(session, settings)  # type: ignore[arg-type]


# ── Forme du SQL d'arbitrage ───────────────────────────────────────────────
async def test_upsert_etat_anime_est_un_seul_insert_conditionnel(
    settings: Any, user_id: uuid.UUID, device_id: uuid.UUID
) -> None:
    """Un seul aller-retour, pas de lecture préalable.

    Lire puis réécrire laisserait une fenêtre pendant laquelle un autre
    appareil peut écrire — le *lost update* que tout ce module existe pour
    empêcher.
    """
    session = StubSession()
    now = utcnow()
    await _service(settings, session)._upsert_anime_states(
        user_id=user_id,
        device_id=device_id,
        items=[
            AnimeStateIn(
                anime_id=uuid.uuid4(),
                status=WatchStatus.WATCHING,
                total_watch_time_seconds=600,
                updated_at=now,
            )
        ],
        revision=7,
    )
    sql = session.compiled(0)
    assert "INSERT INTO user_anime_states" in sql
    assert "ON CONFLICT (user_id, anime_id) DO UPDATE" in sql
    assert "RETURNING" in sql


async def test_les_compteurs_fusionnent_au_lieu_d_etre_ecrases(
    settings: Any, user_id: uuid.UUID, device_id: uuid.UUID
) -> None:
    """``total_watch_time_seconds`` doit passer par ``GREATEST``.

    En LWW pur, le dernier appareil à écrire effacerait les heures visionnées
    sur l'autre et la gamification deviendrait fausse.
    """
    session = StubSession()
    await _service(settings, session)._upsert_anime_states(
        user_id=user_id,
        device_id=device_id,
        items=[
            AnimeStateIn(
                anime_id=uuid.uuid4(),
                status=WatchStatus.WATCHING,
                total_watch_time_seconds=600,
                updated_at=utcnow(),
            )
        ],
        revision=1,
    )
    sql = session.compiled(0)
    assert "greatest(user_anime_states.total_watch_time_seconds" in sql.lower()
    # L'arbitre lui-même ne doit jamais reculer.
    assert "greatest(user_anime_states.updated_at" in sql.lower()


async def test_les_champs_d_etat_sont_gardes_par_un_case_sur_l_horodatage(
    settings: Any, user_id: uuid.UUID, device_id: uuid.UUID
) -> None:
    session = StubSession()
    await _service(settings, session)._upsert_anime_states(
        user_id=user_id,
        device_id=device_id,
        items=[
            AnimeStateIn(
                anime_id=uuid.uuid4(),
                status=WatchStatus.COMPLETED,
                updated_at=utcnow(),
            )
        ],
        revision=1,
    )
    sql = session.compiled(0).lower()
    assert "case when (user_anime_states.updated_at < excluded.updated_at)" in sql
    # Le prédicat évite de « toucher » des lignes inchangées, ce qui ferait
    # avancer leur révision et rediffuserait un delta vide aux autres
    # appareils.
    assert "where" in sql.split("do update")[1]


async def test_achevement_collant(settings: Any, user_id: uuid.UUID, device_id: uuid.UUID) -> None:
    """``is_completed`` ne redescend jamais à faux.

    Un épisode terminé sur un appareil l'est partout ; l'inverse produirait
    des « déterminaisons » fantômes très visibles.
    """
    session = StubSession()
    await _service(settings, session)._upsert_episode_progress(
        user_id=user_id,
        device_id=device_id,
        items=[
            EpisodeProgressIn(
                episode_id=uuid.uuid4(),
                anime_id=uuid.uuid4(),
                progress_seconds=754,
                is_completed=True,
                updated_at=utcnow(),
            )
        ],
        revision=3,
    )
    sql = session.compiled(0).lower()
    assert "user_episode_progress.is_completed or excluded.is_completed" in sql


async def test_la_position_de_lecture_peut_reculer(
    settings: Any, user_id: uuid.UUID, device_id: uuid.UUID
) -> None:
    """Pas de ``GREATEST`` sur ``progress_seconds`` : rembobiner est légitime."""
    session = StubSession()
    await _service(settings, session)._upsert_episode_progress(
        user_id=user_id,
        device_id=device_id,
        items=[
            EpisodeProgressIn(
                episode_id=uuid.uuid4(),
                anime_id=uuid.uuid4(),
                progress_seconds=10,
                updated_at=utcnow(),
            )
        ],
        revision=1,
    )
    sql = session.compiled(0).lower()
    assert "greatest(user_episode_progress.progress_seconds" not in sql


async def test_dedoublonnage_intra_lot(
    settings: Any, user_id: uuid.UUID, device_id: uuid.UUID
) -> None:
    """Deux entrées pour la même clé dans un lot : seule la plus récente part.

    Sans ce filtre, Postgres rejetterait le lot entier (« ON CONFLICT DO
    UPDATE ne peut affecter deux fois la même ligne »), et un client bavard
    ferait échouer toute sa synchronisation.
    """
    session = StubSession()
    anime_id = uuid.uuid4()
    now = utcnow()
    outcome = await _service(settings, session)._upsert_anime_states(
        user_id=user_id,
        device_id=device_id,
        items=[
            AnimeStateIn(
                anime_id=anime_id,
                status=WatchStatus.WATCHING,
                updated_at=now - timedelta(minutes=5),
            ),
            AnimeStateIn(anime_id=anime_id, status=WatchStatus.COMPLETED, updated_at=now),
        ],
        revision=1,
    )
    params = session.statements[0].compile(dialect=postgresql.dialect()).params
    inserted = [k for k in params if k.startswith("status")]
    assert len(inserted) == 1
    # La session factice ne renvoie aucune ligne : rien ne peut être « appliqué ».
    assert outcome.applied_keys == set()


# ── Classification appliqué / conflit ──────────────────────────────────────
async def test_horodatage_egal_signifie_ecriture_retenue(settings: Any, user_id: uuid.UUID) -> None:
    session = StubSession()
    key = uuid.uuid4()
    now = utcnow()
    row = {
        "anime_id": key,
        "status": WatchStatus.WATCHING,
        "total_watch_time_seconds": 10,
        "episodes_watched": 1,
        "score": None,
        "is_favorite": False,
        "notes": None,
        "started_at": None,
        "completed_at": None,
        "is_deleted": False,
        "updated_at": now,
        "revision": 4,
    }
    outcome = await _service(settings, session)._classify(
        submitted={key: now},
        returned={key: row},
        entity="anime_state",
        to_out=lambda r: __import__(
            "anima.schemas.sync", fromlist=["AnimeStateOut"]
        ).AnimeStateOut.model_validate(dict(r)),
        key_field="anime_id",
        user_id=user_id,
        model=__import__("anima.models.sync", fromlist=["UserAnimeState"]).UserAnimeState,
    )
    assert outcome.applied_keys == {key}
    assert outcome.conflicts == []


async def test_horodatage_serveur_posterieur_signifie_conflit(
    settings: Any, user_id: uuid.UUID
) -> None:
    """La ligne renvoyée EST déjà la valeur à réappliquer côté client.

    C'est ce qui évite une requête supplémentaire par conflit — coûteux sur
    un réseau mobile instable.
    """
    from anima.models.sync import UserAnimeState
    from anima.schemas.sync import AnimeStateOut

    session = StubSession()
    key = uuid.uuid4()
    now = utcnow()
    row = {
        "anime_id": key,
        "status": WatchStatus.COMPLETED,
        "total_watch_time_seconds": 900,
        "episodes_watched": 12,
        "score": 90,
        "is_favorite": True,
        "notes": None,
        "started_at": None,
        "completed_at": None,
        "is_deleted": False,
        "updated_at": now + timedelta(seconds=30),
        "revision": 9,
    }
    outcome = await _service(settings, session)._classify(
        submitted={key: now},
        returned={key: row},
        entity="anime_state",
        to_out=lambda r: AnimeStateOut.model_validate(dict(r)),
        key_field="anime_id",
        user_id=user_id,
        model=UserAnimeState,
    )
    assert outcome.applied_keys == set()
    assert len(outcome.conflicts) == 1
    conflict = outcome.conflicts[0]
    assert conflict.reason == "counter_merged"
    assert conflict.server_value.total_watch_time_seconds == 900


async def test_ecriture_totalement_perimee_declenche_une_seule_relecture(
    settings: Any, user_id: uuid.UUID
) -> None:
    """Les clés absentes de RETURNING sont chargées en une requête groupée."""
    from anima.models.sync import UserAnimeState
    from anima.schemas.sync import AnimeStateOut

    key = uuid.uuid4()
    now = utcnow()
    server_row = {
        "anime_id": key,
        "status": WatchStatus.DROPPED,
        "total_watch_time_seconds": 42,
        "episodes_watched": 2,
        "score": None,
        "is_favorite": False,
        "notes": None,
        "started_at": None,
        "completed_at": None,
        "is_deleted": False,
        "updated_at": now + timedelta(hours=1),
        "revision": 11,
    }
    session = StubSession(responses=[_Result(rows=[server_row])])
    outcome = await _service(settings, session)._classify(
        submitted={key: now},
        returned={},
        entity="anime_state",
        to_out=lambda r: AnimeStateOut.model_validate(dict(r)),
        key_field="anime_id",
        user_id=user_id,
        model=UserAnimeState,
    )
    assert len(session.statements) == 1, "une seule relecture, groupée"
    assert outcome.conflicts[0].reason == "stale_write"
    assert outcome.conflicts[0].server_value.status is WatchStatus.DROPPED


# ── Delta-pull ─────────────────────────────────────────────────────────────
def test_le_delta_filtre_sur_la_revision_jamais_sur_l_horodatage() -> None:
    """Le point le plus subtil du protocole.

    Un appareil hors-ligne depuis deux heures pousse des horodatages
    **passés**. Un filtre ``updated_at > curseur`` ne les verrait jamais : ils
    sont plus anciens que le curseur du voisin, alors qu'ils viennent d'être
    écrits. Des données seraient perdues en silence.
    """
    from anima.models.sync import UserAnimeState

    stmt = SyncService._delta_query(
        UserAnimeState,
        uuid.uuid4(),
        since_revision=5,
        exclude_device_id=uuid.uuid4(),
        up_to_revision=100,
    )
    sql = str(stmt.compile(dialect=postgresql.dialect()))
    assert "user_anime_states.revision >" in sql
    assert "user_anime_states.revision <=" in sql
    assert "updated_at >" not in sql
    # L'appareil émetteur ne doit pas recevoir l'écho de sa propre écriture.
    assert "last_device_id IS NULL OR user_anime_states.last_device_id !=" in sql


def test_le_delta_sans_appareil_ne_filtre_pas_l_emetteur() -> None:
    from anima.models.sync import UserEpisodeProgress

    stmt = SyncService._delta_query(
        UserEpisodeProgress,
        uuid.uuid4(),
        since_revision=0,
        exclude_device_id=None,
        up_to_revision=10,
    )
    # La colonne figure légitimement dans la liste des champs sélectionnés :
    # c'est son absence de la clause WHERE qui est testée ici.
    where_clause = str(stmt.compile(dialect=postgresql.dialect())).split("WHERE")[1]
    assert "last_device_id" not in where_clause


# ── Horloges ───────────────────────────────────────────────────────────────
def test_horloge_en_avance_est_rabattue() -> None:
    """Sans clamp, un appareil réglé en 2030 gagnerait tous les conflits.

    Et pas seulement une fois : plus aucun autre appareil ne pourrait jamais
    mettre l'état à jour, définitivement.
    """
    now = utcnow()
    retenu, clampe = clamp_client_timestamp(
        now + timedelta(days=365 * 4), now=now, tolerance_seconds=60
    )
    assert clampe is True
    assert retenu == now


def test_derive_faible_est_toleree() -> None:
    """Une avance de quelques secondes est normale et ne doit rien déclencher."""
    now = utcnow()
    client = now + timedelta(seconds=20)
    retenu, clampe = clamp_client_timestamp(client, now=now, tolerance_seconds=60)
    assert clampe is False
    assert retenu == client


def test_horodatage_passe_est_conserve_tel_quel() -> None:
    """Une écriture hors-ligne d'il y a deux heures reste valide."""
    now = utcnow()
    client = now - timedelta(hours=2)
    retenu, clampe = clamp_client_timestamp(client, now=now)
    assert clampe is False
    assert retenu == client


async def test_le_clamp_est_applique_a_tout_le_lot(settings: Any) -> None:
    service = _service(settings, StubSession())
    now = utcnow()
    payload = SyncStateRequest(
        device_id=uuid.uuid4(),
        anime_states=[
            AnimeStateIn(
                anime_id=uuid.uuid4(),
                status=WatchStatus.WATCHING,
                updated_at=now + timedelta(days=3650),
            )
        ],
        episode_progress=[
            EpisodeProgressIn(
                episode_id=uuid.uuid4(),
                anime_id=uuid.uuid4(),
                progress_seconds=1,
                updated_at=now + timedelta(days=3650),
            )
        ],
    )
    assert service._clamp_payload(payload, now=now) is True
    assert payload.anime_states[0].updated_at == now
    assert payload.episode_progress[0].updated_at == now


# ── Garde-fous du lot ──────────────────────────────────────────────────────
async def test_un_lot_trop_gros_est_refuse(settings: Any, user_id: uuid.UUID) -> None:
    from anima.core.exceptions import ValidationError

    payload = SyncStateRequest(
        device_id=uuid.uuid4(),
        anime_states=[
            AnimeStateIn(anime_id=uuid.uuid4(), status=WatchStatus.WATCHING, updated_at=utcnow())
            for _ in range(settings.sync_max_batch_items + 1)
        ],
    )
    with pytest.raises(ValidationError):
        await _service(settings, StubSession()).apply_batch(user_id=user_id, payload=payload)


def test_les_horodatages_naifs_sont_forces_en_utc() -> None:
    """Un datetime sans fuseau corromprait toutes les comparaisons LWW."""
    from datetime import datetime

    item = AnimeStateIn(
        anime_id=uuid.uuid4(),
        status=WatchStatus.WATCHING,
        updated_at=datetime(2026, 8, 30, 12, 0, 0),
    )
    assert item.updated_at.tzinfo is not None
