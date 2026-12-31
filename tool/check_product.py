"""Check OpenMeister source identities and file receivers without building.

Run python3 -B tool/check_product.py from a source archive or checkout.
Only the standard library is needed. OS registration and runtime handling
require separate build and device checks.
"""

import configparser
import hashlib
import json
from pathlib import Path
import plistlib
import re
import struct
import sys
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
NAME = "OpenMeister"
BUNDLE = "org.openhkamp.openmeister40"
BINARY = "openmeister40"
DOCUMENT_CHANNEL = f"{BUNDLE}/documents"
# Pin one principal icon per platform to detect unexpected artwork changes.
# Refresh these SHA-256 values when intentionally replacing the source art.
ART = {
    "web": "dda06f510696d8fde7757d5ea66ca3d1bb765302f959dc3a65aa3846b89b1643",  # also Linux
    "android": "61cc5074b03d684eed79ac9c8d81a36b69921ab44e02888478df146bc2b588d3",
    "windows": "4e60664b0971e51919cb5fe5b653b88f662cf8f0a22d4686c2de941aa5115cd8",
    "macos": "2a9b897f3f58d1666fb58182fbb75fb38c7afcf55094ed178a8a4c63ed887544",
    "ios": "091fbc32e3a5fd75b02b0ecb25e345e7427f670c6f1b34115ef3d83781c3c834",
}


def require(condition, context):
    if not condition:
        raise ValueError(context)


def text(path):
    return path.read_text(encoding="utf-8")


def icon(path, pixels, platform=None):
    data = path.read_bytes()
    if pixels:
        require(data.startswith(b"\x89PNG\r\n\x1a\n") and
                data[16:24] == struct.pack(">II", pixels, pixels),
                f"{path}: expected a {pixels}px square PNG")
    if platform:
        require(hashlib.sha256(data).hexdigest() == ART[platform],
                f"{path}: unexpected {NAME} artwork")


def check_entry(root):
    package = re.findall(r"""^name:\s*['"]?([\w]+)""", text(root / "pubspec.yaml"), re.M)
    require(package == [BINARY], f"pubspec.yaml: expected package {BINARY}")
    lib = root / "lib"
    require(DOCUMENT_CHANNEL in text(lib / "storage/document_receiver.dart"),
            "Dart: wrong document channel")
    require(set(lib.glob("main*.dart")) == {lib / "main.dart"},
            "lib: expected a single main.dart")
    require(re.search(r"\brunApp\s*\(\s*(?:const\s+)?OpenMeister\s*\(", text(lib / "main.dart")),
            "lib/main.dart: unexpected root widget")


def check_web(root):
    web = root / "web"
    manifest = json.loads(text(web / "manifest.json"))
    require(manifest["name"] == manifest["short_name"] == NAME and
            manifest.get("id") == BUNDLE, "web: manifest name or ID")
    require(not manifest.get("file_handlers"), "web: unexpected file receiver")
    page = text(web / "index.html")
    require(f"<title>{NAME}</title>" in page and 'href="manifest.json"' in page,
            "web: launcher metadata")
    sizes = set()
    for item in manifest["icons"]:
        size = int(item["sizes"].split("x")[0])
        require(item["sizes"] == f"{size}x{size}", "web: non-square icon")
        ordinary = item.get("purpose", "any") == "any"
        icon(web / item["src"], size, "web" if ordinary and size == 512 else None)
        sizes.add((size, ordinary))
    require({(192, True), (512, True), (192, False), (512, False)} <= sizes,
            "web: missing launcher or maskable icon")


def check_android(root):
    app = root / "android/app"
    gradle = text(app / "build.gradle.kts")
    for field in ("namespace", "applicationId"):
        require(re.findall(rf'^\s*{field}\s*=\s*"([^"]+)"', gradle, re.M) == [BUNDLE],
                f"Android: wrong {field}")
    src = app / "src/main"
    ns = "{http://schemas.android.com/apk/res/android}"
    application = ET.parse(src / "AndroidManifest.xml").find("application")
    require(application is not None and application.get(ns + "label") == NAME and
            application.get(ns + "icon") == "@mipmap/ic_launcher", "Android: launcher identity")
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                          ("xxhdpi", 144), ("xxxhdpi", 192)):
        icon(src / f"res/mipmap-{density}/ic_launcher.png", size,
             "android" if size == 192 else None)
    activity = src / "kotlin" / BUNDLE.replace(".", "/") / "MainActivity.kt"
    require(set(src.rglob("MainActivity.kt")) == {activity} and
            re.search(rf"^package\s+{re.escape(BUNDLE)}\s*$", text(activity), re.M),
            "Android: wrong MainActivity package")
    filters = {}
    for intent in application.findall(".//intent-filter"):
        actions = [node.get(ns + "name") for node in intent.findall("action")]
        require(len(actions) == 1 and actions[0] not in filters, "Android: ambiguous intent")
        filters[actions[0]] = intent
    launcher = filters.pop("android.intent.action.MAIN")
    require(any(c.get(ns + "name") == "android.intent.category.LAUNCHER"
                for c in launcher.findall("category")), "Android: missing launcher")
    expected = {"application/octet-stream", "audio/x-syx", "application/x-gm40memory",
                "application/gm40remote"}
    for action in ("VIEW", "SEND"):
        intent = filters.pop("android.intent.action." + action)
        kinds = {d.get(ns + "mimeType") for d in intent.findall("data")} - {None}
        require(kinds == expected, f"Android: wrong {action} MIME types")
    require(DOCUMENT_CHANNEL in text(activity), "Android: missing document bridge")
    require(not filters, "Android: unexpected intent receiver")


def check_linux(root):
    linux = root / "linux"
    cmake = text(linux / "CMakeLists.txt")
    require(f'BINARY_NAME "{BINARY}"' in cmake and f'APPLICATION_ID "{BUNDLE}"' in cmake,
            "Linux: wrong executable or application ID")
    desktop = linux / "desktop"
    launcher = desktop / f"{BUNDLE}.desktop"
    require(set(desktop.glob("*.desktop")) == {launcher}, "Linux: unexpected desktop entry")
    config = configparser.ConfigParser(interpolation=None)
    config.read_string(text(launcher))
    entry = config["Desktop Entry"]
    require(entry["Name"] == NAME and entry["Icon"] == BUNDLE and
            entry["Exec"] == BINARY + " %F", "Linux: launcher identity or arguments")
    icon(desktop / f"{BUNDLE}.png", 512, "web")
    runner = text(linux / "runner/my_application.cc")
    require(f'"{NAME}"' in runner, "Linux: wrong window title")
    require("G_APPLICATION_HANDLES_OPEN" in runner and DOCUMENT_CHANNEL in runner,
            "Linux: missing document receiver")
    mime = desktop / f"{BUNDLE}.xml"
    require(set(desktop.glob("*.xml")) == {mime}, "Linux: unexpected MIME registration")
    entries = ET.parse(mime).findall("{*}mime-type")
    types = {"application/x-gm40memory", "application/x-openmeister40-sysex"}
    require(set(entry["MimeType"].strip(";").split(";")) == types ==
            {node.get("type") for node in entries}, "Linux: wrong MIME types")
    globs = {g.get("pattern") for m in entries for g in m.findall("{*}glob")}
    aliases = [(node.get("type"), alias.get("type"))
               for node in entries for alias in node.findall("{*}alias")]
    require(aliases == [("application/x-gm40memory", "application/gm40remote")],
            "Linux: wrong GM40 MIME alias")
    require(globs == {"*.gm40memory"}, "Linux: wrong file extensions")
    magic = [m.get("value") for node in entries for m in node.findall(".//{*}match")]
    require(magic == [r"\xF0\x00\x20\x44\x00\x10\x00\x0A\x00\x41"],
            "Linux: wrong SysEx bank signature")


def check_windows(root):
    windows = root / "windows"
    runner = windows / "runner"
    require(f'BINARY_NAME "{BINARY}"' in text(windows / "CMakeLists.txt"),
            "Windows: wrong executable")
    main = text(runner / "main.cpp")
    require(f'L"{NAME}"' in main, "Windows: wrong window title")
    ids = re.findall(r'SetCurrentProcessExplicitAppUserModelID\s*\(\s*L"([^"]+)"', main)
    require(ids == [BUNDLE], "Windows: unexpected application ID")
    resources = text(runner / "Runner.rc")
    for field, value in (("ProductName", NAME), ("InternalName", BINARY),
                         ("OriginalFilename", BINARY + ".exe")):
        require(re.search(rf'"{field}"\s*,\s*"{re.escape(value)}"', resources),
                f"Windows: wrong {field}")
    require(re.search(r'ICON\s+"resources/app_icon.ico"', resources), "Windows: launcher icon")
    icon(runner / "resources/app_icon.ico", None, "windows")
    mode = text(runner / "document_product.h")
    require(re.findall(r"^\s*#define\s+OPENMEISTER_DOCUMENT_PRODUCT\s+(\w+)", mode, re.M)
            == ["40"], "Windows: wrong document receiver mode")
    require(DOCUMENT_CHANNEL in text(runner / "document_receiver.cpp"),
            "Windows: wrong document channel")
    window = text(runner / "flutter_window.cpp")
    require(re.search(r"#if\s+OPENMEISTER_DOCUMENT_PRODUCT\s+[^#]*<DocumentReceiver>", window),
            "Windows: unguarded or missing document bridge")


def check_embed_outputs(settings):
    phases = re.findall(r"isa = PBXShellScriptBuildPhase;([^}]+)", settings)
    embed = [phase for phase in phases if "macos_assemble.sh embed" in phase]
    require(len(embed) == 1, "macos: expected one Flutter embed phase")
    paths = re.search(r"outputPaths = \((.*?)\);", embed[0], re.S)
    for name in ("App", "FlutterMacOS"):
        output = f"$(TARGET_BUILD_DIR)/$(FRAMEWORKS_FOLDER_PATH)/{name}.framework"
        require(paths and f'"{output}"' in paths.group(1),
                f"macos: missing embed output for {name}.framework")


def check_apple(root, host):
    project = root / host / "Runner.xcodeproj"
    runner = root / host / "Runner"
    mac = host == "macos"
    info = plistlib.loads((runner / "Info.plist").read_bytes())
    require(info.get("CFBundleDisplayName", info["CFBundleName"]) == NAME or
            (mac and "CFBundleDisplayName" not in info and info["CFBundleName"] == "$(PRODUCT_NAME)"),
            f"{host}: wrong display name")
    require(info["CFBundleName"] in ({NAME, "$(PRODUCT_NAME)"} if mac else {NAME}) and
            info["CFBundleIdentifier"] == "$(PRODUCT_BUNDLE_IDENTIFIER)" and
            info["CFBundleExecutable"] == "$(EXECUTABLE_NAME)", f"{host}: wrong bundle metadata")
    settings = text(project / "project.pbxproj")
    ids = re.findall(r'^\s*PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([^";]+)"?;', settings, re.M)
    app_ids = {value for value in ids if not value.endswith(".RunnerTests")}
    if mac:
        # A Dart-only rebuild replaces the embedded framework. Its output
        # must participate in Xcode's dependency graph for the outer seal.
        check_embed_outputs(settings)
        config = text(runner / "Configs/AppInfo.xcconfig")
        require(re.findall(r"^PRODUCT_NAME\s*=\s*(.+)$", config, re.M) == [NAME],
                "macos: wrong product name")
        app_ids.update(re.findall(r"^PRODUCT_BUNDLE_IDENTIFIER\s*=\s*(.+)$", config, re.M))
    require(app_ids == {BUNDLE}, f"{host}: wrong bundle ID")
    scheme = ET.parse(project / "xcshareddata/xcschemes/Runner.xcscheme")
    products = {ref.get("BuildableName") for ref in scheme.findall(".//BuildableReference")
                if ref.get("BlueprintName") == "Runner"}
    require(products == {(NAME if mac else "Runner") + ".app"}, f"{host}: wrong scheme target")
    require("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;" in settings,
            f"{host}: app icon catalog not selected")
    catalog = runner / "Assets.xcassets/AppIcon.appiconset"
    images = json.loads(text(catalog / "Contents.json"))["images"]
    sizes = set()
    for image in images:
        size = int(float(image["size"].split("x")[0]) * int(image["scale"].rstrip("x")))
        icon(catalog / image["filename"], size, host if size == 1024 else None)
        sizes.add(size)
    require(1024 in sizes, f"{host}: missing 1024px app icon")
    bridge = text(root / "apple/MemoryDocuments.swift")
    delegates = "\n".join(text(file) for file in runner.glob("*.swift"))
    require("MemoryDocuments.swift in Sources" in settings and
            "MemoryDocuments.shared.attach" in delegates, f"{host}: missing native bridge")
    require(not info.get("UTExportedTypeDeclarations"), f"{host}: unexpected exported type")
    documents = info.get("CFBundleDocumentTypes", [])
    declarations = info.get("UTImportedTypeDeclarations", [])
    uti = "com.de.synergetik.GM40Remote.gm40memory"
    require(len(documents) == len(declarations) == 1 and
            documents[0]["LSItemContentTypes"] == [uti] and
            documents[0]["CFBundleTypeRole"] == "Viewer" and
            documents[0]["LSHandlerRank"] == "Alternate" and
            declarations[0]["UTTypeIdentifier"] == uti and
            declarations[0]["UTTypeConformsTo"] == ["public.data"] and
            declarations[0]["UTTypeTagSpecification"]["public.mime-type"] == "application/gm40remote" and
            declarations[0]["UTTypeTagSpecification"]["public.filename-extension"] == ["gm40memory"],
            f"{host}: wrong document registration")
    require("MemoryDocuments.shared.open" in delegates and
            '== "gm40memory"' in bridge and DOCUMENT_CHANNEL in bridge,
            f"{host}: wrong document handler")


def check(root=ROOT):
    check_entry(root)
    check_linux(root)
    check_windows(root)
    check_apple(root, "macos")
    check_apple(root, "ios")
    check_android(root)
    check_web(root)


if __name__ == "__main__":
    try:
        check()
    except (OSError, ValueError, KeyError, TypeError, ET.ParseError, plistlib.InvalidFileException,
            configparser.Error) as error:
        sys.exit(f"{NAME} product check failed: {error}")
    print(f"{NAME}: Flutter entry, Linux, Windows, macOS, iOS, Android and web source checks passed.")
