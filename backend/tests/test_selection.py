from __future__ import annotations

import asyncio

import pytest

from tryvoga_backend.config import Settings
from tryvoga_backend.selection import build_source, missing_credential
from tryvoga_backend.source import AlertsInUaSource
from tryvoga_backend.ukrainealarm import UkraineAlarmSource

TOKEN = "secret-token-123"  # noqa: S105 — вигадане значення для тестів


def close(source: object) -> None:
    asyncio.run(source.aclose())  # type: ignore[attr-defined]


def test_default_source_is_open_mirror_without_key() -> None:
    source = build_source(Settings())

    assert isinstance(source, UkraineAlarmSource)
    assert source.name == "Повітряна тривога (дзеркало siren.pp.ua)"
    assert source.url == "https://siren.pp.ua"
    assert source._base == "https://siren.pp.ua/api/v3"
    assert source._api_key is None
    close(source)


def test_alerts_in_ua_is_used_when_token_is_present() -> None:
    source = build_source(Settings(alerts_token=TOKEN))

    assert isinstance(source, AlertsInUaSource)
    assert source.name == "alerts.in.ua"
    close(source)


def test_official_api_is_used_when_key_is_present() -> None:
    source = build_source(Settings(ukrainealarm_key=TOKEN))

    assert isinstance(source, UkraineAlarmSource)
    assert source.name == "Повітряна тривога"
    assert source._base == "https://api.ukrainealarm.com/api/v3"
    assert source._api_key == TOKEN
    close(source)


def test_explicit_mirror_ignores_available_token() -> None:
    source = build_source(Settings(source="siren_mirror", alerts_token=TOKEN))

    assert isinstance(source, UkraineAlarmSource)
    assert source._api_key is None
    close(source)


@pytest.mark.parametrize(
    ("source_name", "variable"),
    [("alerts_in_ua", "ALERTS_IN_UA_TOKEN"), ("ukrainealarm", "UKRAINE_ALARM_API_KEY")],
)
def test_chosen_source_without_key_is_not_built(source_name: str, variable: str) -> None:
    settings = Settings(source=source_name)

    assert missing_credential(settings) == variable
    assert build_source(settings) is None


def test_nothing_is_missing_for_default_source() -> None:
    assert missing_credential(Settings()) is None
