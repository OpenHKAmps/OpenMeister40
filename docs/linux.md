# Linux desktop build and document handling

## Desktop downloads

On Ubuntu 24.04 or Debian 13, open a terminal and run the following as your regular user. You need `curl` and GNU coreutils. If you already installed a `.deb`, keep using the package manager or remove that package first.

```sh
curl -fsSL https://openhkamps.github.io/OpenMeister40/install.sh | sh
```

This runs the [installer](../web/install.sh) from GitHub Pages. It selects x86-64 or ARM64, checks the AppImage and icon against the SHA-256 hashes in the script and installs them under `~/.local/opt/openmeister40`. It adds a menu entry for **OpenMeister** and leaves shell profiles and file associations unchanged.

Launch from the menu or run `~/.local/bin/openmeister40`. If FUSE or its mount helper is missing, the launcher uses extraction mode. To force it, run `APPIMAGE_EXTRACT_AND_RUN=1 ~/.local/bin/openmeister40`.

### Update or remove

Quit the editor. Run the install command again to update. To remove this installation and its launchers while keeping your libraries and settings, run

```sh
curl -fsSL https://openhkamps.github.io/OpenMeister40/install.sh | sh -s -- --uninstall
```

### Manual installation

[Download a Debian package or standalone AppImage](../README.md#manual-installation). The `.deb` registers the app and supported file types. A standalone AppImage leaves desktop registration unchanged.

The AppImage needs a compatible glibc, GTK 3, OpenGL, EGL and GLES 2. Other distributions have not been verified. On supported Debian or Ubuntu desktops with missing dependencies, install them with `sudo apt install libgtk-3-0t64 libgl1 libegl1 libgles2 libgl1-mesa-dri libasound2t64`.

For normal AppImage launch, the system needs FUSE support and a mount helper such as `fusermount3` from the `fuse3` package. If mounting is unavailable, run `./OpenMeister40-1.0.0-beta.5-Linux-x86_64.AppImage --appimage-extract-and-run` from the download directory. Substitute `arm64` on ARM. Run the editor as your regular user. Physical MIDI requires the ALSA sequencer and access to `/dev/snd/seq`. The [MIDI guide](midi.md) explains how to choose ports and confirm a reply. Linux hardware MIDI remains unverified.

The [AppImage launcher source and notices](https://github.com/OpenHKAmps/OpenMeister40/releases/download/v1.0.0-beta.5/AppImage-runtime-fedfad5-source.tar.gz) cover both architectures. The editor source and packaging tools are in [the version tag](https://github.com/OpenHKAmps/OpenMeister40/tree/v1.0.0-beta.5).

## Build and run the Deluxe 40 editor

Use Flutter 3.50.4 with Dart 3.14.4. The [Linux MIDI plugin](../pubspec.lock) loads `libasound.so.2` on demand. It uses the ALSA sequencer to discover MIDI ports and exchange controller and SysEx messages. Offline editing and simulation need no MIDI device or audio setup. Physical MIDI requires sequencer access and remains unverified on Linux.

The [post-review run](verification.md#review-regressions) passed all 688 host tests on Debian ARM64 and emulated x86-64. Results below that cite `982d121` and the earlier installation tests predate the history squash at `1b04859`.

In a development environment with Flutter on PATH, install the following Debian packages or equivalents. The second line supplies test tools.

```sh
sudo apt-get install clang g++ cmake ninja-build pkg-config libgtk-3-dev libasound2-dev libgl1-mesa-dri libgl1 libegl1 libgles2
sudo apt-get install python3 desktop-file-utils shared-mime-info dbus-x11 xvfb xauth xdotool x11-utils
flutter pub get --enforce-lockfile
flutter build linux --release --no-pub
flutter test --no-pub
```

Build in a clean tree before testing. Flutter 3.50.4 can copy an empty `lib/native_assets.json` from a previous test run into the bundle. If the package check flags that file, run `flutter clean` and repeat the dependency and build steps above.

Keep the entire release bundle together. Replace `arm64` with `x64` for a native x64 build.

```sh
bundle=build/linux/arm64/release/bundle
ldd "$bundle/openmeister40"
"$bundle/openmeister40"
```

## Open a library or a backup

Pass one or more local `.gm40memory` or `.syx` paths to the executable. Use the in-app file picker for `.gm40` and `.gmp` files. The runner waits for the Flutter catalog to open and passes each document through the same validation as the other desktop hosts. Imports create new entries without activating them. SysEx input is limited to a complete GM40 bank. The runner rejects empty files, non-regular files, unsupported suffixes and files over 4 MiB.

For package maintainers, the bundle’s `share/` contains a desktop entry, a shared MIME database definition and a 512-pixel icon. Install these under the corresponding desktop data prefix and put the launcher on PATH. Refresh the desktop and MIME databases for that prefix. The SysEx association uses the GM40 bank signature to avoid taking over arbitrary MIDI dumps. The build leaves host registration alone.

The Deluxe 40 smoke test uses an isolated temporary home and a synthetic 128-slot bank. It checks byte preservation after a cold open, a second open with multiple paths including malformed input and a FIFO, desktop metadata, and retention of the active library. It does not need a MIDI device.

## Reopening the app

A second launch asks GTK to present the original window. The `openmeister40` launcher uses the Linux abstract Unix socket `org.openhkamp.openmeister40.<uid>`. The suffix is the effective user ID. Both endpoints verify the peer’s user ID. Within the same Linux network namespace this also works across different session buses or without D-Bus. A new HOME or X display does not isolate the endpoint. The kernel releases the socket when the process exits. Window managers can restrict focus changes.

The launcher resolves relative paths before sending them to the running editor. One activation packet can carry up to 128 local paths within 64 KiB. The editor applies its ordinary file checks and import queue.

The launcher retries connection for up to one second during startup. Once connected, it sends the request once and waits up to three seconds for GTK to accept activation or queue the paths. A successful handoff leaves validation and import pending. The editor stops accepting requests when shutdown begins. Missing confirmation causes a nonzero exit. Check Library before retrying because a delayed request can still complete.

## Test in an isolated environment

Run these commands in a disposable container without an existing copy of the app. The smoke test starts a temporary desktop, places another window in front, and verifies that a second launch restores focus to the original window. The second run disables the session bus.

```sh
LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a tool/linux_open_test.sh "$bundle"
WITHOUT_BUS=1 LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a tool/linux_open_test.sh "$bundle"
```

Both architectures passed both runs using Xvfb and software rendering at `982d121`. Without the session bus, GTK logged an `atk_socket_embed` assertion about a missing plug ID. The app exited normally and all queued files matched. Screen reader support in this configuration remains unverified.

### Closing during startup and document imports

The smoke test hands off twelve distinct 128-slot banks, immediately requests a normal window close with X11 `WM_DELETE_WINDOW`, checks for a successful exit, and verifies every stored bank byte for byte. It also checks that the active library did not change. The test needs Python 3, libX11 and GNU coreutils.

A close request waits for Dart to acknowledge each queued document. Reactivating the application cancels that close request. If no document makes progress for 15 seconds after the request, the launcher logs a warning and quits. An unfinished import may then be missing. The timer runs on GTK’s main loop and cannot recover a frozen UI thread. A normal close has no timer delay.

Flutter 3.50.4 detaches the GTK window at quit. The runner now hides it and disposes the engine at application shutdown, so rendering can finish before process teardown. The software renderer can take additional time to finish after the window disappears. Recheck this behavior when updating Flutter, particularly `fl_platform_handler.cc` and `fl_engine.cc`.

In a Debian 13 ARM64 Xvfb test using Mesa Gallium 25.0.7, LLVM 19 and a fresh home for each launch, immediately closing the first visible window caused 6 segmentation faults in 12 trials before the change. After the change all 12 exits succeeded. A separate Flutter counter application with stock Linux launcher code also completed all 12 trials. This test exercises software rendering and gives no hardware GPU coverage.

The queued-bank check passed with and without D-Bus. In a separate 48-bank trial, reactivation during a pending close kept the original window open and all 48 banks were preserved byte for byte. A temporary runner with the document-ready signal suppressed exited after approximately 15 seconds with a warning and no imported banks. That fixture simulates a stalled document channel while GTK still processes events.

## Debian packaging tests

The archive and Debian package names follow the [app version](versioning.md#where-the-version-goes). The optional `--distribution` flag on either packaging tool also checks the Git tag and working tree. Omit it for local development.

Before staging files, both `tool/package_linux_deb.sh` and `tool/test_linux_deb.sh` run the [portable archive validator](../tool/package_linux_archive.py) with `--check-only`. It checks the bundle inventory, architecture, assets, license notices and desktop metadata.

Earlier local Debian 13.8 arm64 and amd64 installations passed offline launch, MIME handoff and license checks with synthetic files. Both initially failed at startup despite clean `ldd` output. Include `libgles2`, `libgl1` and `libegl1` as runtime dependencies alongside GTK and ALSA. The [portable archive notes](linux-readme.md) list runtime requirements.

These tests predate the GTK shutdown fix. Repeated packaging of an unchanged bundle produced identical archives. Fresh build reproducibility, other distributions and physical MIDI remain unverified.

See [desktop release packaging](desktop-release.md) for the published AppImage and Debian build steps, runtime source and attribution.
