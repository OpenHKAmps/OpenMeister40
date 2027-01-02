# GM40 library interoperability

## Evidence

The [manufacturer's Cloud of Tone catalogue](https://hughes-and-kettner.com/presets/)
linked 13 distinct GrandMeister Deluxe 40 archives at collection on 2026-12-26. [Pinned URLs and SHA-256 hashes](../tool/gm40_sources.txt)
identify the exact inputs. All have archive version 100000, GM40Memory
version 1 and GM40Preset version 1. The generating app build is unknown.
Private originals, the catalogue and retrieval log stay in
`libraries/` under the [local research root](research.md#local-research-root). Redistribution permission has not been established.
No artist library is bundled.

The 1,664 slots include 99 with a non-null name reference. The Loic-Phenomy
download has 128 unnamed slots. A null name does not prove a slot is empty.
The codec keeps every slot, even those that look like placeholders.

## Observed file structure

A `.gm40memory` is a bplist00 property list containing an NSKeyedArchiver
graph. UIDs resolve into the keyed archive's `$objects` array. UID 0 means
nil. The root GM40Memory has a name, readonly flag, version, activePresetNumber
and a mutable array of 128 GM40Preset records. Preset numbers run from 0
through 127 in array order. All observed presetBank fields equal 127.
The editor treats the active number as zero-based, consistent with the slot
numbers. Selection behavior in the official app needs a live check.

The [codec](../lib/library/codec.dart) stores original numeric fields next to
the native fields and their seven-bit MIDI projections. Editing one knob retains unedited fractional
fields and the low bits of eight-bit parameters. Names and authors are
library metadata. The codec distinguishes nil from empty string. It rebuilds
object indexes, so comparison is by resolved field values and types.
Unsupported versions, unknown preset fields, invalid references, wrong slot
order or bounds fail import. Text is limited to 1,024 UTF-16 code units per
field. The [binary reader](../lib/library/binary_plist.dart) limits file size,
objects, depth and work. It does not instantiate archived classes.

APP backup timestamps and the **Deleted •** recovery prefix count toward
the same limit. If needed, the app shortens the generated title at a whole
character boundary and adds an ellipsis. Preset names and credits stay intact.

## Conversions

The following are working interpretations supported by the files and
[fredzo's editor at e3cc853](https://github.com/fredzo/Hughes-KettnerRemote/tree/e3cc8535f6580f92db546e56bc423d550449660d).
The repository lacked a top-level license at inspection. Only format
observations were used. All code here was written independently.

| Archive fields | Preset representation |
| --- | --- |
| Gain, volume, EQ, presence, resonance, effect levels, feedback and modulation intensity | 0–100 percent, [256-step native projection](research.md#editor-behavior-from-this-build) |
| delayTime | Milliseconds, 51 + 1309 × step / 255 |
| modType and modRate | Two high bits select type, low six bits hold rate scaled from 0–100 percent |
| soundChannel | Ordinal from 0 to 3 |
| speakerOff and speakerPower | Silent if off, otherwise power ordinals 0–3 map to 1, 5, 20 and 40 W |
| boost, fxLoop and noiseGate | Booleans |

[Wired GM40 observations](wired-evidence.md) matched all 128 addressed
records to a complete bank and linked the Reverb control to its panel field.
They do not validate the conversion of archive values to physical settings.
Never use the mapping as evidence that a connected amp is safe to operate. The file
format cannot represent undocumented reserved SysEx bytes, global settings
or every live MIDI switch. Retain the raw hardware capture for restoration.

## Reproducing the checks

After [dependency setup](../README.md#run-from-source), run the synthetic codec tests without downloading artist files.

```sh
flutter test --no-pub test/library_codec_test.dart
```

For the optional comparison with manufacturer files, review the [source list](../tool/gm40_sources.txt) and [private research directory](research.md#local-research-root) first. Keep downloads private.

```sh
python3 tool/verify_gm40.py --download
# macOS with Swift, using the cached originals
python3 tool/verify_gm40.py --swift
```

The optional download checks hashes before saving missing files and refuses
to replace originals. Without that flag the tool works offline. The verifier
uses temporary exports and does not contact hardware.

Synthetic tests cover all eight-bit values for gain, delay and packed
modulation, metadata, moves, Unicode, partial edits and malformed inputs.
On macOS all 13 originals passed Dart import, application of their own CC
values as an edit, and re-export. Python plistlib compared every reachable
field, including type and class descriptors, after resolving object references.
Apple Foundation NSKeyedUnarchiver also loaded all 13 exports using local
NSSecureCoding surrogate classes. This verifies representative file exchange
and Apple archive decoding. Importing these 13 re-exports on a physical iPad,
checking displayed values and testing edited uploads on hardware remain open.

## GrandMeister 36 import

Save any APP edits you want to keep. Open **Library → Import** and select a `.gm36memory` file. **Import copy** adds all 128 presets as a separate Deluxe 40 library. **Cancel** adds nothing. Neither action changes the original file or the amp.

The review shows the two Power Soak settings that change. Speaker Off, 1 W and 5 W stay the same.

| GM36 | Deluxe 40 copy |
| --- | --- |
| 18 W | 20 W |
| 36 W | 40 W |

The editor selects the copy when you return to APP. Export saves a `.gm40memory` file.

[Conversion](../lib/library/codec.dart) requires a complete GM36Memory v1 bank with 128 GM36Preset records. It preserves percentages, metadata, active slot and read-only status. The reader accepts `readonly` or the older `readOnly`, never both. Automatic document delivery, hardware backups and ordinary GM40 decoding stay model-specific.

Two private legacy files, one generated by the community serializer and one by an earlier OpenMeister encoder, retained every resolved field apart from model tags and protection key spelling. Apple Foundation decoded both Deluxe copies. The [picker tests](../test/gm36_memory_import_test.dart) use synthetic files. In the [Mac exchange test](verification.md#official-app-re-import-on-mac), GM40Remote opened the converted `.gm40memory` bank. OpenMeister40 in Chrome also imported a `.gm36memory` save from GM36Remote. Direct GM36 import by GM40Remote, exchange on a physical iPad and equivalent sound remain unverified.

## Optional reference memories

Open **Library → Preset catalogue** (music-library icon). Expanding a row
makes no network request. **Download** fetches that one manufacturer's
file using HTTPS, refuses redirects, bounds the stream to its expected
size, checks SHA-256 and parses all 128 slots. If a direct request fails,
use **Copy link** to download the file separately. **Choose file** checks
the saved file against the same size and SHA-256. A changed
download needs review before updating the pinned manifest and catalogue.
Use ordinary Import for editable files from other sources.

On December 26, 2026 a separate Dart run of the catalogue's download
method successfully fetched and decoded all 13 pinned files. The HTTP
client is Dart's BSD-licensed `http` 1.7.0. No network call is needed
to run `flutter test test/catalogue_test.dart`.

### Read factory presets

Connect a Deluxe 40 over wired MIDI. In **Library → Preset catalogue → Factory presets**, select **Read factory presets from amp**. Wait for the 128-slot reference to appear in the Library. Duplicate it to edit. Reading the same bank again skips the duplicate.

This action leaves your active library and stored amp presets alone. Factory reports contain tones without names or artist credits. The reference keeps the original report separately from user backups. A factory read never resets the amp.

For a local factory bank, expand **Factory presets** and select **Choose bank**. The catalogue adds a valid file immediately as a read-only reference and flags unverified sources. The
[2017 manufacturer guide](https://hughes-and-kettner.com/?jet_download=14a4b07fcb863dea805c3660e3bff70d7e5f28c9)
is a PDF of panel images (SHA-256
`238e4e4d700e8687c2bdcfe42733c22aaac530358e3b14c8448a701a0d42bfa7`).
We found no first-party downloadable factory bank. The
[GM40Remote file](https://github.com/altern67/GM40Remote/blob/e6bac8c487598be319e3f8f6e140e5caa0788aa3/factory.gm40)
and [fredzo file](https://github.com/fredzo/Hughes-KettnerRemote/blob/e3cc8535f6580f92db546e56bc423d550449660d/Hughes%26KettnerRemote/resources/factory40.gm40)
share SHA-256 `907bd74ca35f60227fe6cce3dbb0477397a4959b39dd10993452afdb22fbde34`.
OpenMeister recognizes this community file if selected locally. [AMP labels](editor.md#where-amp-names-come-from) use the references already on your device.
The [local reference check](research.md#installed-factory-tables) matched
the names and tones of slots 1–90 to GM40Remote 1.1.1. The tables do not
cover the last 38 slots. The comparison establishes neither author
metadata nor the contents of a particular amplifier.
No factory tones are reconstructed from pictures. A complete user-supplied
GM40 memory, text bank or full bank SysEx frame may be added after confirmation.

References are stored under the SHA-256 of the original input. Identical
reference bytes cannot be installed twice, even after restarting. The
catalogue never changes the active memory or sends MIDI. Duplicate a
reference to edit its contents. Every new backup must also pass a persisted
record readback before it is announced. This check covers local storage
only and cannot establish hardware equivalence.

## Precision and archive integrity audit

The 13 pinned manufacturer files use binary32 real fields. Of 99 named
slots, three contain at least one value between the proposed hardware
steps, even with a tolerance of 0.00002 of one step for float rounding.
Those are Guido den Hoed slots 4–5 and Timmy Rough slot 7 (one-based).
The file-to-file path retains these original fields after unrelated edits.
A hardware or text-bank round trip is inherently limited to discrete steps.
The verifier prints this audit directly from the pinned inputs.

`python3 tool/verify_gm40.py --swift` also creates a synthetic 128-slot
bank with Apple Foundation, in an isolated temporary directory. It uses
Unicode, nil and empty labels, repeated authors and mixed binary32 and
binary64 fields. Earlier versions silently reduced the precision of an
imported binary64 delay. The regression check now compares all 14 resolved
graphs and reads the Dart exports with NSSecureCoding surrogate classes.
All passed on macOS. This is independent of the official iPad application.

`flutter test test/archive_integrity_test.dart` covers partial banks,
invalid or repeated references, incompatible class hierarchies, wrong
numeric types, non-finite controls, invalid Unicode and out-of-range bytes.
An immutable NSArray is accepted when it has all 128 ordered slots and
becomes the observed NSMutableArray representation on export. Short
third-party examples are rejected because padding them would invent tones.
New or edited continuous values use binary32. Unedited integer and binary64
levels retain their input type and precision. A separate JavaScript smoke
run checked the Unicode and numeric paths in a Node process.
