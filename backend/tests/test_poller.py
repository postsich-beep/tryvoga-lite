from __future__ import annotations

import asyncio

import pytest
from conftest import CHANGED_AT, LAST_MODIFIED, FakeClock, ScriptedSource, alerts, raw_alert

from tryvoga_backend.config import Settings
from tryvoga_backend.poller import Poller
from tryvoga_backend.regions import LVIV_OBLAST
from tryvoga_backend.source import (
    FetchResult,
    SourceAuthError,
    SourceForbidden,
    SourceRateLimited,
    SourceUnavailable,
)
from tryvoga_backend.store import AlertStore, RegionNotCovered

SETTINGS = Settings(poll_interval=10.0, max_backoff=120.0, auth_retry=300.0)
FRESH = FetchResult(
    not_modified=False,
    alerts=alerts(raw_alert()),
    version=LAST_MODIFIED,
    changed_at=CHANGED_AT,
    disclaimer=None,
)
NOT_MODIFIED = FetchResult(not_modified=True, version=LAST_MODIFIED)


def make(
    clock: FakeClock, *steps: FetchResult | Exception
) -> tuple[Poller, AlertStore, ScriptedSource]:
    source = ScriptedSource(*steps)
    store = AlertStore(
        source_name=source.name,
        source_url=source.url,
        stale_after=30.0,
        max_age=600.0,
    )
    return Poller(source, store, SETTINGS, clock=clock), store, source


def poll(poller: Poller) -> float:
    return asyncio.run(poller.poll_once())


def test_success_stores_data_and_keeps_normal_interval(clock: FakeClock) -> None:
    poller, store, source = make(clock, FRESH)

    assert poll(poller) == 10.0

    assert store.region_status(LVIV_OBLAST, clock()).status == "partial"
    assert store.version == LAST_MODIFIED
    assert source.requests == [None]


def test_second_request_is_conditional_and_304_refreshes_data(clock: FakeClock) -> None:
    poller, store, source = make(clock, FRESH, NOT_MODIFIED)
    poll(poller)
    clock.advance(40)
    assert store.region_status(LVIV_OBLAST, clock()).source.stale is True

    assert poll(poller) == 10.0

    assert source.requests == [None, LAST_MODIFIED]
    status = store.region_status(LVIV_OBLAST, clock())
    assert status.source.stale is False
    assert status.status == "partial"


def test_rate_limit_backs_off_and_keeps_previous_data(clock: FakeClock) -> None:
    poller, store, _ = make(clock, FRESH, SourceRateLimited("HTTP 429"))
    poll(poller)

    delays = [poll(poller) for _ in range(5)]

    assert delays == [20.0, 40.0, 80.0, 120.0, 120.0]
    assert store.region_status(LVIV_OBLAST, clock()).status == "partial"
    assert store.health(clock()).last_error.kind == "rate_limited"


def test_success_after_failures_resets_backoff(clock: FakeClock) -> None:
    poller, store, _ = make(
        clock,
        SourceUnavailable("HTTP 500"),
        SourceUnavailable("HTTP 500"),
        FRESH,
        SourceUnavailable("HTTP 500"),
    )

    assert [poll(poller) for _ in range(4)] == [20.0, 40.0, 10.0, 20.0]
    assert store.region_status(LVIV_OBLAST, clock()).status == "partial"


@pytest.mark.parametrize(
    ("error", "kind"),
    [(SourceAuthError("HTTP 401"), "auth"), (SourceForbidden("HTTP 403"), "forbidden")],
)
def test_access_denied_waits_long_before_retry(
    clock: FakeClock, error: Exception, kind: str
) -> None:
    poller, store, _ = make(clock, error)

    assert poll(poller) == 300.0
    assert poll(poller) == 300.0
    assert store.health(clock()).last_error.kind == kind
    assert store.health(clock()).status == "no_data"


def test_run_survives_unexpected_errors(clock: FakeClock) -> None:
    source = ScriptedSource(RuntimeError("несподівано"), FRESH)
    store = AlertStore(
        source_name=source.name,
        source_url=source.url,
        stale_after=30.0,
        max_age=600.0,
    )
    delays: list[float] = []

    async def fake_sleep(delay: float) -> None:
        delays.append(delay)
        if len(delays) == 2:
            raise asyncio.CancelledError

    poller = Poller(source, store, SETTINGS, clock=clock, sleep=fake_sleep)

    with pytest.raises(asyncio.CancelledError):
        asyncio.run(poller.run())

    assert delays == [20.0, 10.0]
    assert store.region_status(LVIV_OBLAST, clock()).status == "partial"


def test_source_facts_about_regions_reach_the_store(clock: FakeClock) -> None:
    districts = {LVIV_OBLAST: frozenset({"777"})}
    fresh = FetchResult(
        not_modified=False,
        alerts=alerts(raw_alert()),
        version="42",
        uncovered=frozenset({"30"}),
        districts=districts,
    )
    poller, store, source = make(clock, fresh, FetchResult(not_modified=True, version="42"))

    poll(poller)
    poll(poller)

    # Тривога в єдиному районі області означає тривогу в усій області.
    assert store.region_status(LVIV_OBLAST, clock()).status == "active"
    with pytest.raises(RegionNotCovered):
        store.region_status("30", clock())
    assert source.requests == [None, "42"]
