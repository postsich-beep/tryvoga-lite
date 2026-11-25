#!/usr/bin/env python3
"""Значок застосунку «Відбій»: жовта мапа України й біла галочка — по всій країні відбій.

Варіант 3 «Україна» з аркуша tools/logo/variants.py, обраний 25.11.2026.
Геометрія знака задана тут один раз. Скрипт записує:
  - docs/logo.svg — значок для описів;
  - адаптивний значок Android (векторний передній план і колір тла);
  - растрові значки Android для старих версій та значки iOS;
  - app/lib/ui/logo_shape.dart — контур мапи для знака всередині застосунку.

Контур України (ukraine_outline.json) спрощено з app/assets/geo/ukraine.json:
© учасники OpenStreetMap, ліцензія ODbL.

Растрові файли малює tools/logo/render.js через Playwright (Chromium).
Той самий знак у застосунку малює app/lib/ui/logo.dart.

Запуск із кореня репозиторію: python tools/logo/make_logo.py
"""

from __future__ import annotations

import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "app/android/app/src/main/res"
IOS_ICONS = ROOT / "app/ios/Runner/Assets.xcassets/AppIcon.appiconset"

BACKGROUND = "#234A6E"
CHECK = "#FFFFFF"
MAP = "#FFCB52"

#: Мапа України в полі 108 × 108: центр і ширина.
MAP_CENTER, MAP_WIDTH = (54, 54), 60
#: Галочка; під білою лінією — широка лінія кольору тла, що відділяє її від мапи.
CHECK_PATH = "M43 54.5 L51.5 63 L68 43"


def ukraine_points() -> list[tuple[float, float]]:
    data = json.loads(Path(__file__).with_name("ukraine_outline.json").read_text("utf-8"))
    cx, cy = MAP_CENTER
    return [(round(cx + x * MAP_WIDTH, 2), round(cy + y * MAP_WIDTH, 2)) for x, y in data["points"]]


def ukraine_path() -> str:
    return "M" + " L".join(f"{x} {y}" for x, y in ukraine_points()) + " Z"


# Знак: (заливка чи лінія, колір, товщина, контур).
PATHS = [
    ("fill", MAP, 1.5, ukraine_path()),
    ("stroke", BACKGROUND, 13, CHECK_PATH),
    ("stroke", CHECK, 7, CHECK_PATH),
]
#: Центр знака в полі.
CENTER = (54, 54)
#: Масштаб знака у видимому квадраті 72 × 72 і в адаптивному значку: мапа має
#: вміститися в коло безпечної зони діаметром 66.
PLATE_SCALE = 1.0
ADAPTIVE_SCALE = 0.84

ANDROID_LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}


def mark_svg() -> str:
    out = []
    for kind, color, width, d in PATHS:
        fill = color if kind == "fill" else "none"
        out.append(
            f'<path d="{d}" fill="{fill}" stroke="{color}" stroke-width="{width}" '
            'stroke-linecap="round" stroke-linejoin="round"/>'
        )
    return "".join(out)


def icon_svg(size: int, shape: str) -> str:
    """Значок: squircle — заокруглений квадрат, square — суцільний квадрат (iOS)."""
    plate = (
        '<rect x="18" y="18" width="72" height="72" rx="18"/>'
        if shape == "squircle"
        else '<rect x="18" y="18" width="72" height="72"/>'
    )
    cx, cy = CENTER
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="18 18 72 72" '
        f'width="{size}" height="{size}">'
        f'<defs><clipPath id="plate">{plate}</clipPath></defs>'
        f'<g clip-path="url(#plate)">'
        f'<rect x="0" y="0" width="108" height="108" fill="{BACKGROUND}"/>'
        f'<g transform="translate(54 54) scale({PLATE_SCALE}) translate({-cx} {-cy})">'
        f"{mark_svg()}</g></g></svg>\n"
    )


def android_foreground() -> str:
    cx, cy = CENTER
    dx = round(54 - (54 + (cx - 54) * ADAPTIVE_SCALE), 2)
    dy = round(54 - (54 + (cy - 54) * ADAPTIVE_SCALE), 2)
    paths = "\n".join(
        f"""        <path
            android:fillColor="{color if kind == "fill" else "#00000000"}"
            android:pathData="{d}"
            android:strokeColor="{color}"
            android:strokeLineCap="round"
            android:strokeLineJoin="round"
            android:strokeWidth="{width}" />"""
        for kind, color, width, d in PATHS
    )
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!-- Створено tools/logo/make_logo.py. Не редагувати вручну. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <group
        android:pivotX="54"
        android:pivotY="54"
        android:scaleX="{ADAPTIVE_SCALE}"
        android:scaleY="{ADAPTIVE_SCALE}"
        android:translateX="{dx}"
        android:translateY="{dy}">
{paths}
    </group>
</vector>
"""


ADAPTIVE_ICON = """<?xml version="1.0" encoding="utf-8"?>
<!-- Створено tools/logo/make_logo.py. Не редагувати вручну. -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>
"""


def background_color() -> str:
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!-- Створено tools/logo/make_logo.py. Не редагувати вручну. -->
<resources>
    <color name="ic_launcher_background">{BACKGROUND}</color>
</resources>
"""


def dart_shape() -> str:
    flat = ", ".join(f"{x}, {y}" for x, y in ukraine_points())
    return f"""// Створено tools/logo/make_logo.py. Не редагувати вручну.
// Контур України: © учасники OpenStreetMap, ліцензія ODbL.

/// Мапа України для знака «Відбій» у полі 108 × 108: x, y, x, y…
const logoUkraine = <double>[{flat}];
"""


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, "utf-8")


def main() -> None:
    write(ROOT / "docs/logo.svg", icon_svg(256, "squircle"))
    write(RES / "drawable/ic_launcher_foreground.xml", android_foreground())
    write(RES / "mipmap-anydpi-v26/ic_launcher.xml", ADAPTIVE_ICON)
    write(RES / "values/ic_launcher_background.xml", background_color())
    write(ROOT / "app/lib/ui/logo_shape.dart", dart_shape())

    jobs: list[dict] = []
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)

        def raster(target: Path, size: int, shape: str) -> None:
            source = tmp_dir / f"{len(jobs)}.svg"
            source.write_text(icon_svg(size, shape), "utf-8")
            jobs.append({"svg": str(source), "png": str(target), "size": size})

        for density, size in ANDROID_LEGACY.items():
            raster(RES / f"mipmap-{density}/ic_launcher.png", size, "squircle")
        for image in json.loads((IOS_ICONS / "Contents.json").read_text("utf-8"))["images"]:
            points = float(image["size"].split("x")[0])
            scale = int(image["scale"].rstrip("x"))
            raster(IOS_ICONS / image["filename"], round(points * scale), "square")

        spec = tmp_dir / "jobs.json"
        spec.write_text(json.dumps(jobs), "utf-8")
        subprocess.run(  # noqa: S603, S607 — аргументи задано в коді
            ["node", str(Path(__file__).with_name("render.js")), str(spec)], check=True
        )
    print(f"Записано {len(jobs)} растрових значків і векторні файли")


if __name__ == "__main__":
    main()
