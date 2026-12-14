import asyncio
from collections.abc import AsyncIterator
from pathlib import Path
from typing import Any

import httpx
import pytest

from anima.services.media_store import MediaStore, MediaStoreError


@pytest.mark.parametrize("status", [200, 302])
async def test_no_decoding_or_redirect_body(tmp_path: Path, status: int) -> None:
    class Unreadable(httpx.AsyncByteStream):
        async def __aiter__(self) -> AsyncIterator[bytes]:
            pytest.fail("lecture inattendue du corps")
            yield b""

    requests = []

    def respond(request: httpx.Request) -> httpx.Response:
        requests.append(request)
        if request.url.path == "/cdn":
            return httpx.Response(200, headers={"content-type": "image/png"}, content=b"png")
        return httpx.Response(
            status,
            headers={"location": "/cdn", "content-type": "image/png", "content-encoding": "gzip"},
            stream=Unreadable(),
        )

    store = MediaStore(tmp_path, base_url="/media", tmdb_image_url="https://test.invalid")
    async with httpx.AsyncClient(
        transport=httpx.MockTransport(respond), follow_redirects=True
    ) as client:
        if status == 200:
            with pytest.raises(MediaStoreError, match="Encodage"):
                await store.fetch("/cat.png", client=client)
        else:
            assert (await store.fetch("/cat.png", client=client)).endswith(".png")
    assert all(r.headers["accept-encoding"] == "identity" for r in requests)


@pytest.mark.asyncio
async def test_download_stops_at_limit_without_exposing_a_partial_file(
    tmp_path: Path, monkeypatch: Any
) -> None:
    monkeypatch.setattr("anima.services.media_store._MAX_BYTES", 10)

    class Oversized(httpx.AsyncByteStream):
        async def __aiter__(self) -> AsyncIterator[bytes]:
            yield b"12345678"
            yield b"12345678"
            pytest.fail("lecture après dépassement")

    def respond(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, headers={"Content-Type": "image/png"}, stream=Oversized())

    store = MediaStore(tmp_path, base_url="/media", tmdb_image_url="https://test.invalid")
    async with httpx.AsyncClient(transport=httpx.MockTransport(respond)) as client:
        with pytest.raises(MediaStoreError, match="volumineuse"):
            await store.fetch("/image.png", client=client)
    assert not await asyncio.to_thread(lambda: list(tmp_path.iterdir()))


@pytest.mark.asyncio
async def test_concurrent_publication(tmp_path: Path) -> None:
    store = MediaStore(tmp_path, base_url="/media", tmdb_image_url="https://test.invalid")

    def respond(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, headers={"content-type": "image/png"}, content=b"png")

    async with httpx.AsyncClient(transport=httpx.MockTransport(respond)) as client:
        results = await asyncio.gather(*(store.fetch("/cat.png", client=client) for _ in range(5)))
    assert len(set(results)) == 1
    assert await asyncio.to_thread(lambda: [p.read_bytes() for p in tmp_path.iterdir()]) == [b"png"]
