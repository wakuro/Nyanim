import hashlib
import hmac
from typing import Any

import httpx
import pytest

from anima.core.config import Settings
from anima.services.stream_service import StreamPreparationError, StreamService


@pytest.mark.asyncio
async def test_signature_binds_file_and_coordinates(settings: Settings, monkeypatch: Any) -> None:
    settings.streamer_secret = "local-test"
    service = StreamService(settings)
    magnet = "magnet:?xt=urn:btih:" + "a" * 40

    def signed(value: str, expires: str) -> str:
        return hmac.new(b"local-test", f"{value}.{expires}".encode(), hashlib.sha256).hexdigest()

    async def post(_client: Any, _url: str, *, json: Any, headers: Any) -> httpx.Response:
        expires, sig = headers["X-Anima-Signature"].split(".")
        assert sig == signed(f"{magnet}|2|3||0", expires)
        assert json == {
            "magnet": magnet,
            "season": 2,
            "episode": 3,
            "fileIndex": 0,
            "position": 0.4,
        }
        return httpx.Response(200, json={"infoHash": "a" * 40, "fileIndex": 0})

    monkeypatch.setattr(httpx.AsyncClient, "post", post)
    result = await service.prepare(magnet, season=2, episode=3, file_index=0, position=0.4)
    url = httpx.URL(str(result["url"]))
    assert url.path.endswith("/streams/" + "a" * 40 + "/0")
    expires, sig = url.params["token"].split(".")
    assert sig == signed("a" * 40 + "/0", expires)


@pytest.mark.asyncio
async def test_ambiguity_is_preserved(settings: Settings, monkeypatch: Any) -> None:
    choices = [{"index": 1, "name": "Saison/vidéo.mkv", "length": 6000000}]

    async def post(*args: Any, **kwargs: Any) -> httpx.Response:
        return httpx.Response(409, json={"files": choices})

    monkeypatch.setattr(httpx.AsyncClient, "post", post)
    with pytest.raises(StreamPreparationError) as error:
        await StreamService(settings).prepare("magnet:?xt=test")
    assert getattr(error.value, "files", None) == choices
