import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openmeister40/midi/transport.dart';
import 'package:openmeister40/protocol/gm36.dart';
import 'package:openmeister40/protocol/sysex.dart';

import 'support/fake_midi_driver.dart';

/// The adapter classification is synthetic. No platform MIDI service runs.
class _Duplex extends FakeMidiDriver {
  bool grouped = false;
  Completer<void>? scanning;

  @override
  Future<List<MidiPort>> discover() async {
    final result = [
      for (final id in ['A', 'B'])
        MidiPort(
          id,
          'Duplex $id',
          canReceive: true,
          canSend: true,
          wired: !grouped,
          connected: opened.contains(id),
        ),
    ];
    await scanning?.future;
    return result;
  }
}

// Public MIDI protocol fields only. Family 0x0010, member 9, firmware 1.16
// match the wired identity exchange. No user preset data is used.
const _query = [240, 126, 127, 6, 1, 247];
const _reply = [240, 126, 0, 6, 2, 0, 32, 68, 16, 0, 9, 0, 49, 46, 49, 54, 247];
final _panel = GmSysex.reportPreset(
  0,
  GmPreset.fromBytes(List.filled(32, 0)),
  editBuffer: true,
);
final _read = GmSysex.requestEditBuffer();
final _slot = GmSysex.reportPreset(3, GmPreset.fromBytes(List.filled(32, 0)));

void main() {
  test('the single identity request stays outside both read allowlists', () {
    final request = GmIdentity.request();
    expect(request, _query);
    expect(GmIdentity.isRequest(request), isTrue);
    expect(GmSysex.isReadRequest(request), isFalse);
    expect(Gm36Sysex.isReadRequest(request), isFalse);
    for (var i = 0; i < request.length; i++) {
      expect(GmIdentity.isRequest(request.toList()..[i] ^= 1), isFalse);
    }
    for (final invalid in [
      _reply,
      _panel,
      _read,
      _query.sublist(1),
      [..._query, 0],
    ]) {
      expect(GmIdentity.isRequest(invalid), isFalse);
    }
    request[2] = 1;
    expect(GmIdentity.request(), _query);
  });

  group('wired identity on an injected duplex route', () {
    late _Duplex driver;
    late MidiTransport route;
    TargetPlatform? original;

    void receive(List<int> bytes, {String id = 'A'}) =>
        driver.sources.add((id: id, bytes: bytes));

    Future<void> open() async {
      await route.refresh();
      await route.connect('A', 'A');
    }

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    Future<void> verify() async {
      driver.onWrite = (bytes) =>
          receive(GmIdentity.isRequest(bytes) ? _reply : _panel);
      await route.send(_read);
      await settle();
      driver.onWrite = null;
      expect(route.verifiedIdentity?.firmware, '1.16');
    }

    const plugged = [0, 0, 36, 1];
    const pc = [0xc0, 3];
    const power = [0xb0, 30, 93];
    final configRead = GmSysex.requestConfig();

    Future<void> settings([List<int> config = plugged]) async {
      await route.send(configRead);
      receive(GmSysex.reportConfig(config));
    }

    List<int> panel(int slot, {int soak = 0, int gain = 0}) =>
        GmSysex.reportPreset(
          slot,
          GmPreset.fromBytes(
            List.filled(32, 0)
              ..[1] = gain
              ..[31] = soak << 4,
          ),
          editBuffer: true,
        );

    Future<MidiWritePermit> start(List<int> command) async {
      await verify();
      await settings();
      final permit = route.prepareWrite([command]).authorize();
      await settings();
      await permit.send(command);
      return permit;
    }

    setUp(() async {
      original = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      driver = _Duplex();
      route = MidiTransport(driver: driver);
      await open();
    });

    tearDown(() async {
      debugDefaultTargetPlatformOverride = original;
      route.dispose();
      await driver.sources.close();
      await driver.setup.close();
    });

    for (final changed in [true, false]) {
      test(
        'setup during open revalidates duplex profile (changed=$changed)',
        () async {
          await route.disconnect();
          final gate = driver.opening = Completer<void>();
          final opening = route.connect('A', 'A');
          await settle();
          driver.grouped = changed;
          driver.setup.add(null);
          gate.complete();
          await opening;
          expect(route.connected, !changed);
          expect(route.canCheckIdentity, !changed);
          expect(driver.writes, isEmpty);
          if (changed) {
            expect(driver.opened, isEmpty);
          } else {
            await verify();
          }
        },
      );
    }

    test(
      'only a solicited panel from the selected ID starts an inquiry',
      () async {
        expect(route.canCheckIdentity, isTrue);
        await expectLater(route.send(_query), throwsStateError);
        receive(_reply);
        receive(_panel);
        await settle();
        expect(driver.writes, isEmpty);
        expect(route.allowsLive, isFalse);
        await route.send(_read);
        receive(_panel, id: 'B');
        receive(_slot, id: 'B');
        await settle();
        expect(driver.writes.length, 1);
        receive(_panel);
        await settle();
        expect(driver.writes.map((w) => w.bytes), [_read, _query]);
        expect(route.allowsLive, isFalse);
        receive(_reply, id: 'B');
        expect(route.verifiedIdentity, isNull);
        receive(_reply);
        expect(route.verifiedIdentity?.firmware, '1.16');
        expect(
          route.allowsLive && route.allowsMute && route.allowsPedals,
          isTrue,
        );
        expect(route.allowsSetup && route.allowsStore, isTrue);
        expect(route.allowsAudition, isTrue);
        expect(route.allowsPower || route.allowsRecall, isFalse);
        expect(route.counts.value.sent, 2);
        final live = route.beginLive(channel: 1);
        receive(_reply);
        expect(live.active, isFalse);
        expect(route.verifiedIdentity, isNull);
      },
    );

    test(
      'neither a reply nor a completed driver handoff suffices alone',
      () async {
        final first = Completer<void>();
        final second = Completer<void>();
        driver.onWrite = (bytes) {
          final identity = GmIdentity.isRequest(bytes);
          receive(identity ? _reply : _panel);
          return (identity ? second : first).future;
        };
        final read = route.send(_read);
        await settle();
        expect(driver.writes.length, 1);
        expect(route.verifiedIdentity, isNull);
        first.complete();
        await read;
        await settle();
        expect(driver.writes.length, 2);
        expect(route.verifiedIdentity, isNull);
        second.complete();
        await settle();
        expect(route.allowsLive, isTrue);
      },
    );

    test('wrong model, malformed and early replies abort a check', () async {
      for (final bad in [
        _reply.toList()..[10] = 6,
        _reply.toList()..[6] = 0,
        _reply.sublist(0, 15),
      ]) {
        await route.send(_read);
        receive(_panel);
        await settle();
        receive(bad);
        receive(_reply);
        expect(route.allowsLive, isFalse);
      }
      await route.send(_read);
      receive(_reply);
      receive(_panel);
      await settle();
      expect(
        driver.writes.where((w) => GmIdentity.isRequest(w.bytes)).length,
        3,
      );
      expect(route.verifiedIdentity, isNull);
      await route.send(_read);
      receive(_panel.toList()..[45] ^= 1);
      receive(_panel);
      await settle();
      expect(route.verifiedIdentity, isNull);
    });

    test(
      'overlap, cancellation, PC and reconnect discard late evidence',
      () async {
        await route.send(_read);
        await expectLater(route.send(_read), throwsStateError);
        receive(_panel);
        await settle();
        expect(driver.writes.length, 1);
        await route.send(_read);
        receive(_panel);
        route.forgetPanel();
        await settle();
        expect(driver.writes.length, 2);
        await verify();
        receive([0xc0, 2]);
        expect(route.allowsLive, isFalse);
        await verify();
        final permit = route.prepareWrite([
          [0xb0, 7, 30],
        ]).authorize();
        await expectLater(route.send(_read), throwsStateError);
        route.forgetPanel();
        expect(permit.active, isFalse);
        final gate = Completer<void>();
        driver.onWrite = (bytes) {
          if (GmIdentity.isRequest(bytes)) {
            receive(_reply);
            return gate.future;
          }
          receive(_panel);
        };
        await route.send(_read);
        await settle();
        await route.disconnect();
        await open();
        gate.complete();
        await settle();
        expect(route.verifiedIdentity, isNull);
        expect(route.allowsLive, isFalse);
      },
    );

    test('stored-slot announcements abort either handshake stage', () async {
      for (final afterPanel in [false, true]) {
        await route.send(_read);
        if (afterPanel) {
          receive(_panel);
          await settle();
        }
        receive(_slot);
        if (!afterPanel) receive(_panel);
        await settle();
        receive(_reply);
        expect(route.verifiedIdentity, isNull);
        expect(route.takeStartupRecheck(), isFalse);
      }
      expect(driver.writes.map((w) => w.bytes), [_read, _read, _query]);
    });

    test('unexpected slot revokes Live before forwarding the report', () async {
      await verify();
      final live = route.beginLive(channel: 1);
      final observed = <List<int>>[];
      final events = route.messages.listen((bytes) {
        expect(route.verifiedIdentity, isNull);
        expect(live.active, isFalse);
        observed.add(bytes);
      });
      addTearDown(events.cancel);
      receive(_slot);
      expect(observed, [_slot]);
      await expectLater(live.send([0xb0, 29, 71]), throwsStateError);
      expect(driver.writes.length, 2);
      expect(route.connected, isTrue);
    });

    test('non-Store permission never excuses a slot announcement', () async {
      await verify();
      final pedal = [0xb0, 7, 12];
      final permit = route.prepareWrite([pedal]).authorize();
      receive(_slot);
      expect(permit.active, isFalse);
      expect(route.verifiedIdentity, isNull);
      await expectLater(permit.send(pedal), throwsStateError);
      expect(driver.writes.length, 2);
    });

    test(
      'one matching addressed read is solicited, its duplicate is not',
      () async {
        await verify();
        final events = <List<int>>[];
        final sub = route.messages.listen(events.add);
        addTearDown(sub.cancel);
        await route.send(GmSysex.requestPreset(3));
        receive(_slot);
        expect(route.allowsLive, isTrue);
        receive(_slot);
        expect(route.allowsLive, isFalse);
        expect(events, [_slot, _slot]);
        await verify();
        await route.send(GmSysex.requestPreset(4));
        receive(_slot);
        expect(route.verifiedIdentity, isNull);
      },
    );

    test('a late addressed reply cannot inherit a new Live session', () async {
      await verify();
      final record = GmPreset.fromBytes(List.filled(32, 0));
      final bank = GmSysex.reportBank(List.filled(128, record));
      driver.onWrite = (_) => receive(bank);
      await route.send(GmSysex.requestBank());
      await route.send(GmSysex.requestBank());
      final changed = GmPreset.fromBytes(record.bytes.toList()..[1] = 1);
      final store = route.prepareWrite([
        GmSysex.writePreset(3, changed),
      ]).authorize();
      await store.exchange(GmSysex.requestBank());
      driver.onWrite = null;
      await store.exchange(GmSysex.requestPreset(3));
      store.close();
      final live = route.beginLive(channel: 1);
      receive(_slot);
      expect(live.active, isFalse);
      expect(route.verifiedIdentity, isNull);
      expect(driver.writes.last.bytes, GmSysex.requestPreset(3));
    });

    // Create the stream subscriptions inside the widget test zone so both
    // incoming microtasks and the topology debounce use its virtual clock.
    Future<void> subscribeWithClock() async {
      addTearDown(() => debugDefaultTargetPlatformOverride = original);
      route.dispose();
      route = MidiTransport(driver: driver);
      await open();
    }

    Future<void> verifyWithClock(WidgetTester tester) async {
      driver.onWrite = (bytes) =>
          receive(GmIdentity.isRequest(bytes) ? _reply : _panel);
      await route.send(_read);
      await tester.pump();
      driver.onWrite = null;
      expect(route.verifiedIdentity?.firmware, '1.16');
    }

    testWidgets('stalled output revokes Live before releasing queued edits', (
      tester,
    ) async {
      await subscribeWithClock();
      await verifyWithClock(tester);
      driver.writes.clear();
      final blocked = Completer<void>();
      driver.onWrite = (_) => blocked.future;
      final live = route.beginLive(channel: 1);
      const edit = [0xb0, 29, 12];
      final handoff = expectLater(
        live.send(edit),
        throwsA(isA<TimeoutException>()),
      );
      final delay = expectLater(live.sendDelayTime(107), throwsStateError);
      final level = expectLater(live.send([0xb0, 29, 13]), throwsStateError);
      await tester.pump(const Duration(milliseconds: 7999));
      expect(route.canProbe, isFalse);
      expect(live.active, isTrue);
      expect(driver.writes.single.bytes, edit);
      await tester.pump(const Duration(milliseconds: 1));
      await Future.wait([handoff, delay, level]);
      expect(route.connected, isFalse);
      expect(route.verifiedIdentity, isNull);
      expect(route.error, contains('MIDI output timed out'));
      expect(live.active, isFalse);
      expect(driver.writes.single.bytes, edit);

      // The normal recovery timer reopens the route only. The driver's
      // original completion cannot account for a send on this new route.
      driver.onWrite = null;
      await tester.pump(const Duration(seconds: 5));
      expect(route.connected, isTrue);
      expect(route.allowsLive, isFalse);
      expect(driver.writes.single.bytes, edit);
      await verifyWithClock(tester);
      final fresh = route.beginLive(channel: 1);
      final before = route.counts.value;
      blocked.complete();
      await tester.pump();
      expect(route.counts.value, before);
      expect(route.canProbe, isTrue);
      expect(fresh.active, isTrue);
      await fresh.send([0xb0, 29, 14]);
      expect(driver.writes.map((w) => w.bytes), [
        edit,
        _read,
        _query,
        [0xb0, 29, 14],
      ]);
    });

    testWidgets('a retired driver timeout cannot disconnect the replacement', (
      tester,
    ) async {
      await subscribeWithClock();
      await verifyWithClock(tester);
      final blocked = Completer<void>();
      driver.onWrite = (_) => blocked.future;
      final live = route.beginLive(channel: 1);
      final handoff = expectLater(
        live.sendDelayTime(42),
        throwsA(isA<TimeoutException>()),
      );
      final queued = expectLater(live.send([0xb0, 29, 13]), throwsStateError);
      await route.disconnect();
      await open();
      await verifyWithClock(tester);
      final replacement = route.beginLive(channel: 1);
      final revision = route.routeRevision;
      await tester.pump(const Duration(seconds: 8));
      await Future.wait([handoff, queued]);
      blocked.completeError(StateError('Late driver failure'));
      await tester.pump();
      expect(route.routeRevision, revision);
      expect(route.connected, isTrue);
      expect(route.retryProgress.value, isNull);
      expect(replacement.active, isTrue);
      expect(driver.writes.map((w) => w.bytes), [
        _read,
        _query,
        GmSysex.writeParameter(4, 42),
        _read,
        _query,
      ]);
    });

    testWidgets('a long DIN bank reply may precede the completed handoff', (
      tester,
    ) async {
      await subscribeWithClock();
      await verifyWithClock(tester);
      final record = GmPreset.fromBytes(List.filled(32, 0));
      final bank = GmSysex.reportBank(List.filled(128, record));
      expect(bank, hasLength(4108));
      final received = route.messages.first;
      driver.onWrite = (bytes) async {
        expect(bytes, GmSysex.requestBank());
        // 4,108 bytes at 31,250 baud, ten bits per byte (rounded up).
        await Future<void>.delayed(const Duration(milliseconds: 1315));
        receive(bank);
        await Future<void>.delayed(const Duration(seconds: 1));
      };
      final read = route.send(GmSysex.requestBank());
      await tester.pump(const Duration(milliseconds: 1315));
      expect(await received, bank);
      expect(route.canProbe, isFalse);
      await tester.pump(const Duration(seconds: 1));
      await read;
      expect(route.canProbe, isTrue);
      expect(route.verifiedIdentity, isNotNull);
    });

    testWidgets('slow successful edits each have their own handoff deadline', (
      tester,
    ) async {
      await subscribeWithClock();
      await verifyWithClock(tester);
      driver.writes.clear();
      final live = route.beginLive(channel: 1);
      const first = [0xb0, 29, 12];
      const second = [0xb0, 29, 13];
      const work = Duration(seconds: 5);
      driver.onWrite = (_) => Future<void>.delayed(work);
      final edits = Future.wait([live.send(first), live.send(second)]);
      expect(driver.writes.single.bytes, first);
      await tester.pump(work);
      expect(driver.writes.map((w) => w.bytes), [first, second]);
      await tester.pump(work);
      await edits;
      expect(route.canProbe, isTrue);
      expect(live.active, isTrue);
    });

    testWidgets('stale scan cannot restore eligibility after hotplug', (
      tester,
    ) async {
      await subscribeWithClock();
      final gate = driver.scanning = Completer<void>();
      final pending = route.refresh();
      await tester.pump();
      driver.grouped = true;
      driver.setup.add(null);
      var exposed = false;
      route.addListener(() {
        if (route.canCheckIdentity) exposed = true;
      });
      await tester.pump(const Duration(milliseconds: 300));
      gate.complete();
      await tester.pump();
      await pending;
      expect(exposed, isFalse);
      expect(route.connected, isFalse);
      await route.disconnect();
    });

    testWidgets('an expired slot read cannot excuse a later recall', (
      tester,
    ) async {
      await subscribeWithClock();
      driver.onWrite = (bytes) =>
          receive(GmIdentity.isRequest(bytes) ? _reply : _panel);
      await route.send(_read);
      await tester.pump();
      driver.onWrite = null;
      expect(route.allowsLive, isTrue);
      await route.send(GmSysex.requestPreset(3));
      await tester.pump(const Duration(seconds: 9));
      receive(_slot);
      expect(route.allowsLive, isFalse);
    });

    testWidgets('panel and identity deadlines fail closed without retries', (
      tester,
    ) async {
      await subscribeWithClock();
      await route.send(_read);
      await tester.pump(const Duration(seconds: 9));
      receive(_panel);
      await tester.pump();
      expect(driver.writes.length, 1);
      await route.send(_read);
      receive(_panel);
      await tester.pump();
      expect(driver.writes.length, 3);
      await tester.pump(const Duration(seconds: 4));
      receive(_reply);
      await tester.pump(const Duration(seconds: 30));
      expect(driver.writes.length, 3);
      expect(route.allowsLive, isFalse);
      expect(route.connected, isTrue);
    });

    testWidgets(
      'topology invalidates evidence even when the port ID survives',
      (tester) async {
        await subscribeWithClock();
        driver.onWrite = (bytes) =>
            receive(GmIdentity.isRequest(bytes) ? _reply : _panel);
        await route.send(_read);
        await tester.pump();
        final live = route.beginLive(channel: 1);
        final updates = <GmIdentity?>[];
        route.addListener(() => updates.add(route.verifiedIdentity));
        driver.setup.add(null);
        expect(updates, [null]);
        expect(live.active, isFalse);
        expect(route.canCheckIdentity, isFalse);
        await route.send(_read);
        await tester.pump(const Duration(milliseconds: 300));
        expect(route.canCheckIdentity, isTrue);
        expect(route.verifiedIdentity, isNull);
        expect(driver.writes.length, 3);
        await route.send(_read);
        await tester.pump();
        expect(route.allowsLive, isTrue);
      },
    );

    test(
      'power and recall require supported solicited config, channel and plug',
      () async {
        await verify();
        receive(GmSysex.reportConfig(plugged));
        expect(route.allowsSpeakerOff, isFalse);
        for (final invalid in [
          [0, 0],
          [0, 0, 37, 1],
          [0, 0, 36, 9],
        ]) {
          await settings(invalid);
          expect(route.allowsSpeakerOff, isFalse);
          expect(route.allowsPower || route.allowsRecall, isFalse);
        }
        await settings([0, 0, 36, 0]);
        expect(route.allowsSpeakerOff, isTrue);
        expect(route.allowsPower || route.allowsRecall, isFalse);
        for (final invalid in [
          pc,
          power,
          [0xb1, 30, 0],
        ]) {
          expect(() => route.prepareWrite([invalid]), throwsStateError);
        }
        route.prepareWrite([
          [0xb0, 30, 0],
        ]).cancel();
        await settings();
        expect(route.allowsRecall || route.allowsPower, isFalse);
        await verify();
        await settings();
        expect(route.allowsRecall && route.allowsPower, isTrue);
        expect(route.allowsReservedTransfer, isFalse);
        for (final invalid in [
          [0xc1, 3],
          [0xb1, 30, 93],
          [0xb0, 30, 90],
        ]) {
          expect(() => route.prepareWrite([invalid]), throwsStateError);
        }
        await settings([16, 0, 36, 1]);
        route.prepareWrite([
          [0xcf, 127],
        ]).cancel();
        route.prepareWrite([
          [0xbf, 30, 124],
        ]).cancel();
        receive([0xb0, 80, 127]);
        expect(
          route.allowsPower || route.allowsRecall || route.allowsSpeakerOff,
          isFalse,
        );
      },
    );

    test(
      'old reads, missing, unsolicited and changed preflight cannot authorize',
      () async {
        await verify();
        await settings();
        final noRead = route.prepareWrite([power]).authorize();
        await expectLater(noRead.send(power), throwsStateError);
        for (final change in [false, true]) {
          await verify();
          await settings();
          final permit = route.prepareWrite([pc]).authorize();
          if (change) await route.send(configRead);
          receive(GmSysex.reportConfig(change ? [0, 0, 36, 0] : plugged));
          expect(permit.active, isFalse);
          await expectLater(permit.send(pc), throwsStateError);
        }
        expect(driver.writes.every((m) => m.bytes.first == 240), isTrue);
      },
    );

    test(
      'a scoped recall needs two matching panels and status without re-inquiry',
      () async {
        final permit = await start(pc);
        final identity = route.verifiedIdentity;
        receive(pc);
        receive([0xb0, 16, 3]);
        receive(_slot);
        expect(permit.active, isTrue);
        for (var i = 0; i < 2; i++) {
          await permit.exchange(_read);
          receive(panel(3));
        }
        await settings([0, 8, 36, 3]);
        expect(permit.active, isTrue);
        permit.close();
        expect(route.verifiedIdentity, same(identity));
        expect(driver.writes.map((m) => m.bytes), [
          _read,
          _query,
          configRead,
          configRead,
          pc,
          _read,
          _read,
          configRead,
        ]);
        receive(pc);
        expect(route.verifiedIdentity, isNull);
      },
    );

    test('all canonical CC30 values need readback, including unplugged Speaker Off', () async {
      await verify();
      for (var step = 0; step < 5; step++) {
        final message = [0xb0, 30, 31 * step];
        final config = [0, 0, 36, step == 0 ? 0 : 1];
        await settings(config);
        if (step == 1) {
          // Cable was reconnected after Speaker Off.
          await verify();
          await settings(config);
        }
        final permit = route.prepareWrite([message]).authorize();
        await settings(config);
        await permit.send(message);
        receive(message);
        receive(GmSysex.reportParameter(30, message.last));
        await route.send(_read);
        receive(panel(0, soak: step));
        await settings(config);
        expect(permit.active, isTrue);
        permit.close();
        expect(route.verifiedIdentity, isNotNull);
      }
    });

    test(
      'wrong echoes, STORE, unsolicited panels and changed status interrupt',
      () async {
        for (final bad in [
          [0xc0, 4],
          [0xb0, 16, 4],
          [0xb0, 80, 127],
          panel(3),
          GmSysex.reportPreset(4, GmPreset.fromBytes(List.filled(32, 0))),
          GmSysex.reportConfig(plugged),
        ]) {
          final permit = await start(pc);
          receive(bad);
          expect(permit.active, isFalse, reason: '$bad');
          expect(route.verifiedIdentity, isNull);
          receive([0xb0, 80, 0]);
        }
        final permit = await start(power);
        await route.send(_read);
        receive(panel(0, soak: 3));
        await settings([0, 0, 36, 0]);
        expect(permit.active, isFalse);
        expect(route.verifiedIdentity, isNull);
      },
    );

    test(
      'out-of-order reads, wrong panel address or conflicting contents revoke',
      () async {
        final early = await start(pc);
        await expectLater(route.send(configRead), throwsStateError);
        expect(early.active, isFalse);
        for (final changed in [true, false]) {
          final permit = await start(pc);
          await route.send(_read);
          receive(panel(3));
          await route.send(_read);
          receive(changed ? panel(3, gain: 1) : panel(4));
          expect(permit.active, isFalse);
        }
        final mismatch = await start(power);
        await route.send(_read);
        receive(panel(0, soak: 4));
        expect(mismatch.active, isFalse);
      },
    );

    test(
      'conflicts and interruptions cannot be erased by later valid reports',
      () async {
        await verify();
        await settings();
        final proposal = route.prepareWrite([power]);
        receive(GmSysex.reportConfig([0, 0, 36, 0]));
        await settings();
        expect(proposal.authorize, throwsStateError);
        await verify();
        await settings();

        final permit = route.prepareWrite([pc]).authorize();
        await settings();
        receive(GmSysex.reportConfig(plugged));
        expect(permit.active, isFalse);
        await expectLater(permit.send(pc), throwsStateError);
        expect(
          driver.writes.every((event) => event.bytes.first == 240),
          isTrue,
        );

        final outstanding = await start(pc);
        await route.send(_read);
        outstanding.close();
        receive(panel(3));
        expect(route.verifiedIdentity, isNull);
        expect(route.checkingIdentity, isFalse);
        expect(driver.writes.last.bytes, _read);
      },
    );

    test(
      'delayed driver completion cannot bypass a setup interruption',
      () async {
        await verify();
        await settings();
        final permit = route.prepareWrite([power]).authorize();
        final pending = Completer<void>();
        driver.onWrite = (bytes) {
          receive(GmSysex.reportConfig(plugged));
          return pending.future;
        };
        final read = route.send(configRead);
        driver.setup.add(null);
        pending.complete();
        await read;
        expect(permit.active, isFalse);
        await expectLater(permit.send(power), throwsStateError);
        expect(driver.writes.last.bytes, configRead);
      },
    );

    testWidgets('expired preflight cannot be completed by a late report', (
      tester,
    ) async {
      await subscribeWithClock();
      driver.onWrite = (bytes) =>
          receive(GmIdentity.isRequest(bytes) ? _reply : _panel);
      await route.send(_read);
      await tester.pump();
      driver.onWrite = null;
      await settings();
      final permit = route.prepareWrite([power]).authorize();
      await route.send(configRead);
      await tester.pump(const Duration(seconds: 9));
      receive(GmSysex.reportConfig(plugged));
      expect(permit.active, isFalse);
      expect(route.verifiedIdentity, isNull);
      await expectLater(permit.send(power), throwsStateError);
    });

    test('Live only rejects a known incompatible receiver channel', () async {
      await verify();
      route.beginLive(channel: 1).close();
      await settings([0, 0]);
      route.beginLive(channel: 1).close();
      await settings([1, 0, 0, 1]); // Receive channel 2, Omni off.
      expect(() => route.beginLive(channel: 1), throwsStateError);
      final matching = route.beginLive(channel: 2);
      await matching.send([0xb1, 29, 25]);
      matching.close();
      await settings([17, 0, 0, 1]); // Receive channel 2, Omni on.
      final omni = route.beginLive(channel: 1);
      await omni.send([0xb0, 29, 26]);
      expect(
        driver.writes.where((m) => m.bytes.first != 0xf0).map((m) => m.bytes),
        [
          [0xb1, 29, 25],
          [0xb0, 29, 26],
        ],
      );
    });

    test('panel refresh cannot forget a known receiver restriction', () async {
      await verify();
      await settings();
      await verify();
      expect(route.liveChannelMismatch(2), 1);
      expect(() => route.beginLive(channel: 2), throwsStateError);
      await settings([0, 0]);
      expect(() => route.beginLive(channel: 2), throwsStateError);
      await settings([16, 0, 36, 1]);
      route.beginLive(channel: 2).close();
    });

    for (final cc in [7, 9, 20]) {
      test('CC$cc checks receiver at planning and driver handoff', () async {
        await verify();
        await settings();
        final message = [0xb1, cc, 127];
        expect(() => route.prepareWrite([message]), throwsStateError);
        await settings([16, 0, 36, 1]);
        final permit = route.prepareWrite([message]).authorize();
        receive(GmSysex.reportConfig(plugged));
        receive(GmSysex.reportConfig([16, 0, 36, 1]));
        await expectLater(permit.send(message), throwsStateError);
        expect(permit.active, isFalse);
        expect(driver.writes.where((e) => e.bytes.length == 3), isEmpty);
      });
    }

    test(
      'STORE on another channel notifies the watch without allowing probes',
      () async {
        await verify();
        final states = <bool>[];
        route.addListener(() => states.add(route.storeArmed));
        receive([0xb1, 80, 127]);
        receive([0xb0, 80, 0]);
        expect(route.canProbe, isFalse);
        receive([0xb1, 80, 0]);
        expect(route.canProbe, isTrue);
        expect(states, [true, false]);
      },
    );

    test('a plug indication alone cannot restore output permission', () async {
      await verify();
      await settings();
      await settings([0, 0, 36, 0]);
      await settings();
      expect(route.allowsPower || route.allowsRecall, isFalse);
      expect(route.allowsGlobalSoak, isFalse);
      await verify();
      await settings();
      expect(route.allowsPower, isTrue);
    });

    test(
      'only eleven level fields can use the dedicated native grant',
      () async {
        await verify();
        await settings();
        driver.writes.clear();
        const fields = {1, 21, 22, 23, 24, 25, 27, 28, 29, 56, 57};
        for (var field = -1; field <= 128; field++) {
          final grant = route.beginLive(channel: 1);
          if (!fields.contains(field)) {
            await expectLater(
              grant.sendNativeLevel(field, 1),
              throwsStateError,
            );
            expect(grant.active, isFalse);
            continue;
          }
          for (final code in [0, 1, 127, 128, 254, 255]) {
            await grant.sendNativeLevel(field, code);
            final sent = driver.writes.last;
            expect(sent.id, 'A');
            expect(sent.bytes, GmSysex.writeParameter(field, code));
            expect(() => sent.bytes[10] = 30, throwsUnsupportedError);
          }
        }
        expect(driver.writes, hasLength(fields.length * 6));
      },
    );

    test(
      'level validation cannot grant raw SysEx or bypass the controller subset',
      () async {
        await verify();
        driver.writes.clear();
        final subset = {29};
        final grant = route.beginLive(channel: 1, controllers: subset);
        subset.add(56);
        for (final code in [-1, 256]) {
          await expectLater(grant.sendNativeLevel(29, code), throwsRangeError);
        }
        await expectLater(grant.sendNativeLevel(56, 1), throwsStateError);
        expect(grant.active, isFalse);
        final raw = GmSysex.writeParameter(29, 1);
        await expectLater(route.send(raw), throwsStateError);
        await expectLater(
          route.beginLive(channel: 1).send(raw),
          throwsStateError,
        );
        expect(driver.writes, isEmpty);
      },
    );

    test(
      'a receiver change retires queued native levels before handoff',
      () async {
        await verify();
        await settings();
        driver.writes.clear();
        final block = Completer<void>();
        driver.onWrite = (_) => block.future;
        final grant = route.beginLive(channel: 1);
        final first = expectLater(
          grant.sendNativeLevel(29, 1),
          throwsStateError,
        );
        final queued = expectLater(
          grant.sendNativeLevel(57, 255),
          throwsStateError,
        );
        receive(GmSysex.reportConfig([1, 0, 0, 1]));
        expect(grant.active, isFalse);
        receive(GmSysex.reportConfig(plugged));
        block.complete();
        await Future.wait([first, queued]);
        expect(driver.writes.single.bytes, GmSysex.writeParameter(29, 1));
      },
    );

    test('a rehearsal Live grant cannot authorize native levels', () async {
      await route.disconnect();
      final rehearsal = MidiTransport.rehearsal(driver: driver);
      addTearDown(rehearsal.dispose);
      await rehearsal.refresh();
      await rehearsal.connect('A', 'A');
      final grant = rehearsal.beginLive(channel: 1, allowWireless: true);
      await expectLater(grant.sendNativeLevel(29, 50), throwsStateError);
      expect(grant.active, isFalse);
      expect(driver.writes, isEmpty);
    });

    test('Receiver mismatch revokes Live and drops queued controls', () async {
      await verify();
      await settings();
      driver.writes.clear();
      final block = Completer<void>();
      driver.onWrite = (_) => block.future;
      var revoked = 0;
      final live = route.beginLive(channel: 1, onRevoked: () => revoked++);
      final first = expectLater(live.send([0xb0, 29, 1]), throwsStateError);
      final second = expectLater(live.send([0xb0, 29, 2]), throwsStateError);
      receive(GmSysex.reportConfig([1, 0, 0, 1]));
      expect(live.active, isFalse);
      expect(revoked, 1);
      // The original grant must stay revoked even if the channel matches again.
      receive(GmSysex.reportConfig(plugged));
      block.complete();
      await Future.wait([first, second]);
      expect(driver.writes.single.bytes, [0xb0, 29, 1]);
    });

    test('quick connect never guesses between two duplex adapters', () async {
      await route.disconnect();
      await route.refresh();
      expect(route.ports, hasLength(2));
      expect(route.quickConnectPort, isNull);
      expect(driver.writes, isEmpty);
    });

    for (final platform in TargetPlatform.values) {
      test('verified duplex Live permission on $platform', () async {
        debugDefaultTargetPlatformOverride = platform;
        await route.disconnect();
        await open();
        expect(() => route.beginLive(channel: 1), throwsStateError);
        await verify();
        expect(route.allowsPower, isFalse);
        expect(route.allowsRecall, isFalse);
        final live = route.beginLive(channel: 1);
        await live.send([0xb0, 29, 1]);
        expect(driver.writes.last.bytes, [0xb0, 29, 1]);
        await route.disconnect();
        expect(live.active, isFalse);
        expect(route.verifiedIdentity, isNull);
      });
    }

    test('split, monitor-only and GM36 routes stay read-only', () async {
      driver.onWrite = (_) => receive(_panel);
      await route.connect('A', 'B');
      expect(route.canCheckIdentity, isFalse);
      await route.send(_read);
      route.dispose();
      route = MidiTransport(driver: driver, monitorOnly: true);
      await open();
      await route.send(_read);
      expect(route.canCheckIdentity, isFalse);
      route.dispose();
      route = MidiTransport.gm36(driver: driver);
      await open();
      await route.send(Gm36Sysex.requestEditBuffer());
      await expectLater(route.send(_query), throwsStateError);
      expect(route.canCheckIdentity, isFalse);
      await settle();
      expect(driver.writes.map((w) => w.bytes), [
        _read,
        _read,
        Gm36Sysex.requestEditBuffer(),
      ]);
    });
  }, skip: kIsWeb);
}
