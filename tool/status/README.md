# Local progress window

This optional macOS utility displays a local JSON file during a test session. It has no MIDI or network client. The operator updates the results as evidence is obtained. The count covers only the listed checks. The fixed **READ ONLY** badge describes the progress window’s access. It does not inspect MIDI traffic or enforce the settings of an independent test process. Closing the window does not interrupt a test.

```sh
swiftc tool/status/main.swift -o /tmp/OpenMeisterChecks
/tmp/OpenMeisterChecks "$PWD/.research/validation/progress.json"
```

Each row has a name, evidence note and state (`pass`, `active`, `issue` or `pending`). Include changes to device state only in a separately authorized run. Do not put identifying information or raw captures in the display.

```json
{
  "title": "Wired MIDI checks",
  "detail": "GrandMeister Deluxe 40",
  "checks": [
    {"name": "Panel read", "note": "Waiting for the selected port", "state": "pending"}
  ],
  "footer": "Read requests only"
}
```
