"""Вибір джерела даних за налаштуваннями сервера."""

from __future__ import annotations

import logging

from .config import SOURCE_ALERTS_IN_UA, SOURCE_UKRAINE_ALARM, Settings
from .source import AlertsInUaSource, AlertSource
from .ukrainealarm import UkraineAlarmSource

log = logging.getLogger("tryvoga.selection")

#: Змінна оточення з ключем доступу, без якої джерело не працює.
REQUIRED_ENV = {
    SOURCE_ALERTS_IN_UA: "ALERTS_IN_UA_TOKEN",
    SOURCE_UKRAINE_ALARM: "UKRAINE_ALARM_API_KEY",
}

OFFICIAL_NAME = "Повітряна тривога"
OFFICIAL_URL = "https://api.ukrainealarm.com"
MIRROR_NAME = "Повітряна тривога (дзеркало siren.pp.ua)"
MIRROR_URL = "https://siren.pp.ua"


def missing_credential(settings: Settings) -> str | None:
    """Назва змінної оточення, якої бракує обраному джерелу, або None."""
    kind = settings.source_kind()
    if kind == SOURCE_ALERTS_IN_UA and not settings.alerts_token:
        return REQUIRED_ENV[kind]
    if kind == SOURCE_UKRAINE_ALARM and not settings.ukrainealarm_key:
        return REQUIRED_ENV[kind]
    return None


def build_source(settings: Settings) -> AlertSource | None:
    """Створює джерело. Повертає None, якщо обраному джерелу бракує ключа доступу."""
    missing = missing_credential(settings)
    if missing is not None:
        log.error("%s не задано: сервер працює, але статусу тривог не віддає", missing)
        return None

    kind = settings.source_kind()
    if kind == SOURCE_ALERTS_IN_UA:
        return AlertsInUaSource(
            settings.alerts_token or "",
            settings.alerts_base_url,
            timeout=settings.request_timeout,
        )
    if kind == SOURCE_UKRAINE_ALARM:
        return UkraineAlarmSource(
            settings.ukrainealarm_base_url,
            name=OFFICIAL_NAME,
            url=OFFICIAL_URL,
            api_key=settings.ukrainealarm_key,
            timeout=settings.request_timeout,
        )
    return UkraineAlarmSource(
        settings.mirror_base_url,
        name=MIRROR_NAME,
        url=MIRROR_URL,
        timeout=settings.request_timeout,
    )
