# OpenMeister40

Standalone Flutter editor for the GrandMeister Deluxe 40. Run commands from the repository root. The entry point is `lib/main.dart`. Keep the app independent of sibling repositories.

## Hardware and privacy

- Use the simulator and synthetic banks by default. Get explicit authorization before contacting physical equipment. Start read-only. Never send edits, program changes, Store, restore or power commands without approval for that operation.
- Preserve existing backups and unknown preset bytes. Never replay captures on a physical port. Use [offline replay](docs/command-replay.md).
- Keep user banks, captures, proprietary assets and signing material out of Git and builds. Follow [research handling](docs/research.md#local-research-root). Preserve license notices.
- Before inferring official behavior, check the [installed GM40Remote build and static evidence](docs/research.md#installed-app-inspection). Keep the two amp models separate.

## Where to change behavior

Read the relevant [parity rows](docs/parity.md) and [verification results](docs/verification.md) first.

- `lib/amp` defines parameters. `lib/protocol` encodes messages. For MIDI output changes, keep the [command table](docs/commands.md), `lib/session` permissions, `lib/midi` transport checks and tests aligned.
- `lib/library` handles preset formats. `lib/storage` owns persistence and recovery journals.
- `lib/ui` owns widgets. Draw controls independently using the iPad layout as reference. Review [visual differences](test/goldens/README.md) before updating fixtures.

## Run and verify

Use Flutter 3.50.4. Run `flutter pub get --enforce-lockfile` once, then use the [launch command for your target](README.md#run-from-source).

Follow the [version change checklist](docs/versioning.md#changing-the-version). Generate labels from `pubspec.yaml`. A version change alone never authorizes tagging or publishing.

For a focused MIDI check, run `flutter test --no-pub test/gm40_command_matrix_test.dart test/session_safety_test.dart`.

For code changes, format affected Dart files and run the [local checks](CONTRIBUTING.md#local-checks), including `flutter analyze --no-pub` and `flutter test --no-pub -j 2`. Build affected targets. Avoid testing all of `tool/` because it includes an asset generator. Run `python3 -B tool/check_product.py` before packaging.

For documentation-only edits, verify links, anchors and commands. If the controller table changes, run `flutter test --no-pub test/commands_documentation_test.dart`.

## Finish

Update affected tests, fixtures, API docs and parity rows. Report failures and skipped checks. Distinguish simulation, hardware observations and official app compatibility. Preserve unrelated edits. Keep local commits focused. Never push or publish without authorization.
