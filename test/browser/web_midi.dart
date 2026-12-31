@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_midi_command/flutter_midi_command.dart'
    show MidiCommand;
import 'package:flutter_midi_command_web/flutter_midi_command_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/workstation.dart';
import 'package:openmeister40/storage/catalog.dart';
import 'package:web/web.dart' as web;

import 'desktop_scroll.dart' as scroll;

@JS('navigator')
external JSObject get _navigator;

/// Browser test only. Supply synthetic JS Web MIDI ports in the test frame.
/// No permission dialog, OS device selection or physical traffic is involved.
JSObject _port(String id) {
  final port = JSObject();
  port['id'] = id.toJS;
  port['name'] = 'OpenMeister browser fixture'.toJS;
  port['manufacturer'] = 'OpenMeister'.toJS;
  port['state'] = 'connected'.toJS;
  port['open'] = (() => Future.value(port).toJS).toJS;
  port['close'] = (() => Future.value(port).toJS).toJS;
  return port;
}

void main() {
  // Scrolling a clipped editor must never trigger a live MIDI edit.
  group('Browser dial input', scroll.main);

  test('missing Web MIDI is reported before any discovery', () async {
    final previous = _navigator['requestMIDIAccess'];
    addTearDown(() => _navigator['requestMIDIAccess'] = previous);
    _navigator['requestMIDIAccess'] = null;
    final transport = MidiTransport();
    addTearDown(transport.dispose);
    expect(transport.accessIssue, MidiAccessIssue.unsupported);
    await transport.refresh();
    expect(transport.accessIssue, MidiAccessIssue.unsupported);
    expect(transport.quickConnectPort, isNull);
  });

  for (final (name, issue) in [
    ('NotAllowedError', MidiAccessIssue.denied),
    ('SecurityError', MidiAccessIssue.denied),
    ('InvalidStateError', MidiAccessIssue.unavailable),
  ]) {
    test('discovery handles $name once and recovers on retry', () async {
      final previous = _navigator['requestMIDIAccess'];
      addTearDown(() => _navigator['requestMIDIAccess'] = previous);
      final requests = <bool>[];
      _navigator['requestMIDIAccess'] = ((JSObject options) {
        requests.add((options['sysex'] as JSBoolean).toDart);
        if (requests.length == 1) {
          return Future<JSObject>.error(
            web.DOMException('Private browser detail', name),
          ).toJS;
        }
        final access = JSObject();
        access['inputs'] = <JSObject>[].toJS;
        access['outputs'] = <JSObject>[].toJS;
        return Future.value(access).toJS;
      }).toJS;
      MidiCommand.setPlatformOverride(FlutterMidiCommandWeb());
      addTearDown(MidiCommand.resetForTest);
      final transport = MidiTransport();
      addTearDown(transport.dispose);
      expect(transport.accessIssue, isNull);
      expect(requests, isEmpty);
      await transport.refresh();
      expect(requests, [true]);
      expect(transport.accessIssue, issue);
      expect(transport.error, issue.message);
      expect(transport.inputId, isNull);
      expect(transport.ports, isEmpty);
      expect(transport.quickConnectPort, isNull);
      await transport.refresh();
      expect(requests, [true, true]);
      expect(transport.accessIssue, isNull);
      expect(transport.error, isNull);
      expect(transport.ports, isEmpty);
      expect(transport.connected, isFalse);
    });
  }

  test('browser adapter requests SysEx, verifies the amp and gates Live on a duplex port', () async {
    final input = _port('fixture-in');
    final output = _port('fixture-out');
    final access = JSObject();
    access['inputs'] = [input].toJS;
    access['outputs'] = [output].toJS;
    final requests = <List<int>>[];
    var plugged = false;
    var slot = 1;
    var ordinal = 0;
    final bank = GmSysex.reportBank(
      List.generate(128, (i) {
        final bytes = List.filled(32, 0);
        bytes[1] = i;
        return GmPreset.fromBytes(bytes);
      }),
    );
    void emit(List<int> reply) {
      final event = JSObject();
      event['timeStamp'] = 1.toJS;
      event['data'] = Uint8List.fromList(reply).toJS;
      input.callMethod<JSAny?>('onmidimessage'.toJS, event);
    }

    output['send'] = ((JSArray<JSNumber> data) {
      requests.add(data.toDart.map((x) => x.toDartInt).toList());
      final message = requests.last;
      if (listEquals(message, GmSysex.writeParameter(4, 107))) {
        emit(GmSysex.reportParameter(4, 107));
        return;
      }
      if (message.length == 3) {
        if (message[1] == 30) ordinal = message.last ~/ 31;
        return;
      }
      if (message.length == 2) {
        slot = message.last;
        return;
      }
      final reply = GmIdentity.isRequest(message)
          ? [240, 126, 0, 6, 2, 0, 32, 68, 16, 0, 9, 0, 49, 46, 49, 54, 247]
          : listEquals(message, GmSysex.requestEditBuffer())
          ? GmSysex.reportPreset(
              slot,
              GmPreset.fromBytes(
                List.filled(32, 0)
                  ..[11] = 99
                  ..[12] = 1
                  ..[13] = 87
                  ..[31] = ordinal << 4,
              ),
              editBuffer: true,
            )
          : listEquals(message, GmSysex.requestConfig())
          ? GmSysex.reportConfig([16, 0, 36, plugged ? 1 : 0])
          : bank;
      emit(reply);
    }).toJS;
    final accessRequests = <bool>[];
    final previous = _navigator['requestMIDIAccess'];
    addTearDown(() => _navigator['requestMIDIAccess'] = previous);
    final requestAccess = ((JSObject options) {
      accessRequests.add((options['sysex'] as JSBoolean).toDart);
      return Future.value(access).toJS;
    }).toJS;
    _navigator['requestMIDIAccess'] = requestAccess;
    expect(_navigator['requestMIDIAccess'], same(requestAccess));
    // Flutter browser unit tests run outside the normal plugin registrant.
    MidiCommand.setPlatformOverride(FlutterMidiCommandWeb());
    addTearDown(MidiCommand.resetForTest);
    final transport = MidiTransport();
    final catalog = Catalog();
    await catalog.open();
    addTearDown(catalog.dispose);
    final studio = Workstation(catalog, transport);
    addTearDown(studio.dispose);
    expect(accessRequests, isEmpty);
    await transport.refresh();
    expect(transport.error, isNull);
    expect(accessRequests, [true]);
    final port = transport.quickConnectPort!;
    expect(port, transport.ports.single);
    expect(port.name, 'OpenMeister browser fixture');
    await transport.connect(port.id, port.id);
    expect(transport.connected, isTrue, reason: transport.error);
    expect(transport.quickConnectPort, isNull);
    // Opening the Web MIDI plugin emits a topology event. The workstation
    // must revalidate the port after the debounce and request identity.
    for (var i = 0; i < 60 && studio.amp.config == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(
      transport.verifiedIdentity?.firmware,
      '1.16',
      reason:
          'requests=$requests, error=${transport.error}, '
          'panel=${studio.amp.panelCurrent}, eligible=${transport.canCheckIdentity}',
    );
    expect(studio.amp.live, isFalse);
    expect(studio.amp.panelSlotHint, 1);
    expect(studio.slotKnown, isFalse);
    expect(requests.last, GmSysex.requestConfig());
    expect(studio.amp.config?.globalEq, isTrue);
    expect(studio.amp.config?.globalSoak, isTrue);
    final received = transport.messages.first.timeout(
      const Duration(seconds: 3),
    );
    await transport.send(GmSysex.requestBank());
    expect(await received, bank);
    const reverb = [0xb0, 29, 1];
    await expectLater(transport.send(reverb), throwsStateError);
    final live = transport.beginLive(channel: 1);
    await live.send(reverb);
    expect(requests.last, reverb);
    await live.sendDelayTime(107);
    expect(requests.last, GmSysex.writeParameter(4, 107));
    expect(studio.amp.rawValues[4], 107);
    expect(transport.allowsRecall, isFalse);
    expect(transport.allowsPower, isFalse);
    expect(transport.allowsSpeakerOff, isTrue);
    expect(transport.allowsPowerTransfer, isFalse);
    Future<void> verify(PhysicalOperation operation) async {
      final permit = transport.prepareWrite([operation.message]).authorize();
      try {
        await operation.execute(permit.send, isCurrent: () => permit.active);
      } finally {
        permit.close();
      }
    }

    plugged = true;
    await studio.amp.requestConfig();
    // A jack transition is not a power reading. Re-establish the panel
    // and identity before the separate simulated power operation.
    expect(studio.amp.panelCurrent, isFalse);
    await studio.amp.refresh();
    for (var i = 0; i < 60 && transport.verifiedIdentity == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(transport.verifiedIdentity?.firmware, '1.16');
    await studio.amp.requestConfig();
    expect(transport.allowsRecall, isTrue);
    expect(live.active, isFalse);
    final beforeSoak = transport.beginLive(channel: 1);
    expect(beforeSoak.active, isTrue);
    await verify(studio.amp.prepareSoak(62, verifyPanel: true));
    expect(beforeSoak.active, isFalse);
    expect(studio.amp.rawValues[30], 62);
    await verify(studio.amp.prepareRecall(93, verifyPanel: true));
    expect(studio.amp.slot, 93);
    expect(studio.amp.slotKnown, isTrue);
    expect(transport.allowsPowerTransfer, isFalse);
    // External PC and its stored record must be followed by read-only
    // resynchronization. The stored EQ and power are deliberately different.
    final start = requests.length;
    slot = 0;
    emit([0xc0, slot]);
    emit(GmSysex.reportPreset(slot, GmPreset.fromBytes(List.filled(32, 0))));
    for (var i = 0; i < 60 && requests.length < start + 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(requests.skip(start), [
      GmSysex.requestEditBuffer(),
      GmIdentity.request(),
      GmSysex.requestConfig(),
    ]);
    expect(studio.amp.slot, 0);
    expect(studio.amp.rawValues[24], 99);
    expect(studio.amp.rawValues[25], 215);
    expect(studio.amp.rawValues[30], 62);
    expect(studio.amp.live, isFalse);
    expect(transport.verifiedIdentity?.firmware, '1.16');
    // The power change already revoked the first grant. Exercise disconnect
    // with a fresh, active grant after the external program resynchronizes.
    final current = transport.beginLive(channel: 1);
    expect(current.active, isTrue);
    final beforeDisconnect = requests.length;
    await transport.disconnect();
    expect(current.active, isFalse);
    await expectLater(current.send(reverb), throwsStateError);
    await expectLater(current.sendDelayTime(107), throwsStateError);
    expect(requests, hasLength(beforeDisconnect));
    expect(requests.where((message) => message.length <= 3), [
      reverb,
      [0xb0, 30, 62],
      [0xc0, 93],
    ]);
  });
}
