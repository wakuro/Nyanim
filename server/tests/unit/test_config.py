from pathlib import Path

import pytest

from anima.core.config import Settings


@pytest.mark.parametrize(
    ("raw", "expected"),
    [
        (" Nyaa.si , , www.nyaa.si ", ["nyaa.si", "www.nyaa.si"]),
        ('["nyaa.si", "www.nyaa.si"]', ["nyaa.si", "www.nyaa.si"]),
        ('"nyaa.si,www.nyaa.si"', ["nyaa.si", "www.nyaa.si"]),
        ("", []),
        ("[]", []),
    ],
)
@pytest.mark.parametrize("source", ["env", "dotenv"])
def test_feed_allowed_hosts(
    raw: str, expected: list[str], source: str, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    monkeypatch.delenv("FEED_ALLOWED_HOSTS", raising=False)
    dotenv = tmp_path / ".env"
    if source == "env":
        monkeypatch.setenv("FEED_ALLOWED_HOSTS", raw)
    else:
        dotenv.write_text(f"FEED_ALLOWED_HOSTS='{raw}'\n", encoding="utf-8")

    assert Settings(_env_file=dotenv).feed_allowed_hosts == expected
