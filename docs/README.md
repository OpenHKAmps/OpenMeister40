# OpenMeister40 documentation

[Install the desktop app](../README.md#install) · [Verify and update](desktop.md#download-checks-and-updates) · [Build release packages](desktop-release.md)

| I want to… | Start here |
| --- | --- |
| Try the app | [Run from source](../README.md#run-from-source) → [Practice offline](../README.md#try-it-without-an-amp) |
| Edit and save a tone | [Controls and shortcuts](editor.md) → [Preset manager](preset-manager.md) |
| Move or recover sounds | [Import an older library](desktop.md#bringing-over-an-earlier-library) · [Open files](documents.md) · [Choose a backup format](backup-fidelity.md) |
| Use an amplifier | [Connect MIDI](midi.md) → [Check allowed commands](commands.md) → [Review device changes](device-controls.md) |
| Fix a bug | [Report a problem](../CONTRIBUTING.md#report-a-problem) · [Private security report](../SECURITY.md) |
| Change the code | [Contributor guide](../CONTRIBUTING.md) · [Agent checklist](../AGENTS.md) · [Architecture](architecture.md) |
| Change the app version | [Versioning policy](versioning.md) · [Files to update](versioning.md#changing-the-version) |

## Build and test

- [macOS](desktop.md) · [Linux](linux.md) · [Portable Linux archive](linux-readme.md) · [Windows](windows-smoke.md) · [Web and mobile](../README.md#run-from-source)
- [Local checks](../CONTRIBUTING.md#local-checks) · [Test results and limits](verification.md) · [Open work](backlog.md)

## Technical reference

- [Feature matrix](parity.md) · [Research sources](research.md)
- [Parameters](parameters.md) · [MIDI protocol](protocol.md) · [Settings](settings.md) · [Session behavior](session.md)
- [Apple memory archives](libraries.md) · [Desktop text formats](text-bank.md)

## Diagnostics and private evidence

Start with the [synthetic tests](../CONTRIBUTING.md#local-checks). The [read-only probe](probe.md) can contact a physical device. The optional [progress window](../tool/status/README.md) displays manually supplied results.

For offline analysis, configure a [private research root](research.md#local-research-root) and use only existing captures appropriate to each procedure. Keep raw files out of issues and commits.

- [Validate a probe directory](probe-analysis.md) and [compare wired observations](wired-evidence.md).
- [Replay a capture in the editor](probe-analysis.md#editor-replay), [review controller experiments](command-replay.md) or [check a Store and restoration](command-replay.md#store-and-restore-replay) without opening a physical port.
