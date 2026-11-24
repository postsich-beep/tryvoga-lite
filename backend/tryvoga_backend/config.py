"""Налаштування сервера. Усі значення беруться зі змінних оточення."""

from __future__ import annotations

import logging
import os
from collections.abc import Mapping
from dataclasses import dataclass

log = logging.getLogger("tryvoga.config")

# Умови alerts.in.ua: 8–10 запитів на хвилину з однієї IP-адреси, жорстка межа 12.
# Інтервал, менший за 8 секунд, наближає нас до блокування токена, тому не дозволяється.
MIN_POLL_INTERVAL = 8.0

_TRUE = {"1", "true", "yes", "on"}


def _number(env: Mapping[str, str], name: str, default: float) -> float:
    raw = env.get(name, "").strip()
    if not raw:
        return default
    try:
        value = float(raw)
    except ValueError:
        log.warning("%s має нечислове значення, використано %s", name, default)
        return default
    if value <= 0:
        log.warning("%s має бути більшим за нуль, використано %s", name, default)
        return default
    return value


@dataclass(frozen=True)
class Settings:
    """Параметри роботи сервера."""

    alerts_token: str | None = None
    alerts_base_url: str = "https://api.alerts.in.ua"
    demo: bool = False
    #: Як часто опитувати джерело, секунди.
    poll_interval: float = 10.0
    #: Після скількох секунд без підтвердження дані позначаються застарілими.
    stale_after: float = 30.0
    #: Після скількох секунд без підтвердження сервер перестає віддавати статус.
    max_age: float = 600.0
    #: Найдовша пауза між спробами після помилок, секунди.
    max_backoff: float = 120.0
    #: Пауза після відмови в доступі (401 або 403), секунди.
    auth_retry: float = 300.0
    request_timeout: float = 8.0

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> Settings:
        env = os.environ if env is None else env
        token = env.get("ALERTS_IN_UA_TOKEN", "").strip() or None
        demo = env.get("TRYVOGA_DEMO", "").strip().lower() in _TRUE

        poll_interval = _number(env, "POLL_INTERVAL_SECONDS", cls.poll_interval)
        if poll_interval < MIN_POLL_INTERVAL:
            log.warning(
                "POLL_INTERVAL_SECONDS=%s менший за дозволений мінімум, використано %s",
                poll_interval,
                MIN_POLL_INTERVAL,
            )
            poll_interval = MIN_POLL_INTERVAL

        return cls(
            alerts_token=token,
            alerts_base_url=env.get("ALERTS_IN_UA_BASE_URL", "").strip() or cls.alerts_base_url,
            demo=demo,
            poll_interval=poll_interval,
            stale_after=_number(env, "STALE_AFTER_SECONDS", cls.stale_after),
            max_age=_number(env, "MAX_AGE_SECONDS", cls.max_age),
        )
