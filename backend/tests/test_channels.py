from __future__ import annotations

import re

from tryvoga_backend.channels import CHANNELS, channels_for
from tryvoga_backend.regions import LVIV_OBLAST, OBLASTS

# Правила Telegram для публічних імен: 5–32 символи, латиниця, цифри, підкреслення.
HANDLE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{4,31}$")


def test_lviv_gets_its_channels_first_then_national() -> None:
    ids = [c.id for c in channels_for(LVIV_OBLAST)]

    assert ids == [
        "dczloda",
        "kozytskyy_maksym_official",
        "lvivtp",
        "kpszsu",
        "air_alert_ua",
        "war_monitor",
        "UkraineAlarmSignal",
        "deraketaua",
    ]


def test_official_channels_come_before_unofficial_within_each_scope() -> None:
    channels = channels_for(LVIV_OBLAST)

    for scope in ("region", "national"):
        kinds = [c.kind for c in channels if c.scope == scope]
        assert kinds == sorted(kinds, key=lambda kind: kind != "official")


def test_unofficial_channels_are_never_enabled_by_default() -> None:
    for uid in OBLASTS:
        for channel in channels_for(uid):
            assert channel.default_enabled is (channel.kind == "official")


def test_region_without_own_channels_gets_only_national_ones() -> None:
    channels = channels_for("22")

    assert channels
    assert {c.scope for c in channels} == {"national"}


def test_links_point_to_telegram() -> None:
    for channel in channels_for(LVIV_OBLAST):
        assert channel.url == f"https://t.me/{channel.id}"
        assert channel.preview_url == f"https://t.me/s/{channel.id}"


def test_registry_is_consistent() -> None:
    handles = [c.handle for c in CHANNELS]

    assert len(handles) == len(set(handles))
    for channel in CHANNELS:
        assert HANDLE.match(channel.handle), channel.handle
        assert channel.title.strip()
        assert channel.description.strip()
        assert channel.kind in ("official", "unofficial")
        assert channel.region_uid is None or channel.region_uid in OBLASTS
