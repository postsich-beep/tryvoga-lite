"""HTTP-інтерфейс сервера Тривога Lite."""

from __future__ import annotations

import asyncio
import contextlib
import logging
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from datetime import datetime

from fastapi import FastAPI, HTTPException, Response

from . import __version__
from .config import Settings
from .models import Health, RegionStatus
from .poller import Poller, utcnow
from .source import AlertsInUaSource, AlertSource, DemoSource
from .store import AlertStore, NoData, UnknownRegion

log = logging.getLogger("tryvoga")

DESCRIPTION = (
    "Неофіційний сервер застосунку «Тривога Lite». Не є каналом оповіщення "
    "і не замінює сирени та офіційний застосунок «Повітряна тривога»."
)


def _build_source(settings: Settings) -> AlertSource | None:
    if settings.alerts_token:
        if settings.demo:
            # Справжні дані важливіші: забутий прапорець не повинен підмінити їх вигаданими.
            log.warning("TRYVOGA_DEMO проігноровано, бо задано ALERTS_IN_UA_TOKEN")
        return AlertsInUaSource(
            settings.alerts_token,
            settings.alerts_base_url,
            timeout=settings.request_timeout,
        )
    if settings.demo:
        log.warning("УВІМКНЕНО ДЕМО-РЕЖИМ: сервер віддає вигадані дані, а не справжні тривоги")
        return DemoSource()
    log.error("ALERTS_IN_UA_TOKEN не задано: сервер працює, але статусу тривог не віддає")
    return None


def create_app(
    settings: Settings | None = None,
    *,
    source: AlertSource | None = None,
    start_poller: bool = True,
    clock: Callable[[], datetime] = utcnow,
) -> FastAPI:
    """Створює застосунок. Параметри, крім settings, потрібні тестам."""
    settings = settings or Settings.from_env()
    active_source = source if source is not None else _build_source(settings)

    store = AlertStore(
        source_name=active_source.name if active_source else None,
        source_url=active_source.url if active_source else None,
        demo=bool(active_source and active_source.demo),
        stale_after=settings.stale_after,
        max_age=settings.max_age,
    )

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        task: asyncio.Task[None] | None = None
        if start_poller and active_source is not None:
            poller = Poller(active_source, store, settings, clock=clock)
            task = asyncio.create_task(poller.run(), name="alerts-poller")
        try:
            yield
        finally:
            if task is not None:
                task.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await task
            if active_source is not None:
                await active_source.aclose()

    app = FastAPI(
        title="Тривога Lite",
        version=__version__,
        description=DESCRIPTION,
        lifespan=lifespan,
    )
    app.state.store = store

    @app.get("/health", response_model=Health, summary="Стан сервера і свіжість даних")
    def health() -> Health:
        return store.health(clock())

    @app.get(
        "/v1/regions/{uid}",
        response_model=RegionStatus,
        summary="Статус тривоги в області або місті зі спеціальним статусом",
    )
    def region(uid: str, response: Response) -> RegionStatus:
        try:
            status = store.region_status(uid, clock())
        except UnknownRegion:
            raise HTTPException(
                status_code=404,
                detail={"code": "unknown_region", "message": "Невідомий регіон."},
            ) from None
        except NoData as exc:
            raise HTTPException(
                status_code=503,
                detail={"code": exc.code, "message": exc.message},
                headers={"Retry-After": str(int(settings.poll_interval))},
            ) from None
        # Статус тривоги не можна показувати з кешу проміжних вузлів.
        response.headers["Cache-Control"] = "no-store"
        return status

    return app


logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
# HTTP-клієнт пише рядок на кожен запит; при опитуванні раз на 10 секунд це лише шум.
logging.getLogger("httpx2").setLevel(logging.WARNING)

app = create_app()
