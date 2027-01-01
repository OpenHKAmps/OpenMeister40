# OpenMeister40 versioning

OpenMeister40 has one version sequence across macOS, Linux, Windows, Android, iOS and web. Check [pubspec.yaml](../pubspec.yaml) for the source version and the [changelog](../CHANGELOG.md) for release status.

**`1.0.0-beta.1` means the first beta of 1.0.0.** The beta number also supplies the numeric field used by native platforms. Settings and the license page show the same version. Git revisions stay in build records. OpenMeister36 and OpenWMI have independent versions.

## Choosing a version

Follow [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html). For this editor, compatibility covers opening existing libraries, restoring supported backups, migrating saved settings and honoring documented integrations. Give each data format its own schema version.

| Change | Example |
| --- | --- |
| Local development | `1.0.0-dev` |
| Next beta | `1.0.0-beta.1` → `1.0.0-beta.2` |
| Release candidate, then stable | `1.0.0-rc.1` → `1.0.0` |
| Compatible fix, including a platform-specific fix | `1.0.0` → `1.0.1` |
| Compatible new feature | `1.0.1` → `1.1.0` |
| Incompatible change, such as dropping support for a documented backup format | `1.1.0` → `2.0.0` |

See [desktop packaging](desktop-release.md) for beta downloads, verification and Homebrew updates. The [Linux installer](desktop-release.md#linux-installer) tracks the latest published Linux downloads independently of the source version. Keep the current `install.sh` on `gh-pages` when deploying a web build from an older tag.

## Changing the version

1. For the next beta, increment only the number in `openmeister_prerelease: beta.N` in [pubspec.yaml](../pubspec.yaml).
2. Run `python3 -B tool/app_version.py --write` from the repository root. It copies the beta number into Flutter’s numeric suffix and updates the [Dart label](../lib/app_version.dart) and [Windows resource defaults](../windows/runner/Runner.rc). Commit these files together. Run `python3 -B tool/app_version.py` to check them. CI runs the same check.
3. Add an Unreleased section to the [changelog](../CHANGELOG.md) if needed. Record the target version, user-visible changes and affected platforms there. When publishing, rename the section to the shipped version. Leave historical test results intact. Run the [local checks](../CONTRIBUTING.md#local-checks). Changing the source version does not create a tag or publish a release.

When the base version changes, edit the three numbers before `+` in `version`. Other prerelease labels are `dev`, `dev.N` and `rc.N`. Omit `openmeister_prerelease` for a stable version. Outside beta, set the platform number explicitly. Keep platform numbers increasing for [Android updates](https://developer.android.com/studio/publish/versioning).

### Where the version goes

| Destination | Example for the first desktop beta | How it updates |
| --- | --- | --- |
| Settings and licenses | `1.0.0-beta.4` | Both read the generated Dart label |
| macOS, iOS and Android | `1.0.0+4` | Flutter maps the beta number to the [Apple](https://docs.flutter.dev/deployment/ios) and [Android](https://docs.flutter.dev/deployment/android) numeric fields |
| Windows | File version `1.0.0.4` | [Flutter](https://docs.flutter.dev/deployment/windows) supplies the actual build values. The generator updates the resource defaults |
| Linux AppImage, archive and Debian package | `1.0.0-beta.4`, `1.0.0~beta4-1` | Packaging reads the manifest. Debian’s [tilde](https://www.debian.org/doc/debian-policy/ch-controlfields.html#version) sorts the beta before stable |
| Web | `1.0.0-beta.4` | The editor uses the same Dart label. Flutter generates numeric fields in `version.json` |

## When only one platform changes

Use one sequence for this app. A platform can skip a version. For example, a Linux fix can ship as `1.0.1` and a web fix as `1.0.2` while macOS stays on `1.0.0`. The next shared version includes both fixes.

Record the platforms that actually shipped in the changelog. Point each download or update check to the latest build for that platform and architecture. Treat a web deployment as its own target. Check the version after a [browser refresh](https://docs.flutter.dev/platform-integration/web/faq) and preserve existing browser data.

## Checks for a future release

Normal development builds and pull requests need no tag. When distribution is authorized, use a clean checkout at the exact tag for the public version, such as `v1.0.0-beta.4`. A tag always identifies one commit. Give changed code a new version.

- Run `python3 -B tool/release_check.py` before building. It rejects stale generated files, development labels, staged or unstaged changes, untracked files and missing or mismatched tags. Git-ignored build output is allowed.
- Run the same check with a target and its existing output to verify the numeric version and build. For example, `python3 -B tool/release_check.py web build/web`. Use `--help` for all targets. Keep the JSON result, including the full commit ID, with private build records. The editor never displays that ID.
- The macOS [distribution check](desktop.md#distribution-remains-separate) and Linux [packaging checks](linux.md#debian-packaging-tests) apply the Git check with `--distribution`. Local checks remain available without it.

The checks read the checkout and build metadata. They cannot establish binary provenance by themselves. They never create a tag, sign a package or publish anything.

### Web publishing

The [web editor](https://openhkamps.github.io/OpenMeister40/) runs from the root of `gh-pages`. Changes to `main` do not update the site automatically. After installing the locked dependencies, build from the checked source with `flutter build web --release --no-pub --base-href /OpenMeister40/ --no-web-resources-cdn`.

Check `build/web` as described above. When authorized, publish its static files and an empty `.nojekyll` to `gh-pages`. Exclude build IDs, source maps and debug symbols. Check the Pages deployment, then reload the live editor and verify the version and [desktop layout](verification.md#web-editor-layout).
