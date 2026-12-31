import 'dart:async';

import 'package:openmeister40/midi/driver.dart';

/// In-memory fixture. No host MIDI plugin is constructed by this driver.
class FakeMidiDriver implements MidiDriver {
  FutureOr<void> Function(List<int>)? onWrite;
  final sources = StreamController<MidiInput>.broadcast(sync: true);
  final setup = StreamController<void>.broadcast(sync: true);
  final opened = <String>{};
  final closes = <String>[];
  final writes = <MidiInput>[];
  String? broken;
  final names = {'A': 'Interface', 'B': 'Controller', 'C': 'Return'};
  Completer<void>? opening;

  @override
  Stream<MidiInput> get input => sources.stream;

  @override
  Stream<void> get changes => setup.stream;

  @override
  Future<List<MidiPort>> discover() async => [
    for (final port in names.entries)
      MidiPort(
        port.key,
        port.value,
        canReceive: port.key != 'C',
        canSend: port.key != 'B',
        connected: opened.contains(port.key),
      ),
  ];

  @override
  Future<void> open(String id) async {
    await opening?.future;
    if (id == broken) throw StateError('busy');
    if (!opened.add(id)) throw StateError('already open');
  }

  @override
  void close(String id) {
    closes.add(id);
    opened.remove(id);
  }

  @override
  Future<void> write(String id, List<int> message) async {
    writes.add((id: id, bytes: message));
    await onWrite?.call(message);
  }
}
