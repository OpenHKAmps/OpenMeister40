part of 'amp_session.dart';

enum _PhysicalAction { recall, mute, soak, settings, pedal }

/// Frozen payload for one explicit confirmation. Preparation performs no I/O.
///
/// Give [message] to the transport's write planner. After confirmation, pass
/// that plan's single-use permit sender to [execute]. Only the write goes
/// through the permit. Verification reads use the established read route.
final class PhysicalOperation {
  PhysicalOperation._(
    this._amp,
    this._kind,
    List<int> bytes, {
    this._baseline,
    this._settings,
    this._channel,
    this._omni,
  }) : message = List.unmodifiable(bytes),
       _route = _amp._connection,
       _revision = _amp._revision;

  final List<int> message;

  /// The Global Mute button itself authorizes exactly one checked CC 9.
  /// Other physical operations still require a separate review.
  bool get isMute => _kind == _PhysicalAction.mute;

  bool get hasReadback => _kind != _PhysicalAction.pedal;
  final AmpSession _amp;
  final _PhysicalAction _kind;
  final GmConfig? _baseline;
  final GmConfig? _settings;
  final int? _channel;
  final bool? _omni;
  GmFrame? _response;
  final int _route;
  final int _revision;
  bool _used = false;
  bool _sent = false;
  bool _panelRequested = false;
  bool Function()? _isCurrent;
  bool get _verifiesPanel =>
      _baseline != null &&
      (_kind == _PhysicalAction.recall || _kind == _PhysicalAction.soak);
  bool get _checksConfig =>
      _verifiesPanel ||
      _kind == _PhysicalAction.mute ||
      _kind == _PhysicalAction.settings;
  final _recall = Completer<bool>();

  void _guard() {
    if (_amp._connection != _route ||
        _amp._operation != this ||
        _amp.storeArmed ||
        _interrupted ||
        _isCurrent?.call() == false) {
      throw StateError('AMP changed during confirmation or verification.');
    }
  }

  bool _interrupted = false;
  void _interrupt() {
    _interrupted = true;
    if (!_recall.isCompleted) _recall.complete(false);
  }

  // A returned command is never evidence of a change. Consume matching
  // echoes here so they cannot drive the ordinary footswitch path.
  bool _observeChannel(AmpMessage input) {
    if (!_checksConfig) return false;
    if (_sent && _verifiesPanel && !_panelRequested) {
      if (listEquals(input.encode(), message) ||
          (_kind == _PhysicalAction.recall &&
              input is ControlChange &&
              input.channel == _amp.channel &&
              input.cc == 16 &&
              input.value == message.last)) {
        return true;
      }
    }
    if (_sent &&
        _kind == _PhysicalAction.mute &&
        input is ControlChange &&
        listEquals(input.encode(), message)) {
      return false;
    }
    _interrupt();
    return false;
  }

  // Stage the panel until all reads succeed. A forwarded preset or
  // parameter report alone must never identify the sounding slot.
  bool _stagePanelReport(GmFrame frame) {
    if (!_verifiesPanel) return false;
    final recall = _kind == _PhysicalAction.recall;
    if (frame.command == 0x04) {
      return _sent &&
          !_panelRequested &&
          frame.parameterId == (recall ? 16 : 30) &&
          (recall
              ? frame.value == message.last
              : matchesPowerSoakReport(message.last, frame.value));
    }
    if (frame.command != 0x40) return false;
    if (!frame.isEditBuffer) {
      if (!_sent || _panelRequested || !recall || frame.slot != message.last) {
        _interrupt();
      }
      return true;
    }
    if (!_sent ||
        _amp._read != _Read.editBuffer ||
        !_amp._dispatched ||
        _amp._answered) {
      _interrupt();
      return true;
    }
    _response = frame;
    _amp._answer();
    return true;
  }

  bool _matchesConfig(GmConfig actual) {
    if (actual.compact || !actual.fromAmp) return false;
    final baseline = _baseline;
    if (!_sent) return listEquals(baseline?.bytes, actual.bytes);
    if (_verifiesPanel) {
      // A new program can change effect bypass and modified flags.
      return GmSettings.canEdit(actual) &&
          actual.bytes[0] == baseline!.bytes[0] &&
          actual.bytes[2] == baseline.bytes[2] &&
          actual.globalMute == baseline.globalMute &&
          actual.speakerConnected == baseline.speakerConnected;
    }
    if (_kind == _PhysicalAction.settings) {
      // Other status bits can legitimately change. A global Soak toggle
      // must retain positive plug evidence through the final report.
      return GmSettings.matches(_settings!, actual) &&
          (_settings.globalSoak == baseline!.globalSoak ||
              actual.speakerConnected == true);
    }
    if (actual.globalMute != (message.last == 127)) return false;
    if (baseline == null) return true;
    // Mute must not change routing, setup, Learn, or any effect mute bit.
    final before = baseline.bytes;
    final after = actual.bytes;
    return before[0] == after[0] &&
        before[2] == after[2] &&
        ((before[1] ^ after[1]) & ~GmConfig.longGlobalMute) == 0;
  }

  /// Rehearsal peers report a stored record. The wired path stages its own
  /// requested edit buffers and does not use this shortcut.
  void _observe(GmFrame frame) {
    if (_checksConfig) {
      if (frame.command == 0x50) {
        if (!_matchesConfig(frame.config)) _interrupt();
      } else if (frame.command == 0x04 || frame.command == 0x40) {
        final muteReport =
            _sent &&
            _kind == _PhysicalAction.mute &&
            frame.command == 0x04 &&
            frame.parameterId == 9 &&
            frame.value == message.last;
        if (!muteReport) _interrupt();
      }
    }
    if (_amp._read == _Read.editBuffer &&
            frame.command == 0x40 &&
            frame.isEditBuffer ||
        _amp._read == _Read.config && frame.command == 0x50) {
      if (_amp._dispatched && !_amp._answered) _response ??= frame;
    }
    if (_kind == _PhysicalAction.recall &&
        !_recall.isCompleted &&
        frame.command == 0x40 &&
        !frame.isEditBuffer) {
      _recall.complete(frame.slot == message.last);
    }
  }

  /// [isCurrent] should verify ownership and permit validity even after the
  /// last handoff, while the separate readback is still in progress.
  Future<void> execute(
    Future<void> Function(List<int>) send, {
    bool Function()? isCurrent,
  }) async {
    if (_used) throw StateError('This confirmation was already used.');
    _used = true;
    _amp._checkPhysical();
    if (_amp._connection != _route || _amp._revision != _revision) {
      throw StateError('AMP changed. Review the operation again.');
    }
    if (isCurrent?.call() == false) throw StateError('Confirmation expired.');
    _isCurrent = isCurrent;
    final int completedRevision;
    _amp._operation = this;
    _amp._error = null;
    _amp._revoke();
    _amp._revision++;
    _amp._announce();
    try {
      _guard();
      if (_amp._revision != _revision + 1) {
        throw StateError('AMP input changed before dispatch.');
      }
      if (_baseline != null) {
        // Compare against the exact report used to prepare the operation.
        // Do not silently merge a new mute mask into an approved payload.
        await _readBack(_Read.config);
        _guard();
        if (_amp._revision != _revision + 1 ||
            _amp.reportedMute != _baseline.globalMute ||
            !listEquals(_response?.config.bytes, _baseline.bytes)) {
          throw StateError('AMP settings changed. Review the operation again.');
        }
      }
      // Once CC9 leaves, a preflight mask is no longer mute evidence.
      // Keep a subsequent full report even if it contradicts the command.
      if (_kind == _PhysicalAction.mute) {
        _amp._config = null;
        _amp._reportedMute = null;
        _amp._values[9] = 0;
      }
      _sent = true;
      await send(message).timeout(_amp.timeout);
      _guard();
      if (_verifiesPanel) {
        await _verifyOutput();
      } else {
        switch (_kind) {
          case _PhysicalAction.pedal:
            // No independent stored field. Never claim verification from a
            // matching CC echo, nor synthesize an incoming pedal reading.
            return;
          case _PhysicalAction.recall:
            final recalled = await _recall.future.timeout(_amp.timeout);
            _guard();
            if (!recalled || _amp.slot != message.last || !_amp.hasPanel) {
              throw StateError('Expected preset was not confirmed by AMP.');
            }
          case _PhysicalAction.soak:
            await _readBack(_Read.editBuffer);
            _guard();
            if (_response?.preset.values[30] != message.last ||
                _amp._raw[30] != message.last) {
              throw StateError('Power Soak readback differs from the request.');
            }
          case _PhysicalAction.mute:
            await _readBack(_Read.config);
            _guard();
            if (!_confirmedConfig() ||
                _amp.reportedMute != (message.last == 127)) {
              throw StateError('Mute readback differs from the request.');
            }
          case _PhysicalAction.settings:
            await _readBack(_Read.config);
            _guard();
            if (!_confirmedConfig() ||
                _amp.reportedMute != _settings!.globalMute) {
              throw StateError(
                'AMP settings readback differs from the request.',
              );
            }
            // Do not let a CC36 fine adjustment bind to a CC4 from the
            // previous input route, or carry its pedal readings forward.
            if ((_channel != null && _channel != _amp._channel) ||
                (_omni != null && _omni != _amp._omni)) {
              _amp._forgetPerformance();
            }
            if (_channel case final channel?) {
              _amp._channel = channel;
            }
            if (_omni case final omni?) {
              _amp._omni = omni;
            }
        }
      }
      completedRevision = _amp._revision;
    } catch (error) {
      if (_amp._operation == this) {
        if (_sent && _kind == _PhysicalAction.mute) {
          // A parameter echo is not an independent mute readback.
          _amp._reportedMute = null;
          _amp._values[9] = 0;
        }
        _amp._havePanel = false;
        _amp._refreshRequired = true;
        if (_kind == _PhysicalAction.recall || _verifiesPanel) {
          _amp._reportedSlot = null;
          _amp._expectedProgram = null;
          _amp._panelAddress = null;
        }
        _amp._error = _sent
            ? 'AMP change unverified. Read the panel before retrying. $error'
            : 'AMP change canceled before dispatch. $error';
      }
      rethrow;
    } finally {
      _isCurrent = null;
      if (_amp._operation == this) {
        _amp._operation = null;
        _amp._announce();
      }
    }
    // Releasing busy state synchronously notifies listeners. A route change
    // or contradictory report there must not be announced as success.
    if (_checksConfig &&
        (_amp._connection != _route ||
            _amp._revision != completedRevision ||
            _amp.reportedMute != _response?.config.globalMute ||
            isCurrent?.call() == false)) {
      throw StateError('AMP changed as verification completed. Read again.');
    }
  }

  Future<void> _verifyOutput() async {
    final recall = _kind == _PhysicalAction.recall;
    // Allow queued echoes to drain before soliciting the current panel.
    // This pacing is an app choice, not an amplifier timing guarantee.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _guard();
    _panelRequested = true;
    await _readBack(_Read.editBuffer);
    final panel = _response;
    if (panel == null || !panel.isEditBuffer) {
      throw StateError('Missing current AMP tone.');
    }
    if (recall) {
      if (panel.slot != message.last) {
        throw StateError('AMP reported a different preset.');
      }
      await _readBack(_Read.editBuffer);
      final repeated = _response;
      if (repeated == null ||
          repeated.slot != message.last ||
          !listEquals(panel.preset.bytes, repeated.preset.bytes)) {
        throw StateError('The two AMP tone reports disagree.');
      }
    } else if (panel.preset.values[30] != message.last) {
      throw StateError('Power Soak readback differs from the request.');
    }
    await _readBack(_Read.config);
    if (!_confirmedConfig()) {
      throw StateError('AMP settings changed during verification.');
    }
    final status = _response!.config;
    if (recall) {
      _amp._reportedSlot = message.last;
      _amp._forgetEffects();
      _amp._havePanel = false;
    }
    if (!recall && _amp._localDraft) {
      // A power change does not authorize discarding unsent tone edits.
      _amp._raw[30] = _amp._values[30] = message.last;
      _amp._revision++;
    } else {
      _amp._publishPanel(panel, explicitPanel: true);
    }
    _amp._reportedMute = status.globalMute;
    _amp._values[9] = status.globalMute ? 127 : 0;
    _amp._observeMutes(status);
  }

  bool _confirmedConfig() {
    final reported = _response?.config;
    final current = _amp.config;
    return reported != null &&
        current != null &&
        _matchesConfig(reported) &&
        _matchesConfig(current);
  }

  Future<void> _readBack(_Read kind) async {
    _response = null;
    await _amp._query(kind, owner: this);
    _guard();
    if (_amp.error case final error?) throw StateError(error);
  }
}
