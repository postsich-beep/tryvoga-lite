"""Одноразова перевірка живого API alerts.in.ua.

Запуск: ``python -m tryvoga_backend.check [uid]`` (без аргументу — Львівська область).

Робить один запит, друкує статус регіону й завершується. Токен береться зі змінної
оточення ALERTS_IN_UA_TOKEN і ніде не друкується.
"""

from __future__ import annotations

import asyncio
import sys
from collections.abc import Callable
from datetime import UTC, datetime, tzinfo
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from .config import Settings
from .poller import utcnow
from .regions import LVIV_OBLAST, OBLASTS
from .source import (
    AlertsInUaSource,
    AlertSource,
    SourceAuthError,
    SourceError,
    SourceForbidden,
    SourceRateLimited,
)
from .store import AlertStore

EXIT_OK = 0
EXIT_NO_TOKEN = 2
EXIT_AUTH = 3
EXIT_FORBIDDEN = 4
EXIT_RATE_LIMITED = 5
EXIT_UNAVAILABLE = 6
EXIT_UNKNOWN_REGION = 7

STATUS_TEXT = {
    "none": "тривог немає",
    "partial": "тривога в частині регіону",
    "active": "тривога в усьому регіоні",
}


def _kyiv_zone() -> tzinfo:
    try:
        return ZoneInfo("Europe/Kyiv")
    except ZoneInfoNotFoundError:
        return UTC


def _format_time(moment: datetime | None, zone: tzinfo) -> str:
    if moment is None:
        return "час невідомий"
    return moment.astimezone(zone).strftime("%d.%m.%Y %H:%M %Z")


async def run_check(
    settings: Settings,
    uid: str,
    *,
    source: AlertSource | None = None,
    out: Callable[[str], None] = print,
    clock: Callable[[], datetime] = utcnow,
) -> int:
    """Перевіряє з'єднання з джерелом. Повертає код завершення."""
    title = OBLASTS.get(uid)
    if title is None:
        out(f"Невідомий регіон: {uid}")
        return EXIT_UNKNOWN_REGION

    if source is None:
        if not settings.alerts_token:
            out("ALERTS_IN_UA_TOKEN не задано. Додайте токен у секрети репозиторію.")
            return EXIT_NO_TOKEN
        source = AlertsInUaSource(
            settings.alerts_token,
            settings.alerts_base_url,
            timeout=settings.request_timeout,
        )

    try:
        result = await source.fetch(None)
    except SourceAuthError:
        out("Токен не прийнято (HTTP 401). Перевірте, чи його скопійовано повністю.")
        return EXIT_AUTH
    except SourceForbidden:
        out(
            "Доступ заборонено (HTTP 403): IP-адресу заблоковано "
            "або API недоступне в країні цього сервера."
        )
        return EXIT_FORBIDDEN
    except SourceRateLimited:
        out("Перевищено ліміт запитів (HTTP 429). Повторіть через кілька хвилин.")
        return EXIT_RATE_LIMITED
    except SourceError as exc:
        out(f"Джерело недоступне: {exc}")
        return EXIT_UNAVAILABLE
    finally:
        await source.aclose()

    now = clock()
    store = AlertStore(
        source_name=source.name,
        source_url=source.url,
        stale_after=settings.stale_after,
        max_age=settings.max_age,
    )
    store.replace(
        result.alerts,
        now=now,
        last_modified=result.last_modified,
        disclaimer=result.disclaimer,
    )
    status = store.region_status(uid, now)
    zone = _kyiv_zone()

    out(f"З'єднання з {source.name}: успішно")
    out(f"Чинних тривог в Україні: {len(result.alerts)}")
    level = f", рівень {status.alert_level}" if status.alert_level else ""
    out(f"{title}: {STATUS_TEXT[status.status]}{level}")
    for alert in status.alerts:
        place = alert.location_title or "локацію не вказано"
        out(f"  - {place}: {alert.alert_type}, з {_format_time(alert.started_at, zone)}")
    for threat in status.summary.threats:
        threat_level = f" ({threat.level})" if threat.level else ""
        out(f"  загроза: {threat.label}{threat_level}")
    if status.source.changed_at is not None:
        out(f"Дані джерела змінено: {_format_time(status.source.changed_at, zone)}")
    return EXIT_OK


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    uid = args[0] if args else LVIV_OBLAST
    return asyncio.run(run_check(Settings.from_env(), uid))


if __name__ == "__main__":
    raise SystemExit(main())
