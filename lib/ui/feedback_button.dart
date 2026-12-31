import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the project's issue chooser. The user writes and submits the report
/// on GitHub. Never append session details, local paths or device data.
class FeedbackButton extends StatelessWidget {
  const FeedbackButton({super.key, this.style});

  final ButtonStyle? style;

  static final _issues = Uri.https(
    'github.com',
    '/OpenHKAmps/OpenMeister40/issues/new/choose',
  );

  Future<void> _open(BuildContext context) async {
    // Launch during the click so the web editor can stay open in its own tab.
    try {
      if (await launchUrl(
        _issues,
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      )) {
        return;
      }
    } on Exception {
      // A missing browser or platform handler can throw or return false.
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Couldn’t open GitHub'),
        scrollable: true,
        content: SelectableText('Open this link in your browser.\n\n$_issues'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Open a new OpenMeister40 issue on GitHub',
    child: OutlinedButton.icon(
      style: style,
      onPressed: () => _open(context),
      icon: const Icon(Icons.open_in_new, size: 16),
      iconAlignment: IconAlignment.end,
      label: const Text('Feedback'),
    ),
  );
}
