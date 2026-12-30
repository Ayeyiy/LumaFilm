#!/usr/bin/env python3
"""Draws the 1024x1024 LumaFilm app icon into LumaFilm/Resources/Assets.xcassets.

The icon is the Portra 400 hero strip from docs/preview.html, placed straight
and centred on a black canvas: cream rounded card with the six film swatches
running across it. The card keeps its natural wide proportions (it is never
stretched vertically); the space above and below is filled with black.
"""

from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "LumaFilm" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"

SIZE = 1024
SS = 3  # supersampling factor

# Hero card swatch colours sampled from the Portra 400 strip.
SWATCH = ["#0f1418", "#4a4360", "#b9663f", "#e7b98a", "#7aa3b5", "#ece4d6"]
CREAM_TOP = "#F7F1E5"
CREAM_BOTTOM = "#ECE4D3"

# Card geometry in 1024-space: centred, wide (≈ 3.13 : 1), matching the strip
# proportions in docs/preview.html (side border 6px, top/bottom border 20px).
CARD_W = 940
CARD_H = 300
CARD_RADIUS = 34
BORDER_X = 16
BORDER_Y = 52
SWATCH_RADIUS = 20


def hex_rgb(value: str) -> np.ndarray:
    value = value.lstrip("#")
    return np.array([int(value[i:i + 2], 16) for i in (0, 2, 4)], dtype=np.float32)


def vertical_ramp(w: int, h: int, top: str, bottom: str) -> np.ndarray:
    t = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    a, b = hex_rgb(top), hex_rgb(bottom)
    ramp = a[None, :] * (1 - t) + b[None, :] * t
    return np.broadcast_to(ramp[:, None, :], (h, w, 3)).copy()


def rounded_mask(w: int, h: int, radius: int) -> Image.Image:
    img = Image.new("L", (w * SS, h * SS), 0)
    ImageDraw.Draw(img).rounded_rectangle(
        [0, 0, w * SS - 1, h * SS - 1], radius=radius * SS, fill=255
    )
    return img.resize((w, h), Image.LANCZOS)


def draw_icon() -> Image.Image:
    # Black canvas, top and bottom filled with black.
    canvas = Image.new("RGB", (SIZE, SIZE), (0, 0, 0))

    x0 = (SIZE - CARD_W) // 2
    y0 = (SIZE - CARD_H) // 2

    # Cream card with a gentle top-to-bottom shade so it reads as printed stock.
    card = Image.fromarray(
        np.clip(vertical_ramp(CARD_W, CARD_H, CREAM_TOP, CREAM_BOTTOM) + 0.5, 0, 255).astype(np.uint8),
        "RGB",
    ).convert("RGBA")
    card_mask = rounded_mask(CARD_W, CARD_H, CARD_RADIUS)

    # Swatch band clipped to its own rounded rectangle inside the cream border.
    band_w = CARD_W - 2 * BORDER_X
    band_h = CARD_H - 2 * BORDER_Y
    band = Image.new("RGB", (band_w, band_h), (0, 0, 0))
    colours = [tuple(int(c) for c in hex_rgb(v)) for v in SWATCH]
    edges = [round(i * band_w / len(colours)) for i in range(len(colours) + 1)]
    draw = ImageDraw.Draw(band)
    for i, colour in enumerate(colours):
        draw.rectangle([edges[i], 0, edges[i + 1] - 1, band_h - 1], fill=colour)

    # Fine film grain on the swatch band so the big flat colour fields breathe.
    rng = np.random.default_rng(13)
    arr = np.asarray(band, dtype=np.float32)
    arr = np.clip(arr + rng.normal(0.0, 1.6, size=(band_h, band_w, 1)).astype(np.float32), 0, 255)
    band = Image.fromarray((arr + 0.5).astype(np.uint8), "RGB")

    band_mask = rounded_mask(band_w, band_h, SWATCH_RADIUS)
    card.paste(band, (BORDER_X, BORDER_Y), band_mask)

    canvas.paste(card.convert("RGB"), (x0, y0), card_mask)
    return canvas


def main() -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    icon = draw_icon()
    out = OUT_DIR / "AppIcon.png"
    icon.save(out, "PNG", optimize=True)
    print(f"wrote {out} ({out.stat().st_size} bytes, {icon.size[0]}x{icon.size[1]} {icon.mode})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
