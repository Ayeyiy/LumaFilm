#!/usr/bin/env python3
"""Draws the 1024x1024 LumaFilm app icon into LumaFilm/Resources/Assets.xcassets."""

from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "LumaFilm" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"

# Film swatch sampled from the baked Portra 400 LUT (see LUTManifest.json).
SWATCH = ["#0f1418", "#4a2f2a", "#b9663f", "#e7b98a", "#7aa3b5", "#ece4d6"]


def hex_rgb(value: str) -> np.ndarray:
    value = value.lstrip("#")
    return np.array([int(value[i:i + 2], 16) for i in (0, 2, 4)], dtype=np.float32) / 255.0


def rounded_mask(size: tuple[int, int], radius: int) -> Image.Image:
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size[0] - 1, size[1] - 1], radius=radius, fill=255)
    return mask


def film_swatch(width: int, height: int) -> Image.Image:
    """Diagonal multi-stop gradient through the Portra 400 swatch colours."""
    stops = [hex_rgb(c) for c in SWATCH]
    ys, xs = np.mgrid[0:height, 0:width].astype(np.float32)
    t = (xs / max(width - 1, 1) * 0.55 + (1 - ys / max(height - 1, 1)) * 0.45)
    t = np.clip(t, 0, 1) * (len(stops) - 1)
    idx = np.clip(np.floor(t).astype(int), 0, len(stops) - 2)
    frac = (t - idx)[..., None]
    table = np.stack(stops)
    img = table[idx] * (1 - frac) + table[idx + 1] * frac
    # Soft highlight in the upper-left, gentle darkening in the lower-right.
    glow = np.exp(-(((xs / width - 0.3) ** 2 + (ys / height - 0.25) ** 2) / 0.08))[..., None]
    img = img + glow * 0.10
    fall = np.clip(1.0 - ((xs / width - 0.5) ** 2 + (ys / height - 0.5) ** 2) * 0.55, 0.72, 1.0)[..., None]
    img = np.clip(img * fall, 0, 1)
    return Image.fromarray((img * 255 + 0.5).astype(np.uint8), "RGB")


def draw_icon() -> Image.Image:
    size = 1024
    # Background: deep charcoal with a warm glow behind the card.
    ys, xs = np.mgrid[0:size, 0:size].astype(np.float32)
    top = hex_rgb("#1A1B21")
    bottom = hex_rgb("#09090B")
    base = top[None, None, :] * (1 - ys[..., None] / size) + bottom[None, None, :] * (ys[..., None] / size)
    cx, cy = size * 0.5, size * 0.52
    dist2 = ((xs - cx) ** 2 + (ys - cy) ** 2) / (size * size)
    amber = hex_rgb("#E9A65C")[None, None, :]
    glow = np.exp(-dist2 / 0.11)[..., None] * 0.34
    teal = hex_rgb("#2E5560")[None, None, :]
    wash = np.exp(-((xs - size * 0.85) ** 2 + (ys - size * 0.08) ** 2) / (size * size * 0.18))[..., None] * 0.30
    bg = base * (1 - glow - wash) + amber * glow + teal * wash
    bg = np.clip(bg, 0, 1)
    canvas = Image.fromarray((bg * 255 + 0.5).astype(np.uint8), "RGB").convert("RGBA")

    # Film-strip card: cream border, dark inner frame, swatch in the middle.
    card_w, card_h = 560, 660
    card = Image.new("RGBA", (card_w, card_h), (0, 0, 0, 0))
    border = 34
    inner = 22
    ImageDraw.Draw(card).rounded_rectangle([0, 0, card_w - 1, card_h - 1], radius=54, fill=(244, 238, 226, 255))
    sw_w, sw_h = card_w - 2 * border, card_h - 2 * border
    swatch = film_swatch(sw_w, sw_h)
    card.paste(swatch, (border, border), rounded_mask((sw_w, sw_h), 26))

    # Sprocket perforations along the top and bottom cream borders.
    draw = ImageDraw.Draw(card)
    hole_w, hole_h, gap = 40, 15, 22
    count = 8
    total = count * hole_w + (count - 1) * gap
    start_x = (card_w - total) // 2
    for i in range(count):
        x = start_x + i * (hole_w + gap)
        for y in (9, card_h - 9 - hole_h):
            draw.rounded_rectangle([x, y, x + hole_w, y + hole_h], radius=7, fill=(24, 24, 28, 255))

    # Drop shadow.
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    rotated = card.rotate(8, resample=Image.BICUBIC, expand=True)
    px, py = (size - rotated.width) // 2, (size - rotated.height) // 2
    shadow_layer = Image.new("RGBA", rotated.size, (0, 0, 0, 0))
    shadow_layer.paste((0, 0, 0, 150), (0, 0), rotated.split()[3])
    shadow.paste(shadow_layer, (px + 6, py + 34), shadow_layer)
    shadow = shadow.filter(ImageFilter.GaussianBlur(34))
    canvas = Image.alpha_composite(canvas, shadow)
    canvas.alpha_composite(rotated, (px, py))

    # Subtle film grain so the icon feels photographic rather than vector-flat.
    rng = np.random.default_rng(7)
    arr = np.asarray(canvas.convert("RGB"), dtype=np.float32) / 255.0
    noise = rng.normal(0.0, 0.012, size=arr.shape[:2])[..., None]
    arr = np.clip(arr + noise, 0, 1)
    return Image.fromarray((arr * 255 + 0.5).astype(np.uint8), "RGB")


def main() -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    icon = draw_icon()
    out = OUT_DIR / "AppIcon.png"
    icon.save(out, "PNG", optimize=True)
    print(f"wrote {out} ({out.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
