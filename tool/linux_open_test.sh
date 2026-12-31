#!/usr/bin/env bash
# Exercise the built GTK app in a fresh D-Bus session and isolated library.
# Use a fresh Xvfb display with xdotool and xmessage in an isolated container
# without an existing app for this UID.
# Set WITHOUT_BUS=1 to exercise the same test without a session bus.
# Set FORWARD_ONLY=1 to check the launcher protocol without a display.
set -euo pipefail
bundle=$(realpath "${1:?Pass the Linux release bundle directory}")
export HOME
HOME=$(mktemp -d)
trap 'rm -rf -- "$HOME"' EXIT
export XDG_DATA_HOME="$HOME/.local/share" XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache" PATH="$bundle:$PATH"
export XDG_RUNTIME_DIR="$HOME/run"
mkdir -p "$XDG_RUNTIME_DIR" "$XDG_DATA_HOME"
chmod 700 "$XDG_RUNTIME_DIR"
# Simulate delayed startup, shutdown after receipt and a stalled owner.
# Only an explicit queue acknowledgement may count as a successful handoff.
python3 - <<'PY'
import os
import socket
import subprocess
import time

for state in ("ready", "documents", "not-listening", "exited", "stalled", "rejected"):
    with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as owner:
        owner.bind(f"\0org.openhkamp.openmeister40.{os.geteuid()}")
        owner.settimeout(3)
        accepted = state in ("ready", "documents")
        files = [] if state == "ready" else ["test bank.syx"]
        if state == "documents":
            files += [f"Écho {n}.syx" for n in range(127)]
        args = ["--", *files] if state == "documents" else files
        with subprocess.Popen(["openmeister40", *args], cwd=os.environ["HOME"]) as launcher:
            try:
                time.sleep(0.15)
                assert launcher.poll() is None, "launcher failed before listen"
                if state != "not-listening":
                    owner.listen()
                    peer, _ = owner.accept()
                    with peer:
                        peer.settimeout(5)
                        expected = b"A" + b"".join(
                            os.fsencode(os.path.join(os.environ["HOME"], name)) + b"\0"
                            for name in files
                        )
                        assert peer.recv(65536) == expected
                        if state != "exited":
                            assert launcher.poll() is None, "launcher ignored acknowledgement"
                        if accepted or state == "rejected":
                            peer.sendall(b"K" if accepted else b"N")
                        if state != "exited":
                            assert peer.recv(16) == b"", "launcher resent the request"
                assert launcher.wait(timeout=4) == (0 if accepted else 1)
            finally:
                if launcher.poll() is None:
                    launcher.kill()
print("Delayed, unavailable and unacknowledged owner checks passed")
PY
if [[ ${FORWARD_ONLY:-0} == 1 ]]; then
  exit 0
fi
if [[ -d "$bundle/share" ]]; then
  cp -R "$bundle/share/." "$XDG_DATA_HOME/"
  if command -v desktop-file-validate >/dev/null; then
    desktop-file-validate "$XDG_DATA_HOME/applications/org.openhkamp.openmeister40.desktop"
  fi
  if command -v update-desktop-database >/dev/null; then
    update-desktop-database "$XDG_DATA_HOME/applications"
  fi
  update-mime-database "$XDG_DATA_HOME/mime"
fi

runner=(dbus-run-session --)
if [[ ${WITHOUT_BUS:-0} == 1 ]]; then
  runner=(env DBUS_SESSION_BUS_ADDRESS=unix:path="$HOME/no-bus")
fi
"${runner[@]}" bash -euo pipefail <<'SESSION'
cd "$HOME"
# An all-zero 128-slot bank with a GM40 header and XOR checksum.
python3 - <<'PY'
from functools import reduce
from operator import xor
from pathlib import Path
body = bytes.fromhex("F0 00 20 44 00 10 00 0A 00 41") + bytes(4096)
Path("test bank.syx").write_bytes(body + bytes([reduce(xor, body) & 127, 247]))
PY
openmeister40 "$HOME/test bank.syx" >run.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true; cat run.log' EXIT
wait_for_records() {
  for _ in {1..100}; do
    kill -0 "$pid"
    if [[ $(find "$XDG_DATA_HOME" -name '*.gh' -size +0c | wc -l) == "$1" ]]; then
      return
    fi
    sleep 0.2
  done
  find "$XDG_DATA_HOME" -type f >&2
  echo "Expected $1 saved records" >&2
  return 1
}
wait_for_records 2
# Prove the original window regains focus, even when a different window
# was active. The second command must exit and create no new app window.
window=$(timeout 20 xdotool search --sync --all --onlyvisible --pid "$pid" --name 'Open')
xmessage -title sentinel -timeout 20 'focus sentinel' > /dev/null 2>&1 &
sentinel=$!
other=$(timeout 8 xdotool search --sync --onlyvisible --name '^sentinel$')
timeout 8 xdotool windowfocus --sync "$other"
test "$(xdotool getwindowfocus)" = "$other"
timeout 8 openmeister40
for _ in {1..50}; do
  [[ $(xdotool getwindowfocus) == "$window" ]] && break
  sleep 0.1
done
test "$(xdotool getwindowfocus)" = "$window"
test "$(xdotool search --all --onlyvisible --pid "$pid" --name 'Open')" = "$window"
kill "$sentinel"
wait "$sentinel" || true
echo "Original window regained focus"
kill -0 "$pid"
catalog=$(dirname "$(find "$XDG_DATA_HOME" -name active -type f -print -quit)")
cp "$catalog/active" before
python3 - "$catalog" <<'PY'
import base64, json, sys
from pathlib import Path
catalog = Path(sys.argv[1])
records = [json.loads(p.read_text().split("\n",1)[1]) for p in catalog.glob("*.gh")]
backup, = [r for r in records if r["backup"]]
assert base64.b64decode(backup["sysex"]) == Path("test bank.syx").read_bytes()
library, = [r for r in records if not r["backup"]]
Path("new memory.gm40memory").write_bytes(base64.b64decode(library["library"]))
PY
# Malformed and oversized files must not prevent the next valid import.
printf bad > broken.syx
truncate -s 4194305 huge.gm40memory
mkfifo pipe.syx
timeout 10 openmeister40 broken.syx huge.gm40memory pipe.syx "new memory.gm40memory"
wait_for_records 3
cmp before "$catalog/active"
if [[ -d "$XDG_DATA_HOME/mime" ]]; then
  gio info -a standard::content-type "test bank.syx" | grep 'application/x-openmeister40-sysex'
  gio info -a standard::content-type "new memory.gm40memory" | grep 'application/x-gm40memory'
  gio launch "$XDG_DATA_HOME/applications/org.openhkamp.openmeister40.desktop" "new memory.gm40memory"
  wait_for_records 4
  cmp before "$catalog/active"
fi
echo "Linux cold and warm document delivery passed"

# Ask GTK to close immediately after sending a batch. Unlike killing the
# process or destroying its X window, WM_DELETE_WINDOW exercises Flutter's
# normal quit path. Acknowledged files must survive the exit.
python3 - "$window" "$catalog" <<'PY'
import ctypes as c
from functools import reduce
import operator
from pathlib import Path
import subprocess
import sys

window, catalog = int(sys.argv[1]), Path(sys.argv[2])
catalog_files = set(catalog.glob("*.gh"))
documents = []
for index in range(12):
    body = bytearray(Path("test bank.syx").read_bytes()[:-2])
    body[11] = index + 1
    bank = Path(f"queued {index}.syx")
    bank.write_bytes(body + bytes([reduce(operator.xor, body) & 127, 247]))
    documents.append(bank)

class ClientMessage(c.Structure):
    _fields_ = [
        ("type", c.c_int), ("serial", c.c_ulong), ("send_event", c.c_int),
        ("display", c.c_void_p), ("window", c.c_ulong),
        ("message_type", c.c_ulong), ("format", c.c_int), ("data", c.c_long * 5),
    ]

x11 = c.CDLL("libX11.so.6")
x11.XOpenDisplay.restype = c.c_void_p
display = c.c_void_p(x11.XOpenDisplay(None))
assert display
event = ClientMessage(type=33, display=display, window=window, format=32)
event.message_type = x11.XInternAtom(display, b"WM_PROTOCOLS", 0)
event.data[0] = x11.XInternAtom(display, b"WM_DELETE_WINDOW", 0)
subprocess.run(["openmeister40", *documents], check=True, timeout=8)
assert x11.XSendEvent(display, window, False, 0, c.byref(event))
x11.XCloseDisplay(display)
Path("prior-records").write_text("\n".join(p.name for p in catalog_files))
PY
timeout 25 tail --pid="$pid" -f /dev/null
wait "$pid"
trap - EXIT
cat run.log
python3 - "$catalog" <<'PY'
import base64, json, sys
from pathlib import Path
prior = set(Path("prior-records").read_text().splitlines())
records = [json.loads(p.read_text().split("\n", 1)[1])
           for p in Path(sys.argv[1]).glob("*.gh") if p.name not in prior]
assert sorted(base64.b64decode(r["sysex"]) for r in records) == sorted(
    p.read_bytes() for p in Path(".").glob("queued *.syx"))
PY
cmp before "$catalog/active"
echo "All twelve queued banks survived a normal close"
SESSION
