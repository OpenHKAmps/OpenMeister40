# Faceplate and controls

The desktop layout follows the [iPad App Store listing](https://apps.apple.com/us/app/id1151127192) screenshots S1–S4 described in [research](research.md). The reference at 1024 × 768 includes a 20-point system status bar. The editor uses the remaining 1024 × 748 grid.

The [web editor](https://openhkamps.github.io/OpenMeister40/) adds a 62-pixel connection bar. Its 1024 × 810 panel sits flush with the top of the page, centered horizontally. Scroll or zoom to reach the entire panel. Press Ctrl+0 or Command+0 to reset browser zoom.

Native apps scale the panel uniformly. Below 740 points wide or 510 points high, a scrollable layout groups the controls into shorter rows.

## Operation

- Drag a knob up or right to increase its value. The mouse wheel adjusts the knob under the pointer when the whole panel fits. On a scrollable web page or compact native layout, the wheel scrolls instead.
- Double-click or double-tap a continuous dial to turn it all the way down. The Home key does the same for the focused dial. Delay Time returns to 51 ms. In Live this changes the current sound.
- Tab to a control and use arrows to adjust it. Enter or Space activates a switch. Shift + Enter performs a three-second hold where supported.
- Tap either text window to open the preset list. Browse with Up, Down, Home, End, Page Up or Page Down. Press Enter or Space to select, or Escape to close the list. In a writable APP library, hold the name or author display for three seconds to edit that local text.
- **Show Values** displays percentages and delay time in milliseconds. Type a tempo in the BPM display or tap **TAP TEMPO** at least twice. The editor selects the nearest of 256 delay positions, then displays its actual rounded BPM. The arrow keys move one step. Levels have 256 positions, so a step can leave the rounded percentage unchanged.
- Tap **[Compare](#compare-presets)** to inspect saved values. Tap again to return to your edits.
- Hover over, focus or hold **Revert** to preview the affected controls. Tap once to undo the current group of tone edits. **Redo** reverses that action until a new edit. Exit Compare and cancel Store first. With Live enabled, Revert and Redo can immediately change the sound and volume. Neither writes a preset.
- **Info** opens contextual help. Press Escape to dismiss it or choose **Search amplifier documentation** for the offline guide. Choose **Feedback** to open the [new issue screen](https://github.com/OpenHKAmps/OpenMeister40/issues/new/choose) in your browser. Nothing is submitted until you post on GitHub.

## Compare presets

**Tap Compare** to see which controls differ from the saved tone. In APP the reference is the saved local preset. In AMP the editor uses the known slot or the position reported by the identified amp. If neither is available, **Choose a preset to compare** opens a list. The editor uses the cached record when available or requests just that slot. A changed known slot can show the [previous backup](session.md#audition-and-comparison).

**COMPARE 24B** and **STORED PRESET 94** identify a reference only. A reported or manually chosen reference cannot confirm the sounding preset or select a Store destination. Tone controls stay locked during comparison. Tap **Compare** again to return to your edits. The sound stays unchanged.

**Hold Compare for three seconds** with AMP or Simulator connected to read all 128 stored presets and compare them with the saved APP library. [Compare Memories](device-controls.md#compare-memories) shows differences side by side. Filter by change or control group and turn on **Show exact values** to see individual level steps.

## APP, Monitor and Live

APP edits the selected local library. Its **Global Mute** switch only changes local state. To control amplifier mute, select AMP on a verified wired connection. Choose **Global Settings → Read amp settings** and check the Global Mute lamp after a successful reply. Turn down Master before unmuting.

Monitor edits stay local. Enabling **Live edits** returns to the amp tone and discards unsent Monitor edits. Save any draft you want to keep before switching. With Live enabled, supported AMP controls change the sound immediately.

## Where AMP names come from

The amp stores settings without text. After reading a bank, the editor can show the matching name and author from the same APP slot or a local catalogue reference. **APP match** and **Reference match** mean all known stored controls agree. **Factory • volume differs** means only channel Volume differs from a [recognized factory entry](libraries.md#optional-reference-memories). A missing or ambiguous match shows the bank and letter. Editing the current tone does not relabel the stored slot.

## Browse banks and presets

**In AMP, PRESET and A–D can change the sound even with Live off.** Save any edits you want to keep. On an eligible wired connection these controls recall directly after the [output checks](device-controls.md#recall-and-power-soak), without another prompt. Recall ends Live and can replace unsaved edits or change volume and power. APP navigation stays local. Switching presets never transfers a library.

- **BANK** stages the same letter in another bank. The pending letter blinks and the sounding preset stays put.
- **A–D** selects that letter in the displayed bank.
- **PRESET** steps one slot from the displayed position, including a staged one. For example, from 1C, BANK up stages 2C. PRESET up then selects 2D. Banks and presets wrap at both ends.

Tap the top red display to open the list. Choose **Preview** to inspect a stored preset locally. Preview stops Live and keeps subsequent steps and letter selections local. Choose **Global Settings → Read current tone** to return to the amp. Where available, **Recall N** in the list loads that preset on the amp.

An identified amp can report a position such as **AMP 24B** (preset 94). You can navigate from it even after editing the tone. Holding Store cannot overwrite a slot based on that hint alone. Without a usable position, the controls open the list.

## Choosing a Store destination

Hold **Store** for three seconds to overwrite the current slot in a writable APP library. To copy elsewhere, tap **Store** once to capture the tone and turn Live off. Switch between APP and AMP if needed. While Store is armed in the editor, **both BANK and PRESET only stage a destination**. Choose A–D or a list entry to submit it. After staging a destination you can also tap the displayed preset number. An armed physical Store blocks recall. Tap Store again or edit a knob to cancel.

To copy your edits, leave Compare off. With Compare on and a known slot, tapping Store captures the saved tone. **Store is disabled while comparing a reported or manually chosen reference.** Exit Compare first.

In Simulator, Store writes directly to the model. Transfer replaces its bank immediately. Holding Store with Compare on restores the previous backup tone immediately when available.

For physical Store, check the destination after two matching bank reads and choose **Store** once. If the AMP slot differs from a previous backup, holding Store can offer to copy the stored AMP tone to APP or, in Compare, review restoring the previous tone. Check the direction and destination before approving. See [session](session.md).

## When the editor asks for confirmation

| Action | What you decide |
| --- | --- |
| Choose an AMP preset from the list | **Preview** keeps navigation local. **Recall N** changes the sounding preset after checks. |
| Store to a physical AMP slot | Check the destination and choose **Store** to replace that preset. |
| Restore a physical AMP bank | Review the number of changed slots and choose **Restore**. Unchanged slots are skipped. |
| Hold Store with Compare off when the stored AMP slot differs from the last backup | Choose **Continue** to replace the matching APP slot with the stored AMP tone. Unsaved panel edits are excluded. With Compare on, Store instead offers to restore the earlier tone to the physical amp. |
| Import a GrandMeister 36 library | Choose **Library → Import** and select a valid `.gm36memory` file. Review the [Power Soak conversion](libraries.md#grandmeister-36-import). Choose **Import copy** to add a Deluxe 40 library or **Cancel** to add nothing. Both choices leave the file and amp unchanged. |
| Delete one or more memories | Check the selection. Each deletion leaves a read-only recovery copy. |
| Save changes over existing memories in Manage presets | Review the local destinations and choose **Save changes**. Saving only a new copy skips this prompt. |
| Leave Manage presets with unsaved edits | Choose **Save**, **Discard** when available, or **Cancel** to keep editing. Saving here skips a second overwrite prompt. |
| Choose Discard with unsaved edits | Confirm **Discard** to drop the pending edits or **Cancel** to keep editing. |

**Direct actions** include AMP faceplate recall, Live edits, Revert, mute, Global EQ, Global Power Soak and selecting a Power Soak level. Holding Store in a writable APP slot also saves immediately. Deleting a preset row in Manage presets supports Undo. Deleting a whole library asks first.

If a stored level will change, the [AMP confirmation](device-controls.md#store-or-restore) lists each affected slot under **Power Soak changes**. For example, **#2 · 1B** shows **5 W → Speaker Off**. A reserved data mismatch blocks the whole transfer. No confirmation requires typing.

## Implementation

| File in lib/ui | Responsibility |
| --- | --- |
| amp_editor.dart | Controlled faceplate, geometry, local gesture state and edit dialogs |
| amp_control.dart | Keyboard, pointer, accessibility actions and timed holds |
| amp_hardware.dart | Drawn selectors, switches, LEDs, knob reflections and speaker icons |
| amp_display.dart | Segmented glyphs, number placement and fallback text |
| amp_help.dart | Anchored landscape callouts and scrollable help |
| preset_menu.dart | Numbered preset list and selection state |
| remote.dart | Host integration and action handling |

## Verification limits

Run `flutter test test/editor_test.dart` for six viewport sizes, keyboard stepping, drag, toggle, direct BPM, value readout, name editing, recall, Store timing and armed destination behavior. The 451 ms fixture verifies that supplying this value displays 133 BPM. It does not establish a physical CC conversion.

Private renders at 1024 × 748 were compared visually to the official screenshots. The controls occupy the corresponding rows and columns. Differences remain in gradients, casing details, typeface, LED reflections, help text and geometry. The compact layout is an adaptation. The [wired monitor and replay](probe-analysis.md#editor-replay) exercise Reverb feedback on one setup. They do not establish pixel identity, official behavior for boundary navigation, armed bank selection or hold timing.

The [screenshot fixtures](../test/goldens/README.md) use Flutter's Roboto test fonts and synthetic parameter values. No official image, preset or app resource is included in the application.

## Landscape settings and navigation

The offline popover follows S5 at 1024 × 748, anchored to the fitted control surface. Tap **Midi channel** to reach the channel selector, routing and WMI controls. In **MIDI connection**, type `simsim` and press Enter outside a text field to reveal **Simulator** for this dialog. Only selecting it switches the connection. On a compact screen, with enlarged text, or during a connection, Global Settings opens the expanded dialog directly. The version row identifies OpenMeister. Default resets local options only.

Tapping a channel or modulation label selects it directly. Historical eight-bit percentages and BPM are rounded after conversion. The Time pointer follows the [three-part dial curve](research.md#dial-geometry) found in GM40Remote 1.1.1.
