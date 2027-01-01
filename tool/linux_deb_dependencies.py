"""Resolve linked libraries and the Linux MIDI plugin's ALSA runtime via shlibs."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys

from package_linux_archive import validate_version

MACHINE = {"arm64": 183, "amd64": 62}  # ELF EM_AARCH64 and EM_X86_64


def require(condition, problem):
    if not condition:
        raise SystemExit(problem)


def output(*args):
    return subprocess.check_output(args, text=True)


def libraries(bundle, arch):
    """Read ELF headers directly. Never execute an input library or runner."""
    try:
        validate_version(bundle)
    except ValueError as error:
        raise SystemExit(str(error)) from error
    lib = bundle / "lib"
    require((lib / "libapp.so").is_file(), "Missing AOT release library")
    require((lib / "libflutter_linux_gtk.so").is_file(), "Missing Flutter engine")
    needed = set()
    for binary in [bundle / "openmeister40", *sorted(lib.iterdir())]:
        # Some Flutter targets include the native asset manifest alongside DSOs.
        if binary.name == "native_assets.json":
            require("native-assets" in json.loads(binary.read_text()), "Invalid asset manifest")
            continue
        with binary.open("rb") as stream:
            header = stream.read(20)
        require(
            header[:6] == b"\x7fELF\x02\x01"
            and int.from_bytes(header[18:20], "little") == MACHINE[arch],
            f"{binary.name}: expected {arch} ELF64 little endian",
        )
        dynamic = output("readelf", "-dW", binary)
        needed.update(re.findall(r"\(NEEDED\).*?\[([^]]+)\]", dynamic))
        if binary.name == "openmeister40":
            require("$ORIGIN/lib" in dynamic, "Missing bundle library search path")
            require(
                b"org.openhkamp.openmeister40\0" in binary.read_bytes(),
                "Unexpected GTK application ID",
            )
    require("libflutter_linux_gtk.so" in needed, "Unexpected native app")
    return sorted(needed.difference(p.name for p in lib.iterdir()))


def check_installed(dependency, arch):
    """Check one generated Depends entry using Debian version ordering."""
    match = re.fullmatch(r"([a-z0-9+.\-]+)(?: \(>= ([^ )]+)\))?", dependency)
    require(match, f"Unsupported dependency: {dependency}")
    package, floor = match.groups()
    result = output("dpkg-query", "-W", "-f=${db:Status-Status} ${Version}", f"{package}:{arch}")
    state, _, installed = result.partition(" ")
    require(state == "installed" and installed, f"Missing {package}:{arch}")
    if floor:
        subprocess.run(["dpkg", "--compare-versions", installed, "ge", floor], check=True)
    return package, floor, installed


def dependencies(bundle, arch, *, info=Path("/var/lib/dpkg/info")):
    # flutter_midi_command_linux opens libasound.so.2 with Dart FFI, so it
    # need not appear in DT_NEEDED. Resolve it on the same build baseline.
    needed = set(libraries(bundle, arch)) | {"libasound.so.2"}
    # Ignore installer-only udeb and foreign architecture rows.
    mapping = {}
    for path in info.glob(f"*:{arch}.shlibs"):
        for row in path.read_text().splitlines():
            fields = row.split(maxsplit=2)
            if len(fields) == 3 and fields[1].isdigit():
                name, abi, dependency = fields
                mapping.setdefault(f"{name}.so.{abi}", set()).add(dependency)
    # A GTK-ready system without GLES aborts at startup despite satisfying ldd.
    deps = {
        "libegl1",
        "libgl1",
        "libgles2",
        "shared-mime-info",
    }
    for soname in sorted(needed):
        candidates = mapping.get(soname, set())
        require(len(candidates) == 1, f"Unresolved or ambiguous library: {soname}")
        dependency = candidates.pop()
        package, floor, installed = check_installed(dependency, arch)
        if soname == "libasound.so.2":
            require(package == "libasound2t64", f"Unexpected ALSA provider: {package}")
        if not floor and soname != "libasound.so.2":
            # GCC runtime shlibs often omit versions. Prefer a conservative
            # build-environment floor to promising compatibility with older ABIs.
            dependency = f"{package} (>= {installed})"
        print(f"{soname} -> {dependency}", file=sys.stderr)
        deps.add(dependency)
    return ", ".join(sorted(deps))


def check_target(declared, resolved, arch):
    """Allow different build floors only for the same runtime providers."""
    packages = [check_installed(item, arch)[0] for item in declared.split(", ")]
    expected = [item.split()[0] for item in resolved.split(", ")]
    require(sorted(packages) == sorted(expected), "Package providers differ from target")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--target", metavar="DEPENDS", help="check on another installed system")
    args = parser.parse_args()
    architecture = output("dpkg", "--print-architecture").strip()
    require(architecture in MACHINE, f"Unsupported architecture: {architecture}")
    resolved = dependencies(args.bundle, architecture)
    if args.target is None:
        print(resolved)
    else:
        check_target(args.target, resolved, architecture)
