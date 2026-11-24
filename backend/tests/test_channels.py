from __future__ import annotations

import re

from tryvoga_backend.channels import CHANNELS, channels_for
from tryvoga_backend.regions import KYIV_CITY, LVIV_OBLAST, OBLASTS

NATIONAL = ["vanek_nikolaev", "war_monitor", "eRadarrua", "truexanewsua", "lachentyt"]


def ids(region_uid: str) -> list[str]:
    return [channel.id for channel in channels_for(region_uid)]


def test_lviv_gets_its_channels_first_then_national() -> None:
    assert ids(LVIV_OBLAST) == ["Lv1256", "lvivych_news", "lvivtp", *NATIONAL]


def test_kyiv_city_and_kyiv_oblast_share_channels() -> None:
    kyiv = ["truexakyiv", "kyivoperat", "kievreal1", *NATIONAL]

    assert ids(KYIV_CITY) == kyiv
    assert ids("14") == kyiv


def test_region_without_own_channels_gets_only_national_ones() -> None:
    channels = channels_for("3")

    assert [c.id for c in channels] == NATIONAL
    assert {c.scope for c in channels} == {"national"}


def test_scope_tells_local_channels_from_national() -> None:
    by_id = {c.id: c for c in channels_for(LVIV_OBLAST)}

    assert by_id["lvivtp"].scope == "region"
    assert by_id["vanek_nikolaev"].scope == "national"


def test_all_channels_are_unofficial_and_shown_without_a_switch() -> None:
    for uid in OBLASTS:
        for channel in channels_for(uid):
            assert channel.kind == "unofficial"
            assert channel.default_enabled is True


def test_links_point_to_telegram() -> None:
    for channel in channels_for(LVIV_OBLAST):
        assert channel.url == f"https://t.me/{channel.id}"
        assert channel.preview_url == f"https://t.me/s/{channel.id}"


def test_registry_is_consistent() -> None:
    handles = [channel.handle for channel in CHANNELS]

    assert len(handles) == len(set(handles))
    for channel in CHANNELS:
        assert re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{3,31}", channel.handle), channel.handle
        assert channel.title
        assert channel.description
        assert all(uid in OBLASTS for uid in channel.regions)
