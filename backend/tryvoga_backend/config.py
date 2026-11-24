"""Налаштування сервера. Усі значення беруться зі змінних оточення."""

from __future__ import annotations

import logging
import os
from collections.abc import Mapping
from dataclasses import dataclass

log = logging.getLogger("tryvoga.config")

# Найсуворіший ліміт серед джерел має alerts.in.ua: 8–10 запитів на хвилину
# з однієї IP-адреси, жорстка межа 12. Інтервал, менший за 8 секунд, наближає
# до блокування, тому не дозволяється для жодного джерела.
MIN_POLL_INTERVAL = 8.0

SOURCE_ALERTS_IN_UA = "alerts_in_ua"
SOURCE_UKRAINE_ALARM = "ukrainealarm"
SOURCE_MIRROR = "siren_mirror"
SOURCES = (SOURCE_ALERTS_IN_UA, SOURCE_UKRAINE_ALARM, SOURCE_MIRROR)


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


def _text(env: Mapping[str, str], name: str) -> str | None:
    return env.get(name, "").strip() or None


@dataclass(frozen=True)
class Settings:
    """Параметри роботи сервера."""

    #: Явний вибір джерела (одне зі значень SOURCES). None — вибрати автоматично.
    source: str | None = None
    alerts_token: str | None = None
    alerts_base_url: str = "https://api.alerts.in.ua"
    #: Ключ офіційного API «Повітряна тривога».
    ukrainealarm_key: str | None = None
    ukrainealarm_base_url: str = "https://api.ukrainealarm.com/api/v3"
    #: Відкрите дзеркало офіційного API, працює без ключа.
    mirror_base_url: str = "https://siren.pp.ua/api/v3"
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

    def source_kind(self) -> str:
        """Яке джерело використовувати.

        Без явного вибору: є токен alerts.in.ua — він; є ключ офіційного API — він;
        інакше дзеркало офіційного API, якому ключ не потрібен.
        """
        if self.source is not None:
            return self.source
        if self.alerts_token:
            return SOURCE_ALERTS_IN_UA
        if self.ukrainealarm_key:
            return SOURCE_UKRAINE_ALARM
        return SOURCE_MIRROR

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> Settings:
        env = os.environ if env is None else env

        source = (_text(env, "ALERTS_SOURCE") or "").lower() or None
        if source is not None and source not in SOURCES:
            log.warning(
                "ALERTS_SOURCE має невідоме значення, джерело вибрано автоматично. Дозволені: %s",
                ", ".join(SOURCES),
            )
            source = None

        poll_interval = _number(env, "POLL_INTERVAL_SECONDS", cls.poll_interval)
        if poll_interval < MIN_POLL_INTERVAL:
            log.warning(
                "POLL_INTERVAL_SECONDS=%s менший за дозволений мінімум, використано %s",
                poll_interval,
                MIN_POLL_INTERVAL,
            )
            poll_interval = MIN_POLL_INTERVAL

        return cls(
            source=source,
            alerts_token=_text(env, "ALERTS_IN_UA_TOKEN"),
            alerts_base_url=_text(env, "ALERTS_IN_UA_BASE_URL") or cls.alerts_base_url,
            ukrainealarm_key=_text(env, "UKRAINE_ALARM_API_KEY"),
            ukrainealarm_base_url=_text(env, "UKRAINE_ALARM_BASE_URL") or cls.ukrainealarm_base_url,
            mirror_base_url=_text(env, "SIREN_MIRROR_BASE_URL") or cls.mirror_base_url,
            poll_interval=poll_interval,
            stale_after=_number(env, "STALE_AFTER_SECONDS", cls.stale_after),
            max_age=_number(env, "MAX_AGE_SECONDS", cls.max_age),
        )
