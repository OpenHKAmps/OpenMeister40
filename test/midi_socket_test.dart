@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/midi/wmi_io.dart' as wmi;
import 'package:openmeister40/protocol/sysex.dart';

import 'support/fake_midi_driver.dart';

void main() {
  test(
    'passive discovery deduplicates WiFly announcements over loopback UDP',
    () async {
      final host = InternetAddress.loopbackIPv4;
      final sender = await RawDatagramSocket.bind(host, 0);
      addTearDown(sender.close);
      final beacon = List.filled(110, 0)
        ..setAll(8, [5, 190])
        ..setAll(32, 'wifly-EZX Ver: 4.41'.codeUnits)
        ..setAll(60, 'Studio'.codeUnits);
      final ports = <int>[];
      final devices = await wmi.discover(
        bind: (port) async {
          ports.add(port);
          final receiver = await RawDatagramSocket.bind(host, 0);
          sender.send([1, 2, 3], host, receiver.port);
          sender.send(beacon, host, receiver.port);
          return receiver;
        },
      );
      expect(ports, [48437, 55555]);
      expect(devices.single.host, host.address);
      expect(devices.single.port, 1470);
      expect(devices.single.name, 'Studio');
    },
  );

  test('direct WMI route against a local TCP server only', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final transport = MidiTransport();
    addTearDown(() async {
      transport.dispose();
      await server.close();
    });
    final incoming = server.first;
    await transport.connectWmi(server.address.address, port: server.port);
    expect(transport.connected, isTrue, reason: transport.error);
    final peer = await incoming;
    addTearDown(peer.destroy);
    final request = GmSysex.requestEditBuffer();
    final read = peer
        .expand<int>((packet) => packet)
        .take(request.length)
        .toList();
    await expectLater(transport.send([0xc0, 0]), throwsStateError);
    expect(
      () => transport.beginLive(
        channel: 1,
        allowWireless: true,
        controllers: {29},
      ),
      throwsStateError,
    );
    expect(
      () => transport.prepareWrite([
        [0xc0, 0],
      ]),
      throwsStateError,
    );
    await transport.send(request);
    expect(await read, request);
    final message = transport.messages.first;
    final report = GmSysex.reportParameter(56, 101);
    peer.add(report.sublist(0, 6));
    await peer.flush();
    peer.add(report.sublist(6));
    await peer.flush();
    expect(await message, report);
    final panel = transport.messages.first;
    final response = GmSysex.reportPreset(
      0,
      GmPreset.fromBytes(List.filled(32, 0)),
      editBuffer: true,
    );
    peer.add(response);
    await peer.flush();
    expect(await panel, response);
    expect(
      () => transport.beginLive(
        channel: 1,
        allowWireless: true,
        controllers: {29},
      ),
      throwsStateError,
    );
    expect(
      () => transport.prepareWrite([
        [0xb0, 7, 40],
      ]),
      throwsStateError,
    );
    await transport.disconnect();
    expect(transport.connected, isFalse);
  });

  test(
    'WMI reconnects after EOF and never replays a previous control',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final driver = FakeMidiDriver();
      final transport = MidiTransport.rehearsal(driver: driver);
      final clients = StreamIterator(server);
      addTearDown(() async {
        transport.dispose();
        await driver.sources.close();
        await driver.setup.close();
        await clients.cancel();
        await server.close();
      });
      final first = clients.moveNext();
      await transport.connectWmi(server.address.address, port: server.port);
      expect(await first, isTrue);
      final peer = clients.current;
      addTearDown(peer.destroy);
      final control = [0xb0, 56, 55];
      final sent = peer.expand<int>((b) => b).take(control.length).toList();
      expect(() => transport.beginLive(channel: 1), throwsStateError);
      final live = transport.beginLive(channel: 1, allowWireless: true);
      await live.send(control);
      expect(await sent, control);
      final reconnected = Completer<void>();
      var lost = false;
      transport.addListener(() {
        if (!transport.connected) lost = true;
        if (lost && transport.connected && !reconnected.isCompleted) {
          reconnected.complete();
        }
      });
      final second = clients.moveNext();
      peer.destroy();
      await reconnected.future.timeout(const Duration(seconds: 10));
      expect(await second, isTrue);
      expect(live.active, isFalse);
      await expectLater(live.send(control), throwsStateError);
      final replacement = clients.current;
      addTearDown(replacement.destroy);
      final query = GmSysex.requestEditBuffer();
      final bytes = replacement
          .expand<int>((b) => b)
          .take(query.length)
          .toList();
      await transport.send(query);
      expect(await bytes, query);
      await transport.disconnect();
    },
  );
}
