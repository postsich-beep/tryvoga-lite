from __future__ import annotations

from datetime import UTC, datetime

import pytest
from conftest import CHANGED_AT, LAST_MODIFIED, FakeClock, alerts, oblast_alert, raw_alert

from tryvoga_backend.regions import KYIV_CITY, LVIV_OBLAST
from tryvoga_backend.store import AlertStore, NoData, RegionNotCovered, UnknownRegion


def make_store(**overrides: object) -> AlertStore:
    params: dict = {
        "source_name": "alerts.in.ua",
        "source_url": "https://alerts.in.ua",
        "stale_after": 30.0,
        "max_age": 600.0,
    }
    params.update(overrides)
    return AlertStore(**params)


def filled(clock: FakeClock, *items: dict) -> AlertStore:
    store = make_store()
    store.replace(
        alerts(*items),
        now=clock(),
        version=LAST_MODIFIED,
        changed_at=CHANGED_AT,
        disclaimer="Застереження",
    )
    return store


def test_no_alerts_in_region(clock: FakeClock) -> None:
    store = filled(clock, oblast_alert("22", "Харківська область"))

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.status == "none"
    assert status.alerts == []
    assert status.alert_level is None
    assert status.alert_types == []
    assert status.started_at is None
    assert status.region.title == "Львівська область"


def test_raion_alert_makes_region_partial(clock: FakeClock) -> None:
    store = filled(clock, raw_alert())

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.status == "partial"
    assert status.alert_level == "yellow"
    assert status.alert_types == ["air_raid"]
    assert status.started_at == datetime(2026, 11, 24, 15, 0, tzinfo=UTC)
    assert [a.location_title for a in status.alerts] == ["Львівський район"]
    assert status.alerts[0].threats[0].threat_type == "drones"


def test_oblast_alert_makes_region_active(clock: FakeClock) -> None:
    store = filled(clock, oblast_alert(alert_level="red"), raw_alert())

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.status == "active"
    assert status.alert_level == "red"
    assert len(status.alerts) == 2


def test_active_status_uses_oblast_alert_for_level_and_start(clock: FakeClock) -> None:
    store = filled(
        clock,
        oblast_alert(alert_level="yellow", started_at="2026-11-24T15:10:00.000Z"),
        raw_alert(alert_level="red", started_at="2026-11-24T14:00:00.000Z"),
    )

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.status == "active"
    assert status.alert_level == "yellow"
    assert status.started_at == datetime(2026, 11, 24, 15, 10, tzinfo=UTC)


def test_partial_status_takes_highest_level_and_earliest_start(clock: FakeClock) -> None:
    store = filled(
        clock,
        raw_alert(alert_level="yellow", started_at="2026-11-24T15:10:00.000Z"),
        raw_alert(
            location_uid="778",
            location_title="Стрийський район",
            alert_level="red",
            started_at="2026-11-24T15:05:00.000Z",
        ),
    )

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.status == "partial"
    assert status.alert_level == "red"
    assert status.started_at == datetime(2026, 11, 24, 15, 5, tzinfo=UTC)


def test_region_matched_by_title_when_oblast_uid_is_missing(clock: FakeClock) -> None:
    store = filled(clock, raw_alert(location_oblast_uid=None))

    assert store.region_status(LVIV_OBLAST, clock()).status == "partial"
    assert store.region_status("22", clock()).status == "none"


def test_kyiv_city_alert_is_active_for_kyiv_only(clock: FakeClock) -> None:
    kyiv = raw_alert(
        location_title="м. Київ",
        location_type="city",
        location_uid="31",
        location_oblast="м. Київ",
        location_oblast_uid="31",
        location_raion=None,
    )
    store = filled(clock, kyiv)

    assert store.region_status(KYIV_CITY, clock()).status == "active"
    assert store.region_status("14", clock()).status == "none"


def test_other_alert_types_are_reported(clock: FakeClock) -> None:
    store = filled(clock, raw_alert(alert_type="artillery_shelling"), raw_alert(location_uid="778"))

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.alert_types == ["air_raid", "artillery_shelling"]


def test_source_info_and_disclaimer(clock: FakeClock) -> None:
    store = filled(clock, raw_alert())

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.source.name == "alerts.in.ua"
    assert status.source.url == "https://alerts.in.ua"
    assert status.source.checked_at == clock()
    assert status.source.changed_at == datetime(2026, 11, 24, 15, 30, tzinfo=UTC)
    assert status.source.stale is False
    assert status.disclaimer == "Застереження"


def test_data_becomes_stale_then_unavailable(clock: FakeClock) -> None:
    store = filled(clock, raw_alert())

    clock.advance(30)
    assert store.region_status(LVIV_OBLAST, clock()).source.stale is False

    clock.advance(1)
    assert store.region_status(LVIV_OBLAST, clock()).source.stale is True
    assert store.health(clock()).status == "stale"

    clock.advance(600)
    with pytest.raises(NoData) as exc:
        store.region_status(LVIV_OBLAST, clock())
    assert exc.value.code == "too_old"
    assert store.health(clock()).status == "no_data"


def test_confirm_refreshes_data_and_clears_error(clock: FakeClock) -> None:
    store = filled(clock, raw_alert())
    clock.advance(40)
    store.record_error("unavailable", clock())
    assert store.health(clock()).last_error is not None

    store.confirm(clock())

    status = store.region_status(LVIV_OBLAST, clock())
    assert status.source.stale is False
    assert status.source.checked_at == clock()
    assert status.status == "partial"
    assert store.health(clock()).last_error is None
    assert store.version == LAST_MODIFIED


def test_error_does_not_erase_previous_data(clock: FakeClock) -> None:
    store = filled(clock, raw_alert())

    store.record_error("rate_limited", clock())

    assert store.region_status(LVIV_OBLAST, clock()).status == "partial"
    assert store.health(clock()).last_error.kind == "rate_limited"


def test_no_data_before_first_fetch(clock: FakeClock) -> None:
    store = make_store()

    with pytest.raises(NoData) as exc:
        store.region_status(LVIV_OBLAST, clock())

    assert exc.value.code == "no_data"
    assert store.health(clock()).status == "no_data"
    assert store.version is None


def test_confirm_without_data_changes_nothing(clock: FakeClock) -> None:
    store = make_store()

    store.confirm(clock())

    assert store.health(clock()).status == "no_data"


def test_not_configured_without_source(clock: FakeClock) -> None:
    store = make_store(source_name=None, source_url=None)

    with pytest.raises(NoData) as exc:
        store.region_status(LVIV_OBLAST, clock())

    assert exc.value.code == "not_configured"
    assert store.health(clock()).status == "not_configured"


def test_unknown_region(clock: FakeClock) -> None:
    store = filled(clock, raw_alert())

    with pytest.raises(UnknownRegion):
        store.region_status("999", clock())


def test_version_is_kept_without_change_time(clock: FakeClock) -> None:
    store = make_store()
    store.replace(alerts(raw_alert()), now=clock(), version="639311389861183228")

    status = store.region_status(LVIV_OBLAST, clock())

    assert status.source.changed_at is None
    assert store.version == "639311389861183228"


def test_region_missing_in_source_is_not_reported_as_quiet(clock: FakeClock) -> None:
    store = make_store()
    store.replace(alerts(raw_alert()), now=clock(), uncovered=frozenset({"30"}))

    with pytest.raises(RegionNotCovered):
        store.region_status("30", clock())

    assert store.region_status(LVIV_OBLAST, clock()).status == "partial"


def test_confirm_keeps_list_of_missing_regions(clock: FakeClock) -> None:
    store = make_store()
    store.replace(alerts(), now=clock(), uncovered=frozenset({"30"}))
    clock.advance(10)

    store.confirm(clock())

    with pytest.raises(RegionNotCovered):
        store.region_status("30", clock())
