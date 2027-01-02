import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart';
import '../midi/live_controllers.dart';
import 'guide_search.dart';

/// GrandMeister Deluxe 40 offline guide.
class AmpGuide extends StatelessWidget {
  const AmpGuide({super.key});

  @override
  Widget build(BuildContext context) =>
      GuideSearch(title: 'Amp guide', topics: _topics);
}

// Original summaries. Source labels distinguish app workflows from amp behavior.
final _topics = [
  const GuideTopic(
    'GrandMeister Deluxe 40',
    'Amplifier manual 1.3 · §§2.1–2.4',
    'A preset can sound different from the knob positions you see. Moving a physical knob changes the sound. The Store light marks the point where that knob matches the saved value. Master volume stays under physical control.',
  ),
  const GuideTopic(
    'Connect MIDI or try the simulator',
    'OpenMeister · Getting started',
    'Open Global Settings → Midi channel → MIDI connection. On compact screens, with enlarged text or while connected, choose MIDI connection directly in Global Settings.\n\n'
        'To practice with a virtual amp, type simsim and press Enter in the MIDI connection dialog, outside any text field. Select Simulator to disconnect physical MIDI and try backup and restore with sample presets. Transfer replaces the simulator bank immediately. Use Compare first to inspect differences. Closing the dialog hides the shortcut again.',
  ),
  const GuideTopic(
    'Monitor a wired amplifier',
    'OpenMeister · Experimental hardware support',
    'Choose Connect amp above the editor. Use a two-way interface that passes SysEx. In a supported browser, allow MIDI and SysEx access. To choose ports manually, open MIDI connection, choose Find MIDI devices, select Input from amp and Output to amp, then Connect MIDI.\n\n'
        'Confirm the ports and amp. In Global Settings, use Read current tone and Read amp settings. For read-only use, keep Live edits off and use only the read and comparison controls.\n\n'
        'If the interface disconnects or the wired amp stops replying, the bar counts down five seconds before each of three retries. Disconnect cancels the countdown. If Connection lost appears, check both MIDI cables and choose Retry.',
  ),
  const GuideTopic(
    'Monitor only or wired controls',
    'OpenMeister · Wired MIDI beta',
    'Use the same wired two-way MIDI port for input and output. After a current tone reply, OpenMeister requests the Deluxe 40 identity. Check Firmware in Global Settings. The reply identifies the model only.\n\n'
        'If identity is unconfirmed, check both ports and reconnect. Split ports and recognized wireless routes are monitor only. APP edits, AMP preview, backup and comparison remain available.',
  ),
  const GuideTopic(
    'Live edits and hardware checks',
    'OpenMeister · Wired MIDI beta',
    'Save any draft you want to keep first. Enabling Live edits discards unsent Monitor edits and restores the last known amp values in the editor.\n\n'
        'Turn down Master and check the physical Store light is off. Read the current tone and enable Live edits in Global Settings. AMP edits now affect the sound. The 21 Live controls include Clean, Crunch, Lead and Ultra through the channel selector.\n\n'
        'If the amp reports an open MIDI menu or global menu, test mode or power failure, Live turns off. Check the amp and wait for the status to clear before enabling Live again.\n\n'
        'On one amp with firmware 1.16, tests exercised 25 of 25 manual controllers. A separate MIDI check covered all five Power Soak settings. All 128 presets were changed and restored on that amp. Two final reads matched the original bank. Audio and recovery after an interruption remain unverified.',
  ),
  const GuideTopic(
    'APP and AMP memory',
    'OpenMeister · Editing',
    'APP edits the selected library on this device. AMP shows the simulator or connected amplifier. Tap either red display to select a slot. Hold it for three seconds or press Shift + Enter to edit an APP name or artist. Press Return to save the text. Names stay in the library. AMP labels use saved controls from the last bank read. A matching APP slot or local reference can supply a name. A factory match can differ in Volume when the display says so.\n\n'
        'Store tone edits before changing slots. Drag a knob up or right to increase it. Use Tab and arrow keys for fine adjustment. Levels have 256 steps, so one step can leave the displayed percentage unchanged. Compare locks tone edits while showing the saved values. Double-tap a dial or press Home to set it to its minimum (51 ms for Delay Time). Live edits go to the amp. Press Enter or Space to operate a switch.',
  ),
  const GuideTopic(
    'Bank and preset numbers',
    'Amplifier manual 1.3 · §§2.2–2.4',
    'There are 32 banks of four sounds. Bank 1 holds presets 1–4 and bank 32 holds 125–128. A, B, C and D select the four slots in order. BANK stages a bank and blinks the pending letter until you choose A–D. PRESET steps from the displayed position. Both wrap at the ends. AMP 24B means the amp reports bank 24, button B (preset 94). The live tone can differ from the stored preset. To store, choose a destination explicitly. A MIDI program change normally recalls a sound. If Store is armed on the amp, a program change can overwrite the destination.',
  ),
  const GuideTopic(
    'Channels, gain and boost',
    'Amplifier manual 1.3 · §3',
    'Choose Clean for headroom, Crunch for overdrive, Lead for more compression or Ultra for high gain. Gain changes preamp saturation. Boost emphasizes different frequencies in each channel. Use channel Volume to balance sounds against one another.',
  ),
  const GuideTopic(
    'Preamp and power amp EQ',
    'Amplifier manual 1.3 · §§3, 5, 8.2',
    'Bass, Mid and Treble shape the preamp tone. Resonance and Presence affect the low and high response of the power amp. Global EQ keeps the same Resonance and Presence across presets.',
  ),
  const GuideTopic(
    'FX Access and reverb',
    'Amplifier manual 1.3 · §4',
    'When FX Access flashes, the front panel channel knobs edit delay and modulation. Reverb remains available in either mode. Moving Modulation Intensity, Delay Level or Reverb above zero in the editor enables that effect. Turning the level fully down bypasses it. Tap the effect switch to bypass it without moving the knob. Store saves a bypassed effect at zero. On a verified wired connection, the editor rechecks the amp when a physical level change conflicts with the switch indicator. Raising Reverb also extends the decay. On the amp, turning Reverb, Delay Level or modulation Intensity fully down bypasses that effect.',
  ),
  const GuideTopic(
    'Delay and tap tempo',
    'Amplifier manual 1.3 · §§4, 8.3',
    'Level sets the strength of repeats. Feedback changes how long they continue. Time sets the interval from 51 to 1360 ms. Turn Time, tap the BPM display to type a tempo, or tap TAP TEMPO at least twice. The editor picks the nearest of 256 positions. At 100 BPM the display reads 600 ms. Changing Time leaves bypass alone.\n\nThe editor averages up to four intervals. A pause of two seconds starts a new series. A change over 25% from the average uses the latest interval immediately. The FSM-432 uses the interval between taps when delay is active. A standard MIDI CC4 has 128 steps.',
  ),
  const GuideTopic(
    'Modulation speed and intensity',
    'Amplifier manual 1.3 · §4',
    'The physical Mod Type knob allocates a quarter of its travel to each of Chorus, Flanger, Phaser and Tremolo. Within each range, turning clockwise increases rate. Intensity blends in more of the effect.',
  ),
  const GuideTopic(
    'FX loop and noise gate',
    'Amplifier manual 1.3 · §§4, 6',
    'FX Loop switches the serial path through Send and Return. Noise Gate suppresses noise between notes. Its on/off state is programmable. The rear Hard/Soft knob sets the response.',
  ),
  const GuideTopic(
    'Power Soak and mute',
    'OpenMeister · Wired MIDI beta · Manual 1.3 §§5, 8.2–8.3',
    'Global Power Soak overrides the settings stored with presets. Speaker Off and Global Mute are separate. The manual describes mute release on volume or channel changes. One wired amp stayed muted after MIDI changes to both. Check the current state before playing.\n\n'
        'In APP, Global Mute changes only the local indicator. In AMP, turn down Master before unmuting. On a verified wired connection, one tap checks the latest amp settings. If the amp already matches your request, no change is sent. Otherwise the editor turns off Live edits, sends the change and checks the result. A dark lamp can mean the mute state is unknown. Choose Read amp settings to check.',
  ),
  const GuideTopic(
    'Wired MIDI and Omni',
    'Amplifier manual 1.3 · §§2.2, 6, 8.1',
    'Two-way operation needs an input and an output. The amp’s MIDI Out/Thru forwards incoming messages. Avoid routing them back into the input. With Omni off, match the controller to the amp’s MIDI channel. The factory setting is channel 1 with Omni on.',
  ),
  const GuideTopic(
    'WMI-1 wireless interface',
    'WMI-1 product guide · Amplifier manual 1.3 §2.6',
    'The WMI-1 can provide its own Wi-Fi network or join one using WPS. The original iPad setup uses WMI Connect. The extra MIDI input accommodates a foot controller. A Wi-Fi connection alone does not confirm a working MIDI route.',
  ),
  const GuideTopic(
    'Connect WMI-1 over Wi-Fi',
    'OpenMeister · Experimental wireless MIDI',
    'Join the module’s network or the same home Wi-Fi. Close WMI Connect if it owns the link. Under MIDI connection, expand WMI-1 setup and troubleshooting. Choose Find WMI-1 on Wi-Fi or Listen after WPS.\n\n'
        'Check the host and TCP port before choosing Connect WMI-1. You can enter them manually if discovery fails. Verify the current tone before relying on the link. WMI-1 is monitor only. Direct sockets are unavailable on web.',
  ),
  const GuideTopic(
    'FSM-432 footswitch and expression pedals',
    'Amplifier manual 1.3 · §§2.3, 8.3',
    'In Preset mode the Mk III flashes a pending bank until you choose A–D. Stompbox mode switches channels directly and disables Tap. Control 1 and 2 accept switches or expression pedals. CC 7 controls pedal volume and CC 64 switches Boost. A footswitch can change the amp even with Live off. We tested simulated MIDI messages. A physical FSM-432 remains untested.',
  ),
  const GuideTopic(
    'Emulate an expression pedal',
    'OpenMeister · Wired MIDI beta · Global Settings → Expression pedals',
    'CC 7 controls Volume and CC 20 controls Gain. Last input may include MIDI echoes. In the simulator, drag to play. On a verified wired connection, drag to stage a value. Check the channel and position. Tapping Send 64, for example, sends position 64 immediately.\n\n'
        'The amp has no exact pedal position readback. Even at 127, Gain or Volume may differ from the starting level. These tests used MIDI emulation. Physical pedals remain untested.',
  ),
  const GuideTopic(
    'Revert or redo tone edits',
    'OpenMeister · Revert',
    'Hover or hold Revert to preview changes. Tap once to return edited controls to their values before the first edit. Redo reverses that action until you make a new edit. Leave Compare and cancel Store first.\n\n'
        'APP and Monitor changes stay local. With Live enabled the amp sound and volume can change immediately. MIDI controller resolution can introduce rounding. Revert never stores presets or sends power or mute commands. Reading the current tone or ending Live clears AMP history. The amp’s Modified flag can stay on after you restore the original values. Use Compare to check for differences.',
  ),
  const GuideTopic(
    'Store and copy presets',
    'OpenMeister · Saving',
    'In a writable APP library, hold Store for three seconds to save the current slot. In AMP, holding Store requires a known slot. For an unknown slot or a different destination, tap Store once. This captures the source tone and turns off Live edits. Select APP or AMP. While Store is on, BANK and PRESET browse destinations. Choose A–D or a list entry to continue. Tap Store again or edit a knob to cancel the copy.\n\n'
        'Store saves each bypassed effect at zero. Turn on Modulation, Delay or Reverb before saving to keep its level.\n\n'
        'MIDI Learn is the amp’s Store mode. Simulator saves directly. On a wired amp, two matching bank reads create a protected backup. Review the destination and any change to its stored Power Soak level, then tap Store to overwrite that slot.',
  ),
  const GuideTopic(
    'Artist libraries and factory presets',
    'OpenMeister · Library',
    'Open Library → Preset catalogue using the music icon. Download an artist bank or choose a saved file. Under Factory presets, choose a bank file or connect a verified wired Deluxe 40 and tap Read factory presets from amp. This adds a protected copy of all 128 factory tones without changing your stored presets. The PDF is a visual reference. Duplicate a protected bank before editing it.\n\n'
        'Library → Import also accepts .gm40memory libraries, .gm40 text banks, single .gmp presets and complete .syx backups. Select a memory, then tap the red display to choose a named tone. The official iPad app on Mac opened and exported one test library. Exchange on a physical iPad remains untested.\n\n'
        'Choose Library → Import and select a .gm36memory file. Review Power Soak. 18 W becomes 20 W and 36 W becomes 40 W. Choose Import copy to add the library or Cancel to add nothing. The file and amp stay unchanged.',
  ),
  const GuideTopic(
    'Export or delete several memories',
    'OpenMeister · Library → Select',
    'Choose memories and tap Export. A single memory saves as a .gm40memory file. Desktop and web bundle several files into a ZIP. Extract it before importing. On iOS and Android, share the files together. Use Export SysEx separately for an exact AMP backup.\n\n'
        'To delete several memories, select only inactive, writable memories and review the list. Each deletion leaves a protected recovery copy. Duplicate that copy to edit it.',
  ),
  const GuideTopic(
    'Organize libraries and build a set',
    'OpenMeister · Library → Manage',
    'Drag a source preset to a destination or tap the two slots in order. Drag within the destination to reorder presets. Choose Rename to edit the preset name, artist credit or both.\n\n'
        'Edits apply immediately to the draft. Insert and Duplicate push slot 128 out of the list. Use Undo in the library tools before saving to reverse one edit at a time in the visible destination. Save reviews existing destinations. Save As creates a separate copy of the current draft and includes other pending destinations. Discard abandons pending edits. A partially completed save can leave earlier destinations on disk.',
  ),
  const GuideTopic(
    'Back up all 128 slots',
    'OpenMeister · Backup selected memory',
    'Choose APP for a local library copy or AMP for the connected bank. Tap Backup selected memory. For a physical AMP, OpenMeister requires two matching full-bank reads. The backup excludes unsaved panel edits and global settings.\n\n'
        'Keep a separate copy. Open the backup’s Library menu and choose Export SysEx to preserve the exact received bytes. Duplicate the backup to create an editable library. Keep the original intact.',
  ),
  const GuideTopic(
    'Compare two saved libraries',
    'OpenMeister · Library → Compare with active',
    'Open the menu of a library other than the active one and choose Compare with active. Compare Memories shows the active library on the left and the selected library on the right. Search by slot (#128), bank position (32D), name, author, control or value. Expand a preset to see only the differences. A single match opens automatically.\n\n'
        'In a bank review, AMP is on the left and the target is on the right. The info button explains which fields are compared. Comparing reserved bits requires two raw banks.',
  ),
  const GuideTopic(
    'Compare Memories filters and colors',
    'OpenMeister · Library and AMP',
    'Compare Memories is read-only. A green up arrow means the value on the right is higher. A red down arrow means lower. Hover or press and hold to see the difference. Levels use native precision even when percentages match. Show exact values is on by default. Turn it off to hide the stored steps beside the percentages.\n\n'
        'Noise Gate, Boost and FX loop show gray for Off and blue for On. Channel changes and switches to or from Silent have no direction.\n\n'
        'Use All changes to filter by Increased, Decreased and Other. Open All controls to choose Amp (including Boost and Noise Gate), EQ, Effects (including FX loop), Power Soak or Details (names, authors and reserved bits). Fields must match both filters. Search the remaining slots. Expand all and Collapse all affect only matching slots.',
  ),
  const GuideTopic(
    'Compare a preset or bank',
    'OpenMeister · Compare',
    'Tap Compare to see stored values. If the amp gives no position, choose a preset for comparison. A reported position or manual choice is a temporary reference. It cannot confirm the sounding preset. Store is disabled until you exit this comparison. Orange rings identify differences. Tap again to return to the edit. Hold Compare to review differences across all 128 slots without writing.\n\n'
        'If the AMP slot differs from a previous backup for this connection, Compare can show the earlier tone. Holding Store with comparison off offers to copy the stored AMP tone to APP. With comparison on, holding Store restores the previous slot immediately in Simulator. A physical restore requires review.',
  ),
  const GuideTopic(
    'Preview, recall and audition',
    'OpenMeister · Wired MIDI beta',
    'In AMP, PRESET and A–D recall immediately, even with Live edits off. BANK only stages a bank. A recall ends Live edits, replaces unsaved changes and can change volume or power. Check the cabinet and make sure the physical Store light is off.\n\n'
        'To browse silently, tap the red name display, choose a slot and select Preview. The arrows and A–D stay local until you use Read current tone. To recall from the list, choose Recall instead. A physical Program Change can overwrite a preset on an armed amp. OpenMeister checks two tone replies and the amp settings after recall.\n\n'
        'For Audition APP slot, choose the simulator or enable Live edits on a verified wired connection. On AMP, tapping Audition APP slot can change sound and volume immediately. OpenMeister refreshes settings first and skips Resonance and Presence if global EQ is on. It sends no Power Soak or preset writes. After interruption, read the current tone again.',
  ),
  const GuideTopic(
    'Amplifier setup and output power',
    'OpenMeister · Wired MIDI beta',
    'Reset APP defaults affects local options only. In Edit amplifier settings, select a MIDI channel and Omni mode, then tap Apply changes. The Global EQ switch changes the amp directly. Under Review amp defaults, choosing channel 1 with Omni on or Global EQ off applies that default immediately. OpenMeister checks settings before and after sending.\n\n'
        'Global Power Soak needs a suitable cabinet. Check both ends of the cable and the physical Store light. Switching Global Power Soak or selecting its default applies immediately. To change the level, choose Set amplifier Power Soak and select a level. Keep Speaker Off without a cabinet. The jack indicator cannot verify the far end.',
  ),
  const GuideTopic(
    'Transfer or restore a bank',
    'OpenMeister · Wired MIDI beta',
    'Select an APP library or protected backup. Hold Compare to check differences. In Simulator, Transfer replaces the bank immediately. On a wired amp, Transfer APP memory to AMP saves a backup from two matching reads. Check the destination and changed slots before tapping Restore. OpenMeister writes only changed slots and verifies all 128. Read current tone afterward.\n\n'
        'The review shows each Power Soak change by slot, with the saved level first and the proposed level second. Store and Restore save these levels with the presets. Global Power Soak overrides them on recall.\n\nA reserved data mismatch blocks the entire transfer. Choose Compare changes. Use a compatible backup or Store individual presets to preserve the destination’s reserved bits.',
  ),
  const GuideTopic(
    'Recover an interrupted transfer',
    'OpenMeister · Global Settings → Transfer history',
    'Stop transfer prevents further writes. A command already sent may still take effect, even after a timeout. Keep the original backup. Reconnect the same amplifier and ports, open Transfer history and select the attempt to compare with a fresh read.\n\n'
        'Check applied, unchanged and conflicting slots before deciding what to do. There is no automatic rollback or resume. A new transfer needs a new review.',
  ),
  const GuideTopic(
    'MIDI controller lookup',
    'OpenMeister · Reading the chart',
    'Enter a number such as 31, CC31 or CC #31 to find one controller. Add words to narrow the result. The first 25 rows cover manual §8.3. The last three describe third-party reports. The table shows editor ranges. Full hardware boundaries remain unverified.',
  ),
  for (final parameter in parameters)
    GuideTopic.controller(
      parameter,
      parameter.choices.isEmpty
          ? 'MIDI control change · Amplifier manual 1.3 §8.3'
          : 'Manual 1.3 §8.3 · OpenMeister ranges',
      note: [
        if (liveControllers.contains(parameter.cc))
          'Available in Live edits on a verified wired MIDI connection.',
        ?_controllerNote(parameter),
      ].join(' '),
    ),
  const GuideTopic(
    'CC 16 · Preset indication',
    'Third-party observation · HughAndKettle · Outside manual §8.3',
    'CC 16 reportedly identifies a preset after Store. The wired test observed a separate SysEx report. OpenMeister reads values 0–127 as slots 1–128. This indication alone cannot confirm the stored contents.',
    cc: 16,
  ),
  const GuideTopic(
    'CC 36 · Delay fine step',
    'OpenMeister · Wired Deluxe 40 · Firmware 1.16',
    'After CC 4, CC 36 values 0–63 select the lower delay step and 64–127 select the upper step. Six pairs sent from a computer matched the amp’s reported values. We haven’t tested taps on a physical FSM-432.',
    cc: 36,
  ),
  const GuideTopic(
    'CC 80 · Store indication',
    'Third-party observation · HughAndKettle · Outside manual §8.3',
    'Pressing Store reportedly sends 127. OpenMeister treats 64–127 as armed and blocks live edits. The threshold is inferred. A missing message cannot guarantee that Store is off. Check the physical light before recalling a preset.',
    cc: 80,
  ),
];

String? _controllerNote(AmpParameter parameter) => switch (parameter.cc) {
  1 => 'Zero modulation intensity bypasses the effect.',
  4 =>
    'Delay spans ${delayMsForRaw(0)}–${delayMsForRaw(127)} ms. A tap can round to a nearby MIDI step. Stored tones can carry finer timing.',
  7 => 'Pedal Volume can differ from the starting level even at 127. CC 57 controls channel volume directly.',
  9 => 'Global Mute stays local in APP. In AMP on a verified wired connection, one tap checks a 16-byte settings report. Sending a change turns off Live edits. Check mute after channel or volume changes. Speaker Off is separate. The switch threshold is inferred.',
  12 => 'Each sector also controls rate. Use CC 26 to adjust speed within the active effect.',
  20 => 'Pedal Gain can differ from the starting level even at 127. CC 56 controls Gain directly. The full response curve is unverified.',
  24 || 25 => 'Global power amp EQ can override this value across presets.',
  26 =>
    'The active modulation effect has 64 speed steps. CC 12 selects its type.',
  28 || 29 => 'The minimum level bypasses the effect.',
  30 => 'Silent means Speaker Off. These sectors follow the H&K MIDI chart. Global Power Soak can override a preset. Selecting a physical output level applies it immediately. A knob drag cannot send CC 30.',
  31 => 'Selects the preamp channel within a tone. MIDI routing channels are set separately.',
  52 => 'The H&K MIDI guide gives conflicting switch directions. OpenMeister follows its range table. A zero effect level still bypasses modulation.',
  53 || 64 => 'The H&K MIDI guide lists 64 in both ranges. OpenMeister interprets it as On.',
  54 => 'The reverb level must be above zero for the effect to be audible.',
  56 => 'Direct gain. CC 20 is the soft pedal control.',
  57 => 'Direct channel volume. Master stays under physical control. CC 7 is the soft pedal control.',
  63 =>
    'The rear Hard/Soft response control has no documented MIDI assignment.',
  _ => null,
};
