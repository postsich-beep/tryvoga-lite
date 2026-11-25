#!/usr/bin/env python3
"""Збирає карти областей для застосунку: app/assets/geo/hromadas/<область>.json.

Вхід:
  hromadas.geojson — межі громад з OpenStreetMap (tools/geo/fetch_osm.sh);
  ukraine.json     — файл карти застосунку: з нього беруться райони та їхні ідентифікатори;
  regions.json     — дерево регіонів джерела тривог: з нього беруться ідентифікатори громад.

Громада прив'язується до району за розташуванням і кодом КАТОТТГ, а до громади
джерела — за назвою в межах цього району. Збіг лише точний або з таблиці ALIASES:
приблизного порівняння назв немає, щоб тривога не потрапила на чужу громаду.
Громада без пари лишається на карті без ідентифікатора.

Потрібні: Python із пакетом shapely та пакетом сервера, mapshaper (npm).
Дані © учасники OpenStreetMap, ліцензія ODbL.
"""

from __future__ import annotations

import argparse
import collections
import json
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

from shapely.geometry import Polygon, shape
from shapely.ops import polylabel, unary_union
from tryvoga_backend.ukrainealarm import CITY_PARENTS, STATE_UIDS

ATTRIBUTION = "© учасники OpenStreetMap, ліцензія ODbL"

#: Назви, які в OpenStreetMap і в дереві джерела записано по-різному:
#: (область, назва в OpenStreetMap) → назва в дереві джерела. Обидві без слова «громада».
#: Це перейменовані громади та назви, які джерело записало з помилкою.
ALIASES = {
    # Перейменовані.
    ("8", "володимирська"): "володимир-волинська",
    ("9", "самарівська"): "новомосковська",
    ("9", "шахтарська"): "першотравенська",
    ("9", "яворницька"): "іларіонівська",
    ("10", "звягельська"): "новоград-волинська",
    ("16", "сіверськодонецька"): "сєвєродонецька",
    ("17", "південноукраїнська"): "южноукраїнська",
    ("18", "бессарабська"): "тарутинська",
    ("18", "буджацька"): "бородінська",
    ("18", "катлабузька"): "суворовська",
    ("18", "південнівська"): "южненська",
    ("22", "берестинська"): "красноградська",
    ("22", "златопільська"): "первомайська",
    ("24", "багачевська"): "ватутінська",
    ("27", "шептицька"): "червоноградська",
    # Інше написання тієї самої назви.
    ("3", "слобідсько-кульчієвецька"): "слобідсько-кульчієвецьк",
    ("9", "юріївська"): "юр'ївська",
    ("10", "райгородоцька"): "райгородська",
    ("11", "дубриницько-малоберезнянська"): "дубриницько-малоберезня",
    ("14", "глеваська"): "глевахівська",
    ("14", "гостомельська"): "гостомелська",
    ("18", "криничненська"): "криниченська",
    ("19", "диканська"): "диканьська",
    ("22", "південна"): "південноміська",
    ("24", "монастирищенська"): "монастрищенська",
    ("24", "руськополянська"): "русько-полянська",
    ("26", "веренчанська"): "веренчацька",
    ("26", "карапчівська"): "карапачівська",
    ("27", "новояворівська"): "новояворівськ",
    ("28", "харцизька"): "харцизьк",
}

#: Тип громади наприкінці назви. Перед типом обов'язково пробіл: «Старосільська» —
#: це назва, а не тип «сільська».
KIND = re.compile(r"\s+(?:(?:сільська|селищна|міська)\s+)?(?:територіальна\s+)?громада$")


def norm(name: str) -> str:
    """Назва для порівняння: різні апострофи й регістр не мають значення."""
    for mark in "’ʼ`′":
        name = name.replace(mark, "'")
    return " ".join(name.lower().split())


def key_of(title: str) -> str:
    """Назва громади без типу: «м. Богодухів та Богодухівська територіальна громада»
    і «Богодухівська міська громада» дають «богодухівська»."""
    key = KIND.sub("", norm(title))
    if " та " in key:
        key = key.rsplit(" та ", 1)[-1]
    return key


@dataclass
class SourceCommunity:
    uid: str
    title: str
    #: Громада міста: у джерелі її назва починається з «м.».
    city: bool


@dataclass
class Hromada:
    title: str
    katotth: str
    geometry: object
    oblast: str = ""
    raion: int = -1
    uid: str | None = None


@dataclass
class Raion:
    uid: str | None
    oblast: str
    title: str
    geometry: object
    hromadas: list[Hromada] = field(default_factory=list)


def load_source(path: Path) -> tuple[dict[str, dict[str, list[SourceCommunity]]], dict]:
    """Район джерела → {назва: громади}; окремо міста, які джерело веде поза областю."""
    districts: dict[str, dict[str, list[SourceCommunity]]] = {}
    cities: dict[tuple[str, str], SourceCommunity] = {}
    for state in json.loads(path.read_text("utf-8"))["states"]:
        parent = CITY_PARENTS.get(state["regionId"])
        if parent is not None:
            title = state["regionName"]
            cities[(parent, key_of(title))] = SourceCommunity(state["regionId"], title, True)
            continue
        for district in state.get("regionChildIds") or []:
            items = districts.setdefault(district["regionId"], {})
            for community in district.get("regionChildIds") or []:
                if community.get("regionType") != "Community":
                    continue
                title = community["regionName"]
                items.setdefault(key_of(title), []).append(
                    SourceCommunity(community["regionId"], title, norm(title).startswith("м. "))
                )
    return districts, cities


def geometry_of(rings: list[list[float]]):
    polygons = []
    for ring in rings:
        points = list(zip(ring[0::2], ring[1::2], strict=True))
        if len(points) >= 3:
            polygons.append(Polygon(points).buffer(0))
    return unary_union(polygons)


def load_raions(path: Path) -> list[Raion]:
    asset = json.loads(path.read_text("utf-8"))
    return [
        Raion(item["uid"], item["oblast"], item["title"], geometry_of(item["rings"]))
        for item in asset["raions"]
    ]


def simplify(features: list[dict], interval: int, mapshaper: str) -> list[dict]:
    """Спрощує межі громад одним шаром: спільні ділянки сусідів лишаються спільними."""
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / "in.geojson"
        target = Path(tmp) / "out.geojson"
        source.write_text(
            json.dumps({"type": "FeatureCollection", "features": features}, ensure_ascii=False),
            "utf-8",
        )
        subprocess.run(  # noqa: S603 — аргументи задано в коді
            [
                mapshaper,
                str(source),
                "-simplify",
                "dp",
                f"interval={interval}",
                "keep-shapes",
                "-o",
                "precision=0.001",
                "format=geojson",
                str(target),
            ],
            check=True,
            capture_output=True,
        )
        return json.loads(target.read_text("utf-8"))["features"]


def assign_raions(hromadas: list[Hromada], raions: list[Raion]) -> list[Hromada]:
    """Розкладає громади за районами. Повертає громади, які не належать жодному району.

    Спершу за розташуванням, потім за кодом КАТОТТГ: його перші цифри — це область
    і район. Код виправляє громади, які лежать поза своїм районом (Славутич).
    """
    spatial: dict[int, int] = {}
    for number, hromada in enumerate(hromadas):
        point = hromada.geometry.representative_point()
        for index, raion in enumerate(raions):
            if raion.geometry.contains(point):
                spatial[number] = index
                break
        else:
            overlaps = [
                (raion.geometry.intersection(hromada.geometry).area, index)
                for index, raion in enumerate(raions)
            ]
            area, index = max(overlaps)
            if area > 0:
                spatial[number] = index

    # Код району → район, у якому лежить більшість громад із цим кодом.
    votes: dict[str, collections.Counter[int]] = {}
    for number, index in spatial.items():
        votes.setdefault(hromadas[number].katotth[:6], collections.Counter())[index] += 1
    by_code: dict[str, int] = {}
    for code, counter in votes.items():
        index, count = counter.most_common(1)[0]
        # Один голос — це може бути громада поза своїм районом, а не сам район.
        if count >= 2 or sum(counter.values()) == 1:
            by_code[code] = index
    taken = collections.Counter(by_code.values())
    doubled = [raions[index].title for index, count in taken.items() if count > 1]
    if doubled:
        raise SystemExit(f"Кілька кодів КАТОТТГ вказують на один район: {doubled}")

    outside: list[Hromada] = []
    for number, hromada in enumerate(hromadas):
        index = by_code.get(hromada.katotth[:6])
        if index is None:
            outside.append(hromada)
            continue
        if spatial.get(number) != index:
            print(f"За кодом КАТОТТГ: {hromada.title} → {raions[index].title}")
        hromada.raion = index
        hromada.oblast = raions[index].oblast
        raions[index].hromadas.append(hromada)
    return outside


def match(
    raions: list[Raion],
    districts: dict[str, dict[str, list[SourceCommunity]]],
    cities: dict[tuple[str, str], SourceCommunity],
) -> tuple[set[tuple[str, str]], list[str]]:
    """Проставляє громадам ідентифікатори джерела. Повертає використані записи ALIASES
    і громади джерела, які лишилися без пари."""
    used_aliases: set[tuple[str, str]] = set()
    left: list[str] = []
    for raion in raions:
        source = districts.get(raion.uid or "", {})
        taken: set[str] = set()
        groups: dict[str, list[Hromada]] = {}
        for hromada in raion.hromadas:
            groups.setdefault(key_of(hromada.title), []).append(hromada)

        for key, group in groups.items():
            candidates = source.get(key)
            if candidates is None and (raion.oblast, key) in ALIASES:
                candidates = source.get(ALIASES[(raion.oblast, key)])
                if candidates is not None:
                    used_aliases.add((raion.oblast, key))
            if candidates is None:
                city = cities.get((raion.oblast, key))
                urban = [h for h in group if " міська " in f" {norm(h.title)} "]
                if city is not None and len(urban) == 1:
                    urban[0].uid = city.uid
                    taken.add(city.uid)
                continue
            if len(group) == 1 and len(candidates) == 1:
                group[0].uid = candidates[0].uid
                taken.add(candidates[0].uid)
                continue
            # Однакові назви в одному районі: пару дає лише ознака «громада міста».
            for is_city in (True, False):
                ours = [h for h in group if (" міська " in f" {norm(h.title)} ") == is_city]
                theirs = [c for c in candidates if c.city == is_city]
                if len(ours) == 1 and len(theirs) == 1:
                    ours[0].uid = theirs[0].uid
                    taken.add(theirs[0].uid)

        for candidates in source.values():
            left.extend(
                f"{raion.title}: {c.title}" for c in candidates if c.uid not in taken
            )
    return used_aliases, left


def flat_ring(coords) -> list[float]:
    flat: list[float] = []
    last = None
    for lon, lat in coords:
        point = (round(lon, 3), round(lat, 3))
        if point != last:
            flat.extend(point)
            last = point
    return flat


def rings_of(geometry, *, holes: bool) -> tuple[list[list[float]], list[int]]:
    """Контури фігури плоским списком [довгота, широта, ...] і номери внутрішніх контурів.

    З [holes] до списку входять і внутрішні контури: вони йдуть одразу за своїм
    зовнішнім. Громада всередині іншої громади — це внутрішній контур довколишньої.
    """
    parts = list(geometry.geoms) if geometry.geom_type == "MultiPolygon" else [geometry]
    rings: list[list[float]] = []
    inner: list[int] = []
    for part in sorted(parts, key=lambda p: -p.area):
        if part.geom_type != "Polygon" or part.is_empty:
            continue
        outer = flat_ring(part.exterior.coords)
        if len(outer) < 8:
            continue
        rings.append(outer)
        for contour in part.interiors if holes else []:
            flat = flat_ring(contour.coords)
            if len(flat) >= 8:
                inner.append(len(rings))
                rings.append(flat)
    return rings, inner


def label_of(geometry) -> list[float]:
    parts = list(geometry.geoms) if geometry.geom_type == "MultiPolygon" else [geometry]
    largest = max(parts, key=lambda p: p.area)
    point = polylabel(largest, tolerance=0.01)
    return [round(point.x, 3), round(point.y, 3)]


def oblast_file(oblast: str, raions: list[Raion]) -> dict:
    """Файл однієї області: райони (контур — об'єднання громад) і громади."""
    out_raions = []
    out_hromadas = []
    bounds = [180.0, 90.0, -180.0, -90.0]
    for raion in sorted(raions, key=lambda r: r.title):
        if not raion.hromadas:
            continue
        outline = unary_union([h.geometry for h in raion.hromadas])
        index = len(out_raions)
        out_raions.append(
            {
                "uid": raion.uid,
                "title": raion.title,
                "label": label_of(outline),
                "rings": rings_of(outline, holes=False)[0],
            }
        )
        west, south, east, north = outline.bounds
        bounds = [
            min(bounds[0], west),
            min(bounds[1], south),
            max(bounds[2], east),
            max(bounds[3], north),
        ]
        for hromada in sorted(raion.hromadas, key=lambda h: (h.title, h.katotth)):
            rings, inner = rings_of(hromada.geometry, holes=True)
            item = {
                "uid": hromada.uid,
                "raion": index,
                "title": hromada.title,
                "rings": rings,
            }
            if inner:
                item["holes"] = inner
            out_hromadas.append(item)
    return {
        "attribution": ATTRIBUTION,
        "oblast": oblast,
        "bounds": [round(value, 3) for value in bounds],
        "raions": out_raions,
        "hromadas": out_hromadas,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("hromadas", type=Path)
    parser.add_argument("asset", type=Path, help="app/assets/geo/ukraine.json")
    parser.add_argument("regions", type=Path)
    parser.add_argument("output", type=Path, help="тека app/assets/geo/hromadas")
    parser.add_argument("--interval", type=int, default=400, help="крок спрощення, метри")
    parser.add_argument("--mapshaper", default="mapshaper")
    args = parser.parse_args()

    features = json.loads(args.hromadas.read_text("utf-8"))["features"]
    # Без коду КАТОТТГ лишаються уламки меж сусідніх країн на краю знімка.
    named = [f for f in features if (f["properties"].get("katotth") or "").startswith("UA")]
    print(f"Громад у знімку: {len(named)}; фігур без коду КАТОТТГ: {len(features) - len(named)}")
    if args.interval > 0:
        named = simplify(named, args.interval, args.mapshaper)

    hromadas = [
        Hromada(
            title=f["properties"].get("name_uk") or f["properties"]["name"],
            katotth=f["properties"]["katotth"],
            geometry=shape(f["geometry"]).buffer(0),
        )
        for f in named
    ]
    raions = load_raions(args.asset)
    outside = assign_raions(hromadas, raions)
    print("Поза районами (регіони без карти громад):", [h.title for h in outside])

    districts, cities = load_source(args.regions)
    used_aliases, left = match(raions, districts, cities)

    stale = sorted(set(ALIASES) - used_aliases)
    if stale:
        print("Записи ALIASES, які не знадобилися:", stale)
    placed = [h for h in hromadas if h.raion >= 0]
    unmatched = [h for h in placed if h.uid is None]
    print(f"Громад на картах: {len(placed)}; з ідентифікатором джерела: "
          f"{len(placed) - len(unmatched)}; без пари: {len(unmatched)}")
    for hromada in sorted(unmatched, key=lambda h: (int(h.oblast), raions[h.raion].title)):
        print(f"  без пари: {raions[hromada.raion].title} — {hromada.title}")
    print(f"Громад джерела без пари: {len(left)}")
    for line in left:
        print(f"  лише в джерелі: {line}")
    uids = [h.uid for h in placed if h.uid is not None]
    if len(uids) != len(set(uids)):
        print("Один ідентифікатор джерела дістався кільком громадам")
        return 1

    args.output.mkdir(parents=True, exist_ok=True)
    by_oblast: dict[str, list[Raion]] = {}
    for raion in raions:
        by_oblast.setdefault(raion.oblast, []).append(raion)
    total = 0
    for oblast, items in sorted(by_oblast.items(), key=lambda kv: int(kv[0])):
        data = oblast_file(STATE_UIDS.get(oblast, oblast), items)
        if not data["hromadas"]:
            continue
        path = args.output / f"{oblast}.json"
        path.write_text(
            json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n", "utf-8"
        )
        total += path.stat().st_size
    print(f"Записано файлів: {len(list(args.output.glob('*.json')))}, разом {total // 1024} КБ")
    return 0


if __name__ == "__main__":
    sys.exit(main())
