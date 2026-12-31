@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/midi/wmi.dart';
import 'package:openmeister40/protocol/sysex.dart';
import 'package:openmeister40/session/amp_session.dart';
import 'package:openmeister40/session/simulated_amp.dart';

import 'support/fake_midi_driver.dart';

void main() {
  test(
    'session reads bank and receives live reports through loopback WMI',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final driver = FakeMidiDriver();
      // Keep the real stream parser and TCP socket, restricted to loopback.
      final transport = MidiTransport.rehearsal(driver: driver);
      final session = AmpSession(timeout: const Duration(seconds: 3));
      final subscription = transport.messages.listen(session.receive);
      final instrument = SimulatedAmp();
      final seen = <List<int>>[];
      addTearDown(() async {
        await subscription.cancel();
        session.dispose();
        transport.dispose();
        await driver.sources.close();
        await driver.setup.close();
        await server.close();
      });

      final incoming = server.first;
      await transport.connectWmi(server.address.address, port: server.port);
      expect(transport.connected, isTrue, reason: transport.error);
      final peer = await incoming;
      addTearDown(peer.destroy);
      final parser = WmiDecoder();
      final stream = peer.expand(parser.add).listen((request) {
        seen.add(request);
        final response = instrument.exchange(request);
        // Echo requests as reported for the bridge. Interleave a real-time
        // clock byte inside each reply and split the data across writes.
        peer.add(request);
        peer.add(response.sublist(0, 2));
        peer.add([0xf8]);
        peer.add(response.sublist(2));
      });
      addTearDown(stream.cancel);

      session.connect(transport.send);
      await Future.wait([
        session.refresh(),
        session.requestBank(),
        session.requestConfig(),
      ]);
      expect(session.error, isNull);
      expect(session.config, isNotNull);
      expect(session.bank, hasLength(128));
      expect(session.bankDump, instrument.exchange(GmSysex.requestBank()));
      expect(seen, [
        GmSysex.requestEditBuffer(),
        GmSysex.requestBank(),
        GmSysex.requestConfig(),
      ]);

      MidiLivePermit enableLoopback() {
        expect(session.panelCurrent, isTrue);
        // Wireless requires separate opt-in, even on the synthetic bridge.
        expect(
          () => transport.beginLive(channel: session.channel),
          throwsStateError,
        );
        final permit = transport.beginLive(
          channel: session.channel,
          allowWireless: true,
          onRevoked: session.disableLive,
        );
        addTearDown(permit.close);
        session.enableLive(
          permit.send,
          onClose: permit.close,
          controllers: permit.controllers,
        );
        return permit;
      }

      final first = enableLoopback();
      session.edit(56, 88);
      session.edit(30, 124);
      session.select(127);
      expect(first.active, isFalse);
      await session.refresh();
      expect(session.error, isNull);
      expect(session.values[56], 88);
      expect(session.values[30], 0);
      expect(seen.skip(3), [
        [0xb0, 56, 88],
        GmSysex.requestEditBuffer(),
      ]);

      final second = enableLoopback();
      final disarmed = Completer<void>();
      session.addListener(() {
        if (session.storeArmed && !session.live && !disarmed.isCompleted) {
          disarmed.complete();
        }
      });
      peer.add([0xb0, 56, 34, 80, 127]);
      await disarmed.future.timeout(const Duration(seconds: 2));
      expect(session.values[56], 34);
      expect(second.active, isFalse);
      session.edit(56, 92);
      await session.refresh();
      expect(seen.skip(5), [GmSysex.requestEditBuffer()]);
    },
  );
}
