import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:openmeister40/midi/driver.dart';
import 'package:openmeister40/protocol/sysex.dart';

/// There is no default interface and no automatic network discovery.
final class Target {
  Target._(this.options);
  final Map<String, String> options;
  int get port => int.parse(options['--wmi-port'] ?? '1470');

  factory Target.parse(List<String> args) {
    const invalid = FormatException('Provide one exact route. See --help.');
    if (args.isEmpty || args.length.isOdd) throw invalid;
    final options = <String, String>{};
    for (var i = 0; i < args.length; i += 2) {
      final key = args[i];
      final value = args[i + 1];
      if (options.containsKey(key) ||
          value.startsWith('--') ||
          value.trim().isEmpty) {
        throw invalid;
      }
      options[key] = value;
    }
    if (options.containsKey('--wmi-host')) {
      if (!options.keys.every({'--wmi-host', '--wmi-port'}.contains)) {
        throw invalid;
      }
      final port = int.tryParse(options['--wmi-port'] ?? '1470');
      if (port == null || port < 1 || port > 65535) throw invalid;
    } else if (!setEquals(options.keys.toSet(), {
      '--input',
      '--input-id',
      '--output',
      '--output-id',
    })) {
      throw invalid;
    }
    return Target._(Map.unmodifiable(options));
  }

  String match(List<MidiPort> ports, {required bool input}) {
    final key = input ? '--input' : '--output';
    final exact = ports.where((p) => p.id == options['$key-id']);
    if (exact.length != 1 ||
        exact.single.name != options[key] ||
        !(input ? exact.single.canReceive : exact.single.canSend)) {
      throw StateError(
        'No unique matching $key port with the requested direction.',
      );
    }
    return exact.single.id;
  }
}

enum _Step {
  config,
  panel,
  bank1,
  bank2;

  List<int> get request => switch (this) {
    config => GmSysex.requestConfig(),
    panel => GmSysex.requestEditBuffer(),
    bank1 || bank2 => GmSysex.requestBank(),
  };

  bool accepts(GmFrame frame) =>
      frame.fromAmp &&
      switch (this) {
        config => frame.command == 0x50,
        panel => frame.command == 0x40 && frame.isEditBuffer,
        bank1 || bank2 => frame.command == 0x41,
      };
}

/// Writes private evidence into a fresh directory. Only four fixed reads
/// can reach a driver. No retry, port substitution, heartbeat or MIDI Thru.
final class Probe {
  Probe(
    this.directory,
    this.target, {
    this.timeout = const Duration(seconds: 8),
  });
  final Directory directory;
  final Map<String, String> target;
  final Duration timeout;
  final _clock = Stopwatch()..start();
  final _start = DateTime.now().toUtc();
  final _hashes = <String, String>{};
  final _events = <Map<String, Object>>[];
  final _outcomes = <String, String>{};
  final _banks = <List<int>>[];
  bool _started = false;
  bool _finished = false;
  String? _failure;

  bool get complete =>
      _failure == null &&
      _outcomes.length == 4 &&
      _outcomes.values.every((v) => v == 'received') &&
      _match == true;
  bool? get _match =>
      _banks.length == 2 ? listEquals(_banks.first, _banks.last) : null;
  Map<String, Object?> get summary => {
    'steps': _outcomes,
    'identicalBanks': _match,
    'complete': complete,
    if (_failure != null) 'failure': _failure,
  };

  void _save(String filename, List<int> bytes) {
    final file = File.fromUri(directory.uri.resolve(filename));
    file.createSync(exclusive: true);
    file.writeAsBytesSync(bytes, flush: true);
    final digest = sha256.convert(bytes).toString();
    if (sha256.convert(file.readAsBytesSync()).toString() != digest) {
      throw FileSystemException('Readback failed', file.path);
    }
    _hashes[filename] = digest;
  }

  Future<void> runNative(MidiDriver driver, Target route) async {
    final opened = <String>{};
    try {
      final ports = await driver.discover();
      final input = route.match(ports, input: true);
      final output = route.match(ports, input: false);
      for (final id in {input, output}) {
        opened.add(id);
        await driver.open(id);
      }
      final current = await driver.discover();
      route.match(current, input: true);
      route.match(current, input: false);
      await run(
        driver.input.where((p) => p.id == input).map((p) => p.bytes),
        (bytes) => driver.write(output, bytes),
      );
    } catch (error) {
      _failure = error.toString();
      rethrow;
    } finally {
      for (final id in opened) {
        driver.close(id);
      }
    }
  }

  Future<void> run(
    Stream<List<int>> input,
    Future<void> Function(List<int>) send,
  ) async {
    if (_started || _finished) throw StateError('Use a new probe per route.');
    _started = true;
    _Step? active;
    Completer<void>? reply;
    var sentAt = 0;
    var invalid = 0;
    void stop(Object error) {
      _failure = error.toString();
      final waiting = reply;
      if (waiting != null && !waiting.isCompleted) waiting.complete();
    }

    void receive(List<int> bytes) {
      final step = active;
      final waiting = reply;
      if (step == null ||
          waiting == null ||
          waiting.isCompleted ||
          bytes.length < 4 ||
          bytes[0] != 0xf0 ||
          bytes[1] != 0 ||
          bytes[2] != 0x20 ||
          bytes[3] != 0x44) {
        return;
      }
      final elapsed = _clock.elapsedMicroseconds;
      try {
        if (_events.length >= 512 || bytes.length > 65536) {
          throw StateError('Oversize or excess incoming messages');
        }
        var kind = 'unrelated';
        try {
          final frame = GmSysex.decode(bytes);
          if (step.accepts(frame)) {
            kind = 'reply';
          } else if (listEquals(bytes, step.request)) {
            kind = 'echo';
          }
        } on FormatException {
          kind = 'invalid';
          invalid++;
        }
        final filename = kind == 'reply'
            ? '${step.name}.syx'
            : 'rx-${_events.length}-$kind.syx';
        _save(filename, bytes);
        _events.add({
          'step': step.name,
          'kind': kind,
          'file': filename,
          'elapsedUs': elapsed,
          'sinceRequestUs': elapsed - sentAt,
        });
        if (kind == 'reply') {
          if (step == _Step.bank1 || step == _Step.bank2) {
            _banks.add(List.unmodifiable(bytes));
          }
          _outcomes[step.name] = 'received';
          waiting.complete();
        }
      } catch (error) {
        stop(error);
      }
    }

    final subscription = input.listen(
      receive,
      onError: stop,
      onDone: () => stop('Input closed'),
    );
    try {
      for (final step in _Step.values) {
        if (_failure != null) break;
        final request = List<int>.unmodifiable(step.request);
        if (!GmSysex.isReadRequest(request)) {
          throw StateError('Invalid read opcode');
        }
        final filename = '${step.name}-request.syx';
        _save(filename, request);
        active = step;
        invalid = 0;
        final waiting = reply = Completer<void>();
        sentAt = _clock.elapsedMicroseconds;
        _events.add({
          'step': step.name,
          'kind': 'request',
          'file': filename,
          'elapsedUs': sentAt,
        });
        _outcomes[step.name] = 'dispatch pending';
        await send(request).timeout(timeout);
        if (_failure != null) break;
        await waiting.future.timeout(
          timeout,
          onTimeout: () {
            _outcomes[step.name] = invalid == 0
                ? 'missing'
                : 'missing with malformed input';
          },
        );
        active = null;
        reply = null;
      }
    } catch (error) {
      _failure = error.toString();
      rethrow;
    } finally {
      await subscription.cancel();
    }
  }

  void finish({Object? error}) {
    if (error != null) _failure = error.toString();
    if (_finished) throw StateError('Capture already sealed');
    _finished = true;
    final report = <String, Object?>{
      'version': 1,
      'revision': Platform.environment['OPENMEISTER_REVISION'] ?? 'unknown',
      'runtime': Platform.version,
      'startUtc': _start.toIso8601String(),
      'durationUs': _clock.elapsedMicroseconds,
      'timeoutMs': timeout.inMilliseconds,
      'target': target,
      ...summary,
      'events': _events,
      'sha256': _hashes,
    };
    _save(
      'report.json',
      utf8.encode(const JsonEncoder.withIndent('  ').convert(report)),
    );
    _save(
      'SHA256SUMS',
      utf8.encode(_hashes.entries.map((e) => '${e.value}  ${e.key}\n').join()),
    );
  }
}
