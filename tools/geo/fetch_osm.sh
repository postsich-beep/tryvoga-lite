#!/usr/bin/env bash
# Завантажує з OpenStreetMap межі областей (admin_level=4) і районів (admin_level=6)
# України та грубо спрощує їх. Результат: coarse.geojson у поточній теці.
# Дані © учасники OpenStreetMap, ліцензія ODbL.
set -euo pipefail

QUERY='[out:json][timeout:900][maxsize:2000000000];
area["ISO3166-1"="UA"]["admin_level"="2"]->.ua;
relation(area.ua)["boundary"="administrative"]["admin_level"~"^(4|6)$"];
out geom;'

# Сервери Overpass відхиляють запити без зрозумілого підпису клієнта.
AGENT="chutky-geo-build/0.1 (+https://github.com/postsich-beep/tryvoga-lite)"

ok=""
for attempt in 1 2; do
  for endpoint in \
    https://overpass-api.de/api/interpreter \
    https://overpass.private.coffee/api/interpreter \
    https://overpass.kumi.systems/api/interpreter; do
    echo "Запит до $endpoint (спроба $attempt)"
    if curl -sS --fail -m 1200 -A "$AGENT" -o raw.json \
      --data-urlencode "data=$QUERY" "$endpoint" \
      && python3 -c 'import json,sys; d=json.load(open("raw.json")); sys.exit(0 if len(d.get("elements", [])) > 100 else 1)'; then
      ok="yes"
      break 2
    fi
    echo "Не вдалося: $(head -c 300 raw.json 2>/dev/null | tr '\n' ' ')"
    sleep 15
  done
done
[ -n "$ok" ] || { echo "Жоден сервер Overpass не відповів"; exit 1; }
ls -l raw.json

NODE_OPTIONS=--max-old-space-size=12288 npx -y osmtogeojson raw.json > full.geojson
ls -l full.geojson

python3 - <<'PY'
import json

data = json.load(open("full.geojson", encoding="utf-8"))
kept = []
for feature in data["features"]:
    props = feature.get("properties") or {}
    geometry = feature.get("geometry") or {}
    if geometry.get("type") not in ("Polygon", "MultiPolygon"):
        continue
    if props.get("admin_level") not in ("4", "6"):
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
json.dump({"type": "FeatureCollection", "features": kept}, open("filtered.geojson", "w", encoding="utf-8"), ensure_ascii=False)
PY

npx -y mapshaper filtered.geojson -simplify dp interval=120 keep-shapes -o precision=0.0001 format=geojson coarse.geojson
ls -l coarse.geojson
