"""Independent synthetic fixtures. No saved captures or device APIs."""
import base64
import contextlib
import hashlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from tool import verify_wired as verifier


def encoded(obj):
    return json.dumps(obj).encode()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def frame(command, data=b"", host=False):
    message = bytearray([240, 0, 32, 68, 0, 16, 0, 9 if host else 10, 0, command])
    message.extend(data)
    check = 0
    for byte in message:
        check ^= byte
    return bytes(message + bytes([check % 128, 247]))


ROUTE = {"--input": "PRIVATE", "--input-id": "X", "--output": "PRIVATE", "--output-id": "Y"}
META = dict(target=ROUTE, revision="PRIVATE")
START = "2000-01-01T00:00:00Z"
RECORDS = [bytes(26) + bytes([slot, 126, 1, 2, 3, 4]) for slot in range(128)]
BANK = frame(65, b"".join(RECORDS))
ADDRESS = bytes([127, 127, 0])
PANEL = frame(64, ADDRESS + bytes(32))
CONFIG = frame(80, bytes(4))
REQUEST = {"config": frame(16, host=True), "bank": frame(1, host=True),
           "panel": frame(0, ADDRESS, host=True)}
REPLY = {"config": CONFIG, "panel": PANEL, "bank": BANK}


def save(folder, files):
    sums = ""
    for name, data in files.items():
        (folder / name).write_bytes(data)
        sums += f"{sha(data)}  {name}\n"
    (folder / "SHA256SUMS").write_text(sums)


def standard(folder, pair=None):
    responses = REPLY.copy()
    if pair:
        responses["panel"] = frame(64, ADDRESS + bytes(14) + pair + bytes(16))
        responses["config"] = frame(80, bytes([0, 0, 0, 2]))
    files, events = {}, []
    steps = ["config", "panel", "bank1", "bank2"]
    for i, step in enumerate(steps):
        kind = step.rstrip("12")
        name = step + "-request.syx"
        files[name] = REQUEST[kind]
        events.append(dict(step=step, kind="request", file=name, elapsedUs=100*i))
        name = step + ".syx"
        files[name] = responses[kind]
        events.append(dict(step=step, kind="reply", file=name, elapsedUs=100*i+60, sinceRequestUs=60))
    files["report.json"] = encoded(dict(
        **META, version=1, runtime={}, timeoutMs=500, complete=True, identicalBanks=True,
        durationUs=400, events=events, startUtc=START, steps=dict.fromkeys(steps, "received"),
        sha256={name: sha(data) for name, data in files.items()}))
    save(folder, files)


def sweep():
    events = []

    def exchange(request, reply):
        events.append(dict(request=list(request), reply=list(reply),
                           sentUs=len(events)*20, elapsedUs=10))

    for k in ("config", "panel", "bank"):
        exchange(REQUEST[k], REPLY[k])
    for slot in [127] + list(range(127)):
        address = bytes([0, 0, slot])
        exchange(frame(0, address, host=True), frame(64, address + RECORDS[slot]))
        if slot == 127:
            exchange(REQUEST["panel"], PANEL)
            exchange(REQUEST["config"], CONFIG)
    for k in ("bank", "panel", "config"):
        exchange(REQUEST[k], REPLY[k])
    return dict(**META, complete=True, matched=128, startUtc=START, events=events)


class Verification(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.paths = [Path(temp.name) / str(i) for i in range(4)]
        for path in self.paths:
            path.mkdir()
        self.before, self.slots, self.monitor, self.after = self.paths
        standard(self.before)
        standard(self.after, bytes([1, 5]))
        self.trace = sweep()
        self.save_slots()
        memories = self.monitor / "memories"
        memories.mkdir()
        (memories / ".records.lock").touch()
        (memories / "active").write_bytes(b"1.gh")
        for key, backup in (("1.gh", False), ("2.gh", True)):
            item = dict(version=1, backup=backup, library="YWJj")
            if backup:
                item["sysex"] = base64.b64encode(BANK).decode()
            payload = encoded(item)
            (memories / key).write_bytes(sha(payload).encode() + b"\n" + payload)
        reads = ["panel", "config", "bank", "bank", "panel", "bank", "config"]
        self.events = [dict(bytes=list(REPLY[k]), passive=False, changed=[], panel=True, us=i)
                       for i, k in enumerate(reads)]
        for data, delta in (([0, 7], [29]), ([0, 7], []), ([1, 5], [29])):
            self.events.append(dict(bytes=list(frame(4, [29] + data)), us=len(self.events),
                                    passive=True, changed=delta, panel=True))
        self.row = dict(**META, reads=reads, durationUs=100, messages=10, changes=[29],
                        banks=[sha(BANK)]*3)
        self.save_monitor()

    def save_slots(self):
        save(self.slots, {"before.syx": BANK, "after.syx": BANK, "slots.json": encoded(self.trace)})

    def save_monitor(self, images=False):
        data = {"report.json": encoded(self.row), "backup.syx": BANK,
                "messages.jsonl": b"\n".join(map(encoded, self.events))}
        if images:
            data.update({"connected.png": b"image A", "final.png": b"image B"})
        save(self.monitor, data)

    def test_legacy_and_repeated_values(self):
        summary = verifier.verify(self.paths)
        monitor = summary["captures"][2]
        self.assertEqual(monitor["completion"], "not recorded")
        self.assertEqual(monitor["duplicates"], 1)
        self.assertEqual(monitor["parameter29Changes"], 2)
        self.assertNotIn("PRIVATE", str(summary))
        self.assertNotIn(sha(BANK), str(summary))

    def test_v2_faceplate(self):
        self.row.update(version=2, complete=True, startUtc=START, passiveUs=7,
                        opens=4, monitorUs=90, faceplate=True)
        self.save_monitor(images=True)
        self.assertEqual(verifier.verify([self.monitor])["completion"], "reported")
        for key, value in (("opens", 2), ("passiveUs", 8), ("faceplate", False),
                           ("monitorUs", 94), ("complete", False)):
            original = self.row[key]
            self.row[key] = value
            self.save_monitor(images=True)
            with self.subTest(key=key), self.assertRaises(verifier.Invalid):
                verifier.verify([self.monitor])
            self.row[key] = original

    def test_v2_headless_duplex_with_stop_marker(self):
        self.row.update(version=2, complete=True, startUtc=START, passiveUs=7,
                        opens=2, monitorUs=200, faceplate=False,
                        target={**ROUTE, "--output-id": "X"})
        (self.monitor / "STOP").touch()
        self.save_monitor()
        self.assertEqual(verifier.verify([self.monitor])["imagesHashed"], 0)
        self.row["complete"] = False
        self.save_monitor()
        with self.assertRaises(verifier.Incomplete):
            verifier.verify([self.monitor])

    def test_slot_tampering_even_with_new_hashes(self):
        for key, value in (("request", list(frame(0, bytes(3), host=True))),
                           ("reply", list(frame(64, bytes([0, 0, 127]) + RECORDS[0]))),
                           ("sentUs", 0), ("elapsedUs", -1), ("reply", list(PANEL))):
            event = self.trace["events"][3]
            original = event[key]
            event[key] = value
            self.save_slots()
            with self.subTest(key=key), self.assertRaises(verifier.Invalid):
                verifier.verify([self.slots])
            event[key] = original

    def test_slots_incomplete(self):
        self.trace["complete"] = False
        self.save_slots()
        with self.assertRaises(verifier.Incomplete):
            verifier.verify([self.slots])

    def test_errors_and_truncation(self):
        snapshot = encoded(self.row)
        for key, value in (("messages", 20000), ("reads", []), ("error", "PRIVATE"),
                           ("changes", []), ("banks", [])):
            self.row[key] = value
            self.save_monitor()
            with self.subTest(key=key), self.assertRaises(verifier.Invalid):
                verifier.verify([self.monitor])
            self.row = json.loads(snapshot)

    def test_monitor_timing_delta_and_checksum(self):
        for key, value in (("us", 1), ("passive", False), ("changed", []),
                           ("bytes", list(frame(4, [29, 0, 5], host=True))),
                           ("bytes", self.events[-1]["bytes"][:-2] + [255, 247]),
                           ("bytes", list(frame(4, [29, 2, 1])))):
            original = self.events[-1][key]
            self.events[-1][key] = value
            self.save_monitor()
            with self.subTest(key=key), self.assertRaises(verifier.Invalid):
                verifier.verify([self.monitor])
            self.events[-1][key] = original

    def test_xor(self):
        self.events[7]["bytes"][-2] ^= 1
        self.save_monitor()
        with self.assertRaisesRegex(verifier.Invalid, "XOR"):
            verifier.verify([self.monitor])

    def test_followup_disagrees(self):
        standard(self.after, bytes([1, 6]))
        with self.assertRaisesRegex(verifier.Invalid, "panel"):
            verifier.verify(self.paths)

    def test_mismatched_config(self):
        files = {f.name: f.read_bytes() for f in self.after.glob("*.syx")}
        files["config.syx"] = frame(80, [0, 0, 0, 1])
        report = json.loads((self.after / "report.json").read_bytes())
        report["sha256"]["config.syx"] = sha(files["config.syx"])
        files["report.json"] = encoded(report)
        save(self.after, files)
        with self.assertRaisesRegex(verifier.Invalid, "configuration"):
            verifier.verify(self.paths)

    def test_memory_digest(self):
        (self.monitor / "memories/2.gh").write_bytes(b"private")
        with self.assertRaisesRegex(verifier.Invalid, "memory checksum"):
            verifier.verify([self.monitor])

    def test_manifest_and_link(self):
        extra = self.before / "extra"
        extra.touch()
        with self.assertRaises(verifier.Invalid):
            verifier.verify([self.before])
        extra.unlink()
        file = self.before / "panel.syx"
        file.write_bytes(b"PRIVATE")
        with self.assertRaises(verifier.Invalid):
            verifier.verify([self.before])
        file.unlink()
        try:
            file.symlink_to(self.after / "panel.syx")
        except OSError:
            self.skipTest("symlinks unavailable")
        with self.assertRaisesRegex(verifier.Invalid, "regular file"):
            verifier.verify([self.before])

    def test_cli_redaction(self):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            self.assertNotEqual(verifier.main([str(self.before / "PRIVATE")]), 0)
        self.assertNotIn("PRIVATE", errors.getvalue())
