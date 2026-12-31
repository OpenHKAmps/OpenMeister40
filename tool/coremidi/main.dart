import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';

/// Executed only by the standalone CoreMIDI harness. No fallback device.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final transport = MidiTransport();
  try {
    final [name, id] = arguments;
    if (!name.startsWith('OpenMeister40-') ||
        !RegExp(r'^\d+:\d+$').hasMatch(id)) {
      throw StateError('Expected the temporary virtual pair identifier');
    }
    await transport.refresh();
    if (transport.error != null) throw StateError(transport.error!);
    final virtual = transport.ports.singleWhere(
      (p) => p.id == id && p.name == name && p.canReceive && p.canSend,
    );
    await transport.connect(virtual.id, virtual.id);
    if (!transport.connected) {
      throw StateError(transport.error ?? 'Open failed');
    }
    final removed = Completer<void>();
    transport.addListener(() {
      if (!transport.connected && !removed.isCompleted) removed.complete();
    });
    final reply = transport.messages
        .firstWhere((bytes) => bytes.length == GmSysex.maxLength)
        .timeout(const Duration(seconds: 8));
    for (final request in [
      GmSysex.requestConfig(),
      GmSysex.requestPreset(127),
      GmSysex.requestBank(),
    ]) {
      final echo = transport.messages.first.timeout(const Duration(seconds: 4));
      await transport.send(request);
      if (!listEquals(await echo, request)) throw StateError('Mismatched echo');
    }
    final bank = GmSysex.decode(await reply).bank;
    if (bank.length != 128 ||
        bank.indexed.any((p) => p.$2.values[56] != p.$1)) {
      throw StateError('Expected 128 ordered synthetic records');
    }
    await removed.future.timeout(const Duration(seconds: 8));
    if (transport.ports.any((p) => p.id == id)) {
      throw StateError('Stale CoreMIDI discovery result after unplug');
    }
    await transport.disconnect();
    stdout.writeln(
      'PASS CoreMIDI virtual pair, three echoes, 4,108-byte bank in 24 fragments and unplug',
    );
    await stdout.flush();
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    await stderr.flush();
    exitCode = 1;
  } finally {
    transport.dispose();
  }
  exit(exitCode);
}
