import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';

import '../amp/conversion.dart';
import '../amp/parameters.dart' show delayMsForCode;
import '../library/codec.dart';
import '../library/draft.dart';
import '../library/generated_title.dart';
import '../midi/transport.dart';
import '../storage/catalog.dart';
import '../storage/exchange.dart';
import '../protocol/sysex.dart';
import '../protocol/transfer.dart';
import '../storage/transfer_journal.dart';
import 'amp_session.dart';

part 'device_workflow.dart';

enum _SettingsRead { ifMissing, afterPanelChange, requested }

/// The APP and AMP memories have independent edit buffers. Incoming traffic
/// never mutates library records, even during an armed copy across memories.
class Workstation extends ChangeNotifier {
  Workstation(this.catalog, this.midi, {Object? root})
    : journal = TransferJournal(root: root),
      amp = AmpSession(
        onPanelReadFailure: midi.forgetPanel,
        canReadEffectStatus: () => midi.verifiedIdentity != null,
      ) {
    _input = midi.messages.listen(_receive);
    midi.addListener(_route);
    // Store, Compare, transport handoffs and panel reads can each end
    // independently. Resume pending reads only after all of them settle.
    addListener(_resumeRouteChecks);
    amp.addListener(() {
      // An explicit settings read also proves the path is responsive.
      if (!identical(_lastConfig, amp.config)) {
        _lastConfig = amp.config;
        if (_lastConfig != null && midi.canCheckIdentity) {
          _storeExpiry?.cancel();
          _storeExpiry = null;
          _startWatch();
        }
      }
      midi.holdDraft(amp.recoveredDraft);
      // Periodic settings reports must not dismiss a read-only comparison.
      // A different program or a lost reference must end it immediately.
      if (comparing && !_comparisonCurrent) _endComparison();
      notifyListeners();
    });
    app.addListener(notifyListeners);
    recall(catalog.library.activePresetNumber);
  }
  final TransferJournal journal;
  BankTransfer? _transfer;
  int? _transferRoute;
  int _bankControlRevision = 0;
  final Catalog catalog;
  final MidiTransport midi;
  final AmpSession amp;
  final app = AmpSession();

  /// A fresh, explicit opt-in never survives a preview, STORE, a changed
  /// channel, or a route change. Closures cannot inherit later permissions.
  void enableLive() {
    if (storing ||
        !amp.panelCurrent ||
        amp.busy ||
        amp.storeArmed ||
        !midi.allowsLive) {
      throw StateError('Check the wired connection and read the current tone.');
    }
    final grant = midi.beginLive(
      channel: amp.channel,
      onRevoked: amp.disableLive,
    );
    try {
      amp.enableLive(
        grant.send,
        sendDelayTime: midi.verifiedIdentity == null
            ? null
            : grant.sendDelayTime,
        sendNativeLevel: midi.verifiedIdentity == null
            ? null
            : grant.sendNativeLevel,
        controllers: grant.controllers,
        allowAudition: midi.allowsAudition,
        onClose: grant.close,
      );
    } catch (_) {
      grant.close();
      rethrow;
    }
  }

  late final StreamSubscription<List<int>> _input;
  bool hardware = false;
  Object? _lastConfig;
  Timer? _watch;
  Timer? _storeExpiry;
  Timer? _programRead;
  (int, int)? _deferredProgram;
  String? _interruptedRoute;
  bool _wasHardware = false;
  bool _polling = false;
  Future<void>? _startupReads;
  var _settingsRead = _SettingsRead.ifMissing;
  bool _comparing = false;
  bool get comparing => _comparing;
  Object? _comparisonRead;
  ({
    int slot,
    int? reported,
    bool known,
    Map<int, int> raw,
    Map<int, int> controls,
  })?
  _reference;

  /// A requested record can supply a comparison without confirming which
  /// slot is sounding. Keep it separate from both the panel and the bank.
  int? get comparisonSlot => slotKnown ? null : _reference?.slot;

  /// Only use an unconfirmed address from an identified amplifier. Other
  /// monitor routes can still choose a reference explicitly.
  int? get compareTarget => slotKnown
      ? slot
      : midi.verifiedIdentity != null
      ? amp.panelSlotHint
      : null;
  bool globalEq = false;
  bool globalSoak = false;
  bool muted = false;
  Gm40Preset? _pending;
  bool get storing => _pending != null;
  AmpSession get buffer => hardware ? amp : app;
  int get slot => buffer.slot;
  bool get slotKnown => !hardware || amp.slotKnown;
  Gm40Preset get preset => catalog.library.presets[slot];
  // A route fingerprint groups backups without persisting network addresses.
  // It identifies a port pair, never an amplifier serial number.
  String get _routeLabel {
    if (amp.simulated) return 'Simulator';
    final route = jsonEncode([
      midi.inputId,
      midi.outputId,
      midi.wmiHost,
      // A prior WMI connection must not change a wired route's key.
      midi.wmiHost == null ? 1470 : midi.wmiPort,
    ]);
    return 'AMP ${sha256.convert(utf8.encode(route)).toString().substring(0, 12)}';
  }

  Memory? _baseline;
  final _resolved = <int>{};
  void _loadBaseline() {
    _resolved.clear();
    final route = _routeLabel;
    _baseline = null;
    for (final bank in catalog.items) {
      final capture = bank.capture;
      if (capture == null || capture.route != route) continue;
      final last = _baseline?.capture;
      if (last == null || capture.time.isAfter(last.time)) _baseline = bank;
    }
  }

  Gm40Preset? get previous {
    if (!hardware ||
        !slotKnown ||
        _resolved.contains(slot) ||
        amp.rawBank[slot] == null) {
      return null;
    }
    final saved = _baseline?.library.presets[slot];
    if (saved == null || mapEquals(saved.toSysex(), amp.rawBank[slot])) {
      return null;
    }
    return saved;
  }

  Map<int, int>? get original {
    if (_reference case final reference?) return reference.controls;
    if (!slotKnown) return null;
    return hardware ? previous?.values ?? amp.bank[slot] : preset.values;
  }

  Map<int, int>? get _storedRaw {
    if (_reference case final reference?) return reference.raw;
    if (!slotKnown) return null;
    return hardware
        ? previous?.toSysex() ?? amp.rawBank[slot]
        : preset.toSysex();
  }

  Map<int, int> get rawValues =>
      comparing ? _storedRaw ?? buffer.rawValues : buffer.rawValues;

  int get delayMs {
    if (!hardware && (comparing || app.rawValues[4] == preset.toSysex()[4])) {
      return preset.delayMs;
    }
    if (comparing && previous != null) return previous!.delayMs;
    final value = rawValues[4];
    return delayMsForCode(value ?? 0).round();
  }

  /// Resolve differences only after an explicit comparison and direction choice.
  /// A previous backup remains immutable in either direction.
  Future<void> resolveDrift() async {
    final saved = previous;
    if (saved == null) throw StateError('Review the changed slot again.');
    final target = slot;
    final generation = amp.routeGeneration;
    void checkSource() {
      if (generation != amp.routeGeneration ||
          target != slot ||
          !identical(saved, previous) ||
          comparing) {
        throw StateError('AMP source changed. Compare the slot again.');
      }
    }

    if (comparing) {
      if (!amp.simulated) throw StateError('Review the physical Store first.');
      amp.loadRaw(saved.toSysex());
      amp.store(target);
    } else {
      final updated = Gm40Preset.fromSysex(
        amp.rawBank[target]!,
        name: preset.name,
        author: preset.author,
      );
      final originalLibrary = catalog.library;
      await catalog.add(
        Memory(
          originalLibrary.copyWith(
            name: 'Before sync • ${DateTime.now().toIso8601String()}',
          ),
          backup: true,
        ),
        activate: false,
      );
      if (!identical(originalLibrary, catalog.library)) {
        throw StateError('Active library changed.');
      }
      checkSource();
      final clean =
          app.slot == target &&
          app.toneRevert == null &&
          mapEquals(app.rawValues, originalLibrary.presets[target].toSysex());
      final revision = app.toneRevision;
      await catalog.store(target, updated);
      // Resolving a stored difference does not authorize replacing an APP
      // draft, including one edited while the local write was in flight.
      if (clean && app.slot == target && app.toneRevision == revision) {
        app.loadRaw(updated.toSysex());
      }
      checkSource();
    }
    _resolved.add(target);
    _endComparison();
    notifyListeners();
  }

  Map<int, int> get values =>
      comparing ? {...buffer.values, ...?original} : buffer.values;

  /// APP and Simulator retain local settings. A real AMP uses its own report.
  bool get usesGlobalEq =>
      hardware && !amp.simulated ? amp.config?.globalEq == true : globalEq;

  bool get usesGlobalSoak =>
      hardware && !amp.simulated ? amp.config?.globalSoak == true : globalSoak;

  /// The faceplate marker describes preset edits. An external change since
  /// the last backup must remain visible even when the control is global.
  Set<int> get changed {
    final changes = changedControls(
      current: buffer.values,
      currentRaw: buffer.rawValues,
      stored: original,
      storedRaw: _storedRaw,
    );
    if (changes.isEmpty || previous != null) return changes;
    if (usesGlobalEq) changes.removeAll(const [24, 25]);
    if (usesGlobalSoak) changes.remove(30);
    return changes;
  }

  // MIDI setup notifications from the host may cancel identity discovery
  // while the panel or a cached bank refresh is still outstanding. Finish
  // those reads before reconsidering the original connection.
  Future<void> _recheckRoute(int generation) async {
    await _startupReads;
    if (generation != midi.routeRevision ||
        !midi.canCheckIdentity ||
        midi.verifiedIdentity != null ||
        (!amp.panelCurrent && !amp.hasLocalDraft) ||
        amp.error != null ||
        amp.busy ||
        amp.live ||
        amp.storeArmed ||
        comparing ||
        storing ||
        _transfer != null) {
      return;
    }
    await amp.recoverPanel();
  }

  bool get _storePaused => storing || midi.storeArmed || amp.storeArmed;
  bool get _canReadPanel =>
      midi.canProbe && !amp.busy && !_storePaused && _transfer == null;
  static const _expiredStore = 'Amp check paused during Store';

  /// A manual read may replace a Monitor draft. After a jack transition
  /// also refresh settings once the new panel has passed identification.
  Future<void> readCurrentTone() {
    if (midi.needsOutputCheck) _settingsRead = _SettingsRead.afterPanelChange;
    return amp.refresh();
  }

  /// Retry only the selected connection. Unlike an explicit tone refresh,
  /// a retry must not replace an unsent edit or restore Live permission.
  Future<void> retryConnection() async {
    if (amp.busy ||
        _storePaused ||
        _transfer != null ||
        midi.checkingIdentity) {
      return;
    }
    if (!midi.connected) {
      await midi.reconnect();
      return;
    }
    _settingsRead = _SettingsRead.ifMissing;
    await amp.recoverPanel();
  }

  bool get _canRecheckOutput =>
      midi.needsOutputCheck &&
      midi.verifiedIdentity != null &&
      !amp.hasLocalDraft &&
      !amp.live &&
      !comparing &&
      amp.error == null;

  void _resumeRouteChecks() {
    final route = midi.routeRevision;
    if (_storePaused && midi.verifiedIdentity != null) {
      // A lost STORE release must never leave an old identity looking
      // current. Expire it without sending probes or clearing the latch.
      _storeExpiry ??= Timer(const Duration(seconds: 20), () {
        _storeExpiry = null;
        if (route != midi.routeRevision ||
            !_storePaused ||
            midi.verifiedIdentity == null ||
            _transfer != null) {
          return;
        }
        midi.forgetPanel(_expiredStore);
      });
    } else {
      _storeExpiry?.cancel();
      _storeExpiry = null;
    }
    if (!_canReadPanel || _programRead?.isActive == true) return;
    if (midi.identityIssue == _expiredStore) {
      // Let the release finish propagating before resetting session state.
      _programRead = Timer(Duration.zero, () {
        if (route != midi.routeRevision ||
            !_canReadPanel ||
            midi.identityIssue != _expiredStore) {
          return;
        }
        amp.markUnreachable();
        _settingsRead = _SettingsRead.ifMissing;
        unawaited(amp.recoverPanel());
      });
    } else if (_deferredProgram != null && !comparing) {
      if (_deferredProgram == (route, midi.programReadTarget)) {
        _scheduleProgramRead();
      } else {
        _deferredProgram = null;
      }
    } else if (_canRecheckOutput) {
      // Coalesce jack bounce. Never infer a power setting from a flag or
      // disturb a Monitor draft. The session also guards drafts in flight.
      _programRead = Timer(const Duration(milliseconds: 200), () {
        if (route != midi.routeRevision ||
            !_canReadPanel ||
            !_canRecheckOutput) {
          return;
        }
        _settingsRead = _SettingsRead.afterPanelChange;
        unawaited(amp.recoverPanel());
      });
    }
  }

  // The transport invalidates identity even for a PC outside the APP
  // receive channel. Recheck the panel in either case. Only AmpSession's
  // accepted pendingProgram can give the new panel a confirmed slot.
  void _scheduleProgramRead() {
    // CC80 release is forwarded through the same interruption handler.
    // Its recovery timer may already have been scheduled by the transport.
    if (midi.identityIssue == _expiredStore) return;
    _programRead?.cancel();
    _deferredProgram = null;
    final slot = midi.programReadTarget;
    final route = midi.routeRevision;
    if (slot == null || amp.hasLocalDraft) return;
    bool ready() {
      if (route != midi.routeRevision ||
          slot != midi.programReadTarget ||
          amp.hasLocalDraft) {
        return false;
      }
      if (_canReadPanel && !comparing) return true;
      _deferredProgram = (route, slot);
      return false;
    }

    if (!ready()) return;
    _programRead = Timer(const Duration(milliseconds: 200), () {
      if (!ready()) return;
      // A pending heartbeat may have answered with pre-recall settings.
      _settingsRead = _SettingsRead.afterPanelChange;
      unawaited(amp.recoverPanel());
    });
  }

  void _startWatch() {
    _watch?.cancel();
    final route = midi.routeRevision;
    _watch = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_checkReachability(route));
    });
  }

  static const _probeTimeout = Duration(seconds: 2);

  // Pause the ordinary health check while the selected route is silent.
  // Each new attempt waits for the last one to finish, including its timeout.
  void _schedulePanelRetry() {
    _watch?.cancel();
    _watch = null;
    midi.schedulePanelRetry(
      ready: () => _canReadPanel && !_polling,
      readPanel: () {
        _settingsRead = _SettingsRead.ifMissing;
        return amp.recoverPanel(readTimeout: _probeTimeout);
      },
    );
  }

  // A DIN cable or the amp can disappear without a USB hotplug event.
  // Never use a cached identity after a missed response. Only check an
  // explicitly selected, eligible duplex link. No automatic write retries.
  Future<void> _checkReachability(int route) async {
    // Selecting a local Store destination need not pause settings checks.
    // canProbe excludes a physical Store, staged reviews and active writes.
    if (_polling ||
        route != midi.routeRevision ||
        !midi.canProbe ||
        amp.busy ||
        amp.storeArmed ||
        _transfer != null) {
      return;
    }
    final identity = midi.verifiedIdentity;
    if (identity == null) return;
    _polling = true;
    try {
      await amp.checkConnection(readTimeout: _probeTimeout);
      if (route != midi.routeRevision ||
          !identical(identity, midi.verifiedIdentity)) {
        return;
      }
      if (!amp.settingsTimedOut) {
        // An identical reply still proves the link is alive while choosing a
        // local Store destination, even though no widget notification fires.
        if (amp.config != null) {
          _storeExpiry?.cancel();
          _storeExpiry = null;
        }
        return;
      }
      if (_storePaused) {
        // A STORE indication may have arrived during the unanswered read.
        // Keep that interlock intact until the matching release.
        midi.forgetPanel(_expiredStore);
        return;
      }
      midi.markUnresponsive();
      amp.markUnreachable();
      _schedulePanelRetry();
      _settingsRead = _SettingsRead.ifMissing;
      _endComparison();
      notifyListeners();
    } finally {
      _polling = false;
      // A program change can arrive while the reply is pending. Even a
      // visually unchanged reply must unblock deferred route work.
      if (route == midi.routeRevision) _resumeRouteChecks();
    }
  }

  /// Finish the current check once, without delaying unrelated UI gestures.
  /// No intent may move to another route, tone or Live session while waiting.
  Future<void> waitForConnectionCheck() async {
    final pending = amp.connectionCheck;
    if (pending == null) return;
    final route = midi.routeRevision;
    final identity = midi.verifiedIdentity;
    final generation = amp.routeGeneration;
    final tone = amp.toneRevision;
    final target = (
      hardware,
      comparing,
      storing,
      amp.live,
      amp.channel,
      amp.omni,
    );
    await pending;
    if (route != midi.routeRevision ||
        generation != amp.routeGeneration ||
        !identical(identity, midi.verifiedIdentity) ||
        amp.settingsTimedOut ||
        amp.busy ||
        amp.storeArmed ||
        midi.storeArmed ||
        tone != amp.toneRevision ||
        target !=
            (hardware, comparing, storing, amp.live, amp.channel, amp.omni)) {
      throw StateError('AMP changed. Review the operation again.');
    }
  }

  // Identity can arrive during a synchronous driver callback or while a
  // previous backup is being compared. Finish startup reads on this route
  // before requesting settings. A missed reply leaves manual refresh available.
  Future<void> _readStartupSettings(int generation, _SettingsRead mode) async {
    await _startupReads;
    if (generation != midi.routeRevision ||
        !midi.connected ||
        midi.verifiedIdentity == null ||
        (!amp.panelCurrent && !amp.recoveryPanelReceived) ||
        (mode == _SettingsRead.ifMissing && amp.config != null) ||
        amp.error != null ||
        amp.busy ||
        amp.live ||
        amp.storeArmed ||
        storing ||
        _transfer != null) {
      return;
    }
    await amp.requestConfig();
  }

  void _route() {
    if (!midi.connected) {
      cancelTransfer();
      _programRead?.cancel();
      _deferredProgram = null;
      _watch?.cancel();
      _watch = null;
      if (midi.inputId == null) _interruptedRoute = null;
    }
    if (midi.connected && (!amp.connected || amp.simulated)) {
      _settingsRead = _SettingsRead.ifMissing;
      final restoring = _interruptedRoute == _routeLabel;
      _interruptedRoute = null;
      amp.connect(midi.send, preserveDraft: restoring);
      hardware = !restoring || _wasHardware;
      _endComparison();
      _pending = null;
      _loadBaseline();
      _startupReads = Future.wait([
        if (restoring) amp.recoverPanel() else amp.refresh(),
        if (_baseline != null) amp.requestBank(),
      ]).then((_) {});
    } else if (midi.connected && midi.takeStartupRecheck()) {
      unawaited(_recheckRoute(midi.routeRevision));
    } else if (!midi.connected && amp.connected && !amp.simulated) {
      final retrying = midi.inputId != null && midi.wmiHost == null;
      _interruptedRoute = retrying ? _routeLabel : null;
      _wasHardware = hardware;
      amp.disconnect(preserveDraft: retrying);
      hardware = false;
      _endComparison();
      _pending = null;
    }
    if (midi.verifiedIdentity != null) {
      if (_watch == null) _startWatch();
    } else if (midi.shouldRetryPanel(timedOut: amp.panelTimedOut)) {
      _schedulePanelRetry();
    }
    if (midi.connected &&
        _settingsRead != _SettingsRead.requested &&
        midi.verifiedIdentity != null) {
      final mode = _settingsRead;
      _settingsRead = _SettingsRead.requested;
      unawaited(_readStartupSettings(midi.routeRevision, mode));
    }
    notifyListeners();
  }

  Future<void> switchConnection(bool simulate) async {
    await midi.disconnect();
    amp.disconnect();
    if (simulate) {
      amp.simulate();
      _loadBaseline();
    }
    hardware = simulate;
    _endComparison();
    _pending = null;
    notifyListeners();
  }

  void switchMemory() {
    // Live is scoped to the AMP editor. An audition from APP can opt in
    // explicitly, but changing views must never expose an old Live grant.
    if (amp.live) amp.disableLive();
    hardware = !hardware;
    _endComparison();
    notifyListeners();
  }

  void recall(int index) {
    _pending = null;
    _endComparison();
    if (hardware && !amp.simulated && !amp.bank.containsKey(index)) {
      throw StateError('Back up AMP before previewing stored slots.');
    }
    final editor = buffer;
    final held = editor.rawValues;
    editor.select(index);
    if (!hardware) app.loadRaw(preset.toSysex());
    if (!hardware || amp.simulated) {
      editor.keepLocalSettings(held, eq: globalEq, soak: globalSoak);
    }
    notifyListeners();
  }

  /// Change time alone, leaving the delay bypass and level untouched.
  void editDelayTime(int code) {
    _pending = null;
    _endComparison();
    buffer.editDelayTime(code);
  }

  /// Preserve both halves of each MIDI step, including the first native
  /// level above zero. The bypass is a separate control on the amp.
  void editNativeLevel(int field, int code) =>
      _editControl(field, code, native: true);

  void edit(int id, int raw) => _editControl(id, raw, native: false);

  void _editControl(int id, int raw, {required bool native}) {
    // A destination chosen after another edit must not silently store the
    // earlier snapshot. The user can re-arm with the current tone.
    _pending = null;
    _endComparison();
    final target = buffer;
    // Capture bypass before the level update can change the indicator.
    // Incoming MIDI goes through the session and never synthesizes a send.
    final toggle = effectLevelSwitch[id];
    final enabled = raw > 0 ? 127 : 0;
    final adjustSwitch =
        toggle != null &&
        (native ? target.rawValues[id] : target.values[id]) != raw &&
        target.values[toggle] != enabled;
    if (native) {
      target.editNativeLevel(id, raw);
    } else {
      target.edit(id, raw);
    }
    if (adjustSwitch) target.edit(toggle, enabled);
  }

  bool get _comparisonCurrent {
    final ref = _reference;
    if (ref == null) return slotKnown;
    return hardware &&
        amp.panelCurrent &&
        slotKnown == ref.known &&
        compareTarget == ref.reported;
  }

  void _endComparison() {
    _comparisonRead = null;
    _reference = null;
    _comparing = false;
  }

  /// Toggle the faceplate without selecting, previewing or recalling a slot.
  /// A known slot keeps the existing previous-backup comparison. If a bank
  /// has not been loaded, one addressed read supplies the stored tone.
  Future<void> compare({int? referenceSlot}) async {
    if (comparing || _comparisonRead != null) {
      _pending = null;
      _endComparison();
      notifyListeners();
      return;
    }
    final reported = compareTarget;
    final target = referenceSlot ?? reported;
    if (target == null) return; // The editor offers the comparison picker.
    if (referenceSlot != null && (reported != null || !hardware)) return;
    RangeError.checkValueInInterval(target, 0, 127, 'target');
    if (original == null) {
      if (!amp.panelCurrent || !amp.connected || _transfer != null) {
        throw StateError('Read the current AMP tone before comparing.');
      }
      final token = _comparisonRead = Object();
      final route = midi.routeRevision;
      final generation = amp.routeGeneration;
      final revision = amp.toneRevision;
      final known = slotKnown;
      final identity = midi.verifiedIdentity;
      bool current() =>
          identical(token, _comparisonRead) &&
          hardware &&
          amp.panelCurrent &&
          amp.routeGeneration == generation &&
          midi.routeRevision == route &&
          identical(midi.verifiedIdentity, identity) &&
          amp.toneRevision == revision &&
          slotKnown == known &&
          compareTarget == reported;
      try {
        final cached = amp.rawBank[target];
        if (cached == null && amp.connectionCheck != null) {
          await waitForConnectionCheck();
          if (!current()) return;
        }
        final raw = cached ?? (await amp.requestPreset(target)).values;
        if (!current()) return;
        _reference = (
          slot: target,
          reported: reported,
          known: known,
          raw: raw,
          controls: Map.unmodifiable(AmpSession.storedControls(raw)),
        );
      } on StateError {
        if (current()) rethrow;
        return;
      } finally {
        if (identical(_comparisonRead, token)) _comparisonRead = null;
      }
    }
    _pending = null;
    _comparing = true;
    notifyListeners();
  }

  Gm40Preset _snapshot() {
    if (comparisonSlot != null) {
      throw StateError('Exit Compare before storing a preset.');
    }
    if (!hardware) {
      return comparing ? preset : preset.withRaw(buffer.storeValues);
    }
    if (comparing && previous != null) return previous!;
    if (!amp.hasStoreSource && !(comparing && _storedRaw != null)) {
      throw StateError(
        'Read the current amp tone or preview a stored slot first.',
      );
    }
    return Gm40Preset.fromSysex(comparing ? _storedRaw! : amp.storeValues);
  }

  void arm() {
    _comparisonRead = null;
    _pending = storing ? null : _snapshot();
    if (storing && amp.live) amp.disableLive();
    notifyListeners();
  }

  Future<void> store(int destination) async {
    final source = _pending ?? _snapshot();
    if (hardware) {
      if (!amp.simulated) {
        throw StateError('Review and confirm a physical Store before writing.');
      }
      amp.loadRaw(source.toSysex());
      amp.store(destination);
    } else {
      final revision = app.toneRevision;
      final bank = catalog.refAt(catalog.index).key;
      final pending = _pending;
      final wasComparing = comparing;
      await catalog.store(destination, source);
      // The save completed for its original snapshot. A later gesture,
      // selection or change of memory owns the editor now.
      if (hardware ||
          catalog.refAt(catalog.index).key != bank ||
          app.toneRevision != revision ||
          comparing != wasComparing ||
          !identical(pending, _pending)) {
        if (identical(pending, _pending)) _pending = null;
        notifyListeners();
        return;
      }
    }
    _pending = null;
    _endComparison();
    recall(destination);
  }

  Future<void> rename({String? name, String? author}) async {
    if (hardware) throw StateError('Names are stored in APP memory.');
    // Disarm before yielding. A new Store armed while saving belongs to
    // the later gesture, not to this metadata edit.
    if (storing) {
      _pending = null;
      notifyListeners();
    }
    await catalog.store(slot, preset.copyWith(name: name, author: author));
    notifyListeners();
  }

  void openLibrary([int? index]) {
    if (amp.live) amp.disableLive();
    hardware = false;
    _pending = null;
    recall(index ?? catalog.library.activePresetNumber);
  }

  Future<void> saveDraft(List<LibraryEntry> entries) => saveCommit(
    LibrarySave(
      index: catalog.index,
      title: catalog.library.name,
      entries: entries,
      activateOnly: false,
    ),
    catalog.items,
  );

  /// Resolve copies against the immutable records from when Manage opened.
  /// This preserves original precision and metadata when two drafts swap
  /// slots and the first memory has already been committed.
  Future<void> saveCommit(
    LibrarySave save,
    List<Memory> originalRows, {
    List<Memory>? expectedRows,
  }) async {
    final index = save.index;
    final active = catalog.index;
    Gm40Preset resolve(LibraryEntry entry) {
      final source = entry.source;
      final item = source == null
          ? emptyPreset()
          : originalRows[source.index ?? active].library.presets[entry.slot];
      if (entry.nameOverride == null && entry.authorOverride == null) {
        return item;
      }
      return item.copyWith(
        name: entry.nameOverride,
        author: entry.authorOverride,
      );
    }

    if (index == null) {
      if (save.activateOnly) throw StateError('Missing destination');
      await catalog.add(
        Memory(
          Gm40Library(
            name: save.title,
            activePresetNumber: save.activePresetNumber ?? app.slot,
            presets: save.entries.map(resolve).toList(),
          ),
        ),
      );
    } else {
      final destination = catalog.items[index];
      if (!identical(destination, (expectedRows ?? originalRows)[index])) {
        throw StateError(
          'Destination changed. Save As a new memory to keep your edits.',
        );
      }
      if (destination.backup || destination.library.readOnly) {
        throw StateError('Duplicate this memory to edit it.');
      }
      // An unchanged Manage save or export keeps the current APP draft,
      // selected slot and undo point. Explicit slot selection follows separately.
      if (save.activateOnly && active == index) return;
      final updated = save.activateOnly
          ? null
          : destination.library.copyWith(
              presets: save.entries.map(resolve).toList(),
            );
      if (active != index) await catalog.select(index);
      if (catalog.current != destination) {
        throw StateError('Destination changed during selection.');
      }
      if (updated != null) {
        try {
          await catalog.save(updated);
          // A partial retry can reactivate a bank we already saved. Only
          // advance our own expected revision, never the source snapshots.
          if (expectedRows != null) expectedRows[index] = catalog.current;
        } catch (_) {
          if (active != index) await catalog.select(active);
          rethrow;
        }
      }
    }
    openLibrary();
  }

  // Match only trailing local timestamps generated by toIso8601String,
  // including chains left by earlier versions.
  static final _backupDates = RegExp(
    r'(?: • \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}(?:\d{3})?)+$',
  );

  /// Add a read-only reference, never a recovery baseline or active library.
  /// The factory report has no titles. Keep its digest for deduplication.
  Future<bool> importFactoryPresets() async {
    final identity = midi.verifiedIdentity;
    final route = amp.routeGeneration;
    void checkRoute() {
      if (identity == null ||
          !identical(identity, midi.verifiedIdentity) ||
          route != amp.routeGeneration ||
          amp.simulated ||
          storing) {
        throw StateError(
          'Connect a verified Deluxe 40 and finish Store first.',
        );
      }
    }

    checkRoute();
    if (amp.connectionCheck != null) await waitForConnectionCheck();
    checkRoute();
    final bytes = await amp.readFactoryBank();
    checkRoute();
    final digest = sha256.convert(bytes).toString();
    if (catalog.hasReference(digest)) return false;
    final factory = GmSysex.decode(bytes).factoryBank;
    final library = Gm40Library(
      name: 'Factory presets (GM40)',
      readOnly: true,
      presets: [for (final slot in factory) Gm40Preset.fromSysex(slot.values)],
    );
    await catalog.addReference(Memory(library, factoryReport: bytes), digest);
    return true;
  }

  Future<void> backup() async {
    if (hardware && !amp.simulated) {
      await _protect(amp.routeGeneration, explicitBackup: true);
      return;
    }
    final generation = amp.routeGeneration;
    final fromSimulator = hardware;
    final now = DateTime.now();
    final date = now.toIso8601String();
    final Memory copy;
    if (hardware) {
      if (amp.connectionCheck != null) await waitForConnectionCheck();
      if (amp.reading) throw StateError('A MIDI read is in progress.');
      final label = _routeLabel;
      await amp.requestBank();
      if (amp.routeGeneration != generation) throw StateError('Route changed.');
      if (amp.error != null || amp.bankDump == null) {
        throw StateError(amp.error ?? 'No bank received.');
      }
      copy = fromDump(
        amp.bankDump!,
        '$label • $date',
        capture: BankCapture(label, now),
      );
    } else {
      final source = catalog.current;
      final name = source.backup
          ? source.library.name.replaceFirst(_backupDates, '')
          : source.library.name;
      copy = Memory(
        source.library.copyWith(name: generatedTitle(name, suffix: ' • $date')),
        backup: true,
        dump: source.dump,
      );
    }
    await catalog.add(copy, activate: false);
    if (fromSimulator && amp.routeGeneration == generation) _baseline ??= copy;
  }

  Uint8List get transferData =>
      catalog.current.dump ??
      AmpSession.encodeBank([
        for (final p in catalog.library.presets) p.toSysex(),
      ]);

  @override
  void dispose() {
    _endComparison();
    cancelTransfer();
    _programRead?.cancel();
    _storeExpiry?.cancel();
    _watch?.cancel();
    midi.removeListener(_route);
    _input.cancel();
    midi.dispose();
    amp.dispose();
    app.dispose();
    super.dispose();
  }
}
