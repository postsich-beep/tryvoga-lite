from __future__ import annotations

import time

from conftest import (
    CHANGED_AT,
    LAST_MODIFIED,
    FakeClock,
    ScriptedSource,
    alerts,
    oblast_alert,
    raw_alert,
)
from fastapi.testclient import TestClient

from tryvoga_backend.config import Settings
from tryvoga_backend.main import create_app
from tryvoga_backend.source import FetchResult

SETTINGS = Settings(alerts_token=None, poll_interval=10.0, stale_after=30.0, max_age=600.0)


def app_with_data(clock: FakeClock, *items: dict):
    source = ScriptedSource(FetchResult(not_modified=True))
    app = create_app(SETTINGS, source=source, start_poller=False, clock=clock)
    app.state.store.replace(
        alerts(*items),
        now=clock(),
        version=LAST_MODIFIED,
        changed_at=CHANGED_AT,
        disclaimer="Застереження",
    )
    return app


def test_region_status_for_lviv(clock: FakeClock) -> None:
    app = app_with_data(clock, raw_alert(), oblast_alert("22", "Харківська область"))

    with TestClient(app) as client:
        response = client.get("/v1/regions/27")

    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "no-store"
    body = response.json()
    assert body["region"] == {"uid": "27", "title": "Львівська область"}
    assert body["status"] == "partial"
    assert body["alert_level"] == "yellow"
    assert body["alert_types"] == ["air_raid"]
    assert body["started_at"] == "2026-11-24T15:00:00Z"
    assert body["disclaimer"] == "Застереження"
    assert body["source"] == {
        "name": "alerts.in.ua",
        "url": "https://alerts.in.ua",
        "checked_at": "2026-11-24T15:30:00Z",
        "changed_at": "2026-11-24T15:30:00Z",
        "stale": False,
    }
    (alert,) = body["alerts"]
    assert alert["location_title"] == "Львівський район"
    assert alert["location_type"] == "raion"
    assert alert["threats"] == [
        {
            "threat_type": "drones",
            "level": "yellow",
            "started_at": "2026-11-24T15:00:00Z",
            "source_message": "Дронова загроза (жовтий рівень)",
        }
    ]


def test_region_without_alerts(clock: FakeClock) -> None:
    app = app_with_data(clock, oblast_alert("22", "Харківська область"))

    with TestClient(app) as client:
        body = client.get("/v1/regions/27").json()

    assert body["status"] == "none"
    assert body["alerts"] == []
    assert body["alert_level"] is None


def test_stale_data_is_flagged(clock: FakeClock) -> None:
    app = app_with_data(clock, raw_alert())
    clock.advance(45)

    with TestClient(app) as client:
        body = client.get("/v1/regions/27").json()
        health = client.get("/health").json()

    assert body["source"]["stale"] is True
    assert health["status"] == "stale"


def test_too_old_data_is_not_served(clock: FakeClock) -> None:
    app = app_with_data(clock, raw_alert())
    clock.advance(601)

    with TestClient(app) as client:
        response = client.get("/v1/regions/27")

    assert response.status_code == 503
    assert response.headers["Retry-After"] == "10"
    assert response.json()["detail"]["code"] == "too_old"


def test_no_data_before_first_fetch(clock: FakeClock) -> None:
    app = create_app(SETTINGS, source=ScriptedSource(), start_poller=False, clock=clock)

    with TestClient(app) as client:
        response = client.get("/v1/regions/27")
        health = client.get("/health")

    assert response.status_code == 503
    assert response.json()["detail"]["code"] == "no_data"
    assert health.status_code == 200
    assert health.json()["status"] == "no_data"


def test_unknown_region_is_404(clock: FakeClock) -> None:
    app = app_with_data(clock, raw_alert())

    with TestClient(app) as client:
        response = client.get("/v1/regions/999")

    assert response.status_code == 404
    assert response.json()["detail"]["code"] == "unknown_region"


def test_region_missing_in_source_is_404_not_all_clear(clock: FakeClock) -> None:
    source = ScriptedSource(FetchResult(not_modified=True))
    app = create_app(SETTINGS, source=source, start_poller=False, clock=clock)
    app.state.store.replace(alerts(raw_alert()), now=clock(), uncovered=frozenset({"30"}))

    with TestClient(app) as client:
        response = client.get("/v1/regions/30")
        channels = client.get("/v1/regions/30/channels")

    assert response.status_code == 404
    assert response.json()["detail"]["code"] == "region_not_covered"
    assert channels.status_code == 200


def test_chosen_source_without_token_reports_not_configured(clock: FakeClock) -> None:
    app = create_app(Settings(source="alerts_in_ua"), clock=clock)

    with TestClient(app) as client:
        response = client.get("/v1/regions/27")
        health = client.get("/health").json()

    assert response.status_code == 503
    assert response.json()["detail"]["code"] == "not_configured"
    assert health == {
        "status": "not_configured",
        "source": None,
        "checked_at": None,
        "last_error": None,
    }


def test_poller_starts_with_app_and_closes_source(clock: FakeClock) -> None:
    fresh = FetchResult(
        not_modified=False,
        alerts=alerts(oblast_alert(alert_level="red")),
        version=LAST_MODIFIED,
        changed_at=CHANGED_AT,
    )
    source = ScriptedSource(fresh)
    app = create_app(SETTINGS, source=source, clock=clock)

    with TestClient(app) as client:
        deadline = time.monotonic() + 5
        response = client.get("/v1/regions/27")
        while response.status_code != 200 and time.monotonic() < deadline:
            time.sleep(0.02)
            response = client.get("/v1/regions/27")

    assert response.status_code == 200
    assert response.json()["status"] == "active"
    assert response.json()["alert_level"] == "red"
    assert source.closed is True
