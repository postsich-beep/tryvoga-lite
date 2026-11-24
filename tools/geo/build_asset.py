#!/usr/bin/env python3
"""Збирає файл карти застосунку: app/assets/geo/ukraine.json.

Вхід:
  coarse.geojson — межі областей і районів з OpenStreetMap (tools/geo/fetch_osm.sh);
  regions.json   — дерево регіонів джерела тривог: з нього беруться ідентифікатори районів.

Район OpenStreetMap прив'язується до області за розташуванням, а до району джерела —
за назвою в межах цієї області. Район без пари лишається на карті без ідентифікатора.

Потрібні: Python із пакетом shapely та пакетом сервера, mapshaper (npm).
Дані © учасники OpenStreetMap, ліцензія ODbL.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

from shapely.geometry import mapping, shape
from shapely.ops import polylabel, unary_union
from tryvoga_backend.regions import OBLASTS
from tryvoga_backend.ukrainealarm import STATE_UIDS

#: Код ISO 3166-2 → ідентифікатор області на сервері.
ISO_TO_UID = {
    "UA-05": "4",
    "UA-07": "8",
    "UA-09": "16",
    "UA-12": "9",
    "UA-14": "28",
    "UA-18": "10",
    "UA-21": "11",
    "UA-23": "12",
    "UA-26": "13",
    "UA-30": "31",
    "UA-32": "14",
    "UA-35": "15",
    "UA-40": "30",
    "UA-43": "29",
    "UA-46": "27",
    "UA-48": "17",
    "UA-51": "18",
    "UA-53": "19",
    "UA-56": "5",
    "UA-59": "20",
    "UA-61": "21",
    "UA-63": "22",
    "UA-65": "23",
    "UA-68": "3",
    "UA-71": "24",
    "UA-74": "25",
    "UA-77": "26",
}
#: Області, які малюються однією фігурою: міста й Крим (районів Криму джерело не має).
SOLID = {"31", "30", "29"}
#: Перейменовані райони: (область, чинна назва) → назва в дереві джерела тривог.
RENAMED = {
    ("8", "Володимирський район"): "Володимир-Волинський район",
    ("16", "Сіверськодонецький район"): "Сєвєродонецький район",
    ("22", "Берестинський район"): "Красноградський район",
}
ATTRIBUTION = "© учасники OpenStreetMap, ліцензія ODbL"


def norm(name: str) -> str:
    """Назва для порівняння: різні апострофи й регістр не мають значення."""
    for mark in "’ʼ`′":
        name = name.replace(mark, "'")
    return " ".join(name.lower().split())


def load_tree(path: Path) -> dict[str, dict[str, str]]:
    """Область → {нормалізована назва району: ідентифікатор району}."""
    tree: dict[str, dict[str, str]] = {}
    titles: dict[str, str] = {}
    for state in json.loads(path.read_text("utf-8"))["states"]:
        uid = STATE_UIDS.get(state["regionId"], state["regionId"])
        for child in state.get("regionChildIds") or []:
            if child.get("regionType") == "District":
                tree.setdefault(uid, {})[norm(child["regionName"])] = child["regionId"]
                titles[child["regionId"]] = child["regionName"]
    tree["__titles__"] = titles
    return tree


def simplify(features: list[dict], interval: int, mapshaper: str) -> list[dict]:
    """Спрощує межі, зберігаючи спільні ділянки сусідніх фігур.

    Області й райони накладаються одне на одне, тому йдуть окремими шарами,
    але спрощуються разом: тоді межа області збігається з межами її районів.
    """
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        out = root / "out"
        out.mkdir()
        sources = []
        for kind in ("oblast", "raion"):
            path = root / f"{kind}.geojson"
            layer = [f for f in features if f["properties"]["kind"] == kind]
            path.write_text(
                json.dumps({"type": "FeatureCollection", "features": layer}, ensure_ascii=False),
                "utf-8",
            )
            sources.append(str(path))
        subprocess.run(  # noqa: S603 — аргументи задано в коді
            [
                mapshaper,
                "-i",
                *sources,
                "combine-files",
                "-simplify",
                "dp",
                f"interval={interval}",
                "keep-shapes",
                "-o",
                "precision=0.001",
                "format=geojson",
                str(out),
            ],
            check=True,
            capture_output=True,
        )
        result: list[dict] = []
        for path in sorted(out.iterdir()):
            result.extend(json.loads(path.read_text("utf-8"))["features"])
        return result


def rings_of(geometry: dict, min_share: float) -> list[list[float]]:
    """Зовнішні контури фігури плоским списком [довгота, широта, ...].

    Дрібні острови відкидаються: на карті країни їх не видно.
    """
    geom = shape(geometry)
    parts = list(geom.geoms) if geom.geom_type == "MultiPolygon" else [geom]
    parts = [p for p in parts if p.geom_type == "Polygon" and not p.is_empty]
    if not parts:
        return []
    largest = max(p.area for p in parts)
    rings: list[list[float]] = []
    for part in sorted(parts, key=lambda p: -p.area):
        if part.area < largest * min_share:
            continue
        flat: list[float] = []
        last = None
        for lon, lat in part.exterior.coords:
            point = (round(lon, 3), round(lat, 3))
            if point != last:
                flat.extend(point)
                last = point
        if len(flat) >= 8:
            rings.append(flat)
    return rings


def label_of(geometry: dict) -> list[float]:
    geom = shape(geometry)
    parts = list(geom.geoms) if geom.geom_type == "MultiPolygon" else [geom]
    largest = max(parts, key=lambda p: p.area)
    point = polylabel(largest, tolerance=0.01)
    return [round(point.x, 3), round(point.y, 3)]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("coarse", type=Path)
    parser.add_argument("regions", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--interval", type=int, default=700, help="крок спрощення, метри")
    parser.add_argument("--mapshaper", default="mapshaper")
    args = parser.parse_args()

    tree = load_tree(args.regions)
    district_titles = tree.pop("__titles__")
    source = json.loads(args.coarse.read_text("utf-8"))["features"]

    oblast_shapes: dict[str, object] = {}
    named: list[dict] = []
    for feature in source:
        props = feature["properties"]
        uid = ISO_TO_UID.get(props.get("iso") or "")
        if props["admin_level"] == "4" and uid is not None:
            oblast_shapes[uid] = shape(feature["geometry"])
            named.append(
                {
                    "type": "Feature",
                    "properties": {"kind": "oblast", "uid": uid, "oblast": uid},
                    "geometry": feature["geometry"],
                }
            )
    missing = sorted(set(OBLASTS) - set(oblast_shapes), key=int)
    if missing:
        print("Немає меж областей:", missing)
        return 1

    matched: set[str] = set()
    unmatched: list[str] = []
    for feature in source:
        props = feature["properties"]
        # Райони України мають код КАТОТТГ; без нього — райони за чужим поділом.
        if props["admin_level"] != "6" or not props.get("katotth"):
            continue
        geom = shape(feature["geometry"])
        probe = geom.representative_point()
        oblast = next((uid for uid, s in oblast_shapes.items() if s.contains(probe)), None)
        if oblast is None or oblast in SOLID:
            continue
        title = props.get("name_uk") or props.get("name") or ""
        source_title = RENAMED.get((oblast, title), title)
        district = tree.get(oblast, {}).get(norm(source_title))
        if district is None:
            unmatched.append(f"{OBLASTS[oblast]}: {title}")
        else:
            matched.add(district)
        named.append(
            {
                "type": "Feature",
                "properties": {"kind": "raion", "uid": district, "oblast": oblast, "title": title},
                "geometry": feature["geometry"],
            }
        )

    lost = sorted(set(district_titles) - matched, key=int)
    print("Районів на карті:", sum(f["properties"]["kind"] == "raion" for f in named))
    print("Райони карти без ідентифікатора джерела:", unmatched or "немає")
    print("Райони джерела без меж:", [district_titles[d] for d in lost] or "немає")

    simplified = simplify(named, args.interval, args.mapshaper)

    # Межа області в OpenStreetMap захоплює й море. Щоб контур області збігався
    # із суходолом, він складається з контурів її районів.
    by_oblast: dict[str, list] = {}
    for feature in simplified:
        props = feature["properties"]
        if props["kind"] == "raion":
            by_oblast.setdefault(props["oblast"], []).append(shape(feature["geometry"]).buffer(0))
    for feature in simplified:
        props = feature["properties"]
        if props["kind"] == "oblast" and props["uid"] in by_oblast:
            feature["geometry"] = mapping(unary_union(by_oblast[props["uid"]]).buffer(0))

    oblasts, raions = [], []
    for feature in simplified:
        props = feature["properties"]
        rings = rings_of(feature["geometry"], min_share=0.02)
        if not rings:
            print("Фігура зникла після спрощення:", props)
            return 1
        item = {
            "uid": props.get("uid"),
            "oblast": props["oblast"],
            "title": OBLASTS[props["uid"]] if props["kind"] == "oblast" else props["title"],
            "label": label_of(feature["geometry"]),
            "rings": rings,
        }
        if props["kind"] == "oblast":
            if props["uid"] in SOLID:
                item["solid"] = True
            oblasts.append(item)
        else:
            raions.append(item)

    oblasts.sort(key=lambda item: int(item["uid"]))
    raions.sort(key=lambda item: (int(item["oblast"]), item["title"]))
    lons = [v for item in oblasts for ring in item["rings"] for v in ring[0::2]]
    lats = [v for item in oblasts for ring in item["rings"] for v in ring[1::2]]
    asset = {
        "attribution": ATTRIBUTION,
        "bounds": [min(lons), min(lats), max(lons), max(lats)],
        "oblasts": oblasts,
        "raions": raions,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        json.dumps(asset, ensure_ascii=False, separators=(",", ":")) + "\n", "utf-8"
    )
    points = sum(len(ring) // 2 for item in oblasts + raions for ring in item["rings"])
    print(
        f"Записано {args.output}: {len(oblasts)} областей, {len(raions)} районів, "
        f"{points} точок, {args.output.stat().st_size // 1024} КБ"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
