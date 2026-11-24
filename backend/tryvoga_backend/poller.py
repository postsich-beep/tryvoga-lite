"""Фонове опитування джерела з паузами після помилок."""

from __future__ import annotations

import asyncio
import logging
from collections.abc import Awaitable, Callable
from datetime import UTC, datetime

from .config import Settings
from .source import AlertSource, SourceAuthError, SourceError, SourceForbidden
from .store import AlertStore

log = logging.getLogger("tryvoga.poller")


def utcnow() -> datetime:
    return datetime.now(UTC)


class Poller:
    """Опитує джерело й оновлює сховище.

    Після помилок пауза подвоюється до межі, а після відмови в доступі стає довгою:
    за систематичне перевищення лімітів джерела блокують токен або IP-адресу.
    """

    def __init__(
        self,
        source: AlertSource,
        store: AlertStore,
        settings: Settings,
        *,
        clock: Callable[[], datetime] = utcnow,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
    ) -> None:
        self._source = source
        self._store = store
        self._settings = settings
        self._clock = clock
        self._sleep = sleep
        self._failures = 0

    def _backoff(self) -> float:
        self._failures += 1
        delay = self._settings.poll_interval * (2**self._failures)
        return min(delay, self._settings.max_backoff)

    async def poll_once(self) -> float:
        """Один запит до джерела. Повертає паузу до наступного запиту в секундах."""
        try:
            result = await self._source.fetch(self._store.version)
        except (SourceAuthError, SourceForbidden) as exc:
            self._store.record_error(exc.kind, self._clock())
            log.error("Джерело відмовило в доступі (%s): перевірте ключ доступу й хостинг", exc)
            return max(self._settings.auth_retry, self._settings.poll_interval)
        except SourceError as exc:
            self._store.record_error(exc.kind, self._clock())
            delay = self._backoff()
            log.warning("Джерело недоступне (%s), наступна спроба через %.0f с", exc, delay)
            return delay

        now = self._clock()
        if result.not_modified:
            self._store.confirm(now)
        else:
            self._store.replace(
                result.alerts,
                now=now,
                version=result.version,
                changed_at=result.changed_at,
                disclaimer=result.disclaimer,
                uncovered=result.uncovered,
                districts=result.districts,
            )
        self._failures = 0
        return self._settings.poll_interval

    async def run(self) -> None:
        """Нескінченний цикл опитування. Зупиняється скасуванням задачі."""
        while True:
            try:
                delay = await self.poll_once()
            except asyncio.CancelledError:
                raise
            except Exception:  # цикл не повинен зупинитися через неочікувану помилку
                log.exception("Неочікувана помилка під час опитування")
                self._store.record_error("internal", self._clock())
                delay = self._backoff()
            await self._sleep(delay)
