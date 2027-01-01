"""Build a Linux type-2 AppImage offline from a verified Flutter release bundle.

Requires Python 3, binutils, squashfs-tools and the pinned runtime with LICENSE,
MaterialIcons_LICENSE.txt and MaterialIcons_NOTICE.txt alongside it.
GTK, OpenGL and ALSA remain host dependencies.
Run with -B. A clean tagged checkout can supply tool/ via PYTHONPATH to a
builder stored outside the checkout. --distribution always checks that source.
For distribution, extract APPIMAGE-NOTICES.txt from the accompanying
AppImage-runtime-fedfad5-source.tar.gz into the runtime directory unchanged.
"""

import argparse
import hashlib
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile

from check_product import BINARY, BUNDLE, require
from linux_deb_dependencies import libraries
from package_linux_archive import EXTRAS, MACHINES, METADATA, _inspect_bundle

# https://github.com/AppImage/type2-runtime/releases/tag/continuous is mutable.
# Pin release 417724209, GitHub asset IDs 657374641 and 657373827 respectively.
REVISION = "fedfad51acc2860b2916a1eef32ba4a500ff31ef"
RUNTIMES = {
    "x86_64": "617aa77314d57c8b8e4fae9c3f0b35af7b30d5529cb69e98f64f92510ed98a46",
    "arm64": "9a72a744d221576c9347ec074243acc5c3c7568896b12714e0e82e9f0bf47900",
}
# https://raw.githubusercontent.com/AppImage/type2-runtime/<revision>/LICENSE
LICENSE_SHA256 = "aa154fc9070614bbe7921f89db11efd1dba7a1f3a41685958110e2230f9c0ca1"
FONT_SHA256 = "be698262aecd042c0de6f886cc0af622f8def446462026992cc530275d8a9e74"
NOTICES_SHA256 = "a2ad03c97f91d94bb53c8803bce2c4d056678e76cd8484ceeb724153e1935a6b"
DOCS = f"usr/share/doc/{BINARY}"
RUNNER = f"usr/bin/{BINARY}"
# The runtime supplies APPDIR. The fallback also supports manual extraction.
# Do not cd into the mount: relative paths in the incoming argv belong to the caller.
APPRUN = b"""#!/bin/sh
set -eu
root=${APPDIR:-$(CDPATH= cd -P -- "$(dirname -- "$0")" && pwd)}
export XDG_DATA_DIRS="$root/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
exec "$root/""" + RUNNER.encode() + b'" "$@"\n'


def read_runtime(path):
    """Verify bytes before using either component. Never run the runtime."""
    data = path.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    arch = next((a for a, sha in RUNTIMES.items() if sha == digest), None)
    require(arch, "Unrecognized type-2 runtime SHA-256")
    require(data[:7] == b"\x7fELF\x02\x01\x01" and data[8:11] == b"AI\x02"
            and int.from_bytes(data[18:20], "little") == MACHINES[arch],
            "Wrong AppImage runtime architecture or type")
    license_data = path.with_name("LICENSE").read_bytes()
    require(hashlib.sha256(license_data).hexdigest() == LICENSE_SHA256,
            "Expected pinned AppImage runtime LICENSE next to runtime")
    return arch, data, license_data


def inspect(bundle, runtime, *, distribution=False):
    """Reuse the tarball inventory and the Debian runner's static checks."""
    arch, data, license_data = read_runtime(runtime)
    paths, version = _inspect_bundle(bundle, arch, distribution=distribution)
    runner = paths[BINARY]
    require(runner.stat().st_mode & 0o111, "Runner has no executable bit")
    try:
        libraries(bundle, "amd64" if arch == "x86_64" else "arm64")
    except SystemExit as error:
        raise ValueError(str(error)) from error
    headers = subprocess.check_output(["readelf", "-lW", runner], env=environment())
    require(b"INTERP" in headers, "Expected a dynamically linked executable")
    files = {"AppRun": APPRUN, f"{DOCS}/notices/AppImage-LICENSE": license_data}
    # Flutter does not consistently include this font's attribution in NOTICES.Z.
    font = runtime.with_name("MaterialIcons_LICENSE.txt").read_bytes()
    notice = runtime.with_name("MaterialIcons_NOTICE.txt").read_bytes()
    require(hashlib.sha256(font).hexdigest() == FONT_SHA256, "Wrong Material Icons license")
    require(notice.decode("utf-8").strip(), "Empty Material Icons attribution")
    files[f"{DOCS}/notices/MaterialIcons_LICENSE.txt"] = font
    files[f"{DOCS}/notices/MaterialIcons_NOTICE.txt"] = notice
    if distribution:
        notices = runtime.with_name("APPIMAGE-NOTICES.txt").read_bytes()
        require(hashlib.sha256(notices).hexdigest() == NOTICES_SHA256,
                "Expected APPIMAGE-NOTICES.txt from AppImage-runtime-fedfad5-source.tar.gz")
        files[f"{DOCS}/notices/APPIMAGE-NOTICES.txt"] = notices
    files[f"{DOCS}/notices/AppImage-source.txt"] = (
        f"https://github.com/AppImage/type2-runtime/tree/{REVISION}\n"
        f"SHA-256 {RUNTIMES[arch]}\n"
    ).encode()
    for key, path in paths.items():
        if key == "README.md":  # Instructions for the unpacked tarball only.
            continue
        parent = DOCS if key in EXTRAS else "usr" if key in METADATA else "usr/bin"
        files[f"{parent}/{key}"] = path.read_bytes()
    files[f"{BUNDLE}.desktop"] = files[f"usr/share/applications/{BUNDLE}.desktop"]
    files[f"{BUNDLE}.png"] = files[".DirIcon"] = files[
        f"usr/share/icons/hicolor/512x512/apps/{BUNDLE}.png"]
    product = BINARY.replace("openmeister", "OpenMeister")
    return f"{product}-{version.display}-Linux-{arch}.AppImage", data, files


def environment():
    # squashfs-tools rejects SOURCE_DATE_EPOCH together with explicit times.
    env = dict(os.environ, LC_ALL="C", TZ="UTC")
    env.pop("SOURCE_DATE_EPOCH", None)
    return env


def mode(name):
    return 0o755 if name in ("AppRun", RUNNER) else 0o644


def stage(root, files):
    root.mkdir()
    for name, content in sorted(files.items()):
        target = root / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
        target.chmod(mode(name))
    root.chmod(0o755)
    for path in root.rglob("*"):
        if path.is_dir():
            path.chmod(0o755)


def verify(root, files):
    """Check exact inventory, types, mode and contents after extraction."""
    directories = {p.as_posix() for name in files for p in Path(name).parents}
    for path in [root, *root.rglob("*")]:
        name = path.relative_to(root).as_posix()
        actual = path.lstat().st_mode
        if name in directories:
            require(stat.S_ISDIR(actual) and stat.S_IMODE(actual) == 0o755,
                    f"Unexpected directory type or mode: {name}")
        else:
            require(name in files and stat.S_ISREG(actual)
                    and stat.S_IMODE(actual) == mode(name)
                    and path.read_bytes() == files[name], f"Bad AppImage file: {name}")
    require(all((root / name).is_file() for name in files), "Incomplete AppImage")


def build(bundle, runtime, destination=None, *, distribution=False):
    name, data, files = inspect(bundle, runtime, distribution=distribution)
    if destination is None:
        return None
    require(not destination.resolve().is_relative_to(bundle.resolve()),
            "Output directory must be outside the bundle")
    destination.mkdir(parents=True, exist_ok=True)
    output = destination / name
    require(not os.path.lexists(output), f"Refusing to overwrite {output}")
    with tempfile.TemporaryDirectory(dir=destination) as folder:
        work = Path(folder).resolve()
        appdir, fs = work / "AppDir", work / "payload"
        stage(appdir, files)
        subprocess.run(["mksquashfs", appdir, fs, "-noappend", "-all-root",
                        "-no-xattrs", "-comp", "zstd", "-processors", "1",
                        "-mkfs-time", "0", "-all-time", "0", "-no-progress", "-quiet"],
                       check=True, env=environment())
        payload = fs.read_bytes()
        require(payload.startswith(b"hsqs"), "Missing SquashFS superblock")
        temp = work / "image"
        with temp.open("xb") as stream:
            stream.write(data)
            stream.write(payload)
        temp.chmod(0o755)
        with temp.open("rb") as stream:
            require(stream.read(len(data)) == data and stream.read() == payload
                    and stat.S_IMODE(temp.stat().st_mode) == 0o755, "Bad image assembly")
        extracted = work / "extracted"
        subprocess.run(["unsquashfs", "-no-progress", "-quiet", "-processors", "1",
                        "-d", extracted, fs], check=True, env=environment())
        verify(extracted, files)
        output.hardlink_to(temp)  # Atomic publication without replacing any prior file.
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--runtime", required=True, type=Path)
    parser.add_argument("--distribution", action="store_true")
    mode_group = parser.add_mutually_exclusive_group(required=True)
    mode_group.add_argument("destination", nargs="?", type=Path)
    mode_group.add_argument("--check-only", action="store_true",
                            help="verify release bundle and pinned inputs without writing")
    args = parser.parse_args()
    try:
        result = build(args.bundle, args.runtime, args.destination, distribution=args.distribution)
        if result:
            print(f"{hashlib.sha256(result.read_bytes()).hexdigest()}  {result.name}")
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"AppImage rejected: {error}")
