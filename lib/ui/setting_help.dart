import 'package:material_ui/material_ui.dart';

/// Keep explanations shared between the compact popover and full settings.
enum SettingHelp {
  appOmni(
    'APP Omni mode',
    'On listens for incoming MIDI controls on all 16 channels. Off listens only on the selected channel. Leave it off when your amp and app use the same channel.\n\nOutgoing edits still use the selected channel. This does not change the amp’s Omni setting.',
  ),
  appChannel(
    'APP MIDI channel',
    'Choose the channel OpenMeister uses to send controls. Match the amp’s receive channel unless the amp has Omni on. With APP Omni off, the app listens on this channel too. Changing the app channel turns off Live edits.',
  ),
  ampOmni(
    'AMP Omni mode',
    'On lets the amplifier receive controls on all 16 channels. Off limits it to the amp’s selected channel. Use Off to keep other instruments on the same MIDI connection from controlling the amp. Tap Apply changes to send the new routing.',
  ),
  ampChannel(
    'AMP MIDI channel',
    'This is the amplifier’s channel. With AMP Omni off, send controls on this channel. Changing it can interrupt communication. Check the channel before tapping Apply changes.',
  ),
  live(
    'Live edits',
    'Off keeps edits in the editor. Save your draft before turning Live on. Turning it on discards unsent Monitor edits and restores the last known amp values. Further AMP edits go to the amp immediately and can change volume. Live never stores a preset automatically.',
  ),
  appEq(
    'Keep EQ across presets',
    'Keep the current Presence and Resonance when you select another preset in the app. Bass, Mid and Treble still follow the preset. Turn this off to load each preset’s saved Presence and Resonance. This switch only affects the app.',
  ),
  appSoak(
    'Keep Power Soak across presets',
    'Keep the current Power Soak value when you select another preset in the app. Turn this off to load the power setting saved in each preset. This switch does not change the amplifier’s output or global settings.',
  ),
  eq(
    'Global power amp EQ',
    'Keep Presence and Resonance the same when switching presets. Off uses the values saved in each preset. On a verified wired connection, tapping this switch changes the amp directly.',
  ),
  soak(
    'Global power soak',
    'Use one output power setting across presets. Off uses each preset’s power setting. Changing this mode can enable speaker output. Keep Speaker Off without a cabinet. Check the cabinet before tapping Turn on or Turn off. Recheck reads the amp’s settings. The amp detects a plug at its speaker output. It cannot tell whether the other end is connected to a suitable cabinet.',
  ),
  connection(
    'MIDI connection',
    'Input receives messages from the amp’s MIDI OUT. Output sends to the amp’s MIDI IN. For Live edits select the same two-way wired interface in both menus. An open MIDI port alone does not confirm the amp.',
  ),
  monitor(
    'Monitor only',
    'The app can receive MIDI messages. Live editing needs a verified Deluxe 40 and a current tone. Check both cable directions and choose Read current tone.',
  );

  const SettingHelp(this.title, this.body);
  final String title;
  final String body;

  /// Keep the control and its help dialog under the same name.
  SettingLabel get label => SettingLabel(title, this);
}

/// A separate tap target so asking for help never toggles the setting.
class SettingLabel extends StatelessWidget {
  const SettingLabel(this.label, this.help, {super.key});
  final String label;
  final SettingHelp help;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: Text(label)),
      IconButton(
        tooltip: 'About ${help.title}',
        icon: const Icon(Icons.help_outline, size: 19),
        color: const Color(0xff247ac6),
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(help.title),
            content: SizedBox(width: 350, child: Text(help.body)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Got it'),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}
