"""Останній знімок тривог у пам'яті та розрахунок статусу регіону."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime

from .models import (
    Alert,
    AlertOut,
    ErrorInfo,
    Health,
    RegionRef,
    RegionState,
    RegionStatus,
    SourceInfo,
    ThreatOut,
)
from .regions import OBLASTS

_LEVEL_RANK = {"red": 2, "yellow": 1}


class NoData(Exception):
    """Сервер не має придатних даних: їх ще не було або вони надто старі."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


class UnknownRegion(KeyError):
    """Запитано ідентифікатор, якого немає в переліку областей."""


@dataclass(frozen=True)
class Snapshot:
    alerts: tuple[Alert, ...]
    #: Коли джерело востаннє підтвердило ці дані (відповідь 200 або 304).
    checked_at: datetime
    #: Сире значення Last-Modified для наступного запиту.
    last_modified: str | None
    changed_at: datetime | None
    disclaimer: str | None


def _parse_http_date(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        parsed = parsedate_to_datetime(value)
    except (TypeError, ValueError):
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=UTC)
    return parsed.astimezone(UTC)


def _highest_level(alerts: list[Alert]) -> str | None:
    levels = [a.alert_level for a in alerts if a.alert_level]
    if not levels:
        return None
    return max(levels, key=lambda level: _LEVEL_RANK.get(level, 0))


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
        notes=alert.notes,
        threats=[
            ThreatOut(
                threat_type=t.threat_type,
                level=t.level,
                started_at=t.started_at,
                source_message=t.source_message,
            )
            for t in alert.threats
        ],
    )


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
        demo: bool,
        stale_after: float,
        max_age: float,
    ) -> None:
        self.source_name = source_name
        self.source_url = source_url
        self.demo = demo
        self._stale_after = stale_after
        self._max_age = max_age
        self._snapshot: Snapshot | None = None
        self._last_error: ErrorInfo | None = None

    # --- запис ---------------------------------------------------------------------

    @property
    def last_modified(self) -> str | None:
        return self._snapshot.last_modified if self._snapshot else None

    def replace(
        self,
        alerts: tuple[Alert, ...],
        *,
        now: datetime,
        last_modified: str | None,
        disclaimer: str | None,
    ) -> None:
        self._snapshot = Snapshot(
            alerts=alerts,
            checked_at=now,
            last_modified=last_modified,
            changed_at=_parse_http_date(last_modified),
            disclaimer=disclaimer,
        )
        self._last_error = None

    def confirm(self, now: datetime) -> None:
        """Джерело відповіло «не змінено»: дані ті самі, але знову свіжі."""
        if self._snapshot is None:
            return
        snap = self._snapshot
        self._snapshot = Snapshot(
            alerts=snap.alerts,
            checked_at=now,
            last_modified=snap.last_modified,
            changed_at=snap.changed_at,
            disclaimer=snap.disclaimer,
        )
        self._last_error = None

    def record_error(self, kind: str, now: datetime) -> None:
        self._last_error = ErrorInfo(kind=kind, at=now)

    # --- читання -------------------------------------------------------------------

    def _age(self, now: datetime) -> float | None:
        if self._snapshot is None:
            return None
        return (now - self._snapshot.checked_at).total_seconds()

    def region_status(self, uid: str, now: datetime) -> RegionStatus:
        title = OBLASTS.get(uid)
        if title is None:
            raise UnknownRegion(uid)
        if self.source_name is None:
            raise NoData("not_configured", "Джерело даних не налаштоване: немає токена.")

        snap = self._snapshot
        age = self._age(now)
        if snap is None or age is None:
            raise NoData("no_data", "Сервер ще не отримав даних від джерела.")
        if age > self._max_age:
            raise NoData("too_old", "Дані надто старі: джерело давно не відповідає.")

        in_region = [a for a in snap.alerts if a.belongs_to(uid, title)]
        whole = [a for a in in_region if a.covers_whole(uid)]

        status: RegionState
        if whole:
            status, defining = "active", whole
        elif in_region:
            status, defining = "partial", in_region
        else:
            status, defining = "none", []

        started = [a.started_at for a in defining if a.started_at is not None]

        return RegionStatus(
            region=RegionRef(uid=uid, title=title),
            status=status,
            alert_level=_highest_level(defining),
            alert_types=sorted({a.alert_type for a in in_region}),
            started_at=min(started) if started else None,
            alerts=[_alert_out(a) for a in in_region],
            source=SourceInfo(
                name=self.source_name,
                url=self.source_url or "",
                checked_at=snap.checked_at,
                changed_at=snap.changed_at,
                stale=age > self._stale_after,
                demo=self.demo,
            ),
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
            demo=self.demo,
            checked_at=self._snapshot.checked_at if self._snapshot else None,
            last_error=self._last_error,
        )
