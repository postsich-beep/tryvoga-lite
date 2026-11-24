from __future__ import annotations

from datetime import UTC, datetime

import pytest
from conftest import raw_alert

from tryvoga_backend.models import parse_alerts


def test_parses_alert_fields() -> None:
    (alert,) = parse_alerts({"alerts": [raw_alert()]})

    assert alert.location_title == "Львівський район"
    assert alert.location_type == "raion"
    assert alert.alert_type == "air_raid"
    assert alert.alert_level == "yellow"
    assert alert.started_at == datetime(2026, 11, 24, 15, 0, tzinfo=UTC)
    assert alert.threats[0].threat_type == "drones"
    assert alert.threats[0].source_message == "Дронова загроза (жовтий рівень)"


def test_numeric_uids_become_strings() -> None:
    (alert,) = parse_alerts({"alerts": [raw_alert(location_uid=777, location_oblast_uid=27)]})

    assert alert.location_uid == "777"
    assert alert.location_oblast_uid == "27"


def test_unknown_fields_and_new_types_do_not_break_parsing() -> None:
    item = raw_alert(alert_type="something_new", brand_new_field={"a": 1})
    item["threats"][0]["threat_type"] = "new_threat"

    (alert,) = parse_alerts({"alerts": [item]})

    assert alert.alert_type == "something_new"
    assert alert.threats[0].threat_type == "new_threat"


def test_missing_optional_fields_keep_the_alert() -> None:
    (alert,) = parse_alerts(
        {"alerts": [{"location_uid": "27", "location_title": "Львівська область"}]}
    )

    assert alert.location_type == "unknown"
    assert alert.alert_type == "unknown"
    assert alert.alert_level is None
    assert alert.started_at is None
    assert alert.threats == []


def test_broken_datetime_keeps_the_alert() -> None:
    (alert,) = parse_alerts({"alerts": [raw_alert(started_at="не дата")]})

    assert alert.started_at is None
    assert alert.location_uid == "777"


def test_broken_threats_are_dropped_but_alert_stays() -> None:
    (alert,) = parse_alerts({"alerts": [raw_alert(threats="текст замість списку")]})
    assert alert.threats == []

    (alert,) = parse_alerts({"alerts": [raw_alert(threats=[1, None, {"threat_type": "drones"}])]})
    assert [t.threat_type for t in alert.threats] == ["drones"]


def test_finished_alerts_are_excluded() -> None:
    finished = raw_alert(finished_at="2026-11-24T15:20:00.000Z")

    assert parse_alerts({"alerts": [finished]}) == ()


def test_empty_list_means_no_alerts() -> None:
    assert parse_alerts({"alerts": []}) == ()


@pytest.mark.parametrize(
    "payload",
    [
        None,
        [],
        "текст",
        {},
        {"alerts": None},
        {"alerts": "текст"},
        {"alerts": ["не об'єкт"]},
        {"alerts": [{"alert_type": "air_raid"}]},
        {"message": "API error."},
    ],
)
def test_unexpected_format_is_an_error_not_an_all_clear(payload: object) -> None:
    with pytest.raises(ValueError):
        parse_alerts(payload)
