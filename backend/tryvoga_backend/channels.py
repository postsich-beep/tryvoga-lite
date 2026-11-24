"""Перелік Telegram-каналів за регіонами.

Сервер лише зберігає цей перелік. Дописи каналів він не збирає й не зберігає:
їх завантажує телефон користувача зі сторінки Telegram. Причини: docs/architecture.md,
рішення 3, і docs/legal.md.

Застосунок називається «Чутки», і за рішенням власника проєкту (24 листопада 2026 року)
у переліку лише неофіційні новинні та моніторингові канали з великою аудиторією.
Офіційних каналів у переліку немає, окремого перемикача для неофіційних теж:
застосунок попереджає, що канали неофіційні, дрібним текстом під переліком.

Кожен канал перевірено запуском telegram-channels: назва, кількість підписників
і чи показує він дописи у вебперегляді. Дані перевірки: docs/sources.md.
"""

from __future__ import annotations

from dataclasses import dataclass

from .models import ChannelOut
from .regions import KYIV_CITY, LVIV_OBLAST

KYIV_OBLAST = "14"
DNIPROPETROVSK_OBLAST = "9"
KHARKIV_OBLAST = "22"


@dataclass(frozen=True)
class Channel:
    handle: str
    title: str
    description: str
    #: Регіони, для яких канал місцевий. Порожньо — загальнонаціональний канал.
    regions: tuple[str, ...] = ()


CHANNELS: tuple[Channel, ...] = (
    # --- Львівська область ---
    Channel(
        handle="Lv1256",
        title="Так люблю той Львів",
        description="Канал про Львів",
        regions=(LVIV_OBLAST,),
    ),
    Channel(
        handle="lvivych_news",
        title="Львівич | Новини",
        description="Новини Львова й області",
        regions=(LVIV_OBLAST,),
    ),
    Channel(
        handle="lvivtp",
        title="Типовий Львів",
        description="Міський новинний канал",
        regions=(LVIV_OBLAST,),
    ),
    # --- Київ і Київська область ---
    Channel(
        handle="truexakyiv",
        title="Труха⚡️Київ",
        description="Новини Києва",
        regions=(KYIV_CITY, KYIV_OBLAST),
    ),
    Channel(
        handle="kyivoperat",
        title="Київ Оперативний",
        description="Новини Києва",
        regions=(KYIV_CITY, KYIV_OBLAST),
    ),
    Channel(
        handle="kievreal1",
        title="Реальний Київ",
        description="Новини Києва",
        regions=(KYIV_CITY, KYIV_OBLAST),
    ),
    # --- Дніпропетровська область ---
    Channel(
        handle="hyevuy_dnepr",
        title="ХДніпро",
        description="Новини Дніпра",
        regions=(DNIPROPETROVSK_OBLAST,),
    ),
    # --- Харківська область ---
    Channel(
        handle="kharkivlife",
        title="Харьков life | Харків",
        description="Новини Харкова",
        regions=(KHARKIV_OBLAST,),
    ),
    # --- Загальнонаціональні ---
    Channel(
        handle="vanek_nikolaev",
        title="Николаевский Ванёк",
        description="Моніторинг повітряних загроз по всій Україні",
    ),
    Channel(
        handle="war_monitor",
        title="monitor",
        description="Моніторинг повітряних загроз",
    ),
    Channel(
        handle="eRadarrua",
        title="єРадар",
        description="Моніторинг повітряних загроз",
    ),
    Channel(
        handle="truexanewsua",
        title="Труха⚡️Україна",
        description="Новини України",
    ),
    Channel(
        handle="lachentyt",
        title="Лачен пише",
        description="Новини України",
    ),
)


def _out(channel: Channel) -> ChannelOut:
    return ChannelOut(
        id=channel.handle,
        title=channel.title,
        description=channel.description,
        kind="unofficial",
        scope="region" if channel.regions else "national",
        default_enabled=True,
        url=f"https://t.me/{channel.handle}",
        preview_url=f"https://t.me/s/{channel.handle}",
    )


def channels_for(region_uid: str) -> list[ChannelOut]:
    """Канали регіону, а за ними загальнонаціональні, у порядку з переліку."""
    regional = [c for c in CHANNELS if region_uid in c.regions]
    national = [c for c in CHANNELS if not c.regions]
    return [_out(c) for c in regional + national]
