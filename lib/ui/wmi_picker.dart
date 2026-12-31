import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../midi/transport.dart';

/// Discovery is passive and separate from connecting. A choice fills the
/// editable host and port fields in the parent, without opening a socket.
class WmiPicker extends StatefulWidget {
  const WmiPicker({
    super.key,
    required this.transport,
    required this.enabled,
    required this.onSelected,
  });

  final MidiTransport transport;
  final bool enabled;
  final ValueChanged<WmiDevice> onSelected;

  @override
  State<WmiPicker> createState() => _WmiPickerState();
}

class _WmiPickerState extends State<WmiPicker> {
  final _devices = <WmiDevice>[];
  StreamSubscription<WmiDevice>? _scan;
  Timer? _clock;
  int _seconds = 0;
  String? _notice;

  void _stop() {
    _clock?.cancel();
    unawaited(_scan?.cancel());
    _scan = null;
  }

  @override
  void didUpdateWidget(WmiPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || widget.transport != oldWidget.transport) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _start(WmiScan mode) {
    _stop();
    setState(() {
      _devices.clear();
      _notice = null;
      final seconds = (mode.duration.inMilliseconds / 1000).ceil();
      _seconds = seconds;
      _clock = Timer.periodic(const Duration(seconds: 1), (timer) {
        setState(() => _seconds = (seconds - timer.tick).clamp(0, seconds));
      });
      _scan = widget.transport
          .scanWmi(mode)
          .listen(
            (device) => setState(() => _devices.add(device)),
            onError: (Object error) {
              setState(() {
                _stop();
                _notice =
                    'Discovery unavailable. Check local network access or enter the host manually. $error';
              });
            },
            onDone: () {
              setState(() {
                _stop();
                if (_devices.isEmpty) {
                  _notice = mode == WmiScan.quick
                      ? 'No WMI-1 announcements. After WPS setup, try the longer scan.'
                      : 'No announcements. Check the CLIENT light and Wi-Fi, or enter the host manually.';
                }
              });
            },
          );
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_scan == null) ...[
        TextButton(
          onPressed: widget.enabled ? () => _start(WmiScan.quick) : null,
          child: const Text('Find WMI-1 on Wi-Fi'),
        ),
        TextButton(
          onPressed: widget.enabled ? () => _start(WmiScan.enrollment) : null,
          child: const Text('Listen after WPS · 65 s'),
        ),
      ] else ...[
        Text('Listening · $_seconds s left', textAlign: TextAlign.center),
        OutlinedButton(
          onPressed: () => setState(_stop),
          child: const Text('Stop listening'),
        ),
      ],
      if (_notice case final notice?) Text(notice),
      for (final device in _devices)
        OutlinedButton(
          onPressed: widget.enabled
              ? () {
                  setState(_stop);
                  widget.onSelected(device);
                }
              : null,
          child: Text('${device.name} · ${device.host}:${device.port}'),
        ),
      const ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text('WMI-1 setup and troubleshooting'),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Direct Wi-Fi', style: TextStyle(fontWeight: FontWeight.bold)),
          Text(
            'Join WMI-1_Network_XXXXXX in Wi-Fi settings. Match the last six characters to the MAC address on the unit. Use the label’s network key unless you changed it. Choose Find WMI-1 on Wi-Fi.',
          ),
          SizedBox(height: 12),
          Text(
            'Home network with WPS',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(
            'Start WPS on your router. On the powered WMI-1, hold SET for at least seven seconds. Release when AP and CLIENT flash alternately. Flashing together signals a temporary open access point. When CLIENT stays lit, join that router’s Wi-Fi and choose Listen after WPS.',
          ),
          SizedBox(height: 12),
          Text(
            'If the unit is missing',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(
            'Allow local network access. Check that both devices share a network and close WMI Connect or other clients. If broadcasts are blocked, enter the address assigned by your router. For direct Wi-Fi, try 192.168.1.1 and port 1470. Verify the address before connecting.',
          ),
          SizedBox(height: 12),
          Text(
            'If the amp does not respond',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(
            'A steady WPS/TCP light indicates a TCP link. With the amp off, check WMI OUT to amp IN and amp OUT to WMI IN 1. The foot controller uses WMI IN 2. Reconnect and check for an amp response before editing.',
          ),
          SizedBox(height: 12),
        ],
      ),
    ],
  );
}
