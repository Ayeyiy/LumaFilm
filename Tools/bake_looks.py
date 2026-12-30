#!/usr/bin/env python3
"""Bake the built-in LumaFilm film looks with spektrafilm's LUT creator.

Usage (from the repository root, with a Python 3.13 environment that has the
spektrafilm dependencies installed — see README "Rebaking the LUTs"):

    python Tools/bake_looks.py --spektrafilm-dir ../spektrafilm
    python Tools/bake_looks.py --spektrafilm-dir ../spektrafilm --only portra400,velvia100 --force

Outputs:
    LumaFilm/Resources/LUTs/<look-id>.cube     one 33^3 sRGB -> sRGB cube per look
    LumaFilm/Resources/LUTManifest.json        metadata consumed by the app
    build/lut_bake/<look-id>/                  raw spektrafilm bundles (kept for provenance)
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
ROOT = TOOLS_DIR.parent
sys.path.insert(0, str(TOOLS_DIR))

from look_catalog import CATEGORY_LABELS, LOOKS, REVERSAL_PLACEHOLDER_PRINT  # noqa: E402
from lut_io import load_cube, swatch_for  # noqa: E402

DEFAULT_WORK = ROOT / "build" / "lut_bake"
DEFAULT_RESOURCES = ROOT / "LumaFilm" / "Resources"


def git_commit(repo: Path) -> str:
    try:
        out = subprocess.run(
            ["git", "-C", str(repo), "rev-parse", "HEAD"],
            capture_output=True, text=True, check=True,
        )
        return out.stdout.strip()
    except Exception:
        return "unknown"


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def bake_one(look, *, spektrafilm: Path, python: str, work: Path, resources: Path,
             resolution: int, stops: float | None, force: bool) -> dict:
    bundle_root = work / look.id
    cube_dest = resources / "LUTs" / f"{look.id}.cube"
    cube_dest.parent.mkdir(parents=True, exist_ok=True)

    if force and bundle_root.exists():
        shutil.rmtree(bundle_root)

    existing = sorted(bundle_root.glob("**/*.cube")) if bundle_root.exists() else []
    if not existing:
        print(f"[bake] {look.id}: {look.film} -> {look.print} @ {resolution}^3", flush=True)
        # The CLI's --stops-above-gray flag is dropped by a dest mismatch in the
        # reference implementation (argparse dest stops_above_gray vs field
        # stops_above_midgray), so every parameter goes through a TOML spec.
        spec_path = work / f"{look.id}.toml"
        spec_lines = [
            f'name = "{look.id}"',
            f'film_profile = "{look.film}"',
            f'print_profiles = ["{look.print}"]',
            'input_color_space = "sRGB"',
            'output_color_space = "sRGB"',
            'topology = "1lut"',
            f"resolution = {resolution}",
        ]
        if stops is not None:
            spec_lines.append(f"stops_above_midgray = {stops}")
        spec_path.write_text("\n".join(spec_lines) + "\n", encoding="utf-8")
        cmd = [
            python, "-m", "spektrafilm_lut_creator.cli", "build",
            "--from", str(spec_path),
            "--out", str(bundle_root),
        ]
        env = dict(os.environ)
        env["PYTHONPATH"] = str(spektrafilm / "src") + os.pathsep + env.get("PYTHONPATH", "")
        proc = subprocess.run(cmd, env=env, cwd=str(spektrafilm), capture_output=True, text=True)
        if proc.returncode != 0:
            sys.stderr.write(proc.stdout[-4000:] + "\n" + proc.stderr[-4000:] + "\n")
            raise SystemExit(f"spektrafilm bake failed for {look.id}")
        existing = sorted(bundle_root.glob("**/*.cube"))
    if len(existing) != 1:
        raise SystemExit(f"{look.id}: expected exactly one .cube, found {len(existing)}")
    shutil.copyfile(existing[0], cube_dest)

    cube = load_cube(cube_dest)
    if cube.size != resolution:
        raise SystemExit(f"{look.id}: cube size {cube.size} != {resolution}")

    bundle_meta_path = existing[0].parent / "bundle.json"
    bundle_meta = json.loads(bundle_meta_path.read_text(encoding="utf-8")) if bundle_meta_path.exists() else {}

    category_zh, category_en = CATEGORY_LABELS[look.category]
    return {
        "id": look.id,
        "name": look.name,
        "brand": look.brand,
        "taglineZh": look.tagline_zh,
        "taglineEn": look.tagline_en,
        "film": look.film,
        "print": look.print if look.kind != "reversal" else None,
        "category": look.category,
        "categoryZh": category_zh,
        "categoryEn": category_en,
        "kind": look.kind,
        "file": f"LUTs/{look.id}.cube",
        "resolution": cube.size,
        "title": cube.title or look.name,
        "sha256": sha256(cube_dest),
        "bytes": cube_dest.stat().st_size,
        "swatch": swatch_for(cube),
        "defaultIntensity": look.default_intensity,
        "defaultExposure": look.default_exposure,
        "bake": {
            "bakeName": bundle_meta.get("name"),
            "stopsAboveMidgray": (bundle_meta.get("input_exposure") or {}).get("stops_above_midgray"),
            "inputGain": (bundle_meta.get("input_exposure") or {}).get("gain"),
            "created": (bundle_meta.get("provenance") or {}).get("created"),
        },
    }


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--spektrafilm-dir", type=Path, required=True,
                    help="path to a checkout of github.com/andreavolpato/spektrafilm at commit 3bb2c2d")
    ap.add_argument("--python", default=sys.executable, help="python interpreter with spektrafilm deps")
    ap.add_argument("--work", type=Path, default=DEFAULT_WORK)
    ap.add_argument("--resources", type=Path, default=DEFAULT_RESOURCES)
    ap.add_argument("--resolution", type=int, default=33)
    ap.add_argument("--stops", type=float, default=None,
                    help="override stops-above-midgray (default: leave unset so spektrafilm uses its own "
                         "'auto' anchor: 4.0 for sRGB input, gain 2.88)")
    ap.add_argument("--only", default="", help="comma separated look ids")
    ap.add_argument("--force", action="store_true", help="ignore cached bundles and rebake")
    args = ap.parse_args()

    spektrafilm = args.spektrafilm_dir.resolve()
    if not (spektrafilm / "src" / "spektrafilm_lut_creator").is_dir():
        raise SystemExit(f"not a spektrafilm checkout: {spektrafilm}")
    args.work.mkdir(parents=True, exist_ok=True)

    only = {s.strip() for s in args.only.split(",") if s.strip()}
    selected = [l for l in LOOKS if not only or l.id in only]

    manifest_path = args.resources / "LUTManifest.json"
    previous = {}
    if manifest_path.exists():
        try:
            previous = {e["id"]: e for e in json.loads(manifest_path.read_text(encoding="utf-8"))["looks"]}
        except Exception:
            previous = {}

    entries = []
    for look in LOOKS:
        if look in selected:
            entries.append(bake_one(
                look, spektrafilm=spektrafilm, python=args.python, work=args.work,
                resources=args.resources, resolution=args.resolution, stops=args.stops, force=args.force,
            ))
        elif look.id in previous:
            entries.append(previous[look.id])

    commit = git_commit(spektrafilm)
    manifest = {
        "schema": 1,
        "generator": "spektrafilm LUT creator (spektrafilm_lut_creator)",
        "spektrafilmProject": "https://github.com/andreavolpato/spektrafilm",
        "spektrafilmCommit": commit,
        "spektrafilmLicense": "GPLv3 (code) / CC BY-SA 4.0 (profiles and LUTs)",
        "lutAuthor": "Andrea Volpato",
        "bakedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "inputColorSpace": "sRGB (encoded, full range)",
        "outputColorSpace": "sRGB (encoded, full range)",
        "resolution": args.resolution,
        "stopsAboveMidgray": args.stops if args.stops is not None else 4.0,
        "reversalPlaceholderPrint": REVERSAL_PLACEHOLDER_PRINT,
        "notes": (
            "Each cube is the neutral spektrafilm spectral render of a film stock "
            "(and paper stock, for negative films) for sRGB-encoded input. Apply with "
            "trilinear or tetrahedral interpolation. LUTs by Andrea Volpato, CC BY-SA 4.0."
        ),
        "looks": entries,
    }
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"[done] {len(entries)} looks -> {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
