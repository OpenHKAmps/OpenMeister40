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

**Hold Compare for three seconds** with AMP or Simulator connected to read all 128 stored presets and compare them with the saved APP library. Search by slot, bank and letter (such as `24B`), name or control. Expand a row to see and copy the before and after values.

## APP, Monitor and Live

APP edits the selected local library. Its **Global Mute** switch only changes local state. To control amplifier mute, select AMP on a verified wired connection. Choose **Global Settings → Read amp settings** and check the Global Mute lamp after a successful reply. Turn down Master before unmuting.

Monitor edits stay local. Enabling **Live edits** returns to the amp tone and discards unsent Monitor edits. Save any draft you want to keep before switching. With Live enabled, supported AMP controls change the sound immediately.

## Where AMP names come from

The amp stores settings without text. After reading a bank, the editor can show the matching name and author from the same APP slot or a local catalogue reference. **APP match** and **Reference match** mean all known stored controls agree. **Factory • volume differs** means only channel Volume differs from a [recognized factory entry](libraries.md#optional-reference-memories). A missing or ambiguous match shows the bank and letter. Editing the current tone does not relabel the stored slot.

## Choosing a Store destination

The screen numbers presets from 1 to 128. **AMP 24B** is a position hint from the amp for bank 24, button B (preset 94). It can appear even when the current tone differs from the stored preset. With a hint or dashes instead of a confirmed slot, the arrows open the picker. Holding Store cannot select a destination from a hint.

With a known slot, **BANK** stages the same letter in a different bank. The lower displays change and the pending letter blinks. The upper display and the current tone stay put. Choose **A–D** to select a slot or press Escape to cancel browsing. **PRESET** steps from the displayed position. Both arrows wrap at each end.

In a writable APP library, hold **Store** for three seconds to overwrite the current slot. To choose another destination, tap **Store** once. This captures the source tone and turns off Live. Switch between APP and AMP if copying across memories. Use the arrows to stage a destination. The picker opens at the staged slot. Choose A–D, a list entry or the displayed preset number to submit it. Tap Store again to cancel. A new knob edit also cancels the staged copy.

For physical Store, check the destination after two matching bank reads and choose **Store** once. If the AMP slot differs from a previous backup, holding Store can offer to copy the stored AMP tone to APP or, in Compare, review restoring the previous tone. Check the direction and destination before approving. See [session](session.md).

## When the editor asks for confirmation

| Action | What you decide |
| --- | --- |
| Select a physical AMP slot | **Preview** keeps the current sound. **Recall** switches the amp immediately and can replace unsaved edits. The slot picker is the only prompt. |
| Store to a physical AMP slot | Check the destination and choose **Store** to replace that preset. |
| Restore a physical AMP bank | Review the number of changed slots and choose **Restore**. Unchanged slots are skipped. |
| Hold Store with Compare off when the stored AMP slot differs from the last backup | Choose **Continue** to replace the matching APP slot with the stored AMP tone. Unsaved panel edits are excluded. With Compare on, Store instead offers to restore the earlier tone to the physical amp. |
| Import a `.gm36memory` library from the other model | Review the Power Soak conversion and choose **Import copy**. The source file stays intact. |
| Delete one or more memories | Check the selection. Each deletion leaves a read-only recovery copy. |
| Save changes over existing memories in Manage presets | Review the local destinations and choose **Save changes**. Saving only a new copy skips this prompt. |
| Leave Manage presets with unsaved edits | Choose **Save**, **Discard** when available, or **Cancel** to keep editing. Saving here skips a second overwrite prompt. |
| Choose Discard with unsaved edits | Confirm **Discard** to drop the pending edits or **Cancel** to keep editing. |

**Direct actions** include Live edits, Revert, mute, Global EQ and selecting a Power Soak level. Holding Store in a writable APP slot also saves immediately. Deleting a preset row in Manage presets supports Undo. Deleting a whole library asks first.

The [transfer checks](device-controls.md#store-or-restore) can show backup progress or block a write because of a Power Soak or reserved data mismatch. These messages never offer an override. No confirmation requires typing.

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
