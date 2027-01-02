#!/usr/bin/env python3
"""Generates LumaFilm.xcodeproj (classic objectVersion 56 format, Xcode 15+).

The project file is fully derived from the files on disk under LumaFilm/:

    python Tools/gen_xcodeproj.py          # regenerate project.pbxproj + scheme
    python Tools/gen_xcodeproj.py --check  # fail if the project is out of date

Run it whenever Swift files, resources or folders are added or renamed.
"""

from __future__ import annotations

import argparse
import hashlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_DIR_NAME = "LumaFilm"
PROJECT_NAME = "LumaFilm"
BUNDLE_ID = "com.lumafilm.app"
DEPLOYMENT_TARGET = "17.0"
# Locked Camera Capture extension (makes the app selectable under
# Settings -> Camera -> Camera Control -> Launch Camera).
CAPTURE_DIR_NAME = "LumaFilmCapture"
CAPTURE_TARGET_NAME = "LumaFilmCapture"
CAPTURE_BUNDLE_ID = BUNDLE_ID + ".capture"
CAPTURE_DEPLOYMENT_TARGET = "18.0"
# Sources compiled into BOTH the app target and the capture extension target.
# Currently the CameraCaptureIntent: without it the app never shows up in
# Settings -> Camera -> Camera Control -> Launch Camera, because that list is
# built from CameraCaptureIntent metadata in the app binary.
SHARED_DIR_NAME = "Shared"
# App sources compiled into BOTH targets as well: the lock-screen capture
# experience runs the real camera + film pipeline. No LibRaw C++ sources —
# the extension builds with CAPTURE_EXTENSION and uses Apple's CIRAWFilter
# for ProRAW instead (RenderService.decodeWithLibRaw returns nil there).
CAPTURE_SHARED_APP_SOURCES = [
    "Core/Support/L10n.swift",
    "Core/Support/AppDirectories.swift",
    "Core/Support/Theme.swift",
    "Core/LUT/CubeLUT.swift",
    "Core/LUT/LUTModels.swift",
    "Core/LUT/LUTLibrary.swift",
    "Core/Render/LookSettings.swift",
    "Core/Render/CPUColorLUT.swift",
    "Core/Render/ColorSpaceSetting.swift",
    "Core/Render/FilmEdgeComposer.swift",
    "Core/Render/LUTRenderer.swift",
    "Core/Render/LensProfiles.swift",
    "Core/Render/LensRenderer.swift",
    "Core/Render/LUTShaders.metal",
    "Core/Render/PhotoExporter.swift",
    "Core/Render/RenderPipeline.swift",
    "Core/Render/RenderService.swift",
    "Features/Camera/CameraModel.swift",
    "Features/Camera/CaptureProcessor.swift",
    "Features/Camera/PreviewFrameStore.swift",
    "Features/Camera/CameraPreviewView.swift",
    "Features/Camera/RollArchive.swift",
]
# Resources the capture extension needs in its own bundle (it cannot read the
# app bundle): the look manifest and the .cube folder (LUTLibrary opens them
# from Bundle.main of whichever target is running).
CAPTURE_RESOURCE_FILES = ["Resources/LUTManifest.json"]
CAPTURE_FOLDER_RESOURCES = ["Resources/LUTs"]
SWIFT_VERSION = "5.0"
MARKETING_VERSION = "1.0.50"
BUILD_NUMBER = "61"
PROJECT_FORMAT_VERSION = 56
XCODE_COMPAT = "Xcode 14.0"
TOOLS_VERSION = "1500"

PROJECT_DIR = ROOT / f"{PROJECT_NAME}.xcodeproj"
PBXPROJ_PATH = PROJECT_DIR / "project.pbxproj"
WORKSPACE_PATH = PROJECT_DIR / "project.xcworkspace" / "contents.xcworkspacedata"
SCHEME_PATH = PROJECT_DIR / "xcshareddata" / "xcschemes" / f"{PROJECT_NAME}.xcscheme"

# Folders inside LumaFilm/Resources that become individual bundle-root files
# (rather than a folder reference).
ROOT_RESOURCE_FILES = [
    "Resources/Assets.xcassets",
    "Resources/LUTManifest.json",
    "Resources/PrivacyInfo.xcprivacy",
    "Resources/Licenses/LICENSE.txt",
    "Resources/Licenses/LIBRAW_LICENSE.txt",
    "Resources/Licenses/SPEKTRAFILM_LICENSE.txt",
    "Resources/Licenses/ThirdPartyNotices.txt",
]
# Folder references copied verbatim into the bundle.
FOLDER_RESOURCES = ["Resources/LUTs"]


def uid(*parts: str) -> str:
    return hashlib.md5("|".join(parts).encode("utf-8")).hexdigest()[:24].upper()


def file_type(path: str) -> str:
    name = path.rsplit("/", 1)[-1]
    if name.endswith(".swift"):
        return "sourcecode.swift"
    if name.endswith(".mm"):
        return "sourcecode.cpp.objcpp"
    if name.endswith(".m"):
        return "sourcecode.c.objc"
    if name.endswith(".cpp"):
        return "sourcecode.cpp.cpp"
    if name.endswith(".c"):
        return "sourcecode.c.c"
    if name.endswith(".metal"):
        return "sourcecode.metal"
    if name.endswith(".json"):
        return "text.json"
    if name.endswith(".txt"):
        return "text"
    if name.endswith(".xcprivacy"):
        return "text.xml"
    if name.endswith(".xcassets"):
        return "folder.assetcatalog"
    if name.endswith(".plist"):
        return "text.plist.xml"
    return "text"


def quote(value: str) -> str:
    """Quotes a pbxproj string when it contains characters outside [A-Za-z0-9_./]."""
    safe = set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./")
    if value and all(ch in safe for ch in value):
        return value
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


class Project:
    def __init__(self) -> None:
        self.swift_files: list[str] = []
        # Sources of the Locked Camera Capture app extension (LumaFilmCapture/).
        self.capture_swift_files: list[str] = []
        # Sources shared by the app target and the capture extension (Shared/).
        self.shared_swift_files: list[str] = []
        # App sources compiled into both targets (CAPTURE_SHARED_APP_SOURCES).
        self.capture_shared_files: list[str] = []
        # Objective-C / Objective-C++ / C / C++ sources (vendored LibRaw + bridge).
        self.other_sources: list[str] = []
        self.resource_files: list[str] = []   # relative to LumaFilm/
        self.folder_resources: list[str] = []
        self.other_files: list[str] = []      # shown in navigator, not built (Info.plist)
        self.groups: dict[str, list[str]] = {}  # dir rel path ("" = root) -> child dirs
        self.group_files: dict[str, list[str]] = {}
        self.lines: list[str] = []

    # -- scanning -----------------------------------------------------------
    def scan(self) -> None:
        app = ROOT / APP_DIR_NAME
        if not app.is_dir():
            raise SystemExit(f"missing source folder {app}")
        # Explicit case-insensitive sort key: WindowsPath ordering is
        # case-insensitive while PosixPath ordering is not, which made the
        # generated pbxproj differ between a Windows workstation and the
        # Linux CI runner (e.g. LUTDomain.swift vs LookSettings.swift).
        for path in sorted(app.rglob("*"), key=lambda p: p.relative_to(app).as_posix().casefold()):
            rel = path.relative_to(app).as_posix()
            if path.is_dir():
                if rel == "Resources/LUTs":
                    self.folder_resources.append(rel)
                continue
            if rel == "Info.plist":
                self.other_files.append(rel)
            elif rel.endswith(".swift"):
                if rel.startswith("Resources/"):
                    continue
                self.swift_files.append(rel)
            elif rel.endswith((".mm", ".m", ".cpp", ".c", ".metal")):
                self.other_sources.append(rel)
        capture = ROOT / CAPTURE_DIR_NAME
        if not capture.is_dir():
            raise SystemExit(f"missing capture extension folder {capture}")
        if not (capture / "Info.plist").exists():
            raise SystemExit(f"missing {capture / 'Info.plist'}")
        for path in sorted(capture.glob("*.swift"), key=lambda p: p.name.casefold()):
            self.capture_swift_files.append(path.name)
        if not self.capture_swift_files:
            raise SystemExit(f"no Swift sources in {capture}")
        shared = ROOT / SHARED_DIR_NAME
        if not shared.is_dir():
            raise SystemExit(f"missing shared source folder {shared}")
        for path in sorted(shared.glob("*.swift"), key=lambda p: p.name.casefold()):
            self.shared_swift_files.append(path.name)
        missing = [rel for rel in CAPTURE_SHARED_APP_SOURCES
                   if rel not in self.swift_files and rel not in self.other_sources]
        if missing:
            raise SystemExit(f"capture shared sources missing: {missing}")
        self.capture_shared_files = list(CAPTURE_SHARED_APP_SOURCES)
        for rel in CAPTURE_RESOURCE_FILES + CAPTURE_FOLDER_RESOURCES:
            if not (app / rel).exists():
                raise SystemExit(f"missing capture extension resource {app / rel}")

        for rel in ROOT_RESOURCE_FILES + FOLDER_RESOURCES:
            if not (app / rel).exists():
                raise SystemExit(f"missing resource {app / rel}")
        self.resource_files = list(ROOT_RESOURCE_FILES)
        self.resource_files += [f for f in self.other_files if f != "Info.plist"]

        # Build directory tree for groups.
        all_files = self.swift_files + self.other_sources + self.resource_files + self.folder_resources
        self.groups = {}
        self.group_files = {}
        for rel in all_files:
            parent = rel.rsplit("/", 1)[0] if "/" in rel else ""
            self.group_files.setdefault(parent, []).append(rel)
            current = parent
            while current:
                grand = current.rsplit("/", 1)[0] if "/" in current else ""
                self.groups.setdefault(grand, [])
                self.groups.setdefault(current, [])
                if current not in self.groups[grand]:
                    self.groups[grand].append(current)
                current = grand
        self.groups.setdefault("", [])
        self.group_files.setdefault("", []).append("Info.plist")

    # -- ids ----------------------------------------------------------------
    def group_id(self, rel: str) -> str:
        return uid("group", rel)

    def file_id(self, rel: str) -> str:
        return uid("file", rel)

    def build_id(self, rel: str) -> str:
        return uid("build", rel)

    # -- emission -----------------------------------------------------------
    def emit(self) -> str:
        L: list[str] = []
        a = L.append
        a("// !$*UTF8*$!")
        a("{")
        a("\tarchiveVersion = 1;")
        a("\tclasses = {")
        a("\t};")
        a(f"\tobjectVersion = {PROJECT_FORMAT_VERSION};")
        a("\tobjects = {")
        a("")

        target_id = uid("target", PROJECT_NAME)
        project_id = uid("project", PROJECT_NAME)
        product_id = uid("product", PROJECT_NAME)
        main_group = uid("group", "__MAIN__")
        products_group = uid("group", "__PRODUCTS__")
        sources_phase = uid("phase", "sources")
        frameworks_phase = uid("phase", "frameworks")
        resources_phase = uid("phase", "resources")
        project_conf_list = uid("conf-list", "project")
        target_conf_list = uid("conf-list", "target")
        project_debug = uid("conf", "project", "Debug")
        project_release = uid("conf", "project", "Release")
        target_debug = uid("conf", "target", "Debug")
        target_release = uid("conf", "target", "Release")

        # Locked Camera Capture extension target.
        capture_target_id = uid("target", CAPTURE_TARGET_NAME)
        capture_product_id = uid("product", CAPTURE_TARGET_NAME)
        capture_sources_phase = uid("phase", "capture-sources")
        capture_frameworks_phase = uid("phase", "capture-frameworks")
        capture_resources_phase = uid("phase", "capture-resources")
        capture_conf_list = uid("conf-list", "capture-target")
        capture_debug = uid("conf", "capture-target", "Debug")
        capture_release = uid("conf", "capture-target", "Release")
        embed_phase = uid("phase", "embed-capture")
        embed_build_id = uid("build", "embed-capture")
        capture_dep_id = uid("dependency", "capture")
        capture_proxy_id = uid("proxy", "capture")
        capture_group = uid("group", CAPTURE_DIR_NAME)
        # Distinct key from uid("group", "Shared"): the app folder already has a
        # nested LumaFilm/.../Shared group using that path.
        shared_group = uid("group-top", SHARED_DIR_NAME)

        def cap_file_id(name: str) -> str:
            return uid("file-capture", name)

        def cap_build_id(name: str) -> str:
            return uid("build-capture", name)

        def shared_file_id(name: str) -> str:
            return uid("file-shared", name)

        def shared_build_app_id(name: str) -> str:
            return uid("build-shared-app", name)

        def shared_build_capture_id(name: str) -> str:
            return uid("build-shared-capture", name)

        def cap_shared_build_id(rel: str) -> str:
            return uid("build-capture-app", rel)

        def cap_res_file_id(rel: str) -> str:
            return uid("file-capture-res", rel)

        def cap_res_build_id(rel: str) -> str:
            return uid("build-capture-res", rel)

        # PBXBuildFile
        a("/* Begin PBXBuildFile section */")
        for rel in self.swift_files + self.other_sources:
            a(f"\t\t{self.build_id(rel)} /* {rel.rsplit('/', 1)[-1]} in Sources */ = {{isa = PBXBuildFile; fileRef = {self.file_id(rel)} /* {rel.rsplit('/', 1)[-1]} */; }};")
        for rel in self.resource_files + self.folder_resources:
            name = rel.rsplit("/", 1)[-1]
            a(f"\t\t{self.build_id(rel)} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {self.file_id(rel)} /* {name} */; }};")
        for name in self.capture_swift_files:
            a(f"\t\t{cap_build_id(name)} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {cap_file_id(name)} /* {name} */; }};")
        for rel in self.capture_shared_files:
            name = rel.rsplit("/", 1)[-1]
            a(f"\t\t{cap_shared_build_id(rel)} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {self.file_id(rel)} /* {name} */; }};")
        for rel in CAPTURE_RESOURCE_FILES + CAPTURE_FOLDER_RESOURCES:
            name = rel.rsplit("/", 1)[-1]
            a(f"\t\t{cap_res_build_id(rel)} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {cap_res_file_id(rel)} /* {name} */; }};")
        for name in self.shared_swift_files:
            # Same file reference compiled into both targets (separate build files).
            a(f"\t\t{shared_build_app_id(name)} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {shared_file_id(name)} /* {name} */; }};")
            a(f"\t\t{shared_build_capture_id(name)} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {shared_file_id(name)} /* {name} */; }};")
        a(f"\t\t{embed_build_id} /* {CAPTURE_TARGET_NAME}.appex in Embed ExtensionKit Extensions */ = {{isa = PBXBuildFile; fileRef = {capture_product_id} /* {CAPTURE_TARGET_NAME}.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};")
        a("/* End PBXBuildFile section */")
        a("")

        # PBXContainerItemProxy
        a("/* Begin PBXContainerItemProxy section */")
        a(f"\t\t{capture_proxy_id} /* PBXContainerItemProxy */ = {{")
        a("\t\t\tisa = PBXContainerItemProxy;")
        a(f"\t\t\tcontainerPortal = {project_id} /* Project object */;")
        a("\t\t\tproxyType = 1;")
        a(f"\t\t\tremoteGlobalIDString = {capture_target_id};")
        a(f"\t\t\tremoteInfo = {CAPTURE_TARGET_NAME};")
        a("\t\t};")
        a("/* End PBXContainerItemProxy section */")
        a("")

        # PBXCopyFilesBuildPhase
        a("/* Begin PBXCopyFilesBuildPhase section */")
        a(f"\t\t{embed_phase} /* Embed ExtensionKit Extensions */ = {{")
        a("\t\t\tisa = PBXCopyFilesBuildPhase;")
        a("\t\t\tbuildActionMask = 2147483647;")
        a('\t\t\tdstPath = "$(EXTENSIONS_FOLDER_PATH)";')
        a("\t\t\tdstSubfolderSpec = 16;")
        a("\t\t\tfiles = (")
        a(f"\t\t\t\t{embed_build_id} /* {CAPTURE_TARGET_NAME}.appex in Embed ExtensionKit Extensions */,")
        a("\t\t\t);")
        a('\t\t\tname = "Embed ExtensionKit Extensions";')
        a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
        a("\t\t};")
        a("/* End PBXCopyFilesBuildPhase section */")
        a("")

        # PBXFileReference
        a("/* Begin PBXFileReference section */")
        a(f"\t\t{product_id} /* {PROJECT_NAME}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {PROJECT_NAME}.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
        a(f'\t\t{capture_product_id} /* {CAPTURE_TARGET_NAME}.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.extensionkit-extension"; includeInIndex = 0; path = {CAPTURE_TARGET_NAME}.appex; sourceTree = BUILT_PRODUCTS_DIR; }};')
        for name in self.capture_swift_files:
            a(f"\t\t{cap_file_id(name)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = \"<group>\"; }};")
        a(f"\t\t{cap_file_id('Info.plist')} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\"; }};")
        for rel in CAPTURE_RESOURCE_FILES + CAPTURE_FOLDER_RESOURCES:
            name = rel.rsplit("/", 1)[-1]
            ref_path = "../" + APP_DIR_NAME + "/" + rel
            if rel in CAPTURE_FOLDER_RESOURCES:
                a(f"\t\t{cap_res_file_id(rel)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = folder; path = {quote(ref_path)}; sourceTree = \"<group>\"; }};")
            else:
                a(f"\t\t{cap_res_file_id(rel)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type(rel)}; path = {quote(ref_path)}; sourceTree = \"<group>\"; }};")
        for name in self.shared_swift_files:
            a(f"\t\t{shared_file_id(name)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = \"<group>\"; }};")
        for rel in self.swift_files + self.other_sources + self.resource_files + self.folder_resources + self.other_files:
            name = rel.rsplit("/", 1)[-1]
            if rel in self.folder_resources:
                a(f"\t\t{self.file_id(rel)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = folder; path = {quote(name)}; sourceTree = \"<group>\"; }};")
            else:
                a(f"\t\t{self.file_id(rel)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type(rel)}; path = {quote(name)}; sourceTree = \"<group>\"; }};")
        a("/* End PBXFileReference section */")
        a("")

        # PBXFrameworksBuildPhase
        a("/* Begin PBXFrameworksBuildPhase section */")
        for phase_id in (frameworks_phase, capture_frameworks_phase):
            a(f"\t\t{phase_id} /* Frameworks */ = {{")
            a("\t\t\tisa = PBXFrameworksBuildPhase;")
            a("\t\t\tbuildActionMask = 2147483647;")
            a("\t\t\tfiles = (")
            a("\t\t\t);")
            a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
            a("\t\t};")
        a("/* End PBXFrameworksBuildPhase section */")
        a("")

        # PBXGroup
        a("/* Begin PBXGroup section */")
        a(f"\t\t{main_group} = {{")
        a("\t\t\tisa = PBXGroup;")
        a("\t\t\tchildren = (")
        a(f"\t\t\t\t{self.group_id('')} /* {APP_DIR_NAME} */,")
        a(f"\t\t\t\t{shared_group} /* {SHARED_DIR_NAME} */,")
        a(f"\t\t\t\t{capture_group} /* {CAPTURE_DIR_NAME} */,")
        a(f"\t\t\t\t{products_group} /* Products */,")
        a("\t\t\t);")
        a("\t\t\tsourceTree = \"<group>\";")
        a("\t\t};")
        a(f"\t\t{products_group} /* Products */ = {{")
        a("\t\t\tisa = PBXGroup;")
        a("\t\t\tchildren = (")
        a(f"\t\t\t\t{product_id} /* {PROJECT_NAME}.app */,")
        a(f"\t\t\t\t{capture_product_id} /* {CAPTURE_TARGET_NAME}.appex */,")
        a("\t\t\t);")
        a("\t\t\tname = Products;")
        a("\t\t\tsourceTree = \"<group>\";")
        a("\t\t};")

        def emit_group(rel: str, is_root: bool) -> None:
            gid = self.group_id(rel)
            name = rel.rsplit("/", 1)[-1] if rel else APP_DIR_NAME
            children: list[str] = []
            for child_dir in self.groups.get(rel, []):
                children.append(f"{self.group_id(child_dir)} /* {child_dir.rsplit('/', 1)[-1]} */")
            for child_file in self.group_files.get(rel, []):
                children.append(f"{self.file_id(child_file)} /* {child_file.rsplit('/', 1)[-1]} */")
            a(f"\t\t{gid} /* {name} */ = {{")
            a("\t\t\tisa = PBXGroup;")
            a("\t\t\tchildren = (")
            for child in sorted(children, key=lambda s: s.split("/*")[-1].lower()):
                a(f"\t\t\t\t{child},")
            a("\t\t\t);")
            if rel:
                a(f"\t\t\tpath = {quote(name)};")
            else:
                # Root app group points at the LumaFilm/ source folder so every
                # nested group path resolves relative to it.
                a(f"\t\t\tname = {APP_DIR_NAME};")
                a(f"\t\t\tpath = {APP_DIR_NAME};")
            a("\t\t\tsourceTree = \"<group>\";")
            a("\t\t};")

        emit_group("", True)
        for rel in sorted(self.groups):
            if rel:
                emit_group(rel, False)
        capture_children = [f"{cap_file_id(name)} /* {name} */" for name in self.capture_swift_files]
        capture_children.append(f"{cap_file_id('Info.plist')} /* Info.plist */")
        for rel in CAPTURE_RESOURCE_FILES + CAPTURE_FOLDER_RESOURCES:
            capture_children.append(f"{cap_res_file_id(rel)} /* {rel.rsplit('/', 1)[-1]} */")
        a(f"\t\t{capture_group} /* {CAPTURE_DIR_NAME} */ = {{")
        a("\t\t\tisa = PBXGroup;")
        a("\t\t\tchildren = (")
        for child in sorted(capture_children, key=lambda item: item.split("/*")[-1].lower()):
            a(f"\t\t\t\t{child},")
        a("\t\t\t);")
        a(f"\t\t\tpath = {CAPTURE_DIR_NAME};")
        a('\t\t\tsourceTree = "<group>";')
        a("\t\t};")
        shared_children = [f"{shared_file_id(name)} /* {name} */" for name in self.shared_swift_files]
        a(f"\t\t{shared_group} /* {SHARED_DIR_NAME} */ = {{")
        a("\t\t\tisa = PBXGroup;")
        a("\t\t\tchildren = (")
        for child in sorted(shared_children, key=lambda item: item.split("/*")[-1].lower()):
            a(f"\t\t\t\t{child},")
        a("\t\t\t);")
        a(f"\t\t\tpath = {SHARED_DIR_NAME};")
        a('\t\t\tsourceTree = "<group>";')
        a("\t\t};")
        a("/* End PBXGroup section */")
        a("")

        # PBXNativeTarget
        a("/* Begin PBXNativeTarget section */")
        a(f"\t\t{target_id} /* {PROJECT_NAME} */ = {{")
        a("\t\t\tisa = PBXNativeTarget;")
        a(f"\t\t\tbuildConfigurationList = {target_conf_list} /* Build configuration list for PBXNativeTarget \"{PROJECT_NAME}\" */;")
        a("\t\t\tbuildPhases = (")
        a(f"\t\t\t\t{sources_phase} /* Sources */,")
        a(f"\t\t\t\t{frameworks_phase} /* Frameworks */,")
        a(f"\t\t\t\t{resources_phase} /* Resources */,")
        a(f"\t\t\t\t{embed_phase} /* Embed ExtensionKit Extensions */,")
        a("\t\t\t);")
        a("\t\t\tbuildRules = (")
        a("\t\t\t);")
        a("\t\t\tdependencies = (")
        a(f"\t\t\t\t{capture_dep_id} /* PBXTargetDependency */,")
        a("\t\t\t);")
        a(f"\t\t\tname = {PROJECT_NAME};")
        a(f"\t\t\tproductName = {PROJECT_NAME};")
        a(f"\t\t\tproductReference = {product_id} /* {PROJECT_NAME}.app */;")
        a("\t\t\tproductType = \"com.apple.product-type.application\";")
        a("\t\t};")
        a(f"\t\t{capture_target_id} /* {CAPTURE_TARGET_NAME} */ = {{")
        a("\t\t\tisa = PBXNativeTarget;")
        a(f'\t\t\tbuildConfigurationList = {capture_conf_list} /* Build configuration list for PBXNativeTarget "{CAPTURE_TARGET_NAME}" */;')
        a("\t\t\tbuildPhases = (")
        a(f"\t\t\t\t{capture_sources_phase} /* Sources */,")
        a(f"\t\t\t\t{capture_frameworks_phase} /* Frameworks */,")
        a(f"\t\t\t\t{capture_resources_phase} /* Resources */,")
        a("\t\t\t);")
        a("\t\t\tbuildRules = (")
        a("\t\t\t);")
        a("\t\t\tdependencies = (")
        a("\t\t\t);")
        a(f"\t\t\tname = {CAPTURE_TARGET_NAME};")
        a(f"\t\t\tproductName = {CAPTURE_TARGET_NAME};")
        a(f"\t\t\tproductReference = {capture_product_id} /* {CAPTURE_TARGET_NAME}.appex */;")
        a("\t\t\tproductType = \"com.apple.product-type.extensionkit-extension\";")
        a("\t\t};")
        a("/* End PBXNativeTarget section */")
        a("")

        # PBXProject
        a("/* Begin PBXProject section */")
        a(f"\t\t{project_id} /* Project object */ = {{")
        a("\t\t\tisa = PBXProject;")
        a("\t\t\tattributes = {")
        a("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
        a(f"\t\t\t\tLastSwiftUpdateCheck = {TOOLS_VERSION};")
        a(f"\t\t\t\tLastUpgradeCheck = {TOOLS_VERSION};")
        a("\t\t\t\tTargetAttributes = {")
        a(f"\t\t\t\t\t{target_id} = {{")
        a("\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;")
        a("\t\t\t\t\t};")
        a(f"\t\t\t\t\t{capture_target_id} = {{")
        a("\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;")
        a("\t\t\t\t\t};")
        a("\t\t\t\t};")
        a("\t\t\t};")
        a(f"\t\t\tbuildConfigurationList = {project_conf_list} /* Build configuration list for PBXProject \"{PROJECT_NAME}\" */;")
        a(f"\t\t\tcompatibilityVersion = \"{XCODE_COMPAT}\";")
        a("\t\t\tdevelopmentRegion = \"zh-Hans\";")
        a("\t\t\thasScannedForEncodings = 0;")
        a("\t\t\tknownRegions = (")
        a("\t\t\t\ten,")
        a("\t\t\t\t\"zh-Hans\",")
        a("\t\t\t\tBase,")
        a("\t\t\t);")
        a(f"\t\t\tmainGroup = {main_group};")
        a(f"\t\t\tproductRefGroup = {products_group} /* Products */;")
        a("\t\t\tprojectDirPath = \"\";")
        a("\t\t\tprojectRoot = \"\";")
        a("\t\t\ttargets = (")
        a(f"\t\t\t\t{target_id} /* {PROJECT_NAME} */,")
        a(f"\t\t\t\t{capture_target_id} /* {CAPTURE_TARGET_NAME} */,")
        a("\t\t\t);")
        a("\t\t};")
        a("/* End PBXProject section */")
        a("")

        # PBXResourcesBuildPhase
        a("/* Begin PBXResourcesBuildPhase section */")
        a(f"\t\t{resources_phase} /* Resources */ = {{")
        a("\t\t\tisa = PBXResourcesBuildPhase;")
        a("\t\t\tbuildActionMask = 2147483647;")
        a("\t\t\tfiles = (")
        for rel in self.resource_files + self.folder_resources:
            name = rel.rsplit("/", 1)[-1]
            a(f"\t\t\t\t{self.build_id(rel)} /* {name} in Resources */,")
        a("\t\t\t);")
        a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
        a("\t\t};")
        a(f"\t\t{capture_resources_phase} /* Resources */ = {{")
        a("\t\t\tisa = PBXResourcesBuildPhase;")
        a("\t\t\tbuildActionMask = 2147483647;")
        a("\t\t\tfiles = (")
        for rel in CAPTURE_RESOURCE_FILES + CAPTURE_FOLDER_RESOURCES:
            name = rel.rsplit("/", 1)[-1]
            a(f"\t\t\t\t{cap_res_build_id(rel)} /* {name} in Resources */,")
        a("\t\t\t);")
        a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
        a("\t\t};")
        a("/* End PBXResourcesBuildPhase section */")
        a("")

        # PBXSourcesBuildPhase
        a("/* Begin PBXSourcesBuildPhase section */")
        a(f"\t\t{sources_phase} /* Sources */ = {{")
        a("\t\t\tisa = PBXSourcesBuildPhase;")
        a("\t\t\tbuildActionMask = 2147483647;")
        a("\t\t\tfiles = (")
        for rel in self.swift_files + self.other_sources:
            name = rel.rsplit("/", 1)[-1]
            a(f"\t\t\t\t{self.build_id(rel)} /* {name} in Sources */,")
        for name in self.shared_swift_files:
            a(f"\t\t\t\t{shared_build_app_id(name)} /* {name} in Sources */,")
        a("\t\t\t);")
        a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
        a("\t\t};")
        a(f"\t\t{capture_sources_phase} /* Sources */ = {{")
        a("\t\t\tisa = PBXSourcesBuildPhase;")
        a("\t\t\tbuildActionMask = 2147483647;")
        a("\t\t\tfiles = (")
        for name in self.capture_swift_files:
            a(f"\t\t\t\t{cap_build_id(name)} /* {name} in Sources */,")
        for name in self.shared_swift_files:
            a(f"\t\t\t\t{shared_build_capture_id(name)} /* {name} in Sources */,")
        for rel in self.capture_shared_files:
            name = rel.rsplit("/", 1)[-1]
            a(f"\t\t\t\t{cap_shared_build_id(rel)} /* {name} in Sources */,")
        a("\t\t\t);")
        a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
        a("\t\t};")
        a("/* End PBXSourcesBuildPhase section */")
        a("")

        # PBXTargetDependency
        a("/* Begin PBXTargetDependency section */")
        a(f"\t\t{capture_dep_id} /* PBXTargetDependency */ = {{")
        a("\t\t\tisa = PBXTargetDependency;")
        a(f"\t\t\ttarget = {capture_target_id} /* {CAPTURE_TARGET_NAME} */;")
        a(f"\t\t\ttargetProxy = {capture_proxy_id} /* PBXContainerItemProxy */;")
        a("\t\t};")
        a("/* End PBXTargetDependency section */")
        a("")

        # XCBuildConfiguration
        common_project = {
            "ALWAYS_SEARCH_USER_PATHS": "NO",
            "CLANG_ANALYZER_NONNULL": "YES",
            "CLANG_CXX_LANGUAGE_STANDARD": "\"gnu++20\"",
            "CLANG_ENABLE_MODULES": "YES",
            "CLANG_ENABLE_OBJC_ARC": "YES",
            "CLANG_ENABLE_OBJC_WEAK": "YES",
            "COPY_PHASE_STRIP": "NO",
            "ENABLE_STRICT_OBJC_MSGSEND": "YES",
            "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
            "GCC_C_LANGUAGE_STANDARD": "gnu17",
            "GCC_NO_COMMON_BLOCKS": "YES",
            "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
            "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
            "MTL_FAST_MATH": "YES",
            "SDKROOT": "iphoneos",
            "SWIFT_VERSION": SWIFT_VERSION,
            "TARGETED_DEVICE_FAMILY": "\"1,2\"",
        }
        debug_project = {
            "DEBUG_INFORMATION_FORMAT": "dwarf",
            "ENABLE_TESTABILITY": "YES",
            "GCC_DYNAMIC_NO_PIC": "NO",
            "GCC_OPTIMIZATION_LEVEL": "0",
            "GCC_PREPROCESSOR_DEFINITIONS": "(\n\t\t\t\t\t\"DEBUG=1\",\n\t\t\t\t\t\"$(inherited)\",\n\t\t\t\t)",
            "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
            "ONLY_ACTIVE_ARCH": "YES",
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "\"DEBUG $(inherited)\"",
            "SWIFT_OPTIMIZATION_LEVEL": "\"-Onone\"",
        }
        release_project = {
            "DEBUG_INFORMATION_FORMAT": "\"dwarf-with-dsym\"",
            "ENABLE_NS_ASSERTIONS": "NO",
            "MTL_ENABLE_DEBUG_INFO": "NO",
            "SWIFT_COMPILATION_MODE": "wholemodule",
            "SWIFT_OPTIMIZATION_LEVEL": "\"-O\"",
            "VALIDATE_PRODUCT": "YES",
        }
        target_common = {
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
            "CODE_SIGN_STYLE": "Automatic",
            "CURRENT_PROJECT_VERSION": BUILD_NUMBER,
            "ENABLE_PREVIEWS": "YES",
            "GENERATE_INFOPLIST_FILE": "NO",
            "INFOPLIST_FILE": f"{APP_DIR_NAME}/Info.plist",
            "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
            "LD_RUNPATH_SEARCH_PATHS": "(\n\t\t\t\t\t\"$(inherited)\",\n\t\t\t\t\t\"@executable_path/Frameworks\",\n\t\t\t\t)",
            # LockedCameraCapture is iOS 18+ while the app deploys to iOS 17:
            # weak-link it (all uses are #available(iOS 18) guarded) so dyld
            # still launches the app on iOS 17 instead of failing to load it.
            "OTHER_LDFLAGS": "(\n\t\t\t\t\t\"$(inherited)\",\n\t\t\t\t\t\"-weak_framework\",\n\t\t\t\t\tLockedCameraCapture,\n\t\t\t\t)",
            "MARKETING_VERSION": MARKETING_VERSION,
            "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
            "PRODUCT_NAME": "\"$(TARGET_NAME)\"",
            "SUPPORTED_PLATFORMS": "\"iphoneos iphonesimulator\"",
            "SUPPORTS_MACCATALYST": "NO",
            # Bridging header + vendored LibRaw (C++) build settings.
            "SWIFT_OBJC_BRIDGING_HEADER": "\"LumaFilm/LumaFilm-Bridging-Header.h\"",
            "HEADER_SEARCH_PATHS": "(\n\t\t\t\t\t\"$(inherited)\",\n\t\t\t\t\t\"$(SRCROOT)/LumaFilm/ThirdParty/LibRaw\",\n\t\t\t\t)",
            "GCC_PREPROCESSOR_DEFINITIONS": "(\n\t\t\t\t\t\"$(inherited)\",\n\t\t\t\t\t\"LIBRAW_NOTHREADS=1\",\n\t\t\t\t)",
            "CLANG_CXX_LANGUAGE_STANDARD": "\"gnu++17\"",
            "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
            "SWIFT_EMIT_LOC_STRINGS": "NO",
            "SWIFT_STRICT_CONCURRENCY": "minimal",
            "SWIFT_VERSION": SWIFT_VERSION,
            "TARGETED_DEVICE_FAMILY": "\"1,2\"",
        }

        capture_common = {
            "APPLICATION_EXTENSION_API_ONLY": "YES",
            # Compiles the shared render/camera files for the extension (guards
            # out LibRaw + UIApplication usage in ColorSpaceSetting/RenderService).
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"CAPTURE_EXTENSION"',
            "CODE_SIGN_STYLE": "Automatic",
            "CURRENT_PROJECT_VERSION": BUILD_NUMBER,
            "GENERATE_INFOPLIST_FILE": "YES",
            "INFOPLIST_FILE": f"{CAPTURE_DIR_NAME}/Info.plist",
            "INFOPLIST_KEY_CFBundleDisplayName": '"LumaFilm 拍摄"',
            "INFOPLIST_KEY_NSCameraUsageDescription": '"LumaFilm 使用相机进行实时取景与拍摄。"',
            "IPHONEOS_DEPLOYMENT_TARGET": CAPTURE_DEPLOYMENT_TARGET,
            "LD_RUNPATH_SEARCH_PATHS": "(\n\t\t\t\t\t\"$(inherited)\",\n\t\t\t\t\t\"@executable_path/Frameworks\",\n\t\t\t\t\t\"@executable_path/../../Frameworks\",\n\t\t\t\t)",
            "MARKETING_VERSION": MARKETING_VERSION,
            "PRODUCT_BUNDLE_IDENTIFIER": CAPTURE_BUNDLE_ID,
            "PRODUCT_NAME": '"$(TARGET_NAME)"',
            "SDKROOT": "iphoneos",
            "SKIP_INSTALL": "YES",
            "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
            "SUPPORTS_MACCATALYST": "NO",
            "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
            "SWIFT_EMIT_LOC_STRINGS": "NO",
            "SWIFT_STRICT_CONCURRENCY": "minimal",
            "SWIFT_VERSION": SWIFT_VERSION,
            "TARGETED_DEVICE_FAMILY": '"1,2"',
        }

        def emit_conf(cid: str, name: str, settings: dict[str, str]) -> None:
            a(f"\t\t{cid} /* {name} */ = {{")
            a("\t\t\tisa = XCBuildConfiguration;")
            a("\t\t\tbuildSettings = {")
            for key in sorted(settings):
                a(f"\t\t\t\t{key} = {settings[key]};")
            a("\t\t\t};")
            a(f"\t\t\tname = {name};")
            a("\t\t};")

        a("/* Begin XCBuildConfiguration section */")
        emit_conf(project_debug, "Debug", {**common_project, **debug_project})
        emit_conf(project_release, "Release", {**common_project, **release_project})
        emit_conf(target_debug, "Debug", target_common)
        emit_conf(target_release, "Release", target_common)
        emit_conf(capture_debug, "Debug", capture_common)
        emit_conf(capture_release, "Release", capture_common)
        a("/* End XCBuildConfiguration section */")
        a("")

        # XCConfigurationList
        a("/* Begin XCConfigurationList section */")
        a(f"\t\t{project_conf_list} /* Build configuration list for PBXProject \"{PROJECT_NAME}\" */ = {{")
        a("\t\t\tisa = XCConfigurationList;")
        a("\t\t\tbuildConfigurations = (")
        a(f"\t\t\t\t{project_debug} /* Debug */,")
        a(f"\t\t\t\t{project_release} /* Release */,")
        a("\t\t\t);")
        a("\t\t\tdefaultConfigurationIsVisible = 0;")
        a("\t\t\tdefaultConfigurationName = Release;")
        a("\t\t};")
        a(f"\t\t{target_conf_list} /* Build configuration list for PBXNativeTarget \"{PROJECT_NAME}\" */ = {{")
        a("\t\t\tisa = XCConfigurationList;")
        a("\t\t\tbuildConfigurations = (")
        a(f"\t\t\t\t{target_debug} /* Debug */,")
        a(f"\t\t\t\t{target_release} /* Release */,")
        a("\t\t\t);")
        a("\t\t\tdefaultConfigurationIsVisible = 0;")
        a("\t\t\tdefaultConfigurationName = Release;")
        a("\t\t};")
        a(f'\t\t{capture_conf_list} /* Build configuration list for PBXNativeTarget "{CAPTURE_TARGET_NAME}" */ = {{')
        a("\t\t\tisa = XCConfigurationList;")
        a("\t\t\tbuildConfigurations = (")
        a(f"\t\t\t\t{capture_debug} /* Debug */,")
        a(f"\t\t\t\t{capture_release} /* Release */,")
        a("\t\t\t);")
        a("\t\t\tdefaultConfigurationIsVisible = 0;")
        a("\t\t\tdefaultConfigurationName = Release;")
        a("\t\t};")
        a("/* End XCConfigurationList section */")
        a("\t};")
        a(f"\trootObject = {project_id} /* Project object */;")
        a("}")
        return "\n".join(L) + "\n"

    def scheme(self) -> str:
        target_id = uid("target", PROJECT_NAME)
        return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "{TOOLS_VERSION}"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "{PROJECT_NAME}.app"
               BlueprintName = "{PROJECT_NAME}"
               ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "{PROJECT_NAME}.app"
            BlueprintName = "{PROJECT_NAME}"
            ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "{PROJECT_NAME}.app"
            BlueprintName = "{PROJECT_NAME}"
            ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="verify the generated project is up to date")
    args = ap.parse_args()

    project = Project()
    project.scan()
    pbxproj = project.emit()
    scheme = project.scheme()
    workspace = (
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        "<Workspace version = \"1.0\">\n"
        "   <FileRef location = \"self:\"></FileRef>\n"
        "</Workspace>\n"
    )

    outputs = {PBXPROJ_PATH: pbxproj, SCHEME_PATH: scheme, WORKSPACE_PATH: workspace}

    if args.check:
        stale = [str(path.relative_to(ROOT)) for path, text in outputs.items()
                 if not path.exists() or path.read_text(encoding="utf-8") != text]
        if stale:
            print("out of date: " + ", ".join(stale))
            return 1
        print(f"Xcode project is up to date ({len(project.swift_files)} Swift files + "
              f"{len(project.capture_swift_files)} capture-ext Swift files + "
              f"{len(project.shared_swift_files)} shared Swift files + "
              f"{len(project.capture_shared_files)} app files reused by the extension, "
              f"{len(project.other_sources)} ObjC/C++ files, "
              f"{len(project.resource_files)} resources, {len(project.folder_resources)} folder refs).")
        return 0

    for path, text in outputs.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")
        print(f"wrote {path.relative_to(ROOT)}")
    print(f"{len(project.swift_files)} Swift files, {len(project.other_sources)} ObjC/C++ files, "
          f"{len(project.resource_files)} resources, {len(project.folder_resources)} folder references, "
          f"{len(project.capture_swift_files)} capture-ext Swift files, "
          f"{len(project.shared_swift_files)} shared Swift files, "
          f"{len(project.capture_shared_files)} app files reused by the extension")
    return 0


if __name__ == "__main__":
    sys.exit(main())
