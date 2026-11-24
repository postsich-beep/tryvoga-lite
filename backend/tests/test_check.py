from __future__ import annotations

import asyncio

import pytest
from conftest import (
    CHANGED_AT,
    LAST_MODIFIED,
    FakeClock,
    ScriptedSource,
    alerts,
    oblast_alert,
    raw_alert,
)

from tryvoga_backend import check
from tryvoga_backend.config import Settings
from tryvoga_backend.source import (
    FetchResult,
    SourceAuthError,
    SourceForbidden,
    SourceRateLimited,
    SourceUnavailable,
)

TOKEN = "secret-token-123"  # noqa: S105 — вигадане значення для тестів
SETTINGS = Settings(alerts_token=TOKEN)


def fresh(*items: dict) -> FetchResult:
    return FetchResult(
        not_modified=False, alerts=alerts(*items), version=LAST_MODIFIED, changed_at=CHANGED_AT
    )


def run(
    clock: FakeClock,
    source: ScriptedSource | None,
    *,
    uid: str = "27",
    settings: Settings = SETTINGS,
) -> tuple[int, str]:
    lines: list[str] = []
    code = asyncio.run(check.run_check(settings, uid, source=source, out=lines.append, clock=clock))
    return code, "\n".join(lines)


def test_reports_region_status(clock: FakeClock) -> None:
    source = ScriptedSource(fresh(raw_alert(), oblast_alert("22", "Харківська область")))

    code, output = run(clock, source)

    assert code == check.EXIT_OK
    assert "З'єднання з джерелом «alerts.in.ua»: успішно" in output
    assert "Чинних тривог в Україні: 2" in output
    assert "Львівська область: тривога в частині регіону, рівень yellow" in output
    assert "Львівський район: air_raid (yellow), з 24.11.2026 17:00" in output
    assert "загроза: Безпілотники (yellow)" in output
    assert "Харківська" not in output
    assert source.closed is True


def test_times_are_shown_in_kyiv_time(clock: FakeClock) -> None:
    code, output = run(clock, ScriptedSource(fresh(raw_alert())))

    assert code == check.EXIT_OK
    # 15:00 UTC у листопаді — це 17:00 за київським часом.
    assert "з 24.11.2026 17:00" in output


def test_region_without_alerts(clock: FakeClock) -> None:
    code, output = run(clock, ScriptedSource(fresh()))

    assert code == check.EXIT_OK
    assert "Чинних тривог в Україні: 0" in output
    assert "Львівська область: тривог немає" in output


def test_whole_region_alert(clock: FakeClock) -> None:
    code, output = run(clock, ScriptedSource(fresh(oblast_alert(alert_level="red"))))

    assert code == check.EXIT_OK
    assert "Львівська область: тривога в усьому регіоні, рівень red" in output


@pytest.mark.parametrize(
    ("error", "code", "text"),
    [
        (SourceAuthError("HTTP 401"), check.EXIT_AUTH, "Ключ доступу не прийнято"),
        (SourceForbidden("HTTP 403"), check.EXIT_FORBIDDEN, "Доступ заборонено"),
        (SourceRateLimited("HTTP 429"), check.EXIT_RATE_LIMITED, "ліміт запитів"),
        (SourceUnavailable("HTTP 500"), check.EXIT_UNAVAILABLE, "Джерело недоступне"),
    ],
)
def test_failures_have_distinct_exit_codes(
    clock: FakeClock, error: Exception, code: int, text: str
) -> None:
    source = ScriptedSource(error)

    actual, output = run(clock, source)

    assert actual == code
    assert text in output
    assert source.closed is True


@pytest.mark.parametrize(
    ("source_name", "variable"),
    [("alerts_in_ua", "ALERTS_IN_UA_TOKEN"), ("ukrainealarm", "UKRAINE_ALARM_API_KEY")],
)
def test_chosen_source_without_key(clock: FakeClock, source_name: str, variable: str) -> None:
    code, output = run(clock, None, settings=Settings(source=source_name))

    assert code == check.EXIT_NO_TOKEN
    assert f"{variable} не задано" in output


def test_region_missing_in_source(clock: FakeClock) -> None:
    result = FetchResult(not_modified=False, alerts=alerts(), uncovered=frozenset({"30"}))

    code, output = run(clock, ScriptedSource(result), uid="30")

    assert code == check.EXIT_NOT_COVERED
    assert "м. Севастополь: джерело не має даних про цей регіон" in output


def test_unknown_region(clock: FakeClock) -> None:
    code, output = run(clock, ScriptedSource(fresh()), uid="999")

    assert code == check.EXIT_UNKNOWN_REGION
    assert "Невідомий регіон: 999" in output


def test_token_is_never_printed(clock: FakeClock) -> None:
    outputs = [
        run(clock, ScriptedSource(fresh(raw_alert())))[1],
        run(clock, ScriptedSource(SourceAuthError("HTTP 401")))[1],
        run(clock, ScriptedSource(SourceUnavailable("ConnectError")))[1],
    ]

    for output in outputs:
        assert TOKEN not in output


def test_main_uses_lviv_by_default(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: list[str] = []

    async def fake_run_check(settings: Settings, uid: str) -> int:
        seen.append(uid)
        return check.EXIT_OK

    monkeypatch.setattr(check, "run_check", fake_run_check)

    assert check.main([]) == check.EXIT_OK
    assert check.main(["31"]) == check.EXIT_OK
    assert seen == ["27", "31"]
