from __future__ import annotations

import pytest

from tryvoga_backend.config import MIN_POLL_INTERVAL, Settings


def test_defaults_without_environment() -> None:
    settings = Settings.from_env({})

    assert settings.alerts_token is None
    assert settings.poll_interval == 10.0
    assert settings.stale_after == 30.0
    assert settings.max_age == 600.0
    assert settings.alerts_base_url == "https://api.alerts.in.ua"


def test_reads_token_and_trims_spaces() -> None:
    settings = Settings.from_env({"ALERTS_IN_UA_TOKEN": "  abc  "})

    assert settings.alerts_token == "abc"  # noqa: S105


def test_blank_token_means_no_token() -> None:
    assert Settings.from_env({"ALERTS_IN_UA_TOKEN": "   "}).alerts_token is None


def test_poll_interval_cannot_go_below_api_limit() -> None:
    settings = Settings.from_env({"POLL_INTERVAL_SECONDS": "1"})

    assert settings.poll_interval == MIN_POLL_INTERVAL


def test_poll_interval_can_be_raised() -> None:
    assert Settings.from_env({"POLL_INTERVAL_SECONDS": "15"}).poll_interval == 15.0


def test_invalid_numbers_fall_back_to_defaults() -> None:
    settings = Settings.from_env(
        {"POLL_INTERVAL_SECONDS": "швидко", "STALE_AFTER_SECONDS": "-5", "MAX_AGE_SECONDS": "0"}
    )

    assert settings.poll_interval == 10.0
    assert settings.stale_after == 30.0
    assert settings.max_age == 600.0


def test_without_keys_the_open_mirror_is_used() -> None:
    settings = Settings.from_env({})

    assert settings.source is None
    assert settings.source_kind() == "siren_mirror"
    assert settings.mirror_base_url == "https://siren.pp.ua/api/v3"


def test_alerts_in_ua_token_switches_source_automatically() -> None:
    settings = Settings.from_env({"ALERTS_IN_UA_TOKEN": "abc", "UKRAINE_ALARM_API_KEY": "key"})

    assert settings.source_kind() == "alerts_in_ua"


def test_official_api_key_switches_source_automatically() -> None:
    settings = Settings.from_env({"UKRAINE_ALARM_API_KEY": " key "})

    assert settings.ukrainealarm_key == "key"
    assert settings.source_kind() == "ukrainealarm"
    assert settings.ukrainealarm_base_url == "https://api.ukrainealarm.com/api/v3"


@pytest.mark.parametrize("value", ["siren_mirror", " Siren_Mirror ", "SIREN_MIRROR"])
def test_explicit_source_wins_over_keys(value: str) -> None:
    settings = Settings.from_env({"ALERTS_SOURCE": value, "ALERTS_IN_UA_TOKEN": "abc"})

    assert settings.source_kind() == "siren_mirror"


def test_unknown_source_name_falls_back_to_automatic_choice() -> None:
    settings = Settings.from_env({"ALERTS_SOURCE": "щось інше", "ALERTS_IN_UA_TOKEN": "abc"})

    assert settings.source is None
    assert settings.source_kind() == "alerts_in_ua"


def test_base_urls_can_be_overridden() -> None:
    settings = Settings.from_env(
        {
            "SIREN_MIRROR_BASE_URL": "http://127.0.0.1:9000/api/v3",
            "UKRAINE_ALARM_BASE_URL": "http://127.0.0.1:9001/api/v3",
        }
    )

    assert settings.mirror_base_url == "http://127.0.0.1:9000/api/v3"
    assert settings.ukrainealarm_base_url == "http://127.0.0.1:9001/api/v3"
