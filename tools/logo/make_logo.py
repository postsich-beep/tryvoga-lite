#!/usr/bin/env python3
"""Значок застосунку «Відбій»: хвиля сигналу затихає й переходить у позначку.

Геометрія знака задана тут один раз. Скрипт записує:
  - docs/logo.svg — значок для описів;
  - адаптивний значок Android (векторний передній план і колір тла);
  - растрові значки Android для старих версій та значки iOS.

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
WAVE = "#FFCB52"

# Знак у полі 108 × 108: (колір, товщина лінії, контур).
# Хвиля сигналу з двох півхвиль, що слабшають; її наступний змах — уже позначка.
PATHS = [
    (WAVE, 6.5, "M27 57 C32.04 33.88 35.96 33.88 41 57 C45.14 71.28 48.36 71.28 52.5 57"),
    (CHECK, 7, "M52.5 57 L61 65.5 L80.5 43"),
]
#: Центр знака в полі.
CENTER = (53.75, 53.7)
#: Масштаб знака у видимому квадраті 72 × 72 і в адаптивному значку (безпечна зона 66).
PLATE_SCALE = 0.86
ADAPTIVE_SCALE = 0.74

ANDROID_LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}


def mark_svg() -> str:
    style = 'fill="none" stroke-linecap="round" stroke-linejoin="round"'
    return "".join(
        f'<path d="{d}" stroke="{color}" stroke-width="{width}" {style}/>'
        for color, width, d in PATHS
    )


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
            android:fillColor="#00000000"
            android:pathData="{d}"
            android:strokeColor="{color}"
            android:strokeLineCap="round"
            android:strokeLineJoin="round"
            android:strokeWidth="{width}" />"""
        for color, width, d in PATHS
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


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, "utf-8")


def main() -> None:
    write(ROOT / "docs/logo.svg", icon_svg(256, "squircle"))
    write(RES / "drawable/ic_launcher_foreground.xml", android_foreground())
    write(RES / "mipmap-anydpi-v26/ic_launcher.xml", ADAPTIVE_ICON)
    write(RES / "values/ic_launcher_background.xml", background_color())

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
