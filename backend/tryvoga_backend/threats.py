"""Зведення загроз за типом і фільтр вмісту, який застосунок не показує.

Сервер нічого не додає від себе: назви типів — це переклад кодів з API,
а формулювання беруться з джерела без змін.
"""

from __future__ import annotations

import re
from collections.abc import Iterable
from dataclasses import dataclass, field
from datetime import UTC, datetime

from .models import Alert, RegionSummary, Threat, ThreatSummary

#: Українські назви типів загроз з документації API alerts.in.ua.
THREAT_LABELS: dict[str, str] = {
    "drones": "Безпілотники",
    "ballistic_missiles": "Балістичні ракети",
    "cruise_missiles": "Крилаті ракети",
    "unspecified_missiles": "Ракети",
    "guided_aerial_bombs": "Керовані авіабомби",
    "tactic_aircraft_activity": "Активність тактичної авіації",
    "strategic_aircraft_activity": "Активність стратегічної авіації",
    "mig31k_departure": "Зліт МіГ-31К",
    "unknown": "Загрозу не уточнено",
}
#: Назва для типів, яких ще немає в переліку: джерело може додати нові.
OTHER_LABEL = "Інша загроза"

#: Типи загроз, які сервер не віддає. Правило проєкту: застосунок не показує
#: відомостей про роботу протиповітряної оборони. Див. docs/legal.md.
HIDDEN_THREAT_TYPES = frozenset({"air_defense"})

_SENSITIVE = re.compile(r"\bппо\b|протиповітрян", re.IGNORECASE)

LEVEL_RANK = {"red": 2, "yellow": 1}
_FAR_FUTURE = datetime.max.replace(tzinfo=UTC)


def threat_label(threat_type: str) -> str:
    return THREAT_LABELS.get(threat_type, OTHER_LABEL)


def safe_text(text: str | None) -> str | None:
    """Повертає текст джерела, якщо в ньому немає згадок про роботу ППО."""
    if not text:
        return None
    if _SENSITIVE.search(text):
        return None
    return text


def visible_threats(alert: Alert) -> list[Threat]:
    return [t for t in alert.threats if t.threat_type not in HIDDEN_THREAT_TYPES]


def highest_level(levels: Iterable[str | None]) -> str | None:
    known = [level for level in levels if level]
    if not known:
        return None
    return max(known, key=lambda level: LEVEL_RANK.get(level, 0))


@dataclass
class _Group:
    levels: list[str | None] = field(default_factory=list)
    starts: list[datetime] = field(default_factory=list)
    locations: list[str] = field(default_factory=list)
    messages: list[str] = field(default_factory=list)


def _add_unique(items: list[str], value: str | None) -> None:
    if value and value not in items:
        items.append(value)


def summarize(alerts: Iterable[Alert]) -> RegionSummary:
    """Збирає загрози з усіх тривог регіону за типом."""
    groups: dict[str, _Group] = {}
    locations: list[str] = []
    notes: list[str] = []

    for alert in alerts:
        _add_unique(locations, alert.location_title)
        _add_unique(notes, safe_text(alert.notes))
        for threat in visible_threats(alert):
            group = groups.setdefault(threat.threat_type, _Group())
            group.levels.append(threat.level)
            if threat.started_at is not None:
                group.starts.append(threat.started_at)
            _add_unique(group.locations, alert.location_title)
            _add_unique(group.messages, safe_text(threat.source_message))

    threats = [
        ThreatSummary(
            threat_type=threat_type,
            label=threat_label(threat_type),
            level=highest_level(group.levels),
            started_at=min(group.starts) if group.starts else None,
            locations=group.locations,
            source_messages=group.messages,
        )
        for threat_type, group in groups.items()
    ]
    # Спершу найвищий рівень, далі загрози, що почалися раніше.
    threats.sort(
        key=lambda t: (
            -LEVEL_RANK.get(t.level or "", 0),
            t.started_at or _FAR_FUTURE,
            t.threat_type,
        )
    )
    return RegionSummary(threats=threats, locations=locations, notes=notes)
