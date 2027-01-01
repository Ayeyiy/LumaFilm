#!/usr/bin/env python3
"""Static health checks for the LumaFilm project (runs on any OS).

    python Tools/verify_project.py

Checks performed:
  * Swift sources: balanced braces / parens / brackets (strings & comments
    stripped), no duplicate type declarations, framework imports present for
    UIKit / CoreImage symbols, no leftover TODO markers.
  * Resources: Info.plist keys, asset catalog JSON + icon, LUT manifest vs the
    .cube files on disk (SHA-256, table size, swatch colours).
  * Xcode project: every object id defined & referenced, every source/resource
    on disk registered, generator output up to date, scheme well formed.

This is not a compiler. It catches the classes of mistakes that are easy to
introduce without Xcode (broken edits, missing files, stale project files).
"""

from __future__ import annotations

import hashlib
import json
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "LumaFilm"
RES = APP / "Resources"
sys.path.insert(0, str(Path(__file__).resolve().parent))

from lut_io import load_cube, swatch_for  # noqa: E402
import gen_xcodeproj  # noqa: E402

SOURCE_EXTS = (".swift", ".mm", ".m", ".cpp", ".c", ".metal")

errors: list[str] = []
warnings: list[str] = []


def fail(message: str) -> None:
    errors.append(message)


def warn(message: str) -> None:
    warnings.append(message)


# ---------------------------------------------------------------------------
# Swift scanning helpers
# ---------------------------------------------------------------------------

def strip_swift(source: str) -> str:
    """Removes comments and string literals (handling interpolation & nesting)."""
    out: list[str] = []
    i, n = 0, len(source)
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            j = source.find("\n", i)
            if j == -1:
                break
            i = j
            continue
        if ch == "/" and nxt == "*":
            depth = 1
            i += 2
            while i < n and depth:
                if source.startswith("/*", i):
                    depth += 1
                    i += 2
                elif source.startswith("*/", i):
                    depth -= 1
                    i += 2
                else:
                    i += 1
            if depth:
                fail("unterminated block comment")
            continue
        if ch == '"':
            if source.startswith('"""', i):
                j = source.find('"""', i + 3)
                i = n if j == -1 else j + 3
                continue
            i += 1
            while i < n:
                c = source[i]
                if c == "\\":
                    if i + 1 < n and source[i + 1] == "(":
                        depth = 1
                        i += 2
                        while i < n and depth:
                            if source[i] == "(":
                                depth += 1
                            elif source[i] == ")":
                                depth -= 1
                            elif source[i] == '"':
                                i += 1
                                while i < n and source[i] != '"':
                                    i += 2 if source[i] == "\\" else 1
                            i += 1
                        continue
                    i += 2
                    continue
                if c == '"':
                    i += 1
                    break
                if c == "\n":
                    break
                i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def check_balance(path: Path, text: str) -> None:
    stripped = strip_swift(text)
    pairs = {"{": "}", "(": ")", "[": "]"}
    closing = {v: k for k, v in pairs.items()}
    stack: list[tuple[str, int]] = []
    line = 1
    for ch in stripped:
        if ch == "\n":
            line += 1
        if ch in pairs:
            stack.append((ch, line))
        elif ch in closing:
            if not stack or stack[-1][0] != closing[ch]:
                fail(f"{path.name}: unbalanced '{ch}' near stripped line {line}")
                return
            stack.pop()
    if stack:
        opener, at = stack[-1]
        fail(f"{path.name}: unclosed '{opener}' opened near stripped line {at}")


UIKIT_SYMBOLS = (
    "UIImage", "UIColor", "UIView", "UIApplication", "UIViewController", "UIImpactFeedbackGenerator",
    "UISelectionFeedbackGenerator", "UINotificationFeedbackGenerator", "UIGraphicsImageRenderer",
    "UIGraphicsImageRendererFormat", "UIEvent", "UITouch", "UIScreen",
)
COREIMAGE_SYMBOLS = ("CIImage", "CIFilter", "CIContext", "CIVector", "CIColor", "CIFormat", "CIRAWFilter")

TYPE_RE = re.compile(r"^(?:@\w+\s+)*(?:public |private |fileprivate |internal |final |open )*(struct|class|enum|protocol|actor)\s+([A-Za-z_]\w*)")


CAPTURE = ROOT / "LumaFilmCapture"
SHARED = ROOT / "Shared"


def check_swift_files() -> list[Path]:
    # App sources + the Locked Camera Capture extension sources + shared sources
    # compiled into both targets (the CameraCaptureIntent).
    files = sorted(APP.rglob("*.swift")) + sorted(CAPTURE.rglob("*.swift")) + sorted(SHARED.rglob("*.swift"))
    declarations: dict[str, str] = {}
    for path in files:
        text = path.read_text(encoding="utf-8")
        check_balance(path, text)

        imports = set(re.findall(r"^import\s+([A-Za-z_][\w.]*)", text, re.M))
        stripped = strip_swift(text)
        if any(sym in stripped for sym in UIKIT_SYMBOLS) and not ({"UIKit", "SwiftUI"} & imports):
            fail(f"{path.name}: uses UIKit symbols but neither imports UIKit nor SwiftUI")
        if any(sym in stripped for sym in COREIMAGE_SYMBOLS) and "CoreImage" not in imports:
            fail(f"{path.name}: uses Core Image types but does not import CoreImage")
        if "TODO(" in text or "FIXME(" in text:
            warn(f"{path.name}: contains TODO/FIXME")

        for lineno, line in enumerate(text.splitlines(), 1):
            match = TYPE_RE.match(line.strip())
            if match:
                kind, name = match.group(1), match.group(2)
                if name in {"PreviewRenderer", "FrameRelay", "PreviewFrameStore", "PhotoCaptureProcessor"} or kind == "protocol":
                    pass
                if name in declarations and declarations[name] != path.name:
                    fail(f"duplicate type {kind} {name}: {declarations[name]} and {path.name}")
                declarations[name] = path.name
    if len(files) < 20:
        fail(f"only {len(files)} Swift files found")
    return files


# ---------------------------------------------------------------------------
# Resources
# ---------------------------------------------------------------------------

def check_info_plist() -> None:
    path = APP / "Info.plist"
    try:
        info = plistlib.loads(path.read_bytes())
    except Exception as exc:  # noqa: BLE001
        fail(f"Info.plist is not valid: {exc}")
        return
    required = [
        "CFBundleDisplayName", "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
        "NSCameraUsageDescription", "NSPhotoLibraryUsageDescription",
        "UILaunchScreen", "UISupportedInterfaceOrientations",
    ]
    for key in required:
        if key not in info:
            fail(f"Info.plist: missing {key}")
    if info.get("UISupportedInterfaceOrientations") != ["UIInterfaceOrientationPortrait"]:
        fail("Info.plist: orientations should be portrait-only")
    for key in ("NSCameraUsageDescription", "NSPhotoLibraryUsageDescription"):
        if not str(info.get(key, "")).strip():
            fail(f"Info.plist: empty usage description {key}")
    # PhotoKit rule: an app that reads and writes requests .readWrite and declares
    # only NSPhotoLibraryUsageDescription. Keeping the add-only key too makes iOS
    # offer "Add Photos Only" (and hides "Full Access") in Settings.
    if "NSPhotoLibraryAddUsageDescription" in info:
        fail("Info.plist: remove NSPhotoLibraryAddUsageDescription (read-write apps declare only NSPhotoLibraryUsageDescription)")

    privacy = plistlib.loads((RES / "PrivacyInfo.xcprivacy").read_bytes())
    if privacy.get("NSPrivacyTracking") is not False:
        fail("PrivacyInfo.xcprivacy: NSPrivacyTracking must be false")
    if not privacy.get("NSPrivacyAccessedAPITypes"):
        fail("PrivacyInfo.xcprivacy: missing accessed API types")


def check_assets() -> None:
    catalog = RES / "Assets.xcassets"
    for contents in catalog.rglob("Contents.json"):
        try:
            json.loads(contents.read_text(encoding="utf-8"))
        except Exception as exc:  # noqa: BLE001
            fail(f"{contents.relative_to(ROOT)}: invalid JSON ({exc})")
    icon = catalog / "AppIcon.appiconset" / "AppIcon.png"
    if not icon.exists():
        fail("AppIcon.png missing")
        return
    from PIL import Image
    with Image.open(icon) as image:
        if image.size != (1024, 1024):
            fail(f"AppIcon.png is {image.size}, expected 1024x1024")
        if image.mode != "RGB":
            fail(f"AppIcon.png mode is {image.mode}; App Store icons must be opaque RGB")
    for name in ("AccentColor.colorset", "LaunchBackground.colorset"):
        if not (catalog / name / "Contents.json").exists():
            fail(f"missing colour set {name}")


def check_luts() -> None:
    manifest = json.loads((RES / "LUTManifest.json").read_text(encoding="utf-8"))
    looks = manifest["looks"]
    if len(looks) != 13:
        warn(f"manifest lists {len(looks)} looks (expected 13)")
    sys.path.insert(0, str(ROOT / "Tools"))
    from look_catalog import LOOKS

    catalog_ids = [l.id for l in LOOKS]
    manifest_ids = [l["id"] for l in looks]
    if sorted(catalog_ids) != sorted(manifest_ids):
        fail(f"look catalogue and manifest differ: {set(catalog_ids) ^ set(manifest_ids)}")
    cube_files = {p.name for p in (RES / "LUTs").glob("*.cube")}
    expected_files = {f"{i}.cube" for i in manifest_ids}
    if cube_files != expected_files:
        fail(f"LUT folder mismatch: extra={cube_files - expected_files} missing={expected_files - cube_files}")

    for entry in looks:
        cube_path = RES / entry["file"]
        if not cube_path.exists():
            fail(f"missing cube {entry['file']}")
            continue
        digest = hashlib.sha256(cube_path.read_bytes()).hexdigest()
        if digest != entry["sha256"]:
            fail(f"{entry['id']}: sha256 mismatch (stale manifest?)")
        cube = load_cube(cube_path)
        if cube.size != entry["resolution"] or cube.size != 33:
            fail(f"{entry['id']}: cube size {cube.size} != {entry['resolution']}")
        swatch = swatch_for(cube)
        if swatch != entry["swatch"]:
            fail(f"{entry['id']}: swatch mismatch between manifest and cube")
        if len(entry["swatch"]) != 6:
            fail(f"{entry['id']}: swatch should have 6 colours")
    if manifest.get("stopsAboveMidgray") != 4.0:
        warn(f"manifest stopsAboveMidgray = {manifest.get('stopsAboveMidgray')}")

    # Every look referenced from Swift defaults must exist in the manifest.
    models = (APP / "Core" / "Render" / "LookSettings.swift").read_text(encoding="utf-8")
    for look_id in re.findall(r'primaryLookID:\s*"([a-z0-9]+)"', models):
        if look_id not in manifest_ids:
            fail(f"LookSettings references unknown look id {look_id}")


# ---------------------------------------------------------------------------
# Xcode project
# ---------------------------------------------------------------------------

def parse_pbx_objects(pbx: str) -> dict[str, str]:
    """Splits the objects section into id -> object text (generated format only)."""
    lines = pbx.splitlines()
    start_pattern = re.compile(r"^\t\t([0-9A-F]{24})(?: /\*.*?\*/)? = \{")
    objects: dict[str, str] = {}
    index = 0
    while index < len(lines):
        match = start_pattern.match(lines[index])
        if not match:
            index += 1
            continue
        object_id = match.group(1)
        if lines[index].rstrip().endswith("};"):
            objects[object_id] = lines[index]
            index += 1
            continue
        buffer = [lines[index]]
        index += 1
        while index < len(lines) and lines[index] != "\t\t};":
            buffer.append(lines[index])
            index += 1
        if index < len(lines):
            buffer.append(lines[index])
            index += 1
        objects[object_id] = "\n".join(buffer)
    return objects


def check_pbx_paths(pbx: str) -> None:
    """Resolves every PBXGroup / PBXFileReference through the group tree and
    confirms the referenced file exists on disk."""
    objects = parse_pbx_objects(pbx)
    if len(objects) < 50:
        fail(f"pbxproj: parser only understood {len(objects)} objects")
        return

    def isa(text: str) -> str:
        m = re.search(r"isa = (\w+);", text)
        return m.group(1) if m else ""

    def string_field(text: str, key: str) -> str | None:
        m = re.search(rf"\b{key} = (\"(?:[^\"\\]|\\.)*\"|[^;]+);", text)
        if not m:
            return None
        value = m.group(1).strip()
        if value.startswith('"') and value.endswith('"'):
            value = value[1:-1].replace('\\"', '"').replace("\\\\", "\\")
        return value

    def list_field(text: str, key: str) -> list[str]:
        m = re.search(rf"\b{key} = \((.*?)\);", text, re.S)
        if not m:
            return []
        return re.findall(r"([0-9A-F]{24})", m.group(1))

    def resolve(obj_id: str, base: Path, seen: set[str]) -> None:
        if obj_id in seen or obj_id not in objects:
            return
        seen.add(obj_id)
        text = objects[obj_id]
        kind = isa(text)
        if kind == "PBXGroup":
            # Virtual groups (e.g. Products) have no path and live at their parent's location.
            path = string_field(text, "path") or ""
            here = base / path if path else base
            if not here.is_dir():
                fail(f"pbxproj: group path does not exist: {here.relative_to(ROOT)}")
                return
            for child in list_field(text, "children"):
                resolve(child, here, seen)
        elif kind == "PBXFileReference":
            tree = string_field(text, "sourceTree")
            if tree == "BUILT_PRODUCTS_DIR":
                return
            path = string_field(text, "path") or ""
            target = base / path
            if not target.exists():
                fail(f"pbxproj: file reference does not exist: {target.relative_to(ROOT)}")

    project_text = next((t for t in objects.values() if isa(t) == "PBXProject"), None)
    if project_text is None:
        fail("pbxproj: PBXProject object missing")
        return
    main_group = re.search(r"\bmainGroup = ([0-9A-F]{24});", project_text)
    if not main_group:
        fail("pbxproj: mainGroup missing")
        return
    resolve(main_group.group(1), ROOT, set())

    # Build phases must point at the right kinds of files.
    build_files = {i: t for i, t in objects.items() if isa(t) == "PBXBuildFile"}
    file_refs = {i: t for i, t in objects.items() if isa(t) == "PBXFileReference"}
    for target_id, text in objects.items():
        if isa(text) != "PBXNativeTarget":
            continue
        for phase_id in list_field(text, "buildPhases"):
            phase = objects.get(phase_id, "")
            phase_kind = isa(phase)
            for build_id in list_field(phase, "files"):
                ref_match = re.search(r"\bfileRef = ([0-9A-F]{24})", build_files.get(build_id, ""))
                if not ref_match:
                    fail(f"pbxproj: build file {build_id} has no fileRef")
                    continue
                ref_path = string_field(file_refs.get(ref_match.group(1), ""), "path") or ""
                if phase_kind == "PBXSourcesBuildPhase" and not ref_path.endswith(SOURCE_EXTS):
                    fail(f"pbxproj: non-source file in Sources phase: {ref_path}")
                if phase_kind == "PBXResourcesBuildPhase" and ref_path.endswith(SOURCE_EXTS):
                    fail(f"pbxproj: source file in Resources phase: {ref_path}")


def check_project(swift_files: list[Path]) -> None:
    pbx = (ROOT / "LumaFilm.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
    if pbx.count("{") != pbx.count("}"):
        fail("pbxproj: brace mismatch")
    if pbx.count("(") != pbx.count(")"):
        fail("pbxproj: parenthesis mismatch")
    check_pbx_paths(pbx)

    defined = set(re.findall(r"^\t\t([0-9A-F]{24})\b", pbx, re.M))
    referenced = set(re.findall(r"\b([0-9A-F]{24})\b", pbx))
    if len(defined) < 50:
        fail(f"pbxproj: unexpectedly few objects ({len(defined)})")
    missing = referenced - defined
    if missing:
        fail(f"pbxproj: referenced but undefined ids: {sorted(missing)[:5]}")
    unreferenced = defined - referenced
    if unreferenced:
        fail(f"pbxproj: defined but unreferenced ids: {sorted(unreferenced)[:5]}")
    if len(defined) != len(re.findall(r"^\t\t([0-9A-F]{24})\b", pbx, re.M)):
        fail("pbxproj: duplicate object ids")

    for path in swift_files:
        name = path.name
        if f"/* {name} in Sources */" not in pbx:
            fail(f"pbxproj: {name} not in Sources build phase")
        if path.parent == SHARED and pbx.count(f"/* {name} in Sources */") < 2:
            fail(f"pbxproj: shared source {name} must be compiled into both the app and the capture extension")
    for rel in (
        "Assets.xcassets", "LUTManifest.json", "PrivacyInfo.xcprivacy", "LICENSE.txt",
        "SPEKTRAFILM_LICENSE.txt", "LIBRAW_LICENSE.txt", "ThirdPartyNotices.txt", "LUTs",
    ):
        if f"/* {rel} in Resources */" not in pbx:
            fail(f"pbxproj: {rel} not in Resources build phase")
    if "Info.plist in Resources" in pbx:
        fail("pbxproj: Info.plist must not be copied as a resource")
    # The lock-screen capture extension reuses the app's camera + film pipeline:
    # every shared app source must be built into both targets, and the LUT
    # manifest + cube folder must be bundled in both bundles.
    for rel in gen_xcodeproj.CAPTURE_SHARED_APP_SOURCES:
        name = rel.rsplit("/", 1)[-1]
        if pbx.count(f"/* {name} in Sources */") < 2:
            fail(f"pbxproj: {rel} must be compiled into both the app and the capture extension")
    for rel in list(gen_xcodeproj.CAPTURE_RESOURCE_FILES) + list(gen_xcodeproj.CAPTURE_FOLDER_RESOURCES):
        name = rel.rsplit("/", 1)[-1]
        if pbx.count(f"/* {name} in Resources */") < 2:
            fail(f"pbxproj: {name} must be bundled in both the app and the capture extension")
    if 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = "CAPTURE_EXTENSION";' not in pbx:
        fail("pbxproj: capture extension must define CAPTURE_EXTENSION")
    # Camera Control launch list is built from CameraCaptureIntent metadata:
    # the intent must exist and be compiled into the app target.
    intent_path = SHARED / "LumaFilmCaptureIntent.swift"
    if not intent_path.exists():
        fail("Shared/LumaFilmCaptureIntent.swift is missing (Camera Control launch list needs a CameraCaptureIntent)")
    else:
        intent_src = intent_path.read_text(encoding="utf-8")
        if "CameraCaptureIntent" not in intent_src:
            fail("Shared/LumaFilmCaptureIntent.swift does not declare a CameraCaptureIntent")
    for setting in ("INFOPLIST_FILE = LumaFilm/Info.plist;", "IPHONEOS_DEPLOYMENT_TARGET = 17.0;",
                    "PRODUCT_BUNDLE_IDENTIFIER = com.lumafilm.app;", "SWIFT_VERSION = 5.0;",
                    "INFOPLIST_FILE = LumaFilmCapture/Info.plist;",
                    "PRODUCT_BUNDLE_IDENTIFIER = com.lumafilm.app.capture;",
                    "com.apple.product-type.extensionkit-extension",
                    "Embed ExtensionKit Extensions"):
        if setting not in pbx:
            fail(f"pbxproj: missing build setting {setting}")

    # Generator output must match disk.
    proc = subprocess.run([sys.executable, str(ROOT / "Tools" / "gen_xcodeproj.py"), "--check"],
                          capture_output=True, text=True)
    if proc.returncode != 0:
        fail(f"Xcode project out of date: {proc.stdout.strip()} {proc.stderr.strip()}")

    # Scheme must reference the target id that exists in the pbxproj.
    scheme_path = ROOT / "LumaFilm.xcodeproj" / "xcshareddata" / "xcschemes" / "LumaFilm.xcscheme"
    try:
        tree = ET.parse(scheme_path)
    except Exception as exc:  # noqa: BLE001
        fail(f"scheme is not valid XML: {exc}")
        return
    blueprint = tree.getroot().find(".//BuildableReference")
    target_id = blueprint.get("BlueprintIdentifier") if blueprint is not None else None
    if not target_id or target_id not in defined:
        fail("scheme: BlueprintIdentifier does not match a pbxproj object")
    ws = ROOT / "LumaFilm.xcodeproj" / "project.xcworkspace" / "contents.xcworkspacedata"
    try:
        ET.parse(ws)
    except Exception as exc:  # noqa: BLE001
        fail(f"workspace data invalid: {exc}")


def main() -> int:
    swift_files = check_swift_files()
    check_info_plist()
    check_assets()
    check_luts()
    check_project(swift_files)

    print(f"Swift files checked : {len(swift_files)}")
    print(f"Swift lines         : {sum(len(p.read_text(encoding='utf-8').splitlines()) for p in swift_files)}")
    for message in warnings:
        print(f"WARN  {message}")
    if errors:
        print()
        for message in errors:
            print(f"FAIL  {message}")
        print(f"\n{len(errors)} problem(s) found")
        return 1
    print("All static checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
