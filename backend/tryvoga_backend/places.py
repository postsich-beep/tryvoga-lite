"""База джерел за місцями: область → міста (громади) → канали та офіційні сайти.

Дані лежать у ``tryvoga_backend/data/places/<uid>.json``, по файлу на регіон, і
``data/national.json``. Їх збирає й перевіряє ``tools/places/build.py``: кожен канал
перед потраплянням у файл перевірено (існує, показує вебперегляд, писав останні 30 днів).
Опис формату й формула рейтингу: docs/places.md.

Сервер дописи каналів не збирає: він віддає лише перелік, як і ``channels.py``.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from functools import cache
from importlib import resources
from typing import Any

from .config import SOURCE_MIRROR, SOURCE_UKRAINE_ALARM
from .models import ChannelOut, LinkOut, PlaceGroup, PlaceOut, RegionPlaces, RegionRef
from .regions import OBLASTS

HANDLE = re.compile(r"[A-Za-z][A-Za-z0-9_]{3,31}")
PLACE_ID = re.compile(r"[a-z0-9][a-z0-9-]{0,63}")
CATEGORIES = {"news", "monitoring", "city_life", "official", "media"}
LINK_KINDS = {
    "council_site",
    "authority_site",
    "media_site",
    "public_broadcaster",
    "emergency_service",
}
PLACE_KINDS = {"oblast_center", "city", "district"}

#: Скільки неофіційних каналів області в топі.
TOP_SIZE = 10

#: Джерела, з якими збігаються ідентифікатори громад і районів у базі. Вони взяті з
#: дерева регіонів офіційного API «Повітряна тривога» (і його дзеркала). В alerts.in.ua
#: ідентифікатори інші: з ним сервер не віддає їх зовсім, і застосунок не скаже
#: «у громаді тривоги немає» за чужою схемою.
AREA_ID_SOURCES = frozenset({SOURCE_UKRAINE_ALARM, SOURCE_MIRROR})

_ALPHABET = "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя"
_ORDER = {letter: index for index, letter in enumerate(_ALPHABET)}


def ukrainian_key(text: str) -> tuple[int, ...]:
    """Ключ сортування за українською абеткою: «Ізюм» після «Балаклії», апостроф не важить."""
    return tuple(_ORDER.get(ch, 100 + ord(ch)) for ch in text.lower() if ch not in "'’ʼ")


NOTE = (
    "Неофіційні канали — це те, що «кажуть»: їхні повідомлення ніхто не перевіряє, "
    "і вони не є статусом тривоги. Офіційні канали й сайти позначено окремо."
)


class PlacesDataError(ValueError):
    """Файл бази має неправильний формат. Тести ловлять це до розгортання."""


@dataclass(frozen=True)
class _Region:
    checked_at: str | None
    oblast: PlaceGroup
    places: tuple[PlaceOut, ...]


def _req(data: dict[str, Any], key: str, where: str) -> Any:
    if key not in data:
        raise PlacesDataError(f"{where}: немає поля {key!r}")
    return data[key]


def _channel(data: dict[str, Any], scope: str, where: str) -> ChannelOut:
    handle = _req(data, "handle", where)
    if not isinstance(handle, str) or not HANDLE.fullmatch(handle):
        raise PlacesDataError(f"{where}: неправильний хендл {handle!r}")
    category = _req(data, "category", where)
    if category not in CATEGORIES:
        raise PlacesDataError(f"{where}: невідома категорія {category!r}")
    title = _req(data, "title", where)
    if not isinstance(title, str) or not title.strip():
        raise PlacesDataError(f"{where}: порожня назва каналу {handle}")
    official = category == "official"
    return ChannelOut(
        id=handle,
        title=title.strip(),
        description=str(data.get("description") or ""),
        kind="official" if official else "unofficial",
        scope=scope,  # type: ignore[arg-type]
        default_enabled=True,
        url=f"https://t.me/{handle}",
        preview_url=f"https://t.me/s/{handle}",
        category=category,
        subscribers=data.get("subscribers"),
        media_id=data.get("media_id"),
        language=data.get("language"),
        score=data.get("score"),
        rank=_rank(data.get("rank"), where),
    )


def _rank(value: Any, where: str) -> int | None:
    if value is None:
        return None
    if not isinstance(value, int) or isinstance(value, bool) or not 1 <= value <= TOP_SIZE:
        raise PlacesDataError(f"{where}: місце в топі має бути від 1 до {TOP_SIZE}, а не {value!r}")
    return value


def _link(data: dict[str, Any], where: str) -> LinkOut:
    kind = _req(data, "kind", where)
    if kind not in LINK_KINDS:
        raise PlacesDataError(f"{where}: невідомий вид посилання {kind!r}")
    url = _req(data, "url", where)
    if not isinstance(url, str) or not url.startswith("https://"):
        raise PlacesDataError(f"{where}: адреса має починатися з https:// — {url!r}")
    return LinkOut(title=str(_req(data, "title", where)), kind=kind, url=url)


def _sorted(channels: list[ChannelOut]) -> list[ChannelOut]:
    """Офіційні канали перші, далі топ області за місцем, решта — за рейтингом,
    за рівного — за підписниками."""
    return sorted(
        channels,
        key=lambda c: (
            c.kind != "official",
            c.rank or TOP_SIZE + 1,
            -(c.score or 0),
            -(c.subscribers or 0),
        ),
    )


def _group(data: dict[str, Any], scope: str, where: str) -> tuple[list[ChannelOut], list[LinkOut]]:
    raw_channels = data.get("channels", [])
    raw_links = data.get("links", [])
    channels = [_channel(c, scope, f"{where}, канал {i}") for i, c in enumerate(raw_channels)]
    handles = [c.id.lower() for c in channels]
    if len(handles) != len(set(handles)):
        raise PlacesDataError(f"{where}: канал повторюється")
    links = [_link(link, f"{where}, посилання {i}") for i, link in enumerate(raw_links)]
    return _sorted(channels), links


def parse_region(uid: str, data: dict[str, Any]) -> _Region:
    where = f"places/{uid}.json"
    if data.get("uid") != uid:
        raise PlacesDataError(f"{where}: uid у файлі {data.get('uid')!r} не збігається з {uid!r}")
    oblast_channels, oblast_links = _group(data.get("oblast", {}), "region", f"{where}, область")
    places: list[PlaceOut] = []
    seen: set[str] = set()
    for index, raw in enumerate(data.get("places", [])):
        pwhere = f"{where}, місце {index}"
        place_id = _req(raw, "id", pwhere)
        if not isinstance(place_id, str) or not PLACE_ID.fullmatch(place_id):
            raise PlacesDataError(f"{pwhere}: неправильний id {place_id!r}")
        if place_id in seen:
            raise PlacesDataError(f"{pwhere}: id {place_id!r} повторюється")
        seen.add(place_id)
        kind = _req(raw, "kind", pwhere)
        if kind not in PLACE_KINDS:
            raise PlacesDataError(f"{pwhere}: невідомий вид місця {kind!r}")
        channels, links = _group(raw, "place", f"{pwhere} ({raw.get('name')})")
        places.append(
            PlaceOut(
                id=place_id,
                name=str(_req(raw, "name", pwhere)),
                kind=kind,
                raion=raw.get("raion"),
                raion_uid=raw.get("raion_uid"),
                hromada_uid=raw.get("hromada_uid"),
                occupied=_flag(raw, "occupied", pwhere),
                channels=channels,
                links=links,
            )
        )
    # Обласний центр перший, далі міста за абеткою: так їх легше знайти в переліку.
    places.sort(key=lambda p: (p.kind != "oblast_center", ukrainian_key(p.name)))
    return _Region(
        checked_at=data.get("checked_at"),
        oblast=PlaceGroup(channels=oblast_channels, links=oblast_links),
        places=tuple(places),
    )


def _flag(raw: dict[str, Any], key: str, where: str) -> bool:
    value = raw.get(key, False)
    if not isinstance(value, bool):
        raise PlacesDataError(f"{where}: {key} має бути true або false, а не {value!r}")
    return value


def _read(name: str) -> dict[str, Any] | None:
    path = resources.files("tryvoga_backend").joinpath("data", *name.split("/"))
    if not path.is_file():
        return None
    return json.loads(path.read_text(encoding="utf-8"))


@cache
def _region(uid: str) -> _Region | None:
    data = _read(f"places/{uid}.json")
    return None if data is None else parse_region(uid, data)


@cache
def national_channels() -> tuple[ChannelOut, ...]:
    data = _read("national.json") or {"channels": []}
    channels, _ = _group(data, "national", "national.json")
    return tuple(channels)


def places_for(uid: str, *, area_ids: bool = True) -> RegionPlaces | None:
    """База джерел області. None — регіон невідомий. Порожні переліки — даних ще немає.

    area_ids=False — ідентифікатори громад і районів не збігаються з активним джерелом
    тривог: їх прибрано, і застосунок не стверджує «тривоги немає» за громадою."""
    title = OBLASTS.get(uid)
    if title is None:
        return None
    region = _region(uid)
    if region is None:
        region = _Region(checked_at=None, oblast=PlaceGroup(channels=[], links=[]), places=())
    places = list(region.places)
    if not area_ids:
        places = [p.model_copy(update={"raion_uid": None, "hromada_uid": None}) for p in places]
    return RegionPlaces(
        region=RegionRef(uid=uid, title=title),
        checked_at=region.checked_at,
        oblast=region.oblast,
        places=places,
        national=list(national_channels()),
        note=NOTE,
    )
