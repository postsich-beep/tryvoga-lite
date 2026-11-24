from __future__ import annotations

from datetime import UTC, datetime
from typing import Any

from conftest import alerts, raw_alert

from tryvoga_backend.threats import (
    HIDDEN_THREAT_TYPES,
    OTHER_LABEL,
    THREAT_LABELS,
    safe_text,
    summarize,
    threat_label,
    visible_threats,
)

# Перелік типів загроз із документації API alerts.in.ua.
DOCUMENTED_THREAT_TYPES = {
    "tactic_aircraft_activity",
    "strategic_aircraft_activity",
    "mig31k_departure",
    "ballistic_missiles",
    "cruise_missiles",
    "unspecified_missiles",
    "drones",
    "guided_aerial_bombs",
    "air_defense",
    "unknown",
}


def threat(
    threat_type: str,
    level: str | None = "yellow",
    started: str | None = "2026-11-24T15:00:00.000Z",
    message: str | None = None,
) -> dict[str, Any]:
    return {
        "threat_type": threat_type,
        "level": level,
        "started_at": started,
        "source_message": message,
    }


def at(hour: int, minute: int) -> datetime:
    return datetime(2026, 11, 24, hour, minute, tzinfo=UTC)


def test_summary_groups_threats_by_type_across_alerts() -> None:
    lviv = raw_alert(threats=[threat("drones", "yellow", message="Дронова загроза")])
    stryi = raw_alert(
        location_uid="778",
        location_title="Стрийський район",
        threats=[
            threat("drones", "red", "2026-11-24T15:05:00.000Z", "Загроза БпЛА"),
            threat("ballistic_missiles", "red", "2026-11-24T15:10:00.000Z", "Загроза балістики"),
        ],
    )

    summary = summarize(alerts(lviv, stryi))

    drones, ballistic = summary.threats
    assert drones.threat_type == "drones"
    assert drones.label == "Безпілотники"
    assert drones.level == "red"
    assert drones.started_at == at(15, 0)
    assert drones.locations == ["Львівський район", "Стрийський район"]
    assert drones.source_messages == ["Дронова загроза", "Загроза БпЛА"]
    assert ballistic.threat_type == "ballistic_missiles"
    assert ballistic.label == "Балістичні ракети"
    assert ballistic.locations == ["Стрийський район"]
    assert summary.locations == ["Львівський район", "Стрийський район"]


def test_red_threats_come_before_yellow_even_if_they_started_later() -> None:
    alert = raw_alert(
        threats=[
            threat("drones", "yellow", "2026-11-24T14:00:00.000Z"),
            threat("cruise_missiles", "red", "2026-11-24T15:00:00.000Z"),
            threat("guided_aerial_bombs", None, "2026-11-24T13:00:00.000Z"),
        ]
    )

    summary = summarize(alerts(alert))

    assert [t.threat_type for t in summary.threats] == [
        "cruise_missiles",
        "drones",
        "guided_aerial_bombs",
    ]


def test_same_message_and_location_are_not_repeated() -> None:
    alert = raw_alert(
        threats=[threat("drones", message="Загроза БпЛА"), threat("drones", message="Загроза БпЛА")]
    )

    (drones,) = summarize(alerts(alert)).threats

    assert drones.locations == ["Львівський район"]
    assert drones.source_messages == ["Загроза БпЛА"]


def test_summary_without_alerts_is_empty() -> None:
    summary = summarize(())

    assert summary.threats == []
    assert summary.locations == []
    assert summary.notes == []


def test_alert_without_threats_still_lists_location_and_note() -> None:
    summary = summarize(alerts(raw_alert(threats=[], notes="За повідомленням голови ОВА")))

    assert summary.threats == []
    assert summary.locations == ["Львівський район"]
    assert summary.notes == ["За повідомленням голови ОВА"]


def test_threat_without_level_time_or_message() -> None:
    (item,) = summarize(alerts(raw_alert(threats=[threat("drones", None, None, None)]))).threats

    assert item.level is None
    assert item.started_at is None
    assert item.source_messages == []


def test_air_defense_threat_is_never_shown() -> None:
    alert = raw_alert(threats=[threat("air_defense", "red"), threat("drones", "yellow")])
    (parsed,) = alerts(alert)

    assert [t.threat_type for t in visible_threats(parsed)] == ["drones"]
    assert [t.threat_type for t in summarize([parsed]).threats] == ["drones"]


def test_text_mentioning_air_defense_is_removed() -> None:
    assert safe_text("Працює ППО") is None
    assert safe_text("працює ппо, перебувайте в укриттях") is None
    assert safe_text("Робота протиповітряної оборони") is None
    assert safe_text("Загроза БпЛА") == "Загроза БпЛА"
    assert safe_text("Філіппо") == "Філіппо"
    assert safe_text("") is None
    assert safe_text(None) is None


def test_note_and_message_about_air_defense_are_dropped_but_threat_stays() -> None:
    alert = raw_alert(notes="Працює ППО", threats=[threat("drones", message="По БпЛА працює ППО")])

    summary = summarize(alerts(alert))

    assert summary.notes == []
    (drones,) = summary.threats
    assert drones.source_messages == []
    assert drones.locations == ["Львівський район"]


def test_new_threat_type_gets_generic_label() -> None:
    assert threat_label("something_new") == OTHER_LABEL
    (item,) = summarize(alerts(raw_alert(threats=[threat("something_new")]))).threats
    assert item.label == OTHER_LABEL
    assert item.threat_type == "something_new"


def test_every_documented_threat_type_is_labelled_or_hidden() -> None:
    assert set(THREAT_LABELS) | HIDDEN_THREAT_TYPES == DOCUMENTED_THREAT_TYPES
    assert not set(THREAT_LABELS) & HIDDEN_THREAT_TYPES
