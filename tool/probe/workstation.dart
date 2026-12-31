import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/midi/driver.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';

import 'faceplate.dart';
import 'probe.dart';

/// An independent final barrier below the production transport. No generic
/// sends, individual preset recalls, network routes or power commands.
final class ReadDriver implements MidiDriver {
  ReadDriver(this.platform, this.target);
  final MidiDriver platform;
  final Target target;
  static const sequence = [
    'panel', 'config', 'bank', 'bank', // Initial session and paired backup.
    'panel', 'bank', 'config', // Reopen with a protected baseline.
  ];
  final requests = <String>[];
  int opens = 0;
  bool _passive = false;
  bool get passive => _passive;

  /// This is a one-way transition. No reconnection can reopen the gate.
  void seal() => _passive = true;

  @override
  Stream<MidiInput> get input => platform.input;
  @override
  Stream<void> get changes => platform.changes;
  @override
  Future<List<MidiPort>> discover() => platform.discover();
  @override
  Future<void> open(String id) async {
    if (passive) throw StateError('Monitor is sealed.');
    final ports = await discover();
    final source = target.match(ports, input: true);
    final destination = target.match(ports, input: false);
    if (id != source && id != destination) throw StateError('Wrong device');
    if (passive || ++opens > (source == destination ? 2 : 4)) {
      throw StateError('Unexpected reconnection.');
    }
    await platform.open(id);
  }

  @override
  void close(String id) => platform.close(id);

  @override
  Future<void> write(String id, List<int> message) async {
    final bytes = List<int>.unmodifiable(message);
    if (passive ||
        id != target.options['--output-id'] ||
        requests.length >= sequence.length) {
      throw StateError('Output is closed.');
    }
    final choices = {
      'panel': GmSysex.requestEditBuffer(),
      'config': GmSysex.requestConfig(),
      'bank': GmSysex.requestBank(),
    };
    final name = choices.keys
        .where((k) => listEquals(choices[k], bytes))
        .firstOrNull;
    if (name == null || name != sequence[requests.length]) {
      throw StateError('Unexpected GM40 request.');
    }
    requests.add(name);
    await platform.write(id, bytes);
  }
}

/// Exercise the real workstation and persistent catalog in a fresh directory.
/// All event data remains private. Physical controllers are never echoed.
Future<void> runWorkstation(
  Directory root,
  MidiDriver platform,
  Target target,
  Duration monitor, {
  PassiveFaceplate? view,
}) async {
  if (target.options.containsKey('--wmi-host') ||
      monitor.isNegative ||
      monitor > const Duration(minutes: 30)) {
    throw const FormatException('Use wired MIDI and 0–1800 seconds.');
  }
  final catalog = Catalog(root: root);
  await catalog.open();
  final driver = ReadDriver(platform, target);
  // This diagnostic allows only its fixed seven reads, including on macOS.
  final midi = MidiTransport(driver: driver, monitorOnly: true);
  final studio = Workstation(catalog, midi, root: root);
  final amp = studio.amp;
  final start = DateTime.now().toUtc();
  final clock = Stopwatch()..start();
  final events = File('${root.path}/messages.jsonl').openWrite();
  final banks = <List<int>>[];
  final changes = <int>{};
  var complete = false;
  int? passiveUs;
  int count = 0;
  var last = amp.rawValues;
  final subscription = midi.messages.listen((bytes) {
    final now = amp.rawValues;
    final delta = [
      for (final id in now.keys)
        if (last[id] != now[id]) id,
    ];
    last = now;
    if (count++ >= 20000) return;
    events.writeln(
      jsonEncode({
        'us': clock.elapsedMicroseconds,
        'bytes': bytes,
        'changed': delta,
        'passive': driver.passive,
        'panel': amp.panelCurrent,
      }),
    );
    if (bytes.length == 4108 && bytes[7] == 10 && bytes[9] == 65) {
      banks.add(List<int>.of(bytes));
    }
    if (driver.passive) {
      for (final id in delta) {
        if (changes.add(id)) {
          stdout.writeln('Observed ${byCc[id]?.label ?? id}');
        }
      }
    }
  });
  void check(bool ok, String reason) {
    if (!ok) throw StateError(reason);
  }

  Future<void> connect() async {
    await midi.refresh();
    final source = target.match(midi.ports, input: true);
    final destination = target.match(midi.ports, input: false);
    await midi.connect(source, destination);
    check(midi.connected && studio.hardware && !amp.live, 'Route unavailable.');
    // Workstation requests a panel on each connection and a bank when a
    // protected baseline is present. Wait for these reads, without resending.
    final deadline = clock.elapsed + const Duration(seconds: 20);
    do {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    } while (amp.reading && clock.elapsed < deadline);
    check(
      amp.panelCurrent && !amp.busy && amp.error == null,
      'No current panel.',
    );
    await amp.requestConfig();
    check(amp.config != null && amp.error == null, 'Missing configuration.');
  }

  try {
    await connect();
    check(!amp.storeArmed, 'STORE is armed.');
    await studio.backup();
    check(
      banks.length == 2 && listEquals(banks.first, banks.last),
      'Banks differ.',
    );
    final saved = catalog.items.singleWhere((m) => m.backup);
    check(
      listEquals(saved.dump, banks.first),
      'Backup differs from wire data.',
    );
    final reloaded = Catalog(root: root);
    await reloaded.open();
    check(
      reloaded.warnings.isEmpty &&
          listEquals(
            reloaded.items.singleWhere((m) => m.backup).dump,
            banks.first,
          ),
      'Stored backup did not reopen intact.',
    );
    reloaded.dispose();
    final file = File('${root.path}/backup.syx');
    await file.writeAsBytes(banks.first, flush: true);
    check(
      listEquals(await file.readAsBytes(), banks.first),
      'Backup copy mismatch.',
    );
    stdout.writeln('Protected backup reopened. Both complete AMP reads match.');
    await midi.disconnect();
    check(
      !midi.connected && !studio.hardware && !amp.live && !amp.panelCurrent,
      'Connection retained stale state.',
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await connect();
    check(
      banks.length == 3 &&
          listEquals(banks.first, banks.last) &&
          listEquals(amp.bankDump, banks.first),
      'Reconnected bank mismatch.',
    );
    driver.seal();
    check(
      listEquals(driver.requests, ReadDriver.sequence),
      'Incomplete workstation read sequence.',
    );
    passiveUs = clock.elapsedMicroseconds;
    await view?.attach(studio);
    stdout.writeln(
      'Reconnected and matched all 128 slots. Passive monitoring ready.',
    );
    await stdout.flush();
    final stop = File('${root.path}/STOP');
    final end = clock.elapsed + monitor;
    while (clock.elapsed < end &&
        !stop.existsSync() &&
        midi.connected &&
        count < 20000) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (changes.isNotEmpty && midi.connected) {
      await view?.capture(studio, 'final');
    }
    check(
      midi.connected && !amp.live && amp.error == null && count < 20000,
      'Monitor interrupted or invalid input.',
    );
    complete = true;
  } finally {
    driver.seal();
    await subscription.cancel();
    await midi.disconnect();
    // Remote owns the mounted studio until this standalone host exits.
    if (view?.mounted != true) studio.dispose();
    catalog.dispose();
    await events.close();
    final report = {
      'version': 2,
      'complete': complete,
      'startUtc': start.toIso8601String(),
      'monitorUs': monitor.inMicroseconds,
      'passiveUs': passiveUs,
      'opens': driver.opens,
      'faceplate': view != null,
      'revision': Platform.environment['OPENMEISTER_REVISION'],
      'target': target.options,
      'reads': driver.requests,
      'messages': count,
      'changes': changes.toList(),
      'durationUs': clock.elapsedMicroseconds,
      'banks': [for (final b in banks) sha256.convert(b).toString()],
    };
    await File('${root.path}/report.json')
        .writeAsString(jsonEncode(report), flush: true);
    final manifest = StringBuffer();
    for (final name in [
      'report.json',
      'messages.jsonl',
      'backup.syx',
      'connected.png',
      'final.png',
    ]) {
      final f = File('${root.path}/$name');
      if (await f.exists()) {
        manifest.writeln('${await sha256.bind(f.openRead()).first}  $name');
      }
    }
    await File('${root.path}/SHA256SUMS')
        .writeAsString(manifest.toString(), flush: true);
  }
}
