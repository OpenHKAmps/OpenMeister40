# Contributing to OpenMeister40

You can contribute without an amplifier, an official app installation or private captures. This repository builds the Deluxe 40 editor. See the [documentation index](docs/README.md) and [architecture](docs/architecture.md) for the project layout.

For optional reverse engineering, follow the [installed GM40Remote workflow](docs/research.md#installed-app-inspection).

## Report a problem

- For a reproducible bug, use the [defect form](.github/ISSUE_TEMPLATE/defect.yml) in **Issues → New issue**. Include the commit, platform, steps, expected behavior and actual result. Try the simulator if the problem can be reproduced offline.
- For an existing equipment observation, use the [compatibility form](.github/ISSUE_TEMPLATE/hardware.yml). Separate device discovery, valid replies and audible behavior. Avoid repeating a risky action for a report.
- Follow [SECURITY.md](SECURITY.md) for unexpected output, privacy issues or unsafe file handling. Keep raw logs, captures, bank files, serial numbers, network details and personal paths private.

## Prepare a change

1. Choose a [backlog item](docs/backlog.md), a documentation correction or a reproducible defect. For behavior changes, identify the relevant [parity row](docs/parity.md) and review [existing evidence](docs/verification.md).
2. Work on a branch from `main`. Follow the [repository conventions](AGENTS.md). Keep commits focused. Use synthetic examples and include a regression test when changing behavior.
3. Run the relevant checks below. For documentation, verify local links, anchors, UI labels and commands against the checkout. For visual changes, inspect the [rendering fixtures](test/goldens/README.md) before updating expectations.
4. Open a pull request against `main` in [OpenHKAmps/OpenMeister40](https://github.com/OpenHKAmps/OpenMeister40) using the [review checklist](.github/PULL_REQUEST_TEMPLATE.md). Resolve review threads before merging. The repository uses squash merges. Describe what changed, how to reproduce it, which checks passed or were skipped, and any remaining uncertainty. Separate simulated and physical results.

Contribute work you have the right to share under the [MIT license](LICENSE). Identify the source, version and license of any third-party material and preserve [required notices](#licenses-and-distribution). Keep proprietary artwork, manuals, app binaries, recordings, artist banks, private evidence, credentials and local SDK paths out of commits and attachments.

## Version numbers

Follow the [versioning policy](docs/versioning.md) and its [version change checklist](docs/versioning.md#changing-the-version). Edit [pubspec.yaml](pubspec.yaml) and regenerate the labels. For a source build, use `git rev-parse --short HEAD` to identify the checkout.

## Local checks

Start with the [desktop prerequisites](README.md#run-from-source), Python 3 and Node.js 20 or newer. Run from the repository root. The Python and Node checks can run before Flutter setup. The web startup test uses built-in Node modules and a simulated browser.

```sh
python3 -B tool/check_product.py
python3 -B tool/app_version.py
python3 -B -m unittest discover -s tool -p 'test_*.py'
node --test tool/web_instance.test.cjs
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --no-pub
flutter test --no-pub -j 2
flutter test --no-pub -j 2 tool/probe/probe_test.dart tool/probe/slots_test.dart tool/probe/workstation_test.dart
```

The probe tests use fake drivers. Run [browser checks](#pull-request-checks) separately. Avoid running all of `tool/` as a test suite because it includes an asset generator. For shared widgets, check phone, tablet and desktop layouts, screen reader labels and keyboard navigation.

## MIDI changes

Exercise incoming and outgoing bytes against loopback or a virtual endpoint first. Include malformed frames, interleaved messages, disconnection during transfer and a reconnect to another route. Never discover hardware by sending an edit. Never replay captured sequences on a physical port. Review the session and transport allowlists independently. A manually armed device can treat recall as a store.

Hardware work requires a named target and read-only scope. Preserve two matching, validated bank reads before proposing write verification. The protocol lacks transaction IDs, so delayed duplicate replies can look like independent reads. A valid checksum alone does not prove the selected model, authorization, or successful storage. Require explicit authorization for any physical writes and for publication.

## Pull request checks

The [workflow](.github/workflows/pull-request.yml) requires a public repository with Actions enabled. It fetches the proposed merge commit anonymously and checks Flutter 3.50.4 against [.metadata](.metadata). Jobs run host, probe and browser tests, compare the editor fixtures on both Linux and macOS, compile web and Windows x64, check Linux document forwarding and verify local macOS signatures. They publish no artifacts. Review the workflow, SDK revision and lockfile together when upgrading.

Run the browser checks with Chrome installed. The storage suite includes backup exports and GM36 imports. The Web MIDI suite includes wheel input on a scrollable panel.

```sh
flutter --no-version-check test --no-pub --platform chrome test/display_preferences_test.dart test/browser/storage_open.dart test/browser/transfer_journal.dart test/browser/web_midi.dart test/midi_test.dart test/transfer_test.dart test/midi_permit_test.dart
```

With Playwright available to Node.js, run `node tool/test_web_instance.cjs` to check tab ownership, startup and recovery. After a [self-contained web build](docs/versioning.md#web-publishing), add `--built` to test library recovery, MIDI access, resizing and scrolling in the compiled editor. Both checks run locally.

## Licenses and distribution

Batch export uses [archive 4.8.3](https://pub.dev/packages/archive/versions/4.8.3/license) with [posix 6.5.4](https://pub.dev/packages/posix/versions/6.5.4/license), both MIT licensed. Include both notices in the application license list.

Feedback uses Flutter’s [url_launcher](https://pub.dev/packages/url_launcher) 6.3.3 and its platform plugins under BSD three-clause terms. The lockfile records the versions and archive hashes. Keep their notices in packaged builds.

Keep the [MIT terms](LICENSE), [storage license](lib/storage/LICENSE) and [capture attribution](docs/capture-notice.txt) with the source. See [protocol provenance](docs/protocol.md#evidence-and-provenance) for permitted fixture use. The [icon generator](tool/generate_icons_test.dart) and [visual fixtures](test/goldens/README.md) use independent artwork.

Run `flutter test --no-pub test/licenses_test.dart` to check the [supplementary notices](lib/licenses.dart). Inspect the actual bundle for the project license, resolved dependency texts, fonts and native components. Check **Global Settings → Version** for **openmeister40**, **Storage adapters** and **HughAndKettle (capture fixtures)**. Review archives and reachable history for private material before distribution. Record revision, toolchain, hashes, signatures and test results separately. See [macOS distribution checks](docs/desktop.md#distribution-remains-separate).

## Local signing

For local iOS signing, set `DEVELOPMENT_TEAM` in the optional ignored file `ios/Flutter/LocalSigning.xcconfig`. Leave it absent for unsigned CI builds. Do not commit team settings or provisioning profiles. Retain the established OpenMeister bundle identifier.
