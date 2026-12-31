"""Independent, offline GM40 evidence checks. See docs/wired-evidence.md."""

import base64
import hashlib
import json
import re
import statistics
import sys
from dataclasses import dataclass
from datetime import datetime
from functools import reduce
from operator import xor
from pathlib import Path

PREFIX = bytes.fromhex("f0 00 20 44 00 10 00")
STARTUP = ["panel", "config", "bank", "bank", "panel", "bank", "config"]
SLOT_ORDER = ["config", "panel", "bank", 127, "panel", "config",
              *range(127), "bank", "panel", "config"]
STEPS = ["config", "panel", "bank1", "bank2"]


class Invalid(Exception):
    """Fixed error text only. Never echo untrusted strings or paths."""


class Incomplete(Invalid):
    pass


def require(ok, reason, error=Invalid):
    if not ok:
        raise error(reason)


def unique(pairs):
    result = dict(pairs)
    require(len(result) == len(pairs), "duplicate JSON key")
    return result


def parse(data):
    def nonfinite(_):
        raise Invalid("nonfinite number")
    return json.loads(data.decode("utf8"), object_pairs_hook=unique, parse_constant=nonfinite)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read(path, limit=8_000_000):
    require(not path.is_symlink() and path.is_file(), "expected regular file")
    require(path.stat().st_size <= limit, "file too large")
    return path.read_bytes()


def listing(folder):
    require(not folder.is_symlink() and folder.is_dir(), "expected directory")
    return {item.name for item in folder.iterdir()}


def inventory(folder, names, sidecars):
    """Read each covered file once. Never resolve a name from the manifest."""
    entries = listing(folder)
    require(names | {"SHA256SUMS"} <= entries, "missing evidence", Incomplete)
    require(entries <= names | sidecars | {"SHA256SUMS"}, "unexpected file")
    manifest = {}
    for line in read(folder / "SHA256SUMS", 4096).decode("ascii").splitlines():
        sha, sep, name = line.partition("  ")
        require(sep and name in names and name not in manifest, "manifest entry")
        manifest[name] = sha
    require(manifest.keys() == names, "manifest coverage")
    files = {name: read(folder / name) for name in names}
    require(all(digest(data) == manifest[k] for k, data in files.items()),
            "manifest checksum")
    return files


def number(value):
    require(type(value) is int and value >= 0, "invalid counter or time")
    return value


def parameter_ids(values):
    require(type(values) is list and all(number(x) < 128 for x in values)
            and len(set(values)) == len(values), "parameter list")
    return values


def wire(values):
    require(type(values) is list and len(values) <= 4108 and
            all(type(x) is int and 0 <= x <= 255 for x in values), "invalid bytes")
    return bytes(values)


def decode(raw, kind, *, request=False):
    """Return data only, excluding the preset address and checksum."""
    require(12 <= len(raw) <= 4108 and raw.startswith(PREFIX) and
            raw[7] == (9 if request else 10) and raw[8] == 0 and
            raw[-1] == 247 and max(raw[1:-1]) < 128, "frame envelope")
    require(reduce(xor, raw[:-1]) & 127 == 0, "frame XOR")
    data = raw[10:-2]
    if kind == "config":
        command = 0x10 if request else 0x50
        require(len(data) in ((0,) if request else (2, 4)), "config length")
    elif kind == "bank":
        command = 1 if request else 0x41
        require(len(data) == (0 if request else 4096), "bank length")
    elif kind == "parameter":
        command = 4
        require(not request and len(data) == 3 and data[1] <= 1, "parameter")
    else:
        command = 0 if request else 0x40
        require(len(data) == (3 if request else 35), "preset length")
        if kind == "panel":
            require(data[:2] == b"\x7f\x7f" and (not request or data[2] == 0),
                    "panel address")
        else:
            require(data[:3] == bytes([0, 0, kind]), "slot order or address")
        data = data[3:]
    require(raw[9] == command, "command")
    if not request and kind not in ("config", "parameter"):
        for start in range(0, len(data), 32):
            require(max(data[start:start + 26:2]) <= 1 and data[start + 31] < 80,
                    "invalid preset field")
    return data


@dataclass
class Evidence:
    summary: dict
    target: dict
    bank: bytes
    panel: bytes
    config: bytes
    start: str = ""
    last_pair: bytes = b""


def report(data, keys):
    row = parse(data)
    require(row.get("complete", True) is True, "reported incomplete", Incomplete)
    require(not {"failure", "error", "errors"} & row.keys(),
            "reported failure", Incomplete)
    if "startUtc" in row:
        require(re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,6})?Z",
                             row["startUtc"]), "UTC timestamp")
        datetime.fromisoformat(row["startUtc"][:-1])
    require(row.keys() == set(keys.split()) | {"target", "revision"}, "report schema")
    require(row["target"].keys() == {"--input", "--output", "--input-id", "--output-id"}
            and all(type(x) is str and x for x in row["target"].values()),
            "expected wired route")
    return row


def standard(folder):
    """Accept only four paired exchanges with no additional traffic."""
    names = {k + suffix for k in STEPS for suffix in (".syx", "-request.syx")}
    files = inventory(folder, names | {"report.json"}, set())
    row = report(files.pop("report.json"),
                 "version startUtc runtime timeoutMs complete identicalBanks "
                 "steps sha256 events durationUs")
    require(number(row["version"]) == 1 and number(row["timeoutMs"]) > 0, "version or timeout")
    require(row["sha256"] == {k: digest(v) for k, v in files.items()}, "internal hashes")
    require(row["complete"] is True and row["identicalBanks"] is True and
            row["steps"] == dict.fromkeys(STEPS, "received") and len(row["events"]) == 8,
            "incomplete read sequence", Incomplete)
    end = 0
    delays = []
    for i, step in enumerate(STEPS):
        sent, got = row["events"][2*i:2*i + 2]
        fields = {"elapsedUs", "file", "kind", "step"}
        require(sent.keys() == fields and got.keys() == fields | {"sinceRequestUs"},
                "event schema")
        start, finish = number(sent["elapsedUs"]), number(got["elapsedUs"])
        require(end <= start < finish <= number(row["durationUs"]) and
                number(got["sinceRequestUs"]) == finish - start, "read timeline")
        end = finish
        delays.append(finish - start)
        for event, verb, suffix in ((sent, "request", "-request.syx"), (got, "reply", ".syx")):
            require(event["step"] == step and event["kind"] == verb and
                    event["file"] == step + suffix, "event pairing")
            decode(files[step + suffix], "bank" if i >= 2 else step, request=event is sent)
    require(files["bank1.syx"] == files["bank2.syx"], "repeated banks differ")
    return Evidence({"format": "probe", "replyUs": delays}, row["target"],
                    files["bank1.syx"], files["panel.syx"], files["config.syx"], row["startUtc"])


def slots(folder):
    """Require each request, addressed reply and all three status checks."""
    files = inventory(folder, {"before.syx", "after.syx", "slots.json"}, set())
    row = report(files["slots.json"], "startUtc events matched complete")
    require(row["complete"] is True and number(row["matched"]) == 128 and
            len(row["events"]) == len(SLOT_ORDER), "incomplete sweep", Incomplete)
    bank = decode(files["before.syx"], "bank")
    require(files["before.syx"] == files["after.syx"], "bank changed")
    repeated, delays, end = {}, [], 0
    for event, kind in zip(row["events"], SLOT_ORDER):
        require(event.keys() == {"request", "reply", "sentUs", "elapsedUs"}, "slot event")
        start, elapsed = number(event["sentUs"]), number(event["elapsedUs"])
        require(start >= end and elapsed > 0, "overlapping or empty exchange")
        end = start + elapsed
        decode(wire(event["request"]), kind, request=True)
        raw = wire(event["reply"])
        data = decode(raw, kind)
        if isinstance(kind, int):
            require(data == bank[kind*32:kind*32+32], "record differs from bank")
            delays.append(elapsed)
        else:
            require(repeated.setdefault(kind, raw) == raw, "status changed during sweep")
    require(repeated["bank"] == files["before.syx"], "saved bank differs")
    return Evidence({"format": "slots", "matched": len(delays),
                     "replyUsMinMedianMax": [min(delays), statistics.median(delays), max(delays)]},
                    row["target"], repeated["bank"], repeated["panel"], repeated["config"], row["startUtc"])


def memories(folder, bank):
    """The probe manifest excludes the catalog. Validate its own envelopes."""
    entries = listing(folder)
    keys = {k for k in entries if re.fullmatch(r"[0-9]+\.gh", k)}
    require(len(keys) == 2 and entries == keys | {"active", ".records.lock"}, "catalog inventory")
    require(not read(folder / ".records.lock", 1) and
            read(folder / "active", 100).decode("ascii") in keys, "catalog metadata")
    backups = 0
    for key in keys:
        sha, _, payload = read(folder / key).partition(b"\n")
        require(sha == digest(payload).encode(), "memory checksum")
        item = parse(payload)
        require(number(item["version"]) == 1 and type(item["backup"]) is bool and
                base64.b64decode(item["library"], validate=True), "catalog entry")
        if item["backup"]:
            backups += 1
            require(base64.b64decode(item["sysex"], validate=True) == bank,
                    "catalog backup differs")
        else:
            require("sysex" not in item, "unexpected dump")
    require(backups == 1, "backup count")


def workstation(folder):
    """Check the sealed startup sequence and passive Reverb experiment."""
    entries = listing(folder)
    names = {"messages.jsonl", "report.json", "backup.syx"}
    images = entries & {"connected.png", "final.png"}
    files = inventory(folder, names | images, {"STOP", "memories"})
    require("memories" in entries, "missing local catalog", Incomplete)
    if "STOP" in entries:
        require(not read(folder / "STOP", 1), "unexpected stop marker")
    keys = "reads messages changes banks durationUs"
    versioned = "version" in parse(files["report.json"])
    if versioned:
        keys += " version startUtc complete monitorUs passiveUs opens faceplate"
    row = report(files["report.json"], keys)
    if versioned:
        require(number(row["version"]) == 2, "workstation version")
        split = row["target"]["--input-id"] != row["target"]["--output-id"]
        require(number(row["opens"]) == (4 if split else 2), "route open count")
        require(row["faceplate"] is bool(images), "faceplate inventory")
        transition = number(row["passiveUs"])
        duration = number(row["durationUs"])
        monitor = number(row["monitorUs"])
        require(transition <= duration and monitor <= 1_800_000_000 and
                ("STOP" in entries or duration - transition >= monitor), "monitor interval")
    require(row["reads"] == STARTUP, "startup sequence")
    bank = files["backup.syx"]
    decode(bank, "bank")
    require(row["banks"] == [digest(bank)] * 3, "reported bank hashes")
    memories(folder / "memories", bank)
    lines = files["messages.jsonl"].splitlines()
    require(len(lines) == number(row["messages"]) and 7 <= len(lines) < 20000,
            "truncated or incomplete messages", Incomplete)
    repeated, last, previous, count = {}, b"", -1, 0
    for i, line in enumerate(lines):
        event = parse(line)
        require(event.keys() == {"us", "bytes", "changed", "passive", "panel"}, "event schema")
        now = number(event["us"])
        require(previous <= now <= number(row["durationUs"]), "message timeline")
        previous = now
        raw = wire(event["bytes"])
        passive = i >= len(STARTUP)
        if versioned:
            require(now >= transition if passive else now <= transition, "passive transition")
        require(event["passive"] is passive and event["panel"] is True, "monitor state")
        kind = "parameter" if passive else STARTUP[i]
        data = decode(raw, kind)
        delta = parameter_ids(event["changed"])
        if not passive:
            require(repeated.setdefault(kind, raw) == raw, "reconnect mismatch")
            if i == 0:
                last = data[14:16]
            else:
                require(not delta, "unexpected startup change")
        else:
            require(data[0] == 29, "outside Reverb evidence profile", Incomplete)
            changed = last != data[1:]
            require(delta == ([29] if changed else []), "parameter delta")
            count += changed
            last = data[1:]
    require(parameter_ids(row["changes"]) == ([29] if count else []), "summary delta")
    require(repeated["bank"] == bank, "wire backup mismatch")
    require("final.png" not in images or ("connected.png" in images and count),
            "unexpected final image")
    require(not images or not count or "final.png" in images, "missing final image", Incomplete)
    return Evidence({"format": "workstation", "passiveReports": len(lines)-7,
                     "parameter29Changes": count, "duplicates": len(lines)-7-count,
                     "imagesHashed": len(images), "completion": "reported" if versioned else "not recorded"},
                    row["target"], bank, repeated["panel"], repeated["config"], row.get("startUtc", ""), last)


def verify(paths):
    """Return redacted summaries for a single capture or a four-part series."""
    if len(paths) == 1:
        files = listing(paths[0])
        if "slots.json" in files:
            check = slots
        elif "messages.jsonl" in files:
            check = workstation
        else:
            check = standard
        return check(paths[0]).summary
    require(len(paths) == 4, "expected one folder or BEFORE SLOTS WORKSTATION AFTER")
    a, sweep, monitor, b = [check(p) for check, p in zip(
        (standard, slots, workstation, standard), paths)]
    starts = [datetime.fromisoformat(e.start[:-1]) for e in (a, sweep, monitor, b) if e.start]
    require(starts == sorted(starts), "capture timestamp order")
    for evidence in (sweep, monitor, b):
        require(a.target == evidence.target, "different route metadata")
        require(a.bank == evidence.bank, "stored bank mismatch across captures")
    require(a.panel == sweep.panel == monitor.panel and
            a.config == sweep.config == monitor.config, "startup differs from baseline")
    require(monitor.summary["parameter29Changes"] > 0, "no observed change", Incomplete)
    # The panel payload starts with its 3-byte address. Offset 14 is the
    # high byte of the eighth continuous pair in the 32-byte record.
    expected = bytearray(a.panel[10:-2])
    expected[3 + 14:3 + 16] = monitor.last_pair
    require(b.panel[10:-2] == expected, "last value or unrelated panel field differs")
    require(len(a.config) == len(b.config) == 16 and a.config[10:13] == b.config[10:13]
            and a.config[13] ^ b.config[13] == 2, "configuration delta")
    return {"captures": [x.summary for x in (a, sweep, monitor, b)],
            "sameStoredBank": True, "lastPairMatchesPanel": True, "configByte3Xor": 2}


def main(args):
    try:
        print(json.dumps(verify([Path(p) for p in args]), indent=2))
        return 0
    except Invalid as error:
        print(str(error), file=sys.stderr)
        return 2 if isinstance(error, Incomplete) else 1
    except (OSError, ValueError, TypeError, KeyError, IndexError, AttributeError, RecursionError, OverflowError):
        print("Unreadable or malformed evidence", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
