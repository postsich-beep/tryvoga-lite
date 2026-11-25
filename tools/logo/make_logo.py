#!/usr/bin/env python3
"""Значок застосунку «Відбій»: карта України з позначкою «відбій».

Геометрія знака задана тут один раз. Скрипт записує:
  - docs/logo.svg — значок для описів;
  - адаптивний значок Android (векторний передній план і колір тла);
  - растрові значки Android для старих версій та значки iOS.

Потрібні: Python із пакетом shapely та Node.js із Playwright (Chromium) —
растрові файли малює tools/logo/render.js.
Той самий знак у застосунку малює app/lib/ui/logo.dart; контур України для нього
скрипт записує в app/lib/ui/logo_outline.dart.

Контур України (ukraine_outline.json) спрощено з app/assets/geo/ukraine.json:
© учасники OpenStreetMap, ліцензія ODbL. Варіант значка обрав власник проєкту
25 листопада 2026 року з пропозицій у tools/logo/variants.py (номер 3).

Запуск із кореня репозиторію: python tools/logo/make_logo.py
"""

from __future__ import annotations

import json
import subprocess
import tempfile
from pathlib import Path

from shapely.geometry import LineString, Polygon

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "app/android/app/src/main/res"
IOS_ICONS = ROOT / "app/ios/Runner/Assets.xcassets/AppIcon.appiconset"

BACKGROUND = "#234A6E"
CHECK = "#FFFFFF"
MAP = "#FFCB52"

#: Центр знака в полі 108 × 108 і ширина контуру України.
CENTER = (54.0, 54.0)
MAP_WIDTH = 60.0
#: Позначка поверх карти. Під нею — ширша лінія кольору тла, щоб позначку було видно.
CHECK_PATH = "M43 54.5 L51.5 63 L68 43"
CHECK_WIDTH = 7
HALO_WIDTH = 13
#: Обвідка контуру того самого кольору, що й заливка: заокруглює гострі кути.
MAP_EDGE = 1.5
#: Масштаб знака у видимому квадраті 72 × 72 і в адаптивному значку (безпечна зона 66).
PLATE_SCALE = 0.96
ADAPTIVE_SCALE = 0.86

ANDROID_LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}


def outline_points() -> list[tuple[float, float]]:
    """Контур України в полі 108 × 108."""
    data = json.loads(Path(__file__).with_name("ukraine_outline.json").read_text("utf-8"))
    cx, cy = CENTER
    return [
        (round(cx + x * MAP_WIDTH, 2), round(cy + y * MAP_WIDTH, 2)) for x, y in data["points"]
    ]


def outline_path() -> str:
    return "M" + " L".join(f"{x:g} {y:g}" for x, y in outline_points()) + " Z"


def mark_svg() -> str:
    line = 'fill="none" stroke-linecap="round" stroke-linejoin="round"'
    return (
        f'<path d="{outline_path()}" fill="{MAP}" stroke="{MAP}" '
        f'stroke-width="{MAP_EDGE}" stroke-linejoin="round"/>'
        f'<path d="{CHECK_PATH}" stroke="{BACKGROUND}" stroke-width="{HALO_WIDTH}" {line}/>'
        f'<path d="{CHECK_PATH}" stroke="{CHECK}" stroke-width="{CHECK_WIDTH}" {line}/>'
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


def android_vector(paths: str) -> str:
    cx, cy = CENTER
    dx = round(54 - (54 + (cx - 54) * ADAPTIVE_SCALE), 2)
    dy = round(54 - (54 + (cy - 54) * ADAPTIVE_SCALE), 2)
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


def android_line(color: str, width: float, data: str) -> str:
    return f"""        <path
            android:fillColor="#00000000"
            android:pathData="{data}"
            android:strokeColor="{color}"
            android:strokeLineCap="round"
            android:strokeLineJoin="round"
            android:strokeWidth="{width}" />"""


def android_foreground() -> str:
    """Передній план адаптивного значка: карта, обвідка позначки кольором тла, позначка."""
    shape = f"""        <path
            android:fillColor="{MAP}"
            android:pathData="{outline_path()}"
            android:strokeColor="{MAP}"
            android:strokeLineJoin="round"
            android:strokeWidth="{MAP_EDGE}" />"""
    return android_vector(
        "\n".join(
            [
                shape,
                android_line(BACKGROUND, HALO_WIDTH, CHECK_PATH),
                android_line(CHECK, CHECK_WIDTH, CHECK_PATH),
            ]
        )
    )


def monochrome_path() -> str:
    """Знак однією фігурою: карта з прорізом довкола позначки та сама позначка.

    Система фарбує одноколірний значок одним кольором, тому обвідку кольору тла
    тут замінює справжній проріз у карті.
    """
    points = [float(value) for value in CHECK_PATH.replace("M", "").replace("L", "").split()]
    line = LineString(list(zip(points[0::2], points[1::2], strict=True)))
    shape = (
        Polygon(outline_points())
        .buffer(MAP_EDGE / 2)
        .difference(line.buffer(HALO_WIDTH / 2))
        .union(line.buffer(CHECK_WIDTH / 2))
    )
    parts = list(shape.geoms) if shape.geom_type == "MultiPolygon" else [shape]
    rings = [ring for part in parts for ring in (part.exterior, *part.interiors)]
    return " ".join(
        "M" + " L".join(f"{x:.2f} {y:.2f}" for x, y in ring.coords[:-1]) + " Z" for ring in rings
    )


def android_monochrome() -> str:
    """Одноколірний значок для тематичних значків Android."""
    return android_vector(f"""        <path
            android:fillColor="#FFFFFF"
            android:fillType="evenOdd"
            android:pathData="{monochrome_path()}" />""")


def dart_outline() -> str:
    """Контур України для знака в застосунку (app/lib/ui/logo.dart)."""
    numbers = [f"{value:g}" for point in outline_points() for value in point]
    rows = [", ".join(numbers[i : i + 12]) for i in range(0, len(numbers), 12)]
    body = "\n".join(f"  {row}," for row in rows)
    return f"""// Створено tools/logo/make_logo.py. Не редагувати вручну.

/// Контур України для знака застосунку: [x, y, x, y, ...] у полі 108 × 108.
/// Спрощено з меж областей; дані © учасники OpenStreetMap, ліцензія ODbL.
const ukraineOutline = <double>[
{body}
];

/// Позначка поверх карти: три точки ламаної.
const checkPoints = <double>[43, 54.5, 51.5, 63, 68, 43];
"""


ADAPTIVE_ICON = """<?xml version="1.0" encoding="utf-8"?>
<!-- Створено tools/logo/make_logo.py. Не редагувати вручну. -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />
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
    write(RES / "drawable/ic_launcher_monochrome.xml", android_monochrome())
    write(ROOT / "app/lib/ui/logo_outline.dart", dart_outline())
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
