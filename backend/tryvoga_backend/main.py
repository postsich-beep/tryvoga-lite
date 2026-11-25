"""HTTP-інтерфейс сервера застосунку «Відбій»."""

from __future__ import annotations

import asyncio
import contextlib
import logging
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from datetime import datetime

from fastapi import FastAPI, HTTPException, Response

from . import __version__
from .channels import channels_for
from .config import Settings
from .models import Health, MapStatus, RegionChannels, RegionPlaces, RegionRef, RegionStatus
from .places import AREA_ID_SOURCES, places_for
from .poller import Poller, utcnow
from .regions import OBLASTS
from .selection import build_source
from .source import AlertSource
from .store import AlertStore, NoData, RegionNotCovered, UnknownRegion

log = logging.getLogger("tryvoga")

DESCRIPTION = (
    "Неофіційний сервер застосунку «Відбій». Не є каналом оповіщення "
    "і не замінює сирени та офіційний застосунок «Повітряна тривога»."
)


def create_app(
    settings: Settings | None = None,
    *,
    source: AlertSource | None = None,
    start_poller: bool = True,
    clock: Callable[[], datetime] = utcnow,
) -> FastAPI:
    """Створює застосунок. Параметри, крім settings, потрібні тестам."""
    settings = settings or Settings.from_env()
    active_source = source if source is not None else build_source(settings)
    if active_source is not None:
        log.info("Джерело даних про тривоги: %s", active_source.name)

    store = AlertStore(
        source_name=active_source.name if active_source else None,
        source_url=active_source.url if active_source else None,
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
        title="Відбій",
        version=__version__,
        description=DESCRIPTION,
        lifespan=lifespan,
    )
    app.state.store = store

    @app.get("/health", response_model=Health, summary="Стан сервера і свіжість даних")
    def health() -> Health:
        return store.health(clock())

    @app.get(
        "/v1/map",
        response_model=MapStatus,
        summary="Стан усіх областей і локації з тривогою: дані для карти України",
    )
    def ukraine_map(response: Response) -> MapStatus:
        try:
            status = store.map_status(clock())
        except NoData as exc:
            raise HTTPException(
                status_code=503,
                detail={"code": exc.code, "message": exc.message},
                headers={"Retry-After": str(int(settings.poll_interval))},
            ) from None
        response.headers["Cache-Control"] = "no-store"
        return status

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
        except RegionNotCovered:
            raise HTTPException(
                status_code=404,
                detail={
                    "code": "region_not_covered",
                    "message": "Джерело не має даних про цей регіон.",
                },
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

    @app.get(
        "/v1/regions/{uid}/channels",
        response_model=RegionChannels,
        # Поля бази місць у старому переліку порожні: відповідь лишається такою, як була.
        response_model_exclude_none=True,
        summary="Telegram-канали регіону для показу через вебперегляд Telegram",
    )
    def region_channels(uid: str, response: Response) -> RegionChannels:
        title = OBLASTS.get(uid)
        if title is None:
            raise HTTPException(
                status_code=404,
                detail={"code": "unknown_region", "message": "Невідомий регіон."},
            )
        # Перелік змінюється лише разом із кодом сервера, тому його можна кешувати.
        response.headers["Cache-Control"] = "public, max-age=3600"
        return RegionChannels(region=RegionRef(uid=uid, title=title), channels=channels_for(uid))

    @app.get(
        "/v1/regions/{uid}/places",
        response_model=RegionPlaces,
        summary="Міста області з їхніми Telegram-каналами й офіційними джерелами",
    )
    def region_places(uid: str, response: Response) -> RegionPlaces:
        places = places_for(uid, area_ids=settings.source_kind() in AREA_ID_SOURCES)
        if places is None:
            raise HTTPException(
                status_code=404,
                detail={"code": "unknown_region", "message": "Невідомий регіон."},
            )
        # База змінюється лише разом із кодом сервера, тому її можна кешувати.
        response.headers["Cache-Control"] = "public, max-age=3600"
        return places

    return app


logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
# HTTP-клієнт пише рядок на кожен запит; при опитуванні раз на 10 секунд це лише шум.
logging.getLogger("httpx2").setLevel(logging.WARNING)

app = create_app()
