from __future__ import annotations

from conftest import CHANGED_AT, LAST_MODIFIED, FakeClock, ScriptedSource, alerts, raw_alert
from fastapi.testclient import TestClient

from tryvoga_backend.config import Settings
from tryvoga_backend.main import create_app
from tryvoga_backend.source import FetchResult

# Джерело без токена: сервер запускається, але назовні не звертається.
SETTINGS = Settings(source="alerts_in_ua")


def app_with_data(clock: FakeClock, *items: dict):
    source = ScriptedSource(FetchResult(not_modified=True))
    app = create_app(SETTINGS, source=source, start_poller=False, clock=clock)
    app.state.store.replace(
        alerts(*items), now=clock(), version=LAST_MODIFIED, changed_at=CHANGED_AT, disclaimer=None
    )
    return app


def test_region_response_contains_summary(clock: FakeClock) -> None:
    app = app_with_data(clock, raw_alert(notes="За повідомленням голови ОВА"))

    with TestClient(app) as client:
        body = client.get("/v1/regions/27").json()

    assert body["summary"] == {
        "threats": [
            {
                "threat_type": "drones",
                "label": "Безпілотники",
                "level": "yellow",
                "started_at": "2026-11-24T15:00:00Z",
                "locations": ["Львівський район"],
                "source_messages": ["Дронова загроза (жовтий рівень)"],
            }
        ],
        "locations": ["Львівський район"],
        "notes": ["За повідомленням голови ОВА"],
    }


def test_summary_is_empty_when_region_is_calm(clock: FakeClock) -> None:
    app = app_with_data(clock)

    with TestClient(app) as client:
        body = client.get("/v1/regions/27").json()

    assert body["status"] == "none"
    assert body["summary"] == {"threats": [], "locations": [], "notes": []}


def test_air_defense_details_never_leave_the_server(clock: FakeClock) -> None:
    alert = raw_alert(
        notes="Працює ППО",
        threats=[
            {"threat_type": "air_defense", "level": "red", "source_message": "Робота ППО"},
            {"threat_type": "drones", "level": "red", "source_message": "По БпЛА працює ППО"},
        ],
    )
    app = app_with_data(clock, alert)

    with TestClient(app) as client:
        response = client.get("/v1/regions/27")

    assert response.status_code == 200
    assert "ППО" not in response.text
    assert "air_defense" not in response.text
    body = response.json()
    # Сама тривога та інша загроза лишаються: приховується лише згадка про ППО.
    assert body["status"] == "partial"
    assert [t["threat_type"] for t in body["alerts"][0]["threats"]] == ["drones"]
    assert body["alerts"][0]["notes"] is None
    assert [t["threat_type"] for t in body["summary"]["threats"]] == ["drones"]


def test_channels_for_lviv(clock: FakeClock) -> None:
    app = create_app(SETTINGS, clock=clock)

    with TestClient(app) as client:
        response = client.get("/v1/regions/27/channels")

    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "public, max-age=3600"
    body = response.json()
    assert body["region"] == {"uid": "27", "title": "Львівська область"}
    assert body["channels"][0] == {
        "id": "lvivych_news",
        "title": "Львівич | Новини",
        "description": "Новини Львова й області",
        "kind": "unofficial",
        "scope": "region",
        "default_enabled": True,
        "url": "https://t.me/lvivych_news",
        "preview_url": "https://t.me/s/lvivych_news",
    }
    assert "vanek_nikolaev" in [c["id"] for c in body["channels"]]
    assert all(c["kind"] == "unofficial" for c in body["channels"])


def test_channels_work_without_token_or_data(clock: FakeClock) -> None:
    app = create_app(SETTINGS, clock=clock)

    with TestClient(app) as client:
        status = client.get("/v1/regions/27")
        channels = client.get("/v1/regions/27/channels")

    assert status.status_code == 503
    assert channels.status_code == 200


def test_channels_for_unknown_region_is_404(clock: FakeClock) -> None:
    app = create_app(SETTINGS, clock=clock)

    with TestClient(app) as client:
        response = client.get("/v1/regions/999/channels")

    assert response.status_code == 404
    assert response.json()["detail"]["code"] == "unknown_region"
