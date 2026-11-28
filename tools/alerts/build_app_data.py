"""Дані для швидкого старту застосунку, зібрані кодом сервера.

1. ``app/assets/alerts/regions.json`` — стисле дерево регіонів API «Повітряна тривога»:
   з ним застосунок сам розбирає відповідь дзеркала siren.pp.ua, поки сервер прокидається.
2. ``app/assets/places/<uid>.json`` — база міст і каналів кожної області, точно така,
   як відповідь сервера ``/v1/regions/<uid>/places``: екран області не чекає на сервер.
3. ``app/test/fixtures/mirror/`` — контракт: що відповідає сервер на ті самі знімки
   дзеркала. Тест застосунку перевіряє, що його розбір дає такий самий результат.

Запуск з кореня репозиторію (потрібен встановлений сервер: ``pip install -e backend``)::

    python tools/alerts/build_app_data.py

Дерево береться зі знімка ``backend/tests/fixtures/ukrainealarm/regions.json``.
Після оновлення знімка (робочий процес source-snapshot) запустити скрипт ще раз.
"""

from __future__ import annotations

import copy
import json
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

from tryvoga_backend.places import places_for
from tryvoga_backend.regions import OBLASTS
from tryvoga_backend.selection import MIRROR_NAME, MIRROR_URL
from tryvoga_backend.store import AlertStore, NoData, RegionNotCovered
from tryvoga_backend.ukrainealarm import RegionTree, parse_active_alerts

ROOT = Path(__file__).resolve().parents[2]
SNAPSHOT = ROOT / "backend/tests/fixtures/ukrainealarm"
ASSETS = ROOT / "app/assets"
CONTRACT = ROOT / "app/test/fixtures/mirror"

#: Момент знімка дзеркала (README знімка): 24.11.2026 17:43 UTC. Тести застосунку
#: мають той самий «зараз» (testNow у app/test/support.dart).
SNAPSHOT_NOW = datetime(2026, 11, 24, 17, 43, 30, tzinfo=UTC)


def _write(path: Path, data: Any, *, pretty: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(
        data,
        ensure_ascii=False,
        indent=1 if pretty else None,
        separators=None if pretty else (",", ":"),
    )
    path.write_text(text + "\n", encoding="utf-8")


def tree_asset(payload: Any) -> dict[str, Any]:
    tree = RegionTree.parse(payload)
    regions = {
        region_id: [r.uid, r.title, r.kind, r.oblast_uid, r.raion]
        for region_id, r in tree._regions.items()  # noqa: SLF001 — інструмент, не сервер
    }
    return {
        "about": "Дерево регіонів API «Повітряна тривога»: tools/alerts/build_app_data.py",
        # Порядок областей той самий, що на сервері: так застосунок будує ту саму карту.
        "oblasts": [[uid, title] for uid, title in OBLASTS.items()],
        "regions": regions,
        "ignored": sorted(tree._ignored),  # noqa: SLF001
    }


def _server_view(alerts_payload: Any, tree: RegionTree, now: datetime) -> dict[str, Any]:
    """Відповіді сервера на знімок: /v1/map і /v1/regions/<uid> для кожної області."""
    alerts, _ = parse_active_alerts(alerts_payload, tree)
    store = AlertStore(source_name=MIRROR_NAME, source_url=MIRROR_URL, stale_after=30, max_age=600)
    store.replace(alerts, now=now, uncovered=tree.uncovered, districts=tree.districts)
    regions: dict[str, Any] = {}
    for uid in OBLASTS:
        try:
            regions[uid] = store.region_status(uid, now).model_dump(mode="json")
        except RegionNotCovered:
            regions[uid] = {"error": "region_not_covered"}
        except NoData as exc:
            regions[uid] = {"error": exc.code}
    return {
        "now": now.isoformat().replace("+00:00", "Z"),
        "map": store.map_status(now).model_dump(mode="json"),
        "regions": regions,
    }


def synthetic_alerts(tree: RegionTree, real: list[Any]) -> list[Any]:
    """Випадки, яких немає в справжньому знімку: тривога в кожному районі області
    без тривоги на всю область, тестовий регіон, невідомий регіон і тип тривоги."""
    lviv_raions = sorted(tree.districts["27"])
    records: list[Any] = []
    for index, raion in enumerate(lviv_raions):
        minute = 10 + index * 3
        records.append(
            {
                "regionId": raion,
                "regionType": "District",
                "regionName": tree.get(raion).title,
                "lastUpdate": f"2026-11-24T17:{minute:02d}:00Z",
                "activeAlerts": [
                    {
                        "regionId": raion,
                        "regionType": "District",
                        "type": "AIR",
                        "lastUpdate": f"2026-11-24T17:{minute:02d}:00Z",
                        "activeAlertLevels": [
                            {"alertLevel": "Yellow" if index % 2 else "Red", "reason": "",
                             "createdAt": f"2026-11-24T17:{minute:02d}:30Z"},
                        ],
                    }
                ],
            }
        )
    records += [
        {
            "regionId": "0",
            "regionType": "State",
            "regionName": "Тестовий регіон",
            "activeAlerts": [{"regionId": "0", "type": "AIR", "activeAlertLevels": []}],
        },
        {
            "regionId": "999999",
            "regionType": "Community",
            "regionName": "Громада, якої немає в дереві",
            "activeAlerts": [
                {"regionId": "999999", "regionType": "Community", "type": "AIR",
                 "lastUpdate": "2026-11-24T17:00:00Z", "activeAlertLevels": []}
            ],
        },
    ]
    # Тривога нового типу в Запоріжжі (місто окремо від області) і примітка з ППО,
    # яку не можна показувати.
    records.append(
        {
            "regionId": "564",
            "regionType": "State",
            "regionName": "м. Запоріжжя",
            "activeAlerts": [
                {"regionId": "564", "type": "SOMETHING_NEW",
                 "lastUpdate": "2026-11-24T16:00:00.1234567Z",
                 "activeAlertLevels": [{"alertLevel": "Orange", "reason": "Працює ППО",
                                        "createdAt": "2026-11-24T15:59:00Z"}]},
                {"regionId": "564", "type": "ARTILLERY",
                 "lastUpdate": "2026-11-24T16:01:00Z",
                 "activeAlertLevels": [{"alertLevel": "Red", "reason": "Обстріл",
                                        "createdAt": "2026-11-24T16:01:00Z"}]},
            ],
        }
    )
    # Дублікат: громада повторює тривогу свого району.
    records.append(copy.deepcopy(records[0]))
    return records


def main() -> None:
    regions_payload = json.loads((SNAPSHOT / "regions.json").read_text(encoding="utf-8"))
    alerts_payload = json.loads((SNAPSHOT / "alerts.json").read_text(encoding="utf-8"))
    tree = RegionTree.parse(regions_payload)

    _write(ASSETS / "alerts/regions.json", tree_asset(regions_payload))

    for uid in OBLASTS:
        places = places_for(uid, area_ids=True)
        if places is not None:
            _write(ASSETS / f"places/{uid}.json", places.model_dump(mode="json"))

    synthetic = synthetic_alerts(tree, alerts_payload)
    _write(CONTRACT / "alerts_real.json", alerts_payload)
    _write(CONTRACT / "alerts_synthetic.json", synthetic, pretty=True)
    _write(CONTRACT / "expected_real.json", _server_view(alerts_payload, tree, SNAPSHOT_NOW))
    _write(
        CONTRACT / "expected_synthetic.json",
        _server_view(synthetic, tree, SNAPSHOT_NOW),
    )
    print(f"дерево: {len(tree)} регіонів; області без даних: {sorted(tree.uncovered)}")


if __name__ == "__main__":
    main()
