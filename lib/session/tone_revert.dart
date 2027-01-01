part of 'amp_session.dart';

typedef _Tone = ({
  Map<int, int> values,
  Map<int, int> raw,
  Map<int, (int, EffectIndicatorSource)> switches,
});

/// A single undo point, scoped to one buffer and Live permission.
class _ToneHistory {
  _ToneHistory(this.target, {this.redo = false});
  final _Tone target;
  final bool redo;
  final edited = <int>{};
  // The source channel can remember an edit even when the next channel's
  // value happens to match the original. It still needs restoring on return.
  final cachedEdits = <int>{};
}

/// The exact preview shown to the user. Stale previews cannot be applied.
class ToneRevert {
  ToneRevert._(
    this._history,
    this._before,
    this._revision,
    this.live,
    this.controls,
  );
  final _ToneHistory _history;
  final _Tone _before;
  final int _revision;
  final bool live;
  final List<int> controls;
  bool get redo => _history.redo;

  String _display(int id, _Tone tone) {
    final parameter = byCc[id]!;
    final value = tone.values[id]!;
    if (parameter.choices.isNotEmpty) return parameter.display(value);
    if (id == 4) return '${delayMsForCode(tone.raw[4]!).round()} ms';
    final percent = id == 26 ? (tone.raw[12]! & 63) / 63 : tone.raw[id]! / 255;
    return '${(100 * percent).round()}%';
  }

  String get preview => [
    if (live) 'Changes the physical amp sound and possibly volume.',
    for (final id in controls) _line(id),
  ].join('\n');

  String _line(int id) {
    final before = _display(id, _before);
    final after = _display(id, _history.target);
    final label = byCc[id]!.label;
    if (before == after) {
      if (_history.cachedEdits.contains(id)) {
        final channel = _display(31, _history.target);
        return '$channel $label  restore $after';
      }
      final key = id == 26 ? 12 : id;
      return '$label (raw)  ${_before.raw[key]} → ${_history.target.raw[key]}';
    }
    return '$label  $before → $after';
  }
}

extension ToneEditing on AmpSession {
  _Tone _snapshotTone() =>
      (values: values, raw: rawValues, switches: Map.unmodifiable(_switches));

  Set<int> get _channelControls => {
    56,
    21,
    22,
    57,
    23,
    64,
    if (_send == null || _config?.globalEq == false) ...[24, 25],
  };

  void _recordChannelExit(_ToneHistory history, int next) {
    final channel = byCc[31]!;
    if (!live ||
        channel.indexFor(_values[31]!) !=
            channel.indexFor(history.target.values[31]!) ||
        channel.indexFor(next) == channel.indexFor(_values[31]!)) {
      return;
    }
    history.cachedEdits
      ..clear()
      ..addAll(
        history.edited
            .intersection(_channelControls)
            .where((id) => _raw[id] != history.target.raw[id]),
      );
  }

  // A Monitor gesture never reached the device. Restore the last observed
  // values locally before enabling Live, without sending any of them.
  void _leaveMonitor() {
    final baseline = _monitorBase;
    if (baseline == null) return;
    _monitorBase = null;
    for (final id in liveControllers) {
      _values[id] = baseline.values[id]!;
      if (baseline.raw.containsKey(id)) _raw[id] = baseline.raw[id]!;
    }
    _switches
      ..clear()
      ..addAll(baseline.switches);
    for (final level in effectLevelSwitch.keys) {
      _updateIndicator(level);
    }
    _revision++;
  }

  /// A knob can move after the first edit but before the editor touches
  /// that control. Preserve that input for Revert, including in monitor
  /// mode. Live echoes must never replace the pre-edit value.
  void _observeRevertInput(int cc) {
    if (_send == null || _auditioning) return;
    final id = cc == 36 ? 4 : cc;
    if (!liveControllers.contains(id)) return;
    if (_monitorBase case final baseline?) {
      _monitorBase = _withInput(baseline, id, includeRate: true);
    }
    final history = _history;
    if (history == null || history.redo) return;
    final edited = history.edited;
    if (live &&
        (edited.contains(id) ||
            (edited.contains(31) && _channelControls.contains(id)))) {
      return;
    }

    final target = _withInput(
      history.target,
      id,
      includeRate: id == 26 || !live || !edited.contains(26),
    );
    // Keep an already displayed confirmation immutable, even when input
    // updates the baseline for a subsequent confirmation.
    _history = _ToneHistory(target)
      ..edited.addAll(edited)
      ..cachedEdits.addAll(history.cachedEdits);
  }

  _Tone _withInput(_Tone target, int id, {required bool includeRate}) {
    final values = {...target.values, id: _values[id]!};
    final raw = {...target.raw};
    final switches = {...target.switches};
    if (effectLevelSwitch.containsValue(id)) {
      switches.remove(id);
      if (_switches[id] case final observed?) switches[id] = observed;
    }
    if (id == 12 || id == 26) {
      // Type and rate share one native byte. A rate report alone must
      // not promote the unsent type in a monitor draft to the baseline.
      if (includeRate) values[26] = _values[26]!;
      final mask = (id == 12 ? 192 : 0) | (includeRate ? 63 : 0);
      raw[12] = (raw[12]! & ~mask) | (_raw[12]! & mask);
    } else if (_raw.containsKey(id)) {
      raw[id] = _raw[id]!;
    }
    return (values: values, raw: raw, switches: switches);
  }

  /// Exclude unrelated external changes and performance-only controls.
  ToneRevert? get toneRevert {
    final history = _history;
    if (history == null ||
        foregroundBusy ||
        storeArmed ||
        (live && !panelCurrent)) {
      return null;
    }
    final target = history.target;
    final changed = changedControls(
      current: _values,
      currentRaw: _raw,
      stored: target.values,
      storedRaw: target.raw,
    );
    final ids = history.edited.intersection(changed);
    if (ids.contains(31)) {
      // A channel recall replaces these channel-local controls.
      ids.addAll(changed.intersection(_channelControls));
      ids.addAll(history.cachedEdits.intersection(_channelControls));
    }
    if (ids.isEmpty || (live && !ids.every(canSendLive))) return null;
    return ToneRevert._(
      history,
      _snapshotTone(),
      _revision,
      live,
      List.unmodifiable(ids),
    );
  }

  /// Apply the preview once, retaining its inverse until another edit.
  Future<void> revertTone(ToneRevert plan) async {
    if (!identical(plan._history, _history) ||
        plan._revision != _revision ||
        plan.live != live ||
        busy ||
        storeArmed ||
        (live && (!panelCurrent || !plan.controls.every(canSendLive)))) {
      throw StateError('Tone changed. Review the changes again.');
    }
    final target = plan._history.target;
    final inverse = _ToneHistory(plan._before, redo: !plan.redo)
      ..edited.addAll(plan.controls);
    _history = null;
    _changedPanel();
    if (live) {
      await _revertLive(plan.controls, target);
    } else {
      for (final id in plan.controls) {
        _values[id] = target.values[id]!;
        if (id == 12 || id == 26) {
          final mask = id == 12 ? 192 : 63;
          _raw[12] = (_raw[12]! & ~mask) | (target.raw[12]! & mask);
        } else if (target.raw.containsKey(id)) {
          _raw[id] = target.raw[id]!;
        }
        if (effectLevelSwitch.containsValue(id)) {
          _switches.remove(id);
          if (target.switches[id] case final saved?) _switches[id] = saved;
        }
      }
      // Restoring an inferred indicator must not manufacture a permanent
      // switch override. Use any newer status flags for that inference.
      if (_send != null) {
        for (final level in effectLevelSwitch.keys) {
          _updateIndicator(level);
        }
      }
      if (_sim case final simulator?) {
        simulator.revertBuffer(_raw);
        for (final id in plan.controls.where(effectLevelSwitch.containsValue)) {
          simulator.exchange(ControlChange(channel, id, _values[id]!).encode());
        }
      }
    }
    if (plan.live && !live) throw StateError('Live session ended.');
    _history = inverse;
    _announce();
  }

  // Reuse the Live grant and its final transport checks. Never send a PC,
  // preset, power, mute or pedal command. Stop at the first interruption.
  Future<void> _revertLive(List<int> controls, _Tone target) async {
    final send = _sendControl!;
    final generation = _liveGeneration;
    final route = _connection;
    final values = target.values;
    void check() {
      if (generation != _liveGeneration || _storeArmed || !panelCurrent) {
        throw StateError('Revert interrupted. Check the current amp tone.');
      }
    }

    final order = <int>{
      if (controls.contains(31)) 31,
      if (controls.contains(57)) 57,
      if (controls.contains(12)) 12,
      ...controls,
    };
    final initialGlobalEq = config?.globalEq;
    _auditioning = true;
    _announce();
    try {
      for (final id in order) {
        check();
        if ((id == 24 || id == 25) && config?.globalEq != initialGlobalEq) {
          throw StateError('EQ mode changed. Check the current amp tone.');
        }
        final value = switch (id) {
          // A type-only Revert keeps the current speed, including newer
          // controller input. Send CC26 only when rate is also being undone.
          12 => modulationControl(
            byCc[12]!.indexFor(values[12]!),
            order.contains(26) ? values[26]! : _values[26]!,
          ),
          _ => values[id]!,
        };
        // As with an individual Live edit, update the editor optimistically.
        // A hardware report can then refine the value. A full panel query
        // would revoke the Live grant and make immediate Redo impossible.
        final sendDelay = _sendDelayTime;
        final sendLevel = _sendNativeLevel;
        if (id == 4 && sendDelay != null) {
          final code = target.raw[4]!;
          _delayChannel = null;
          _setNative(id, code);
          await sendDelay(code);
        } else if (sendLevel != null && nativeLevelFields.contains(id)) {
          final code = target.raw[id]!;
          _delayChannel = null;
          _setNative(id, code);
          await sendLevel(id, code);
        } else {
          _control(id, value, local: true);
          await send(ControlChange(channel, id, value).encode());
        }
      }
      check();
    } catch (_) {
      if (route == _connection && generation == _liveGeneration) {
        invalidatePanel();
      }
      rethrow;
    } finally {
      if (route == _connection) {
        _auditioning = false;
        _announce();
      }
    }
  }
}
