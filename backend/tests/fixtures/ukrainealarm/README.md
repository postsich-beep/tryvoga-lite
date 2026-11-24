# Знімок відповідей API «Повітряна тривога» v3

Справжні відповіді дзеркала `https://siren.pp.ua/api/v3`, зняті 24 листопада 2026 року
о 17:43 UTC (19:43 за Києвом) запуском `source-snapshot` у GitHub Actions.
Файли не редагувалися.

| Файл | Запит |
| --- | --- |
| `regions.json` | `regions` — дерево регіонів |
| `alerts.json` | `alerts` — усі чинні тривоги на момент знімка |
| `alerts_status.json` | `alerts/status` — лічильник змін |

Оновити: запустити `source-snapshot` вручну й замінити файли вмістом артефакту.
Після оновлення `alerts.json` числа в `tests/test_ukrainealarm.py` треба звірити заново.
