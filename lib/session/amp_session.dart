import 'dart:async';

import 'package:flutter/foundation.dart';

import '../amp/conversion.dart';
import '../amp/midi.dart';
import '../amp/parameters.dart';
import '../midi/live_controllers.dart';
import '../protocol/settings.dart';
import '../protocol/sysex.dart';
import 'simulated_amp.dart';

part 'physical_operation.dart';
part 'panel_recovery.dart';
part 'tone_revert.dart';

enum _Read { editBuffer, bank, config, factoryBank, preset }

/// Why a GM40 effect switch is displayed this way. None of these sources
/// establish whether an effect can actually be heard.
enum EffectIndicatorSource {
  level,
  candidateMute,
  switchInput,
  localSwitch,
  draft,
}

/// One bank response, isolated from the last accepted snapshot until both
/// receipt and driver handoff succeed.
final class _BankRead {
  Uint8List? bytes;
}

/// An addressed comparison is never a recall, preview or bank snapshot.
final class _PresetRead {
  _PresetRead(this.slot);

  final int slot;
  GmPreset? result;
  String? failure;
}

/// Single source of truth for the editor. Physical connections start as monitors:
/// editing changes the local draft only until [enableLive]. A new inbound message may supersede
/// that draft. Physical changes outside Live require a [PhysicalOperation].
class AmpSession extends ChangeNotifier {
  AmpSession({
    this.timeout = const Duration(seconds: 8),
    this.onPanelReadFailure,
    this.canReadEffectStatus,
  });

  /// Invalidate transport evidence if an explicit panel read on this route
  /// fails or is superseded. Route teardown owns its own invalidation.
  final void Function()? onPanelReadFailure;

  /// Only the workstation with a verified Deluxe 40 may poll after a sweep.
  final bool Function()? canReadEffectStatus;
  final Duration timeout;
  Future<void> Function(List<int>)? _send;
  SimulatedAmp? _sim;
  Future<void> Function(List<int>)? _sendControl;
  Future<void> Function(int)? _sendDelayTime;
  Future<void> Function(int field, int code)? _sendNativeLevel;
  void Function()? _closeLive;
  Set<int> _enabledControllers = const {};
  bool _allowAudition = false;
  bool canSendLive(int cc) =>
      live && !_auditioning && _enabledControllers.contains(cc);
  bool get canAudition =>
      live &&
      _allowAudition &&
      _enabledControllers.containsAll(liveControllers);
  _ToneHistory? _history;
  // Independent of undo history. Revoking a permission or cancelling a
  // review must never promote an unsent draft to the hardware baseline.
  _Tone? _monitorBase;
  int _liveGeneration = 0;
  // Includes Live edits still waiting behind another driver handoff. Keep
  // ordinary edits responsive without treating an optimistic tone as saved.
  final _pendingLiveEdits = <int, int>{};
  bool _omni = false;
  bool get omni => _omni;
  bool get live => _sendControl != null;

  /// Drafts and the simulator retain all eight bits. A CC-only Live grant
  /// must never claim that it sent a native value.
  bool get canEditNativeDelay => !live || _sendDelayTime != null;

  /// Whether the editor can expose the full set of eight-bit level dials.
  /// Restricted CC-only sessions keep their existing seven-bit control path.
  bool get canEditNativeLevels =>
      !live ||
      (_sendNativeLevel != null &&
          _enabledControllers.containsAll(nativeLevelFields));
  bool get hasPanel => _havePanel;
  int _revision = 0;
  PhysicalOperation? _operation;
  bool _auditioning = false;
  bool get auditioning => _auditioning;
  int get routeGeneration => _connection;

  /// Changes with edits and incoming tone reports. A pending local save
  /// may only replace the editor while its original revision is current.
  int get toneRevision => _revision;

  _Read? _timedOut;
  bool _unreachable = false;
  bool get panelTimedOut => _timedOut == _Read.editBuffer;
  bool get awaitingRecovery => _unreachable || panelTimedOut;
  bool get settingsTimedOut => _timedOut == _Read.config;

  bool _localDraft = false;
  bool _recoveredDraft = false;
  bool _automaticPanel = false;
  bool _recoveryPanelReceived = false;
  GmFrame? _stagedPanel;

  /// Monitor edits and intentional stored previews can survive a brief wired
  /// interruption. Live edits are never reclassified as unsent local changes.
  bool get hasLocalDraft =>
      _recoveredDraft ||
      (_send != null && !live && (_localDraft || _selectedPreview));
  bool get recoveredDraft => _recoveredDraft;

  /// The reply to the last recovery probe completed on this route. It may
  /// confirm reachability without authorizing Live or replacing a draft.
  bool get recoveryPanelReceived => _recoveryPanelReceived;

  /// Invalidate evidence on an open port when the amp stops responding.
  void markUnreachable() {
    final send = _send;
    if (send == null) return;
    _resetLink(preserveDraft: true);
    _unreachable = true;
    _send = send;
    _refreshRequired = true;
    notifyListeners();
  }

  /// An automatic read never replaces a local draft. Use [refresh] for an
  /// explicit user decision to leave the draft and adopt the current panel.
  Future<void> recoverPanel({Duration? readTimeout}) =>
      _query(_Read.editBuffer, recovery: true, readTimeout: readTimeout);

  bool get panelCurrent => _send != null && _havePanel;
  bool get busy => reading || _operation != null || _auditioning;

  // Health checks still own the MIDI request slot. Only the presentation
  // layer may ignore that temporary ownership. Writes always check [busy].
  bool _checkingConnection = false;
  bool get foregroundReading => reading && !_checkingConnection;
  bool get foregroundBusy => busy && !_checkingConnection;

  /// Wait for a pending health check before revalidating a user action.
  Future<void>? get connectionCheck =>
      _checkingConnection ? _pending?.future : null;

  void _checkPhysical() {
    if (!panelCurrent || busy || _storeArmed) {
      throw StateError(
        'Read the current AMP panel first and check STORE is off.',
      );
    }
  }

  GmConfig _panelBaseline({required bool requireSpeaker}) {
    final current = _config;
    if (current == null ||
        current.compact ||
        !GmSettings.canEdit(current) ||
        current.midiLearn != false ||
        current.globalMute != reportedMute ||
        (current.omni != true && current.midiChannel != channel) ||
        (requireSpeaker && current.speakerConnected != true)) {
      throw StateError(
        'Check the AMP settings, MIDI channel and speaker connection.',
      );
    }
    return current;
  }

  /// A wired recall requires fresh settings and two independent requests
  /// for the active tone. Rehearsal peers report the stored slot directly.
  PhysicalOperation prepareRecall(int slot, {bool verifyPanel = false}) {
    _checkPhysical();
    return PhysicalOperation._(
      this,
      _PhysicalAction.recall,
      ProgramChange(channel, slot).encode(),
      baseline: verifyPanel ? _panelBaseline(requireSpeaker: true) : null,
    );
  }

  /// A pedal represents a momentary performance position, not the stored
  /// channel gain/volume. The GM40 bank has no corresponding readback.
  PhysicalOperation preparePedal(int cc, int position) {
    _checkPhysical();
    if (cc != 7 && cc != 20) throw ArgumentError.value(cc, 'cc');
    return PhysicalOperation._(
      this,
      _PhysicalAction.pedal,
      ControlChange(channel, cc, position).encode(),
    );
  }

  PhysicalOperation prepareMute(bool muted) {
    _checkPhysical();
    final baseline = _config;
    if (baseline != null &&
        (baseline.compact || baseline.globalMute != reportedMute)) {
      throw StateError('Read the current full AMP mute configuration first.');
    }
    return PhysicalOperation._(
      this,
      _PhysicalAction.mute,
      ControlChange(channel, 9, muted ? 127 : 0).encode(),
      baseline: baseline,
    );
  }

  /// Wired output changes require a checked settings baseline. Speaker Off
  /// remains available when the amp reports an empty speaker jack.
  PhysicalOperation prepareSoak(int raw, {bool verifyPanel = false}) {
    _checkPhysical();
    final soak = byCc[30]!;
    if (soak.rawFor(soak.indexFor(raw)) != raw) {
      throw ArgumentError.value(raw, 'raw', 'Use a canonical Power Soak step');
    }
    return PhysicalOperation._(
      this,
      _PhysicalAction.soak,
      ControlChange(channel, 30, raw).encode(),
      baseline: verifyPanel ? _panelBaseline(requireSpeaker: raw != 0) : null,
    );
  }

  PhysicalOperation prepareSettings({
    bool? globalEq,
    bool? globalSoak,
    int? midiChannel,
    bool? omni,
  }) {
    _checkPhysical();
    final current = _config;
    if (current == null || current.compact || !GmSettings.canEdit(current)) {
      throw StateError('Read a supported four-byte AMP configuration first.');
    }
    // Configuration writes carry the mute mask. Do not replay a stale bit.
    if (current.globalMute != reportedMute) {
      throw StateError('Read the current AMP mute state in settings first.');
    }
    final message = GmSettings.edit(
      current,
      globalEq: globalEq,
      globalSoak: globalSoak,
      midiChannel: midiChannel,
      omni: omni,
    );
    final expected = GmSettings.apply(current, message);
    if (GmSettings.matches(current, expected)) {
      throw StateError('No AMP settings have changed.');
    }
    return PhysicalOperation._(
      this,
      _PhysicalAction.settings,
      message,
      baseline: current,
      settings: expected,
      channel: midiChannel,
      omni: omni,
    );
  }

  /// A bank transfer can change active tone independently of the panel.
  /// Keep previous backups outside this live cache.
  void invalidatePanel({bool invalidateBank = false}) {
    _preview();
    _refreshRequired = true;
    _forgetEffects();
    _reportedSlot = null;
    _config = null;
    _forgetMute();
    if (invalidateBank) {
      _bank = const {};
      _rawBank = const {};
      _bankDump = null;
    }
    notifyListeners();
  }

  void applyVerifiedBank(List<int> bytes) {
    if (_send == null) throw StateError('No physical route.');
    _capture(bytes);
    invalidatePanel();
  }

  void _changedPanel() {
    _revision++;
    _operation?._interrupt();
  }

  // Scoped notifier for the operation part file.
  void _announce() => notifyListeners();

  /// Apply an APP preview to the simulated edit buffer only. An audition
  /// selects the channel before changing its local controls. It leaves power,
  /// global EQ and mute alone and carries bypasses outside the preset bytes.
  void auditionSimulated(AmpSession app, {required bool globalEq}) {
    final model = _sim;
    if (model == null || app.connected) {
      throw StateError('Audition requires APP and a simulator.');
    }
    final raw = GmPreset.fromValues({
      ...app.rawValues,
      30: _raw[30]!,
      if (globalEq) ...{24: _raw[24]!, 25: _raw[25]!},
    }).values;
    final controls = app.values;
    model.exchange(ControlChange(channel, 31, controls[31]!).encode());
    model.revertBuffer(raw);
    _history = null;
    _apply(raw, preservePedals: true);
    _preview();
    _values[9] = model.muted ? 127 : 0;
    for (final cc in effectLevelSwitch.values) {
      final value = controls[cc]! >= 64 ? 127 : 0;
      model.exchange(ControlChange(channel, cc, value).encode());
      _control(cc, value, local: true);
    }
    notifyListeners();
  }

  /// Audition the editor's current controls without recalling or storing a
  /// program. The transport separately enforces its own output allowlist.
  /// An interrupted audition may have changed some controls. Never retry it.
  Future<void> audition(
    Map<int, int> tone, {
    int? delayCode,
    Map<int, int> nativeLevels = const {},
  }) async {
    final send = _sendControl;
    final sendDelay = _sendDelayTime;
    final sendLevel = _sendNativeLevel;
    if (send == null || !canAudition || !panelCurrent || _storeArmed || busy) {
      throw StateError(
        'Read the current AMP tone and enable Live edits first.',
      );
    }
    final generation = _liveGeneration;
    final snapshot = Map<int, int>.of(tone);
    final levels = Map<int, int>.of(nativeLevels);
    for (final cc in liveControllers) {
      _validate(cc, snapshot[cc] ?? -1);
    }
    if (delayCode != null) {
      RangeError.checkValueInInterval(delayCode, 0, 255, 'delayCode');
      if (delayCode >> 1 != snapshot[4]) {
        throw ArgumentError('Delay code does not match the audition tone.');
      }
    }
    // Freeze and check both projections before the very first handoff.
    // Library data cannot introduce a new controller or a raw frame.
    for (final entry in levels.entries) {
      _validateLevel(entry.key, entry.value);
      if (entry.value >> 1 != snapshot[entry.key]) {
        throw ArgumentError('Native level does not match the audition tone.');
      }
    }
    // Channel selection may replace channel-local knobs. Send it first,
    // then levels before their bypass flags. Leave global EQ untouched.
    snapshot[12] = modulationControl(
      byCc[12]!.indexFor(snapshot[12]!),
      snapshot[26]!,
    );
    final order = [
      31,
      57,
      56,
      64,
      21,
      22,
      23,
      if (config?.globalEq == false) ...[24, 25],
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
    _auditioning = true;
    final route = _connection;
    _announce();
    try {
      for (final id in order) {
        if (_liveGeneration != generation ||
            _storeArmed ||
            !liveControllers.contains(id)) {
          throw StateError('Audition interrupted. Verify the current tone.');
        }
        // A settings report can arrive between any two handoffs. Never
        // introduce global EQ writes into a local audition.
        if ((id == 24 || id == 25) && config?.globalEq != false) continue;
        if (effectLevelSwitch.containsValue(id)) {
          // Some interfaces never echo the bypass controls. Supersede the
          // old indication before sending, so synchronous feedback wins.
          _switches[id] = (snapshot[id]!, EffectIndicatorSource.localSwitch);
          _values[id] = snapshot[id]!;
          _auditionSwitches.add(id);
        }
        if (id == 4 && delayCode != null && sendDelay != null) {
          await sendDelay(delayCode);
        } else if (sendLevel != null && levels.containsKey(id)) {
          await sendLevel(id, levels[id]!);
        } else {
          await send(ControlChange(channel, id, snapshot[id]!).encode());
        }
      }
      if (generation != _liveGeneration) {
        throw StateError('Audition interrupted. Verify the current tone.');
      }
      await refresh();
    } catch (error) {
      if (generation == _liveGeneration) disableLive();
      rethrow;
    } finally {
      if (route == _connection) {
        _auditioning = false;
        _announce();
      }
    }
  }

  set omni(bool enabled) {
    if (_omni != enabled) {
      _forgetPerformance();
      _changedPanel();
      _revoke();
    }
    _omni = enabled;
    notifyListeners();
  }

  /// This callback must validate its own control allowlist. Never persist
  /// the opt-in or reuse it when the underlying device changes.
  void enableLive(
    Future<void> Function(List<int>) sendControl, {
    Future<void> Function(int)? sendDelayTime,
    Future<void> Function(int field, int code)? sendNativeLevel,
    void Function()? onClose,
    Set<int> controllers = liveControllers,
    bool allowAudition = true,
  }) {
    if (!panelCurrent ||
        _pendingLiveEdits.isNotEmpty ||
        _storeArmed ||
        busy ||
        _refreshRequired ||
        _expectedProgram != null) {
      throw StateError(
        'Read the current panel and check STORE is off before Live.',
      );
    }
    final selected = Set<int>.unmodifiable(controllers);
    if (selected.isEmpty || !liveControllers.containsAll(selected)) {
      throw ArgumentError('Invalid Live controls.');
    }
    _leaveMonitor();
    _revoke();
    _closeLive = onClose;
    _enabledControllers = selected;
    _allowAudition = allowAudition;
    _localDraft = false;
    _sendControl = sendControl;
    _sendDelayTime = selected.contains(4) ? sendDelayTime : null;
    _sendNativeLevel = sendNativeLevel;
    notifyListeners();
  }

  void disableLive() {
    _revoke();
    notifyListeners();
  }

  void _revoke() {
    if (_pendingLiveEdits.isNotEmpty) {
      // Some edits may already have reached the amp. Neither the original
      // tone nor the displayed one is authoritative. Keep an explicit read
      // in flight and let its reply establish the new baseline.
      _havePanel = false;
      _refreshRequired = true;
      _changedPanel();
      _switches.removeWhere(
        (cc, state) =>
            _pendingLiveEdits.containsKey(cc) &&
            state.$2 == EffectIndicatorSource.localSwitch,
      );
      _pendingLiveEdits.clear();
      for (final level in effectLevelSwitch.keys) {
        _updateIndicator(level);
      }
    }
    _history = null;
    _cancelEffectChecks();
    _liveGeneration++;
    _sendControl = null;
    _sendDelayTime = null;
    _sendNativeLevel = null;
    _enabledControllers = const {};
    _allowAudition = false;
    final close = _closeLive;
    _closeLive = null;
    close?.call();
  }

  Future<void> _transmit(int cc, int value, {int? nativeCode}) async {
    final send = _sendControl;
    if (send == null || _storeArmed || !canSendLive(cc)) return;
    final generation = _liveGeneration;
    _pendingLiveEdits[cc] = (_pendingLiveEdits[cc] ?? 0) + 1;
    try {
      if (nativeCode == null) {
        await send(ControlChange(channel, cc, value).encode());
      } else if (cc == 4) {
        await _sendDelayTime!(nativeCode);
      } else {
        await _sendNativeLevel!(cc, nativeCode);
      }
    } catch (error) {
      if (generation != _liveGeneration) return;
      _revoke();
      _error = 'Live control stopped: $error';
      notifyListeners();
    } finally {
      // A completion from an old route must not settle a newer edit.
      if (generation == _liveGeneration) {
        final remaining = _pendingLiveEdits[cc]! - 1;
        if (remaining == 0) {
          _pendingLiveEdits.remove(cc);
        } else {
          _pendingLiveEdits[cc] = remaining;
        }
      }
    }
  }

  Completer<void>? _pending;
  bool _dispatched = false;
  bool _delivered = false;
  _BankRead? _bankRead;
  _PresetRead? _presetRead;
  Object? _pair;
  bool _pairInterrupted = false;
  int? _reportedSlot;
  int? _panelAddress;

  /// The panel address can anchor an explicit step, letter or comparison.
  /// It cannot prove which slot is active or authorize an implicit Store.
  int? get panelSlotHint =>
      panelCurrent && !slotKnown && !_refreshRequired ? _panelAddress : null;
  bool _refreshRequired = false;
  int? _expectedProgram;

  /// An accepted external program announcement still needs a live panel.
  int? get pendingProgram => _expectedProgram;

  bool _answered = false;
  Timer? _timer;
  _Read? _read;
  String? _error;
  GmIdentity? _identity;
  GmIdentity? get identity => _identity;
  int _connection = 0;
  GmConfig? _config;
  bool? _lastSpeakerStatus;
  int _channel = 1;
  int _slot = 0;
  final _pedalInput = <int, int>{};
  int? _delayChannel;

  /// Last incoming position, distinct from the default CC value. An echo
  /// on the selected route may come from a bridge or external controller.
  int? pedalInput(int cc) => _pedalInput[cc];

  void _forgetPerformance() {
    _pedalInput.clear();
    _delayChannel = null;
  }

  bool _storeArmed = false;
  bool _havePanel = false;
  bool _selectedPreview = false;

  /// Explicitly browsing stored records locally, separate from the live panel.
  bool get previewing => _selectedPreview;

  /// The screen can retain a last-known tone after a disconnect, timeout or
  /// incomplete footswitch recall. Only an actual report or deliberately
  /// selected bank preview is eligible as the source of a new Store.
  bool get hasStoreSource => simulated || panelCurrent || _selectedPreview;
  Map<int, int> _values = {...defaultValues};
  Map<int, int> _raw = ccToSysex(defaultValues);
  Map<int, Map<int, int>> _bank = const {};
  Map<int, Map<int, int>> _rawBank = const {};
  Uint8List? _bankDump;

  bool get simulated => _sim != null;
  bool get canRestore => simulated;
  bool get connected => simulated || _send != null;
  bool get reading => _pending != null || _pair != null;

  /// True while awaiting a settings reply, including the first connection read.
  bool get readingSettings => _read == _Read.config;
  String? get error => _error;

  /// Last raw configuration. Use [reportedMute] for the current indication.
  GmConfig? get config => _config;

  /// Explicit AMP mute evidence, or null when unavailable or invalidated.
  /// The simulator knows its own state. A physical transition described by
  /// manual §8.3 is reason to drop an ON indication, never proof of OFF.
  bool? get reportedMute => _sim?.muted ?? _reportedMute;
  bool? _reportedMute;
  int? _observedChannel;
  int? _observedVolume;
  int? _nativeVolume;

  void _forgetMute() {
    _reportedMute = null;
    _observedChannel = _observedVolume = _nativeVolume = null;
    _values[9] = 0;
  }

  // Keep independent baselines: drafts, PC previews and outgoing Live edits
  // can replace the editor values before actual feedback arrives. Compare the
  // channel sector, and respect volume changes below seven-bit CC resolution.
  void _observeMuteTrigger(int id, int value, {bool cc = false}) {
    final bool changed;
    if (id == 31) {
      final channel = byCc[31]!.indexFor(value);
      changed = _observedChannel != null && channel != _observedChannel;
      _observedChannel = channel;
    } else if (id == 57) {
      final volume = cc ? value : value >> 1;
      changed =
          _observedVolume != null && volume != _observedVolume ||
          !cc && _nativeVolume != null && value != _nativeVolume;
      if (!cc) {
        _nativeVolume = value;
      } else if (changed) {
        _nativeVolume = null;
      }
      _observedVolume = volume;
    } else {
      return;
    }
    if (changed && !simulated) {
      if (_reportedMute == true) _reportedMute = null;
      _values[9] = 0;
    }
  }

  bool get storeArmed => _storeArmed;
  int get slot => _slot;

  /// The displayed slot belongs to an addressed report, explicit preview,
  /// or program announcement. An edit-buffer address alone proves no slot.
  bool get slotKnown => simulated || _selectedPreview || _reportedSlot == slot;
  int get channel => _channel;
  Map<int, int> get values => Map.unmodifiable(_values);
  Map<int, int> get rawValues => Map.unmodifiable(_raw);

  /// Snapshot for an explicit Store. Presets have no separate bypass flags.
  /// Keep the live levels intact for editing, Revert and raw bank transfers.
  /// A compact status hint alone may dim an LED but cannot erase a level.
  Map<int, int> get storeValues {
    if (_pendingLiveEdits.isNotEmpty) {
      throw StateError('Wait for Live edits to finish before storing.');
    }
    return {
      ..._raw,
      for (final entry in effectLevelSwitch.entries)
        if (_bypassedForStore(entry.value)) entry.key: 0,
    };
  }

  bool _bypassedForStore(int toggle) {
    if (_switches[toggle] case final explicit?) return explicit.$1 < 64;
    return _config?.compact == false && _candidateMutes.contains(toggle);
  }

  Map<int, Map<int, int>> get bank => _bank;
  Map<int, Map<int, int>> get rawBank => _rawBank;

  /// Exact, validated full bank. A single preset or edit never changes this
  /// snapshot. Export before switching endpoints, which clears the cache.
  Uint8List? get bankDump => _bankDump?.asUnmodifiableView();

  set channel(int value) {
    RangeError.checkValueInInterval(value, 1, 16);
    if (_channel != value) {
      _forgetPerformance();
      _changedPanel();
      _revoke();
    }
    _channel = value;
    notifyListeners();
  }

  void _resetLink({bool preserveDraft = false}) {
    _unreachable = false;
    _timedOut = null;
    final keep = preserveDraft && hasLocalDraft;
    final history = keep ? _history : null;
    final preview = keep && _selectedPreview;
    _monitorBase = null;
    _recoveredDraft = false;
    _localDraft = false;
    _recoveryPanelReceived = false;
    _panelAddress = null;
    _changedPanel();
    _operation = null;
    _auditioning = false;
    _pair = null;
    _forgetEffects();
    _reportedSlot = null;
    _expectedProgram = null;
    _refreshRequired = false;
    _pendingLiveEdits.clear();
    _revoke();
    _finish(closing: true);
    _send = null;
    _sim = null;
    _forgetPerformance();
    _storeArmed = false;
    _havePanel = false;
    _selectedPreview = false;
    _identity = null;
    _connection++;
    _config = null;
    _lastSpeakerStatus = null;
    _forgetMute();
    _error = null;
    _bank = const {};
    _rawBank = const {};
    _bankDump = null;
    if (keep) {
      _history = history;
      _selectedPreview = preview;
      _holdDraft();
    }
  }

  /// Set [preserveDraft] only for an automatic recovery of the same pair.
  void connect(
    Future<void> Function(List<int>) send, {
    bool preserveDraft = false,
  }) {
    _resetLink(preserveDraft: preserveDraft);
    if (!_selectedPreview) _slot = 0;
    _send = send;
    notifyListeners();
  }

  void simulate() {
    _resetLink();
    _sim = SimulatedAmp();
    _slot = 0;
    _capture(_sim!.exchange(GmSysex.requestBank()));
    select(0);
  }

  void disconnect({bool preserveDraft = false}) {
    _resetLink(preserveDraft: preserveDraft);
    notifyListeners();
  }

  @override
  void dispose() {
    _resetLink();
    super.dispose();
  }

  /// Send only hard-coded read commands. Waiting starts before dispatch
  /// because synchronous and virtual endpoints may reply inside send().
  Future<void> _query(
    _Read operation, {
    PhysicalOperation? owner,
    _BankRead? staged,
    _PresetRead? preset,
    bool recovery = false,
    bool checkConnection = false,
    Duration? readTimeout,
  }) {
    if (_operation != owner || (_pair != null && staged == null)) {
      return Future.error(StateError('An AMP change is in progress.'));
    }
    if (_pending != null) {
      if (_read == operation) {
        final response = _pending!.future;
        // An explicit settings refresh takes over the active status read.
        if (_checkingConnection && !checkConnection) {
          _checkingConnection = false;
          _error = null;
          notifyListeners();
        }
        return response;
      }
      final link = _connection;
      return _pending!.future.then((_) {
        if (link == _connection) {
          return _query(
            operation,
            recovery: recovery,
            readTimeout: readTimeout,
          );
        }
      });
    }
    if (!connected) {
      _error = 'Connect an amplifier first.';
      notifyListeners();
      return Future.value();
    }
    final request = switch (operation) {
      _Read.preset => GmSysex.requestPreset(preset!.slot),
      _Read.bank => GmSysex.requestBank(),
      _Read.factoryBank => GmSysex.requestFactoryBank(),
      _Read.editBuffer => GmSysex.requestEditBuffer(),
      _Read.config => GmSysex.requestConfig(),
    };
    final pending = _pending = Completer<void>();
    _read = operation;
    _presetRead = preset;
    _checkingConnection = checkConnection;
    _timedOut = null;
    _automaticPanel = recovery;
    if (operation == _Read.editBuffer) {
      _recoveryPanelReceived = false;
      if (recovery && hasLocalDraft) _holdDraft();
    }
    _bankRead = switch (operation) {
      _Read.bank => staged ?? _BankRead(),
      _Read.factoryBank => staged,
      _ => null,
    };
    if (!_checkingConnection) _error = null;
    void fail(String message) {
      if (_pending != pending) return;
      _error = message;
      if (operation == _Read.editBuffer && !_recoveredDraft) {
        _preview(abandonRead: false);
        _refreshRequired = true;
      }
      if (operation == _Read.config) {
        _config = null;
        _reportedMute = null;
        _values[9] = 0;
      }
      _finish();
      notifyListeners();
    }

    _timer = Timer(readTimeout ?? timeout, () {
      if (_pending != pending) return;
      _timedOut = operation;
      fail('Timed out waiting for ${operation.name}.');
    });
    if (!_checkingConnection) notifyListeners();
    if (pending == _pending) {
      _dispatched = true;
      if (_sim case final amp?) {
        _delivered = true;
        receive(amp.exchange(request));
      } else {
        unawaited(
          Future<void>.sync(() => _send!(request)).then((_) {
            if (_pending != pending) return;
            _delivered = true;
            if (_answered) {
              final quiet = _checkingConnection;
              _finish(accepted: true);
              // Synchronous replies already published any status changes.
              if (!quiet) notifyListeners();
            }
          }, onError: (Object error) => fail('MIDI read failed: $error')),
        );
      }
    }
    return pending.future;
  }

  // A synchronous endpoint can return a complete reply before the driver
  // releases its output. Wait for both before allowing the next operation.
  void _answer() {
    if (!_dispatched) return;
    _answered = true;
    if (_delivered) _finish(accepted: true);
  }

  void _finish({bool accepted = false, bool closing = false}) {
    final retained = _stagedPanel;
    _stagedPanel = null;
    if (!closing && accepted && _error == null && retained != null) {
      if (_automaticPanel) {
        _recoveryPanelReceived = true;
      } else {
        _publishPanel(retained, explicitPanel: true);
      }
    } else if (_automaticPanel && accepted && _error == null && !closing) {
      _recoveryPanelReceived = _havePanel;
    }
    if (_read == _Read.editBuffer && accepted && _error == null) {
      _unreachable = false;
    }
    _automaticPanel = false;
    final failedPanel =
        !closing &&
        _send != null &&
        _read == _Read.editBuffer &&
        (!accepted ||
            _error != null ||
            (!_havePanel && !_recoveryPanelReceived));
    final bytes = _bankRead?.bytes;
    if (accepted &&
        _read == _Read.bank &&
        _pair == null &&
        _error == null &&
        bytes != null) {
      _capture(bytes);
    }
    if (_presetRead case final preset?) {
      if (!accepted || closing || _error != null) {
        preset.failure = _error ?? 'Preset read interrupted.';
      }
      _presetRead = null;
    }
    _bankRead = null;
    _dispatched = false;
    _answered = false;
    _delivered = false;
    _timer?.cancel();
    _timer = null;
    _checkingEffects.clear();
    _pending?.complete();
    _pending = null;
    _read = null;
    _checkingConnection = false;
    if (failedPanel) {
      _havePanel = false;
      _refreshRequired = true;
      if (!_recoveredDraft) _revoke();
      onPanelReadFailure?.call();
    }
  }

  /// A protected read never publishes either intermediate reply. If the
  /// route disappears, a delayed handoff cannot resume on its replacement.
  Future<Uint8List> readMatchingBank() async {
    if (_send == null || busy || _storeArmed) {
      throw StateError('A connected, idle AMP with STORE off is required.');
    }
    _revoke();
    _pairInterrupted = false;
    final token = _pair = Object();
    void check() {
      if (_pair != token || _storeArmed || _pairInterrupted) {
        throw StateError(
          'AMP connection or STORE state changed during backup.',
        );
      }
    }

    Future<Uint8List> read() async {
      check();
      final staged = _BankRead();
      await _query(_Read.bank, staged: staged);
      check();
      if (_error != null || staged.bytes == null) {
        throw StateError(_error ?? 'Missing bank report.');
      }
      return staged.bytes!;
    }

    try {
      final first = await read();
      final second = await read();
      check();
      if (!listEquals(first, second)) {
        throw StateError(
          'AMP changed between backup reads. No transfer prepared.',
        );
      }
      _capture(first);
      return first.asUnmodifiableView();
    } finally {
      if (_pair == token) {
        _pair = null;
        notifyListeners();
      }
    }
  }

  /// Read a factory reference without replacing the stored bank or panel.
  /// Reject interrupted requests, even when the previous driver replies late.
  Future<Uint8List> readFactoryBank() async {
    if (busy || simulated || !connected || live) {
      throw StateError(
        'Connect an idle Deluxe 40 before reading factory presets.',
      );
    }
    final route = routeGeneration;
    final result = _BankRead();
    await _query(_Read.factoryBank, staged: result);
    if (routeGeneration != route || result.bytes == null || _error != null) {
      throw StateError(_error ?? 'Factory read interrupted.');
    }
    return result.bytes!.asUnmodifiableView();
  }

  /// Fetch one stored record for comparison without selecting it or
  /// replacing the current tone, unsaved edits or last complete bank.
  /// The addressed reply cannot prove which program is sounding.
  Future<GmPreset> requestPreset(int slot) async {
    RangeError.checkValueInInterval(slot, 0, 127, 'slot');
    if (!connected || busy || _storeArmed || _pendingLiveEdits.isNotEmpty) {
      throw StateError('Wait for an idle AMP with STORE off.');
    }
    final route = routeGeneration;
    final read = _PresetRead(slot);
    await _query(_Read.preset, preset: read);
    if (route != routeGeneration) throw StateError('AMP route changed.');
    if (read.failure case final message?) throw StateError(message);
    return read.result ?? (throw StateError('Missing stored preset reply.'));
  }

  Future<void> requestBank() => _query(_Read.bank);
  Future<void> refresh() => _query(_Read.editBuffer);
  Future<void> requestConfig({Duration? readTimeout}) =>
      _query(_Read.config, readTimeout: readTimeout);

  /// A wired liveness check uses the same serialized request, timeout and
  /// report processing as a settings read. It never queues behind user work.
  Future<void> checkConnection({required Duration readTimeout}) {
    if (busy || !connected || simulated) return Future.value();
    return _query(
      _Read.config,
      readTimeout: readTimeout,
      checkConnection: true,
    );
  }

  // Identical settings may still provide new mute or effect evidence.
  // Compare the resulting editor state, not just the four response bytes.
  Record get _statusSnapshot => (
    _revision,
    _reportedMute,
    _values[9],
    _values[52],
    _values[53],
    _values[54],
    effectIndicatorSource(52),
    effectIndicatorSource(53),
    effectIndicatorSource(54),
    panelCurrent,
    _error,
  );

  final _switches = <int, (int, EffectIndicatorSource)>{};
  final _candidateMutes = <int>{};
  final _auditionSwitches = <int>{};

  /// A direct toggle wins over inferred state, including when the level is
  /// zero. The level itself is always available separately in [rawValues].
  EffectIndicatorSource effectIndicatorSource(int switchCc) {
    if (!effectLevelSwitch.containsValue(switchCc)) {
      throw ArgumentError.value(switchCc, 'switchCc');
    }
    if (_switches[switchCc] case final explicit?) return explicit.$2;
    if (!connected) return EffectIndicatorSource.draft;
    return _candidateMutes.contains(switchCc)
        ? EffectIndicatorSource.candidateMute
        : EffectIndicatorSource.level;
  }

  Timer? _effectTimer;
  final _queuedEffectChecks = <int>{};
  final _checkingEffects = <int>{};

  // A newer switch or local gesture supersedes only that effect. Changing
  // routes, programs, drafts or Live permissions retires the entire batch.
  void _cancelEffectChecks([int? switchCc]) {
    if (switchCc == null) {
      _queuedEffectChecks.clear();
      _checkingEffects.clear();
    } else {
      _queuedEffectChecks.remove(switchCc);
      _checkingEffects.remove(switchCc);
    }
    if (_queuedEffectChecks.isEmpty) {
      _effectTimer?.cancel();
      _effectTimer = null;
    }
  }

  bool get _canReadEffectStatus =>
      panelCurrent &&
      !hasLocalDraft &&
      !storeArmed &&
      !_auditioning &&
      _operation == null &&
      (!busy || readingSettings) &&
      canReadEffectStatus?.call() == true;

  // Native level reports can arrive without a matching bypass message.
  // Coalesce overlapping sweeps into one settings read, never a CC write.
  void _recheckEffect(int switchCc) {
    if (!_canReadEffectStatus) {
      _cancelEffectChecks(switchCc);
      return;
    }
    // A read already on the wire predates this movement. Its answer can
    // still resolve other effects but cannot override this newer gesture.
    _checkingEffects.remove(switchCc);
    _queuedEffectChecks.add(switchCc);
    _effectTimer?.cancel();
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 250), () async {
      if (readingSettings) await _pending!.future;
      if (!identical(timer, _effectTimer)) return;
      _effectTimer = null;
      if (!_canReadEffectStatus || busy) {
        _queuedEffectChecks.clear();
        return;
      }
      _checkingEffects.addAll(_queuedEffectChecks);
      _queuedEffectChecks.clear();
      unawaited(requestConfig());
    });
    _effectTimer = timer;
  }

  void _forgetEffects() {
    _cancelEffectChecks();
    _switches.clear();
    _auditionSwitches.clear();
    _candidateMutes.clear();
  }

  void _updateIndicator(int level) {
    final cc = effectLevelSwitch[level];
    if (cc == null) return;
    // Native value 1 is above minimum even though it projects to CC 0.
    _values[cc] =
        _switches[cc]?.$1 ??
        (_candidateMutes.contains(cc) || _raw[level] == 0 ? 0 : 127);
  }

  /// The provisional status flags may suppress a level inference. A clear
  /// bit cannot turn on a zero-level effect or cancel an explicit bypass.
  void _observeMutes(GmConfig config) {
    if (!config.compact) {
      // A fresh full status can correct unacknowledged audition toggles.
      // Explicit switch feedback removes its pending entry in _control.
      for (final cc in _auditionSwitches) {
        _switches.remove(cc);
      }
      _auditionSwitches.clear();
    }
    _candidateMutes.clear();
    if (config.modulationMuted) _candidateMutes.add(52);
    if (config.delayMuted) _candidateMutes.add(53);
    if (config.reverbMuted) _candidateMutes.add(54);
    for (final level in effectLevelSwitch.keys) {
      _updateIndicator(level);
    }
  }

  /// A preset contains levels but no transient effect bypass states.
  static Map<int, int> storedControls(Map<int, int> raw) {
    final cc = {...defaultValues, ...sysexToCc(raw)};
    for (final pair in effectLevelSwitch.entries) {
      cc[pair.value] = raw[pair.key] == 0 ? 0 : 127;
    }
    return cc;
  }

  void _apply(
    Map<int, int> raw, {
    bool preserveEffects = false,
    bool preservePedals = false,
  }) {
    if (preservePedals) {
      _delayChannel = null;
    } else {
      _forgetPerformance();
    }
    if (!preserveEffects) _forgetEffects();
    _raw = {...raw};
    _values = storedControls(raw);
    if (preserveEffects) {
      for (final level in effectLevelSwitch.keys) {
        _updateIndicator(level);
      }
    }
  }

  /// Carry local global controls into a newly selected APP or simulator
  /// preset. Preserve native fields even when adjacent values project to
  /// the same MIDI CC. The destination remains the Revert target.
  void keepLocalSettings(
    Map<int, int> previous, {
    required bool eq,
    required bool soak,
  }) {
    if (_send != null) {
      throw StateError('Physical EQ and power require an AMP readback.');
    }
    final retained = {
      if (eq) ...{24: previous[24]!, 25: previous[25]!},
      if (soak) 30: previous[30]!,
    };
    if (retained.isEmpty) return;
    final next = GmPreset.fromValues({..._raw, ...retained}).values;
    final changes = retained.keys.where((id) => next[id] != _raw[id]).toSet();
    if (changes.isEmpty) return;
    _history = _ToneHistory(_snapshotTone())..edited.addAll(changes);
    _changedPanel();
    _raw.addAll(retained);
    _values.addAll(sysexToCc(retained));
    _sim?.revertBuffer(_raw);
    notifyListeners();
  }

  void loadRaw(Map<int, int> raw) {
    final validated = GmPreset.fromValues(raw).values;
    _localDraft = _send != null;
    _history = null;
    _apply(validated);
    _preview();
    _loadSimulator();
    notifyListeners();
  }

  void load(Map<int, int> values) {
    for (final item in values.entries) {
      _validate(item.key, item.value);
    }
    final raw = ccToSysex({...defaultValues, ...values});
    _localDraft = _send != null;
    _history = null;
    _apply(raw);
    _preview();
    // Keep the canonical type and rate projected by _apply. A raw controller
    // alias must not make an unchanged preset look edited.
    for (final entry in values.entries) {
      if (entry.key != 12 && entry.key != 26) _values[entry.key] = entry.value;
    }
    for (final cc in effectLevelSwitch.values) {
      if (values[cc] case final value?) {
        _switches[cc] = (value, EffectIndicatorSource.localSwitch);
      }
    }
    _loadSimulator();
    notifyListeners();
  }

  void _loadSimulator() {
    if (_sim case final amp?) {
      amp.load(_raw);
      _observeMuteTrigger(31, _raw[31]!);
      _observeMuteTrigger(57, _raw[57]!);
      _values[9] = amp.muted ? 127 : 0;
    }
  }

  static void _validate(int cc, int value) {
    if (!byCc.containsKey(cc)) throw ArgumentError.value(cc, 'cc');
    RangeError.checkValueInInterval(value, 0, 127);
  }

  void _control(int cc, int value, {bool local = false}) {
    if (effectLevelSwitch.containsValue(cc)) {
      _cancelEffectChecks(cc);
    } else if (local && effectLevelSwitch.containsKey(cc)) {
      _cancelEffectChecks(effectLevelSwitch[cc]!);
    }
    if (cc == 16) {
      _program(value);
    } else if (cc == 80) {
      _storeArmed = value >= 64;
      if (_storeArmed) {
        if (_pair != null) _pairInterrupted = true;
        _changedPanel();
        _revoke();
      }
    } else if (cc == 4) {
      // Standalone CC4 supplies the high seven bits on GM40 firmware 1.16.
      // A following CC36 can still refine the least significant bit.
      _setNative(4, value << 1);
    } else if (cc == 36) {
      _raw[4] = delayFromControllers(_values[4]!, value);
    } else if (cc == 12 || cc == 26) {
      // A received CC12 inherits the last physical rate bit, even if a
      // Monitor draft has changed it locally. CC26 leaves the draft type
      // intact and _observeRevertInput updates only the baseline rate.
      final previous = cc == 12 && !local
          ? _monitorBase?.raw[12] ?? _raw[12]!
          : _raw[12]!;
      final packed = modulationFromControl(cc, value, previous);
      _raw[12] = packed;
      _values.addAll(sysexToCc({12: packed}));
    } else if (byCc.containsKey(cc)) {
      _values[cc] = value;
      _raw = ccToSysex(_values, original: _raw);
      if (effectLevelSwitch.containsValue(cc)) {
        _auditionSwitches.remove(cc);
        _switches[cc] = (
          value,
          local
              ? EffectIndicatorSource.localSwitch
              : EffectIndicatorSource.switchInput,
        );
      }
      // APP drafts have independent switch settings used by Audition.
      if (connected) _updateIndicator(cc);
    }
  }

  void _setNative(int field, int code) {
    _raw[field] = code;
    _values[field] = code >> 1;
    if (effectLevelSwitch[field] case final toggle?) {
      _cancelEffectChecks(toggle);
      if (connected) _updateIndicator(field);
    }
  }

  static void _validateLevel(int field, int code) {
    if (!nativeLevelFields.contains(field)) {
      throw ArgumentError.value(field, 'field', 'Expected a level dial.');
    }
    RangeError.checkValueInInterval(code, 0, 255, 'code');
  }

  /// Change one full-resolution level without altering its bypass switch.
  /// Workstation applies the paired switch gesture when appropriate.
  void editNativeLevel(int field, int code) {
    _validateLevel(field, code);
    if (live && (_sendNativeLevel == null || !canSendLive(field))) {
      throw StateError('Native level is unavailable on this Live route.');
    }
    if (code != _raw[field]) _edit(field, code >> 1, nativeCode: code);
  }

  /// Edit the full preset byte even if its seven-bit projection is unchanged.
  void editDelayTime(int code) {
    RangeError.checkValueInInterval(code, 0, 255, 'code');
    if (!canEditNativeDelay) {
      throw StateError('Native Delay Time is unavailable on this Live route.');
    }
    _edit(4, code >> 1, nativeCode: code);
  }

  void edit(int cc, int raw) => _edit(cc, raw);

  void _edit(int cc, int raw, {int? nativeCode}) {
    if (_auditioning) {
      throw StateError('Wait for the audition to finish before editing.');
    }
    _validate(cc, raw);
    // Two adjacent CC26 values describe the same rate. Keep explicit Live
    // messages on the wire without creating a draft or claiming an edit
    // that could later undo somebody else's speed change.
    final sameRate = cc == 26 && (raw >> 1) == (_raw[12]! & 63);
    if (sameRate && !live) return;
    if (_send != null && !live && (liveControllers.contains(cc) || cc == 30)) {
      if (panelCurrent) _monitorBase ??= _snapshotTone();
      _localDraft = true;
      if (_automaticPanel) {
        _holdDraft();
      } else if (_recoveredDraft && _read == _Read.editBuffer) {
        // A new gesture supersedes an earlier request to discard this draft,
        // even if its reply already arrived and only handoff is pending.
        _error = 'Panel read superseded by edit.';
        _finish();
      }
    }
    if (!sameRate &&
        (liveControllers.contains(cc) || (cc == 30 && _send == null))) {
      if (_history == null || _history!.redo) {
        _history = _ToneHistory(_snapshotTone());
      }
      if (cc == 31) _recordChannelExit(_history!, raw);
      _history!.edited.add(cc);
    }
    _delayChannel = null;
    _changedPanel();
    if (nativeCode != null) {
      if (_sim case final amp?) {
        receive(amp.exchange(GmSysex.writeParameter(cc, nativeCode)));
      } else {
        _setNative(cc, nativeCode);
        unawaited(_transmit(cc, raw, nativeCode: nativeCode));
        notifyListeners();
      }
      return;
    }
    // The editor presents separate effect type and speed controls. CC12
    // carries both on the wire, so keep speed when only type changes.
    final wireValue = cc == 12
        ? modulationControl(byCc[12]!.indexFor(raw), _values[26]!)
        : raw;
    if (_sim case final amp?) {
      receive(amp.exchange(ControlChange(channel, cc, wireValue).encode()));
    } else {
      _control(cc, wireValue, local: true);
      unawaited(_transmit(cc, wireValue));
      notifyListeners();
    }
  }

  /// A preview and the currently sounding program can now differ.
  void _preview({bool abandonRead = true}) {
    _cancelEffectChecks();
    _panelAddress = null;
    // An APP selection or load also supersedes a pending local Store.
    _changedPanel();
    if (_send == null) return;
    if (abandonRead && _read == _Read.editBuffer) {
      _error = 'Panel read superseded by preview.';
      _finish();
    }
    _revoke();
    _havePanel = false;
    _selectedPreview = false;
  }

  void select(int slot) {
    _localDraft = false;
    _history = null;
    _slot = RangeError.checkValueInInterval(slot, 0, 127);
    if (_sim case final amp?) {
      receive(amp.exchange(ProgramChange(channel, slot).encode()));
    } else {
      _preview();
      final raw = _rawBank[slot];
      _selectedPreview = raw != null;
      if (raw != null) _apply(raw);
      notifyListeners();
    }
  }

  // A footswitch can send multiple PCs before the first panel response.
  // Wait for live data. A cached preset may have different EQ and power.
  void _program(int program) {
    _config = null;
    _forgetMute();
    if (hasLocalDraft && _operation == null) {
      _holdDraft();
      _interruptRecoveredRead();
      return;
    }
    _localDraft = false;
    _panelAddress = null;
    _revoke();
    _selectedPreview = false;
    _havePanel = false;
    _forgetPerformance();
    _forgetEffects();
    for (final level in effectLevelSwitch.keys) {
      _updateIndicator(level);
    }
    if (_read == _Read.editBuffer && _dispatched) {
      // An anonymous response to an older read cannot identify this recall.
      _error = 'Program changed during panel read. Refresh the panel.';
      _answer();
    }
    _expectedProgram = program;
    _reportedSlot = _slot = program;
  }

  /// Consume one complete transport event. Never route received data back
  /// to the physical port, including footswitch traffic and echoed queries.
  void receive(List<int> bytes) {
    if (!connected || bytes.isEmpty) return;
    try {
      if (bytes.first == 0xf0) {
        if (GmIdentity.tryDecode(bytes) case final reply?) {
          _identity = reply;
          notifyListeners();
          return;
        }
        // Ignore other manufacturers on shared ports.
        if (bytes.length < 4 ||
            bytes[1] != 0 ||
            bytes[2] != 0x20 ||
            bytes[3] != 0x44) {
          return;
        }
        if (GmSysex.isFsmPresetEcho(bytes)) return;
        final frame = GmSysex.decode(bytes);
        if (!frame.fromAmp) return;
        // Consume the addressed reply before the draft, unsolicited preset
        // and live panel handlers. Even a matching edit-buffer hint is not
        // the requested stored preset.
        final read = _presetRead;
        if (read != null && _dispatched && frame.command == 0x40) {
          if (_answered || frame.isEditBuffer || frame.slot != read.slot) {
            _error = 'Unexpected stored preset reply.';
          } else {
            read.result = frame.preset;
          }
          _answer();
          notifyListeners();
          return;
        }
        if (_recoveredDraft && _protectFromReport(frame)) return;
        if (_operation?._stagePanelReport(frame) == true) return;
        _operation?._observe(frame);
        switch (frame.command) {
          case 0x04:
            _revision++;
            _delayChannel = null;
            final id = frame.parameterId;
            final v = frame.value;
            if (_selectedPreview && !_previewInput(id)) return;
            if (id == 16 || id == 80 || byCc[id]?.isTransient == true) {
              if (v <= 127 && (id == 7 || id == 20)) _pedalInput[id] = v;
              if (id == 9) {
                // The CC threshold is not a verified SysEx mapping. Do not
                // interpret an intermediate native report as confirmed OFF.
                _reportedMute = switch (v) {
                  0 => false,
                  127 => true,
                  _ => null,
                };
              }
              if (v <= 127) _control(id, v);
            } else if (byCc.containsKey(id)) {
              final parameter = byCc[id]!;
              final updated = sysexToCc({id: v});
              _observeMuteTrigger(id, v);
              _values.addAll(updated);
              if (id == 26) {
                _raw = ccToSysex(_values, original: _raw);
              } else {
                _raw[id] = parameter.choices.isEmpty || id == 12
                    ? v
                    : updated[id]!;
              }
              _updateIndicator(id);
              if (effectLevelSwitch[id] case final switchCc?) {
                if ((_values[switchCc]! >= 64) != (v != 0)) {
                  _recheckEffect(switchCc);
                } else {
                  _cancelEffectChecks(switchCc);
                }
              }
            }
            _observeRevertInput(id);
          case 0x40:
            // Even the correct stored record can differ from the live
            // panel when EQ or Power Soak is global. Keep the announcement,
            // but never use a stored reply as a physical editing baseline.
            if (!frame.isEditBuffer &&
                !simulated &&
                _operation?._kind != _PhysicalAction.recall) {
              if (_pair != null) _pairInterrupted = true;
              if (_expectedProgram == null) invalidatePanel();
              return;
            }
            final explicitPanel =
                _read == _Read.editBuffer &&
                _dispatched &&
                !_answered &&
                frame.isEditBuffer;
            if (!explicitPanel &&
                frame.isEditBuffer &&
                (_selectedPreview ||
                    _refreshRequired ||
                    _expectedProgram != null)) {
              return;
            }
            if (explicitPanel &&
                _automaticPanel &&
                _expectedProgram != null &&
                frame.slot != _expectedProgram) {
              // Keep the announcement pending, but no longer use it as a
              // known slot for Compare or Store after contradictory evidence.
              _reportedSlot = null;
              _error = 'Program and panel differ. Read the current tone.';
              _answer();
              return;
            }
            _publishPanel(frame, explicitPanel: explicitPanel);
            if (frame.isEditBuffer && _read == _Read.editBuffer) _answer();
          case 0x41:
          case 0x51:
            if (_read !=
                (frame.command == 0x51 ? _Read.factoryBank : _Read.bank)) {
              return;
            }
            final bank = _bankRead;
            if (bank == null || !_dispatched) return;
            if (bank.bytes != null) {
              _error = 'Duplicate AMP bank reply. Read the bank again.';
            } else {
              bank.bytes = Uint8List.fromList(bytes);
            }
            _answer();
          case 0x50:
            final before = _checkingConnection ? _statusSnapshot : null;
            final reported = frame.config;
            if (reported.speakerConnected case final connected?) {
              if (_lastSpeakerStatus != null &&
                  _lastSpeakerStatus != connected) {
                // Neither jack state tells us the new Power Soak position.
                // Reconnecting cannot make the previous wattage current.
                _changedPanel();
                _havePanel = false;
                _refreshRequired = true;
                _panelAddress = null;
                _revoke();
                if (_read == _Read.editBuffer) {
                  _error = 'Speaker status changed. Read the current tone.';
                  _finish();
                }
              }
              _lastSpeakerStatus = connected;
            }
            final changed = !listEquals(_config?.bytes, reported.bytes);
            if (changed) _revision++;
            if (changed || !_checkingConnection) _config = reported;
            _reportedMute = reported.globalMute;
            if (_checkingEffects.isNotEmpty &&
                readingSettings &&
                _dispatched &&
                !_answered &&
                !reported.compact &&
                _canReadEffectStatus) {
              // Only this query's still-current switches defer to the real
              // bypass bits. Unrelated and newer switch inputs stay explicit.
              for (final cc in _checkingEffects) {
                _switches.remove(cc);
              }
            }
            if (!_selectedPreview && !_recoveredDraft) _observeMutes(reported);
            _values[9] = reported.globalMute ? 127 : 0;
            if (_read == _Read.config) _answer();
            if (before != null && before == _statusSnapshot) return;
          default:
            return;
        }
      } else {
        final msg = AmpMessage.decode(bytes);
        if (_recoveredDraft && msg != null && _protectFromChannel(msg)) return;
        if (msg != null && _operation?._observeChannel(msg) == true) return;
        if (msg is ControlChange && (omni || msg.channel == channel)) {
          if (_selectedPreview && !_previewInput(msg.cc)) return;
          _revision++;
          if (msg.cc == 7 || msg.cc == 20) _pedalInput[msg.cc] = msg.value;
          if (msg.cc == 36 && _delayChannel != msg.channel) return;
          _delayChannel = msg.cc == 4 ? msg.channel : null;
          // A CC may only be a forwarded controller message. It can make a
          // previous indication uncertain, but cannot establish amp status.
          if (msg.cc == 9 && _reportedMute != (msg.value >= 64)) {
            _reportedMute = null;
          }
          _observeMuteTrigger(msg.cc, msg.value, cc: true);
          _control(msg.cc, msg.value);
          _observeRevertInput(msg.cc);
        } else if (msg is ProgramChange && (omni || msg.channel == channel)) {
          _revision++;
          _program(msg.program);
        } else {
          return;
        }
      }
    } on FormatException catch (e) {
      _error = e.message;
      if (_presetRead != null) _answer();
    }
    notifyListeners();
  }

  // Keep live tone reports out of an intentional bank preview. Continue
  // monitoring performance inputs, mute, program changes and STORE state.
  static bool _previewInput(int id) =>
      id == 7 || id == 20 || id == 9 || id == 16 || id == 80;

  void _publishPanel(GmFrame frame, {required bool explicitPanel}) {
    // Explicitly replacing a Monitor draft must also discard any unsent
    // bypass toggles. A panel alone has no switch fields to overwrite them.
    if (explicitPanel || !frame.isEditBuffer) _leaveMonitor();
    if (_recoveredDraft) _forgetEffects();
    _recoveredDraft = false;
    _localDraft = false;
    // A channel switch can itself report the entire panel.
    if (explicitPanel ||
        !frame.isEditBuffer ||
        !(_history?.edited.contains(31) ?? false)) {
      _history = null;
    }
    // A solicited address change is insufficient to identify a preset,
    // but bypass, mute and pedal evidence may belong to the old tone.
    final previousAddress = _reportedSlot ?? _panelAddress;
    final disputed =
        explicitPanel &&
        previousAddress != null &&
        frame.slot != previousAddress;
    if (disputed) {
      _forgetMute();
      _config = null;
    }
    // A manual retry can corroborate a disputed announcement. Any
    // different panel address remains just a display hint.
    if (explicitPanel) {
      if (frame.slot == _expectedProgram) {
        _reportedSlot = _expectedProgram;
      } else if (frame.slot != _reportedSlot) {
        _reportedSlot = null;
      }
    }
    _expectedProgram = null;
    _refreshRequired = false;
    _revision++;
    // An unsolicited panel can update the tone but cannot introduce
    // a new hint. Drop a conflicting hint until the next explicit read.
    if (explicitPanel) {
      _panelAddress = frame.slot;
    } else if (!frame.isEditBuffer || _panelAddress != frame.slot) {
      _panelAddress = null;
    }
    if (!frame.isEditBuffer) _reportedSlot = frame.slot;
    _slot = _reportedSlot ?? 0;
    final previous = _values;
    final preservePedals = frame.isEditBuffer && _havePanel && !disputed;
    _apply(
      frame.preset.values,
      preserveEffects: frame.isEditBuffer && !_selectedPreview && !disputed,
      preservePedals: preservePedals,
    );
    _observeMuteTrigger(31, _raw[31]!);
    _observeMuteTrigger(57, _raw[57]!);
    _values[9] = reportedMute == true ? 127 : 0;
    // Unsolicited panels update the observed levels but say nothing about
    // bypass. Keep the local switch draft out of the next Live session.
    if (_monitorBase case final baseline?) {
      _localDraft = !mapEquals(_switches, baseline.switches);
      _monitorBase = _localDraft
          ? (values: values, raw: rawValues, switches: baseline.switches)
          : null;
    }
    if (preservePedals) {
      // Channel-change reports omit the performance positions.
      for (final id in [7, 20]) {
        _values[id] = previous[id]!;
      }
    }
    _selectedPreview = false;
    _havePanel = true;
  }

  static List<GmPreset> _decodeBank(List<int> dump) {
    final frame = GmSysex.decode(dump);
    if (!frame.fromAmp || frame.command != 0x41 || frame.bank.length != 128) {
      throw const FormatException('Expected a complete GM40 bank report.');
    }
    return frame.bank;
  }

  void _capture(List<int> dump) {
    final presets = _decodeBank(dump);
    final raw = <int, Map<int, int>>{};
    final controls = <int, Map<int, int>>{};
    for (final (slot, preset) in presets.indexed) {
      raw[slot] = Map.unmodifiable(preset.values);
      controls[slot] = Map.unmodifiable(storedControls(preset.values));
    }
    _rawBank = Map.unmodifiable(raw);
    _bank = Map.unmodifiable(controls);
    _bankDump = Uint8List.fromList(dump);
  }

  static Uint8List encodeBank(List<Map<int, int>> rawPresets) =>
      GmSysex.reportBank(rawPresets.map(GmPreset.fromValues).toList());

  /// Compare original packed bytes including any reserved bits.
  List<int> compare(List<int> dump) {
    final current = _bankDump;
    if (current == null) throw StateError('Read a bank before comparing.');
    final before = _decodeBank(current);
    final after = _decodeBank(dump);
    return [
      for (var i = 0; i < 128; i++)
        if (!listEquals(before[i].bytes, after[i].bytes)) i,
    ];
  }

  SimulatedAmp get _writable =>
      _sim ?? (throw StateError('Only the simulator supports writes.'));

  void store(int slot) {
    RangeError.checkValueInInterval(slot, 0, 127);
    final amp = _writable;
    _history = null;
    amp.store(slot);
    _slot = slot;
    _capture(amp.exchange(GmSysex.requestBank()));
    notifyListeners();
  }

  void restore(List<int> dump) {
    final amp = _writable;
    amp.restore(_decodeBank(dump));
    _capture(amp.exchange(GmSysex.requestBank()));
    select(slot);
  }
}
