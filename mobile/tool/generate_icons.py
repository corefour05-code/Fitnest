"""Generates the Android launcher icons and launch-screen artwork for Fitnest.

Run from the mobile/ folder:  python tool/generate_icons.py
Brand: lime dumbbell on ink (matches lib/core/theme/tokens.dart and lib/core/widgets/brand.dart).
"""
from pathlib import Path

from PIL import Image, ImageDraw

INK = (16, 19, 21, 255)
LIME = (197, 243, 106, 255)
RES = Path(__file__).resolve().parent.parent / "android" / "app" / "src" / "main" / "res"
S = 1024  # master canvas


def dumbbell(draw: ImageDraw.ImageDraw, cx: float, cy: float, w: float, color) -> None:
    """Horizontal dumbbell of total width w centred at (cx, cy): bar + inner and outer plates."""
    bar_h = w * 0.085
    inner_w, inner_h = w * 0.11, w * 0.46
    outer_w, outer_h = w * 0.085, w * 0.30
    gap = w * 0.02
    r = w * 0.03
    half = w / 2
    # bar
    draw.rounded_rectangle([cx - half * 0.70, cy - bar_h / 2, cx + half * 0.70, cy + bar_h / 2], radius=bar_h / 2,
                           fill=color)
    for side in (-1, 1):
        x_in = cx + side * (half * 0.62)
        box = [x_in - inner_w / 2, cy - inner_h / 2, x_in + inner_w / 2, cy + inner_h / 2]
        draw.rounded_rectangle(box, radius=r, fill=color)
        x_out = x_in + side * (inner_w / 2 + gap + outer_w / 2)
        box = [x_out - outer_w / 2, cy - outer_h / 2, x_out + outer_w / 2, cy + outer_h / 2]
        draw.rounded_rectangle(box, radius=r, fill=color)


def pulse(draw: ImageDraw.ImageDraw, cx: float, cy: float, w: float, color) -> None:
    """Small heartbeat line under the dumbbell."""
    pts = [(-0.5, 0), (-0.16, 0), (-0.08, -0.10), (0.0, 0.12), (0.08, -0.05), (0.14, 0), (0.5, 0)]
    xy = [(cx + x * w, cy + y * w) for x, y in pts]
    draw.line(xy, fill=color, width=int(w * 0.045), joint="curve")


def mark(size: int, scale: float, with_bg: bool, rounded: bool = True) -> Image.Image:
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if with_bg:
        if rounded:
            d.rounded_rectangle([0, 0, S - 1, S - 1], radius=int(S * 0.22), fill=INK)
        else:
            d.rectangle([0, 0, S, S], fill=INK)
    w = S * scale
    dumbbell(d, S / 2, S * 0.46, w, LIME)
    pulse(d, S / 2, S * 0.46 + w * 0.36, w * 0.62, LIME)
    return img.resize((size, size), Image.LANCZOS)


def main() -> None:
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    adaptive = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
    for dens, px in legacy.items():
        out = RES / f"mipmap-{dens}"
        out.mkdir(parents=True, exist_ok=True)
        mark(px, 0.62, with_bg=True).save(out / "ic_launcher.png")
        # Adaptive foreground: artwork inside the 66% safe zone, transparent around it.
        mark(adaptive[dens], 0.40, with_bg=False).save(out / "ic_launcher_foreground.png")
    anydpi = RES / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/fn_ink"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n', encoding="utf-8")
    # Launch screen artwork (pre-Android 12 bitmap and Android 12+ splash icon)
    nodpi = RES / "drawable-nodpi"
    nodpi.mkdir(parents=True, exist_ok=True)
    mark(288, 0.62, with_bg=False).save(nodpi / "launch_mark.png")
    mark(432, 0.40, with_bg=False).save(nodpi / "splash_icon.png")
    print("icons written to", RES)


if __name__ == "__main__":
    main()
