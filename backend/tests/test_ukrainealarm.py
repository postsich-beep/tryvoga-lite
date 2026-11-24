"""Джерело у форматі офіційного API «Повітряна тривога».

Дерево регіонів і список тривог — справжні відповіді API (tests/fixtures/ukrainealarm),
тож числа в цих тестах описують стан на 24 листопада 2026 року, 17:43 UTC.
"""

from __future__ import annotations

import asyncio
import time
from collections.abc import Callable
from datetime import UTC, datetime
from typing import Any

import httpx2
import pytest
from conftest import load_fixture
from fastapi.testclient import TestClient

from tryvoga_backend.config import Settings
from tryvoga_backend.main import create_app
from tryvoga_backend.regions import OBLASTS
from tryvoga_backend.source import (
    SourceAuthError,
    SourceForbidden,
    SourceRateLimited,
    SourceUnavailable,
)
from tryvoga_backend.store import AlertStore, RegionNotCovered
from tryvoga_backend.ukrainealarm import (
    FULL_REFRESH,
    REGIONS_RETRY,
    REGIONS_TTL,
    RegionTree,
    UkraineAlarmSource,
    parse_active_alerts,
)

BASE_URL = "https://siren.pp.ua/api/v3"
KEY = "secret-key-123"
INDEX = 639311389861183228
NOW = datetime(2026, 11, 24, 17, 43, 30, tzinfo=UTC)

REGIONS = load_fixture("ukrainealarm/regions.json")
ALERTS = load_fixture("ukrainealarm/alerts.json")
TREE = RegionTree.parse(REGIONS)


# --- дерево регіонів -----------------------------------------------------------------


def test_real_tree_is_parsed_completely() -> None:
    assert len(TREE) == 1605  # 28 регіонів верхнього рівня, 122 райони, 1455 громад
    assert TREE.unknown_states == ()


def test_district_and_community_resolve_to_oblast() -> None:
    oblast = TREE.get("27")
    district = TREE.get("90")
    community = TREE.get("826")

    assert (oblast.uid, oblast.title, oblast.kind) == ("27", "Львівська область", "oblast")
    assert (district.title, district.kind, district.oblast_uid) == (
        "Львівський район",
        "raion",
        "27",
    )
    assert district.raion == "Львівський район"
    assert (community.title, community.kind) == ("Белзька територіальна громада", "hromada")
    assert (community.oblast_uid, community.oblast_title) == ("27", "Львівська область")
    assert community.raion == "Шептицький район"


def test_lviv_oblast_has_seven_districts() -> None:
    titles = sorted(TREE.get(uid).title for uid in TREE.districts["27"])

    assert titles == [
        "Дрогобицький район",
        "Золочівський район",
        "Львівський район",
        "Самбірський район",
        "Стрийський район",
        "Шептицький район",
        "Яворівський район",
    ]


def test_kyiv_is_city_without_districts() -> None:
    kyiv = TREE.get("31")

    assert (kyiv.uid, kyiv.kind, kyiv.oblast_uid) == ("31", "city", "31")
    assert "31" not in TREE.districts


def test_crimea_gets_server_identifier() -> None:
    crimea = TREE.get("9999")

    assert (crimea.uid, crimea.oblast_uid) == ("29", "29")
    assert crimea.title == OBLASTS["29"]


def test_separately_listed_cities_belong_to_their_oblasts() -> None:
    kharkiv = TREE.get("1293")
    zaporizhzhia = TREE.get("564")

    assert (kharkiv.kind, kharkiv.oblast_uid, kharkiv.oblast_title) == (
        "city",
        "22",
        "Харківська область",
    )
    assert (zaporizhzhia.kind, zaporizhzhia.oblast_uid) == ("city", "12")


def test_test_region_is_ignored() -> None:
    assert TREE.get("0") is None
    assert TREE.is_ignored("0") is True


def test_sevastopol_is_reported_as_not_covered() -> None:
    assert TREE.uncovered == frozenset({"30"})


def test_every_region_of_the_tree_is_attached_to_known_oblast() -> None:
    def walk(node: dict[str, Any]) -> list[str]:
        ids = [node["regionId"]]
        for child in node.get("regionChildIds") or []:
            ids.extend(walk(child))
        return ids

    ids = [rid for state in REGIONS["states"] for rid in walk(state) if rid != "0"]

    assert len(ids) == 1605
    assert all(TREE.get(rid).oblast_uid in OBLASTS for rid in ids)


@pytest.mark.parametrize(
    "payload",
    [
        None,
        [],
        {"message": "error"},
        {"states": "текст"},
        {"states": ["не об'єкт"]},
        {"states": [{"regionName": "Без ідентифікатора", "regionType": "State"}]},
        {"states": [{"regionId": "27", "regionName": "Львівська область", "regionChildIds": 5}]},
        # Формат правильний, але це явно не вся Україна.
        {"states": [{"regionId": "27", "regionName": "Львівська область", "regionType": "State"}]},
    ],
)
def test_broken_tree_is_an_error(payload: Any) -> None:
    with pytest.raises(ValueError):
        RegionTree.parse(payload)


def test_unknown_top_level_region_is_remembered() -> None:
    payload = {
        "states": [
            *REGIONS["states"],
            {"regionId": "7777", "regionName": "Нове місто", "regionType": "State"},
        ]
    }

    tree = RegionTree.parse(payload)

    assert tree.unknown_states == ("Нове місто",)
    assert tree.get("7777").oblast_uid is None


# --- список тривог -------------------------------------------------------------------


def store_with(alerts: tuple, tree: RegionTree = TREE) -> AlertStore:
    store = AlertStore(
        source_name="Повітряна тривога", source_url="", stale_after=30.0, max_age=600.0
    )
    store.replace(alerts, now=NOW, uncovered=tree.uncovered, districts=tree.districts)
    return store


def real_store() -> AlertStore:
    alerts, unknown = parse_active_alerts(ALERTS, TREE)
    assert unknown == frozenset()
    return store_with(alerts)


def test_real_alerts_are_parsed_without_duplicates() -> None:
    alerts, unknown = parse_active_alerts(ALERTS, TREE)

    # У відповіді 50 записів тривог: дві районні повторено в записах громад.
    assert len(alerts) == 48
    assert len({(a.location_uid, a.alert_type) for a in alerts}) == 48
    assert unknown == frozenset()
    assert {a.alert_type for a in alerts} == {"air_raid", "artillery_shelling", "urban_fights"}
    assert {a.alert_level for a in alerts} == {"red", "yellow"}
    assert all(a.started_at is not None and a.location_oblast_uid in OBLASTS for a in alerts)


def test_real_snapshot_statuses_by_oblast() -> None:
    store = real_store()

    statuses = {}
    for uid in OBLASTS:
        try:
            statuses[uid] = store.region_status(uid, NOW).status
        except RegionNotCovered:
            statuses[uid] = "not_covered"

    assert {uid for uid, s in statuses.items() if s == "active"} == {"12", "16", "22", "28", "29"}
    assert {uid for uid, s in statuses.items() if s == "partial"} == {"9", "10", "14", "18", "25"}
    assert {uid for uid, s in statuses.items() if s == "not_covered"} == {"30"}
    assert statuses["27"] == "none"
    assert statuses["31"] == "none"


def test_quiet_lviv_oblast() -> None:
    status = real_store().region_status("27", NOW)

    assert status.status == "none"
    assert status.alerts == []
    assert status.alert_level is None
    assert status.started_at is None


def test_alert_in_some_districts_is_partial() -> None:
    status = real_store().region_status("14", NOW)

    assert status.status == "partial"
    assert status.alert_level == "yellow"
    assert status.alert_types == ["air_raid"]
    assert status.summary.locations == [
        "Вишгородський район",
        "Бучанський район",
        "Білоцерківський район",
        "Фастівський район",
    ]
    # Найдавніша з чинних тривог: Вишгородський район.
    assert status.started_at == datetime(2026, 11, 24, 16, 53, 38, 871019, tzinfo=UTC)
    first = status.alerts[0]
    assert (first.location_uid, first.location_type) == ("74", "raion")
    assert first.location_raion == "Вишгородський район"
    assert first.threats == []


def test_alert_in_every_district_means_whole_oblast() -> None:
    status = real_store().region_status("28", NOW)

    # Окремої тривоги на всю Донецьку область немає, але вона є в усіх 8 районах.
    assert status.status == "active"
    assert status.alert_level == "red"
    assert len(status.alerts) == 8
    assert {a.location_type for a in status.alerts} == {"raion"}
    # Відколи охоплено всю область: момент, коли приєднався останній район.
    assert status.started_at == datetime(2026, 11, 24, 5, 11, 10, 938167, tzinfo=UTC)


def test_oblast_level_alert_is_active() -> None:
    status = real_store().region_status("16", NOW)

    assert status.status == "active"
    assert status.alert_level == "red"
    (alert,) = status.alerts
    assert (alert.location_uid, alert.location_type) == ("16", "oblast")
    # Позначка рівня (1 листопада, 22:11) давніша за позначку оновлення (2 листопада, 02:06).
    assert alert.started_at == datetime(2026, 11, 1, 22, 11, 31, 582527, tzinfo=UTC)
    assert alert.updated_at == datetime(2026, 11, 2, 2, 6, 27, 934655, tzinfo=UTC)


def test_city_listed_separately_is_shown_inside_its_oblast() -> None:
    status = real_store().region_status("22", NOW)

    assert status.status == "active"
    assert status.alert_types == ["air_raid", "artillery_shelling", "urban_fights"]
    city = next(a for a in status.alerts if a.location_uid == "1293")
    assert city.location_type == "city"
    assert city.location_title == "м. Харків та Харківська територіальна громада"
    community = next(a for a in status.alerts if a.alert_type == "urban_fights")
    assert community.location_title == "Вовчанська територіальна громада"
    assert community.location_raion == "Чугуївський район"


def test_crimea_is_available_under_server_identifier() -> None:
    status = real_store().region_status("29", NOW)

    assert status.status == "active"
    assert status.alerts[0].location_uid == "29"
    assert status.started_at == datetime(2022, 12, 10, 22, 22, tzinfo=UTC)


def test_region_missing_in_source_is_not_all_clear() -> None:
    with pytest.raises(RegionNotCovered):
        real_store().region_status("30", NOW)


def district_alert(region_id: str = "90", **overrides: Any) -> dict[str, Any]:
    alert = {
        "regionId": region_id,
        "regionType": "District",
        "type": "AIR",
        "lastUpdate": "2026-11-24T15:00:00Z",
        "activeAlertLevels": [
            {"alertLevel": "Red", "reason": "", "createdAt": "2026-11-24T15:00:00Z"}
        ],
    }
    alert.update(overrides)
    return alert


def record(*active: dict[str, Any], region_id: str = "90", name: str = "Львівський район") -> dict:
    return {
        "regionId": region_id,
        "regionType": "District",
        "regionName": name,
        "regionEngName": "",
        "lastUpdate": "2026-11-24T15:00:00Z",
        "activeAlerts": list(active),
    }


def test_empty_list_means_no_alerts() -> None:
    alerts, unknown = parse_active_alerts([], TREE)

    assert alerts == ()
    assert unknown == frozenset()
    assert store_with(alerts).region_status("27", NOW).status == "none"


def test_partial_lviv_alert() -> None:
    alerts, _ = parse_active_alerts([record(district_alert())], TREE)

    status = store_with(alerts).region_status("27", NOW)

    assert status.status == "partial"
    assert status.alert_level == "red"
    assert status.summary.locations == ["Львівський район"]
    assert status.started_at == datetime(2026, 11, 24, 15, 0, tzinfo=UTC)


def test_all_lviv_districts_make_oblast_active() -> None:
    districts = sorted(TREE.districts["27"])
    payload = [
        record(
            district_alert(uid, lastUpdate=f"2026-11-24T15:0{i}:00Z", activeAlertLevels=[]),
            region_id=uid,
            name=TREE.get(uid).title,
        )
        for i, uid in enumerate(districts)
    ]

    all_alerts, _ = parse_active_alerts(payload, TREE)
    without_one, _ = parse_active_alerts(payload[:-1], TREE)

    full = store_with(all_alerts).region_status("27", NOW)
    assert full.status == "active"
    assert full.alert_level is None  # джерело рівня не вказало
    assert full.started_at == datetime(2026, 11, 24, 15, 6, tzinfo=UTC)
    assert store_with(without_one).region_status("27", NOW).status == "partial"


def test_community_alert_does_not_cover_its_district() -> None:
    lviv = next(s for s in REGIONS["states"] if s["regionId"] == "27")
    *alerted, quiet = lviv["regionChildIds"]
    community = quiet["regionChildIds"][0]["regionId"]
    payload = [
        record(district_alert(d["regionId"]), region_id=d["regionId"], name=d["regionName"])
        for d in alerted
    ]
    # В останньому районі тривога є лише в одній громаді.
    payload.append(
        record(
            district_alert(community, regionType="Community", type="ARTILLERY"),
            region_id=community,
        )
    )

    alerts, _ = parse_active_alerts(payload, TREE)
    status = store_with(alerts).region_status("27", NOW)

    assert len(status.alerts) == 7
    assert status.alerts[-1].location_raion == quiet["regionName"]
    assert status.status == "partial"


def test_level_is_lowercased_and_highest_wins() -> None:
    levels = [
        {"alertLevel": "Yellow", "reason": "", "createdAt": "2026-11-24T14:00:00Z"},
        {"alertLevel": "RED", "reason": "", "createdAt": "2026-11-24T14:30:00Z"},
    ]

    alerts, _ = parse_active_alerts([record(district_alert(activeAlertLevels=levels))], TREE)

    assert alerts[0].alert_level == "red"
    # Початок — найраніша з позначок часу, а не час останнього оновлення.
    assert alerts[0].started_at == datetime(2026, 11, 24, 14, 0, tzinfo=UTC)
    assert alerts[0].updated_at == datetime(2026, 11, 24, 15, 0, tzinfo=UTC)


def test_reason_of_source_is_passed_as_note() -> None:
    levels = [
        {"alertLevel": "Red", "reason": "Загроза балістики", "createdAt": None},
        {"alertLevel": "Red", "reason": "Загроза балістики", "createdAt": None},
    ]

    alerts, _ = parse_active_alerts([record(district_alert(activeAlertLevels=levels))], TREE)

    assert alerts[0].notes == "Загроза балістики"
    assert store_with(alerts).region_status("27", NOW).summary.notes == ["Загроза балістики"]


def test_unknown_alert_type_is_kept_as_unknown() -> None:
    alerts, _ = parse_active_alerts([record(district_alert(type="SOMETHING_NEW"))], TREE)

    assert alerts[0].alert_type == "unknown"
    assert store_with(alerts).region_status("27", NOW).status == "partial"


def test_alert_of_test_region_is_dropped() -> None:
    payload = [
        record(district_alert("0", regionType="State"), region_id="0", name="Тестовий регіон")
    ]

    alerts, unknown = parse_active_alerts(payload, TREE)

    assert alerts == ()
    assert unknown == frozenset()


def test_alert_in_region_missing_from_tree_is_reported() -> None:
    payload = [record(district_alert("88888"), region_id="88888", name="Новий район")]

    alerts, unknown = parse_active_alerts(payload, TREE)

    assert unknown == frozenset({"88888"})
    assert alerts[0].location_title == "Новий район"
    assert alerts[0].location_oblast_uid is None
    # Область невідома, тому тривога не приписується жодній.
    assert store_with(alerts).region_status("27", NOW).status == "none"


@pytest.mark.parametrize(
    "payload",
    [
        None,
        {"message": "error"},
        {"alerts": []},
        "текст",
        ["не об'єкт"],
        [{"regionId": "90"}],
        [{"regionId": "90", "activeAlerts": None}],
        [{"regionId": "90", "activeAlerts": ["не об'єкт"]}],
        [{"activeAlerts": [{"type": "AIR"}]}],
    ],
)
def test_broken_alerts_are_an_error_not_all_clear(payload: Any) -> None:
    with pytest.raises(ValueError):
        parse_active_alerts(payload, TREE)


# --- клієнт --------------------------------------------------------------------------


class FakeApi:
    """Імітація API: рахує запити й дозволяє міняти відповіді між викликами."""

    def __init__(self) -> None:
        self.index: Any = INDEX
        self.alerts: Any = ALERTS
        self.regions: Any = REGIONS
        self.failures: dict[str, httpx2.Response] = {}
        self.requests: list[httpx2.Request] = []

    @property
    def paths(self) -> list[str]:
        return [r.url.path.removeprefix("/api/v3/") for r in self.requests]

    def __call__(self, request: httpx2.Request) -> httpx2.Response:
        self.requests.append(request)
        path = request.url.path.removeprefix("/api/v3/")
        if path in self.failures:
            return self.failures[path]
        if path == "regions":
            return httpx2.Response(200, json=self.regions)
        if path == "alerts/status":
            return httpx2.Response(200, json={"lastActionIndex": self.index})
        if path == "alerts":
            return httpx2.Response(200, json=self.alerts)
        return httpx2.Response(404)


class Monotonic:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


def make_source(
    api: Callable[[httpx2.Request], httpx2.Response],
    *,
    api_key: str | None = None,
    monotonic: Monotonic | None = None,
) -> UkraineAlarmSource:
    client = httpx2.AsyncClient(transport=httpx2.MockTransport(api))
    return UkraineAlarmSource(
        BASE_URL,
        name="Повітряна тривога (дзеркало siren.pp.ua)",
        url="https://siren.pp.ua",
        api_key=api_key,
        client=client,
        monotonic=monotonic or Monotonic(),
    )


def run(coro: Any) -> Any:
    return asyncio.run(coro)


def test_first_fetch_loads_tree_then_status_then_alerts() -> None:
    api = FakeApi()
    source = make_source(api)

    result = run(source.fetch(None))

    assert api.paths == ["regions", "alerts/status", "alerts"]
    assert str(api.requests[0].url) == "https://siren.pp.ua/api/v3/regions"
    assert result.not_modified is False
    assert len(result.alerts) == 48
    assert result.version == str(INDEX)
    assert result.changed_at is None
    assert result.uncovered == frozenset({"30"})
    assert len(result.districts["27"]) == 7


def test_unchanged_index_skips_alert_list() -> None:
    api = FakeApi()
    source = make_source(api)
    first = run(source.fetch(None))
    api.requests.clear()

    second = run(source.fetch(first.version))

    assert api.paths == ["alerts/status"]
    assert second.not_modified is True
    assert second.version == first.version


def test_changed_index_refetches_alerts() -> None:
    api = FakeApi()
    source = make_source(api)
    first = run(source.fetch(None))
    api.index = INDEX + 5
    api.alerts = [record(district_alert())]
    api.requests.clear()

    second = run(source.fetch(first.version))

    assert api.paths == ["alerts/status", "alerts"]
    assert second.not_modified is False
    assert second.version == str(INDEX + 5)
    assert [a.location_title for a in second.alerts] == ["Львівський район"]


def test_alerts_are_refetched_periodically_even_if_index_is_stuck() -> None:
    api = FakeApi()
    clock = Monotonic()
    source = make_source(api, monotonic=clock)
    first = run(source.fetch(None))
    api.alerts = []  # відбій, якого лічильник змін не показав
    api.requests.clear()

    clock.now += FULL_REFRESH - 1
    early = run(source.fetch(first.version))
    clock.now += 1
    late = run(source.fetch(first.version))

    assert early.not_modified is True
    assert late.not_modified is False
    assert late.alerts == ()
    assert api.paths == ["alerts/status", "alerts/status", "alerts"]


def test_index_given_as_text_is_accepted() -> None:
    api = FakeApi()
    api.index = f" {INDEX} "

    assert run(make_source(api).fetch(None)).version == str(INDEX)


def test_mirror_is_called_without_key() -> None:
    api = FakeApi()

    run(make_source(api).fetch(None))

    assert all("Authorization" not in r.headers for r in api.requests)
    assert all(r.headers["User-Agent"].startswith("chutky-backend/") for r in api.requests)


def test_official_api_key_goes_only_into_header() -> None:
    api = FakeApi()

    run(make_source(api, api_key=KEY).fetch(None))

    assert all(r.headers["Authorization"] == KEY for r in api.requests)
    assert all(KEY not in str(r.url) for r in api.requests)


@pytest.mark.parametrize("path", ["regions", "alerts/status", "alerts"])
@pytest.mark.parametrize(
    ("status", "error", "kind"),
    [
        (401, SourceAuthError, "auth"),
        (403, SourceForbidden, "forbidden"),
        (429, SourceRateLimited, "rate_limited"),
        (500, SourceUnavailable, "unavailable"),
    ],
)
def test_http_errors_are_classified(
    path: str, status: int, error: type[Exception], kind: str
) -> None:
    api = FakeApi()
    api.failures[path] = httpx2.Response(status, json={"message": "error"})

    with pytest.raises(error) as exc:
        run(make_source(api, api_key=KEY).fetch(None))

    assert exc.value.kind == kind
    assert KEY not in str(exc.value)


def test_without_tree_nothing_else_is_requested() -> None:
    api = FakeApi()
    api.failures["regions"] = httpx2.Response(200, json={"states": []})
    source = make_source(api)

    with pytest.raises(SourceUnavailable):
        run(source.fetch(None))

    assert api.paths == ["regions"]

    # Після відновлення джерела дерево завантажується з наступної спроби.
    del api.failures["regions"]
    assert len(run(source.fetch(None)).alerts) == 48


def test_network_failure_is_unavailable() -> None:
    def handler(request: httpx2.Request) -> httpx2.Response:
        raise httpx2.ConnectError("немає з'єднання", request=request)

    with pytest.raises(SourceUnavailable):
        run(make_source(handler).fetch(None))


@pytest.mark.parametrize(
    ("path", "response"),
    [
        ("alerts/status", httpx2.Response(200, text="<html>не JSON</html>")),
        ("alerts/status", httpx2.Response(200, json={"message": "error"})),
        ("alerts/status", httpx2.Response(200, json={"lastActionIndex": None})),
        ("alerts/status", httpx2.Response(200, json={"lastActionIndex": True})),
        ("alerts/status", httpx2.Response(200, json={"lastActionIndex": ""})),
        ("alerts", httpx2.Response(200, text="<html>не JSON</html>")),
        ("alerts", httpx2.Response(200, json={"message": "error"})),
        ("alerts", httpx2.Response(200, json=[{"regionId": "90"}])),
    ],
)
def test_unexpected_body_is_unavailable_not_all_clear(path: str, response: httpx2.Response) -> None:
    api = FakeApi()
    api.failures[path] = response

    with pytest.raises(SourceUnavailable):
        run(make_source(api).fetch(None))


def test_tree_is_reloaded_once_a_day() -> None:
    api = FakeApi()
    clock = Monotonic()
    source = make_source(api, monotonic=clock)
    first = run(source.fetch(None))
    api.requests.clear()

    clock.now += REGIONS_TTL - 1
    run(source.fetch(first.version))
    assert "regions" not in api.paths

    clock.now += 1
    run(source.fetch(first.version))
    assert api.paths.count("regions") == 1


def test_failed_tree_reload_keeps_previous_tree() -> None:
    api = FakeApi()
    clock = Monotonic()
    source = make_source(api, monotonic=clock)
    first = run(source.fetch(None))
    api.failures["regions"] = httpx2.Response(500)
    api.requests.clear()

    clock.now += REGIONS_TTL
    result = run(source.fetch(first.version))
    again = run(source.fetch(first.version))

    assert len(result.alerts) == 48
    assert again.not_modified is True
    # Друга спроба перечитати дерево буде не раніше ніж за REGIONS_RETRY секунд.
    assert api.paths.count("regions") == 1


def test_unknown_region_triggers_tree_reload() -> None:
    new_district = {"regionId": "88888", "regionName": "Новий район", "regionType": "District"}
    grown = {
        "states": [
            {**state, "regionChildIds": [*state["regionChildIds"], new_district]}
            if state["regionId"] == "27"
            else state
            for state in REGIONS["states"]
        ]
    }
    api = FakeApi()
    clock = Monotonic()
    source = make_source(api, monotonic=clock)
    first = run(source.fetch(None))

    # У джерелі з'явився новий район, і в ньому одразу тривога.
    api.regions = grown
    api.index = INDEX + 1
    api.alerts = [record(district_alert("88888"), region_id="88888", name="Новий район")]
    api.requests.clear()

    # Одразу після завантаження дерево не перечитується: район лишається невідомим.
    early = run(source.fetch(first.version))
    assert api.paths == ["alerts/status", "alerts"]
    assert early.alerts[0].location_oblast_uid is None

    clock.now += REGIONS_RETRY
    api.requests.clear()
    late = run(source.fetch(early.version))

    assert api.paths == ["alerts/status", "alerts", "regions"]
    assert late.alerts[0].location_oblast_uid == "27"
    assert "88888" in late.districts["27"]


def test_aclose_closes_client() -> None:
    api = FakeApi()
    source = make_source(api)

    async def scenario() -> None:
        await source.fetch(None)
        await source.aclose()
        await source.aclose()

    run(scenario())
    assert source._client is None


# --- увесь шлях: джерело → опитування → HTTP-інтерфейс -------------------------------


def test_server_serves_real_snapshot_through_http() -> None:
    api = FakeApi()
    source = make_source(api)
    app = create_app(Settings(), source=source, clock=lambda: NOW)

    with TestClient(app) as client:
        deadline = time.monotonic() + 5
        kyiv_oblast = client.get("/v1/regions/14")
        while kyiv_oblast.status_code != 200 and time.monotonic() < deadline:
            time.sleep(0.02)
            kyiv_oblast = client.get("/v1/regions/14")
        lviv = client.get("/v1/regions/27").json()
        sevastopol = client.get("/v1/regions/30")
        health = client.get("/health").json()

    assert kyiv_oblast.status_code == 200
    body = kyiv_oblast.json()
    assert body["status"] == "partial"
    assert body["alert_level"] == "yellow"
    assert body["source"] == {
        "name": "Повітряна тривога (дзеркало siren.pp.ua)",
        "url": "https://siren.pp.ua",
        "checked_at": "2026-11-24T17:43:30Z",
        "changed_at": None,
        "stale": False,
    }
    assert lviv["status"] == "none"
    assert sevastopol.status_code == 404
    assert sevastopol.json()["detail"]["code"] == "region_not_covered"
    assert health["status"] == "ok"
    assert health["source"] == "Повітряна тривога (дзеркало siren.pp.ua)"
    assert source._client is None  # сервер закрив з'єднання під час зупинки
