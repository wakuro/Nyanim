"""Journalisation structurée (structlog), JSON en production."""

from __future__ import annotations

import logging
import re
import sys
from contextvars import ContextVar
from typing import Any

import structlog

request_id_var: ContextVar[str | None] = ContextVar("request_id", default=None)
user_id_var: ContextVar[str | None] = ContextVar("user_id", default=None)

_SYNC_QUERY = re.compile(r"""(/ws/sync)\?[^\s"']*""")


def _strip_sync_query(record: logging.LogRecord) -> bool:
    # Uvicorn journalise la négociation WebSocket dans « error », même au
    # niveau INFO et même lorsque le journal d'accès HTTP est désactivé.
    message = record.getMessage()
    if "/ws/sync?" in message:
        record.msg = _SYNC_QUERY.sub(r"\1", message)
        record.args = ()
    return True


def _inject_context(_logger: object, _method: str, event_dict: dict[str, Any]) -> dict[str, Any]:
    if rid := request_id_var.get():
        event_dict.setdefault("request_id", rid)
    if uid := user_id_var.get():
        event_dict.setdefault("user_id", uid)
    return event_dict


def configure_logging(*, level: str = "INFO", json_output: bool = True) -> None:
    processors: list[Any] = [
        structlog.contextvars.merge_contextvars,
        _inject_context,
        structlog.stdlib.add_log_level,
        structlog.processors.TimeStamper(fmt="iso", utc=True),
        structlog.processors.StackInfoRenderer(),
        structlog.processors.format_exc_info,
    ]
    processors.append(
        structlog.processors.JSONRenderer()
        if json_output
        else structlog.dev.ConsoleRenderer(colors=True)
    )

    structlog.configure(
        processors=processors,
        wrapper_class=structlog.make_filtering_bound_logger(logging.getLevelName(level.upper())),
        logger_factory=structlog.PrintLoggerFactory(file=sys.stdout),
        cache_logger_on_first_use=True,
    )
    logging.basicConfig(level=level.upper(), stream=sys.stdout, format="%(message)s")
    logging.getLogger("uvicorn.error").addFilter(_strip_sync_query)
    for noisy in ("uvicorn.access", "sqlalchemy.engine.Engine"):
        logging.getLogger(noisy).setLevel(logging.WARNING)


def get_logger(name: str) -> structlog.stdlib.BoundLogger:
    # PrintLoggerFactory n'expose pas .name : add_logger_name crashait sur le
    # premier log (AttributeError: 'PrintLogger' object has no attribute
    # 'name'). On binde le nom à la création à la place.
    return structlog.get_logger().bind(logger=name)  # type: ignore[no-any-return]
