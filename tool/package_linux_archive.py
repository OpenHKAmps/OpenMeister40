"""Build a portable tarball from the pinned release bundle, with normalized modes."""

import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path
import sys
import tarfile

from app_version import read_version
from check_product import BINARY, BUNDLE, ROOT, require

MACHINES = {"arm64": 183, "x86_64": 62}
LIBRARIES = {
    "lib/libapp.so",
    "lib/libfile_selector_linux_plugin.so",
    "lib/libflutter_linux_gtk.so",
    "lib/liburl_launcher_linux_plugin.so",
}
ASSETS = {
    "AssetManifest.bin",
    "FontManifest.json",
    "NativeAssetsManifest.json",
    "NOTICES.Z",
    "docs/capture-notice.txt",
    "fonts/MaterialIcons-Regular.otf",
    "lib/storage/LICENSE",
    "packages/material_ui/shaders/ink_sparkle.frag",
    "shaders/ink_sparkle.frag",
    "shaders/stretch_effect.frag",
    "version.json",
}
METADATA = {
    f"share/applications/{BUNDLE}.desktop": ROOT / f"linux/desktop/{BUNDLE}.desktop",
    f"share/icons/hicolor/512x512/apps/{BUNDLE}.png": ROOT / f"linux/desktop/{BUNDLE}.png",
    f"share/mime/packages/{BUNDLE}.xml": ROOT / f"linux/desktop/{BUNDLE}.xml",
}
EXTRAS = {
    "README.md": ROOT / "docs/linux-readme.md",
    "LICENSE": ROOT / "LICENSE",
    "notices/storage-LICENSE": ROOT / "lib/storage/LICENSE",
    "notices/capture-notice.txt": ROOT / "docs/capture-notice.txt",
}


def validate_version(bundle):
    """Require the Flutter package, numeric version and string build number."""
    expected = read_version()
    info = json.loads((bundle / "data/flutter_assets/version.json").read_bytes())
    expected.check_flutter(info)
    return expected


def inspect_bundle(bundle, arch, *, distribution=False):
    """Return the reviewed file inventory without creating a package."""
    paths, _ = _inspect_bundle(bundle, arch, distribution=distribution)
    return paths


def _inspect_bundle(bundle, arch, *, distribution):
    """Fail on unreviewed additions and missing content, including stale product files."""
    paths = {}
    for path in bundle.rglob("*"):
        require(not path.is_symlink(), f"Unexpected symbolic link: {path}")
        if path.is_dir():
            continue
        require(path.is_file(), f"Unexpected file type: {path}")
        paths[path.relative_to(bundle).as_posix()] = path
    assets = "data/flutter_assets/"
    expected = {BINARY, "data/icudtl.dat", *LIBRARIES, *METADATA, *(assets + key for key in ASSETS)}
    require(set(paths) == expected, f"Unreviewed or missing files: {sorted(set(paths) ^ expected)}")
    for key in [BINARY, *LIBRARIES]:
        with paths[key].open("rb") as stream:
            header = stream.read(20)
        require(header[:6] == b"\x7fELF\x02\x01" and
                int.from_bytes(header[18:20], "little") == MACHINES[arch],
                f"Expected {arch} ELF64 in {key}")
    for key, source in METADATA.items():
        require(paths[key].read_bytes() == source.read_bytes(), f"Wrong desktop metadata: {key}")
    for key in ("lib/storage/LICENSE", "docs/capture-notice.txt"):
        require(paths[assets + key].read_bytes() == (ROOT / key).read_bytes(),
                f"Missing attribution in {key}")
    notices = gzip.decompress(paths[assets + "NOTICES.Z"].read_bytes()).decode()
    require(notices.count((ROOT / "LICENSE").read_text().strip()) == 1,
            "Missing or duplicated project license")
    version = validate_version(bundle)
    if distribution:
        from release_check import verify_release

        verify_release("linux", bundle)
    return paths | EXTRAS, version


def archive(bundle, arch, destination, *, distribution=False):
    """Only link a new output into place after verifying every archived byte."""
    import tempfile

    paths, version = _inspect_bundle(bundle, arch, distribution=distribution)
    stem = f"OpenMeister40-{version.display}-Linux-{arch}"
    destination.mkdir(exist_ok=True, parents=True)
    output = destination / f"{stem}.tar.gz"
    with tempfile.TemporaryDirectory(dir=destination) as directory:
        temp = Path(directory) / "bundle.tar.gz"
        with temp.open("xb") as raw, gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as gz:
            with tarfile.open(mode="w|", fileobj=gz, format=tarfile.USTAR_FORMAT) as target:
                for key, path in sorted(paths.items()):
                    data = path.read_bytes()
                    file = tarfile.TarInfo(f"{stem}/{key}")
                    file.size = len(data)
                    file.mode = 0o755 if key == BINARY else 0o644
                    target.addfile(file, io.BytesIO(data))
        with tarfile.open(temp, "r:gz") as package:
            require(package.getnames() == [f"{stem}/{key}" for key in sorted(paths)], "Bad inventory")
            for item in package:
                key = item.name.split("/", 1)[1]
                require(item.isreg() and package.extractfile(item).read() == paths[key].read_bytes(),
                        f"Content changed while archiving: {key}")
        output.hardlink_to(temp)
    print(f"{hashlib.sha256(output.read_bytes()).hexdigest()}  {output.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("arch", choices=MACHINES)
    parser.add_argument("--distribution", action="store_true",
                        help="also require release verification before packaging")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("destination", type=Path, nargs="?")
    mode.add_argument("--check-only", action="store_true", help="validate without archiving")
    options = parser.parse_args()
    try:
        if options.check_only:
            inspect_bundle(options.bundle, options.arch, distribution=options.distribution)
        else:
            archive(options.bundle, options.arch, options.destination,
                    distribution=options.distribution)
    except (KeyError, OSError, ValueError, tarfile.TarError) as error:
        sys.exit(f"Package rejected: {error}")
