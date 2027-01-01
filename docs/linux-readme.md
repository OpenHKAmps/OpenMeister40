# OpenMeister for the GrandMeister Deluxe 40

**Linux desktop development build** · Independent, open-source editor from OpenHKAmp.

These instructions apply to a locally built portable archive. For a source checkout, follow `docs/linux.md` instead.

## Start the editor

Extract the archive and keep the entire folder together. From that folder, run `./openmeister40`. The executable uses GTK 3, OpenGL, EGL, GLES 2 and ALSA. On Debian 13 check for `libgtk-3-0t64`, `libgl1`, `libegl1`, `libgles2` and `libasound2t64`. These builds target Debian 13 on ARM64 or x86_64. A desktop shortcut and MIME files are in `share/`. The portable archive leaves system registration unchanged.

The editor starts offline. Use APP to work with presets. To practice with a virtual amp, open **Global Settings → MIDI connection** (under **Midi channel** in the landscape popover). Type `simsim`, press Enter and choose **Simulator**. Choose **Library** to import a memory file or manage saved presets. A second launch raises the existing window. The launcher accepts local `.gm40memory` libraries and complete Deluxe 40 `.syx` banks.

## Earlier development builds

Close the old app first. A new application ID creates a separate catalog. Select the folder icon beside **Import** in Library to bring over saved libraries. Choose the earlier memories directory shown in the import dialog. The operation skips duplicates, leaves originals alone and excludes transfer journals. Resolve any interrupted transfers in the original app first.

## Beta limits

A wired interface with one input and one output can qualify for Live controls after a current tone and Deluxe 40 identity reply. Linux requires ALSA sequencer access. Live starts off. Physical Linux MIDI, wireless equipment, footswitch behavior and file exchange on a physical iPad remain unverified.

Tests used a software renderer. An earlier shutdown issue was corrected in the GTK runner. Hardware GPU behavior remains unverified. Allow the app to finish queued file imports before ending a desktop session.

Project terms are in `LICENSE` and `notices/`. Open **Global Settings → Version** for packaged dependency notices. OpenHKAmp is unaffiliated with Hughes & Kettner.
