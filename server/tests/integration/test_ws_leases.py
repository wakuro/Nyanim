import asyncio
import logging
import os
import uuid
from types import SimpleNamespace
from typing import Any
from unittest.mock import AsyncMock, Mock

import pytest
from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from redis.exceptions import ConnectionError as RedisConnectionError

from anima.api.v1 import ws
from anima.core.logging import configure_logging
from anima.core.security import KeyRing
from anima.services.realtime import user_channel

pytestmark = pytest.mark.asyncio


async def test_subscription_does_not_exhaust_the_command_pool(
    redis: Any, settings: Any, rsa_keys: tuple[bytes, bytes], monkeypatch: Any
) -> None:
    from anima import main

    settings.redis_url = os.environ["TEST_REDIS_URL"]
    settings.redis_max_connections = 1
    settings.database_url = os.environ["TEST_DATABASE_URL"]
    monkeypatch.setattr(main, "get_settings", lambda: settings)
    monkeypatch.setattr(main, "_build_arq_pool", AsyncMock(return_value=None))
    monkeypatch.setattr(
        KeyRing,
        "from_settings",
        lambda cfg: KeyRing(private_key_pem=rsa_keys[0], active_kid=cfg.jwt_key_id),
    )
    app = FastAPI()
    user_id = uuid.uuid4()
    async with main.lifespan(app), app.state.broadcaster.subscribe(user_id) as stream:
        assert await app.state.redis.ping()
        await app.state.redis.publish(user_channel(user_id), "message")
        assert await asyncio.wait_for(anext(stream), 2) == "message"


async def test_socket_closed_even_if_redis_cleanup_fails(settings: Any) -> None:
    redis = AsyncMock()
    redis.mget.return_value = [None]
    redis.zrem.side_effect = RedisConnectionError("offline")
    socket = AsyncMock()
    tokens = Mock()
    tokens.decode.return_value = SimpleNamespace(subject=uuid.uuid4(), device_id=None)
    socket.app.state = SimpleNamespace(
        settings=settings, redis=redis, token_service=tokens, session_factory=Mock()
    )
    socket.accept.side_effect = WebSocketDisconnect()
    await ws.sync_socket(socket, token="test")
    socket.close.assert_awaited_once()


async def test_revoked_socket_cannot_subscribe(
    redis: Any, settings: Any, token_service: Any
) -> None:
    user_id = uuid.uuid4()
    token = token_service.create_access_token(subject=user_id)
    await redis.set(f"jwt:revoked_before:user:{user_id}", "4102444800")
    socket = AsyncMock()
    socket.app.state = SimpleNamespace(
        settings=settings, redis=redis, token_service=token_service, session_factory=Mock()
    )
    await ws.sync_socket(socket, token=token.token)
    socket.accept.assert_not_awaited()
    assert socket.close.await_args.kwargs["code"] == ws.WS_CLOSE_UNAUTHORIZED


async def test_bad_frame_does_not_interrupt_reader() -> None:
    receive = AsyncMock(
        side_effect=[
            {"type": "websocket.connect"},
            {"type": "websocket.receive", "bytes": b"test"},
            {"type": "websocket.receive", "text": "[]"},
            {"type": "websocket.receive", "text": '{"type":"pong"}'},
            {"type": "websocket.disconnect", "code": 1000},
        ]
    )
    socket = WebSocket({"type": "websocket"}, receive, AsyncMock())
    await socket.accept()
    with pytest.raises(WebSocketDisconnect) as closed:
        await ws._read_client(socket)
    assert closed.value.code == 1000


async def test_uvicorn_handshake_logs_never_include_credentials() -> None:
    configure_logging()
    logger = logging.getLogger("uvicorn.error")
    for status in ("[accepted]", "403"):
        record = logger.makeRecord(
            logger.name,
            logging.INFO,
            __file__,
            0,
            '%s - "WebSocket %s" %s',
            ("client", "/ws/sync?since=23&token=fictif", status),
            None,
        )
        assert logger.filter(record)
        assert record.getMessage() == f'client - "WebSocket /ws/sync" {status}'
        assert "fictif" not in str(record.args)


async def test_expired_slot_cannot_evict_its_replacement(redis: Any) -> None:
    key = f"ws:slots:{uuid.uuid4()}"
    assert await ws._claim(redis, key, "old", 1, 90)
    assert not await ws._claim(redis, key, "extra", 1, 90)
    await redis.zadd(key, {"old": 0})
    assert await ws._claim(redis, key, "new", 1, 90)
    assert not await ws._claim(redis, key, "old", 1, 90, renew=True)
    await redis.zrem(key, "old")
    assert await ws._claim(redis, key, "new", 1, 90, renew=True)
    assert await redis.zcard(key) == 1
    assert 0 < await redis.ttl(key) <= 90
