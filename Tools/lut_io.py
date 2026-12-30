"""Minimal Adobe .cube LUT reader / writer helpers for tooling.

Mirrors LumaFilm/Core/LUT/CubeLUT.swift: 3D tables only, red varies fastest,
optional TITLE / DOMAIN_MIN / DOMAIN_MAX headers, `#` comments.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import numpy as np


@dataclass
class CubeLUT:
    size: int
    table: np.ndarray          # (size, size, size, 3) indexed [b, g, r]
    title: str | None = None
    domain_min: tuple[float, float, float] = (0.0, 0.0, 0.0)
    domain_max: tuple[float, float, float] = (1.0, 1.0, 1.0)

    def apply(self, rgb: np.ndarray) -> np.ndarray:
        """Trilinear interpolation. `rgb` is (..., 3) in [0, 1] encoded values."""
        rgb = np.asarray(rgb, dtype=np.float32)
        shape = rgb.shape[:-1]
        flat = rgb.reshape(-1, 3)
        n = self.size
        lo = np.array(self.domain_min, dtype=np.float32)
        hi = np.array(self.domain_max, dtype=np.float32)
        x = np.clip((flat - lo) / (hi - lo), 0.0, 1.0) * (n - 1)
        i0 = np.floor(x).astype(np.int32)
        i0 = np.clip(i0, 0, n - 2) if n > 1 else np.zeros_like(i0)
        i1 = np.minimum(i0 + 1, n - 1)
        f = x - i0
        r, g, b = i0[:, 0], i0[:, 1], i0[:, 2]
        r1, g1, b1 = i1[:, 0], i1[:, 1], i1[:, 2]
        t = self.table
        c000 = t[b, g, r]
        c100 = t[b, g, r1]
        c010 = t[b, g1, r]
        c110 = t[b, g1, r1]
        c001 = t[b1, g, r]
        c101 = t[b1, g, r1]
        c011 = t[b1, g1, r]
        c111 = t[b1, g1, r1]
        fr, fg, fb = f[:, 0:1], f[:, 1:2], f[:, 2:3]
        c00 = c000 + (c100 - c000) * fr
        c10 = c010 + (c110 - c010) * fr
        c01 = c001 + (c101 - c001) * fr
        c11 = c011 + (c111 - c011) * fr
        c0 = c00 + (c10 - c00) * fg
        c1 = c01 + (c11 - c01) * fg
        out = c0 + (c1 - c0) * fb
        return out.reshape(shape + (3,))

    def apply_image(self, image: np.ndarray) -> np.ndarray:
        """Apply to an encoded float image (H, W, 3) in [0, 1]."""
        out = self.apply(image.reshape(-1, 3)).reshape(image.shape)
        return np.clip(out, 0.0, 1.0)


def load_cube(path: str | Path) -> CubeLUT:
    path = Path(path)
    size = None
    title = None
    lo = (0.0, 0.0, 0.0)
    hi = (1.0, 1.0, 1.0)
    rows: list[tuple[float, float, float]] = []
    text = path.read_text(encoding="utf-8-sig", errors="replace")
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        parts = line.split()
        head = parts[0]
        if head == "TITLE":
            title = line[line.find('"') + 1:line.rfind('"')] if '"' in line else line[5:].strip()
        elif head == "LUT_3D_SIZE":
            size = int(parts[1])
        elif head == "LUT_1D_SIZE":
            raise ValueError(f"{path.name}: 1D LUTs are not supported")
        elif head == "DOMAIN_MIN":
            lo = tuple(float(v) for v in parts[1:4])
        elif head == "DOMAIN_MAX":
            hi = tuple(float(v) for v in parts[1:4])
        elif head.startswith("LUT_"):
            raise ValueError(f"{path.name}: unsupported header {head}")
        else:
            if len(parts) < 3:
                raise ValueError(f"{path.name}: bad row {raw!r}")
            rows.append((float(parts[0]), float(parts[1]), float(parts[2])))
    if size is None:
        raise ValueError(f"{path.name}: missing LUT_3D_SIZE")
    expected = size ** 3
    if len(rows) != expected:
        raise ValueError(f"{path.name}: expected {expected} rows, found {len(rows)}")
    table = np.array(rows, dtype=np.float32).reshape(size, size, size, 3)
    return CubeLUT(size=size, table=table, title=title, domain_min=lo, domain_max=hi)


def rgb_to_hex(rgb) -> str:
    r, g, b = (int(round(float(np.clip(c, 0.0, 1.0)) * 255)) for c in rgb)
    return f"#{r:02x}{g:02x}{b:02x}"


# Reference colours sampled to build a five-stop swatch for every look:
# deep shadow, warm midtone, skin, foliage, sky, bright highlight.
SWATCH_PROBES = (
    (0.07, 0.07, 0.08),
    (0.42, 0.30, 0.24),
    (0.78, 0.60, 0.50),
    (0.24, 0.40, 0.20),
    (0.36, 0.56, 0.82),
    (0.94, 0.92, 0.88),
)


def swatch_for(cube: CubeLUT) -> list[str]:
    colors = cube.apply(np.array(SWATCH_PROBES, dtype=np.float32))
    return [rgb_to_hex(c) for c in colors]
