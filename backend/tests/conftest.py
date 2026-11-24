"""Спільні помічники тестів. Тести не звертаються до мережі."""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest

from tryvoga_backend.models import Alert, parse_alerts
from tryvoga_backend.source import FetchResult, SourceError

LAST_MODIFIED = "Tue, 24 Nov 2026 15:30:00 GMT"
CHANGED_AT = datetime(2026, 11, 24, 15, 30, tzinfo=UTC)
FIXTURES = Path(__file__).parent / "fixtures"


def load_fixture(name: str) -> Any:
    """Справжня відповідь джерела з теки tests/fixtures."""
    return json.loads((FIXTURES / name).read_text(encoding="utf-8"))


def raw_alert(**overrides: Any) -> dict[str, Any]:
    """Запис тривоги у форматі API: районна тривога у Львівській області."""
    alert: dict[str, Any] = {
        "id": 10,
        "location_title": "Львівський район",
        "location_type": "raion",
        "started_at": "2026-11-24T15:00:00.000Z",
        "finished_at": None,
        "updated_at": "2026-11-24T15:00:05.000Z",
        "alert_type": "air_raid",
        "location_uid": "777",
        "location_oblast": "Львівська область",
        "location_oblast_uid": "27",
        "location_raion": "Львівський район",
        "notes": None,
        "alert_level": "yellow",
        "threats": [
            {
                "threat_type": "drones",
                "level": "yellow",
                "started_at": "2026-11-24T15:00:00.000Z",
                "source_message": "Дронова загроза (жовтий рівень)",
            }
        ],
    }
    alert.update(overrides)
    return alert


def oblast_alert(uid: str = "27", title: str = "Львівська область", **overrides: Any) -> dict:
    return raw_alert(
        location_title=title,
        location_type="oblast",
        location_uid=uid,
        location_oblast=title,
        location_oblast_uid=uid,
        location_raion=None,
        **overrides,
    )


def alerts(*items: dict[str, Any]) -> tuple[Alert, ...]:
    return parse_alerts({"alerts": list(items)})


class FakeClock:
    def __init__(self) -> None:
        self.now = datetime(2026, 11, 24, 15, 30, tzinfo=UTC)

    def __call__(self) -> datetime:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += timedelta(seconds=seconds)


class ScriptedSource:
    """Джерело, яке по черзі віддає заготовлені результати або помилки."""

    name = "alerts.in.ua"
    url = "https://alerts.in.ua"

    def __init__(self, *steps: FetchResult | Exception) -> None:
        self._steps = list(steps)
        self.requests: list[str | None] = []
        self.closed = False

    async def fetch(self, version: str | None) -> FetchResult:
        self.requests.append(version)
        if not self._steps:
            raise SourceError("сценарій вичерпано")
        step = self._steps.pop(0) if len(self._steps) > 1 else self._steps[0]
        if isinstance(step, Exception):
            raise step
        return step

    async def aclose(self) -> None:
        self.closed = True


@pytest.fixture
def clock() -> FakeClock:
    return FakeClock()
