"""Перелік Telegram-каналів за регіонами.

Сервер лише зберігає цей перелік. Дописи каналів він не збирає й не зберігає:
їх завантажує телефон користувача зі сторінки Telegram. Причини: docs/architecture.md,
рішення 3, і docs/legal.md.

Звідки взято кожне посилання: docs/sources.md.
"""

from __future__ import annotations

from dataclasses import dataclass

from .models import ChannelKind, ChannelOut
from .regions import LVIV_OBLAST


@dataclass(frozen=True)
class Channel:
    handle: str
    title: str
    description: str
    kind: ChannelKind
    #: None означає загальнонаціональний канал.
    region_uid: str | None = None


CHANNELS: tuple[Channel, ...] = (
    # --- Львівська область ---
    Channel(
        handle="dczloda",
        title="Оповіщення ЦЗ",
        description="Департамент цивільного захисту Львівської ОВА: початок і відбій тривоги",
        kind="official",
        region_uid=LVIV_OBLAST,
    ),
    Channel(
        handle="kozytskyy_maksym_official",
        title="Максим Козицький",
        description="Канал керівника Львівської ОВА",
        kind="official",
        region_uid=LVIV_OBLAST,
    ),
    Channel(
        handle="lvivtp",
        title="Типовий Львів",
        description="Міський новинний канал",
        kind="unofficial",
        region_uid=LVIV_OBLAST,
    ),
    # --- Загальнонаціональні ---
    Channel(
        handle="kpszsu",
        title="Повітряні Сили ЗСУ",
        description="Тип загрози й напрямок руху",
        kind="official",
    ),
    Channel(
        handle="air_alert_ua",
        title="Повітряна тривога",
        description="Канал офіційного застосунку: початок і відбій тривоги по регіонах",
        kind="official",
    ),
    Channel(
        handle="war_monitor",
        title="war_monitor",
        description="Моніторинговий канал",
        kind="unofficial",
    ),
    Channel(
        handle="UkraineAlarmSignal",
        title="UkraineAlarmSignal",
        description="Моніторинговий канал",
        kind="unofficial",
    ),
    Channel(
        handle="deraketaua",
        title="Де Ракета",
        description="Моніторинговий канал",
        kind="unofficial",
    ),
)


def _official_first(channels: list[Channel]) -> list[Channel]:
    # Сортування стійке: усередині групи лишається порядок із переліку.
    return sorted(channels, key=lambda c: c.kind != "official")


def _out(channel: Channel) -> ChannelOut:
    return ChannelOut(
        id=channel.handle,
        title=channel.title,
        description=channel.description,
        kind=channel.kind,
        scope="national" if channel.region_uid is None else "region",
        # Неофіційний канал ніколи не вмикається сам: це правило, а не налаштування.
        default_enabled=channel.kind == "official",
        url=f"https://t.me/{channel.handle}",
        preview_url=f"https://t.me/s/{channel.handle}",
    )


def channels_for(region_uid: str) -> list[ChannelOut]:
    """Канали регіону, а за ними загальнонаціональні. Офіційні — першими."""
    regional = [c for c in CHANNELS if c.region_uid == region_uid]
    national = [c for c in CHANNELS if c.region_uid is None]
    return [_out(c) for c in _official_first(regional) + _official_first(national)]
