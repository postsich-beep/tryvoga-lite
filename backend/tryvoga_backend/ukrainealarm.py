"""Джерело у форматі офіційного API «Повітряна тривога» версії 3.

Цей формат віддають офіційний API api.ukrainealarm.com (потрібен ключ) і його
відкрите дзеркало siren.pp.ua (ключ не потрібен). Клієнт один, різниться адреса.

Запити:

- ``regions`` — дерево регіонів: область, район, громада. Тривога приходить
  з ідентифікатором регіону, а до якої області він належить, видно лише з дерева.
  Без дерева клієнт даних не віддає.
- ``alerts/status`` — лічильник змін. Поки він той самий, список тривог не запитується.
- ``alerts`` — усі чинні тривоги.
"""

from __future__ import annotations

import logging
import time
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

import httpx2

from .models import Alert, lenient_datetime, optional_str
from .regions import OBLASTS
from .source import (
    USER_AGENT,
    FetchResult,
    SourceError,
    SourceUnavailable,
    raise_for_status,
)
from .threats import highest_level

log = logging.getLogger("tryvoga.ukrainealarm")

#: «Тестовий регіон» API: його тривоги несправжні й не показуються.
TEST_REGION_ID = "0"
#: Ідентифікатори областей збігаються з переліком сервера, крім Криму.
STATE_UIDS = {"9999": "29"}
#: Міста, які API веде окремо від області. Сервер показує їх у складі області,
#: інакше тривога в Харкові не була б видна в статусі Харківської області.
CITY_PARENTS = {"564": "12", "1293": "22"}
#: Регіони верхнього рівня, які є містами, а не областями.
CITY_STATES = frozenset({"31"})

#: Тип регіону API → тип локації, як у API alerts.in.ua.
LOCATION_KINDS = {"State": "oblast", "District": "raion", "Community": "hromada"}
#: Тип тривоги API → тип тривоги, як у API alerts.in.ua.
ALERT_TYPES = {
    "AIR": "air_raid",
    "ARTILLERY": "artillery_shelling",
    "URBAN_FIGHTS": "urban_fights",
    "CHEMICAL": "chemical",
    "NUCLEAR": "nuclear",
}

#: Дерево з меншою кількістю відомих областей вважається зіпсованою відповіддю.
MIN_KNOWN_OBLASTS = 20
#: Як часто перечитувати дерево регіонів, секунди.
REGIONS_TTL = 24 * 3600.0
#: Найменша пауза між спробами перечитати дерево позачергово, секунди.
REGIONS_RETRY = 600.0
#: Список тривог перечитується щонайменше так часто, навіть якщо лічильник змін
#: стоїть на місці: збій лічильника не повинен заморозити статус.
FULL_REFRESH = 60.0


@dataclass(frozen=True)
class Region:
    """Регіон із дерева API, прив'язаний до області з переліку сервера."""

    #: Ідентифікатор, під яким регіон видно в інтерфейсі сервера.
    uid: str
    title: str | None
    #: oblast, city, raion або hromada.
    kind: str
    oblast_uid: str | None
    oblast_title: str | None
    raion: str | None


def _node(item: Any) -> tuple[str, str]:
    if not isinstance(item, dict):
        raise ValueError("запис регіону не є об'єктом")
    region_id = optional_str(item.get("regionId"))
    title = optional_str(item.get("regionName"))
    if region_id is None or title is None:
        raise ValueError("регіон без ідентифікатора або назви")
    return region_id, title


def _children(item: dict[str, Any]) -> list[Any]:
    children = item.get("regionChildIds")
    if children is None:
        return []
    if not isinstance(children, list):
        raise ValueError("перелік дочірніх регіонів не є списком")
    return children


def _collect_ids(item: Any, into: set[str]) -> None:
    region_id, _ = _node(item)
    into.add(region_id)
    for child in _children(item):
        _collect_ids(child, into)


class RegionTree:
    """Дерево регіонів API: відповідає, до якої області належить район чи громада."""

    def __init__(
        self,
        regions: dict[str, Region],
        *,
        ignored: frozenset[str] = frozenset(),
        unknown_states: tuple[str, ...] = (),
    ) -> None:
        self._regions = regions
        self._ignored = ignored
        #: Регіони верхнього рівня, яких немає в переліку сервера.
        self.unknown_states = unknown_states
        covered = {r.uid for r in regions.values() if r.oblast_uid == r.uid}
        #: Області з переліку сервера, яких немає в дереві.
        self.uncovered = frozenset(OBLASTS) - covered
        by_oblast: dict[str, set[str]] = {}
        for region in regions.values():
            if region.kind == "raion" and region.oblast_uid is not None:
                by_oblast.setdefault(region.oblast_uid, set()).add(region.uid)
        #: Райони кожної області: ідентифікатор області → ідентифікатори районів.
        self.districts = {uid: frozenset(ids) for uid, ids in by_oblast.items()}

    def __len__(self) -> int:
        return len(self._regions)

    def get(self, region_id: str) -> Region | None:
        return self._regions.get(region_id)

    def is_ignored(self, region_id: str) -> bool:
        return region_id in self._ignored

    @classmethod
    def parse(cls, payload: Any) -> RegionTree:
        """Розбирає відповідь ``regions``. Неочікуваний формат — помилка."""
        if not isinstance(payload, dict) or not isinstance(payload.get("states"), list):
            raise ValueError("у відповіді немає списку states")

        regions: dict[str, Region] = {}
        ignored: set[str] = set()
        unknown_states: list[str] = []

        for state in payload["states"]:
            state_id, title = _node(state)
            if state_id == TEST_REGION_ID:
                _collect_ids(state, ignored)
                continue

            city_parent = CITY_PARENTS.get(state_id)
            if city_parent is not None:
                region = Region(
                    uid=state_id,
                    title=title,
                    kind="city",
                    oblast_uid=city_parent,
                    oblast_title=OBLASTS[city_parent],
                    raion=None,
                )
            else:
                uid = STATE_UIDS.get(state_id, state_id)
                known = uid in OBLASTS
                if not known:
                    unknown_states.append(title)
                region = Region(
                    uid=uid,
                    title=title,
                    kind="city" if uid in CITY_STATES else "oblast",
                    oblast_uid=uid if known else None,
                    oblast_title=OBLASTS.get(uid),
                    raion=None,
                )
            regions[state_id] = region
            cls._add_children(regions, state, region, raion=None)

        tree = cls(regions, ignored=frozenset(ignored), unknown_states=tuple(unknown_states))
        if len(OBLASTS) - len(tree.uncovered) < MIN_KNOWN_OBLASTS:
            raise ValueError("дерево регіонів неповне")
        return tree

    @classmethod
    def _add_children(
        cls,
        regions: dict[str, Region],
        node: dict[str, Any],
        oblast: Region,
        *,
        raion: str | None,
    ) -> None:
        for child in _children(node):
            child_id, title = _node(child)
            kind = LOCATION_KINDS.get(optional_str(child.get("regionType")) or "", "unknown")
            child_raion = title if kind == "raion" else raion
            regions[child_id] = Region(
                uid=child_id,
                title=title,
                kind=kind,
                oblast_uid=oblast.oblast_uid,
                oblast_title=oblast.oblast_title,
                raion=child_raion,
            )
            cls._add_children(regions, child, oblast, raion=child_raion)


def parse_active_alerts(payload: Any, tree: RegionTree) -> tuple[tuple[Alert, ...], frozenset[str]]:
    """Розбирає відповідь ``alerts``.

    Повертає тривоги та ідентифікатори регіонів, яких немає в дереві.
    Неочікуваний формат — це помилка, а не «тривог немає».

    Запис громади містить і тривогу її району, тому та сама тривога трапляється
    у відповіді кілька разів. Тривога визначається парою «регіон, тип» і береться раз.
    """
    if not isinstance(payload, list):
        raise ValueError("відповідь не є списком регіонів")

    alerts: list[Alert] = []
    unknown: set[str] = set()
    seen: set[tuple[str, str]] = set()

    for record in payload:
        if not isinstance(record, dict) or not isinstance(record.get("activeAlerts"), list):
            raise ValueError("запис регіону без списку activeAlerts")
        record_id = optional_str(record.get("regionId"))

        for item in record["activeAlerts"]:
            if not isinstance(item, dict):
                raise ValueError("запис тривоги не є об'єктом")
            region_id = optional_str(item.get("regionId")) or record_id
            if region_id is None:
                raise ValueError("тривога без регіону")
            raw_type = (optional_str(item.get("type")) or "").upper()

            if (region_id, raw_type) in seen:
                continue
            seen.add((region_id, raw_type))
            if tree.is_ignored(region_id):
                continue

            region = tree.get(region_id)
            if region is None:
                # Регіону немає в дереві, тож область невідома. Тривога лишається
                # у знімку, але до жодної області не потрапляє; дерево буде перечитано.
                unknown.add(region_id)
                region = Region(
                    uid=region_id,
                    title=optional_str(record.get("regionName"))
                    if region_id == record_id
                    else None,
                    kind=LOCATION_KINDS.get(optional_str(item.get("regionType")) or "", "unknown"),
                    oblast_uid=None,
                    oblast_title=None,
                    raion=None,
                )

            raw_levels = item.get("activeAlertLevels")
            levels = (
                [x for x in raw_levels if isinstance(x, dict)]
                if isinstance(raw_levels, list)
                else []
            )
            level_names = [optional_str(x.get("alertLevel")) for x in levels]
            updated_at = lenient_datetime(item.get("lastUpdate"))
            moments = [updated_at, *(lenient_datetime(x.get("createdAt")) for x in levels)]
            known_moments = [m for m in moments if m is not None]
            reasons: list[str] = []
            for level in levels:
                reason = optional_str(level.get("reason"))
                if reason and reason not in reasons:
                    reasons.append(reason)

            alerts.append(
                Alert(
                    location_uid=region.uid,
                    location_title=region.title,
                    location_type=region.kind,
                    location_oblast=region.oblast_title,
                    location_oblast_uid=region.oblast_uid,
                    location_raion=region.raion,
                    alert_type=ALERT_TYPES.get(raw_type, "unknown"),
                    alert_level=highest_level(name.lower() for name in level_names if name),
                    # Джерело не має окремого поля «початок»: береться найраніша
                    # з позначок часу чинної тривоги.
                    started_at=min(known_moments) if known_moments else None,
                    updated_at=updated_at,
                    notes="; ".join(reasons) or None,
                )
            )

    return tuple(alerts), frozenset(unknown)


class UkraineAlarmSource:
    """Клієнт API у форматі «Повітряна тривога» версії 3.

    Ключ, якщо він є, передається лише в заголовку Authorization: так він
    не потрапляє в адресу запиту, а отже і в журнали.
    """

    def __init__(
        self,
        base_url: str,
        *,
        name: str,
        url: str,
        api_key: str | None = None,
        timeout: float = 8.0,
        client: httpx2.AsyncClient | None = None,
        monotonic: Callable[[], float] = time.monotonic,
    ) -> None:
        self.name = name
        self.url = url
        self._base = base_url.rstrip("/")
        self._api_key = api_key
        self._timeout = timeout
        self._client = client
        self._monotonic = monotonic
        self._tree: RegionTree | None = None
        self._tree_at = 0.0
        self._tree_retry_at = 0.0
        self._alerts_at: float | None = None

    def _http(self) -> httpx2.AsyncClient:
        # З'єднання створюється під час першого запиту, а не під час імпорту модуля.
        if self._client is None:
            self._client = httpx2.AsyncClient(timeout=self._timeout)
        return self._client

    async def aclose(self) -> None:
        if self._client is not None:
            await self._client.aclose()
            self._client = None

    async def _get_json(self, path: str) -> Any:
        headers = {"Accept": "application/json", "User-Agent": USER_AGENT}
        if self._api_key:
            headers["Authorization"] = self._api_key
        try:
            response = await self._http().get(f"{self._base}/{path}", headers=headers)
        except httpx2.HTTPError as exc:
            raise SourceUnavailable(type(exc).__name__) from exc
        raise_for_status(response.status_code)
        try:
            return response.json()
        except ValueError as exc:
            raise SourceUnavailable("неочікуваний формат відповіді") from exc

    async def _load_regions(self) -> RegionTree:
        payload = await self._get_json("regions")
        try:
            tree = RegionTree.parse(payload)
        except ValueError as exc:
            raise SourceUnavailable(f"неочікуваний формат дерева регіонів: {exc}") from exc
        log.info("Дерево регіонів завантажено: %d регіонів", len(tree))
        if tree.uncovered:
            log.warning("Джерело не має даних про регіони: %s", ", ".join(sorted(tree.uncovered)))
        if tree.unknown_states:
            log.warning(
                "Регіони джерела поза переліком сервера: %s", "; ".join(tree.unknown_states)
            )
        return tree

    async def _refresh_regions(self) -> bool:
        """Перечитує дерево. Після невдачі лишається попереднє дерево."""
        now = self._monotonic()
        if now < self._tree_retry_at:
            return False
        self._tree_retry_at = now + REGIONS_RETRY
        try:
            self._tree = await self._load_regions()
        except SourceError as exc:
            log.warning("Не вдалося оновити дерево регіонів (%s), використано попереднє", exc)
            return False
        self._tree_at = self._monotonic()
        return True

    async def _regions(self) -> RegionTree:
        if self._tree is None:
            # Перше завантаження обов'язкове: без дерева тривоги не прив'язати до областей.
            self._tree = await self._load_regions()
            self._tree_at = self._monotonic()
            self._tree_retry_at = self._tree_at + REGIONS_RETRY
        elif self._monotonic() - self._tree_at >= REGIONS_TTL:
            await self._refresh_regions()
        return self._tree

    async def _last_action_index(self) -> str:
        payload = await self._get_json("alerts/status")
        index = payload.get("lastActionIndex") if isinstance(payload, dict) else None
        if isinstance(index, bool) or not isinstance(index, int | str) or not str(index).strip():
            raise SourceUnavailable("неочікуваний формат відповіді")
        return str(index).strip()

    async def fetch(self, version: str | None) -> FetchResult:
        # Версія даних для цього джерела — значення лічильника змін lastActionIndex.
        tree = await self._regions()
        index = await self._last_action_index()

        fetched_recently = (
            self._alerts_at is not None and self._monotonic() - self._alerts_at < FULL_REFRESH
        )
        if version is not None and version == index and fetched_recently:
            return FetchResult(
                not_modified=True,
                version=version,
                uncovered=tree.uncovered,
                districts=tree.districts,
            )

        payload = await self._get_json("alerts")
        try:
            alerts, unknown = parse_active_alerts(payload, tree)
            if unknown and await self._refresh_regions():
                tree = self._tree or tree
                alerts, unknown = parse_active_alerts(payload, tree)
        except ValueError as exc:
            raise SourceUnavailable(f"неочікуваний формат відповіді: {exc}") from exc
        if unknown:
            log.warning("Тривоги в регіонах, яких немає в дереві: %s", ", ".join(sorted(unknown)))

        self._alerts_at = self._monotonic()
        return FetchResult(
            not_modified=False,
            alerts=alerts,
            version=index,
            uncovered=tree.uncovered,
            districts=tree.districts,
        )
