# Deluxe 40 device controls and recovery

The wired macOS beta has [command evidence](commands.md) from one GrandMeister Deluxe 40 running firmware 1.16. The initial tests exercised 24 of the 25 controllers in manual §8.3. A [separate external diagnostic](verification.md#december-30-wired-follow-up) sampled all five Power Soak steps and five program numbers. The [Workstation check](verification.md#wired-recall-and-power-soak) exercised both guarded commands. Confirmation screens used synthetic MIDI. MIDI reports establish device responses at tested values. They cannot establish audible results, every controller boundary or behavior on other units.

## Read-only session

Open Global Settings → MIDI connection. In the offline landscape popover, open **Midi channel** first. Choose the input and output. For read-only use, leave Live off and avoid PRESET and A–D, mute, pedal sends, settings changes and transfers. After identifying a wired Deluxe 40, OpenMeister automatically reads amp settings. If the settings stay unknown, choose **Read amp settings** to retry. **Read current tone** refreshes the panel separately.

Use the same wired duplex port for both directions. A valid current tone response starts a model identity check. Look for the Deluxe 40 and firmware under Global Settings. A model reply cannot distinguish two units. Verify the amp and both ports yourself. If identity remains unconfirmed, reconnect. Split ports and recognized wireless connections support monitoring without device writes.

Choose AMP → **Backup selected memory**. Two independent bank reads must match before OpenMeister saves a protected Library copy. Export SysEx to keep the exact frame separately. The backup excludes unsaved panel edits and global settings. Names and authors live in APP memory.

Tap the top red display, choose an AMP slot and select **Preview**. The editor reads the bank if needed. Preview stops Live and keeps subsequent steps local. Incoming knob changes leave the preview intact. Hold **Compare** for all 128 slots. An external controller can still change the amp.

**Monitor** edits stay local. Before enabling **Live edits**, save any changes you want to keep in APP. Live starts from the last observed amp controls and sends none of the draft. An automatic reconnect protects an unsent draft. Choosing **Read current tone** replaces it.

## Recall and Power Soak

Turn down Master. Check that the physical Store light is off and MIDI Learn is off. Stop Compare, leave Store mode and avoid other controllers. Unsaved AMP edits may be lost. The editor blocks Program Change when it detects an armed amp, which could otherwise overwrite a preset.

Use a verified wired connection. Read the current AMP tone and full settings. Match the APP MIDI channel to the amp’s receive channel unless the amp accepts Omni. For recall and any nonzero wattage, verify that a suitable cabinet is connected. The speaker-jack signal detects a plug at the head and cannot verify the cabinet or load.

- **[PRESET and A–D](editor.md#browse-banks-and-presets)** recall directly after checks. BANK only stages a bank. For a manual choice, tap the top red display and select a slot. **Preview** stays local. **Recall N** loads the preset on the amp. Recall can change volume and output power. On one amp, [global EQ](verification.md#global-eq-across-recalls) sometimes shifted by one native step.
- **Power Soak** changes the current output setting independently of Global Mute. Tap a wattage label or **Speaker Off** to apply it directly. Tap the dial or choose **Set amplifier Power Soak** in Global Settings to open the level picker. Selecting a level applies it immediately. Only **Speaker Off** (CC30 value 0) permits a missing jack signal and does not require a cabinet.

Both actions stop Live edits. The app compares a fresh status report with the initial settings before sending. It then checks two matching panel reads at the requested slot for recall or one panel at the requested step for Power Soak, followed by a final status check. A second program announcement during panel verification stops the check, even for the same number. If a check fails, stop and read the current tone and settings again. A missing reply does not mean the amp stayed unchanged. See [output checks](commands.md#output-checks).

## Sound and settings

- Turn down Master and check that Store is off. Read the current tone and enable **Live edits**. The 21 [Live controllers](../lib/midi/live_controllers.dart) include all four amp channels via CC 31. MIDI routing uses a separate channel setting. A known channel mismatch also blocks Global Mute and pedal commands. Match the APP channel to AMP and read the settings again.
- **Audition APP slot** loads the APP tone directly into the simulator. On a verified wired Live connection, tapping it starts the audition immediately. This can change volume. The editor refreshes the full configuration and sends the amp channel first. OpenMeister checks Global EQ before sending Resonance or Presence and skips each unless EQ is local. The measured audition used the 19-command global EQ path. The wired audition skips Power Soak and preset writes, then reads the panel and turns Live off. An interruption may leave some changes applied.
- **Global Mute** works with Live off. A dark button requests mute. A lit button requests unmute. Turn down Master before unmuting. If the fresh settings already match your request, nothing is sent. Otherwise OpenMeister turns Live off, sends CC 9 once and checks the result. After an interruption, read the amp settings again. One unit remained muted after MIDI commands changed the amp channel and channel Volume. The manual describes release on channel or volume changes. A dark lamp can indicate unknown state. Check settings before playing.
- **APP MIDI channel**, **APP Omni mode** and **Reset APP defaults** affect local options. In **Edit amplifier settings**, choose **Apply changes** to send AMP channel and Omni together. A changed preflight configuration stops the command. Matching readback updates both APP routing options.
- **Global EQ** and **Global Power Soak** are separate switches under **AMPLIFIER**. Both switches and individual amp defaults apply immediately. Each change checks the settings before and after the write. Earlier headless Workstation checks read back both modes on one amp. Earlier confirmation screens used synthetic MIDI.
- **Keep Speaker Off without a cabinet.** Changing Global Power Soak may enable speaker output. The app requires a positive speaker status flag. Check the actual cabinet connection yourself. Choose **Recheck speaker jack** to request fresh settings without sending an edit. A change in the jack signal makes the last wattage uncertain. The app can recheck the tone when idle. If controls stay locked, save any draft, choose **Read current tone** and check the amp settings. The plug signal cannot verify a cabinet or its load.

## Store or restore

Tap **Store** to freeze a source and turn off Live, choose AMP and pick a destination by letter, display or list. Tap Store again to cancel. Editing a control also cancels the selection. Holding Store while choosing a destination has no effect. To store to the known current slot, hold Store for three seconds while unarmed. If the slot differs from the previous backup, [Compare determines the copy direction](session.md#audition-and-comparison). **Transfer APP memory to AMP** uses the selected stored library or backup.

Store saves the selected tone’s Power Soak level. Restore uses the levels from the saved APP library or backup. The preset write sends no command to change current output, recall a preset or edit global settings. A later recall can use the new level when Global Power Soak is off.

Store and ordinary APP transfers keep each destination’s reserved bits. A raw backup with different reserved bits blocks the whole transfer. Choose **Compare changes** to inspect it.

After two matching bank reads, the editor saves a protected backup. Review the direction and destination. **Power Soak changes** lists each affected preset by number, bank and letter with its old and new levels. Choose **Store** for one preset or **Restore** for a bank. This is the only confirmation. Canceling leaves the backup intact.

Before writing, the bank must still match. Each changed slot receives another addressed check, then a write, positive acknowledgement and matching readback. Completion requires all 128 slots to match. Read the current tone again.

One wired Deluxe 40 passed a [single-slot restore](command-replay.md#store-and-restore-replay) and a [full bank restore](verification.md#full-bank-restore). Both tests kept stored power levels unchanged. Changing stored levels, interrupting writes and power-cycle persistence remain unverified on hardware.

## Interruption

Stop transfer prevents further writes. A command already handed to a driver may have reached the amp. Leave the original backup intact. Reconnect the same amp and ports, then open Global Settings → Transfer history. Select the attempt to compare the original and intended banks with a fresh read. Applied slots match the target, unchanged slots still match the original, and conflicts require manual review. Changes outside the planned slots also count as conflicts.

If all 128 slots matched but saving transfer history failed, keep the backup and avoid repeating the transfer. Do not assume a timeout indicates failure to write. There is no automatic rollback, retry or continuation. A new transfer requires a new review. An unavailable journal or corrupt checkpoint cannot establish success. Retain external copies before clearing app data.

## Expression pedals

**Global Settings → Expression pedals** shows the last input for CC 7 (Volume) and CC 20 (Gain). Echoes are possible. Changing the MIDI channel or Omni mode clears the old readings. Drag in the simulator to play. On an eligible wired route, drag to stage a value. Check the channel and tap **Send** with the displayed value, for example **Send 64**. There is no further prompt. Other routes show input only.

MIDI emulation at 126 and 127 changed the reported level. Even 127 did not reliably restore the starting value. The amp reports Gain or Volume without an exact pedal position. A physical pedal and FSM-432 remain unverified.

## Compare Memories

In Library, choose **Compare with active** from another memory’s menu. The memory names stay above their columns as you scroll. The active library appears on the left and the other library on the right. When checking a bank, AMP appears on the left and the APP library or transfer target on the right. Comparing never switches libraries or authorizes a transfer.

The view is read-only. Each slot shows how many fields differ. Expand it to compare the right column with the left.

- A green up arrow means the value on the right is higher. A red down arrow means lower. Hover or press and hold for the difference. Levels are compared at native precision even when percentages match. **Show exact values** is on by default. Turn it off to hide the stored steps beside the percentages.
- Noise Gate, Boost and FX loop show **Off** in gray and **On** in blue. Channel changes and switches to or from **Silent** have no direction.
- **All changes** filters by **Increased**, **Decreased** or **Other**. **All controls** groups fields under **Amp** (including Boost and Noise Gate), **EQ**, **Effects** (including FX loop), **Power Soak** and **Details** (names, authors and reserved bits). A field must match both filters.

Search the remaining slots by preset name, author, control, value, bank and letter (`32D`) or exact slot (`#128`). A single match opens automatically. **Expand all** and **Collapse all** apply only to matching slots. Select values to copy them.

Use the info button to see what the comparison includes. Delay displays milliseconds. Modulation type and rate appear separately. Only library comparisons include names and authors. Archive precision beyond a hardware step, read-only flags and library-level metadata are outside this comparison. Reserved bytes are compared only between complete raw frames.
