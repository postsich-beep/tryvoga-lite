from __future__ import annotations

import json
import re
from importlib import resources
from pathlib import Path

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
    ukrainian_key,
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


def test_cities_sorted_by_ukrainian_alphabet() -> None:
    names = ["Ізюм", "Балаклія", "Їжакевичі", "Євпаторія", "Ґалаґани", "Гадяч", "Ірпінь", "Буча"]
    assert sorted(names, key=ukrainian_key) == [
        "Балаклія",
        "Буча",
        "Гадяч",
        "Ґалаґани",
        "Євпаторія",
        "Ізюм",
        "Ірпінь",
        "Їжакевичі",
    ]


def test_occupied_must_be_boolean() -> None:
    data = sample()
    data["places"][0]["occupied"] = "false"
    with pytest.raises(PlacesDataError, match="occupied"):
        parse_region("27", data)


def test_area_ids_removed_when_source_uses_other_ids() -> None:
    kept = places_for(LVIV_OBLAST)
    removed = places_for(LVIV_OBLAST, area_ids=False)
    assert kept is not None and removed is not None
    assert any(p.hromada_uid for p in kept.places)
    assert all(p.hromada_uid is None and p.raion_uid is None for p in removed.places)
    # Решта даних та сама.
    assert [p.id for p in removed.places] == [p.id for p in kept.places]


@pytest.mark.parametrize(
    ("source", "has_ids"),
    [("siren_mirror", True), ("ukrainealarm", True), ("alerts_in_ua", False)],
)
def test_endpoint_gives_area_ids_only_for_matching_source(
    clock: FakeClock, source: str, has_ids: bool
) -> None:
    settings = Settings(source=source, ukrainealarm_key="key")
    with TestClient(create_app(settings, clock=clock, start_poller=False)) as client:
        body = client.get(f"/v1/regions/{LVIV_OBLAST}/places").json()
    lviv = next(p for p in body["places"] if p["id"] == "lviv")
    assert (lviv.get("hromada_uid") is not None) is has_ids
    assert (lviv.get("raion_uid") is not None) is has_ids


GEO = Path(__file__).resolve().parents[2] / "app" / "assets" / "geo" / "hromadas"


def _name_variants(name: str) -> list[str]:
    """«Первомайський (з 2024 р. Златопіль)» → «первомайський», «златопіль»."""
    variants = [name.split(" (")[0]]
    variants += [m.split()[-1] for m in re.findall(r"\(([^)]*)\)", name)]
    return [v.lower().replace("’", "'") for v in variants]


@pytest.mark.skipif(not GEO.is_dir(), reason="немає карт громад застосунку")
def test_every_place_points_to_its_own_hromada_and_raion() -> None:
    """Громада й район міста існують у картах застосунку, громада входить у район,
    а її назва походить від назви міста: інакше статус покажуть за чужою громадою."""
    problems = []
    for uid in OBLASTS:
        region = places_for(uid)
        path = GEO / f"{uid}.json"
        if region is None or not path.exists():
            continue
        geo = json.loads(path.read_text(encoding="utf-8"))
        hromadas = {str(h["uid"]): h for h in geo["hromadas"] if h.get("uid")}
        for place in region.places:
            if place.hromada_uid is None:
                continue
            hromada = hromadas.get(place.hromada_uid)
            if hromada is None:
                problems.append(f"{uid} {place.name}: громади {place.hromada_uid} немає")
                continue
            raion = geo["raions"][hromada["raion"]]
            if str(raion.get("uid")) != place.raion_uid:
                problems.append(f"{uid} {place.name}: громада не в районі {place.raion_uid}")
            title = hromada["title"].lower().replace("’", "'")
            if not any(title.startswith(v[:3]) for v in _name_variants(place.name)):
                problems.append(f"{uid} {place.name}: чужа громада «{hromada['title']}»")
    assert problems == []


def test_top_channels_go_first_by_rank_and_rank_is_checked() -> None:
    data = sample()
    data["oblast"]["channels"] = [
        {"handle": "big_news", "title": "Великі новини", "category": "news", "score": 95},
        {
            "handle": "fast_monitor",
            "title": "Швидкий моніторинг",
            "category": "monitoring",
            "score": 70,
            "rank": 1,
        },
        {
            "handle": "second_top",
            "title": "Другий у топі",
            "category": "news",
            "score": 60,
            "rank": 2,
        },
    ]
    region = parse_region("27", data)
    assert [c.id for c in region.oblast.channels] == ["fast_monitor", "second_top", "big_news"]
    assert region.oblast.channels[0].rank == 1

    data["oblast"]["channels"][1]["rank"] = 11
    with pytest.raises(PlacesDataError, match="місце в топі"):
        parse_region("27", data)


def test_every_region_has_a_ranked_top() -> None:
    """Топ області: місця 1..N без пропусків, лише неофіційні канали, не більше десяти."""
    for uid in OBLASTS:
        region = places_for(uid)
        assert region is not None
        ranks = [c.rank for c in region.oblast.channels if c.rank is not None]
        assert ranks == list(range(1, len(ranks) + 1)), uid
        assert len(ranks) <= 10
        assert all(c.kind == "unofficial" for c in region.oblast.channels if c.rank), uid
