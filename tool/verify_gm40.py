"""Compare pinned official libraries with OpenMeister's re-exported archives."""

import argparse
import hashlib
import pathlib
import plistlib
import subprocess
import tempfile
import urllib.request

from check_research import evidence_root

ROOT = pathlib.Path(__file__).resolve().parent.parent
PRIVATE = evidence_root(ROOT) / "libraries"


def read_source(digest, url, download):
    path = PRIVATE / url.rsplit("/", 1)[-1]
    if not path.exists() and download:
        with urllib.request.urlopen(url, timeout=30) as response:
            data = response.read(3 * 1024 * 1024)
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(f"Source changed at {url}")
        # Never overwrite an original, even during concurrent invocations.
        with path.open("xb") as output:
            output.write(data)
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f"Unrecognized source file {path}")
    return path


def expanded(path):
    # Only run on pinned originals and their freshly generated re-exports.
    archive = plistlib.loads(path.read_bytes())
    objects = archive.pop("$objects")

    def resolve(value):
        if isinstance(value, plistlib.UID):
            return resolve(objects[value.data])
        if isinstance(value, list):
            return [resolve(item) for item in value]
        if isinstance(value, dict):
            return {key: resolve(item) for key, item in value.items()}
        # Distinguish booleans, integer and floating representations.
        return type(value), value

    return resolve(archive)


def audit_precision(sources):
    """Report values that would change if forced through a hardware preset."""
    named = 0
    off_grid = []
    for source in sources:
        archive = plistlib.loads(source.read_bytes())
        objects = archive["$objects"]
        root = objects[archive["$top"]["root"].data]
        rows = objects[root["presets"].data]["NS.objects"]
        for slot, uid in enumerate(rows):
            fields = objects[uid.data]
            if fields["name"].data == 0:
                continue
            named += 1
            for key, value in fields.items():
                if not isinstance(value, float):
                    continue
                if key == "delayTime":
                    step = (value - 51) * 255 / 1309
                else:
                    step = value * (63 if key == "modRate" else 255) / 100
                # Allow rounding to float32, even at the end of the scale.
                if abs(round(step) - step) > 0.00002:
                    off_grid.append(f"{source.name} slot {slot + 1}")
                    break
    print(f"{named} named slots, {len(off_grid)} off-grid", flush=True)
    for label in off_grid:
        print(f"  {label}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--download", action="store_true", help="Fetch missing originals")
    parser.add_argument("--swift", action="store_true", help="Also check Foundation decoding")
    args = parser.parse_args()
    PRIVATE.mkdir(parents=True, exist_ok=True)
    lines = (ROOT / "tool/gm40_sources.txt").read_text().splitlines()
    sources = [read_source(*line.split(), args.download) for line in lines]
    audit_precision(sources)
    with tempfile.TemporaryDirectory(dir=PRIVATE) as temporary:
        if args.swift:
            # Test the reverse direction too. Include nil and empty metadata,
            # non-ASCII text, shared references and non-grid binary64 values.
            fixture = pathlib.Path(temporary) / "synthetic.gm40memory"
            subprocess.run(
                ["swift", "tool/synthetic_gm40.swift", fixture], cwd=ROOT, check=True
            )
            sources.append(fixture)
        output = pathlib.Path(temporary) / "exports"
        output.mkdir()
        subprocess.run(
            ["dart", "tool/roundtrip_gm40.dart", output, *sources], cwd=ROOT, check=True
        )
        exports = [pathlib.Path(output) / source.name for source in sources]
        for source, export in zip(sources, exports):
            if expanded(source) != expanded(export):
                raise ValueError(f"Field mismatch in {source}")
        print(f"Matched {len(sources)} archive graphs", flush=True)
        if args.swift:
            subprocess.run(
                ["swift", "tool/check_gm40.swift", *exports], cwd=ROOT, check=True
            )


if __name__ == "__main__":
    main()
