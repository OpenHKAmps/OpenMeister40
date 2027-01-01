import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart';
import '../session/amp_session.dart';

/// Shared reminder for staged positions and final AMP confirmation.
const pedalWarning =
    'Even at 127, Gain or Volume may differ from the starting level. '
    'Exact position readback is unavailable.';

/// The input label only changes on MIDI feedback. Dragging the staged value
/// never transmits physical controls, including when Live edits are enabled.
class PedalPanel extends StatefulWidget {
  const PedalPanel({super.key, required this.amp, this.allowSend = false});
  final bool allowSend;
  final AmpSession amp;
  @override
  State<PedalPanel> createState() => _PedalPanelState();
}

class _PedalPanelState extends State<PedalPanel> {
  late final generation = widget.amp.routeGeneration;
  final targets = <int, int>{};

  @override
  Widget build(BuildContext context) {
    final amp = widget.amp;
    return ListenableBuilder(
      listenable: amp,
      builder: (context, _) => AlertDialog(
        scrollable: true,
        title: const Text('Expression pedals'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!amp.connected || generation != amp.routeGeneration)
              const Text('Connection changed. Reopen this panel.')
            else ...[
              Text(
                amp.simulated
                    ? 'Simulator • drag to play'
                    : widget.allowSend
                    ? 'Input can include MIDI echoes. Drag to stage a single change.'
                    : 'Monitor only. Sending pedal changes requires a verified wired MIDI connection.',
              ),
              for (final cc in [7, 20]) ...[
                const SizedBox(height: 16),
                Text('${byCc[cc]!.label} · CC $cc'),
                Text('Last input • ${amp.pedalInput(cc) ?? "None"}'),
                if (amp.simulated || widget.allowSend)
                  Slider(
                    min: 0,
                    max: 127,
                    divisions: 127,
                    value: (targets[cc] ?? amp.pedalInput(cc) ?? 0).toDouble(),
                    onChanged: (v) {
                      if (amp.simulated) {
                        amp.edit(cc, v.round());
                      } else {
                        setState(() => targets[cc] = v.round());
                      }
                    },
                  ),
                if (!amp.simulated && widget.allowSend)
                  TextButton(
                    onPressed:
                        targets[cc] == null ||
                            !amp.panelCurrent ||
                            amp.storeArmed ||
                            amp.foregroundBusy
                        ? null
                        : () => Navigator.pop(context, (
                            cc: cc,
                            value: targets[cc]!,
                          )),
                    child: Text('Review ${targets[cc] ?? "position"}'),
                  ),
              ],
              if (!amp.simulated && widget.allowSend && !amp.panelCurrent)
                const Text('Read current tone to enable review.'),
              if (amp.simulated)
                const Text(
                  'Pedal positions are separate from stored Gain and Volume.',
                )
              else
                const Text(pedalWarning),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
