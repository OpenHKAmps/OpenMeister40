import 'package:material_ui/material_ui.dart';

import '../midi/transport.dart';

/// Shared messages for the connection bar and the MIDI picker. Opening help
/// never scans devices or requests browser permission.
extension MidiAccessMessage on MidiAccessIssue {
  String get detail => switch (this) {
    MidiAccessIssue.unsupported =>
      'This browser supports offline editing only.',
    MidiAccessIssue.denied => 'Allow MIDI in your site settings, then retry.',
    MidiAccessIssue.unavailable => 'Check your MIDI interface, then retry.',
  };

  Future<void> showHelp(BuildContext context) async {
    if (this == MidiAccessIssue.unavailable) return;
    final blocked = this == MidiAccessIssue.denied;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(blocked ? 'Allow MIDI access' : 'Connecting your amp'),
        content: SizedBox(
          width: 375,
          child: Text(
            blocked
                ? 'Open the site controls beside the address bar. In site settings, allow MIDI devices, including SysEx.\n\n'
                      'Return to OpenMeister and choose Retry. Save any edits before reloading.'
                : 'This browser can’t access MIDI devices. You can still create, edit and export presets here.\n\n'
                      'To connect your amp, open OpenMeister in desktop Chrome and choose Connect amp. Allow MIDI access, including SysEx.',
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }
}
