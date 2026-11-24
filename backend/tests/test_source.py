from __future__ import annotations

import asyncio
from collections.abc import Callable

import httpx2
import pytest
from conftest import CHANGED_AT, LAST_MODIFIED, raw_alert

from tryvoga_backend.source import (
    AlertsInUaSource,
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


def fetch(source: AlertsInUaSource, version: str | None = None):
    async def run():
        try:
            return await source.fetch(version)
        finally:
            await source.aclose()

    return asyncio.run(run())


def test_successful_fetch_returns_alerts_and_version() -> None:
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
    assert result.version == LAST_MODIFIED
    assert result.changed_at == CHANGED_AT
    assert result.disclaimer == "Застереження джерела"

    (request,) = seen
    assert str(request.url) == "https://api.alerts.in.ua/v1/alerts/active.json"
    assert request.headers["Authorization"] == f"Bearer {TOKEN}"
    assert "If-Modified-Since" not in request.headers


def test_unparsable_last_modified_is_tolerated() -> None:
    source = make_source(
        lambda request: httpx2.Response(
            200, json={"alerts": [raw_alert()]}, headers={"Last-Modified": "not-a-date"}
        )
    )

    result = fetch(source)

    assert result.version == "not-a-date"
    assert result.changed_at is None
    assert len(result.alerts) == 1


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
    assert result.version == LAST_MODIFIED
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
