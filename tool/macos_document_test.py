"""Exercise synthetic Finder imports in a throwaway sandbox on macOS.

This opt-in launch test signs a temporary test copy using a random app ID.
It does not exercise the production signature or access production libraries.
"""

import argparse
import base64
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import tempfile
import time
import uuid

from check_macos import check_app
from check_product import BUNDLE, NAME, ROOT, require


def run(*args):
    subprocess.run(args, check=True, timeout=60)


def wait_for(check, label):
    deadline = time.monotonic() + 20
    while not check():
        if time.monotonic() >= deadline:
            raise TimeoutError(label)
        time.sleep(0.1)


def processes(executable):
    """Only identify processes running the exact temporary test executable."""
    table = subprocess.check_output(["/bin/ps", "-A", "-o", "pid=,comm="], text=True)
    matches = []
    for line in table.splitlines():
        fields = line.split(maxsplit=1)
        if len(fields) == 2 and fields[1].endswith(f"/Contents/MacOS/{NAME}"):
            if Path(fields[1]).resolve() == executable:
                matches.append(int(fields[0]))
    return matches


@contextmanager
def isolated_app(source, work):
    identifier = f"{BUNDLE}.test{uuid.uuid4().hex}"
    container = Path.home() / "Library/Containers" / identifier
    require(not container.exists() and not container.is_symlink(), "Unexpected existing test profile")
    app = work / "OpenMeister QA.app"
    executable = app / "Contents/MacOS" / NAME
    run("ditto", "--norsrc", "--noextattr", "--noqtn", source, app)
    metadata = app / "Contents/Info.plist"
    info = plistlib.loads(metadata.read_bytes())
    info["CFBundleIdentifier"] = identifier
    # The test must never become the preferred handler for real memories.
    info["CFBundleDocumentTypes"][0]["LSHandlerRank"] = "None"
    metadata.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
    run("codesign", "--force", "--sign", "-", "--entitlements",
        ROOT / "macos/Runner/Release.entitlements", app)
    run("codesign", "--strict", "--verify", "--deep", app)
    try:
        yield app, executable, container / "Data/Library/Application Support" / identifier / "memories"
    finally:
        for pid in processes(executable):
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        wait_for(lambda: not processes(executable), "Test process did not exit")
        if container.is_dir() and not container.is_symlink():
            shutil.rmtree(container)


def records(folder):
    return {file.name: hashlib.sha256(file.read_bytes()).hexdigest()
            for file in folder.glob("*.gh") if file.stat().st_size}


def exercise(source):
    check_app(source)
    with tempfile.TemporaryDirectory() as temporary:
        work = Path(temporary).resolve()
        memory = work / "Synthetic memory.gm40memory"
        run("swift", ROOT / "tool/synthetic_gm40.swift", memory)
        with isolated_app(source, work) as (app, binary, folder):
            run("open", "-g", "-a", app, memory)
            wait_for(lambda: len(records(folder)) == 2, "Cold import")
            original = processes(binary)
            require(len(original) == 1, "Expected a single primary")
            active = (folder / "active").read_bytes()
            first = records(folder)
            for count, flags in [(3, []), (4, ["-n"])]:
                run("open", "-g", *flags, "-a", app, memory)
                wait_for(lambda: len(records(folder)) == count and processes(binary) == original,
                         "Warm or forced-open handoff")
            after = records(folder)
            require(first.items() <= after.items(), "Open changed an existing record")
            require((folder / "active").read_bytes() == active, "Open changed active library")
            names = []
            baseline = None
            for file in folder.glob("*.gh"):
                if file.name.encode() == active:
                    continue
                record = json.loads(file.read_text().split("\n", 1)[1])
                data = plistlib.loads(base64.b64decode(record["library"]))
                objects = data["$objects"]
                library = objects[data["$top"]["root"].data]
                title = library["name"].data
                names.append(objects[title])
                # Finder imports get distinct titles. Compare every other
                # field, including all 128 presets and their original names.
                objects[title] = "Écho 🎸"
                if baseline is None:
                    baseline = data
                    slots = objects[library["presets"].data]["NS.objects"]
                    require(len(slots) == 128, "Incomplete synthetic bank")
                require(data == baseline, "Imports differed beyond the library title")
            require(sorted(names) == ["Écho 🎸", "Écho 🎸 (1)", "Écho 🎸 (2)"],
                    "Expected three numbered imports and the original active library")
    print("Cold, warm and forced-open delivery preserved one process, active library and 128 slots.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    exercise(parser.parse_args().bundle)
