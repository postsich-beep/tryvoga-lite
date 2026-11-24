"""Останній знімок тривог у пам'яті та розрахунок статусу регіону."""

from __future__ import annotations

import dataclasses
from collections.abc import Mapping
from dataclasses import dataclass, field
from datetime import datetime

from .models import (
    Alert,
    AlertOut,
    ErrorInfo,
    Health,
    MapArea,
    MapOblast,
    MapStatus,
    RegionRef,
    RegionState,
    RegionStatus,
    SourceInfo,
    ThreatOut,
)
from .regions import OBLASTS
from .threats import highest_level, safe_text, summarize, visible_threats


class NoData(Exception):
    """Сервер не має придатних даних: їх ще не було або вони надто старі."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


class UnknownRegion(KeyError):
    """Запитано ідентифікатор, якого немає в переліку областей."""


class RegionNotCovered(Exception):
    """Регіон є в переліку, але чинне джерело не має про нього даних.

    Відповісти «тривог немає» тут не можна: сервер цього не знає.
    """


@dataclass(frozen=True)
class Snapshot:
    alerts: tuple[Alert, ...]
    #: Коли джерело востаннє підтвердило ці дані.
    checked_at: datetime
    #: Позначка версії від джерела для наступного запиту.
    version: str | None
    changed_at: datetime | None
    disclaimer: str | None
    uncovered: frozenset[str] = frozenset()
    districts: Mapping[str, frozenset[str]] = field(default_factory=dict)


def _alert_out(alert: Alert) -> AlertOut:
    return AlertOut(
        location_uid=alert.location_uid,
        location_title=alert.location_title,
        location_type=alert.location_type,
        location_raion=alert.location_raion,
        alert_type=alert.alert_type,
        alert_level=alert.alert_level,
        started_at=alert.started_at,
        updated_at=alert.updated_at,
        notes=safe_text(alert.notes),
        threats=[
            ThreatOut(
                threat_type=t.threat_type,
                level=t.level,
                started_at=t.started_at,
                source_message=safe_text(t.source_message),
            )
            for t in visible_threats(alert)
        ],
    )


def _earliest(alerts: list[Alert]) -> datetime | None:
    started = [a.started_at for a in alerts if a.started_at is not None]
    return min(started) if started else None


def _covered_since(alerts: list[Alert]) -> datetime | None:
    """Відколи тривога є в кожному районі: момент, коли приєднався останній район."""
    first: dict[str | None, datetime] = {}
    for alert in alerts:
        if alert.started_at is None:
            continue
        known = first.get(alert.location_uid)
        if known is None or alert.started_at < known:
            first[alert.location_uid] = alert.started_at
    if {a.location_uid for a in alerts} - set(first):
        return None
    return max(first.values()) if first else None


_OBLAST_BY_TITLE = {title: uid for uid, title in OBLASTS.items()}


def _oblast_uid(alert: Alert) -> str | None:
    """Область тривоги за переліком сервера або None, якщо її не вдалося визначити."""
    if alert.location_oblast_uid in OBLASTS:
        return alert.location_oblast_uid
    if alert.location_uid in OBLASTS:
        return alert.location_uid
    if alert.location_oblast_uid is None and alert.location_oblast is not None:
        return _OBLAST_BY_TITLE.get(alert.location_oblast)
    return None


@dataclass(frozen=True)
class _RegionView:
    status: RegionState
    #: Тривоги, що визначають статус і його рівень.
    defining: list[Alert]
    #: Усі тривоги в межах регіону.
    in_region: list[Alert]
    started_at: datetime | None


def _region_view(snap: Snapshot, uid: str, title: str) -> _RegionView:
    in_region = [a for a in snap.alerts if a.belongs_to(uid, title)]
    whole = [a for a in in_region if a.covers_whole(uid)]
    districts = snap.districts.get(uid, frozenset())
    by_district = [a for a in in_region if a.location_uid in districts]

    if whole:
        return _RegionView("active", whole, in_region, _earliest(whole))
    if districts and {a.location_uid for a in by_district} == districts:
        # Окремої тривоги на всю область немає, але тривога є в кожному районі.
        return _RegionView("active", by_district, in_region, _covered_since(by_district))
    if in_region:
        return _RegionView("partial", in_region, in_region, _earliest(in_region))
    return _RegionView("none", [], in_region, None)


class AlertStore:
    """Зберігає останній знімок і відповідає на запитання про регіон.

    Якщо джерело мовчить, старий знімок лишається, але позначається застарілим,
    а згодом узагалі перестає віддаватися: застарілий «відбій» небезпечніший за помилку.
    """

    def __init__(
        self,
        *,
        source_name: str | None,
        source_url: str | None,
        stale_after: float,
        max_age: float,
    ) -> None:
        self.source_name = source_name
        self.source_url = source_url
        self._stale_after = stale_after
        self._max_age = max_age
        self._snapshot: Snapshot | None = None
        self._last_error: ErrorInfo | None = None

    # --- запис ---------------------------------------------------------------------

    @property
    def version(self) -> str | None:
        return self._snapshot.version if self._snapshot else None

    def replace(
        self,
        alerts: tuple[Alert, ...],
        *,
        now: datetime,
        version: str | None = None,
        changed_at: datetime | None = None,
        disclaimer: str | None = None,
        uncovered: frozenset[str] = frozenset(),
        districts: Mapping[str, frozenset[str]] | None = None,
    ) -> None:
        self._snapshot = Snapshot(
            alerts=alerts,
            checked_at=now,
            version=version,
            changed_at=changed_at,
            disclaimer=disclaimer,
            uncovered=uncovered,
            districts=districts or {},
        )
        self._last_error = None

    def confirm(self, now: datetime) -> None:
        """Джерело відповіло «не змінено»: дані ті самі, але знову свіжі."""
        if self._snapshot is None:
            return
        snap = self._snapshot
        self._snapshot = dataclasses.replace(snap, checked_at=now)
        self._last_error = None

    def record_error(self, kind: str, now: datetime) -> None:
        self._last_error = ErrorInfo(kind=kind, at=now)

    # --- читання -------------------------------------------------------------------

    def _age(self, now: datetime) -> float | None:
        if self._snapshot is None:
            return None
        return (now - self._snapshot.checked_at).total_seconds()

    def _fresh_snapshot(self, now: datetime) -> tuple[Snapshot, float]:
        """Знімок і його вік. Якщо придатних даних немає — NoData."""
        if self.source_name is None:
            raise NoData("not_configured", "Джерело даних не налаштоване.")
        snap = self._snapshot
        age = self._age(now)
        if snap is None or age is None:
            raise NoData("no_data", "Сервер ще не отримав даних від джерела.")
        if age > self._max_age:
            raise NoData("too_old", "Дані надто старі: джерело давно не відповідає.")
        return snap, age

    def _source_info(self, snap: Snapshot, age: float) -> SourceInfo:
        return SourceInfo(
            name=self.source_name or "",
            url=self.source_url or "",
            checked_at=snap.checked_at,
            changed_at=snap.changed_at,
            stale=age > self._stale_after,
        )

    def region_status(self, uid: str, now: datetime) -> RegionStatus:
        title = OBLASTS.get(uid)
        if title is None:
            raise UnknownRegion(uid)
        snap, age = self._fresh_snapshot(now)
        if uid in snap.uncovered:
            raise RegionNotCovered(uid)

        view = _region_view(snap, uid, title)
        return RegionStatus(
            region=RegionRef(uid=uid, title=title),
            status=view.status,
            alert_level=highest_level(a.alert_level for a in view.defining),
            alert_types=sorted({a.alert_type for a in view.in_region}),
            started_at=view.started_at,
            summary=summarize(view.in_region),
            alerts=[_alert_out(a) for a in view.in_region],
            source=self._source_info(snap, age),
            disclaimer=snap.disclaimer,
        )

    def map_status(self, now: datetime) -> MapStatus:
        """Стан усіх областей і локації з тривогою: дані для карти України."""
        snap, age = self._fresh_snapshot(now)

        oblasts: list[MapOblast] = []
        for uid, title in OBLASTS.items():
            if uid in snap.uncovered:
                # Про регіон немає даних: «тривог немає» тут було б вигадкою.
                oblasts.append(
                    MapOblast(
                        uid=uid,
                        title=title,
                        covered=False,
                        status=None,
                        alert_level=None,
                        started_at=None,
                    )
                )
                continue
            view = _region_view(snap, uid, title)
            oblasts.append(
                MapOblast(
                    uid=uid,
                    title=title,
                    covered=True,
                    status=view.status,
                    alert_level=highest_level(a.alert_level for a in view.defining),
                    started_at=view.started_at,
                )
            )

        by_location: dict[str, list[Alert]] = {}
        oblast_of: dict[str, str] = {}
        for alert in snap.alerts:
            oblast_uid = _oblast_uid(alert)
            if alert.location_uid is None or oblast_uid is None:
                continue
            by_location.setdefault(alert.location_uid, []).append(alert)
            oblast_of[alert.location_uid] = oblast_uid

        areas = [
            MapArea(
                uid=uid,
                title=items[0].location_title,
                type=items[0].location_type,
                oblast_uid=oblast_of[uid],
                raion=items[0].location_raion,
                alert_level=highest_level(a.alert_level for a in items),
                alert_types=sorted({a.alert_type for a in items}),
                started_at=_earliest(items),
            )
            for uid, items in by_location.items()
        ]

        return MapStatus(
            oblasts=oblasts,
            areas=areas,
            source=self._source_info(snap, age),
            disclaimer=snap.disclaimer,
        )

    def health(self, now: datetime) -> Health:
        age = self._age(now)
        if self.source_name is None:
            status = "not_configured"
        elif age is None or age > self._max_age:
            status = "no_data"
        elif age > self._stale_after:
            status = "stale"
        else:
            status = "ok"
        return Health(
            status=status,
            source=self.source_name,
            checked_at=self._snapshot.checked_at if self._snapshot else None,
            last_error=self._last_error,
        )
