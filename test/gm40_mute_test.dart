import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/amp/conversion.dart';
import 'package:openmeister40/amp/parameters.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';

void main() {
  late AmpSession amp;
  final original = ccToSysex(defaultValues);
  final on = GmSysex.reportConfig([0, 1, 0, 0]);
  final off = GmSysex.reportConfig([0, 0, 0, 0]);
  List<int> panel({int channel = 0, int volume = 96, bool edit = true}) =>
      GmSysex.reportPreset(
        0,
        GmPreset.fromValues({...original, 31: channel, 57: volume}),
        editBuffer: edit,
      );

  setUp(() {
    amp = AmpSession();
    amp.connect((_) async => fail('Unexpected transmission'));
  });
  tearDown(() => amp.dispose());

  test('first baseline and repeated reports never imply mute release', () {
    amp.receive(on);
    amp.receive(panel());
    amp.receive([0xb0, 31, 31]); // Clean at either end of its sector.
    amp.receive([0xb0, 57, 48]);
    amp.receive([0xb0, 7, 0]); // Pedal position is not channel volume.
    amp.receive([0xb0, 56, 100]);
    amp.receive([0xb1, 31, 32]); // Other MIDI channel.
    amp.receive(GmSysex.reportParameter(57, 96));
    expect(amp.reportedMute, isTrue);
    expect(amp.values[9], 127);
  });

  test('an unrequested slot invalidates the panel and mute baseline', () {
    amp.receive(panel());
    amp.receive(on);
    amp.receive(panel(edit: false));
    expect(amp.panelCurrent, isFalse);
    expect(amp.reportedMute, isNull);
    expect(amp.config, isNull);
    expect(amp.slotKnown, isFalse);
    expect(() => amp.prepareMute(false), throwsStateError);
  });

  for (final volume in [96, 97]) {
    test(
      'external recall requires fresh mute evidence at volume $volume',
      () async {
        amp.connect((request) async {
          expect(request, GmSysex.requestEditBuffer());
          amp.receive(panel(volume: volume));
        });
        amp.receive(panel());
        amp.receive(on);
        amp.receive([0xc0, 0]);
        amp.receive(panel(volume: volume, edit: false));
        expect(amp.panelCurrent, isFalse);
        expect(amp.reportedMute, isNull);
        expect(amp.config, isNull);
        expect(amp.values[9], 0);
        expect(() => amp.prepareSettings(globalEq: true), throwsStateError);
        await amp.refresh();
        expect(amp.panelCurrent, isTrue);
        expect(amp.reportedMute, isNull);
        amp.receive(on);
        expect(amp.reportedMute, isTrue);
        amp.receive(off);
        expect(amp.reportedMute, isFalse);
        expect(amp.prepareSettings(globalEq: true), isNotNull);
      },
    );
  }
  for (final (label, change) in <(String, List<int>)>[
    ('channel CC', [0xb0, 31, 32]),
    ('volume CC', [0xb0, 57, 49]),
    ('channel parameter', GmSysex.reportParameter(31, 42)),
    ('volume low bit', GmSysex.reportParameter(57, 97)),
    ('channel panel', panel(channel: 42)),
    ('volume panel', panel(volume: 97)),
  ]) {
    test(
      '$label invalidates ON without reporting OFF or replaying settings',
      () {
        amp.receive(panel());
        amp.receive(on);
        amp.receive(change);
        expect(amp.values[9], 0);
        expect(amp.reportedMute, isNull);
        expect(
          amp.config!.globalMute,
          isTrue,
          reason: 'retain original report',
        );
        expect(() => amp.prepareSettings(globalEq: true), throwsStateError);
        amp.receive(panel());
        expect(amp.reportedMute, isNull);
        expect(amp.values[9], 0);
        amp.receive(off);
        expect(amp.reportedMute, isFalse);
        expect(amp.prepareSettings(globalEq: true), isNotNull);
      },
    );
  }

  test('local changes do not conceal later matching AMP transitions', () {
    amp.receive(panel());
    amp.receive(on);
    amp.edit(57, 49);
    expect(amp.reportedMute, isTrue);
    amp.receive(GmSysex.reportParameter(57, 98));
    expect(amp.reportedMute, isNull);
    amp.receive(GmSysex.reportParameter(9, 127));
    amp.receive([0xb0, 9, 0]);
    expect(amp.reportedMute, isNull, reason: 'CC echo only');
    amp.receive(GmSysex.reportParameter(9, 1));
    expect(amp.reportedMute, isNull, reason: 'uncertain SysEx threshold');
    amp.receive(GmSysex.reportParameter(9, 0));
    expect(amp.reportedMute, isFalse);
    amp.disconnect();
    expect(amp.reportedMute, isNull);
  });

  test('volume and channel transitions wait for new AMP evidence', () async {
    // Synthetic frames reproduce the ordering of the wired CC observations.
    // Neither the bridge echo nor a panel report establishes audible mute.
    var readback = on;
    Future<void> send(List<int> bytes) async {
      expect(bytes, GmSysex.requestConfig());
      amp.receive(readback);
    }

    amp.connect(send);
    amp.receive(panel());
    await amp.requestConfig();
    amp.receive([0xb0, 57, 38]);
    amp.receive(GmSysex.reportParameter(57, 76));
    amp.receive(panel(volume: 76));
    expect(amp.reportedMute, isNull);
    await amp.requestConfig();
    expect(amp.reportedMute, isTrue);
    expect(amp.values[9], 127);

    // A separate native volume restore elicited explicit mute-off feedback.
    amp.receive(GmSysex.reportParameter(9, 0));
    amp.receive(GmSysex.reportParameter(57, 96));
    expect(amp.reportedMute, isFalse);

    amp.receive(on);
    amp.receive([0xb0, 31, 42]);
    amp.receive(panel(channel: 42));
    expect(amp.reportedMute, isNull);
    amp.disconnect();
    amp.connect(send);
    expect(amp.reportedMute, isNull);
    await amp.requestConfig();
    amp.receive(panel(channel: 42));
    expect(amp.reportedMute, isTrue);
    amp.receive([0xb0, 31, 0]);
    amp.receive(panel());
    expect(amp.reportedMute, isNull);
    await amp.requestConfig();
    expect(amp.reportedMute, isTrue);
    amp.receive([0xb0, 9, 0]);
    expect(amp.reportedMute, isNull);
    readback = off;
    await amp.requestConfig();
    expect(amp.reportedMute, isFalse);
  });

  test('simulated CC57 and CC31 preserve mute through fresh reads', () async {
    amp.simulate();
    final bank = amp.bankDump;
    amp.edit(9, 127);
    for (final (cc, value) in [(57, 38), (31, 42), (31, 0)]) {
      amp.edit(cc, value);
      expect(amp.values[cc], value);
      expect(amp.reportedMute, isTrue);
      expect(amp.values[9], 127);
      await amp.refresh();
      await amp.requestConfig();
      expect(amp.config!.globalMute, isTrue);
      expect(amp.values[9], 127);
    }
    expect(amp.values[57], 38);
    amp.edit(9, 0);
    await amp.requestConfig();
    expect(amp.reportedMute, isFalse);
    expect(amp.config!.globalMute, isFalse);
    expect(amp.values[9], 0);
    expect(amp.bankDump, bank);
  });

  test(
    'synthetic recall and restart remain separate from MIDI edits',
    () async {
      amp.simulate();
      final bank = amp.bankDump;
      amp.edit(57, 10);
      amp.edit(9, 127);
      amp.select(0); // Same channel, different volume.
      expect(amp.reportedMute, isFalse);
      amp.edit(9, 127);
      amp.select(0); // Both unchanged.
      expect(amp.reportedMute, isTrue);
      amp.select(1);
      expect(amp.reportedMute, isFalse);
      expect(amp.bankDump, bank);
      amp.edit(9, 127);
      amp.simulate();
      await amp.requestConfig();
      expect(amp.reportedMute, isFalse);
      expect(amp.config!.globalMute, isFalse);
    },
  );
}
