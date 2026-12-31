// Additional strict profiles for the offline performance analyzer.
// Each command is an expectation for an existing log, never a driver call.
part of 'analyze_performance.dart';

extension _Setup on _Experiment {
  void _expectConfig(GmFrame actual, {int? route, int mask = 0, int? status}) {
    final expected = baseline.config.payload.toList();
    if (route != null) expected[0] = route;
    expected[1] = mask;
    if (status != null) expected[3] = status;
    _same(actual.payload, expected, 'Unexpected route, mute, mode or status.');
    _check(
      actual.config.globalMute == (mask == 1),
      'Unexpected decoded mute state.',
    );
  }

  _Report _finish(String profile, {int? status}) {
    _same(reader.bank().payload, baseline.bank.payload, 'Final bank differs.');
    _panel(reader.panel());
    final end = reader.config();
    _expectConfig(end, status: status);
    reader.done();
    return {
      'profile': profile,
      'steps': steps,
      'complete': true,
      'sameFinalBank': true,
      'sameFinalPanel': true,
      'sameFinalConfig': _equal(end.payload, baseline.config.payload),
      'finalStatusXor': end.payload[3] ^ baseline.config.payload[3],
      'limit': 'Only recorded responses. No audio, receiver filtering, identity binding or persistence established.',
    };
  }

  _Report setup(String profile) {
    _expectConfig(baseline.config);
    switch (profile) {
      case 'identity':
        reader.send([240, 126, 127, 6, 1, 247]);
        final event = reader._event(false);
        final identity = GmIdentity.tryDecode(event.bytes);
        _check(
          event.us > reader.sentAt &&
              identity != null &&
              identity.deviceId == 0 &&
              identity.firmware == '1.16',
          'Expected GM40 identity and firmware 1.16.',
        );
        steps.add({
          'model': 'GM40',
          'firmware': '1.16',
          'responseUs': reader.responseUs,
        });
      case 'omni' || 'receiver':
        _check(
          baseline.config.payload[0] == 16,
          'Unexpected MIDI route baseline.',
        );
        for (final route in [profile == 'omni' ? 0 : 17, 16]) {
          // Writes carry no read-only status. All mode bits must survive both
          // the write and the immediate and delayed configuration reports.
          final command = [route, 0, baseline.config.payload[2], 0];
          reader.send(GmSysex.configFrame(command, fromAmp: false));
          final start = reader.sentAt;
          final immediate = reader.config();
          _expectConfig(immediate, route: route);
          final elapsed = reader.rows[reader.index - 1].us - start;
          _panel(reader.panel());
          _expectConfig(reader.config(), route: route);
          steps.add({
            'omni': immediate.config.omni,
            'receiver': immediate.config.midiChannel,
            'modePreserved': true,
            'writeToReportUs': elapsed,
          });
        }
      case 'checkedmute':
        for (final value in [127, 0]) {
          final request = [176, 9, value];
          reader.send(request);
          final start = reader.sentAt;
          // The status request was dispatched before the echo arrived.
          reader.send(GmSysex.requestConfig());
          final echo = reader._event(false);
          _check(echo.us > start, 'Bad echo time.');
          _same(echo.bytes, request, 'Expected mute echo.');
          _parameter(reader.receive(4), 9, value);
          final nativeUs = reader.rows[reader.index - 1].us - start;
          final mask = value == 0 ? 0 : 1;
          _expectConfig(reader.receive(80), mask: mask);
          final configUs = reader.rows[reader.index - 1].us - start;
          _panel(reader.panel());
          _expectConfig(reader.config(), mask: mask);
          steps.add({
            'mute': mask == 1,
            'nativeUs': nativeUs,
            'configUs': configUs,
          });
        }
      case 'audition':
        _audition();
      default:
        throw ControlError('Unsupported setup experiment.');
    }
    return _finish(profile);
  }

  void _engage() {
    _parameter(reader.control(9, 127), 9, 127);
    _expectConfig(reader.config(), mask: 1);
    _panel(reader.panel());
  }

  // The first recording ends before the channel's independent status read.
  // Only attest a recovered state with both other artifacts and exact links.
  _Report relief(Directory probe, Directory recovery) {
    _expectConfig(baseline.config);
    final original = baseline.panel.preset;
    final volume = original.values[57]!;
    _check(
      original.values[31] == 0 && volume >= 2 && volume.isEven,
      'Unexpected initial panel.',
    );
    _engage();
    final lower = volume - 2;
    _parameter(reader.control(57, lower ~/ 2), 57, lower);
    final start = reader.sentAt;
    _level(reader.panel(), 57, lower);
    _expectConfig(reader.config(), mask: 1);
    final inspection = reader.rows[reader.index - 1].us - start;
    reader.send(GmSysex.writeParameter(57, volume));
    _parameter(reader.receive(4), 9, 0);
    final release = reader.responseUs;
    _parameter(reader.receive(4), 57, volume);
    final restored = reader.responseUs;
    _panel(reader.panel());
    _expectConfig(reader.config());
    steps.add({
      'cc': 57,
      'mutedAtInspection': true,
      'inspectionUs': inspection,
      'nativeRestoreToReleaseReportUs': release,
      'nativeRestoreToLevelReportUs': restored,
      'mutedAfterRestore': false,
    });

    _engage();
    final switched = reader.control(31, 42);
    _check(switched.preset.values[31] == 42, 'Expected Crunch panel.');
    final expected = baseline.panel.payload.toList();
    expected.setRange(3, 17, switched.preset.bytes);
    expected[34] = (expected[34] & 0x78) | (switched.preset.bytes[31] & 7);
    _same(
      switched.payload,
      expected,
      'Shared fields changed during muted channel switch.',
    );
    reader.done();

    _check(
      FileSystemEntity.typeSync(probe.path, followLinks: false) ==
              FileSystemEntityType.directory &&
          probe.listSync(followLinks: false).length == 10,
      'Expected an isolated four-read capture.',
    );
    final files = verifiedProbeReplies(probe);
    _same(
      files['bank1']!,
      GmSysex.reportBank(baseline.bank.bank),
      'Independent bank mismatch.',
    );
    _same(
      files['panel']!,
      GmSysex.reportPreset(switched.slot, switched.preset, editBuffer: true),
      'Independent panel mismatch.',
    );
    final status = baseline.config.payload[3] & ~2;
    _expectConfig(GmSysex.decode(files['config']!), mask: 1, status: status);
    reader = _Reader(recovery);
    final fresh = reader.begin();
    _same(fresh.bank.payload, baseline.bank.payload, 'Recovery bank mismatch.');
    _same(fresh.panel.payload, switched.payload, 'Recovery panel mismatch.');
    _expectConfig(fresh.config, mask: 1, status: status);

    _panel(reader.control(31, 0));
    final clean = reader.sentAt;
    _panel(reader.panel());
    _expectConfig(reader.config(), mask: 1, status: status);
    final stillMuted = reader.rows[reader.index - 1].us - clean;
    _parameter(reader.control(9, 0), 9, 0);
    final explicit = reader.responseUs;
    _panel(reader.panel());
    _expectConfig(reader.config(), status: status);
    steps.add({
      'cc': 31,
      'mutedAtIndependentProbe': true,
      'mutedAfterClean': true,
      'cleanInspectionUs': stillMuted,
      'explicitReleaseUs': explicit,
      'mutedAfterRelease': false,
    });
    return _finish('relief', status: status);
  }

  void _audition() {
    // A single smaller Reverb CC against the baseline's projected editor
    // values. Exclude global EQ, Power Soak, pedals, mute and program changes.
    final raw = baseline.panel.preset.values;
    _check(
      baseline.config.config.globalEq && raw[31] == 0 && raw[29]! >= 2,
      'Unexpected audition baseline.',
    );
    const order = [
      31,
      57,
      56,
      64,
      21,
      22,
      23,
      12,
      26,
      1,
      4,
      27,
      28,
      29,
      52,
      53,
      54,
      55,
      63,
    ];
    final rate = raw[12]! & 63;
    final plan = <int, _Bytes>{};
    for (final id in order) {
      final value = switch (id) {
        31 || 64 || 55 || 63 => raw[id]!,
        52 || 53 || 54 => 127,
        26 => rate * 2 + (rate >= 32 ? 1 : 0),
        29 => (raw[29]! >> 1) - 1,
        _ => raw[id]! >> 1,
      };
      final bytes = plan[id] = [176, id, value];
      reader.send(bytes);
    }
    reader.send(GmSysex.requestEditBuffer());
    for (final bytes in plan.values) {
      _same(
        reader._event(false).bytes,
        bytes,
        'Missing or reordered audition echo.',
      );
    }
    final first = reader.receive(64);
    final panelUs = reader.responseUs;
    // These fields produced native reports in this trace. Other controls
    // have only echo and panel evidence, not separate parameter responses.
    const reported = [28, 4, 27, 1, 12, 56, 21, 22, 57, 23, 29];
    for (final id in reported) {
      _parameter(reader.receive(4), id, first.preset.values[id]!);
      _check(
        first.preset.values[id]! >> 1 == plan[id]!.last,
        'Audition projection differs.',
      );
    }
    final lastUs = reader.responseUs;
    _same(
      reader.panel().payload,
      first.payload,
      'Audition readbacks disagree.',
    );
    _expectConfig(reader.config());
    final expected = baseline.panel.payload.toList();
    // Only the low bits of mid and treble plus Reverb changed in this run.
    for (final offset in [5, 9, 14, 15]) {
      expected[3 + offset] = first.preset.bytes[offset];
    }
    _same(first.payload, expected, 'Changed an unrelated audition field.');
    for (final id in [22, 23, 29]) {
      final original = raw[id]!;
      _check(
        first.preset.values[id] != original,
        'Expected a changed audition field.',
      );
      reader.send(GmSysex.writeParameter(id, original));
      _parameter(reader.receive(4), id, original);
    }
    _panel(reader.panel());
    steps.add({
      'echoCount': order.length,
      'nativeCount': reported.length,
      'firstPanelUs': panelUs,
      'lastNativeUs': lastUs,
      'restoredFields': [22, 23, 29],
    });
  }
}
