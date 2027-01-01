import 'package:material_ui/material_ui.dart';

/// Each selection applies one group. Power changes have a final confirmation.
enum SettingsReview { edits, defaultRouting, defaultEq, defaultSoak }

/// Show the official app's targets beside the last requested AMP report.
/// A null soak value means the connected firmware lacks that option.
class AmpDefaults extends StatelessWidget {
  const AmpDefaults({
    super.key,
    required this.channel,
    required this.omni,
    required this.globalEq,
    required this.globalSoak,
    required this.canChangeSoak,
    required this.onBack,
  });

  final int channel;
  final bool omni;
  final bool globalEq;
  final bool? globalSoak;
  final bool canChangeSoak;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    Widget option(
      SettingsReview choice,
      String label,
      String current, {
      required bool matches,
      bool available = true,
    }) {
      final enabled = !matches && available;
      return ListTile(
        title: Text(label),
        subtitle: Text(
          matches
              ? 'Already set'
              : available
              ? current
              : 'Recheck the speaker jack first.',
        ),
        trailing: Icon(
          matches
              ? Icons.check
              : available
              ? Icons.chevron_right
              : Icons.lock_outline,
        ),
        enabled: enabled,
        onTap: enabled ? () => Navigator.pop(context, choice) : null,
      );
    }

    return SimpleDialog(
      title: const Text('Amp defaults'),
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Text(
            'Select a setting to apply it. Power changes require confirmation. Saved presets stay intact.',
          ),
        ),
        option(
          SettingsReview.defaultRouting,
          'Channel 1 · Omni on',
          'Now channel $channel · Omni ${omni ? "on" : "off"}',
          matches: channel == 1 && omni,
        ),
        option(
          SettingsReview.defaultEq,
          'Global EQ off',
          'Now on · Use each preset’s EQ',
          matches: !globalEq,
        ),
        if (globalSoak != null)
          option(
            SettingsReview.defaultSoak,
            'Global Power Soak off',
            'Now on · Use each preset’s power setting',
            matches: globalSoak == false,
            available: canChangeSoak,
          ),
        TextButton(onPressed: onBack, child: const Text('Back')),
      ],
    );
  }
}
