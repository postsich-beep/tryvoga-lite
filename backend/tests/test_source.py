from __future__ import annotations

import asyncio
from collections.abc import Callable
from datetime import timedelta

import httpx2
import pytest
from conftest import LAST_MODIFIED, FakeClock, raw_alert

from tryvoga_backend.source import (
    AlertsInUaSource,
    DemoSource,
    SourceAuthError,
    SourceForbidden,
    SourceRateLimited,
    SourceUnavailable,
)

TOKEN = "secret-token-123"  # noqa: S105 — вигадане значення для тестів
BASE_URL = "https://api.alerts.in.ua"


def make_source(handler: Callable[[httpx2.Request], httpx2.Response]) -> AlertsInUaSource:
    client = httpx2.AsyncClient(transport=httpx2.MockTransport(handler))
    return AlertsInUaSource(TOKEN, BASE_URL, client=client)


def fetch(source: AlertsInUaSource, if_modified_since: str | None = None):
    async def run():
        try:
            return await source.fetch(if_modified_since)
        finally:
            await source.aclose()

    return asyncio.run(run())


def test_successful_fetch_returns_alerts_and_last_modified() -> None:
    seen: list[httpx2.Request] = []

    def handler(request: httpx2.Request) -> httpx2.Response:
        seen.append(request)
        return httpx2.Response(
            200,
            json={"alerts": [raw_alert()], "disclaimer": "Застереження джерела"},
            headers={"Last-Modified": LAST_MODIFIED},
        )

    result = fetch(make_source(handler))

    assert result.not_modified is False
    assert [a.location_title for a in result.alerts] == ["Львівський район"]
    assert result.last_modified == LAST_MODIFIED
    assert result.disclaimer == "Застереження джерела"

    (request,) = seen
    assert str(request.url) == "https://api.alerts.in.ua/v1/alerts/active.json"
    assert request.headers["Authorization"] == f"Bearer {TOKEN}"
    assert "If-Modified-Since" not in request.headers


def test_token_never_appears_in_url() -> None:
    seen: list[httpx2.Request] = []

    def handler(request: httpx2.Request) -> httpx2.Response:
        seen.append(request)
        return httpx2.Response(200, json={"alerts": []})

    fetch(make_source(handler))

    assert TOKEN not in str(seen[0].url)


def test_conditional_request_and_not_modified() -> None:
    seen: list[httpx2.Request] = []

    def handler(request: httpx2.Request) -> httpx2.Response:
        seen.append(request)
        return httpx2.Response(304)

    result = fetch(make_source(handler), LAST_MODIFIED)

    assert result.not_modified is True
    assert result.last_modified == LAST_MODIFIED
    assert seen[0].headers["If-Modified-Since"] == LAST_MODIFIED


@pytest.mark.parametrize(
    ("status", "error", "kind"),
    [
        (401, SourceAuthError, "auth"),
        (403, SourceForbidden, "forbidden"),
        (429, SourceRateLimited, "rate_limited"),
        (500, SourceUnavailable, "unavailable"),
        (502, SourceUnavailable, "unavailable"),
    ],
)
def test_http_errors_are_classified(status: int, error: type[Exception], kind: str) -> None:
    source = make_source(lambda request: httpx2.Response(status, json={"message": "Error occured"}))

    with pytest.raises(error) as exc:
        fetch(source)

    assert exc.value.kind == kind
    assert TOKEN not in str(exc.value)


def test_network_failure_is_unavailable() -> None:
    def handler(request: httpx2.Request) -> httpx2.Response:
        raise httpx2.ConnectError("немає з'єднання", request=request)

    with pytest.raises(SourceUnavailable):
        fetch(make_source(handler))


@pytest.mark.parametrize(
    "response",
    [
        httpx2.Response(200, text="<html>не JSON</html>"),
        httpx2.Response(200, json={"message": "API error."}),
        httpx2.Response(200, json={"alerts": "текст"}),
        httpx2.Response(200, json=[]),
    ],
)
def test_unexpected_body_is_unavailable_not_all_clear(response: httpx2.Response) -> None:
    with pytest.raises(SourceUnavailable):
        fetch(make_source(lambda request: response))


def test_demo_source_marks_alerts_as_recent(clock: FakeClock) -> None:
    source = DemoSource(clock=clock)

    result = asyncio.run(source.fetch(None))

    assert source.demo is True
    assert result.not_modified is False
    assert "ДЕМО" in (result.disclaimer or "")
    titles = {a.location_title for a in result.alerts}
    assert "Львівський район" in titles
    for alert in result.alerts:
        assert alert.started_at == clock() - timedelta(minutes=12)
        assert "Демонстраційні" in (alert.notes or "")
