#!/usr/bin/env python3
"""Збирає прототип: шаблон + база місць із сервера + контури областей."""
from __future__ import annotations

import json
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
HERE = Path(__file__).parent
DATA_DIR = REPO / "backend" / "tryvoga_backend" / "data"

SHORT = {
    "3": "Хмельницька", "4": "Вінницька", "5": "Рівненська", "8": "Волинська",
    "9": "Дніпропетровська", "10": "Житомирська", "11": "Закарпатська", "12": "Запорізька",
    "13": "Івано-Франківська", "14": "Київська", "15": "Кіровоградська", "16": "Луганська",
    "17": "Миколаївська", "18": "Одеська", "19": "Полтавська", "20": "Сумська",
    "21": "Тернопільська", "22": "Харківська", "23": "Херсонська", "24": "Черкаська",
    "25": "Чернігівська", "26": "Чернівецька", "27": "Львівська", "28": "Донецька",
    "29": "Крим", "30": "Севастополь", "31": "Київ",
}
MAP_SHORT = {
    "3": "Хмельницький", "4": "Вінниця", "5": "Рівне", "8": "Луцьк", "9": "Дніпро",
    "10": "Житомир", "11": "Ужгород", "12": "Запоріжжя", "13": "Франківськ", "14": "Київщина",
    "15": "Кропивницький", "16": "Луганщина", "17": "Миколаїв", "18": "Одеса", "19": "Полтава",
    "20": "Суми", "21": "Тернопіль", "22": "Харків", "23": "Херсон", "24": "Черкаси",
    "25": "Чернігів", "26": "Чернівці", "27": "Львів", "28": "Донеччина", "29": "Крим",
}


def main() -> int:
    geo = json.loads((REPO / "app/assets/geo/ukraine.json").read_text(encoding="utf-8"))
    oblasts = []
    for o in geo["oblasts"]:
        rings = [[round(v, 2) for v in ring] for ring in o["rings"]]
        oblasts.append({"uid": o["uid"], "title": o["title"], "short": MAP_SHORT.get(o["uid"], ""),
                        "label": o["label"], "rings": rings})
    geo_out = {"bounds": geo["bounds"], "oblasts": oblasts}

    titles = {o["uid"]: o["title"] for o in geo["oblasts"]}
    regions = {}
    places_total = 0
    checked_at = None
    for uid, title in titles.items():
        path = DATA_DIR / "places" / f"{uid}.json"
        data = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {
            "oblast": {"channels": [], "links": []}, "places": []}
        checked_at = data.get("checked_at") or checked_at

        def channels(items, scope):
            out = []
            for c in items:
                out.append({**c, "kind": "official" if c["category"] == "official" else "unofficial",
                            "scope": scope})
            out.sort(key=lambda c: (c["kind"] != "official", -(c.get("score") or 0),
                                    -(c.get("subscribers") or 0)))
            return out

        places = sorted(data.get("places", []), key=lambda p: (p["kind"] != "oblast_center", p["name"]))
        regions[uid] = {
            "title": title, "short": SHORT[uid],
            "oblast": {"channels": channels(data["oblast"]["channels"], "region"),
                       "links": data["oblast"].get("links", [])},
            "places": [{**p, "channels": channels(p["channels"], "place")} for p in places],
        }
        places_total += len(places)
    national_path = DATA_DIR / "national.json"
    national = json.loads(national_path.read_text(encoding="utf-8"))["channels"] if national_path.exists() else []
    # Офіційний серед загальнонаціональних — канал органу влади (Повітряні сили).
    national = [{**c, "kind": "official" if c.get("category") == "official" else "unofficial",
                 "scope": "national"} for c in national]
    national.sort(key=lambda c: -(c.get("score") or 0))

    report_path = REPO / "data/places-source/report.json"
    report = json.loads(report_path.read_text(encoding="utf-8")) if report_path.exists() else {}
    meta = {
        "checked_at": checked_at or "2026-11-25",
        "kept": report.get("kept", 0),
        "rejected_total": sum(report.get("rejected_by_reason", {}).values()),
        "places": places_total,
        "note": ("Неофіційні канали — це те, що «кажуть»: їхні повідомлення ніхто не перевіряє, "
                 "і вони не є статусом тривоги. Офіційні канали й сайти позначено окремо."),
    }
    # Одна назва на хендл: та сама в рядку й у шторці.
    titles: dict[str, str] = {}
    def unify(items):
        for c in items:
            c["title"] = titles.setdefault(c["handle"].lower(), c["title"])
    for r in regions.values():
        unify(r["oblast"]["channels"])
        for p in r["places"]:
            unify(p["channels"])
    unify(national)
    data_out = {"regions": regions, "national": national, "meta": meta}
    html = (HERE / "prototype-template.html").read_text(encoding="utf-8")
    html = html.replace("/*__DATA__*/null", json.dumps(data_out, ensure_ascii=False, separators=(",", ":")))
    html = html.replace("/*__GEO__*/null", json.dumps(geo_out, ensure_ascii=False, separators=(",", ":")))
    out = HERE / "prototype.html"
    out.write_text(html, encoding="utf-8")
    print(out, len(html) // 1024, "KB", "places:", places_total)
    return 0


if __name__ == "__main__":
    sys.exit(main())
