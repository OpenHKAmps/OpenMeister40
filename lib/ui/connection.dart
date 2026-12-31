import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../midi/transport.dart';
import 'connection_retry.dart';
import 'midi_access.dart';
import 'wmi_picker.dart';

/// Contents of a scrollable AlertDialog. No MIDI permission prompt on launch.
/// The caller owns the transport and handles navigation for offline modes.
class ConnectionPanel extends StatefulWidget {
  const ConnectionPanel({
    super.key,
    required this.transport,
    this.simulated = false,
    required this.onSimulate,
    required this.onDisconnect,
    this.onRetry,
  });

  final MidiTransport transport;
  final bool simulated;
  final VoidCallback onSimulate;
  final VoidCallback onDisconnect;
  final Future<void> Function()? onRetry;

  @override
  State<ConnectionPanel> createState() => _ConnectionPanelState();
}

class _ConnectionPanelState extends State<ConnectionPanel> {
  MidiTransport get midi => widget.transport;
  late final _host = TextEditingController(text: midi.wmiHost ?? '');
  late final _port = TextEditingController(text: midi.wmiPort.toString());
  late String? _input = midi.inputId;
  late String? _output = midi.outputId;
  bool _busy = false;
  String? _notice;
  bool _showSimulator = false;
  int _matched = 0;

  // Keep the shortcut local to this panel. Track only progress through
  // the sequence, never the text typed into the network settings.
  static const _sequence = [
    LogicalKeyboardKey.keyS,
    LogicalKeyboardKey.keyI,
    LogicalKeyboardKey.keyM,
    LogicalKeyboardKey.keyS,
    LogicalKeyboardKey.keyI,
    LogicalKeyboardKey.keyM,
  ];

  KeyEventResult _revealSimulator(FocusNode node, KeyEvent event) {
    if (_showSimulator || event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (event is! KeyDownEvent ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null) {
      _matched = 0;
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (_matched == _sequence.length &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      setState(() => _showSimulator = true);
      return KeyEventResult.handled;
    }
    _matched = _matched < _sequence.length && key == _sequence[_matched]
        ? _matched + 1
        : key == _sequence.first
        ? 1
        : 0;
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool connect = false,
  }) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
      if (mounted &&
          connect &&
          midi.connected &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } catch (error) {
      _notice = '$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _portPicker(
    String label,
    List<MidiPort> ports,
    String? selected,
    ValueChanged<String?> select,
  ) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          isDense: true,
          value: ports.any((p) => p.id == selected) ? selected : null,
          hint: const Text('Select a port', overflow: TextOverflow.ellipsis),
          items: [
            for (final p in ports)
              DropdownMenuItem(
                value: p.id,
                child: Text(
                  ports.where((other) => other.name == p.name).length > 1
                      ? '${p.name} (${p.id})'
                      : p.name,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _busy ? null : (id) => setState(() => select(id)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: _revealSimulator,
    onFocusChange: (_) => _matched = 0,
    child: ValueListenableBuilder(
      valueListenable: midi.retryProgress,
      builder: (context, progress, _) => _panel(progress),
    ),
  );

  Widget _panel(RetryProgress? progress) => SizedBox(
    width: 360,
    child: ListenableBuilder(
      listenable: midi,
      builder: (context, _) {
        final inputs = midi.ports.where((p) => p.canReceive).toList();
        final outputs = midi.ports.where((p) => p.canSend).toList();
        // Suggest a single two-way interface, never silently replace a
        // user's selection or open MIDI ports when the panel appears.
        final only = midi.ports.singleOrNull;
        final suggested =
            only != null &&
                only.canReceive &&
                only.canSend &&
                _input == null &&
                _output == null
            ? only.id
            : null;
        final input = _input ?? suggested;
        final output = _output ?? suggested;
        final ready =
            !_busy &&
            inputs.any((p) => p.id == input) &&
            outputs.any((p) => p.id == output);
        final identity = midi.verifiedIdentity;
        final access = midi.connected ? null : midi.accessIssue;
        final recovery = widget.simulated || access != null ? null : progress;
        final retry = widget.onRetry;
        final hasRoute =
            recovery != null || midi.inputId != null || midi.wmiHost != null;
        final theme = Theme.of(context);
        final (status, detail, color) = switch (true) {
          _ when recovery != null => (
            recovery.retryStatus,
            recovery.retryDetail,
            recovery.exhausted
                ? theme.colorScheme.error
                : const Color(0xffffbf65),
          ),
          _ when identity != null => (
            'Deluxe 40 connected',
            'Firmware ${identity.firmware ?? identity.version.join(".")}',
            const Color(0xff29ba82),
          ),
          _ when midi.connected => (
            'MIDI open · Amp unconfirmed',
            midi.canCheckIdentity
                ? 'Check MIDI IN and OUT if the amp does not respond.'
                : 'Monitor only on this connection.',
            const Color(0xffe99928),
          ),
          _ when access != null && !widget.simulated => (
            access.message,
            access.detail,
            const Color(0xffffbf65),
          ),
          _ when hasRoute => (
            'Reconnecting',
            'Disconnect to stop automatic retries.',
            const Color(0xffe99928),
          ),
          _ when widget.simulated => (
            'Simulator active',
            'No physical MIDI output.',
            theme.colorScheme.primary,
          ),
          _ => (
            'Offline',
            'Connecting reads the amp and enables automatic reconnection.',
            theme.colorScheme.outline,
          ),
        };
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Icon(Icons.circle, size: 11, color: color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      status,
                      style: recovery == null
                          ? theme.textTheme.titleMedium
                          : theme.textTheme.titleMedium?.copyWith(color: color),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(detail, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            if (_busy) const LinearProgressIndicator(),
            if (recovery != null) ...[
              if (recovery.exhausted)
                FilledButton(
                  onPressed: _busy || retry == null ? null : () => _run(retry),
                  child: const Text('Retry'),
                ),
            ] else if (access == null) ...[
              if (midi.error case final message?) Text(message),
              if (_notice case final message?) Text(message),
            ] else if (widget.simulated) ...[
              Text(access.message, style: theme.textTheme.titleSmall),
              Text(access.detail, style: theme.textTheme.bodySmall),
            ],
            if (midi.wmiHost == null && recovery == null) ...[
              if (access != null && access != MidiAccessIssue.unavailable)
                TextButton(
                  onPressed: _busy ? null : () => access.showHelp(context),
                  child: Text(
                    access == MidiAccessIssue.unsupported
                        ? 'Learn more'
                        : 'How to allow',
                  ),
                ),
              if (access != MidiAccessIssue.unsupported)
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await midi.refresh();
                          if (midi.ports.isEmpty &&
                              midi.error == null &&
                              midi.accessIssue == null) {
                            _notice = 'No MIDI devices found.';
                          }
                        }),
                  child: Text(access == null ? 'Find MIDI devices' : 'Retry'),
                ),
              if (access == null && midi.ports.isNotEmpty) ...[
                const SizedBox(height: 14),
                _portPicker('Input from amp', inputs, input, (id) {
                  _input = id;
                  _output = output;
                }),
                const SizedBox(height: 14),
                _portPicker('Output to amp', outputs, output, (id) {
                  _output = id;
                  _input = input;
                }),
                const SizedBox(height: 10),
                if (inputs.isEmpty || outputs.isEmpty)
                  const Text('A MIDI input and output are both required.')
                else if (input != null && output != null && input != output)
                  const Text('Separate MIDI ports support monitoring only.'),
                FilledButton(
                  onPressed: ready
                      ? () => _run(
                          () => midi.connect(input!, output!),
                          connect: true,
                        )
                      : null,
                  child: const Text('Connect MIDI'),
                ),
              ],
            ],
            if (hasRoute)
              ValueListenableBuilder(
                valueListenable: midi.counts,
                builder: (context, counts, _) => Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${counts.received} received · ${counts.sent} sent',
                      style: theme.textTheme.bodySmall,
                    ),
                    TextButton(
                      onPressed: midi.resetCounts,
                      child: const Text('Reset counters'),
                    ),
                  ],
                ),
              ),
            if (_showSimulator || hasRoute || widget.simulated)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (_showSimulator)
                    TextButton(
                      onPressed: _busy ? null : widget.onSimulate,
                      child: const Text('Simulator'),
                    ),
                  if (hasRoute || widget.simulated)
                    TextButton(
                      onPressed: widget.onDisconnect,
                      child: const Text('Disconnect'),
                    ),
                ],
              ),
            if (!kIsWeb) ...[
              const Divider(),
              Text('WMI-1 Wi-Fi', style: theme.textTheme.titleSmall),
              WmiPicker(
                transport: midi,
                enabled: !_busy,
                onSelected: (device) {
                  _host.text = device.host;
                  _port.text = device.port.toString();
                },
              ),
              TextField(
                controller: _host,
                enabled: !_busy,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'WMI-1 host',
                  hintText: '192.168.1.1',
                ),
              ),
              TextField(
                controller: _port,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'TCP port'),
              ),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => midi.connectWmi(
                          _host.text,
                          port: int.tryParse(_port.text) ?? 0,
                        ),
                        connect: true,
                      ),
                child: const Text('Connect WMI-1'),
              ),
            ],
          ],
        );
      },
    ),
  );
}
