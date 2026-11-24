"""Джерело даних про тривоги: публічний API alerts.in.ua."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Protocol

import httpx2

from .models import Alert, parse_alerts

USER_AGENT = "tryvoga-lite-backend/0.1"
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


@dataclass(frozen=True)
class FetchResult:
    #: True, якщо джерело відповіло «не змінено» (HTTP 304).
    not_modified: bool
    alerts: tuple[Alert, ...] = ()
    #: Значення заголовка Last-Modified: повертається джерелу в If-Modified-Since.
    last_modified: str | None = None
    disclaimer: str | None = None


class AlertSource(Protocol):
    name: str
    url: str

    async def fetch(self, if_modified_since: str | None) -> FetchResult: ...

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

    async def fetch(self, if_modified_since: str | None) -> FetchResult:
        headers = {
            "Authorization": f"Bearer {self._token}",
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        }
        if if_modified_since:
            headers["If-Modified-Since"] = if_modified_since

        try:
            response = await self._http().get(self._endpoint, headers=headers)
        except httpx2.HTTPError as exc:
            raise SourceUnavailable(type(exc).__name__) from exc

        status = response.status_code
        if status == 304:
            return FetchResult(not_modified=True, last_modified=if_modified_since)
        if status == 401:
            raise SourceAuthError("HTTP 401")
        if status == 403:
            raise SourceForbidden("HTTP 403")
        if status == 429:
            raise SourceRateLimited("HTTP 429")
        if status != 200:
            raise SourceUnavailable(f"HTTP {status}")

        try:
            payload = response.json()
            alerts = parse_alerts(payload)
        except ValueError as exc:
            raise SourceUnavailable("неочікуваний формат відповіді") from exc

        disclaimer = payload.get("disclaimer")
        return FetchResult(
            not_modified=False,
            alerts=alerts,
            last_modified=response.headers.get("Last-Modified"),
            disclaimer=disclaimer if isinstance(disclaimer, str) else None,
        )
