from __future__ import annotations

from tryvoga_backend.config import MIN_POLL_INTERVAL, Settings


def test_defaults_without_environment() -> None:
    settings = Settings.from_env({})

    assert settings.alerts_token is None
    assert settings.demo is False
    assert settings.poll_interval == 10.0
    assert settings.stale_after == 30.0
    assert settings.max_age == 600.0
    assert settings.alerts_base_url == "https://api.alerts.in.ua"


def test_reads_token_and_trims_spaces() -> None:
    settings = Settings.from_env({"ALERTS_IN_UA_TOKEN": "  abc  "})

    assert settings.alerts_token == "abc"  # noqa: S105


def test_blank_token_means_no_token() -> None:
    assert Settings.from_env({"ALERTS_IN_UA_TOKEN": "   "}).alerts_token is None


def test_demo_flag_values() -> None:
    assert Settings.from_env({"TRYVOGA_DEMO": "1"}).demo is True
    assert Settings.from_env({"TRYVOGA_DEMO": "true"}).demo is True
    assert Settings.from_env({"TRYVOGA_DEMO": "0"}).demo is False
    assert Settings.from_env({"TRYVOGA_DEMO": ""}).demo is False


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
