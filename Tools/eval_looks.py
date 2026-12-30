#!/usr/bin/env python3
"""Evaluate baked LUTs on sample photos and build contact sheets.

Used while tuning the look catalogue and by the docs generator:

    python Tools/eval_looks.py --photo research/samples/p1.jpg --out build/eval/p1.jpg
    python Tools/eval_looks.py --all --out-dir build/eval
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

TOOLS_DIR = Path(__file__).resolve().parent
ROOT = TOOLS_DIR.parent
sys.path.insert(0, str(TOOLS_DIR))
from lut_io import CubeLUT, load_cube  # noqa: E402


def srgb_to_linear(x: np.ndarray) -> np.ndarray:
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4).astype(np.float32)


def linear_to_srgb(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, None)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1 / 2.4) - 0.055).astype(np.float32)


def apply_look(rgb: np.ndarray, cube: CubeLUT, *, intensity: float = 1.0, exposure_ev: float = 0.0) -> np.ndarray:
    """Approximates LumaFilm's Core Image chain for previews: exposure -> LUT -> intensity mix."""
    x = rgb.astype(np.float32)
    if exposure_ev != 0.0:
        x = linear_to_srgb(srgb_to_linear(x) * (2.0 ** exposure_ev))
    graded = cube.apply_image(x)
    out = x * (1.0 - intensity) + graded * intensity
    return np.clip(out, 0.0, 1.0)


def load_photo(path: Path, max_side: int = 900) -> np.ndarray:
    im = Image.open(path).convert("RGB")
    im.thumbnail((max_side, max_side), Image.LANCZOS)
    return np.asarray(im, dtype=np.float32) / 255.0


def to_image(rgb: np.ndarray) -> Image.Image:
    return Image.fromarray((np.clip(rgb, 0, 1) * 255.0 + 0.5).astype(np.uint8), "RGB")


def font(size: int) -> ImageFont.ImageFont:
    for name in ("msyh.ttc", "msyhbd.ttc", "simhei.ttf", "arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except Exception:
            continue
    return ImageFont.load_default()


def contact_sheet(photo: Path, looks: list[dict], resources: Path, cell_w: int = 520) -> Image.Image:
    rgb = load_photo(photo)
    h, w = rgb.shape[:2]
    cell_h = int(cell_w * h / w)
    cols = 3
    rows = (len(looks) + 1 + cols - 1) // cols
    label_h = 46
    sheet = Image.new("RGB", (cols * cell_w, rows * (cell_h + label_h)), (18, 18, 20))
    draw = ImageDraw.Draw(sheet)
    f = font(20)

    tiles = [("原图 Original", rgb, "")]
    for entry in looks:
        cube = load_cube(resources / entry["file"])
        out = apply_look(rgb, cube, intensity=entry.get("defaultIntensity", 1.0),
                         exposure_ev=entry.get("defaultExposure", 0.0))
        tiles.append((f"{entry['brand']} {entry['name']}", out, entry["taglineZh"]))

    for i, (title, tile, sub) in enumerate(tiles):
        cx, cy = (i % cols) * cell_w, (i // cols) * (cell_h + label_h)
        im = to_image(tile).resize((cell_w, cell_h), Image.LANCZOS)
        sheet.paste(im, (cx, cy))
        draw.text((cx + 10, cy + cell_h + 4), title, fill=(240, 240, 240), font=f)
        if sub:
            draw.text((cx + 10, cy + cell_h + 26), sub, fill=(160, 160, 168), font=font(15))
    return sheet


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--photo", type=Path, action="append", default=[])
    ap.add_argument("--out-dir", type=Path, default=ROOT / "build" / "eval")
    ap.add_argument("--resources", type=Path, default=ROOT / "LumaFilm" / "Resources")
    ap.add_argument("--only", default="")
    ap.add_argument("--stats", action="store_true")
    args = ap.parse_args()
    args.out_dir.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((args.resources / "LUTManifest.json").read_text(encoding="utf-8"))
    looks = manifest["looks"]
    if args.only:
        wanted = set(args.only.split(","))
        looks = [l for l in looks if l["id"] in wanted]
    for photo in args.photo:
        rgb = load_photo(photo)
        print(f"== {photo.name}  mean luma before: {float((rgb @ np.array([0.2126, 0.7152, 0.0722])).mean()):.3f}")
        for entry in looks:
            cube = load_cube(args.resources / entry["file"])
            out = apply_look(rgb, cube, exposure_ev=entry.get("defaultExposure", 0.0))
            if args.stats:
                luma = out @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
                print(f"   {entry['id']:16s} mean={luma.mean():.3f} p5={np.percentile(luma,5):.3f} p95={np.percentile(luma,95):.3f}")
        sheet = contact_sheet(photo, looks, args.resources)
        out_path = args.out_dir / f"sheet_{photo.stem}.jpg"
        sheet.save(out_path, quality=88)
        print(f"   -> {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
