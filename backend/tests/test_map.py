"""Дані для карти України: стан усіх областей і локації з тривогою."""

from __future__ import annotations

from datetime import UTC, datetime

import pytest
from conftest import FakeClock, ScriptedSource, alerts, load_fixture, oblast_alert, raw_alert
from fastapi.testclient import TestClient

from tryvoga_backend.config import Settings
from tryvoga_backend.main import create_app
from tryvoga_backend.regions import OBLASTS
from tryvoga_backend.source import FetchResult
from tryvoga_backend.store import AlertStore, NoData
from tryvoga_backend.ukrainealarm import RegionTree, parse_active_alerts

NOW = datetime(2026, 11, 24, 17, 43, 30, tzinfo=UTC)
TREE = RegionTree.parse(load_fixture("ukrainealarm/regions.json"))


def make_store() -> AlertStore:
    return AlertStore(
        source_name="Повітряна тривога", source_url="", stale_after=30.0, max_age=600.0
    )


def real_store() -> AlertStore:
    parsed, _ = parse_active_alerts(load_fixture("ukrainealarm/alerts.json"), TREE)
    store = make_store()
    store.replace(parsed, now=NOW, uncovered=TREE.uncovered, districts=TREE.districts)
    return store


def test_every_oblast_is_listed_once() -> None:
    result = real_store().map_status(NOW)

    assert [o.uid for o in result.oblasts] == list(OBLASTS)
    assert {o.uid: o.title for o in result.oblasts} == OBLASTS


def test_oblast_statuses_match_region_endpoint() -> None:
    store = real_store()
    result = store.map_status(NOW)

    for oblast in result.oblasts:
        if not oblast.covered:
            continue
        region = store.region_status(oblast.uid, NOW)
        assert (oblast.status, oblast.alert_level, oblast.started_at) == (
            region.status,
            region.alert_level,
            region.started_at,
        )

    by_uid = {o.uid: o for o in result.oblasts}
    assert (by_uid["27"].status, by_uid["27"].alert_level) == ("none", None)
    assert (by_uid["14"].status, by_uid["14"].alert_level) == ("partial", "yellow")
    assert (by_uid["28"].status, by_uid["28"].alert_level) == ("active", "red")


def test_region_missing_in_source_is_marked_unknown() -> None:
    sevastopol = next(o for o in real_store().map_status(NOW).oblasts if o.uid == "30")

    assert sevastopol.covered is False
    assert sevastopol.status is None
    assert sevastopol.alert_level is None


def test_areas_list_each_alerted_location_once() -> None:
    areas = real_store().map_status(NOW).areas

    # 48 тривог у 44 локаціях: у чотирьох громадах по дві тривоги різного типу.
    assert len(areas) == 44
    assert len({a.uid for a in areas}) == 44
    assert all(a.oblast_uid in OBLASTS for a in areas)


def test_area_details() -> None:
    areas = {a.uid: a for a in real_store().map_status(NOW).areas}

    district = areas["74"]
    assert (district.title, district.type, district.oblast_uid) == (
        "Вишгородський район",
        "raion",
        "14",
    )
    assert (district.alert_level, district.alert_types) == ("yellow", ["air_raid"])
    assert district.started_at == datetime(2026, 11, 24, 16, 53, 38, 871019, tzinfo=UTC)

    assert (areas["1293"].type, areas["1293"].oblast_uid) == ("city", "22")
    assert (areas["29"].type, areas["29"].oblast_uid) == ("oblast", "29")
    assert (areas["16"].type, areas["16"].alert_level) == ("oblast", "red")

    community = areas["1313"]
    assert community.title == "Вовчанська територіальна громада"
    assert community.raion == "Чугуївський район"
    assert community.alert_types == ["artillery_shelling", "urban_fights"]
    # Початок — найдавніша з тривог цієї локації.
    assert community.started_at == datetime(2024, 5, 20, 9, 31, 37, tzinfo=UTC)


def test_alert_without_known_oblast_is_not_placed_on_map() -> None:
    payload = [
        {
            "regionId": "88888",
            "regionName": "Новий район",
            "regionType": "District",
            "activeAlerts": [
                {"regionId": "88888", "regionType": "District", "type": "AIR", "lastUpdate": None}
            ],
        }
    ]
    parsed, unknown = parse_active_alerts(payload, TREE)
    store = make_store()
    store.replace(parsed, now=NOW)

    assert unknown == frozenset({"88888"})
    assert store.map_status(NOW).areas == []


def test_alerts_in_ua_format_is_supported(clock: FakeClock) -> None:
    store = make_store()
    store.replace(
        alerts(
            raw_alert(),
            oblast_alert("22", "Харківська область", alert_level="red"),
            # Джерело назвало область, але не дало її ідентифікатора.
            raw_alert(
                location_uid="555", location_title="Стрийський район", location_oblast_uid=None
            ),
        ),
        now=clock(),
    )

    result = store.map_status(clock())

    areas = {a.uid: a for a in result.areas}
    assert (areas["777"].type, areas["777"].oblast_uid) == ("raion", "27")
    assert (areas["22"].type, areas["22"].oblast_uid) == ("oblast", "22")
    assert areas["555"].oblast_uid == "27"
    by_uid = {o.uid: o for o in result.oblasts}
    assert (by_uid["27"].status, by_uid["22"].status) == ("partial", "active")
    assert all(o.covered for o in result.oblasts)


def test_map_follows_freshness_rules(clock: FakeClock) -> None:
    store = make_store()
    with pytest.raises(NoData) as exc:
        store.map_status(clock())
    assert exc.value.code == "no_data"

    store.replace(alerts(raw_alert()), now=clock())
    clock.advance(45)
    assert store.map_status(clock()).source.stale is True

    clock.advance(600)
    with pytest.raises(NoData) as exc:
        store.map_status(clock())
    assert exc.value.code == "too_old"


def test_map_endpoint(clock: FakeClock) -> None:
    source = ScriptedSource(FetchResult(not_modified=True))
    app = create_app(Settings(), source=source, start_poller=False, clock=clock)

    with TestClient(app) as client:
        empty = client.get("/v1/map")
        app.state.store.replace(alerts(raw_alert()), now=clock(), uncovered=frozenset({"30"}))
        response = client.get("/v1/map")

    assert empty.status_code == 503
    assert empty.json()["detail"]["code"] == "no_data"
    assert empty.headers["Retry-After"] == "10"

    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "no-store"
    body = response.json()
    assert len(body["oblasts"]) == 27
    assert body["oblasts"][0] == {
        "uid": "3",
        "title": "Хмельницька область",
        "covered": True,
        "status": "none",
        "alert_level": None,
        "started_at": None,
    }
    assert body["areas"] == [
        {
            "uid": "777",
            "title": "Львівський район",
            "type": "raion",
            "oblast_uid": "27",
            "raion": "Львівський район",
            "alert_level": "yellow",
            "alert_types": ["air_raid"],
            "started_at": "2026-11-24T15:00:00Z",
        }
    ]
    assert body["source"]["name"] == "alerts.in.ua"
    sevastopol = next(o for o in body["oblasts"] if o["uid"] == "30")
    assert sevastopol["covered"] is False
    assert sevastopol["status"] is None
