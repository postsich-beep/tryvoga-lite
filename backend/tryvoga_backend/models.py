"""Моделі даних: те, що приходить із джерела, і те, що сервер віддає застосунку."""

from __future__ import annotations

from datetime import UTC, datetime
from typing import Annotated, Any, Literal

from pydantic import BaseModel, BeforeValidator, ConfigDict, field_validator


def _lenient_datetime(value: Any) -> datetime | None:
    """Повертає час у UTC або None, якщо значення не вдалося розібрати."""
    if value is None or value == "":
        return None
    if isinstance(value, datetime):
        parsed = value
    elif isinstance(value, str):
        try:
            parsed = datetime.fromisoformat(value.strip())
        except ValueError:
            return None
    else:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=UTC)
    return parsed.astimezone(UTC)


def _optional_str(value: Any) -> str | None:
    """Ідентифікатори приходять то числом, то рядком: зводимо до рядка."""
    if value is None or isinstance(value, bool):
        return None
    text = str(value).strip()
    return text or None


def _str_or_unknown(value: Any) -> str:
    return _optional_str(value) or "unknown"


LenientDatetime = Annotated[datetime | None, BeforeValidator(_lenient_datetime)]
OptionalStr = Annotated[str | None, BeforeValidator(_optional_str)]
KnownStr = Annotated[str, BeforeValidator(_str_or_unknown)]


class Threat(BaseModel):
    """Окрема загроза в межах тривоги, як її описало джерело."""

    model_config = ConfigDict(extra="ignore")

    threat_type: KnownStr = "unknown"
    level: OptionalStr = None
    started_at: LenientDatetime = None
    source_message: OptionalStr = None


class Alert(BaseModel):
    """Активна тривога з API alerts.in.ua.

    Поля навмисно необов'язкові: джерело може додати нові типи чи змінити формат,
    і через це сервер не повинен загубити чинну тривогу.
    """

    model_config = ConfigDict(extra="ignore")

    location_uid: OptionalStr = None
    location_title: OptionalStr = None
    location_type: KnownStr = "unknown"
    location_oblast: OptionalStr = None
    location_oblast_uid: OptionalStr = None
    location_raion: OptionalStr = None
    alert_type: KnownStr = "unknown"
    alert_level: OptionalStr = None
    started_at: LenientDatetime = None
    updated_at: LenientDatetime = None
    finished_at: LenientDatetime = None
    notes: OptionalStr = None
    threats: list[Threat] = []

    @field_validator("threats", mode="before")
    @classmethod
    def _only_threat_objects(cls, value: Any) -> list[Any]:
        if not isinstance(value, list):
            return []
        return [item for item in value if isinstance(item, dict)]

    def belongs_to(self, region_uid: str, region_title: str) -> bool:
        """Чи стосується тривога регіону: уся область або її частина."""
        if self.location_uid == region_uid or self.location_oblast_uid == region_uid:
            return True
        return self.location_oblast_uid is None and self.location_oblast == region_title

    def covers_whole(self, region_uid: str) -> bool:
        return self.location_uid == region_uid


def parse_alerts(payload: Any) -> tuple[Alert, ...]:
    """Розбирає відповідь /v1/alerts/active.json.

    Неочікуваний формат — це помилка, а не «тривог немає»: інакше збій джерела
    виглядав би як відбій.
    """
    if not isinstance(payload, dict) or not isinstance(payload.get("alerts"), list):
        raise ValueError("у відповіді немає списку alerts")

    alerts: list[Alert] = []
    for item in payload["alerts"]:
        if not isinstance(item, dict):
            raise ValueError("запис тривоги не є об'єктом")
        alert = Alert.model_validate(item)
        if alert.location_uid is None and alert.location_title is None:
            raise ValueError("запис тривоги без локації")
        if alert.finished_at is None:
            alerts.append(alert)
    return tuple(alerts)


# --- Те, що сервер віддає застосунку -------------------------------------------------


class ThreatOut(BaseModel):
    threat_type: str
    level: str | None
    started_at: datetime | None
    source_message: str | None


class AlertOut(BaseModel):
    location_uid: str | None
    location_title: str | None
    location_type: str
    location_raion: str | None
    alert_type: str
    alert_level: str | None
    started_at: datetime | None
    updated_at: datetime | None
    notes: str | None
    threats: list[ThreatOut]


class RegionRef(BaseModel):
    uid: str
    title: str


class SourceInfo(BaseModel):
    """Звідки дані й наскільки вони свіжі. Застосунок показує це користувачеві."""

    name: str
    url: str
    #: Коли сервер востаннє отримав підтвердження від джерела.
    checked_at: datetime
    #: Коли дані востаннє змінилися на боці джерела, якщо воно це повідомило.
    changed_at: datetime | None
    #: True, якщо підтвердження давно не було: статус може бути неактуальним.
    stale: bool
    #: True, якщо це демонстраційні дані, а не справжні.
    demo: bool


RegionState = Literal["none", "partial", "active"]


class RegionStatus(BaseModel):
    region: RegionRef
    #: none — тривог немає; partial — тривога в частині області; active — в усій області.
    status: RegionState
    alert_level: str | None
    alert_types: list[str]
    started_at: datetime | None
    alerts: list[AlertOut]
    source: SourceInfo
    disclaimer: str | None


class ErrorInfo(BaseModel):
    kind: str
    at: datetime


class Health(BaseModel):
    status: Literal["ok", "stale", "no_data", "not_configured"]
    source: str | None
    demo: bool
    checked_at: datetime | None
    last_error: ErrorInfo | None
