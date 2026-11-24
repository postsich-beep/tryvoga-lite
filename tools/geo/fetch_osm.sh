#!/usr/bin/env bash
# Вибирає з даних OpenStreetMap межі областей (admin_level=4) і районів (admin_level=6)
# України, а також громад (admin_level=7), і грубо спрощує їх.
# Результат: coarse.geojson і hromadas.geojson у поточній теці.
# Дані © учасники OpenStreetMap, ліцензія ODbL.
set -euo pipefail

# Сервери Overpass для такого запиту надто повільні, тому береться готовий
# знімок України від Geofabrik і з нього вибираються адміністративні межі.
AGENT="chutky-geo-build/0.1 (+https://github.com/postsich-beep/tryvoga-lite)"
EXTRACT="https://download.geofabrik.de/europe/ukraine-latest.osm.pbf"

command -v osmium > /dev/null || { sudo apt-get update -qq; sudo apt-get install -y -qq osmium-tool; }

curl -sS --fail -L -m 2400 -A "$AGENT" -o ukraine.osm.pbf "$EXTRACT"
ls -l ukraine.osm.pbf

osmium tags-filter ukraine.osm.pbf r/admin_level=4,6,7 -o admin.osm.pbf --overwrite
osmium export admin.osm.pbf --geometry-types=polygon --add-unique-id=type_id \
  -f geojson -o full.geojson --overwrite
ls -l admin.osm.pbf full.geojson

python3 - <<'PY'
import json

data = json.load(open("full.geojson", encoding="utf-8"))
kept = []
for feature in data["features"]:
    props = feature.get("properties") or {}
    geometry = feature.get("geometry") or {}
    if geometry.get("type") not in ("Polygon", "MultiPolygon"):
        continue
    if props.get("admin_level") not in ("4", "6", "7"):
        continue
    if props.get("boundary") != "administrative":
        continue
    kept.append(
        {
            "type": "Feature",
            "properties": {
                "osm_id": feature.get("id") or props.get("id"),
                "admin_level": props.get("admin_level"),
                "name": props.get("name"),
                "name_uk": props.get("name:uk"),
                "iso": props.get("ISO3166-2"),
                "katotth": props.get("katotth"),
            },
            "geometry": geometry,
        }
    )
print("областей:", sum(f["properties"]["admin_level"] == "4" for f in kept))
print("районів:", sum(f["properties"]["admin_level"] == "6" for f in kept))
print("громад:", sum(f["properties"]["admin_level"] == "7" for f in kept))


def save(name, levels):
    features = [f for f in kept if f["properties"]["admin_level"] in levels]
    with open(name, "w", encoding="utf-8") as out:
        json.dump({"type": "FeatureCollection", "features": features}, out, ensure_ascii=False)


# Області й райони — для карти країни; громади — для карт областей.
save("filtered.geojson", ("4", "6"))
save("filtered_hromadas.geojson", ("7",))
PY

npx -y mapshaper filtered.geojson -simplify dp interval=120 keep-shapes -o precision=0.0001 format=geojson coarse.geojson
npx -y mapshaper filtered_hromadas.geojson -simplify dp interval=250 keep-shapes -o precision=0.001 format=geojson hromadas.geojson
ls -l coarse.geojson hromadas.geojson
