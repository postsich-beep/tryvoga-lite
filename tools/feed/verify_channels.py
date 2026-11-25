#!/usr/bin/env python3
"""Перевіряє Telegram-канали бази: чи існує канал, як називається, скільки має
підписників, чи показує дописи у вебперегляді й коли був останній допис.

Друкує один рядок JSON на канал з префіксом ``VERIFY``. Тексти дописів не зберігаються
й не друкуються: лише лічильники, дата останнього допису та частка українських і
російських літер (щоб позначити мову каналу).

Запуск: tools/feed/verify_channels.py канал1 канал2 ...
       tools/feed/verify_channels.py --file перелік.txt
"""

from __future__ import annotations

import argparse
import html
import json
import re
import sys
import time
import urllib.error
import urllib.request

AGENT = (
    "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/130.0 Mobile Safari/537.36"
)
HANDLE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{3,31}$")
OG = re.compile(r'<meta property="og:(title|description)" content="([^"]*)"')
COUNTER = re.compile(
    r'<span class="counter_value">([^<]*)</span>\s*<span class="counter_type">([^<]*)</span>'
)
EXTRA = re.compile(r'<div class="tgme_page_extra">([^<]*)</div>')
TIMES = re.compile(r'<time datetime="([^"]+)"')
TEXTS = re.compile(r'<div class="tgme_widget_message_text[^"]*"[^>]*>(.*?)</div>', re.S)
TAG = re.compile(r"<[^>]+>")
UK = re.compile(r"[іїєґІЇЄҐ]")
RU = re.compile(r"[ыэъёЫЭЪЁ]")
# Ідентифікатор у Реєстрі суб'єктів у сфері медіа Нацради, напр. «R40-06805».
MEDIA_ID = re.compile(r"\bR\d{2}-\d{4,6}\b")


def parse_count(raw: str) -> int | None:
    raw = raw.strip().replace(" ", "").replace(",", ".")
    match = re.match(r"^([0-9.]+)([KMkm]?)$", raw)
    if not match:
        return None
    number = float(match.group(1))
    mult = {"": 1, "k": 1_000, "m": 1_000_000}[match.group(2).lower()]
    return int(round(number * mult))


def fetch(url: str) -> tuple[int, str, str]:
    request = urllib.request.Request(url, headers={"User-Agent": AGENT, "Accept-Language": "uk"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            body = response.read().decode("utf-8", "replace")
            return response.status, response.geturl(), body
    except urllib.error.HTTPError as error:
        return error.code, url, ""
    except Exception as error:  # noqa: BLE001 — будь-яка мережна помилка
        return 0, url, f"error: {type(error).__name__}"


def check(handle: str) -> dict:
    result: dict = {"handle": handle}
    if not HANDLE.match(handle):
        result["status"] = "invalid_handle"
        return result

    code, final_url, body = fetch(f"https://t.me/s/{handle}")
    result["http"] = code
    preview = "/s/" in final_url and "tgme_channel_info" in body
    if not preview:
        # Без вебперегляду Telegram переадресовує на звичайну сторінку каналу.
        code, final_url, body = fetch(f"https://t.me/{handle}")
        result["http_page"] = code

    meta = {key: html.unescape(value) for key, value in OG.findall(body)}
    title = meta.get("title", "")
    result["title"] = title
    description = meta.get("description", "")
    result["description"] = description[:200]
    media_id = MEDIA_ID.search(description)
    result["media_id"] = media_id.group(0) if media_id else None

    subscribers = None
    for value, kind in COUNTER.findall(body):
        if kind.strip().startswith(("subscriber", "member")):
            subscribers = parse_count(value)
            break
    if subscribers is None:
        extra = EXTRA.search(body)
        if extra:
            match = re.match(r"([0-9 ]+)\s+(subscribers|members)", extra.group(1).strip())
            if match:
                subscribers = int(match.group(1).replace(" ", ""))
            if "members" in extra.group(1):
                result["is_group"] = True
    result["subscribers"] = subscribers

    times = TIMES.findall(body) if preview else []
    result["preview"] = preview
    result["posts_in_preview"] = len(times)
    result["last_post"] = max(times) if times else None

    if preview:
        texts = " ".join(TAG.sub(" ", t) for t in TEXTS.findall(body))
        uk, ru = len(UK.findall(texts)), len(RU.findall(texts))
        result["letters_uk"] = uk
        result["letters_ru"] = ru

    exists = preview or "tgme_page_title" in body
    if not title or title.startswith("Telegram: Contact") or not exists:
        result["status"] = "not_found" if code in (200, 404) else "error"
    elif not preview:
        result["status"] = "no_preview"
    else:
        result["status"] = "ok"
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("handles", nargs="*")
    parser.add_argument("--file")
    parser.add_argument("--pause", type=float, default=1.5)
    args = parser.parse_args()

    handles = list(args.handles)
    if args.file:
        with open(args.file, encoding="utf-8") as source:
            handles += source.read().split()
    seen: set[str] = set()
    for handle in handles:
        handle = handle.strip().lstrip("@")
        if not handle or handle.lower() in seen:
            continue
        seen.add(handle.lower())
        print("VERIFY " + json.dumps(check(handle), ensure_ascii=False), flush=True)
        time.sleep(args.pause)
    return 0


if __name__ == "__main__":
    sys.exit(main())
