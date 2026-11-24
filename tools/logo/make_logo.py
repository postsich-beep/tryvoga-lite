#!/usr/bin/env python3
"""Значок застосунку «Чутки»: вухо, що прислухається.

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
EAR = "#FFFFFF"
WAVE = "#FFCB52"
STROKE = 6.5

# Знак у полі 108 × 108: зовнішній завиток вуха, внутрішній завиток, дві звукові хвилі.
PATHS = [
    (
        EAR,
        "M46 50 C46 35 55 27 65 27 C76 27 83 36 83 47 C83 59 73 62 71 72 "
        "C69.5 79.5 64 84 57.5 82.5 C53 81.4 50.5 78 50 74",
    ),
    (EAR, "M55.5 51 C55.5 43.5 60 39 65.5 39 C70.5 39 73.5 43 73.5 47.5"),
    (WAVE, "M36 42 A14 14 0 0 0 36 62"),
    (WAVE, "M27 34 A25 25 0 0 0 27 70"),
]
#: Центр знака в полі.
CENTER = (55.0, 54.5)
#: Масштаб знака у видимому квадраті 72 × 72 і в адаптивному значку (безпечна зона 66).
PLATE_SCALE = 0.86
ADAPTIVE_SCALE = 0.68

ANDROID_LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}


def mark_svg() -> str:
    style = f'fill="none" stroke-width="{STROKE}" stroke-linecap="round" stroke-linejoin="round"'
    return "".join(f'<path d="{d}" stroke="{color}" {style}/>' for color, d in PATHS)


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
            android:strokeWidth="{STROKE}" />"""
        for color, d in PATHS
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
