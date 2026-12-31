# Exchanging presets with desktop editors

Use **Library → Import** to open a UTF-8 `.gm40` bank or `.gmp` preset.
The filename supplies the new memory name. A bank supplies all 128 slots.
A single preset opens in slot 1 of a new memory with 127 empty slots.
Use Manage to copy it into an existing memory. Import never programs an
amplifier. Text files have no reliable model identifier. The upper two Power Soak positions in a `.gmp` file correspond to
20 W and 40 W on the Deluxe 40 and 18 W and 36 W on the GrandMeister 36.
Check the source model before importing.

In **Library**, open **…** beside a saved memory.

* **Export .gm40** writes every saved slot with its name and tone.
* **Export preset .gmp** exports the saved tone at the **Saved slot** number
  shown in the menu. For the memory open in APP, this follows the slot selected
  when you entered Library. Other memories use their saved active slot.
  Store pending edits first. The filename uses the memory title.
* **Export** writes the [iPad archive format](libraries.md). Choose this to
  retain the archive's stored precision and memory metadata.

Keep original files. Text exchange cannot preserve a hardware backup's
reserved bytes, a memory's read-only state, active slot or original floating
point percentages. Use the original SysEx dump for byte-level comparisons.

## Format and supported subset

[TextBank](../lib/library/text_bank.dart) recognizes repeated `[preset]`
sections with one `key=value` assignment per line. Fields may be reordered.
Blank lines, whole-line # and semicolon comments, a UTF-8 BOM, and LF or
CRLF are accepted. Export uses UTF-8 and LF. Slot numbers in a bank must
cover 1–128 exactly once. A single preset may include a valid number, which
is ignored. Names and values have outer whitespace trimmed. Empty names
in the application become “Preset N” or “Untitled” on export.

Each section needs a nonempty name (up to 64 UTF-16 code units) and all
18 fields below. Numeric input must be decimal in 0–255. A legacy
`treeble` spelling is accepted for treble. OpenMeister adds an optional
single-line `author` field of 1–1,024 UTF-16 code units after trimming.
Export omits blank credits. If a trimmed preset name exceeds 64 units,
text export fails. Use `.gm40memory` to keep the full name. GM40Remote
preserves the author as an extra field. Older editors may discard it or truncate names at an equals
sign. OpenMeister rejects unknown fields, missing controls, control characters
inside names, repeated keys and files over 4 MiB. Some external editors
accept incomplete input and supply defaults. Re-save complete banks before
importing to avoid guessing missing settings.

| File fields | Meaning |
| --- | --- |
| gain, volume, bass, mid, treble, presence, resonance | Raw 8-bit preamp and power amp values |
| reverb, delayTime, delayLevel, delayFeedback, modIntensity | Raw 8-bit controls. Delay time is a knob code. |
| modType | Effect index × 64 plus rate from 0 to 63 |
| channelType, powerSoak | Index × 42 or × 31 respectively. Round to the nearest legal index, saturating at 3 or 4. |
| channelBoost, noiseGate, fxLoop | Zero is off. Nonzero is on. Export uses 0 or 127. |

Selector normalization follows the packing behavior of the third-party
GM40Remote editor. It does not establish live amplifier CC boundaries.
See [protocol](protocol.md) for the separate wire format.

## Verification

Run `flutter test test/text_bank_test.dart test/library_codec_test.dart`.
The fixtures are synthetic. Tests include all 256 gain, modulation and
delay codes, reversed slot order, control validation and conversion through
the binary archive model.

The private reference files in
[GM40Remote](https://github.com/altern67/GM40Remote/tree/e6bac8c487598be319e3f8f6e140e5caa0788aa3)
and [Hughes-KettnerRemote](https://github.com/fredzo/Hughes-KettnerRemote/tree/e3cc8535f6580f92db546e56bc423d550449660d)
were identical, so they count as **one** sample. Decode and re-encode
reproduced all 32,787 bytes, SHA-256
`907bd74ca35f60227fe6cce3dbb0477397a4959b39dd10993452afdb22fbde34`.

A separate private test compiled the unmodified GM40Remote storage component
against Qt 6.12.0 and used it to read and save a synthetic OpenMeister bank
and single preset. Both outputs matched the OpenMeister exports byte-for-byte,
including Unicode, equals signs and author fields. Local checks and hashes
are in `text-bank/` under the [local research root](research.md#local-research-root). The GPL editor, its example data and the test
executable are excluded from this project. The fredzo repository has no
project-wide license identified. No external implementation was incorporated.
This checks the storage component only. No desktop editor UI, official iPad
app or amplifier was used.
