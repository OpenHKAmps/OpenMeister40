import 'package:material_ui/material_ui.dart';

import '../midi/transport.dart';
import '../protocol/sysex.dart';
import '../session/amp_session.dart';
import 'connection_retry.dart';
import 'midi_access.dart';
import 'wordmark.dart';

/// Shared by the connection bar and the Monitor only row in Global Settings.
extension AmpMonitorMessage on GmMonitorReason {
  String get title => switch (this) {
    GmMonitorReason.powerFailure => 'Amp power failure',
    GmMonitorReason.testMode => 'Amp test mode',
    GmMonitorReason.globalMenu => 'Amp global menu open',
    GmMonitorReason.midiMenu => 'Amp MIDI menu open',
  };

  String get instruction => switch (this) {
    GmMonitorReason.powerFailure => 'Check amp power',
    GmMonitorReason.testMode => 'Exit test mode',
    GmMonitorReason.globalMenu ||
    GmMonitorReason.midiMenu => 'Exit menu on amp',
  };
}

/// Cross-platform connection status. An open port alone is never a verified amplifier.
/// The editor rebuilds this bar when the workstation reports a change.
class ConnectionBar extends StatelessWidget implements PreferredSizeWidget {
  const ConnectionBar({
    super.key,
    required this.midi,
    required this.amp,
    required this.finding,
    required this.onConnect,
    required this.onRetry,
  });

  final MidiTransport midi;
  final AmpSession amp;
  final bool finding;
  final VoidCallback? onConnect;
  final VoidCallback? onRetry;

  // Scaffold uses this as an upper bound. The bar stays at 62 points unless
  // the user's text size needs more space for the two status lines.
  @override
  Size get preferredSize => const Size.fromHeight(160);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: midi.retryProgress,
    builder: (context, progress, _) => _bar(context, progress),
  );

  Widget _bar(BuildContext context, RetryProgress? progress) {
    final identity = midi.verifiedIdentity;
    final reason = midi.monitorReason;
    final firmware = identity?.firmware ?? 'unknown';
    final offline =
        !amp.connected && midi.inputId == null && midi.wmiHost == null;
    final access = finding || amp.connected ? null : midi.accessIssue;
    final recovery = finding || amp.simulated || access != null
        ? null
        : progress;
    final failed =
        amp.connected &&
        !amp.simulated &&
        !amp.panelCurrent &&
        !amp.reading &&
        amp.error != null;
    final retry =
        recovery?.exhausted ??
        (failed ||
            (amp.connected &&
                !amp.simulated &&
                midi.canCheckIdentity &&
                identity == null &&
                !midi.checkingIdentity &&
                !amp.busy));
    const warning = Color(0xffffbf65);
    const disconnected = Color(0xffff8888);
    const neutral = Color(0xffb9c9de);
    final (status, detail, color) = switch (true) {
      _ when finding => (
        'Finding MIDI devices…',
        'Checking available interfaces',
        neutral,
      ),
      _ when amp.simulated => ('Simulator', 'No physical MIDI output', neutral),
      _ when access != null => (access.message, access.detail, warning),
      _ when recovery != null => (
        recovery.retryStatus,
        recovery.retryDetail,
        recovery.exhausted ? disconnected : warning,
      ),
      _ when offline && midi.noDevicesFound => (
        'No MIDI devices found',
        'Check the USB interface and try again.',
        warning,
      ),
      _ when offline => (
        'Amp offline',
        'Edit presets offline or connect via MIDI',
        disconnected,
      ),
      _ when !amp.connected => (
        'Reconnecting…',
        'Waiting for MIDI interface',
        warning,
      ),
      _ when reason != null => (
        reason.title,
        'Monitor only · ${reason.instruction}',
        reason == GmMonitorReason.powerFailure ? disconnected : warning,
      ),
      _ when failed => (
        amp.error!.startsWith('Timed out') ? 'No amp reply' : 'Amp read failed',
        'Check MIDI IN and OUT',
        warning,
      ),
      _ when identity != null && amp.recoveredDraft => (
        'Deluxe 40 connected',
        'Local draft kept · Live off',
        warning,
      ),
      _ when identity != null && midi.needsOutputCheck => (
        'Speaker jack changed',
        amp.hasLocalDraft
            ? 'Draft kept · Read current tone in Settings'
            : 'Output power unconfirmed',
        warning,
      ),
      _ when identity != null => (
        'Deluxe 40 connected',
        'Firmware $firmware · ${amp.live ? "Live" : "Live off"}',
        const Color(0xff69e6ae),
      ),
      _ when amp.reading || midi.checkingIdentity => (
        'Waiting for amp…',
        'MIDI interface open',
        neutral,
      ),
      _ => (
        'Amp unconfirmed',
        retry
            ? midi.identityIssue ?? 'Retry to identify the amp'
            : 'Monitor only · Check MIDI settings',
        warning,
      ),
    };

    // Permission retries run discovery. Recovering an existing route uses
    // the explicit retry callback only after automatic attempts have ended.
    final (label, onPressed) = switch (access) {
      MidiAccessIssue.unsupported => (
        'Learn more',
        () => MidiAccessIssue.unsupported.showHelp(context),
      ),
      MidiAccessIssue.denied ||
      MidiAccessIssue.unavailable => ('Retry', onConnect),
      null when retry => ('Retry', onRetry),
      null => (offline ? 'Connect amp' : 'MIDI settings', onConnect),
    };
    return Material(
      color: const Color(0xff101b2b),
      child: SafeArea(
        bottom: false,
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: LayoutBuilder(
            builder: (context, box) {
              final showBrand = box.maxWidth >= 692;
              final statusBlock = Row(
                children: [
                  Icon(Icons.circle, size: 11, color: color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: color,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xffb9c9de),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
              final actions = Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (access == MidiAccessIssue.denied)
                    if (showBrand &&
                        MediaQuery.textScalerOf(context).scale(14) <= 20)
                      TextButton(
                        onPressed: () =>
                            MidiAccessIssue.denied.showHelp(context),
                        child: const Text('How to allow'),
                      )
                    else
                      IconButton(
                        tooltip: 'How to allow',
                        onPressed: () =>
                            MidiAccessIssue.denied.showHelp(context),
                        icon: const Icon(Icons.help_outline),
                      ),
                  if (retry)
                    IconButton(
                      tooltip: 'MIDI settings',
                      onPressed: onConnect,
                      icon: const Icon(Icons.settings),
                    ),
                  Flexible(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: retry
                            ? warning
                            : const Color(0xff65caff),
                        foregroundColor: const Color(0xff031424),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(88, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: finding ? null : onPressed,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(label),
                      ),
                    ),
                  ),
                ],
              );
              return Row(
                children: [
                  Expanded(child: statusBlock),
                  const SizedBox(width: 8),
                  if (showBrand) ...[
                    SizedBox(
                      width: (box.maxWidth - 478).clamp(200.0, 312.0),
                      child: const FittedBox(child: MeisterWordmark()),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(child: actions),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
