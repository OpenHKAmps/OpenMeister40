@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/protocol/transfer.dart';

// This harness has no MIDI driver. Its only sender consumes local fixtures.
typedef Bytes = List<int>;
const _slot = 127;
const _checkedAck = [0xf0, 0, 32, 68, 0, 16, 0, 10, 0, 79, 127, 62, 247];

// Avoid including any capture values in test failure messages.
void _same(Bytes? actual, Bytes expected) {
  if (!listEquals(actual, expected)) throw StateError('Frame mismatch');
}

Bytes _target(Bytes original) {
  final bank = GmSysex.decode(original).bank.toList();
  final record = bank.last.bytes.toList();
  _same(record.sublist(14, 16), [0, 0]);
  record[15] = 1;
  bank[_slot] = GmPreset.fromBytes(record);
  return GmSysex.reportBank(bank);
}

Future<TransferResult> _run(
  Bytes before,
  Bytes target,
  Bytes Function(Bytes) exchange, {
  void Function(TransferProgress)? progress,
}) async {
  final plan = TransferPlan(before: before, target: target, slot: _slot);
  expect(plan.slots, [_slot]);
  expect(plan.changesPower, isFalse);
  _same(plan.target, target);
  late BankTransfer transfer;
  transfer = BankTransfer(
    plan,
    isCurrent: () => true,
    onProgress: progress,
    send: (bytes) async => transfer.receive(exchange(bytes)),
  );
  return transfer.run();
}

enum _Fault { none, wrongSlot, opaque, badAck }

Future<void> _synthetic(_Fault fault) async {
  final bank = List.generate(128, (i) {
    final bytes = List.filled(32, 0)
      ..[26] = i
      ..[27] = 42
      ..[28] = 127
      ..[29] = 2
      ..[30] = 126
      ..[31] = 17;
    return GmPreset.fromBytes(bytes);
  });
  final original = GmSysex.reportBank(bank);
  var writes = 0;
  for (final target in [_target(original), original]) {
    final result = await _run(GmSysex.reportBank(bank), target, (bytes) {
      final frame = GmSysex.decode(bytes);
      if (frame.command == 1) return GmSysex.reportBank(bank);
      if (frame.slot != _slot || frame.isEditBuffer || frame.fromAmp) {
        throw StateError('Unexpected destination');
      }
      if (frame.command == 0x40) {
        final expected = bank.last.bytes.toList()..[15] = writes == 0 ? 1 : 0;
        _same(frame.preset.bytes, expected);
        bank[_slot] = frame.preset;
        writes++;
        if (fault == _Fault.badAck) return _checkedAck.toList()..[11] ^= 1;
        return _checkedAck;
      }
      final record = bank.last.bytes.toList();
      var address = _slot;
      if (writes == 1) {
        if (fault == _Fault.wrongSlot) address--;
        if (fault == _Fault.opaque) record[30] ^= 64;
      }
      return GmSysex.reportPreset(address, GmPreset.fromBytes(record));
    });
    if (fault != _Fault.none) {
      expect(result.success, isFalse);
      expect(
        result.error,
        contains(switch (fault) {
          _Fault.wrongSlot => 'Unexpected amplifier slot',
          _Fault.opaque => 'readback mismatch',
          _Fault.badAck => 'Invalid amplifier reply',
          _Fault.none => throw StateError('Expected a fault'),
        }),
      );
      expect(result.verified, isEmpty);
      expect(result.uncertainSlot, _slot);
      expect(writes, 1);
      return;
    }
    expect(result.success, isTrue);
    expect(result.verified, [_slot]);
    _same(result.readback, target);
  }
  expect(writes, 2);
  _same(GmSysex.reportBank(bank), original);
}

Bytes _read(Directory root, String name) {
  final file = File.fromUri(root.uri.resolve(name));
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      file.lengthSync() > 1024 * 1024) {
    throw StateError('Expected regular capture file');
  }
  return file.readAsBytesSync();
}

Map<String, Bytes> _snapshots(Directory root) {
  final files = <String, Bytes>{};
  final names = {
    'original',
    'target',
    'before',
    'middle',
    'after',
    'original-panel',
    'original-config',
    'store',
    'restore',
  };
  final lines = LineSplitter.split(utf8.decode(_read(root, 'SHA256SUMS')));
  for (final line in lines) {
    final match = RegExp(r'^([a-f0-9]{64})  ([a-z-]+)\.syx$').firstMatch(line);
    if (match == null || !names.remove(match[2])) {
      throw StateError('Unexpected snapshot manifest entry');
    }
    final key = match[2]!;
    final data = _read(root, '$key.syx');
    if (sha256.convert(data).toString() != match[1]) {
      throw StateError('Snapshot digest mismatch');
    }
    files[key] = data;
  }
  expect(names, isEmpty);
  return files;
}

/// Consume each original event in order, including production phase transitions.
/// Ignore only setup notifications logged before the first monitored message.
class _Replay {
  _Replay(Directory root)
    : files = _snapshots(root),
      events = LineSplitter.split(utf8.decode(_read(root, 'wire.jsonl')))
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();

  final Map<String, Bytes> files;
  final List<Map<String, dynamic>> events;
  int index = 0, writes = 0, time = -1;
  final ackUs = <int>[];

  Bytes _next(String kind) {
    final event = events[index++];
    final us = event['us'] as int;
    if (us < time || event['kind'] != kind || event['writes'] != writes) {
      throw StateError('Unexpected event at position $index');
    }
    time = us;
    return (event['bytes'] as List?)?.cast<int>() ?? const [];
  }

  Bytes _exchange(Bytes sent) {
    final write = !GmSysex.isReadRequest(sent);
    if (write) {
      _same(sent, files[writes == 0 ? 'store' : 'restore']!);
      writes++;
    }
    _same(_next('tx'), sent);
    final start = time;
    final reply = _next('rx');
    if (time <= start) throw StateError('Nonpositive reply interval');
    if (write) {
      _same(reply, _checkedAck);
      ackUs.add(time - start);
    }
    return reply;
  }

  void _inspect(Bytes bank) {
    void status() {
      _same(_exchange(GmSysex.requestConfig()), files['original-config']!);
      _same(_exchange(GmSysex.requestEditBuffer()), files['original-panel']!);
    }

    status();
    _same(_exchange(GmSysex.requestBank()), bank);
    _same(
      _exchange(GmSysex.requestPreset(_slot)),
      GmSysex.reportPreset(_slot, GmSysex.decode(bank).bank.last),
    );
    _same(_exchange(GmSysex.requestBank()), bank);
    status();
  }

  Future<void> run() async {
    const setup = 'topology during monitoring=false';
    while (events[index]['kind'] == setup) {
      _same(_next(setup), []);
    }
    final original = files['original']!;
    final target = _target(original);
    _same(files['target'], target);
    _same(files['before'], original);
    _same(files['middle'], target);
    _same(files['after'], original);
    final panel = GmSysex.decode(files['original-panel']!);
    expect(
      panel.fromAmp && panel.command == 0x40 && panel.isEditBuffer,
      isTrue,
    );
    final config = GmSysex.decode(files['original-config']!).config;
    expect(config.fromAmp, isTrue);
    _inspect(original);
    var current = original;
    for (final next in [target, original]) {
      final result = await _run(
        current,
        next,
        _exchange,
        progress: (p) => _same(_next(p.phase.name), []),
      );
      expect(result.success, isTrue);
      expect(result.verified, [_slot]);
      _same(result.readback, next);
      _inspect(next);
      current = next;
    }
    _same(_next('original verified'), []);
    expect(index, events.length);
    expect(writes, 2);
    expect(ackUs, hasLength(2));
    debugPrint('Recorded ACK intervals in microseconds: $ackUs');
  }
}

void main() {
  for (final fault in _Fault.values) {
    test(
      'synthetic slot 128 checked ACK and readback ${fault.name}',
      () => _synthetic(fault),
    );
  }
  final path = Platform.environment['OPENMEISTER_STORE_REPLAY'] ?? '';
  test('replay private Store and restoration through BankTransfer', () async {
    try {
      await _Replay(Directory(path)).run();
    } on FileSystemException {
      fail('Cannot read private fixture');
    } on FormatException {
      fail('Invalid capture format');
    }
  }, skip: path.isEmpty ? 'Set OPENMEISTER_STORE_REPLAY to opt in.' : false);
}
