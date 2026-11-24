from __future__ import annotations

import json
from importlib import resources

import pytest
from conftest import FakeClock
from fastapi.testclient import TestClient

from tryvoga_backend.config import Settings
from tryvoga_backend.main import create_app
from tryvoga_backend.places import (
    PlacesDataError,
    national_channels,
    parse_region,
    places_for,
)
from tryvoga_backend.regions import LVIV_OBLAST, OBLASTS


def sample() -> dict:
    return {
        "uid": "27",
        "checked_at": "2026-11-25",
        "oblast": {
            "channels": [
                {
                    "handle": "lvivych_news",
                    "title": "Львівич",
                    "category": "news",
                    "subscribers": 464000,
                    "score": 80,
                },
                {
                    "handle": "lvivskaODA",
                    "title": "Львівська ОВА",
                    "category": "official",
                    "subscribers": 90000,
                    "score": 60,
                },
            ],
            "links": [
                {
                    "title": "Суспільне Львів",
                    "kind": "public_broadcaster",
                    "url": "https://suspilne.media/lviv/",
                }
            ],
        },
        "places": [
            {
                "id": "drohobych",
                "name": "Дрогобич",
                "kind": "city",
                "raion": "Дрогобицький",
                "channels": [
                    {
                        "handle": "drogobych_a",
                        "title": "А",
                        "category": "news",
                        "subscribers": 5000,
                        "score": 40,
                    },
                    {
                        "handle": "drogobych_b",
                        "title": "Б",
                        "category": "news",
                        "subscribers": 9000,
                        "score": 55,
                    },
                ],
                "links": [],
            },
            {"id": "lviv", "name": "Львів", "kind": "oblast_center", "channels": [], "links": []},
        ],
    }


def test_official_first_then_by_score() -> None:
    region = parse_region("27", sample())

    assert [c.id for c in region.oblast.channels] == ["lvivskaODA", "lvivych_news"]
    assert region.oblast.channels[0].kind == "official"
    assert region.oblast.channels[1].kind == "unofficial"


def test_place_channels_sorted_by_score_and_marked_as_place() -> None:
    region = parse_region("27", sample())
    drohobych = next(p for p in region.places if p.id == "drohobych")

    assert [c.id for c in drohobych.channels] == ["drogobych_b", "drogobych_a"]
    assert {c.scope for c in drohobych.channels} == {"place"}
    assert drohobych.channels[0].preview_url == "https://t.me/s/drogobych_b"


def test_oblast_center_comes_first_then_alphabetical() -> None:
    region = parse_region("27", sample())

    assert [p.id for p in region.places] == ["lviv", "drohobych"]


@pytest.mark.parametrize(
    ("change", "message"),
    [
        (lambda d: d["oblast"]["channels"][0].update(handle="t.me/x"), "хендл"),
        (lambda d: d["oblast"]["channels"][0].update(category="rumours"), "категорія"),
        (lambda d: d["oblast"]["links"][0].update(url="http://insecure.example"), "https://"),
        (lambda d: d["places"].append(dict(d["places"][0])), "повторюється"),
        (lambda d: d["places"][0].update(kind="village"), "вид місця"),
        (lambda d: d.update(uid="14"), "uid"),
        (
            lambda d: d["places"][0]["channels"].append(dict(d["places"][0]["channels"][0])),
            "повторюється",
        ),
    ],
)
def test_broken_data_is_rejected(change, message: str) -> None:
    data = sample()
    change(data)

    with pytest.raises(PlacesDataError, match=message):
        parse_region("27", data)


def test_unknown_region_has_no_places() -> None:
    assert places_for("999") is None


def test_every_region_answers_even_without_data() -> None:
    for uid in OBLASTS:
        places = places_for(uid)
        assert places is not None
        assert places.region.uid == uid
        assert places.note


def test_shipped_files_are_valid_and_known() -> None:
    """Кожен файл бази розбирається й належить відомому регіону."""
    folder = resources.files("tryvoga_backend").joinpath("data", "places")
    files = [f for f in folder.iterdir() if f.name.endswith(".json")] if folder.is_dir() else []
    for file in files:
        uid = file.name.removesuffix(".json")
        assert uid in OBLASTS, file.name
        region = parse_region(uid, json.loads(file.read_text(encoding="utf-8")))
        handles_everywhere = [c.id.lower() for c in region.oblast.channels]
        for place in region.places:
            assert place.name
            handles_everywhere += [c.id.lower() for c in place.channels]
        assert all(h for h in handles_everywhere)


def test_national_channels_are_marked_national() -> None:
    for channel in national_channels():
        assert channel.scope == "national"
        # Офіційний серед загальнонаціональних — лише канал органу влади (Повітряні сили).
        assert channel.kind == ("official" if channel.category == "official" else "unofficial")


SETTINGS = Settings(source="alerts_in_ua")


def test_endpoint(clock: FakeClock) -> None:
    with TestClient(create_app(SETTINGS, clock=clock)) as client:
        response = client.get(f"/v1/regions/{LVIV_OBLAST}/places")

    assert response.status_code == 200
    assert response.headers["cache-control"] == "public, max-age=3600"
    body = response.json()
    assert body["region"] == {"uid": LVIV_OBLAST, "title": "Львівська область"}
    assert set(body) == {"region", "checked_at", "oblast", "places", "national", "note"}


def test_endpoint_unknown_region(clock: FakeClock) -> None:
    with TestClient(create_app(SETTINGS, clock=clock)) as client:
        response = client.get("/v1/regions/999/places")

    assert response.status_code == 404
    assert response.json()["detail"]["code"] == "unknown_region"
