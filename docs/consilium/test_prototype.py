"""Автотести прототипу «Відбій»: область → місто → канали.

Запуск:  python3 -m pytest -q /home/claude/consilium/tests/test_prototype.py -rA
Кожен тест перевіряє ОЧІКУВАНУ поведінку. Тест, що падає, — це дефект (ID у звіті
research/06-opponent.md, мітка в docstring тесту).
"""
from __future__ import annotations

import json
import re
from pathlib import Path

import pytest
from playwright.sync_api import Page, sync_playwright

PROTO = Path("/home/claude/consilium/prototype/index.html")
URL = PROTO.as_uri()
SHOTS = Path("/home/claude/consilium/tests/shots")
SHOTS.mkdir(parents=True, exist_ok=True)

_html = PROTO.read_text(encoding="utf-8")
_m = re.search(r"const DATA = (\{.*?\});\nconst GEO = (\{.*?\});\n", _html, re.S)
DATA = json.loads(_m.group(1))
GEO = json.loads(_m.group(2))
REGIONS = DATA["regions"]
UIDS = sorted(REGIONS, key=int)
ALL_PLACES = [(uid, p) for uid in UIDS for p in REGIONS[uid]["places"]]
BY_HANDLE = {}
for _uid in UIDS:
    for _c in REGIONS[_uid]["oblast"]["channels"]:
        BY_HANDLE[_c["handle"].lower()] = _c
    for _p in REGIONS[_uid]["places"]:
        for _c in _p["channels"]:
            BY_HANDLE[_c["handle"].lower()] = _c
for _c in DATA["national"]:
    BY_HANDLE[_c["handle"].lower()] = _c

T = 3000  # мс: довше чекати на прототип без мережі немає сенсу


# ----------------------------------------------------------------- фікстури
@pytest.fixture(scope="session")
def browser():
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        yield b
        b.close()


def _new_page(browser, width=393, height=851, scheme="light"):
    ctx = browser.new_context(viewport={"width": width, "height": height}, color_scheme=scheme)
    # Прототип не повинен ходити в мережу; t.me не відкриваємо.
    requests = []
    ctx.route(re.compile(r"^https?://"), lambda r: (requests.append(r.request.url), r.abort()))
    page = ctx.new_page()
    page.requests = requests
    page.set_default_timeout(T)
    page.errors = []
    page.on("pageerror", lambda e: page.errors.append("pageerror: " + str(e)))
    page.on("console", lambda m: page.errors.append("console: " + m.text) if m.type == "error" else None)
    return ctx, page


@pytest.fixture()
def page(browser):
    ctx, pg = _new_page(browser)
    pg.goto(URL)
    yield pg
    ctx.close()


def go(page: Page, hash_: str):
    """Перехід за адресою з очікуванням перемальовування: наш обробник hashchange
    зареєстровано після обробника застосунку, тож він спрацьовує вже після render()."""
    page.evaluate("""h => new Promise(res => {
        if (location.hash === h) return res();
        window.addEventListener('hashchange', () => res(), {once: true});
        setTimeout(res, 1500);
        location.hash = h; })""", hash_)


def title(page: Page) -> str:
    return page.inner_text("#title")


def expect_title(page: Page, want: str, timeout: int = T) -> str:
    """Чекає, доки екран перемалюється (hashchange асинхронний), і повертає заголовок."""
    try:
        page.wait_for_function("t => document.getElementById('title').textContent === t", arg=want, timeout=timeout)
    except Exception:
        pass
    return title(page)


def expand_all(page: Page):
    """Натиснути всі «Показати ще» (кнопка зникає після натискання)."""
    for _ in range(20):
        btn = page.locator("[data-more]")
        if not btn.count():
            return
        btn.first.click()


def sheet_open(page: Page) -> bool:
    return page.evaluate("document.getElementById('sheet').classList.contains('open')")


def active_testid(page: Page):
    return page.evaluate("document.activeElement && (document.activeElement.dataset.testid || document.activeElement.tagName)")


def toast_text(page: Page) -> str:
    page.wait_for_selector("#toast.show")
    return page.inner_text("#toast")


# ----------------------------------------------------------------- вкладки й «Назад»
TABS = {"map": ("#map", "Відбій"), "fav": ("#fav", "Мої міста"),
        "search": ("#search", "Пошук"), "db": ("#db", "Рейтинг каналів")}


@pytest.mark.parametrize("tab", list(TABS))
def test_tab_navigation(page, tab):
    go(page, "#o-27")  # почати не з цієї вкладки
    page.click(f'[data-testid="tab-{tab}"]')
    want_hash, want_title = TABS[tab]
    page.wait_for_function("h => (location.hash || '#map') === h", arg=want_hash)
    assert expect_title(page, want_title) == want_title
    cur = page.get_attribute(f'[data-testid="tab-{tab}"]', "aria-current")
    assert cur == "page"
    others = [page.get_attribute(f'[data-testid="tab-{t}"]', "aria-current") for t in TABS if t != tab]
    assert all(o == "false" for o in others)
    # логіка: кнопку «Назад» позначено hidden (візуально — див. test_hidden_buttons_really_hidden)
    assert page.get_attribute('[data-testid="back"]', "hidden") is not None
    assert not page.errors


def test_back_from_city_then_oblast(page):
    page.click('[data-testid="oblast-row"][data-uid="27"]')
    page.click('[data-testid="city-row"][data-pid="lviv"]')
    assert expect_title(page, "Львів") == "Львів"
    page.click('[data-testid="back"]')
    page.wait_for_function("location.hash === '#o-27'")
    assert expect_title(page, "Львівська область") == "Львівська область"
    page.click('[data-testid="back"]')
    page.wait_for_function("(location.hash || '#map') === '#map'")
    assert expect_title(page, "Відбій") == "Відбій"
    assert page.get_attribute('[data-testid="back"]', "hidden") is not None


def test_back_from_not_found(page):
    go(page, "#/xyz")
    page.click('[data-testid="back"]')
    page.wait_for_function("(location.hash || '#map') === '#map'")
    assert expect_title(page, "Відбій") == "Відбій"


def test_back_from_oblast_returns_to_search_tab(page):
    page.click('[data-testid="tab-search"]')
    page.fill('[data-testid="search-input"]', "Сумськ")
    page.click('[data-testid="result-place"][data-uid="20"][data-pid=""]')
    assert expect_title(page, "Сумська область") == "Сумська область"
    page.click('[data-testid="back"]')
    page.wait_for_function("location.hash === '#search'")


def test_back_from_city_opened_in_fav_returns_to_fav(page):
    """P-05: «Назад» з міста, відкритого з «Моїх міст», веде в область, а не назад у «Мої міста»."""
    go(page, "#p-27-lviv")
    page.click('[data-testid="fav-toggle"]')
    page.click('[data-testid="tab-fav"]')
    page.click('[data-testid="fav-row"]')
    assert expect_title(page, "Львів") == "Львів"
    page.click('[data-testid="back"]')
    page.wait_for_timeout(100)
    assert page.evaluate("location.hash") == "#fav", "очікувалось повернення до «Моїх міст»"


def test_browser_history_back(page):
    page.click('[data-testid="oblast-row"][data-uid="22"]')
    page.click('[data-testid="city-row"][data-pid="kharkiv"]')
    page.go_back()
    page.wait_for_function("location.hash === '#o-22'")
    assert expect_title(page, "Харківська область") == "Харківська область"
    page.go_back()
    page.wait_for_function("location.hash === ''")
    assert expect_title(page, "Відбій") == "Відбій"


# ----------------------------------------------------------------- карта: 27 областей
def _map_point(page: Page, uid: str):
    """Точка всередині контуру області: підпис області або центр контуру."""
    return page.evaluate("""uid => {
      const path = document.querySelector(`[data-testid=map-oblast][data-uid="${uid}"]`);
      path.scrollIntoView({block:'center'});
      const texts = [...document.querySelectorAll('svg.map text')];
      const geo = window.__geoLabel && window.__geoLabel[uid];
      const svg = path.ownerSVGElement, pt = svg.createSVGPoint();
      // підпис області — той самий порядок, що й GEO.oblasts без 30 і 31
      const idx = GEO.oblasts.filter(o => !['30','31'].includes(o.uid)).findIndex(o => o.uid === uid);
      let x, y;
      if (idx >= 0) { const t = texts[idx]; pt.x = +t.getAttribute('x'); pt.y = +t.getAttribute('y') - 3; }
      else { const b = path.getBBox(); pt.x = b.x + b.width/2; pt.y = b.y + b.height/2; }
      const s = pt.matrixTransform(svg.getScreenCTM());
      const hit = document.elementFromPoint(s.x, s.y);
      return {x: s.x, y: s.y, hit: hit && hit.dataset ? hit.dataset.uid || null : null};
    }""", uid)


@pytest.mark.parametrize("uid", UIDS)
def test_map_click_each_oblast(page, uid):
    pt = _map_point(page, uid)
    assert pt["hit"] == uid, f"у точці області {uid} під пальцем інша область: {pt['hit']}"
    page.mouse.click(pt["x"], pt["y"])
    page.wait_for_function("h => location.hash === h", arg=f"#o-{uid}")
    assert expect_title(page, REGIONS[uid]["title"]) == REGIONS[uid]["title"]
    assert not page.errors


@pytest.mark.parametrize("uid", UIDS)
@pytest.mark.parametrize("key", ["Enter", " "])
def test_map_keyboard_each_oblast(page, uid, key):
    page.focus(f'[data-testid="map-oblast"][data-uid="{uid}"]')
    page.keyboard.press(key if key != " " else "Space")
    page.wait_for_function("h => location.hash === h", arg=f"#o-{uid}")
    assert expect_title(page, REGIONS[uid]["title"]) == REGIONS[uid]["title"]


def test_map_targets_big_enough(page):
    """P-14: області на карті мають бути не менші за 24×24 px (WCAG 2.5.8)."""
    # Для крихітних Києва й Севастополя ціль — невидиме коло навколо них (map-hit).
    small = page.evaluate("""() => [...document.querySelectorAll('[data-testid=map-oblast]')]
      .map(p => { const hit = document.querySelector(`[data-testid=map-hit][data-uid="${p.dataset.uid}"]`);
        const r = (hit || p).getBoundingClientRect(); return [p.dataset.uid, Math.round(r.width), Math.round(r.height)]; })
      .filter(([u,w,h]) => w < 24 || h < 24)""")
    assert not small, f"замалі цілі на карті (uid, ширина, висота): {small}"


@pytest.mark.parametrize("uid", UIDS)
def test_oblast_list_click_and_enter(page, uid):
    row = f'[data-testid="oblast-row"][data-uid="{uid}"]'
    page.click(row)
    page.wait_for_function("h => location.hash === h", arg=f"#o-{uid}")
    assert expect_title(page, REGIONS[uid]["title"]) == REGIONS[uid]["title"]
    page.click('[data-testid="back"]')
    page.wait_for_function("(location.hash || '#map') === '#map'")
    page.focus(row)
    page.keyboard.press("Enter")
    page.wait_for_function("h => location.hash === h", arg=f"#o-{uid}")
    assert expect_title(page, REGIONS[uid]["title"]) == REGIONS[uid]["title"]


def test_oblast_list_has_27_sorted(page):
    rows = page.eval_on_selector_all('[data-testid="oblast-row"]', "els => els.map(e => e.dataset.uid)")
    assert len(rows) == 27 and set(rows) == set(UIDS)
    names = page.eval_on_selector_all('[data-testid="oblast-row"] .title', "els => els.map(e => e.textContent)")
    ok = page.evaluate("names => names.every((n,i) => i === 0 || names[i-1].localeCompare(n,'uk') <= 0)", names)
    assert ok


def test_oblast_row_channel_count_unique(page):
    """P-11: лічильник «N каналів» в переліку областей рахує дублікати (канал і в області, і в місті)."""
    bad = []
    for uid in UIDS:
        r = REGIONS[uid]
        uniq = {c["handle"].lower() for c in r["oblast"]["channels"]} | {
            c["handle"].lower() for p in r["places"] for c in p["channels"]}
        sub = page.inner_text(f'[data-testid="oblast-row"][data-uid="{uid}"] .sub')
        shown = int(re.search(r"(\d+) канал", sub).group(1))
        if shown != len(uniq):
            bad.append((uid, shown, len(uniq)))
    assert not bad, f"(uid, показано, унікальних): {bad}"


def test_plural_forms(page):
    """P-12: «1 каналів», «1 міст», «2 каналів» — неправильні форми числівників."""
    texts = []
    for h in ["#map"] + [f"#o-{u}" for u in UIDS] + ["#fav"]:
        go(page, h)
        texts.append(page.inner_text("#view"))
    text = "\n".join(texts)
    wrong = sorted(set(re.findall(r"(?<!\d)[2-9]?[1-4] (?:каналів|міст)\b|(?<!\d)[2-9]?1 (?:канали|міста)\b", text)))
    assert not wrong, f"неправильні форми: {wrong}"


# ----------------------------------------------------------------- міста
def test_every_city_row_clickable(page):
    bad = []
    for uid in UIDS:
        for p in REGIONS[uid]["places"]:
            go(page, f"#o-{uid}")
            page.click(f'[data-testid="city-row"][data-pid="{p["id"]}"]')
            try:
                page.wait_for_function("h => location.hash === h", arg=f"#p-{uid}-{p['id']}", timeout=1500)
            except Exception:
                bad.append((uid, p["id"], "no-nav"))
                continue
            if expect_title(page, p["name"], 1500) != p["name"]:
                bad.append((uid, p["id"], title(page)))
    assert not bad, bad
    assert not page.errors


def test_city_filter(page):
    go(page, "#o-27")
    total = page.locator('[data-testid="city-row"]').count()
    assert total == len(REGIONS["27"]["places"])
    page.fill('[data-testid="city-filter"]', "Дрогоб")
    names = page.eval_on_selector_all('[data-testid="city-row"] .title', "els => els.map(e => e.textContent)")
    # збіг і за назвою міста, і за районом («Дрогобицький район»)
    assert any(n.startswith("Дрогобич") for n in names) and len(names) < total
    assert page.is_visible('[data-testid="city-filter-clear"]')
    page.fill('[data-testid="city-filter"]', "Самбірськ")  # за районом
    assert page.locator('[data-testid="city-row"]').count() >= 1
    page.fill('[data-testid="city-filter"]', "zzzz")
    assert page.is_visible('[data-testid="city-empty"]')
    assert page.inner_text('[data-testid="city-empty"]') == "Нічого не знайдено"
    page.click('[data-testid="city-filter-clear"]')
    assert page.locator('[data-testid="city-row"]').count() == total
    assert page.input_value('[data-testid="city-filter"]') == ""
    assert page.get_attribute('[data-testid="city-filter-clear"]', "hidden") is not None
    assert active_testid(page) == "city-filter"


def test_city_filter_apostrophe_variants(page):
    go(page, "#o-12")
    for q in ["Кам'янка", "Камʼянка", "Кам’янка", "камянка"]:
        page.fill('[data-testid="city-filter"]', q)
        assert page.locator('[data-testid="city-row"]').count() == 1, q


def test_city_filter_ru_and_latin(page):
    """P-09: «Львов», «Lviv», «Дрогобыч» не знаходять Львів/Дрогобич."""
    go(page, "#o-27")
    misses = []
    for q in ["Львов", "Lviv", "Дрогобыч", "Стрый"]:
        page.fill('[data-testid="city-filter"]', q)
        if page.locator('[data-testid="city-row"]').count() == 0:
            misses.append(q)
    assert not misses, f"не знайдено: {misses}"


def test_city_filter_not_sticky_between_sessions(browser):
    """P-10: фільтр міст зберігається назавжди: через день область відкривається відфільтрованою."""
    ctx, pg = _new_page(browser)
    pg.goto(URL + "#o-27")
    pg.fill('[data-testid="city-filter"]', "zzzz")
    pg.goto(URL + "#map")
    pg.reload()
    go(pg, "#o-27")
    val = pg.input_value('[data-testid="city-filter"]')
    ctx.close()
    assert val == "", f"після перезапуску фільтр лишився: {val!r}"


def test_city_order_alphabetical(page):
    """P-08: міста в групі району відсортовано за кодами символів (І, Є, Ї — перед А)."""
    bad = []
    for uid in UIDS:
        go(page, f"#o-{uid}")
        groups = page.evaluate("""() => {
          const out = []; let cur = [];
          for (const el of document.querySelector('#city-list').children) {
            if (el.classList.contains('note')) { if (cur.length) out.push(cur); cur = []; }
            else if (el.dataset.testid === 'city-row' && !el.querySelector('.badge:not(.occ)')) cur.push(el.querySelector('.title').childNodes[0].textContent.trim());
          }
          if (cur.length) out.push(cur); return out; }""")
        for g in groups:
            ok = page.evaluate("g => g.every((n,i) => i === 0 || g[i-1].localeCompare(n,'uk') <= 0)", g)
            if not ok:
                bad.append((uid, g))
    assert not bad, bad


def test_occupied_wording_consistent(page):
    """P-17: у переліку «окуповане», на екрані міста — «тимчасово окуповане»."""
    go(page, "#o-23")
    badges = page.eval_on_selector_all('[data-testid="city-row"] .badge.occ', "els => els.map(e => e.textContent)")
    assert badges, "немає позначок окупації"
    assert all("тимчасово" in b for b in badges), badges


# ----------------------------------------------------------------- «Показати ще»
def _expand_and_check(page: Page, where: str, click_rows: bool):
    problems = []
    secs = page.evaluate("""() => [...document.querySelectorAll('[data-more]')].map(b => {
        const s = b.closest('section'); return {id: b.dataset.more, total: +s.querySelector('h2 .count').textContent,
          shown: s.querySelectorAll('.row').length, label: b.textContent}; })""")
    for s in secs:
        rest = s["total"] - s["shown"]
        if s["label"] != f"Показати ще {rest}":
            problems.append((where, s["id"], "label", s["label"], rest))
        page.click(f'[data-more="{s["id"]}"]')
        sel = f'[data-section="{s["id"]}"]'
        n = page.locator(f"{sel} .row").count()
        if n != s["total"]:
            problems.append((where, s["id"], "rows", n, s["total"]))
        if page.locator(f'[data-more="{s["id"]}"]').count():
            problems.append((where, s["id"], "button-left"))
        if click_rows:
            for i in range(s["shown"], n):
                row = page.locator(f"{sel} .row").nth(i)
                if row.get_attribute("data-testid") == "channel":
                    h = row.get_attribute("data-handle")
                    row.click()
                    if not sheet_open(page):
                        problems.append((where, s["id"], "row-not-clickable", h))
                    page.keyboard.press("Escape")
                else:
                    href = row.get_attribute("href") or ""
                    if not href.startswith("https://") or row.get_attribute("target") != "_blank":
                        problems.append((where, s["id"], "bad-link", href))
    return problems


def test_show_more_on_oblast_pages(page):
    problems = []
    for uid in UIDS:
        go(page, f"#o-{uid}")
        problems += _expand_and_check(page, uid, click_rows=True)
    assert not problems, problems
    assert not page.errors


def test_show_more_on_city_pages(page):
    problems = []
    first_in_oblast = set()
    for uid, p in ALL_PLACES:
        go(page, f"#p-{uid}-{p['id']}")
        deep = uid not in first_in_oblast or p["channels"]
        first_in_oblast.add(uid)
        problems += _expand_and_check(page, f"{uid}/{p['id']}", click_rows=bool(deep))
    assert not problems, problems[:20]
    assert not page.errors


def test_show_more_keeps_keyboard_focus(page):
    """P-13: після «Показати ще» з клавіатури фокус губиться (кнопку видалено)."""
    go(page, "#o-27")
    page.focus('[data-more="unofficial"]')
    page.keyboard.press("Enter")
    assert active_testid(page) not in ("BODY", None, "HTML"), "фокус пішов на body"


def test_city_page_has_no_duplicate_channels(page):
    """P-03: канал показано двічі на екрані міста («у місті» і «в області»)."""
    dups = []
    for uid, p in ALL_PLACES:
        if not p["channels"]:
            continue
        go(page, f"#p-{uid}-{p['id']}")
        expand_all(page)
        hs = page.eval_on_selector_all('#view [data-testid="channel"]', "els => els.map(e => e.dataset.handle.toLowerCase())")
        d = sorted({h for h in hs if hs.count(h) > 1})
        if d:
            dups.append((uid, p["id"], d))
    assert not dups, dups


# ----------------------------------------------------------------- шторка каналу
def _open_first_channel(page: Page, route="#p-27-lviv", handle="lvivtp"):
    go(page, route)
    sel = f'[data-testid="channel"][data-handle="{handle}"]'
    page.locator(sel).first.click()
    assert sheet_open(page)
    return sel


def test_sheet_links_have_correct_href(page):
    bad = []
    for route in ["#p-27-lviv", "#p-22-kharkiv", "#o-20", "#p-18-odesa"]:
        go(page, route)
        expand_all(page)
        handles = page.eval_on_selector_all('#view [data-testid="channel"]', "els => els.map(e => e.dataset.handle)")
        for h in dict.fromkeys(handles):
            page.locator(f'#view [data-testid="channel"][data-handle="{h}"]').first.click()
            # Моніторингові канали (рух цілей) — лише «Відкрити в Telegram», без стрічки (K-11).
            monitoring = BY_HANDLE[h.lower()].get("category") == "monitoring"
            tg = page.get_attribute('[data-testid="open-telegram"]', "href")
            if monitoring:
                if page.locator('[data-testid="open-feed"]').count():
                    bad.append((h, "monitoring has feed"))
            else:
                feed = page.get_attribute('[data-testid="open-feed"]', "href")
                if feed != f"https://t.me/s/{h}":
                    bad.append((h, feed))
            if tg != f"https://t.me/{h}":
                bad.append((h, tg))
            links = ['[data-testid="open-telegram"]'] + ([] if monitoring else ['[data-testid="open-feed"]'])
            for s in links:
                if page.get_attribute(s, "target") != "_blank" or "noopener" not in (page.get_attribute(s, "rel") or ""):
                    bad.append((h, s, "target/rel"))
            want = "open-telegram" if monitoring else "open-feed"
            if active_testid(page) != want:
                bad.append((h, "autofocus", active_testid(page)))
            page.keyboard.press("Escape")
    assert not bad, bad


def test_open_feed_opens_popup(page):
    _open_first_channel(page)
    with page.expect_popup():
        page.click('[data-testid="open-feed"]')
    page.wait_for_timeout(300)
    assert any(u.startswith("https://t.me/s/lvivtp") for u in page.requests), page.requests


def test_report_without_reason_shows_hint(page):
    _open_first_channel(page)
    page.click('[data-testid="report"]')
    assert page.is_visible('[data-testid="report-form"]')
    page.click('[data-testid="report-send"]')
    assert toast_text(page) == "Оберіть причину"
    assert sheet_open(page) and page.is_visible('[data-testid="report-form"]')


@pytest.mark.parametrize("reason", ["ru", "military", "dead", "wrong", "other"])
def test_report_with_reason_closes(page, reason):
    sel = _open_first_channel(page)
    page.click('[data-testid="report"]')
    page.check(f'[data-testid="reason-{reason}"]')
    page.click('[data-testid="report-send"]')
    assert not sheet_open(page)
    assert toast_text(page).startswith("Дякуємо")


def test_report_cancel_returns_to_channel(page):
    _open_first_channel(page)
    page.click('[data-testid="report"]')
    page.click('[data-testid="report-cancel"]')
    assert sheet_open(page)
    assert page.inner_text("#sheet-title") == BY_HANDLE["lvivtp"]["title"]
    assert page.is_visible('[data-testid="open-feed"]')


@pytest.mark.parametrize("how", ["close", "backdrop", "escape"])
def test_sheet_close_and_focus_return(page, how):
    sel = _open_first_channel(page)
    if how == "close":
        page.click('[data-testid="sheet-close"]')
    elif how == "backdrop":
        page.mouse.click(196, 20)
    else:
        page.keyboard.press("Escape")
    assert not sheet_open(page)
    assert page.evaluate("document.activeElement.dataset.handle") == "lvivtp", "фокус не повернувся на рядок каналу"


@pytest.mark.parametrize("how", ["send", "cancel-close", "escape-in-report"])
def test_focus_return_after_report_flow(page, how):
    """P-06: після скарги / «Скасувати» фокус не повертається на рядок каналу."""
    _open_first_channel(page)
    page.click('[data-testid="report"]')
    if how == "send":
        page.check('[data-testid="reason-dead"]')
        page.click('[data-testid="report-send"]')
    elif how == "cancel-close":
        page.click('[data-testid="report-cancel"]')
        page.click('[data-testid="sheet-close"]')
    else:
        page.keyboard.press("Escape")
    assert not sheet_open(page)
    got = page.evaluate("document.activeElement === document.body ? 'BODY' : (document.activeElement.dataset.handle || document.activeElement.id || document.activeElement.tagName)")
    assert got == "lvivtp", f"фокус: {got}"


def test_sheet_traps_focus(page):
    """P-07: шторка aria-modal, але Tab виходить зі шторки на сторінку під нею."""
    _open_first_channel(page)
    escaped = []
    for i in range(8):
        page.keyboard.press("Tab")
        inside = page.evaluate("document.getElementById('sheet').contains(document.activeElement)")
        if not inside:
            escaped.append((i + 1, active_testid(page)))
    assert not escaped, f"фокус вийшов зі шторки: {escaped[:3]}"


def test_official_national_channel_labelled_official(page):
    """P-02: «Повітряні Сили ЗСУ» (kpszsu) показано як «Неофіційний канал» з застереженням."""
    go(page, "#p-27-lviv")
    page.click('[data-more="national"]')
    page.click('[data-testid="channel"][data-handle="kpszsu"]')
    kind = page.inner_text("#sheet .note")
    assert kind.startswith("Офіційний"), kind


def test_channel_titles_have_no_research_notes(page):
    """P-01: у назвах каналів — примітки дослідника («підписників не знайдено», «telemetr.me», дати)."""
    pat = re.compile(r"підп\.|підписників не|telemetr|telagon|outsignal|не перевірено|не підтверджено|не знайдено|t\.me,|\d{2}\.\d{2}\.\d{4}|за kharkovblog")
    bad = sorted({c["title"] for c in BY_HANDLE.values() if pat.search(c["title"])})
    assert not bad, f"{len(bad)} назв із примітками, напр.: {bad[:4]}"


# ----------------------------------------------------------------- «Мої міста»
def test_fav_empty_state_and_find(page):
    page.click('[data-testid="tab-fav"]')
    page.wait_for_selector('[data-testid="fav-empty"]')
    page.click('[data-testid="fav-find"]')
    page.wait_for_function("location.hash === '#search'")
    assert page.is_visible('[data-testid="search-input"]')
    assert page.get_attribute('[data-testid="tab-search"]', "aria-current") == "page"


def test_fav_full_cycle(page):
    go(page, "#p-27-lviv")
    star = '[data-testid="fav-toggle"]'
    assert page.get_attribute(star, "aria-pressed") == "false"
    page.click(star)
    assert toast_text(page) == "Додано до «Моїх міст»"
    assert page.get_attribute(star, "aria-pressed") == "true"
    assert page.get_attribute("#fav-icon", "fill") == "currentColor"
    go(page, "#p-22-kharkiv")
    page.click(star)
    # позначка в переліку міст
    go(page, "#o-27")
    assert "★" in page.inner_text('[data-testid="city-row"][data-pid="lviv"]')
    # «Мої міста»
    page.click('[data-testid="tab-fav"]')
    page.wait_for_selector('[data-testid="fav-row"]')
    rows = page.eval_on_selector_all('[data-testid="fav-row"]', "els => els.map(e => e.dataset.pid)")
    assert rows == ["lviv", "kharkiv"]
    page.click('[data-testid="fav-row"][data-pid="kharkiv"]')
    assert expect_title(page, "Харків") == "Харків"
    page.click('[data-testid="tab-fav"]')
    page.wait_for_selector('[data-testid="fav-row"]')
    page.click('[data-testid="fav-remove"][data-pid="kharkiv"]')
    assert page.eval_on_selector_all('[data-testid="fav-row"]', "els => els.length") == 1
    # швидкі кнопки на карті
    page.click('[data-testid="tab-map"]')
    page.wait_for_selector('[data-testid="fav-chip"]')
    chips = page.eval_on_selector_all('[data-testid="fav-chip"]', "els => els.map(e => e.textContent)")
    assert chips == ["Львів"]
    assert "fav" in (page.get_attribute('[data-testid="map-oblast"][data-uid="27"]', "class") or "")
    page.click('[data-testid="fav-chip"]')
    assert expect_title(page, "Львів") == "Львів"
    # зняти зірочку в шапці
    page.click(star)
    assert page.get_attribute(star, "aria-pressed") == "false"
    page.click('[data-testid="tab-fav"]')
    page.wait_for_selector('[data-testid="fav-empty"]')
    page.click('[data-testid="tab-map"]')
    page.wait_for_selector('[data-testid="oblast-row"]')
    assert page.locator('[data-testid="fav-chip"]').count() == 0
    assert not page.errors


def test_fav_persists_after_reload(page):
    go(page, "#p-27-lviv")
    page.click('[data-testid="fav-toggle"]')
    page.reload()
    go(page, "#fav")
    assert page.locator('[data-testid="fav-row"]').count() == 1


def test_fav_remove_has_undo(page):
    """P-19: «Прибрати» в «Моїх містах» без підтвердження й без «Повернути»."""
    go(page, "#p-27-lviv")
    page.click('[data-testid="fav-toggle"]')
    go(page, "#fav")
    page.click('[data-testid="fav-remove"]')
    assert page.locator('[data-testid="fav-undo"]').count() == 1
    assert page.locator('[data-testid="fav-row"]').count() == 0
    page.click('[data-testid="fav-undo"]')
    assert page.locator('[data-testid="fav-row"]').count() == 1
    assert page.locator('[data-testid="fav-undo"]').count() == 0


# ----------------------------------------------------------------- пошук
def test_search_hint_and_empty(page):
    page.click('[data-testid="tab-search"]')
    page.wait_for_timeout(150)
    assert active_testid(page) == "search-input"
    for q in ["", "л", " л "]:
        page.fill('[data-testid="search-input"]', q)
        assert page.is_visible('[data-testid="search-hint"]'), repr(q)
    page.fill('[data-testid="search-input"]', "щщщщ")
    assert page.is_visible('[data-testid="search-empty"]')


def test_search_results_places_and_channels(page):
    page.click('[data-testid="tab-search"]')
    page.fill('[data-testid="search-input"]', "Львів")
    places = page.eval_on_selector_all('[data-testid="result-place"]', "els => els.map(e => [e.dataset.uid, e.dataset.pid])")
    assert ["27", "lviv"] in places and ["27", ""] in places
    chans = page.eval_on_selector_all('#results [data-testid="channel"]', "els => els.map(e => e.dataset.handle)")
    assert "lvivtp" not in chans or True
    assert any(h.lower().startswith("lviv") for h in chans)
    page.click('[data-testid="result-place"][data-pid="lviv"]')
    assert expect_title(page, "Львів") == "Львів"
    page.click('[data-testid="tab-search"]')
    assert page.input_value('[data-testid="search-input"]') == "Львів"
    page.click('[data-testid="result-place"][data-uid="27"][data-pid=""]')
    assert expect_title(page, "Львівська область") == "Львівська область"
    page.click('[data-testid="tab-search"]')
    page.fill('[data-testid="search-input"]', "lvivtp")
    page.click('#results [data-testid="channel"][data-handle="lvivtp"]')
    assert sheet_open(page) and page.inner_text("#sheet-title") == BY_HANDLE["lvivtp"]["title"]


def test_search_finds_national_channels(page):
    """P-15: пошук не бачить загальнонаціональних каналів (Повітряні Сили, Труха)."""
    page.click('[data-testid="tab-search"]')
    miss = []
    for q in ["Повітряні", "kpszsu", "Труха⚡️Україна"]:
        page.fill('[data-testid="search-input"]', q)
        if page.locator('#results [data-testid="channel"][data-handle="kpszsu"], #results [data-testid="channel"][data-handle="truexanewsua"]').count() == 0:
            miss.append(q)
    assert not miss, miss


def test_search_ru_and_latin(page):
    """P-09: пошук «Харьков», «Kharkiv», «Одесса», «Киев» нічого не знаходить."""
    page.click('[data-testid="tab-search"]')
    miss = []
    for q in ["Харьков", "Kharkiv", "Одесса", "Киев", "Николаев"]:
        page.fill('[data-testid="search-input"]', q)
        if page.locator('[data-testid="result-place"]').count() == 0:
            miss.append(q)
    assert not miss, miss


def test_search_truncation_is_announced(page):
    """P-16: показано 30 рядків, лічильник — більше, без «показано 30 з N»."""
    page.click('[data-testid="tab-search"]')
    page.fill('[data-testid="search-input"]', "ка")
    info = page.evaluate("""() => [...document.querySelectorAll('#results section')].map(s => [
        +s.querySelector('h2 .count').textContent, s.querySelectorAll('.row').length, s.innerText.includes('Показано')])""")
    hidden = [i for i in info if i[0] > i[1] and not i[2]]
    assert not hidden, f"(лічильник, показано, є примітка): {info}"


# ----------------------------------------------------------------- рейтинг
def test_rank_modes(page):
    page.click('[data-testid="tab-db"]')
    assert page.get_attribute('[data-testid="rank-unofficial"]', "aria-pressed") == "true"
    hs = page.eval_on_selector_all('[data-testid="section-rank"] [data-testid="channel"]', "els => els.map(e => e.dataset.handle)")
    assert hs and all(BY_HANDLE[h.lower()]["kind"] != "official" for h in hs)
    scores = [BY_HANDLE[h.lower()]["score"] for h in hs]
    assert scores == sorted(scores, reverse=True)
    page.click('[data-testid="section-rank"] [data-testid="channel"] >> nth=0')
    assert sheet_open(page) and not page.inner_text("#sheet .note").startswith("Офіційний")
    page.keyboard.press("Escape")
    page.click('[data-testid="rank-official"]')
    assert page.get_attribute('[data-testid="rank-official"]', "aria-pressed") == "true"
    assert page.get_attribute('[data-testid="rank-unofficial"]', "aria-pressed") == "false"
    assert "За підписниками" in page.inner_text('[data-testid="section-rank"] h2')
    hs = page.eval_on_selector_all('[data-testid="section-rank"] [data-testid="channel"]', "els => els.map(e => e.dataset.handle)")
    assert hs and all(BY_HANDLE[h.lower()]["kind"] == "official" for h in hs)
    subs = [BY_HANDLE[h.lower()]["subscribers"] or 0 for h in hs]
    assert subs == sorted(subs, reverse=True)
    for i in range(len(hs)):
        page.click(f'[data-testid="section-rank"] [data-testid="channel"] >> nth={i}')
        assert sheet_open(page) and page.inner_text("#sheet .note").startswith("Офіційний")
        page.keyboard.press("Escape")


@pytest.mark.parametrize("mode", ["unofficial", "official"])
def test_rank_scope_filter(page, mode):
    page.click('[data-testid="tab-db"]')
    page.click(f'[data-testid="rank-{mode}"]')
    bad, empty = [], []
    scopes = page.eval_on_selector_all('[data-testid="rank-scope"]', "els => els.map(e => e.dataset.scope)")
    assert len(scopes) == 28
    for sc in scopes:
        page.click(f'[data-testid="rank-scope"][data-scope="{sc}"]')
        assert page.get_attribute(f'[data-testid="rank-scope"][data-scope="{sc}"]', "aria-pressed") == "true"
        if not sc:
            continue
        rows = page.eval_on_selector_all('[data-testid="section-rank"] tbody tr', "els => els.map(e => e.children[2].querySelector('.note').textContent)")
        if any(r != REGIONS[sc]["short"] for r in rows):
            bad.append(sc)
        if not rows and not re.search(r"немає|ще не", page.inner_text('[data-testid="section-rank"]')):
            empty.append(sc)
    assert not bad, f"рядки чужих областей: {bad}"
    assert not empty, f"P-18: порожня таблиця без пояснення для областей {empty}"


def test_rank_stats_match_list(page):
    """P-20: «Каналів у базі» в методиці не збігається з кількістю каналів у прототипі."""
    page.click('[data-testid="tab-db"]')
    kept = int(page.inner_text('[data-testid="section-method"] dd >> nth=0'))
    uniq = len(BY_HANDLE)
    assert kept == uniq, f"показано «{kept}», унікальних каналів у даних {uniq}"


def test_rank_row_tap_target(page):
    """P-14: кнопки каналів у таблиці рейтингу — нижчі за 24 px."""
    page.click('[data-testid="tab-db"]')
    hs = page.eval_on_selector_all('[data-testid="section-rank"] [data-testid="channel"]', "els => els.map(e => Math.round(e.getBoundingClientRect().height))")
    assert min(hs) >= 24, f"мінімальна висота {min(hs)} px"


# ----------------------------------------------------------------- тема
def test_theme_cycle_light_system(browser):
    """Тема: до першого натискання — як у системі, далі кожне натискання змінює вигляд."""
    ctx, pg = _new_page(browser, scheme="light")
    pg.goto(URL)
    theme = lambda: pg.evaluate("document.documentElement.dataset.theme")
    assert theme() == "light"
    assert pg.get_attribute('[data-testid="theme"]', "aria-label") == "Тема: як у системі"
    seq = []
    for _ in range(3):
        pg.click('[data-testid="theme"]')
        seq.append((theme(), toast_text(pg)))
    pg.click('[data-testid="theme"]')
    pg.reload()
    persisted = theme()
    ctx.close()
    assert seq == [("dark", "Тема: темна"), ("light", "Тема: світла"), ("dark", "Тема: темна")]
    assert persisted == "light"  # після 4-го натискання — «світла»


def test_theme_first_click_changes_look(browser):
    """P-21: при світлій темі системи перше натискання (system→light) нічого не змінює на екрані."""
    ctx, pg = _new_page(browser, scheme="light")
    pg.goto(URL)
    before = pg.evaluate("getComputedStyle(document.body).backgroundColor")
    pg.click('[data-testid="theme"]')
    after = pg.evaluate("getComputedStyle(document.body).backgroundColor")
    ctx.close()
    assert before != after


def test_theme_follows_system_dark(browser):
    ctx, pg = _new_page(browser, scheme="dark")
    pg.goto(URL)
    t = pg.evaluate("document.documentElement.dataset.theme")
    ctx.close()
    assert t == "dark"


# ----------------------------------------------------------------- адреси
@pytest.mark.parametrize("hash_", ["#/xyz", "#o-999", "#p-27-nope", "#o-27/x/lviv", "#p-27-lviv/extra",
                                   "#o-__proto__", "#o-constructor", "#o-toString", "#o-hasOwnProperty",
                                   "#/o/__proto__", "#/o/constructor"])
def test_unknown_address(page, hash_):
    go(page, hash_)
    try:
        page.wait_for_selector('[data-testid="not-found"]', timeout=1000)
    except Exception:
        pass
    assert page.is_visible('[data-testid="not-found"]'), "немає екрана «Не знайдено»"
    assert expect_title(page, "Не знайдено") == "Не знайдено"
    assert not page.errors, page.errors
    page.click('[data-testid="go-home"]')
    page.wait_for_function("(location.hash || '#map') === '#map'")
    assert expect_title(page, "Відбій") == "Відбій"


def test_not_found_does_not_highlight_old_tab(page):
    page.click('[data-testid="tab-db"]')
    go(page, "#/xyz")
    cur = page.eval_on_selector_all("nav.tabs button", "els => els.filter(e => e.getAttribute('aria-current') === 'page').map(e => e.dataset.tab)")
    assert cur == [], f"на «Не знайдено» підсвічено вкладку {cur}"


def test_direct_links_to_every_place(browser):
    ctx, pg = _new_page(browser)
    bad = []
    for uid, p in ALL_PLACES:
        pg.goto(f"{URL}#p-{uid}-{p['id']}")
        if expect_title(pg, p["name"], 1500) != p["name"]:
            bad.append((uid, p["id"]))
    for uid in UIDS:
        pg.goto(f"{URL}#o-{uid}")
        if expect_title(pg, REGIONS[uid]["title"], 1500) != REGIONS[uid]["title"]:
            bad.append((uid,))
    errs = list(pg.errors)
    ctx.close()
    assert not bad, bad
    assert not errs, errs


def test_links_are_https(page):
    bad = []
    for h in [f"#o-{u}" for u in UIDS] + [f"#p-{u}-{p['id']}" for u, p in ALL_PLACES[::7]]:
        go(page, h)
        expand_all(page)
        for a in page.eval_on_selector_all('[data-testid="link"]', "els => els.map(e => [e.href, e.target, e.rel])"):
            if not a[0].startswith("https://") or a[1] != "_blank" or "noopener" not in a[2]:
                bad.append((h, a))
    assert not bad, bad


# ----------------------------------------------------------------- консоль
def test_no_js_errors_full_crawl(page):
    routes = ["#map", "#fav", "#search", "#db"] + [f"#o-{u}" for u in UIDS] + [f"#p-{u}-{p['id']}" for u, p in ALL_PLACES]
    for r in routes:
        go(page, r)
    page.click('[data-testid="tab-db"]')
    page.click('[data-testid="rank-official"]')
    page.click('[data-testid="tab-search"]')
    page.fill('[data-testid="search-input"]', "а")
    page.fill('[data-testid="search-input"]', "ар")
    assert not page.errors, page.errors


# ----------------------------------------------------------------- вузький екран 320 px
SCREENS = {
    "map": "#map", "oblast-27": "#o-27", "oblast-22": "#o-22", "oblast-31": "#o-31",
    "city-lviv": "#p-27-lviv", "city-kharkiv": "#p-22-kharkiv", "city-shakhtarske": None,
    "search": "#search", "db": "#db", "fav": "#fav", "notfound": "#/xyz",
}


def _longest_place():
    uid, p = max(ALL_PLACES, key=lambda x: len(x[1]["name"]))
    return f"#p-{uid}-{p['id']}"


def _prepare(pg, name):
    if name == "search":
        pg.fill('[data-testid="search-input"]', "Харків")
    if name == "fav":
        pg.evaluate("localStorage.setItem('vidbii:favs', JSON.stringify([{uid:'27',pid:'lviv'},{uid:'9',pid:%s}]))" % json.dumps(max(REGIONS['9']['places'], key=lambda p: len(p['name']))['id']))
        pg.evaluate("location.hash = '#map'; location.hash = '#fav'")
    expand_all(pg)


def _overflow_report(pg):
    return pg.evaluate("""() => {
      const doc = document.documentElement;
      const cut = [...document.querySelectorAll('h1, .row .title, .chip, .badge, .btn, td, .seg button, nav.tabs button')]
        .filter(e => e.offsetParent !== null && e.scrollWidth > e.clientWidth + 1)
        .map(e => e.tagName.toLowerCase() + ':' + e.textContent.trim().slice(0, 40));
      const wide = [...document.querySelectorAll('#view *')].filter(e => { const r = e.getBoundingClientRect(); return r.right > innerWidth + 1 && getComputedStyle(e).position !== 'fixed' && !e.closest('.chips'); })
        .map(e => e.tagName.toLowerCase() + '.' + e.className + ':' + Math.round(e.getBoundingClientRect().right)).slice(0, 5);
      return {hscroll: doc.scrollWidth > innerWidth, scrollWidth: doc.scrollWidth, cut, wide};
    }""")


@pytest.mark.parametrize("name", list(SCREENS))
def test_320px_no_horizontal_scroll(browser, name):
    ctx, pg = _new_page(browser, width=320, height=640)
    pg.goto(URL + (SCREENS[name] or _longest_place()))
    _prepare(pg, name)
    rep = _overflow_report(pg)
    pg.screenshot(path=str(SHOTS / f"320-light-{name}.png"), full_page=True)
    ctx.close()
    assert not rep["hscroll"] and not rep["wide"], rep


@pytest.mark.parametrize("name", list(SCREENS))
def test_320px_no_cut_text(browser, name):
    """P-04: на 320 px назви в шапці обрізаються «…» (довгі назви областей і міст)."""
    ctx, pg = _new_page(browser, width=320, height=640)
    pg.goto(URL + (SCREENS[name] or _longest_place()))
    _prepare(pg, name)
    rep = _overflow_report(pg)
    ctx.close()
    assert not rep["cut"], rep["cut"]


def test_320px_long_titles_in_header(browser):
    ctx, pg = _new_page(browser, width=320, height=640)
    pg.goto(URL)
    cut = []
    for uid in UIDS:
        go(pg, f"#o-{uid}")
        if pg.evaluate("(e => e.scrollWidth > e.clientWidth)(document.getElementById('title'))"):
            cut.append(REGIONS[uid]["title"])
    for uid, p in ALL_PLACES:
        go(pg, f"#p-{uid}-{p['id']}")
        if pg.evaluate("(e => e.scrollWidth > e.clientWidth)(document.getElementById('title'))"):
            cut.append(p["name"])
    ctx.close()
    assert not cut, f"{len(cut)} назв обрізано в шапці на 320 px, напр.: {cut[:8]}"


def test_320px_sheet_and_report_fit(browser):
    ctx, pg = _new_page(browser, width=320, height=568)
    pg.goto(URL + "#p-22-kharkiv")
    pg.click('[data-testid="channel"] >> nth=0')
    pg.screenshot(path=str(SHOTS / "320-light-sheet.png"))
    rep1 = _overflow_report(pg)
    pg.click('[data-testid="report"]')
    pg.screenshot(path=str(SHOTS / "320-light-report.png"))
    send_visible = pg.evaluate("(() => { const r = document.querySelector('[data-testid=report-send]').getBoundingClientRect(); return r.bottom <= innerHeight; })()")
    ctx.close()
    assert not rep1["hscroll"]
    assert send_visible, "кнопка «Надіслати» за межами екрана 320×568 — треба гортати шторку"


# ----------------------------------------------------------------- темна тема: знімки
DARK = ["map", "oblast-27", "city-lviv", "city-kharkiv", "search", "db", "fav", "notfound"]


@pytest.mark.parametrize("width", [393, 320])
def test_dark_theme_screenshots(browser, width):
    ctx, pg = _new_page(browser, width=width, height=851, scheme="dark")
    pg.goto(URL)
    assert pg.evaluate("document.documentElement.dataset.theme") == "dark"
    for name in DARK:
        go(pg, SCREENS[name])
        _prepare(pg, name)
        pg.screenshot(path=str(SHOTS / f"{width}-dark-{name}.png"), full_page=True)
    go(pg, "#p-27-lviv")
    pg.click('[data-testid="channel"] >> nth=2')
    pg.screenshot(path=str(SHOTS / f"{width}-dark-sheet.png"))
    pg.click('[data-testid="report"]')
    pg.click('[data-testid="report-send"]')
    pg.screenshot(path=str(SHOTS / f"{width}-dark-report-hint.png"))
    pg.keyboard.press("Escape")
    go(pg, "#db")
    pg.click('[data-testid="rank-official"]')
    pg.screenshot(path=str(SHOTS / f"{width}-dark-db-official.png"), full_page=True)
    errs = list(pg.errors)
    ctx.close()
    assert not errs


# ----------------------------------------------------------------- контраст (обидві теми)
CONTRAST_JS = """() => {
  const parse = c => { const m = c.match(/rgba?\\(([^)]+)\\)/); const v = m[1].split(/[ ,\\/]+/).filter(Boolean).map(Number); return [v[0], v[1], v[2], v.length > 3 ? v[3] : 1]; };
  const lum = ([r,g,b]) => { const f = x => { x /= 255; return x <= .03928 ? x/12.92 : Math.pow((x+.055)/1.055, 2.4); }; return .2126*f(r) + .7152*f(g) + .0722*f(b); };
  const blend = (fg, bg) => [0,1,2].map(i => fg[i]*fg[3] + bg[i]*(1-fg[3])).concat(1);
  const bgOf = el => { const stack = []; for (let e = el; e; e = e.parentElement) { const c = parse(getComputedStyle(e).backgroundColor); if (c[3] > 0) stack.push(c); if (c[3] >= 1) break; }
    let bg = [255,255,255,1]; if (stack.length && stack[stack.length-1][3] >= 1) bg = stack.pop(); while (stack.length) bg = blend(stack.pop(), bg); return bg; };
  const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p,q) => q-p); return (x+.05)/(y+.05); };
  const out = [];
  const sels = ['.note', '.row .sub', '.badge', '.badge.off', '.badge.ru', '.badge.media', '.badge.occ', '.score', '.more', 'nav.tabs button', '.chip', 'table.rank th', '.status-slot', '.empty'];
  for (const s of sels) for (const el of [...document.querySelectorAll(s)].slice(0, 3)) {
    if (!el.offsetParent) continue;
    const fg = blend(parse(getComputedStyle(el).color), bgOf(el)); const r = ratio(fg, bgOf(el));
    const size = parseFloat(getComputedStyle(el).fontSize);
    if (r < 4.5) out.push([s, Math.round(r*100)/100, size]);
  }
  // підписи карти
  for (const t of [...document.querySelectorAll('svg.map text')].slice(0, 2)) {
    const fg = parse(getComputedStyle(t).fill); const p = document.querySelector('svg.map path'); const bg = blend(parse(getComputedStyle(p).fill), bgOf(p.ownerSVGElement));
    const r = ratio(fg, bg); if (r < 4.5) out.push(['svg.map text', Math.round(r*100)/100, 9]);
  }
  return out;
}"""


@pytest.mark.parametrize("scheme", ["light", "dark"])
def test_text_contrast(browser, scheme):
    ctx, pg = _new_page(browser, scheme=scheme)
    low = []
    for h in ["#map", "#o-27", "#p-27-lviv", "#o-23", "#db"]:
        pg.goto(URL + h)
        low += [(h,) + tuple(x) for x in pg.evaluate(CONTRAST_JS)]
    ctx.close()
    assert not low, sorted(set(low))


@pytest.mark.parametrize("scheme", ["light", "dark"])
def test_focus_indicator_visible(browser, scheme):
    """P-11: індикатор фокуса з клавіатури помітний: контур ≥ 2 px з контрастом ≥ 3:1 до картки."""
    ctx, pg = _new_page(browser, scheme=scheme)
    pg.goto(URL + "#o-27")
    for _ in range(12):
        pg.keyboard.press("Tab")
        if pg.evaluate("document.activeElement.classList.contains('row')"):
            break
    res = pg.evaluate("""() => {
      const el = document.activeElement, cs = getComputedStyle(el);
      const parse = c => { const m = c.match(/rgba?\\(([^)]+)\\)/); const v = m[1].split(/[ ,\\/]+/).filter(Boolean).map(Number); return [v[0], v[1], v[2]]; };
      const lum = ([r,g,b]) => { const f = x => { x /= 255; return x <= .03928 ? x/12.92 : Math.pow((x+.055)/1.055, 2.4); }; return .2126*f(r) + .7152*f(g) + .0722*f(b); };
      const surface = parse(getComputedStyle(el.closest('.card') || document.body).backgroundColor);
      const ring = parse(cs.outlineColor);
      const [x, y] = [lum(surface), lum(ring)].sort((p,q) => q-p);
      return {style: cs.outlineStyle, width: parseFloat(cs.outlineWidth), contrast: (x+.05)/(y+.05)};
    }""")
    ctx.close()
    assert res["style"] != "none" and res["width"] >= 2, res
    assert res["contrast"] >= 3, f"контраст контуру фокуса з карткою {res['contrast']:.2f}:1 (треба ≥ 3:1)"


# ----------------------------------------------------------------- додаткові перевірки після першого прогону
@pytest.mark.parametrize("route", ["#map", "#fav", "#search", "#db", "#o-27"])
def test_hidden_buttons_really_hidden(page, route):
    """P-00: CSS `.icon-btn{display:inline-flex}` перекриває атрибут hidden — «Назад», ☆ і ✕ видно завжди."""
    go(page, route)
    page.wait_for_timeout(50)
    shown = page.evaluate("""() => ['back','fav-toggle','city-filter-clear'].map(id => document.getElementById(id))
        .filter(e => e && e.hidden && getComputedStyle(e).display !== 'none').map(e => e.id)""")
    assert not shown, f"приховані атрибутом, але видимі: {shown}"


def test_star_on_non_city_screen_does_not_toggle_last_city(page):
    """P-00b: на карті/області видно ☆ зі старим обробником — натискання додає/прибирає ОСТАННЄ відкрите місто."""
    go(page, "#p-27-lviv")
    expect_title(page, "Львів")
    go(page, "#o-22")
    expect_title(page, "Харківська область")
    if page.is_visible('[data-testid="fav-toggle"]'):
        page.click('[data-testid="fav-toggle"]')
    favs = page.evaluate("JSON.parse(localStorage.getItem('vidbii:favs') || '[]')")
    assert favs == [], f"на екрані Харківської області зірочка змінила обрані: {favs}"


def _row_title(page, el):
    return el.evaluate("e => (e.querySelector('.title').childNodes[0] || {}).textContent.trim()")


def test_sheet_title_matches_row(page):
    """P-23: один хендл — дві різні назви в базі; рядок показує одну, шторка — іншу."""
    bad = []
    routes = [f"#o-{u}" for u in UIDS] + [f"#p-{u}-{p['id']}" for u, p in ALL_PLACES if p["channels"]]
    for r in routes:
        go(page, r)
        expand_all(page)
        rows = page.locator('#view [data-testid="channel"]')
        for i in range(rows.count()):
            row = rows.nth(i)
            want = _row_title(page, row)
            row.click()
            got = page.inner_text("#sheet-title")
            if got != want:
                bad.append((r, row.get_attribute("data-handle"), want, got))
            page.keyboard.press("Escape")
    assert not bad, bad


def test_320px_titles_cut_even_with_hidden_fixed(browser):
    """P-04 (уточнення): навіть якщо виправити [hidden], частина назв у шапці на 320 px обрізана."""
    ctx, pg = _new_page(browser, width=320, height=640)
    pg.goto(URL)
    pg.add_style_tag(content="[hidden]{display:none!important}")
    cut = []
    for uid in UIDS:
        go(pg, f"#o-{uid}")
        expect_title(pg, REGIONS[uid]["title"], 1500)
        if pg.evaluate("(e => e.scrollWidth > e.clientWidth)(document.getElementById('title'))"):
            cut.append(REGIONS[uid]["title"])
    for uid, p in ALL_PLACES:
        go(pg, f"#p-{uid}-{p['id']}")
        expect_title(pg, p["name"], 1500)
        if pg.evaluate("(e => e.scrollWidth > e.clientWidth)(document.getElementById('title'))"):
            cut.append(p["name"])
    ctx.close()
    assert not cut, f"{len(cut)} назв обрізано: {cut}"


def test_proto_keys_raise_js_error(page):
    go(page, "#o-constructor")
    page.wait_for_timeout(100)
    assert not page.errors, page.errors
