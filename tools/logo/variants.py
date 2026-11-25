#!/usr/bin/env python3
"""Варіанти значка «Відбій»: аркуш для вибору.

Чинний значок малює tools/logo/make_logo.py. Тут лежать пропозиції: кожна — це
назва, пояснення, колір тла й контури в полі 108 × 108. Обраний варіант переноситься
в make_logo.py та app/lib/ui/logo.dart.

25 листопада 2026 року власник проєкту обрав варіант 3 («Україна»): він і став значком.

Запуск із кореня репозиторію:
  python tools/logo/variants.py sheet.html          # усі варіанти
  python tools/logo/variants.py sheet.html 3,12     # лише вказані номери
  node tools/logo/sheet.js "$PWD/sheet.html" sheet.png 2

Контур України (ukraine_outline.json) спрощено з app/assets/geo/ukraine.json:
© учасники OpenStreetMap, ліцензія ODbL.
"""
import json
import math
import sys
from pathlib import Path

GREEN, BLUE, SKY, YELLOW, WHITE = "#1F8F5F", "#234A6E", "#2F7FC1", "#FFCB52", "#FFFFFF"


def S(d, color, w, op=1.0):
    return (f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}" stroke-opacity="{op}" '
            f'stroke-linecap="round" stroke-linejoin="round"/>')


def F(d, color, soft=0.0, op=1.0):
    stroke = f' stroke="{color}" stroke-width="{soft}" stroke-linejoin="round"' if soft else ""
    return f'<path d="{d}" fill="{color}" fill-opacity="{op}"{stroke}/>'


def arc(cx, cy, r, mid, half):
    a0, a1 = math.radians(mid - half), math.radians(mid + half)
    large = 1 if half > 90 else 0
    return (f"M{cx + r * math.cos(a0):.2f} {cy + r * math.sin(a0):.2f} "
            f"A{r} {r} 0 {large} 1 {cx + r * math.cos(a1):.2f} {cy + r * math.sin(a1):.2f}")


def ukraine(cx, cy, width):
    data = json.loads(Path(__file__).with_name("ukraine_outline.json").read_text("utf-8"))
    pts = [(cx + x * width, cy + y * width) for x, y in data["points"]]
    return "M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in pts) + " Z"


C = []  # (назва, пояснення, тло, вміст)

# 1. Гучномовець замовк
C.append(("Гучномовець", "Сирена замовкла: замість звуку — галочка", GREEN,
          F("M28.5 47 H36.5 L49.5 36 V72 L36.5 61 H28.5 Z", WHITE, 4)
          + S("M58 55 L65.5 62.5 L79.5 45", WHITE, 7)))

# 2. Маячок тривоги згас
C.append(("Маячок згас", "Сигнальний маячок більше не блимає", GREEN,
          '<g transform="translate(0 2)">'
          + f'<rect x="33" y="67" width="42" height="9" rx="4.5" fill="{WHITE}"/>'
          + F("M39 67 V52 A15 15 0 0 1 69 52 V67 Z", WHITE)
          + S("M46.5 54.5 L52 60 L62 47.5", GREEN, 5)
          + S("M54 24 V29", WHITE, 4.5, 0.5) + S("M32.5 33 L36 36.5", WHITE, 4.5, 0.5)
          + S("M75.5 33 L72 36.5", WHITE, 4.5, 0.5) + "</g>"))

# 3. Україна
C.append(("Україна", "По всій країні відбій: карта й галочка", BLUE,
          F(ukraine(54, 54, 60), YELLOW, 1.5)
          + S("M43 54.5 L51.5 63 L68 43", BLUE, 13) + S("M43 54.5 L51.5 63 L68 43", WHITE, 7)))

# 4. Чисте небо
rays = "".join(S(f"M{54 + 24 * math.cos(math.radians(a)):.2f} {54 + 24 * math.sin(math.radians(a)):.2f} "
                 f"L{54 + 31 * math.cos(math.radians(a)):.2f} {54 + 31 * math.sin(math.radians(a)):.2f}", YELLOW, 5.5)
               for a in range(0, 360, 45))
C.append(("Чисте небо", "Небо чисте: сонце з галочкою", SKY,
          f'<circle cx="54" cy="54" r="17.5" fill="{YELLOW}"/>' + rays
          + S("M46 54.5 L51.5 60 L62.5 47.5", BLUE, 5.5)))

# 5. Щит
C.append(("Щит", "Безпечно: загроза минула", GREEN,
          F("M54 29 L75 36.5 V53 C75 65.5 66 74.5 54 79 C42 74.5 33 65.5 33 53 V36.5 Z", WHITE, 4)
          + S("M44 54 L51.5 61.5 L65 45.5", GREEN, 6.5)))

# 6. Дім
C.append(("Дім", "Можна повертатися з укриття додому", GREEN,
          F("M54 30 L79 51.5 H72.5 V76 H35.5 V51.5 H29 Z", WHITE, 4)
          + S("M45 59 L52 66 L64.5 51", GREEN, 6.5)))

# 7. Дзвоник
C.append(("Дзвоник", "Сповіщення, на яке чекають: відбій", BLUE,
          F("M54 29 C43.5 29 37.5 36.5 37.5 47 V58 L31.5 66.5 V69.5 H76.5 V66.5 L70.5 58 V47 C70.5 36.5 64.5 29 54 29 Z", WHITE, 3)
          + S("M48.5 76 A6 6 0 0 0 59.5 76", WHITE, 5)
          + S("M46 53.5 L52 59.5 L63 46.5", BLUE, 5.5)))

# 8. Літера В
C.append(("Літера «В»", "Перша літера назви з позначкою «підтверджено»", BLUE,
          S("M35 31 V77 M35 31 H48 C57 31 61 36 61 42 C61 48.5 57 53 48 53 H35 "
            "M35 53 H50.5 C60.5 53 65 58.5 65 65 C65 71.5 60.5 77 50.5 77 H35", WHITE, 8)
          + f'<circle cx="72" cy="39" r="13.5" fill="{BLUE}"/><circle cx="72" cy="39" r="10.5" fill="{YELLOW}"/>'
          + S("M66.8 39.3 L70.5 43 L77.5 34.8", BLUE, 3.6)))

# 9. Радар
sweep = (f"M54 54 L{54 + 27 * math.cos(math.radians(-80)):.2f} {54 + 27 * math.sin(math.radians(-80)):.2f} "
         f"A27 27 0 0 1 {54 + 27 * math.cos(math.radians(-25)):.2f} {54 + 27 * math.sin(math.radians(-25)):.2f} Z")
C.append(("Радар", "На радарі чисто: жодної цілі", BLUE,
          f'<circle cx="54" cy="54" r="27" fill="none" stroke="{WHITE}" stroke-opacity="0.6" stroke-width="3.5"/>'
          + f'<circle cx="54" cy="54" r="15" fill="none" stroke="{WHITE}" stroke-opacity="0.35" stroke-width="3"/>'
          + F(sweep, YELLOW, 0, 0.55)
          + S(f"M54 54 L{54 + 27 * math.cos(math.radians(-25)):.2f} {54 + 27 * math.sin(math.radians(-25)):.2f}", YELLOW, 4)
          + S("M43 56.5 L50 63.5 L62 49", BLUE, 11) + S("M43 56.5 L50 63.5 L62 49", WHITE, 6)))

# 10. Птах
C.append(("Птах", "Птах у чистому небі: тривога минула", SKY,
          F("M25 47 C36 42.5 47 46 54.5 56 C57.5 44 67 33.5 83 30 C75 38.5 70.5 48 66.5 60 "
            "C64.5 66 60 71 55.5 74 L50 83 L50.5 73 C47 71.5 44.5 68.5 43.5 64.5 C40 56 33.5 50 25 47 Z", WHITE, 2.5)))

# 11. Мітка на карті
C.append(("Мітка", "У вашому місці відбій", GREEN,
          F("M54 28 C42 28 33.5 37 33.5 48.5 C33.5 61.5 46.5 72 54 81.5 C61.5 72 74.5 61.5 74.5 48.5 C74.5 37 66 28 54 28 Z", WHITE, 3)
          + S("M44.5 48.5 L51.5 55.5 L64 41", GREEN, 6.5)))

# 12. Просто галочка
C.append(("Галочка", "Найпростіше: зелений сигнал «усе, відбій»", GREEN,
          S(arc(54, 54, 26, 135, 150), WHITE, 6)
          + S("M41.5 54.5 L51 64 L74 37", WHITE, 8)))

# 13. Попередження знято
C.append(("Знак без «!»", "Знак попередження, де замість «!» — галочка", GREEN,
          F("M54 31 L79 74.5 H29 Z", WHITE, 7)
          + S("M45 61 L51.5 67.5 L63.5 53.5", GREEN, 6)))

# 14. Сигнал відбою
C.append(("Сигнал", "Сигнал відбою розходиться на всі боки", GREEN,
          S("M43 55 L50.5 62.5 L65.5 46", WHITE, 7.5)
          + S(arc(54, 54, 25, 180, 38), YELLOW, 6) + S(arc(54, 54, 25, 0, 38), YELLOW, 6)
          + S(arc(54, 54, 34, 180, 24), YELLOW, 6, 0.6) + S(arc(54, 54, 34, 0, 24), YELLOW, 6, 0.6)))

n = [0]


def icon(bg, body, size, shape="sq"):
    n[0] += 1
    plate = ('<rect x="18" y="18" width="72" height="72" rx="18"/>' if shape == "sq"
             else '<circle cx="54" cy="54" r="36"/>')
    scale = 1.0 if shape == "sq" else 0.86
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="18 18 72 72" width="{size}" height="{size}">'
            f'<defs><clipPath id="p{n[0]}">{plate}</clipPath></defs><g clip-path="url(#p{n[0]})">'
            f'<rect width="108" height="108" fill="{bg}"/>'
            f'<g transform="translate(54 54) scale({scale}) translate(-54 -54)">{body}</g></g></svg>')


only = [int(x) for x in sys.argv[2].split(",")] if len(sys.argv) > 2 else None
tiles = []
for i, (name, meaning, bg, body) in enumerate(C, 1):
    if only and i not in only:
        continue
    tiles.append(
        f'<div class="t"><div class="row">{icon(bg, body, 150)}'
        f'<div class="small">{icon(bg, body, 64, "c")}{icon(bg, body, 40)}</div></div>'
        f'<div class="n"><b>{i}</b> {name}</div><div class="m">{meaning}</div></div>')
html = f'''<html><head><meta charset="utf-8"><style>
body{{margin:0;background:#EEF0F4;font-family:Roboto,"Noto Sans",Arial,sans-serif;color:#1B2B3C}}
h1{{font-size:26px;margin:0;padding:22px 24px 4px}} p{{margin:0;padding:0 24px 10px;font-size:15px;color:#5A6675}}
.g{{display:grid;grid-template-columns:1fr 1fr;gap:14px;padding:10px 16px 24px}}
.t{{background:#fff;border-radius:18px;padding:14px}}
.row{{display:flex;gap:12px;align-items:flex-end}} .small{{display:flex;flex-direction:column;gap:10px;align-items:center}}
.n{{font-size:19px;margin-top:10px}} .n b{{display:inline-block;min-width:26px;height:26px;line-height:26px;text-align:center;border-radius:13px;background:#1B2B3C;color:#fff;font-size:15px;margin-right:6px}}
.m{{font-size:13.5px;color:#5A6675;margin-top:4px;line-height:1.3}}
</style></head><body><h1>Відбій — варіанти значка</h1><p>Великий значок, круглий (як на Android) і маленький. Скажіть номер — поставлю його в застосунок.</p>
<div class="g">{"".join(tiles)}</div></body></html>'''
open(sys.argv[1], "w", encoding="utf-8").write(html)
print(len(tiles), "варіантів")
