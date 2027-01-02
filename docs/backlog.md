# Remaining acceptance work

Read [parity](parity.md) for row IDs and [verification](verification.md) for evidence already collected. Record the device, firmware, app build, routing and exact test inputs when closing a row.

## Work without hardware

- Compare keyboard and touch navigation in the [editor](editor.md). Add a focused regression test for a reproducible focus, scaling or accessibility issue. Use synthetic data and the [visual checks](../test/goldens/README.md). See E01–E13.
- Exercise protected libraries and malformed imports with synthetic files. Check selection, names, Unicode, reserved fields and [backup fidelity](backup-fidelity.md). See L01–L07.

## Requires the official app or original evidence

1. Compare V1.1.1 to the historical screenshots and video, including hidden gestures, offline startup, edit cancellation, settings, errors and backgrounding. Capture geometry and typography for each conditional overlay and compare renders at identical dimensions. Retain the compact adaptation. E01–E13.
2. Extend the [full-bank Mac test](verification.md#official-app-re-import-on-mac) to sparse, protected and Unicode banks. Export again. Compare all names, authors, active slot, readonly flags and parameter values. Inspect file registration, factory content provenance and collision behavior. L01–L07.
3. Obtain bidirectional traces with known slot, knob, delay, CC12/26 and global setting state. Reconcile full and compact config layouts, ACK offsets, live switch behavior, audition ordering and actual inter-message delays. H03–H14.

## Requires identified equipment

For E11, compare the [startup address](protocol.md#stored-and-live-data) with independently known programs across multiple banks. First and last programs matched paired reads on one unit. Check edited tones, duplicated tones, other firmware and reconnects. Use existing recordings or separately authorized recalls. 24B was observed after recall and restart on one unit. Keep Store independent of the reported position.

1. Repeat the [completed wired GM40 checks](verification.md#wired-command-series) through the packaged panel and preset list. Check the startup position, BANK staging, PRESET and A–D recall, local stepping after Preview and the automatic startup recheck. Repeat the macOS USB and power-cycle checks with another interface and firmware, and read-only operation over WMI-1.
2. The [command checklist](commands.md) covers selected values on one unit. Check the remaining ranges, tap timing, physical knob feedback, external footswitch changes, actual pedals, FSM coexistence, receiver filtering, power-cycle persistence and the 21-control audition. Mute feedback alone cannot establish silence.
3. The [December 30 follow-up](verification.md#december-30-wired-follow-up) sampled all five soak sectors and both global flags on one unit. Check global override behavior, persistence, direct power controls in packaged apps, jack reporting on other firmware and whether the [one-step global EQ shift](verification.md#global-eq-across-recalls) recurs on other restarts or units. These tests need appropriate equipment and verified recovery of the unsaved tone as well as the bank.
4. The [full 128-slot restore](verification.md#full-bank-restore) passed on one amp with unchanged Power Soak levels. Verify Store and Restore with a different stored level, including the addressed readback and the effect on current output. Power-cycle persistence, packaged UI confirmation and interrupted recovery remain unverified. Reserve interruption testing for a designated test unit with verified originals and an approved recovery plan.

## Platform evidence

- Repeat the [Linux desktop checks](linux.md#test-in-an-isolated-environment) with a hardware GPU and a screen reader. Xvfb passed on ARM64 and emulated x64. Investigate the accessibility warning in sessions without D-Bus.
- On Windows, run the [offline release smoke test](windows-smoke.md) for this editor. Record x64 emulation and native Windows results separately. Verify WinMM split ports, file handling, DPI and input.
- Validate Files and MIDI on an authorized physical iPad and Android device. Test permissions, background resume, wireless reconnect and large SysEx on each route.
- Extend the [wired Live check](verification.md#wired-live-checks-in-macos-and-chrome) to a signed macOS distribution, Linux ALSA, Windows and a deployed HTTPS site with a fresh Web MIDI permission prompt.
