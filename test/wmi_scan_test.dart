@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/midi/wmi_io.dart' as network;
import 'package:openmeister40/ui/connection.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_midi_driver.dart';

/// A fake datagram listener. No host binds, network sends or plugin calls.
final class _Socket extends Stream<RawSocketEvent>
    implements RawDatagramSocket {
  final events = StreamController<RawSocketEvent>();
  final incoming = <Datagram>[];

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => events.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  void announce() {
    final bytes = Uint8List(110)
      ..setAll(8, [5, 190])
      ..setAll(32, 'wifly-EZX Ver: 4.41'.codeUnits)
      ..setAll(60, 'Studio'.codeUnits);
    incoming.add(Datagram(bytes, InternetAddress('192.0.2.1'), 1470));
    events.add(RawSocketEvent.read);
  }

  @override
  Datagram? receive() => incoming.removeAt(0);

  @override
  void close() => unawaited(events.close());

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'Unexpected socket operation: ${invocation.memberName}',
  );
}

void main() {
  testWidgets('a missing WMI endpoint gets three retries on the chosen port', (
    tester,
  ) async {
    final opens = <(String, int)>[];
    final midi = MidiTransport(
      driver: FakeMidiDriver(),
      openWireless: (host, port) async {
        opens.add((host, port));
        throw const SocketException('Unavailable');
      },
    );
    addTearDown(midi.dispose);
    await midi.connectWmi('bridge.invalid', port: 1500);
    for (var attempt = 1; attempt <= 3; attempt++) {
      expect(midi.retryProgress.value?.attempt, attempt);
      await tester.pump(const Duration(seconds: 5));
    }
    expect(midi.retryProgress.value?.exhausted, isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(opens, List.filled(4, ('bridge.invalid', 1500)));
    await midi.disconnect();
    expect(midi.retryProgress.value, isNull);
  });

  testWidgets(
    'quick scan finishes in 4.5 seconds and closes both UDP listeners',
    (tester) async {
      final sockets = <_Socket>[];
      final results = <WmiDevice>[];
      var complete = false;
      network
          .scan(
            WmiScan.quick,
            bind: (port) async {
              final socket = _Socket();
              sockets.add(socket);
              return socket;
            },
          )
          .listen(results.add, onDone: () => complete = true);
      await tester.pump();
      expect(sockets, hasLength(2));
      for (final socket in sockets) {
        socket.announce();
      }
      await tester.pump(const Duration(milliseconds: 4499));
      expect(results.single.name, 'Studio');
      expect(complete, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      expect(complete, isTrue);
      expect(sockets.every((s) => s.events.isClosed), isTrue);
    },
  );

  testWidgets('WPS scan accepts a late announcement after one minute', (
    tester,
  ) async {
    final sockets = <int, _Socket>{};
    final results = <WmiDevice>[];
    var complete = false;
    network
        .scan(
          WmiScan.enrollment,
          bind: (port) async => sockets[port] = _Socket(),
        )
        .listen(results.add, onDone: () => complete = true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 61));
    expect(complete, isFalse);
    sockets[55555]!.announce();
    await tester.pump();
    expect(results.single.host, '192.0.2.1');
    await tester.pump(const Duration(seconds: 4));
    expect(complete, isTrue);
    expect(sockets.values.every((s) => s.events.isClosed), isTrue);
  });

  testWidgets('cancellation releases active and late-bound sockets', (
    tester,
  ) async {
    final first = _Socket();
    final late = _Socket();
    final gate = Completer<RawDatagramSocket>();
    final sub = network
        .scan(
          WmiScan.enrollment,
          bind: (port) => port == 48437 ? Future.value(first) : gate.future,
        )
        .listen((_) => fail('Unexpected announcement'));
    await tester.pump();
    unawaited(sub.cancel());
    expect(first.events.isClosed, isTrue);
    gate.complete(late);
    await tester.pump();
    expect(late.events.isClosed, isTrue);
  });

  testWidgets(
    'denied binds surface one failure without waiting for the timer',
    (tester) async {
      final errors = <Object>[];
      network
          .scan(
            WmiScan.enrollment,
            bind: (port) async => throw const SocketException('Denied'),
          )
          .listen((_) => fail('Unexpected device'), onError: errors.add);
      await tester.pump();
      expect(errors.single, isA<SocketException>());
    },
  );

  testWidgets(
    'picker shows requested help, cancels, fills fields and never auto-connects',
    (tester) async {
      final scans = <WmiScan>[];
      final sources = <StreamController<WmiDevice>>[];
      final transport = MidiTransport(
        driver: FakeMidiDriver(),
        openWireless: (host, port) async =>
            fail('Must not connect automatically'),
        scanWireless: (mode) {
          scans.add(mode);
          final stream = StreamController<WmiDevice>();
          sources.add(stream);
          return stream.stream;
        },
      );
      addTearDown(transport.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlertDialog(
              scrollable: true,
              content: ConnectionPanel(
                transport: transport,
                onSimulate: () {},
                onDisconnect: () {},
              ),
            ),
          ),
        ),
      );
      expect(scans, isEmpty);
      Future<void> tap(String title) async {
        final target = find.text(title);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('WMI-1 setup and troubleshooting');
      expect(find.text('Direct Wi-Fi'), findsOneWidget);
      expect(find.text('Home network with WPS'), findsOneWidget);
      expect(find.text('If the unit is missing'), findsOneWidget);
      expect(scans, isEmpty);
      await tap('WMI-1 setup and troubleshooting');
      await tap('Listen after WPS · 65 s');
      expect(scans.single, WmiScan.enrollment);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Listening · 60 s left'), findsOneWidget);
      await tap('Stop listening');
      expect(sources.first.hasListener, isFalse);
      await tap('Find WMI-1 on Wi-Fi');
      expect(scans.last, WmiScan.quick);
      sources.last.add(const WmiDevice('Studio', '192.0.2.1', 1470));
      await tester.pumpAndSettle();
      await tap('Studio · 192.0.2.1:1470');
      expect(sources.last.hasListener, isFalse);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '192.0.2.1',
      );
      expect(transport.connected, isFalse);
      await tap('Listen after WPS · 65 s');
      await tester.pumpWidget(const SizedBox());
      expect(sources.last.hasListener, isFalse);
      for (final source in sources) {
        unawaited(source.close());
      }
    },
  );
}
