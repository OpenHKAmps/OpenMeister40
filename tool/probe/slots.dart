import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:openmeister40/midi/driver.dart';
import 'package:openmeister40/protocol/sysex.dart';

import 'probe.dart';

/// Compare stored records with the full bank, without selecting a preset.
/// Request one report at a time. Any conflicting input aborts this pass.
Future<void> inspectSlots(
  Directory root,
  MidiDriver driver,
  Target target, {
  Duration timeout = const Duration(seconds: 5),
  Duration gap = const Duration(milliseconds: 40),
}) async {
  if (target.options.containsKey('--wmi-host')) {
    throw const FormatException('Choose a wired Deluxe 40.');
  }
  final started = DateTime.now().toUtc();
  final ports = await driver.discover();
  final input = target.match(ports, input: true);
  final output = target.match(ports, input: false);
  final opened = <String>{};
  final trace = <Map<String, Object>>[];
  final watch = Stopwatch()..start();
  final manifest = StringBuffer();
  var checked = 0;
  var complete = false;
  var interrupted = false;
  Completer<List<int>?>? pending;
  StreamSubscription<MidiInput>? subscription;
  StreamSubscription<void>? topology;

  Future<void> preserve(String name, List<int> bytes) async {
    final file = File('${root.path}/$name');
    await file.create(exclusive: true);
    await file.writeAsBytes(bytes, flush: true);
    if (!listEquals(bytes, await file.readAsBytes())) {
      throw StateError('Local verification failed.');
    }
    manifest.writeln('${sha256.convert(bytes)}  $name');
  }

  void abort() {
    interrupted = true;
    final waiting = pending;
    if (waiting != null && !waiting.isCompleted) waiting.complete(null);
  }

  void require(bool ok, String message) {
    if (!ok) throw StateError(message);
  }

  Future<GmFrame> read(List<int> request, int expected) async {
    await Future<void>.delayed(gap);
    require(!interrupted, 'Unexpected traffic or device change.');
    final bytes = List<int>.unmodifiable(request);
    require(GmSysex.isReadRequest(bytes), 'Blocked non-read command.');
    final waiting = pending = Completer<List<int>?>();
    final time = watch.elapsedMicroseconds;
    final event = <String, Object>{'request': bytes, 'sentUs': time};
    trace.add(event);
    await driver.write(output, bytes).timeout(timeout);
    final reply = await waiting.future.timeout(timeout);
    pending = null;
    if (reply == null || interrupted) throw StateError('Route interrupted.');
    event['reply'] = reply;
    event['elapsedUs'] = watch.elapsedMicroseconds - time;
    final frame = GmSysex.decode(reply);
    require(
      frame.fromAmp && frame.command == expected,
      'Unexpected report type.',
    );
    return frame;
  }

  Future<List<int>> panel() async {
    final frame = await read(GmSysex.requestEditBuffer(), 0x40);
    require(frame.isEditBuffer, 'Expected current tone.');
    return frame.payload;
  }

  Future<List<int>> config() async =>
      (await read(GmSysex.requestConfig(), 0x50)).payload;

  try {
    for (final id in {input, output}) {
      opened.add(id);
      await driver.open(id).timeout(timeout);
    }
    final current = await driver.discover();
    target.match(current, input: true);
    target.match(current, input: false);
    subscription = driver.input.listen(
      (packet) {
        if (packet.id != input) return;
        final waiting = pending;
        if (waiting == null ||
            waiting.isCompleted ||
            packet.bytes.length > 4108) {
          abort();
          return;
        }
        waiting.complete(List<int>.unmodifiable(packet.bytes));
      },
      onError: (Object _) => abort(),
      onDone: abort,
    );
    topology = driver.changes.listen(
      (_) => abort(),
      onError: (Object _) => abort(),
    );
    final before = await config();
    final tone = await panel();
    final original = await read(GmSysex.requestBank(), 0x41);
    await preserve('before.syx', trace.last['reply']! as List<int>);
    // Confirm the last address first, then check that the active tone and
    // settings have not changed before continuing with the remaining 127.
    for (final index in [127, for (var i = 0; i < 127; i++) i]) {
      final result = await read(GmSysex.requestPreset(index), 0x40);
      require(
        !result.isEditBuffer && result.slot == index,
        'Wrong address for slot ${index + 1}.',
      );
      require(
        listEquals(result.preset.bytes, original.bank[index].bytes),
        'Record mismatch at slot ${index + 1}.',
      );
      checked++;
      if (checked == 1) {
        require(
          listEquals(await panel(), tone) && listEquals(await config(), before),
          'Panel or configuration changed on first comparison.',
        );
      }
      if (checked % 32 == 0) {
        stdout.writeln('Verified $checked of 128 stored records.');
      }
    }
    final after = await read(GmSysex.requestBank(), 0x41);
    await preserve('after.syx', trace.last['reply']! as List<int>);
    require(listEquals(original.payload, after.payload), 'Final bank differs.');
    require(
      listEquals(await panel(), tone) && listEquals(await config(), before),
      'Final panel or configuration differs.',
    );
    complete = !interrupted;
    require(complete, 'Connection interrupted.');
  } finally {
    await topology?.cancel();
    await subscription?.cancel();
    for (final id in opened) {
      driver.close(id);
    }
    await preserve(
      'slots.json',
      utf8.encode(
        jsonEncode({
          'startUtc': started.toIso8601String(),
          'revision': Platform.environment['OPENMEISTER_REVISION'],
          'target': target.options,
          'matched': checked,
          'complete': complete,
          'events': trace,
        }),
      ),
    );
    await File('${root.path}/SHA256SUMS')
        .writeAsString(manifest.toString(), flush: true);
  }
}
