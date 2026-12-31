@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:openmeister40/storage/exchange.dart';

import '../test/support/fake_midi_driver.dart';

// This scenario covers one specific differential Store and its reversal.
// Neither a path, raw bytes nor any library metadata belongs in diagnostics.
typedef _Bytes = List<int>;
typedef _Files = Map<String, Uint8List>;
typedef _Event = ({String kind, int writes, _Bytes? bytes});
const _slot = 127;
const _required = {
  'original.syx',
  'target.syx',
  'before.syx',
  'middle.syx',
  'after.syx',
  'panel.syx',
  'config.syx',
  'wire.jsonl',
};

void _check(bool ok, String reason) {
  if (!ok) throw StateError(reason);
}

void _same(_Bytes? actual, _Bytes? expected) =>
    _check(listEquals(actual, expected), 'Frame mismatch');

/// Only regular, bounded files under the chosen directory. Reject URL, UNC,
/// relative traversal and links before reading any manifest-selected path.
_Files _load(String path) {
  final normalized = path.replaceAll('\\', '/');
  _check(
    path.isNotEmpty &&
        !normalized.startsWith('//') &&
        !normalized.split('/').contains('..') &&
        (!normalized.contains(':') ||
            (Platform.isWindows &&
                RegExp(r'^[a-zA-Z]:/[^:]+$').hasMatch(normalized))),
    'Expected a local directory',
  );
  final root = Directory(path).absolute;
  for (var dir = root; dir.parent.path != dir.path; dir = dir.parent) {
    _check(
      FileSystemEntity.typeSync(dir.path, followLinks: false) ==
          FileSystemEntityType.directory,
      'Expected a local directory without links',
    );
  }
  Uint8List read(String name, int limit) {
    final file = File.fromUri(root.uri.resolve(name));
    _check(
      FileSystemEntity.typeSync(file.parent.path, followLinks: false) ==
              FileSystemEntityType.directory &&
          FileSystemEntity.typeSync(file.path, followLinks: false) ==
              FileSystemEntityType.file,
      'Unexpected file type',
    );
    final handle = file.openSync();
    try {
      final data = handle.readSync(limit + 1);
      _check(
        data.length <= limit && data.length == handle.lengthSync(),
        'Oversized or incomplete file',
      );
      return data;
    } finally {
      handle.closeSync();
    }
  }

  final entries = LineSplitter.split(utf8.decode(read('SHA256SUMS', 8192)));
  final auxiliary = RegExp(
    r'^(?:memories/(?:[0-9]{16}\.gh|active|\.records\.lock)|'
    r'transfers/(?:\.records\.lock|[0-9a-f]{64}-[0-9]{16}-[A-Za-z0-9_-]{16}\.(?:plan|state)))$',
  );
  final files = <String, Uint8List>{};
  for (final line in entries) {
    final match = RegExp(r'^([0-9a-f]{64})  (.+)$').firstMatch(line);
    _check(match != null, 'Malformed manifest');
    final name = match![2]!;
    _check(
      (_required.contains(name) || auxiliary.hasMatch(name)) &&
          files.length < 22 &&
          !files.containsKey(name),
      'Unexpected manifest entry',
    );
    final data = read(name, name.endsWith('.syx') ? 4108 : 512 * 1024);
    _check(sha256.convert(data).toString() == match[1], 'Digest mismatch');
    files[name] = data;
  }
  _check(files.keys.toSet().containsAll(_required), 'Incomplete capture');
  return files;
}

/// Derive the expected intermediate snapshot directly from the original.
/// Only byte 15 in record 128 and the frame checksum may change.
Uint8List _increment(_Bytes original) {
  final bank = GmSysex.decode(original).bank;
  _same(bank.last.bytes.sublist(14, 16), [0, 0]);
  return Uint8List.fromList(original)
    ..[10 + 32 * _slot + 15] = 1
    ..[original.length - 2] ^= 1;
}

/// Independent expected order of all host handoffs, replies, checkpoints
/// and diagnostic markers. The same sequence seeds the synthetic fixture.
List<_Event> _sequence(_Files files) {
  final before = files['original.syx']!;
  final middle = _increment(before);
  _same(files['target.syx'], middle);
  _same(files['before.syx'], before);
  _same(files['middle.syx'], middle);
  _same(files['after.syx'], before);
  final panel = files['panel.syx']!, config = files['config.syx']!;
  final frame = GmSysex.decode(panel);
  _check(
    frame.fromAmp &&
        frame.command == 0x40 &&
        frame.isEditBuffer &&
        GmSysex.decode(config).config.fromAmp,
    'Invalid reference reports',
  );

  final events = <_Event>[];
  var writes = 0;
  void event(String kind, [_Bytes? bytes]) =>
      events.add((kind: kind, writes: writes, bytes: bytes));
  void exchange(_Bytes tx, _Bytes rx) {
    event('tx', tx);
    event('rx', rx);
  }

  void status() {
    exchange(GmSysex.requestEditBuffer(), panel);
    exchange(GmSysex.requestConfig(), config);
  }

  void backup(_Bytes bank) {
    for (var i = 0; i < 2; i++) {
      exchange(GmSysex.requestBank(), bank);
    }
  }

  void slot(_Bytes bank) => exchange(
    GmSysex.requestPreset(_slot),
    GmSysex.reportPreset(_slot, GmSysex.decode(bank).bank.last),
  );
  void inspect(String phase, _Bytes bank) {
    status();
    backup(bank);
    slot(bank);
    status();
    event('$phase verified');
  }

  exchange(GmSysex.requestEditBuffer(), panel);
  inspect('before', before);
  for (final forward in [true, false]) {
    final prior = forward ? before : middle, next = forward ? middle : before;
    backup(prior);
    event(
      forward
          ? 'single Store authorized'
          : 'full differential review authorized',
    );
    event('baseline');
    exchange(GmSysex.requestBank(), prior);
    event('checking');
    slot(prior);
    event('writing');
    writes++;
    exchange(GmSysex.writePreset(_slot, GmSysex.decode(next).bank.last), const [
      240,
      0,
      32,
      68,
      0,
      16,
      0,
      10,
      0,
      79,
      127,
      62,
      247,
    ]);
    event('verifying');
    slot(next);
    event('verifying');
    event('finalBank');
    exchange(GmSysex.requestBank(), next);
    event('complete');
    event('journal and transfer verified');
    inspect(forward ? 'middle' : 'after', next);
  }
  event('verified original restored');
  return events;
}

/// Check the entire trace before the first fake handoff. Only the unmonitored
/// setup events preceding startup may be skipped. No wall-clock pacing.
List<_Event> _validate(_Files files) {
  final expected = _sequence(files);
  // A full private archive also includes the actual on-disk catalog. Inspect
  // the checked bytes in memory. Never open a writable Catalog on its path.
  final names = files.keys.where((name) => name.endsWith('.gh')).toList()
    ..sort();
  if (names.isNotEmpty) {
    final backups = [
      for (final name in names) Memory.parse(utf8.decode(files[name]!)),
    ].where((record) => record.backup).toList();
    final original = files['original.syx']!, target = files['target.syx']!;
    final order = [original, original, target, target, original];
    _check(backups.length == order.length, 'Incomplete protected history');
    for (final (i, record) in backups.indexed) {
      _same(record.dump, order[i]);
    }
  }
  final result = <_Event>[];
  var time = -1;
  for (final line in LineSplitter.split(utf8.decode(files['wire.jsonl']!))) {
    final row = jsonDecode(line) as Map<String, dynamic>;
    final us = row['us'] as int;
    _check(
      us >= 0 && us >= time && (row['kind'] != 'rx' || us > time),
      'Invalid event time',
    );
    time = us;
    if (result.isEmpty &&
        row['kind'] == 'topology monitoring=false' &&
        row['writes'] == 0 &&
        row['bytes'] == null) {
      continue;
    }
    _check(result.length < expected.length, 'Extra event');
    final wanted = expected[result.length];
    final bytes = (row['bytes'] as List?)?.cast<int>();
    _check(
      row['kind'] == wanted.kind &&
          row['writes'] is int &&
          row['writes'] == wanted.writes,
      'Unexpected event or write count',
    );
    _same(bytes, wanted.bytes);
    result.add((kind: wanted.kind, writes: wanted.writes, bytes: bytes));
  }
  _check(result.length == expected.length, 'Incomplete event log');
  return result;
}

Future<void> _replay(_Files files) async {
  final events = _validate(files).iterator;
  _Bytes? next(String kind) {
    _check(
      events.moveNext() && events.current.kind == kind,
      'Workflow mismatch',
    );
    return events.current.bytes;
  }

  final root = await Directory.systemTemp.createTemp('workstation-replay-');
  addTearDown(() => root.delete(recursive: true));
  final driver = FakeMidiDriver();
  driver.onWrite = (bytes) {
    _same(bytes, next('tx'));
    driver.sources.add((id: 'A', bytes: next('rx')!));
  };
  // This VM test lives under tool/ to keep optional private inputs out of
  // default suites. The analyzer only recognizes the conventional test/ path.
  // ignore: invalid_use_of_visible_for_testing_member
  final midi = MidiTransport.rehearsal(
    driver: driver,
    openWireless: (_, _) => throw UnsupportedError('offline'),
  );
  final catalog = Catalog(root: root);
  await catalog.open();
  final studio = Workstation(catalog, midi, root: root);
  addTearDown(() async {
    studio.dispose();
    catalog.dispose();
    await driver.sources.close();
    await driver.setup.close();
  });
  final amp = studio.amp;
  await midi.refresh();
  await midi.connect('A', 'A');
  await Future<void>.delayed(Duration.zero);
  _check(amp.panelCurrent && !amp.live && !amp.busy, 'Missing initial panel');
  final original = files['original.syx']!, target = files['target.syx']!;

  Future<void> status() async {
    await amp.refresh();
    await amp.requestConfig();
    _check(
      amp.panelCurrent &&
          !amp.live &&
          !amp.storeArmed &&
          mapEquals(
            amp.rawValues,
            GmSysex.decode(files['panel.syx']!).preset.values,
          ),
      'Panel differs',
    );
    _same(amp.config?.bytes, GmSysex.decode(files['config.syx']!).config.bytes);
  }

  Future<void> protected(_Bytes bank) async {
    final saved = Catalog(root: root);
    try {
      await saved.open();
      _check(
        saved.warnings.isEmpty &&
            saved.items.last.backup &&
            saved.items.length == catalog.items.length,
        'Backup missing',
      );
      _same(saved.items.last.dump, bank);
    } finally {
      saved.dispose();
    }
  }

  Future<void> inspect(String phase, _Bytes bank) async {
    if (!studio.hardware) studio.switchMemory();
    await status();
    await studio.backup();
    await protected(bank);
    _same(amp.bankDump, bank);
    await midi.send(GmSysex.requestPreset(_slot));
    await status();
    next('$phase verified');
  }

  await inspect('before', original);
  final originalIndex = catalog.items.length - 1;
  for (final forward in [true, false]) {
    final prior = forward ? original : target,
        desired = forward ? target : original;
    if (forward) {
      await catalog.add(Memory(fromDump(target, 'Synthetic APP').library));
      studio.openLibrary(_slot);
      studio.arm();
    } else {
      await catalog.select(originalIndex);
      studio.openLibrary();
      _check(catalog.locked, 'Original lost protection');
      _same(studio.transferData, original);
    }
    final review = await studio.reviewBank(destination: forward ? _slot : null);
    await protected(prior);
    _same(review.plan.before, prior);
    _same(review.plan.target, desired);
    _same(review.plan.slots, [_slot]);
    _check(!review.plan.changesPower, 'Unexpected power change');
    next(
      forward
          ? 'single Store authorized'
          : 'full differential review authorized',
    );
    await review.commit((progress) => next(progress.phase.name));
    _same(amp.bankDump, desired);
    final history = await studio.history();
    _check(
      history.length == (forward ? 1 : 2) &&
          history.first.complete &&
          !history.first.damaged &&
          history.first.uncertainSlot == null &&
          studio.journal.warnings.isEmpty,
      'Invalid transfer journal',
    );
    _same(history.first.verified, [_slot]);
    _same(history.first.plan.before, prior);
    _same(history.first.plan.target, desired);
    next('journal and transfer verified');
    await inspect(forward ? 'middle' : 'after', desired);
  }
  next('verified original restored');
  _check(!events.moveNext(), 'Replay ended prematurely');
}

_Files _synthetic() {
  final slots = List.generate(
    128,
    (i) => GmPreset.fromBytes(
      List.filled(32, 0)
        ..[1] = i
        ..[26] = 42
        ..[29] = i
        ..[30] = 126
        ..[31] = 17,
    ),
  );
  final original = GmSysex.reportBank(slots);
  final target = _increment(original);
  final files = {
    'original.syx': original,
    'target.syx': target,
    'before.syx': original,
    'middle.syx': target,
    'after.syx': original,
    'config.syx': GmSysex.reportConfig([0, 0, 4, 0]),
    'panel.syx': GmSysex.reportPreset(0, slots[17], editBuffer: true),
  };
  files['wire.jsonl'] = utf8.encode(
    [
      for (final (i, e) in _sequence(files).indexed)
        jsonEncode({
          'us': i,
          'kind': e.kind,
          'writes': e.writes,
          'bytes': e.bytes,
        }),
    ].join('\n'),
  );
  return files;
}

void main() {
  test('replay synthetic protected backups and both verified writes', () async {
    await _replay(_synthetic());
  });

  test('recorded protection requires five backups in source order', () {
    final files = _synthetic();
    final before = files['original.syx']!, after = files['target.syx']!;
    final banks = [before, before, after, after, before];
    for (final (i, bank) in banks.indexed) {
      files['memories/$i.gh'] = utf8.encode(
        fromDump(bank, 'Backup').serialize(),
      );
    }
    _validate(files);
    files['memories/2.gh'] = files['memories/1.gh']!;
    expect(() => _validate(files), throwsStateError);
    files.remove('memories/2.gh');
    expect(() => _validate(files), throwsStateError);
  });

  test(
    'reject reordered, partial and altered events independently of digests',
    () {
      final files = _synthetic();
      final events = _sequence(files);
      final lines = LineSplitter.split(utf8.decode(files['wire.jsonl']!))
          .toList();
      void reject(List<String> changed) {
        expect(
          () => _validate({
            ...files,
            'wire.jsonl': utf8.encode(changed.join('\n')),
          }),
          throwsStateError,
        );
      }

      reject(lines.sublist(0, lines.length - 1));
      reject([...lines, lines.last]);
      final writing = events.indexWhere((e) => e.kind == 'writing');
      reject([...lines]..[writing] = lines[writing - 1]);
      reject([...lines]..[writing + 1] = lines[writing + 2]);
      final ack = jsonDecode(lines[writing + 2]) as Map<String, dynamic>;
      reject([...lines]..[writing + 2] = jsonEncode({...ack, 'us': 0}));
      reject([...lines]..[writing + 2] = jsonEncode({...ack, 'writes': 0}));
      // First backup's second read, both writes, both ACKs, every panel,
      // all setup reports and the final stored-slot read must stay byte-exact.
      for (final (i, e) in events.indexed) {
        if (e.bytes == null) continue;
        final row = jsonDecode(lines[i]) as Map<String, dynamic>;
        row['bytes'][10] ^= 1;
        reject([...lines]..[i] = jsonEncode(row));
      }
      for (final key in [
        'before.syx',
        'middle.syx',
        'after.syx',
        'target.syx',
      ]) {
        final bank = GmSysex.decode(files[key]!).bank.toList();
        bank.last = GmPreset.fromBytes(bank.last.bytes.toList()..[30] ^= 64);
        expect(
          () => _validate({...files, key: GmSysex.reportBank(bank)}),
          throwsStateError,
        );
      }
    },
  );

  test(
    'require digests including wire and deny traversal, links and duplicates',
    () {
      final dir = Directory.systemTemp.createTempSync('workstation-fixture-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = dir.resolveSymbolicLinksSync();
      final files = _synthetic();
      for (final entry in files.entries) {
        File('$path/${entry.key}').writeAsBytesSync(entry.value);
      }
      final sums = File('$path/SHA256SUMS');
      final lines = [
        for (final e in files.entries) '${sha256.convert(e.value)}  ${e.key}\n',
      ];
      sums.writeAsStringSync(lines.join());
      _validate(_load(path));
      for (final invalid in [
        lines.where((s) => !s.contains('wire.jsonl')).join(),
        lines.join() + lines.first,
        lines.join().replaceFirst('target.syx', '../target.syx'),
        lines.join().replaceFirst('panel.syx', 'memories/../panel.syx'),
        lines.join().replaceFirst('before.syx', 'file:///before.syx'),
      ]) {
        sums.writeAsStringSync(invalid);
        expect(() => _load(path), throwsStateError);
      }
      for (final value in [
        'https://example.invalid',
        '//server/share',
        r'\\server\share',
      ]) {
        expect(() => _load(value), throwsStateError);
      }
      sums.writeAsStringSync(lines.join());
      File('$path/wire.jsonl').writeAsStringSync('changed');
      expect(() => _load(path), throwsStateError);
      if (!Platform.isWindows) {
        File('$path/wire.jsonl').deleteSync();
        File('$path/other').writeAsBytesSync(files['wire.jsonl']!);
        Link('$path/wire.jsonl').createSync('$path/other');
        expect(() => _load(path), throwsStateError);
      }
    },
  );

  final path = Platform.environment['OPENMEISTER_WORKSTATION_REPLAY'] ?? '';
  test(
    'replay private workstation Store and differential return',
    () async {
      try {
        await _replay(_load(path));
      } catch (_) {
        fail('Private workstation evidence or replay failed validation.');
      }
    },
    skip: path.isEmpty
        ? 'Set OPENMEISTER_WORKSTATION_REPLAY to opt in.'
        : false,
  );
}
