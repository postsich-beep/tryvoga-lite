#!/usr/bin/env python3
"""Збирає базу місць для сервера з досліджених джерел і результатів перевірки каналів.

Вхід:
  data/places-source/<uid>.json    — дослідження: області, міста, канали, офіційні джерела
                                     (формат: docs/places.md, розділ «Сирі дані»)
  data/places-source/blacklist.json — канали, пов'язані з рф, з офіційних переліків
  data/places-source/verify.jsonl   — рядки tools/feed/verify_channels.py

Вихід:
  backend/tryvoga_backend/data/places/<uid>.json, backend/tryvoga_backend/data/national.json
  data/places-source/report.json — що відкинуто й чому

До бази потрапляє лише канал, який перевірка бачила живим: існує, показує вебперегляд,
останній допис не старший за MAX_SILENCE_DAYS. Формула рейтингу: score().
Запуск: python3 tools/places/build.py [--today 2026-11-25]
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
import unicodedata
from datetime import UTC, date, datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "data" / "places-source"
OUT = ROOT / "backend" / "tryvoga_backend" / "data"

MAX_SILENCE_DAYS = 30
#: Менші канали — найчастіше порожні клони або зайняті адреси з назвою міста.
MIN_SUBSCRIBERS = {"official": 100, "default": 1000, "city": 300}
#: Оголошення, робота, казино й ставки — не новини, навіть якщо в назві є місто.
SPAM_TITLE = re.compile(
    r"оголошен|объявлен|робот[аи]|работа|вакансі|ваканси|казино|casino|знайомств|знакомств"
    r"|барахолк|ставк|\bbet\b|1xbet|work zone",
    re.IGNORECASE,
)
#: Скільки неофіційних каналів області в топі.
TOP_SIZE = 10
#: Надбавка до рейтингу для топу області: під час тривоги найкорисніші ті, хто
#: швидко пише про загрози й вибухи, — моніторингові й оперативні новинні канали.
TOP_BONUS = {"monitoring": 15, "news": 8, "city_life": 2, "media": 0}


#: У топі канал російською мовою поступається україномовному (рішення щодо них — за
#: власником; див. «Рішення» в документі консиліуму).
TOP_LANGUAGE = {"ru": -10, "mixed": -5}


def usefulness(channel: dict) -> float:
    return (
        (channel.get("score") or 0)
        + TOP_BONUS.get(channel["category"], 0)
        + TOP_LANGUAGE.get(channel.get("language") or "", 0)
    )


def title_key(title: str) -> str:
    """Назва без емодзі, розділових знаків і регістру: дві копії одного каналу в топі
    (наприклад, «Типові Черкаси» і «Типові Черкаси 🇺🇦 Україна») — одна."""
    words = re.findall(r"[\w']+", title.lower())
    return " ".join(words[:2])


#: Загальнонаціональні офіційні канали: лише органи влади, перевірені вручну.
NATIONAL_OFFICIAL = frozenset({"kpszsu"})
#: Нецензурні назви й хендли: правила магазинів про неприйнятний вміст і довіра до застосунку.
OBSCENE = re.compile(r"ху[йїєеяю]|xyd[eе]ss|hu[iy]ov|hyev|huy|пизд|pizd|[єеё]ба[нт]|бля[дт]", re.IGNORECASE)
HANDLE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{3,31}$")
CATEGORIES = {"news", "monitoring", "city_life", "official", "media"}
OFFICIAL_KINDS = {
    "ova_telegram",
    "city_council_telegram",
    "mayor_telegram",
    "emergency_service",
    "authority_telegram",
}
MEDIA_KINDS = {"public_broadcaster", "media_telegram", "media_site"}
SITE_KIND = {
    "ova_telegram": "authority_site",
    "authority_telegram": "authority_site",
    "city_council_telegram": "council_site",
    "mayor_telegram": "council_site",
    "public_broadcaster": "public_broadcaster",
    "media_site": "media_site",
    "media_telegram": "media_site",
    "emergency_service": "emergency_service",
}

TRANSLIT = {
    "а": "a", "б": "b", "в": "v", "г": "h", "ґ": "g", "д": "d", "е": "e", "є": "ie",
    "ж": "zh", "з": "z", "и": "y", "і": "i", "ї": "i", "й": "i", "к": "k", "л": "l",
    "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
    "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch", "ь": "", "ю": "iu",
    "я": "ia", "'": "", "’": "", "ʼ": "",
}


NOTE_IN_PARENS = re.compile(r"\s*\((?:[^()]*\d[^()]*|[^()]*(?:t\.me|підп|перевір|згадк|офіційн|сайт|хендл|[Tt]elegram|колишн|філія|верифік)[^()]*)\)\s*")
EDGE_SYMBOLS = re.compile(r"^[^\w«\"(]+|[^\w»\")!?.]+$")


def clean_title(title: str) -> str:
    """Назва для показу: без приміток дослідника в дужках і без прапорців та емодзі по краях.
    «🇺🇦 Максим Козицький (131 943 підп., t.me)» → «Максим Козицький»."""
    text = NOTE_IN_PARENS.sub(" ", title or "").strip()
    text = EDGE_SYMBOLS.sub("", text).strip()
    return re.sub(r"\s{2,}", " ", text) or (title or "").strip()


def slug(name: str) -> str:
    """Латинський ідентифікатор міста за офіційною транслітерацією (спрощено)."""
    text = unicodedata.normalize("NFC", name.lower())
    out = "".join(TRANSLIT.get(ch, ch) for ch in text)
    out = re.sub(r"[^a-z0-9]+", "-", out).strip("-")
    return out[:64] or "place"


def norm_hromada(title: str) -> str:
    """«Дрогобицька міська територіальна громада» і «Дрогобицька міська громада» — одне."""
    text = title.lower().replace("’", "'").replace("ʼ", "'")
    text = text.replace("територіальна ", "").replace(" тг", " громада")
    return re.sub(r"\s+", " ", text).strip()


def age_days(last_post: str | None, today: date) -> float | None:
    if not last_post:
        return None
    moment = datetime.fromisoformat(last_post.replace("Z", "+00:00")).astimezone(UTC)
    return (datetime.combine(today, datetime.max.time(), UTC) - moment).total_seconds() / 86400


def language(check: dict) -> str | None:
    uk, ru = check.get("letters_uk") or 0, check.get("letters_ru") or 0
    if uk + ru < 20:
        return None
    share = uk / (uk + ru)
    return "uk" if share >= 0.7 else "ru" if share < 0.3 else "mixed"


def activity(days: float | None) -> float:
    if days is None:
        return 0.0
    for limit, value in ((1, 1.0), (3, 0.8), (7, 0.5), (MAX_SILENCE_DAYS, 0.2)):
        if days <= limit:
            return value
    return 0.0


def score(check: dict, today: date) -> int:
    """Рейтинг 0–100.

    55 % — охоплення: log10(підписники) відносно 1 млн;
    25 % — активність: останній допис за добу 1.0, за 3 дні 0.8, за тиждень 0.5, за місяць 0.2;
    12 % — мова дописів: українська 1.0, змішана 0.5, російська 0.0, невідомо 0.5;
     8 % — канал вказує ідентифікатор медіа з реєстру Нацради.
    """
    subs = check.get("subscribers") or 0
    reach = min(1.0, math.log10(subs + 1) / 6) if subs > 0 else 0.0
    lang = {"uk": 1.0, "mixed": 0.5, "ru": 0.0, None: 0.5}[language(check)]
    registered = 1.0 if check.get("media_id") else 0.0
    act = activity(age_days(check.get("last_post"), today))
    return round(100 * (0.55 * reach + 0.25 * act + 0.12 * lang + 0.08 * registered))


class Builder:
    def __init__(self, today: date) -> None:
        self.today = today
        self.checks: dict[str, dict] = {}
        verify = SOURCE / "verify.jsonl"
        if verify.exists():
            for line in verify.read_text(encoding="utf-8").splitlines():
                if line.strip():
                    item = json.loads(line)
                    self.checks[item["handle"].lower()] = item
        blacklist = SOURCE / "blacklist.json"
        self.blacklist = {
            item["handle"].lower().lstrip("@")
            for item in (json.loads(blacklist.read_text(encoding="utf-8")) if blacklist.exists() else [])
            if item.get("handle")
        }
        self.rejected: list[dict] = []
        self.kept = 0
        # Канали, знайдені для топу області окремо (25.11.2026): {uid: [{handle, type}]}.
        top_extra = SOURCE / "top_extra.json"
        self.top_extra: dict[str, list[dict]] = (
            json.loads(top_extra.read_text(encoding="utf-8")) if top_extra.exists() else {}
        )

    def reject(self, where: str, handle: str, reason: str) -> None:
        self.rejected.append({"where": where, "handle": handle, "reason": reason})

    def channel(self, raw: dict, category: str, where: str, *, city: bool = False) -> dict | None:
        handle = str(raw.get("handle") or raw.get("telegram") or "").strip().lstrip("@")
        handle = handle.removeprefix("https://t.me/").removeprefix("t.me/").split("/")[0]
        if not HANDLE.match(handle):
            self.reject(where, handle, "invalid_handle")
            return None
        key = handle.lower()
        if key in self.blacklist:
            self.reject(where, handle, "blacklist")
            return None
        check = self.checks.get(key)
        if check is None:
            self.reject(where, handle, "not_verified")
            return None
        if check.get("status") != "ok":
            self.reject(where, handle, check.get("status") or "unknown")
            return None
        if check.get("is_group"):
            self.reject(where, handle, "group_not_channel")
            return None
        days = age_days(check.get("last_post"), self.today)
        if days is None or days > MAX_SILENCE_DAYS:
            self.reject(where, handle, "silent")
            return None
        # Канал малого міста — кілька сотень читачів; на рівні області поріг вищий.
        minimum = MIN_SUBSCRIBERS.get(
            category, MIN_SUBSCRIBERS["city" if city else "default"]
        )
        if (check.get("subscribers") or 0) < minimum:
            self.reject(where, handle, "too_small")
            return None
        if SPAM_TITLE.search(check.get("title") or ""):
            self.reject(where, handle, "spam_title")
            return None
        if OBSCENE.search(f"{check.get('title') or ''} {handle}"):
            self.reject(where, handle, "obscene")
            return None
        # «low» — дослідник сам не певен хендла чи назви: такий канал не показуємо.
        if raw.get("confidence") == "low":
            self.reject(where, handle, "low_confidence")
            return None
        self.kept += 1
        return {
            # Справжній регістр хендла — з адреси, яку перевірено.
            "handle": check["handle"],
            "title": clean_title(check.get("title") or raw.get("title") or handle),
            "category": category,
            "subscribers": check.get("subscribers"),
            "language": language(check),
            "media_id": check.get("media_id"),
            "last_post": check.get("last_post"),
            "score": score(check, self.today),
        }

    def resources(
        self, items: list[dict], where: str, *, city: bool = False
    ) -> tuple[list[dict], list[dict]]:
        channels, links = [], []
        for res in items or []:
            kind = res.get("kind", "")
            if res.get("telegram"):
                category = "official" if kind in OFFICIAL_KINDS else "media"
                channel = self.channel(
                    {"handle": res["telegram"], "title": res.get("name")}, category, where,
                    city=city,
                )
                if channel:
                    # Назва — справжня назва каналу з перевірки, а не примітка дослідника.
                    channels.append(channel)
            url = res.get("url")
            if url and str(url).startswith("https://"):
                links.append(
                    {"title": clean_title(res.get("name") or url),
                     "kind": SITE_KIND.get(kind, "media_site"), "url": url}
                )
        return channels, links

    def unofficial(
        self,
        items: list[dict],
        where: str,
        *,
        city: bool = False,
        official: frozenset[str] = frozenset(),
    ) -> list[dict]:
        out = []
        for raw in items or []:
            category = raw.get("type", "news")
            handle = str(raw.get("handle") or "").lstrip("@").lower()
            # «Офіційний» — лише з переліку офіційних ресурсів або з явного дозволеного
            # переліку, а не з позначки дослідника в неофіційному списку.
            if category not in CATEGORIES or (category == "official" and handle not in official):
                category = "news"
            channel = self.channel(raw, category, where, city=city)
            if channel:
                out.append(channel)
        return out

    @staticmethod
    def dedupe(channels: list[dict]) -> list[dict]:
        seen, out = set(), []
        for channel in channels:
            key = channel["handle"].lower()
            if key not in seen:
                seen.add(key)
                out.append(channel)
        return out

    @staticmethod
    def dedupe_links(links: list[dict]) -> list[dict]:
        seen, out = set(), []
        for link in links:
            key = link["url"].rstrip("/").lower()
            if key not in seen:
                seen.add(key)
                out.append(link)
        return out

    @staticmethod
    def hromadas(uid: str) -> dict[str, tuple[str | None, str | None, str]]:
        """Назва громади → (її ідентифікатор, ідентифікатор району, назва району) з карт
        застосунку. Ідентифікатори — ті самі, що в джерелі тривог."""
        path = ROOT / "app" / "assets" / "geo" / "hromadas" / f"{uid}.json"
        if not path.exists():
            return {}
        data = json.loads(path.read_text(encoding="utf-8"))
        raions = data["raions"]
        out = {}
        for h in data["hromadas"]:
            raion = raions[h["raion"]]
            out[norm_hromada(h["title"])] = (
                str(h["uid"]) if h.get("uid") else None,
                str(raion["uid"]) if raion.get("uid") else None,
                raion["title"],
            )
        return out

    @staticmethod
    def locate(hromadas: dict, city: dict) -> dict:
        """Громада й район міста за назвою громади з дослідження, а якщо її немає —
        за назвою міста («Дрогобич» → «Дрогобицька міська громада» шукається серед
        громад, назва яких починається з кореня назви міста)."""
        found = hromadas.get(norm_hromada(city.get("hromada") or ""))
        if found is None:
            name = (city.get("name") or "").lower().replace("’", "'")
            stem = name[: max(4, len(name) - 2)]
            matches = [
                v for k, v in hromadas.items()
                if k.startswith(stem) and " міська " in f" {k} "
            ]
            found = matches[0] if len(matches) == 1 else None
        if found is None:
            return {"raion": city.get("raion"), "raion_uid": None, "hromada_uid": None}
        hromada_uid, raion_uid, raion_title = found
        return {"raion": raion_title, "raion_uid": raion_uid, "hromada_uid": hromada_uid}

    def region(self, raw: dict, official_extra: list[dict]) -> dict:
        uid = str(raw["uid"])
        where = f"{uid} {raw.get('name')}"
        hromadas = self.hromadas(uid)
        o_channels, o_links = self.resources(list(raw.get("official", [])) + official_extra, where)
        oblast_channels = self.dedupe(
            o_channels
            + self.unofficial(raw.get("oblast_channels"), where)
            + self.unofficial(self.top_extra.get(uid, []), f"{where} / топ")
        )
        places, ids = [], set()
        for city in raw.get("cities", []):
            name = city.get("name", "").strip()
            if not name:
                continue
            cwhere = f"{where} / {name}"
            c_channels, c_links = self.resources(city.get("official", []), cwhere, city=True)
            channels = self.dedupe(
                c_channels + self.unofficial(city.get("channels"), cwhere, city=True)
            )
            place_id = slug(name)
            while place_id in ids:
                place_id += "-2"
            ids.add(place_id)
            places.append({
                "id": place_id,
                "name": name,
                "kind": {"oblast_center": "oblast_center"}.get(city.get("kind"),
                                                              "district" if uid == "31" else "city"),
                **self.locate(hromadas, city),
                "occupied": bool(city.get("occupied", False)),
                "channels": channels,
                "links": self.dedupe_links(c_links),
            })
        return {
            "uid": uid,
            "title": raw.get("name"),
            "checked_at": self.today.isoformat(),
            "oblast": {"channels": self.top(oblast_channels, places), "links": self.dedupe_links(o_links)},
            "places": places,
        }

    def top(self, oblast_channels: list[dict], places: list[dict]) -> list[dict]:
        """Топ-10 неофіційних каналів області з місцем у ньому.

        До кандидатів, крім каналів області, входять канали обласного центру: вони
        фактично пишуть про всю область. Офіційні йдуть окремо, як були."""
        official = [c for c in oblast_channels if c["category"] == "official"]
        pool = [c for c in oblast_channels if c["category"] != "official"]
        for place in places:
            if place["kind"] == "oblast_center":
                pool += [c for c in place["channels"] if c["category"] != "official"]
        pool = self.dedupe(sorted(pool, key=usefulness, reverse=True))
        top, rest, titles = [], [], set()
        for channel in pool:
            key = title_key(channel["title"])
            if len(top) < TOP_SIZE and key not in titles:
                titles.add(key)
                top.append(channel)
            else:
                rest.append(channel)
        ranked = [{**c, "rank": i} for i, c in enumerate(top, 1)]
        return official + ranked + rest


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--today", default=date.today().isoformat())
    args = parser.parse_args()
    builder = Builder(date.fromisoformat(args.today))

    official_path = SOURCE / "official_oblast.json"
    official = json.loads(official_path.read_text(encoding="utf-8")) if official_path.exists() else {}

    (OUT / "places").mkdir(parents=True, exist_ok=True)
    summary = {}
    for path in sorted((SOURCE / "regions").glob("*.json"), key=lambda p: int(p.stem)):
        raw = json.loads(path.read_text(encoding="utf-8"))
        region = builder.region(raw, official.get(str(raw["uid"]), []))
        (OUT / "places" / f"{region['uid']}.json").write_text(
            json.dumps(region, ensure_ascii=False, indent=1) + "\n", encoding="utf-8"
        )
        summary[region["uid"]] = {
            "places": len(region["places"]),
            "places_with_channels": sum(1 for p in region["places"] if p["channels"]),
            "channels": len(region["oblast"]["channels"])
            + sum(len(p["channels"]) for p in region["places"]),
        }

    national_raw = SOURCE / "national.json"
    if national_raw.exists():
        items = json.loads(national_raw.read_text(encoding="utf-8"))
        national = builder.dedupe(
            builder.unofficial(items, "national", official=NATIONAL_OFFICIAL)
        )
        (OUT / "national.json").write_text(
            json.dumps({"channels": national}, ensure_ascii=False, indent=1) + "\n",
            encoding="utf-8",
        )

    reasons: dict[str, int] = {}
    for item in builder.rejected:
        reasons[item["reason"]] = reasons.get(item["reason"], 0) + 1
    (SOURCE / "report.json").write_text(
        json.dumps(
            {"kept": builder.kept, "rejected_by_reason": reasons, "regions": summary,
             "rejected": builder.rejected},
            ensure_ascii=False, indent=1,
        ) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({"kept": builder.kept, "rejected": reasons}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
