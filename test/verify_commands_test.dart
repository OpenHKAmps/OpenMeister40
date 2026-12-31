@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/protocol/sysex.dart';

import '../tool/verify_commands.dart';

typedef _Bytes = List<int>;
const _identity = [240, 126, 127, 6, 1, 247];
const _reply = [240, 126, 0, 6, 2, 0, 32, 68, 16, 0, 9, 0, 49, 46, 49, 54, 247];

void main() {
  final bank = List.generate(
    128,
    (slot) => GmPreset.fromBytes(List.filled(32, 0)..[26] = slot),
  );
  final reference = {
    'bank1': GmSysex.reportBank(bank),
    'bank2': GmSysex.reportBank(bank),
    'panel': GmSysex.reportPreset(7, bank[7], editBuffer: true),
    'config': GmSysex.reportConfig([1, 0, 4, 2]),
  };
  late Directory dir;
  late List<Map<String, Object>> rows;

  void pair(_Bytes request, _Bytes reply) {
    rows.add({'dir': 'tx', 'us': rows.length * 10, 'bytes': request.toList()});
    rows.add({'dir': 'rx', 'us': rows.length * 10, 'bytes': reply.toList()});
  }

  void cycle({bool retry = false}) {
    pair(GmSysex.requestEditBuffer(), reference['panel']!);
    if (retry) pair(GmSysex.requestEditBuffer(), reference['panel']!);
    pair(_identity, _reply);
    pair(GmSysex.requestConfig(), reference['config']!);
    pair(GmSysex.requestBank(), reference['bank1']!);
    pair(GmSysex.requestBank(), reference['bank2']!);
  }

  File file(String name) => File.fromUri(dir.uri.resolve(name));
  void save() {
    final bytes = utf8.encode(rows.map(jsonEncode).join('\n'));
    file('wire.jsonl').writeAsBytesSync(bytes);
    file('SHA256SUMS')
        .writeAsStringSync('${sha256.convert(bytes)}  wire.jsonl\n');
  }

  Map<String, Object?> run() {
    save();
    return verifyDetector(dir, reference);
  }

  final rejects = throwsA(isA<ReplayFailure>());
  setUp(() {
    dir = Directory.systemTemp.createTempSync('private-detector-');
    addTearDown(() => dir.deleteSync(recursive: true));
    rows = [];
  });

  test(
    'each read sequence requires its own GM40 identification and bank pair',
    () {
      cycle(retry: true);
      cycle();
      Directory.fromUri(dir.uri.resolve('memories/')).createSync();
      final summary = run();
      expect(summary['passes'], 2);
      expect(summary['additionalPanelReads'], 1);
      expect(summary['identityUs'], [10, 10]);
      expect(summary['bankReads'], 4);
      final output = jsonEncode(summary);
      expect(output, isNot(contains(dir.path)));
      expect(output, isNot(contains('bytes')));
      expect(
        output,
        isNot(contains(sha256.convert(reference['bank1']!).toString())),
      );
    },
  );

  test('missing connection and extra traffic fail', () {
    cycle();
    expect(run, rejects);
    cycle();
    expect(run()['additionalPanelReads'], 0);
    pair([176, 9, 127], [176, 9, 127]);
    expect(run, rejects);
    rows.removeRange(20, 22);
    rows.removeRange(12, 14);
    expect(run, rejects);
  });

  test('a second panel read cannot replace the second identity', () {
    cycle();
    cycle();
    rows[12]['bytes'] = GmSysex.requestEditBuffer();
    rows[13]['bytes'] = reference['panel']!;
    expect(run, rejects);
  });

  test('reject changed model, device, firmware, status and opaque bytes even with fresh hashes', () {
    cycle();
    cycle();
    for (final index in [2, 10, 15]) {
      rows[13]['bytes'] = _reply.toList()..[index] ^= 1;
      expect(run, rejects);
    }
    rows[13]['bytes'] = _reply;
    final altered = bank.toList()
      ..[7] = GmPreset.fromBytes(bank[7].bytes.toList()..[26] ^= 1);
    for (final change in <int, _Bytes>{
      11: GmSysex.reportPreset(7, altered[7], editBuffer: true),
      15: GmSysex.reportConfig([1, 0, 4, 0]),
      17: GmSysex.reportBank(altered),
      19: GmSysex.reportBank(altered),
    }.entries) {
      final original = rows[change.key]['bytes']!;
      rows[change.key]['bytes'] = change.value;
      expect(run, rejects);
      rows[change.key]['bytes'] = original;
    }
  });

  test('reject substitutions, unsolicited sends and inverted timestamps', () {
    cycle();
    cycle();
    for (final bytes in [
      [192, 1],
      GmSysex.writeParameter(29, 42),
      GmSysex.requestPreset(7),
    ]) {
      rows[10]['bytes'] = bytes;
      expect(run, rejects);
    }
    rows[10]['bytes'] = GmSysex.requestEditBuffer();
    rows[11]['us'] = 0;
    expect(run, rejects);
    rows[11]['us'] = 110;
    rows[11]['dir'] = 'tx';
    expect(run, rejects);
  });

  test('manifest coverage, inventory and suite errors must fail closed', () {
    cycle();
    cycle();
    save();
    file('wire.jsonl').writeAsStringSync(' ', mode: FileMode.append);
    expect(() => verifyDetector(dir, reference), rejects);
    save();
    final manifest = file('SHA256SUMS');
    manifest.writeAsStringSync(manifest.readAsStringSync() * 2);
    expect(() => verifyDetector(dir, reference), rejects);
    file('unexpected').writeAsStringSync('private');
    expect(run, rejects);
    expect(
      () => verifyCommands(dir, dir, dir),
      throwsA(
        isA<ReplayFailure>().having(
          (e) => e.reason,
          'reason',
          isNot(contains(dir.path)),
        ),
      ),
    );
  });
}
