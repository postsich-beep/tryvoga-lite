"""Джерела даних про тривоги: спільні типи та клієнт публічного API alerts.in.ua.

Клієнт формату офіційного API «Повітряна тривога» лежить у модулі ukrainealarm.
"""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from typing import Protocol

import httpx2

from . import __version__
from .models import Alert, parse_alerts

USER_AGENT = f"chutky-backend/{__version__}"
ACTIVE_ALERTS_PATH = "/v1/alerts/active.json"


class SourceError(Exception):
    """Джерело не віддало придатних даних."""

    kind = "unavailable"


class SourceAuthError(SourceError):
    """Токен відсутній, неправильний, відкликаний або прострочений (HTTP 401)."""

    kind = "auth"


class SourceForbidden(SourceError):
    """IP-адресу заблоковано або API недоступне в цій країні (HTTP 403)."""

    kind = "forbidden"


class SourceRateLimited(SourceError):
    """Перевищено ліміт запитів (HTTP 429)."""

    kind = "rate_limited"


class SourceUnavailable(SourceError):
    """Мережева помилка, збій сервера джерела або неочікуваний формат відповіді."""

    kind = "unavailable"


def raise_for_status(status: int) -> None:
    """Перетворює код відповіді джерела на помилку відповідного виду."""
    if status == 401:
        raise SourceAuthError("HTTP 401")
    if status == 403:
        raise SourceForbidden("HTTP 403")
    if status == 429:
        raise SourceRateLimited("HTTP 429")
    if status != 200:
        raise SourceUnavailable(f"HTTP {status}")


def parse_http_date(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        parsed = parsedate_to_datetime(value)
    except (TypeError, ValueError):
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=UTC)
    return parsed.astimezone(UTC)


@dataclass(frozen=True)
class FetchResult:
    #: True, якщо джерело підтвердило, що дані не змінилися.
    not_modified: bool
    alerts: tuple[Alert, ...] = ()
    #: Позначка версії даних. Сервер її не розбирає, а повертає джерелу в наступному запиті.
    version: str | None = None
    #: Коли дані востаннє змінилися на боці джерела, якщо воно це повідомило.
    changed_at: datetime | None = None
    disclaimer: str | None = None
    #: Області з переліку сервера, про які це джерело даних не має.
    uncovered: frozenset[str] = frozenset()
    #: Райони кожної області, якщо джерело їх повідомляє: ідентифікатор області →
    #: ідентифікатори районів. Потрібно, щоб побачити, що тривога в усіх районах.
    districts: Mapping[str, frozenset[str]] = field(default_factory=dict)


class AlertSource(Protocol):
    name: str
    url: str

    async def fetch(self, version: str | None) -> FetchResult: ...

    async def aclose(self) -> None: ...


class AlertsInUaSource:
    """Клієнт публічного API alerts.in.ua.

    Токен передається лише в заголовку Authorization: так він не потрапляє
    в адресу запиту, а отже і в журнали.
    """

    name = "alerts.in.ua"
    url = "https://alerts.in.ua"

    def __init__(
        self,
        token: str,
        base_url: str,
        *,
        timeout: float = 8.0,
        client: httpx2.AsyncClient | None = None,
    ) -> None:
        self._token = token
        self._endpoint = base_url.rstrip("/") + ACTIVE_ALERTS_PATH
        self._timeout = timeout
        self._client = client

    def _http(self) -> httpx2.AsyncClient:
        # З'єднання створюється під час першого запиту, а не під час імпорту модуля.
        if self._client is None:
            self._client = httpx2.AsyncClient(timeout=self._timeout)
        return self._client

    async def aclose(self) -> None:
        if self._client is not None:
            await self._client.aclose()
            self._client = None

    async def fetch(self, version: str | None) -> FetchResult:
        # Версія даних для цього джерела — значення заголовка Last-Modified.
        headers = {
            "Authorization": f"Bearer {self._token}",
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        }
        if version:
            headers["If-Modified-Since"] = version

        try:
            response = await self._http().get(self._endpoint, headers=headers)
        except httpx2.HTTPError as exc:
            raise SourceUnavailable(type(exc).__name__) from exc

        if response.status_code == 304:
            return FetchResult(not_modified=True, version=version)
        raise_for_status(response.status_code)

        try:
            payload = response.json()
            alerts = parse_alerts(payload)
        except ValueError as exc:
            raise SourceUnavailable("неочікуваний формат відповіді") from exc

        disclaimer = payload.get("disclaimer")
        last_modified = response.headers.get("Last-Modified")
        return FetchResult(
            not_modified=False,
            alerts=alerts,
            version=last_modified,
            changed_at=parse_http_date(last_modified),
            disclaimer=disclaimer if isinstance(disclaimer, str) else None,
        )
