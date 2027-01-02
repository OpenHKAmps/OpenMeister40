import 'dart:async';

import 'package:flutter/foundation.dart';

import '../amp/midi.dart';
import '../amp/parameters.dart' show matchesPowerSoakReport, nativeLevelFields;
import '../protocol/settings.dart';
import '../protocol/gm36.dart';
import '../protocol/sysex.dart';
import '../protocol/transfer.dart' show TransferPlan;
import 'driver.dart';
import 'live_controllers.dart';
import 'wmi.dart';
import 'wmi_web.dart' if (dart.library.io) 'wmi_io.dart' as network;

export 'driver.dart' show MidiAccessIssue, MidiPort;
export 'wmi.dart' show WmiDevice, WmiScan;

part 'guarded_write.dart';
part 'live_permit.dart';
part 'retry.dart';
part 'wired_check.dart';

/// Logical messages on this route. Driver handoff is counted as sent even
/// when the amplifier is absent. Inbound echoes count as received.
typedef MidiCounts = ({int received, int sent});

/// Own one route. Discovery alone never opens a device or sends MIDI.
/// Route changes invalidate the old connection before any asynchronous work,
/// including late callbacks and attempts to reconnect a disconnected device.
class MidiTransport extends ChangeNotifier {
  MidiTransport({
    MidiDriver? driver,
    this.monitorOnly = false,
    Future<WmiLink> Function(String, int)? openWireless,
    Stream<WmiDevice> Function(WmiScan)? scanWireless,
  }) : _gm36 = false,
       _rehearsal = false,
       _driver = driver ?? PluginDriver(),
       _scanWireless = scanWireless ?? network.scan,
       _openWireless = openWireless ?? network.open;

  /// Exercises the complete protocol against an injected peer. There is no
  /// preference, URL, runtime gesture or command line option for this mode.
  @visibleForTesting
  MidiTransport.rehearsal({
    required MidiDriver driver,
    Future<WmiLink> Function(String, int)? openWireless,
    Stream<WmiDevice> Function(WmiScan)? scanWireless,
  }) : _gm36 = false,
       monitorOnly = false,
       _rehearsal = true,
       _driver = driver,
       _scanWireless = scanWireless ?? ((_) => const Stream.empty()),
       _openWireless = openWireless ?? _loopback {
    if (kReleaseMode || driver is PluginDriver) {
      throw UnsupportedError('Rehearsal requires a test MIDI driver.');
    }
  }

  static Future<WmiLink> _loopback(String host, int port) {
    if (host != '127.0.0.1' && host != '::1') {
      throw UnsupportedError('Use a loopback or an injected test peer.');
    }
    return network.open(host, port);
  }

  /// The Beta editor never inherits GM40 control or transfer capabilities.
  /// Model selection is immutable even across disconnects and retries.
  MidiTransport.gm36({
    MidiDriver? driver,
    Future<WmiLink> Function(String, int)? openWireless,
    Stream<WmiDevice> Function(WmiScan)? scanWireless,
  }) : _gm36 = true,
       monitorOnly = true,
       _rehearsal = false,
       _driver = driver ?? PluginDriver(),
       _scanWireless = scanWireless ?? network.scan,
       _openWireless = openWireless ?? network.open;

  final bool _gm36;

  /// Suppress even automatic model identification and deny every mutation.
  final bool monitorOnly;
  final bool _rehearsal;
  final MidiDriver _driver;
  final Future<WmiLink> Function(String, int) _openWireless;
  final Stream<WmiDevice> Function(WmiScan) _scanWireless;
  // Keep per-message diagnostics independent of app connection state. Only
  // the connection panel listens, so traffic cannot redraw the whole editor.
  final _counts = ValueNotifier<MidiCounts>((received: 0, sent: 0));
  ValueListenable<MidiCounts> get counts => _counts;
  void resetCounts() => _counts.value = (received: 0, sent: 0);
  final _messages = StreamController<List<int>>.broadcast(sync: true);
  Stream<List<int>> get messages => _messages.stream;
  List<MidiPort> _ports = const [];
  List<MidiPort> get ports => _ports;

  /// An empty, completed scan is distinct from startup, stale ports or denial.
  bool get noDevicesFound =>
      _portsCurrent && _ports.isEmpty && _error == null && accessIssue == null;

  /// A single candidate for an explicit Connect amp action. With more than
  /// one eligible interface the user must choose in the MIDI picker.
  MidiPort? get quickConnectPort {
    if (_disposed ||
        !_portsCurrent ||
        _connected ||
        _source != null ||
        _host != null ||
        _error != null ||
        monitorOnly ||
        _gm36 ||
        _rehearsal) {
      return null;
    }
    return _ports
        .where(
          (port) =>
              port.wired && !port.wireless && port.canReceive && port.canSend,
        )
        .singleOrNull;
  }

  bool _connected = false;
  bool get connected => _connected;
  String? _error;
  String? get error => _error;

  /// Initial browser support is known without opening a port. Permission is
  /// requested only during discovery and an explicit retry can clear a denial.
  MidiAccessIssue? _accessIssue;
  MidiAccessIssue? get accessIssue =>
      _driver is PluginDriver && !_driver.supported
      ? MidiAccessIssue.unsupported
      : _accessIssue;

  MidiPort? _source;
  MidiPort? _destination;
  String? get inputId => _source?.id;
  String? get outputId => _destination?.id;
  String? _host;
  String? get wmiHost => _host;
  int _port = 1470;
  int get wmiPort => _port;

  final _opened = <String>{};
  WmiLink? _link;
  StreamSubscription<List<int>>? _wire;
  StreamSubscription<void>? _topology;
  // Events during discovery and open also invalidate the cached profile.
  // Cancelling a debounce timer must not make stale ports current again.
  int _topologyRevision = 0;
  int _portsRevision = -1;
  bool get _portsCurrent => _portsRevision == _topologyRevision;
  final _retry = _RetrySchedule();

  /// Null outside recovery. Listen here for countdown ticks, separately
  /// from connection, identity and other transport changes.
  ValueListenable<RetryProgress?> get retryProgress => _retry;

  Timer? _heartbeat;
  Timer? _debounce;
  int _generation = 0;
  int get routeRevision => _generation;
  int _writing = 0;
  // A CC from another channel cannot disarm the channel that reported
  // STORE. Zero represents an amp SysEx report, which has no MIDI channel.
  final _storeSources = <int>{};

  /// Transport-wide interlock, including STORE on channels filtered by APP.
  bool get storeArmed => _storeSources.isNotEmpty;
  bool _routeUnchecked = false;
  bool _firstPanel = true;
  bool _retryPanelRead = false;
  final _bankEvidence = _BankEvidence();
  Timer? _slotDeadline;
  MidiWritePermit? _slotOwner;
  _WiredCheck? _check;
  GmIdentity? _identity;
  // Address consistency only. An edit-buffer hint never proves recall.
  int? _panelAddress;
  String? _identityIssue;
  static const _setupChanged = 'MIDI setup changed';
  static const _panelFailed = 'Panel check failed';
  static const _silent = 'Amp not responding';
  int? _programReadTarget;

  /// Latest external announcement on a previously identified wired route.
  /// This can only prompt a new read. It never keeps a write grant alive.
  int? get programReadTarget => _programReadTarget;

  /// Last observed reason the current route lost model confirmation.
  String? get identityIssue => _identityIssue;
  GmConfig? _config;
  // A route's last known receive restriction survives re-identification and
  // compact reports. It can veto a send but cannot authorize output changes.
  int? _requiredChannel;
  // A status-only jack transition carries no wattage. Reconnecting a
  // cable cannot restore a previously displayed or approved output level.
  bool? _lastSpeakerStatus;
  bool _outputCheckNeeded = false;
  // A broadcast config may update the display but cannot qualify a power
  // change. The permit additionally requires its own exact config preflight.
  Stopwatch? _configRequest;
  bool _solicitedConfig = false;
  MidiWritePlan? _proposal;
  MidiWritePermit? _permit;

  MidiLivePermit? _live;
  bool _revoking = false;
  Future<void>? _outputTail;

  /// Only one wired duplex port is eligible. A classification
  /// alone cannot establish what is attached to the adapter. Monitor-only
  /// clients, the GM36, network bridges and rehearsals never auto-inquire.
  bool get canCheckIdentity =>
      !monitorOnly &&
      !_gm36 &&
      !_rehearsal &&
      _connected &&
      !_routeUnchecked &&
      _portsCurrent &&
      _host == null &&
      inputId == outputId &&
      _source?.wired == true &&
      _destination?.wired == true &&
      _source?.wireless == false &&
      _destination?.wireless == false;

  /// A solicited edit buffer and matching identity on this connection.
  /// This is model evidence only. MIDI identity has no serial or nonce.
  GmIdentity? get verifiedIdentity => canCheckIdentity ? _identity : null;

  /// A panel or identity reply is still outstanding on this route.
  bool get checkingIdentity => _check != null;

  /// A jack transition changed the output evidence. Settings do not carry
  /// wattage, so a fresh panel is required before powered operation.
  bool get needsOutputCheck => _outputCheckNeeded;

  /// Background reads must not interrupt a transaction or verification.
  bool get canProbe => _canCheckProgram && _writing == 0;

  // A PC may arrive synchronously before the settings handoff completes.
  // Record the target now but do not issue reads until the output is idle.
  bool get _canCheckProgram =>
      canCheckIdentity &&
      _check == null &&
      !storeArmed &&
      _permit == null &&
      _proposal == null;

  bool _draftHeld = false;

  /// A recovered local draft has no confirmed physical baseline.
  void holdDraft(bool held) {
    if (_draftHeld == held) return;
    _draftHeld = held;
    if (held) _revokeWrites();
  }

  // A compact report or a panel read cannot clear a full status report.
  // Keep this across identity checks on the same route, like _requiredChannel.
  GmMonitorReason? _monitorReason;

  /// Last reported menu or fault blocking physical writes on this route.
  GmMonitorReason? get monitorReason => _monitorReason;

  bool get _wiredBeta =>
      verifiedIdentity != null && !_draftHeld && _monitorReason == null;

  /// CoreMIDI can announce setup changes during or after startup.
  /// Allow the owner to request one fresh read on
  /// the same validated port after discovery settles. This never re-arms Live
  /// or sends a command. A timeout or an identity mismatch is not retried.
  bool takeStartupRecheck() {
    if (!_retryPanelRead || _routeUnchecked) return false;
    _retryPanelRead = false;
    return canCheckIdentity &&
        _check == null &&
        _identity == null &&
        _permit == null &&
        !storeArmed;
  }

  /// Call if a session abandons its panel read before the transport deadline.
  /// Late driver completions cannot complete another route's check.
  void forgetPanel([String reason = _panelFailed]) {
    if (_rehearsal || _gm36) return;
    // The session's timeout may follow a more specific failure, such as a
    // malformed reply. Never turn that into a retryable silent connection.
    if (reason == _panelFailed &&
        _check == null &&
        _identityIssue != null &&
        _identityIssue != _setupChanged) {
      return;
    }
    if (reason != _panelFailed && reason != _silent) {
      _retry.reset();
    }
    _clearEvidence(reason);
    _notify();
  }

  /// A setup event can invalidate an in-flight retry, including after the
  /// panel has replied. Wait for discovery to revalidate the same interface
  /// and count the interrupted attempt instead of issuing an extra probe.
  bool shouldRetryPanel({required bool timedOut}) =>
      canCheckIdentity &&
      ((_identityIssue == _panelFailed && timedOut) ||
          (_identityIssue == _setupChanged && _retry.value?.running == true));

  /// An unanswered settings poll invalidates Live before recovery begins.
  void markUnresponsive() => forgetPanel(_silent);

  /// Share the route's retry budget with read-only amp recovery. A failed
  /// read just after reopening a port is still part of the same outage.
  void schedulePanelRetry({
    required bool Function() ready,
    required Future<void> Function() readPanel,
  }) {
    if (!canCheckIdentity || _identity != null || _check != null) return;
    _retry.schedule(isPanel: true, ready: ready, retry: readPanel);
  }

  /// Explicitly retry the selected port once. Discovery and hotplug events
  /// cannot bypass the countdown or restart an exhausted cycle.
  Future<void> reconnect() async {
    final progress = _retry.value;
    if (_disposed || _connected || progress == null || progress.running) return;
    _retry.reset();
    await _reopen();
  }

  void _clearEvidence([String? reason]) {
    _identityIssue = reason;
    _programReadTarget = null;
    _check?.cancel();
    _check = null;
    _identity = null;
    _panelAddress = null;
    _finishSlotRead();
    _bankEvidence.reset();
    _config = null;
    _configRequest = null;
    _solicitedConfig = false;
    _revokeWrites();
  }

  bool get allowsLive => _rehearsal || _wiredBeta;
  bool get allowsMute => _rehearsal || _wiredBeta;
  bool get allowsPedals => _rehearsal || _wiredBeta;
  bool get allowsAudition => _rehearsal || _wiredBeta;
  bool get allowsRecall => allowsPower;
  bool get allowsStore => _rehearsal || _wiredBeta;
  bool get allowsSetup => _rehearsal || _wiredBeta;
  // A positive status bit is an extra prerequisite, never proof of a load.
  // MIDI cannot tell whether the cable is connected at the cabinet end.
  bool get allowsGlobalSoak =>
      _rehearsal ||
      (_wiredBeta && !_outputCheckNeeded && _config?.speakerConnected == true);

  /// Speaker Off still needs the same verified, supported receiver and a
  /// fresh preflight. The speaker plug alone cannot identify a safe load.
  bool get allowsSpeakerOff {
    final config = _config;
    return _rehearsal ||
        (_wiredBeta &&
            !storeArmed &&
            _solicitedConfig &&
            config != null &&
            !config.compact &&
            GmSettings.canEdit(config) &&
            config.midiLearn == false);
  }

  bool get allowsPower =>
      _rehearsal ||
      (!_outputCheckNeeded &&
          allowsSpeakerOff &&
          _config?.speakerConnected == true);

  /// Only synthetic rehearsals may replace unknown bits from a raw bank.
  bool get allowsReservedTransfer => _rehearsal;

  bool _receiverMatches(int channel) =>
      _config?.omni == true || _config?.midiChannel == channel;

  /// Only a full report can change a known receiver constraint. In
  /// particular, reading the tone is not evidence that Omni became active.
  int? liveChannelMismatch(int channel) =>
      _requiredChannel == channel ? null : _requiredChannel;

  /// Evaluate frozen proposals and recheck the same bytes at the last
  /// handoff. This is additional to the exact, ordered permit checks.
  bool _allowsConfirmed(List<int> message, {TransferPlan? transfer}) {
    if (_rehearsal) return true;
    final command = AmpMessage.decode(message);
    if (command is ControlChange) {
      if (liveChannelMismatch(command.channel) != null) return false;
      return switch (command.cc) {
        7 || 20 => allowsPedals,
        9 => allowsMute && _config?.compact == false,
        30 =>
          _receiverMatches(command.channel) &&
              const {0, 31, 62, 93, 124}.contains(command.value) &&
              (command.value == 0 ? allowsSpeakerOff : allowsPower),
        _ => false,
      };
    }
    if (command is ProgramChange) {
      return allowsRecall && _receiverMatches(command.channel);
    }
    if (message.length == 16) {
      return allowsSetup && _confirmedSetup(this, message);
    }
    return message.length == 47 &&
        allowsStore &&
        _confirmedSlot(this, message, transfer);
  }

  bool get _canBeginLive =>
      !_disposed &&
      allowsLive &&
      !_gm36 &&
      _connected &&
      !_revoking &&
      !storeArmed &&
      !_routeUnchecked &&
      _proposal == null &&
      _permit == null;

  /// Issue only after explicit user opt-in and a current panel read. The
  /// caller applies device-specific policy, optionally narrowing the CC set.
  /// A second grant replaces the first. Known wireless routes require a
  /// separate explicit opt-in. Discovery alone never grants Live permission.
  MidiLivePermit beginLive({
    required int channel,
    Set<int>? controllers,
    bool allowWireless = false,
    VoidCallback? onRevoked,
  }) {
    final allowed = Set<int>.unmodifiable(controllers ?? liveControllers);
    if (channel < 1 ||
        channel > 16 ||
        allowed.isEmpty ||
        !liveControllers.containsAll(allowed)) {
      throw ArgumentError('Invalid Live channel or controller set.');
    }
    final revision = routeRevision;
    revokeLive();
    if (!_canBeginLive || routeRevision != revision) {
      throw StateError(
        'A connected, idle GM40 route with STORE off is required.',
      );
    }
    if (liveChannelMismatch(channel) case final requiredChannel?) {
      throw StateError(
        'Set APP MIDI channel to $requiredChannel before enabling Live edits.',
      );
    }
    if (!allowWireless &&
        (_host != null ||
            _source?.wireless == true ||
            _destination?.wireless == true)) {
      throw StateError('Live edits are disabled on wireless routes.');
    }
    return _live = MidiLivePermit._(this, channel, allowed, onRevoked);
  }

  /// Invalidate pending controls before notifying the owner. An exception
  /// in UI cleanup must never prevent route teardown or leave a grant valid.
  void revokeLive() {
    final current = _live;
    if (current == null) return;
    current.close();
    _revoking = true;
    try {
      current._onRevoked?.call();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    } finally {
      _revoking = false;
    }
  }

  /// Stage exactly the addressed records in a Store or Restore review.
  /// Only this path can change a stored Power Soak value on a physical amp.
  /// It never changes the permission for live output controls.
  MidiWritePlan prepareTransfer(TransferPlan plan) {
    if (_gm36) throw StateError('GrandMeister 36 Beta is read-only.');
    revokeLive();
    return _proposal = _prepare(this, plan.messages, transfer: plan);
  }

  /// Stage a proposal for a separate explicit confirmation. This never sends.
  /// Raw stored records must keep the original power and reserved bits.
  MidiWritePlan prepareWrite(Iterable<List<int>> messages) {
    if (_gm36) throw StateError('GrandMeister 36 Beta is read-only.');
    revokeLive();
    return _proposal = _prepare(this, messages);
  }

  void _revokeWrites() {
    _proposal = null;
    _permit?.close();
    revokeLive();
  }

  // A stored-slot response looks exactly like a program announcement.
  // Only the next matching reply to our own addressed read is expected.
  // The bank guard separately checks the record against the approved plan.
  void _trackSlotRead() {
    _finishSlotRead();
    final pending = _bankEvidence._pending;
    if (!canCheckIdentity ||
        pending == null ||
        pending.command != 0 ||
        pending.isEditBuffer) {
      return;
    }
    _slotOwner = _permit;
    _slotDeadline = Timer(const Duration(seconds: 8), () {
      _finishSlotRead();
      _bankEvidence.reset();
    });
  }

  void _finishSlotRead() {
    _slotDeadline?.cancel();
    _slotDeadline = null;
    _slotOwner = null;
  }

  int? _takeExpectedSlot() {
    final pending = _bankEvidence._pending;
    final owner = _slotOwner;
    final expected =
        _slotDeadline != null &&
        identical(owner, _permit) &&
        (owner == null || owner._plan._bank != null) &&
        pending?.command == 0;
    _finishSlotRead();
    return expected ? pending?.slot : null;
  }

  // A Program Change while Store is armed can overwrite a physical slot.
  // Guard at the final transport boundary as well as in the amp session.
  void _observe(List<int> bytes, int? expectedSlot) {
    final change = _permit?._change;
    if (change != null) {
      if (change.receive(bytes)) return;
      // Still process the interrupting event (especially physical STORE).
      forgetPanel('Recall or Power Soak verification interrupted');
    } else if (_proposal?._requiresPreflight == true) {
      _proposal = null;
    }
    if (!_rehearsal &&
        bytes.length >= 5 &&
        bytes[0] == 0xf0 &&
        bytes[1] == 0x7e &&
        bytes[3] == 6 &&
        bytes[4] == 2) {
      final reply = GmIdentity.tryDecode(bytes);
      if (reply == null || _check == null) {
        // A second responder on a shared port makes identification ambiguous.
        if (_check != null ||
            _identity != null ||
            _programReadTarget != null ||
            _retry.value?.isPanel == true) {
          forgetPanel(
            reply == null ? 'Unexpected model reply' : 'Extra identity reply',
          );
        }
      } else {
        _check!.identity(reply);
      }
      return;
    }
    int? store;
    var source = 0;
    if (bytes.length <= 3) {
      final message = AmpMessage.decode(bytes);
      if (message is ProgramChange) {
        _programChange(message.program);
      } else if (message is ControlChange && message.cc == 16) {
        _programChange(message.value);
      } else if (message is ControlChange && message.cc == 80) {
        store = message.value;
        source = message.channel;
      }
    } else if (bytes.length >= 12 &&
        bytes.first == 0xf0 &&
        bytes[7] == 10 &&
        (bytes[9] == 0x50 || bytes[9] == 4 || bytes[9] == 0x40)) {
      try {
        final frame = GmSysex.decode(bytes);
        if (frame.command == 0x40) {
          if (frame.isEditBuffer) {
            _check?.panel(frame.slot);
          } else if (canCheckIdentity &&
              frame.slot != _programReadTarget &&
              (_check != null || frame.slot != expectedSlot)) {
            // An unrequested record may be an external recall. Invalidate
            // permissions before forwarding the raw event to the session.
            forgetPanel('Unexpected preset report');
          }
        } else if (frame.command == 0x50) {
          final request = _configRequest;
          _configRequest = null;
          _solicitedConfig =
              request != null && request.elapsed < const Duration(seconds: 8);
          final next = frame.config;
          if (!next.compact) {
            _monitorReason = next.monitorReason;
            if (_monitorReason != null) _revokeWrites();
            _requiredChannel = next.omni == true ? null : next.midiChannel;
            if (_lastSpeakerStatus != null &&
                _lastSpeakerStatus != next.speakerConnected) {
              _outputCheckNeeded = true;
            }
            _lastSpeakerStatus = next.speakerConnected;
          }
          _config = next;
          // A route that changes away and back must not revive an earlier
          // pedal or mute approval. Live has the same one-way revocation.
          final proposal = _proposal ?? _permit?._plan;
          if (!_rehearsal &&
              proposal != null &&
              proposal.messages.length == 1) {
            final command = AmpMessage.decode(proposal.messages.single);
            if (command is ControlChange &&
                liveChannelMismatch(command.channel) != null) {
              _revokeWrites();
            }
          }
          final live = _live;
          if (live != null && liveChannelMismatch(live.channel) != null) {
            revokeLive();
          }
        } else if (frame.parameterId == 16) {
          _programChange(frame.value);
        } else if (frame.parameterId == 80) {
          store = frame.value;
        }
      } on FormatException {
        // Corrupt reports cannot provide a bank or panel baseline.
        forgetPanel('Invalid amp report');
        return;
      }
    }
    if (store == null) return;
    final wasArmed = storeArmed;
    _bankEvidence.reset();
    if (store >= 64) {
      _programReadTarget = null;
      _storeSources.add(source);
      _revokeWrites();
    } else if (source == 0) {
      _storeSources.clear();
    } else {
      _storeSources.remove(source);
    }
    if (storeArmed != wasArmed) _notify();
  }

  void _programChange(int slot) {
    if (_rehearsal) {
      revokeLive();
      return;
    }
    if (_gm36) return;
    final recheck =
        _canCheckProgram &&
        (verifiedIdentity != null || _programReadTarget != null);
    _retry.reset();
    _clearEvidence('MIDI program changed');
    if (recheck && slot <= 127) _programReadTarget = slot;
    _notify();
  }

  bool _disposed = false;
  late Future<void> _pending = Future.value();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // Serialize platform operations, including plug/unplug during a connect.
  Future<void> _run(Future<void> Function() operation) {
    final generation = _generation;
    _pending = _pending.then((_) async {
      if (_disposed || generation != _generation) return;
      try {
        await operation();
      } catch (e) {
        if (generation == _generation) _lost(e);
      }
    });
    return _pending;
  }

  /// Caller owns the subscription and cancels it when the picker closes.
  Stream<WmiDevice> scanWmi(WmiScan mode) => _scanWireless(mode);
  Future<List<WmiDevice>> discoverWmi() => scanWmi(WmiScan.quick).toList();

  void _watchTopology() {
    _topology ??= _driver.changes.listen(
      (_) {
        if (_disposed) return;
        _topologyRevision++;
        if (_host != null) return;
        // A reappearing device is revalidated on the next counted attempt.
        // A port notification alone must never restart a stopped cycle.
        if (!_connected && _source != null) return;
        if (_connected) {
          // Do not grant a write during the hotplug debounce interval.
          // A failed recheck has no identity, so another notification
          // cannot recursively trigger more reads.
          if ((_firstPanel && _check != null && _retry.value == null) ||
              (_identity != null && _permit == null && !storeArmed)) {
            _retryPanelRead = true;
            _firstPanel = false;
          }
          _routeUnchecked = true;
          _clearEvidence(_setupChanged);
          _notify();
        }
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 250), () {
          if (_host == null) unawaited(refresh());
        });
      },
      onError: (Object error) {
        if (_host == null) _lost(error);
      },
    );
  }

  Future<bool> _scan() async {
    final generation = _generation;
    final revision = _topologyRevision;
    // Plugin 1.4 starts unawaited discovery when its web setup stream is
    // read. Initialize it once via the awaited call first, so denial cannot
    // create two more permission prompts and unhandled promise rejections.
    final webPlugin = kIsWeb && _driver is PluginDriver;
    if (!webPlugin) _watchTopology();
    final discovered = await _driver.discover();
    if (generation != _generation || revision != _topologyRevision) {
      _portsRevision = -1;
      return false;
    }
    if (webPlugin) _watchTopology();
    _accessIssue = null;
    _ports = List.unmodifiable(discovered);
    _portsRevision = revision;
    return true;
  }

  MidiPort? _find(String id) => _ports.where((p) => p.id == id).firstOrNull;

  /// Refresh discovery or validate an open port. Use [reconnect] to reopen
  /// a previously selected route after a failure.
  Future<void> refresh() => _run(() async {
    if (_host != null) return;
    if (!_connected && _source != null) return;
    final generation = _generation;
    if (!await _scan() || generation != _generation || !_portsCurrent) return;
    if (_debounce?.isActive != true) _routeUnchecked = false;
    if (_source != null &&
        (!_opened.every((id) => _find(id)?.connected == true) ||
            !_selectionAvailable)) {
      _lost('MIDI connection lost');
      return;
    }
    _error = null;
    _notify();
  });

  Future<void> _reopen() => _run(() async {
    if (_connected) return;
    if (_host != null) return _openWmi();
    if (_source == null) return;
    final generation = _generation;
    final current = await _scan();
    if (generation != _generation) return;
    if (!current) throw StateError('MIDI ports changed during discovery');
    await _openNative();
  });

  Future<void> connect(String inputId, String outputId) {
    final source = _find(inputId);
    final destination = _find(outputId);
    if (source == null ||
        !source.canReceive ||
        destination == null ||
        !destination.canSend) {
      throw ArgumentError('Select an available MIDI input and output.');
    }
    if (_connected && _source?.id == inputId && _destination?.id == outputId) {
      return Future.value();
    }
    _reset();
    resetCounts();
    _source = source;
    _destination = destination;
    return _run(_openNative);
  }

  bool get _selectionAvailable =>
      _find(_source!.id)?.name == _source!.name &&
      _find(_source!.id)?.wired == _source!.wired &&
      _find(_source!.id)?.wireless == _source!.wireless &&
      _find(_source!.id)?.canReceive == true &&
      _find(_destination!.id)?.name == _destination!.name &&
      _find(_destination!.id)?.wired == _destination!.wired &&
      _find(_destination!.id)?.wireless == _destination!.wireless &&
      _find(_destination!.id)?.canSend == true;

  Future<void> _openNative() async {
    final generation = _generation;
    final source = _source!;
    final destination = _destination!;
    if (!_portsCurrent) {
      await _scan();
      if (generation != _generation) return;
    }
    if (!_portsCurrent || !_selectionAvailable) {
      throw StateError('Waiting for the selected MIDI ports');
    }
    for (final id in {source.id, destination.id}) {
      // Keep a pending port separate from confirmed opens. Some native
      // backends ignore a close sent before their open callback arrives.
      try {
        await _driver.open(id);
      } catch (_) {
        _driver.close(id);
        rethrow;
      }
      if (_generation != generation) {
        _driver.close(id);
        return;
      }
      _opened.add(id);
    }
    // Opening a device may itself produce a setup event. Revalidate the
    // actual open endpoint before exposing it or allowing startup reads.
    if (!_portsCurrent) {
      await _scan();
      if (generation != _generation) return;
      if (!_portsCurrent ||
          !_selectionAvailable ||
          !_opened.every((id) => _find(id)?.connected == true)) {
        throw StateError('MIDI ports changed during connection');
      }
    }
    _listen(_driver.input.where((p) => p.id == source.id).map((p) => p.bytes));
  }

  Future<void> connectWmi(String host, {int port = 1470}) {
    if (kIsWeb || host.trim().isEmpty || port < 1 || port > 65535) {
      throw ArgumentError('A WMI-1 address and valid TCP port are required.');
    }
    if (_connected && _host == host.trim() && _port == port) {
      return Future.value();
    }
    _reset();
    resetCounts();
    _host = host.trim();
    _port = port;
    return _run(_openWmi);
  }

  Future<void> _openWmi() async {
    final generation = _generation;
    final link = await _openWireless(_host!, _port);
    if (generation != _generation) {
      link.close();
      return;
    }
    _link = link;
    if (_gm36) {
      // Physical reads are explicit. A DLX40 polling frame on this route
      // would be a model mismatch even if the interface echoed it.
      _listen(link.messages);
      return;
    }
    // The bridge reportedly buffers input until the next outbound byte.
    // Only use a non-mutating request, never a program change or active sense.
    _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_connected &&
          generation == _generation &&
          _permit == null &&
          _writing == 0) {
        unawaited(
          send(GmSysex.requestConfig()).catchError((Object error) {
            if (generation == _generation) _lost(error);
          }),
        );
      }
    });
    _listen(link.messages);
  }

  void _listen(Stream<List<int>> stream) {
    final generation = _generation;
    _wire = stream.listen(
      (bytes) {
        if (generation != _generation || !_connected) return;
        int? expectedSlot;
        if (!_gm36 && !_rehearsal) {
          expectedSlot = _takeExpectedSlot();
          // A legacy editor accepts an unchecked 12-byte ACK. Only the
          // checksummed form was confirmed on this hardware. Never advance
          // a physical transfer on a reply that omits the checksum.
          if (_bankEvidence.awaitingAck &&
              bytes.length == 12 &&
              bytes[0] == 0xf0 &&
              bytes[7] == 10 &&
              bytes[9] == 0x4f) {
            _permit?.close();
          }
          _bankEvidence.receive(bytes);
        }
        if (!_gm36) _observe(bytes, expectedSlot);
        final previous = _counts.value;
        _counts.value = (received: previous.received + 1, sent: previous.sent);
        _messages.add(bytes);
      },
      onError: (Object error) {
        if (generation == _generation) _lost(error);
      },
      onDone: () {
        if (generation == _generation) _lost('MIDI stream closed');
      },
    );
    _error = null;
    _connected = true;
    _notify();
    // A workstation starts its panel handshake synchronously on open.
    // Only a verified reply completes recovery on that kind of route.
    if (_connected && !checkingIdentity) _retry.reset();
  }

  /// Fail closed. Neither a plugin nor the TCP socket receives arbitrary data.
  /// Completion means handoff to the driver, never amplifier acknowledgement.
  Future<void> send(List<int> bytes) async {
    if (!_connected) throw StateError('No MIDI connection');
    final message = List<int>.unmodifiable(bytes);
    final accepts = _gm36 ? Gm36Sysex.isReadRequest : GmSysex.isReadRequest;
    if (!accepts(message)) {
      throw StateError('Only GrandMeister read requests are enabled');
    }
    if (_permit?._change != null) {
      // Only this permit's ordered reads bypass the normal panel handshake.
      await _write(message);
      return;
    }
    if (_proposal?._requiresPreflight == true) _proposal = null;
    if (canCheckIdentity && listEquals(message, GmSysex.requestEditBuffer())) {
      if (_permit != null) {
        throw StateError('A confirmed write is in progress.');
      }
      if (_check != null) {
        forgetPanel();
        throw StateError(
          'Overlapping panel verification. Read the panel again.',
        );
      }
      // A manual read supersedes a waiting or stopped countdown. A probe
      // dispatched by the clock must keep its attempt until it is answered.
      if (_retry.value?.running == false) _retry.reset();
      _retryPanelRead = false;
      if (_identity != null) _firstPanel = false;
      _clearEvidence();
      if (!canCheckIdentity) throw StateError('MIDI route changed.');
      final check = _check = _WiredCheck(this);
      await _write(message, panel: check);
      check.delivered();
      return;
    }
    await _write(message);
  }

  /// Retained as a fail-closed boundary for older clients. A callback to
  /// this method can never inherit the current editor's Live permission.
  Future<void> sendControl(List<int> bytes) async {
    throw StateError('An explicit Live MIDI permit is required.');
  }

  Future<void> _write(
    List<int> message, {
    MidiLivePermit? live,
    _WiredCheck? panel,
    _WiredCheck? identity,
  }) async {
    final generation = _generation;
    final link = _link;
    // Serialize Live edits even on native ports. On TCP all writes share
    // this queue because IOSink.add cannot overlap a pending flush. Install
    // the barrier before dispatch, including for synchronous driver echoes.
    final previous = _outputTail;
    final barrier = link != null || live != null ? Completer<void>() : null;
    if (barrier != null) _outputTail = barrier.future;
    _writing++;
    try {
      if (barrier != null && previous != null) await previous;
      if (generation != _generation || !_connected) {
        throw StateError('MIDI route changed before dispatch.');
      }
      live?._check();
      if (live == null && !_gm36) {
        if (listEquals(message, GmSysex.requestFactoryBank()) &&
            (verifiedIdentity == null || _check != null || _permit != null)) {
          throw StateError(
            'Reading factory presets needs an idle, verified Deluxe 40.',
          );
        }
        if (identity != null) {
          if (!identical(identity, _check) ||
              !canCheckIdentity ||
              !identity.awaitingIdentity ||
              !GmIdentity.isRequest(message)) {
            throw StateError('Invalid identity request or route.');
          }
        } else if (panel != null) {
          if (!identical(panel, _check) ||
              !canCheckIdentity ||
              !listEquals(message, GmSysex.requestEditBuffer())) {
            throw StateError('Invalid panel request or route.');
          }
        } else if (!GmSysex.isReadRequest(message) &&
            (_permit == null ||
                !_allowsConfirmed(
                  message,
                  transfer: _permit?._plan._transfer,
                ))) {
          throw StateError('This command is unavailable on this route.');
        }
      }
      // An evidence conflict rejects the operation, not the connection.
      if (link == null && !_gm36 && !_rehearsal) {
        _permit?._change?.handoff(message);
        if (listEquals(message, GmSysex.requestConfig())) {
          _configRequest = Stopwatch()..start();
          _solicitedConfig = false;
        }
        _bankEvidence.sent(message);
        _trackSlotRead();
      }
      // No await or downstream queue between permission check and handoff.
      try {
        if (link != null) {
          await link.write(message);
        } else {
          // Match the session and transfer deadlines, allowing ample time
          // even for a full DIN bank response (~1.32 s). Time only the
          // handoff, after queue and permission checks. A timeout cannot
          // recall sent bytes. Retire this route before unblocking the queue.
          await _driver
              .write(outputId!, message)
              .timeout(
                const Duration(seconds: 8),
                onTimeout: () => throw TimeoutException(
                  'MIDI output timed out. Check the amplifier before continuing.',
                ),
              );
        }
      } catch (error) {
        if (generation == _generation) _lost(error);
        rethrow;
      }
      if (generation == _generation) {
        final previous = _counts.value;
        _counts.value = (received: previous.received, sent: previous.sent + 1);
      }
    } finally {
      if (generation == _generation) {
        _writing--;
        if (_writing == 0 && _programReadTarget != null) _notify();
        if (barrier != null && identical(_outputTail, barrier.future)) {
          _outputTail = null;
        }
      }
      barrier?.complete();
    }
  }

  void _lost(Object reason) {
    if (_disposed) return;
    _release();
    if (reason is MidiAccessIssue) {
      // Wait for an explicit retry. A stale device, hotplug event or
      // reconnection timer must never request permission in the background.
      _accessIssue = reason;
      _retry.reset();
      _ports = const [];
      _portsRevision = -1;
      _source = null;
      _destination = null;
      unawaited(_topology?.cancel());
      _topology = null;
    }
    _error = '$reason';
    if (_host != null || _source != null) {
      _retry.schedule(isPanel: false, retry: _reopen);
    }
    _notify();
  }

  void _release() {
    _generation++;
    _connected = false;
    _draftHeld = false;
    _firstPanel = true;
    _retryPanelRead = false;
    _outputTail = null;
    _clearEvidence();
    _storeSources.clear();
    _requiredChannel = null;
    _monitorReason = null;
    _outputCheckNeeded = false;
    _lastSpeakerStatus = null;
    _routeUnchecked = false;
    _writing = 0;
    _debounce?.cancel();
    _heartbeat?.cancel();
    unawaited(_wire?.cancel());
    _wire = null;
    _link?.close();
    _link = null;
    for (final id in _opened) {
      _driver.close(id);
    }
    _opened.clear();
  }

  void _reset() {
    _retry.reset();
    _release();
    _source = null;
    _destination = null;
    _host = null;
    _error = null;
    _notify();
  }

  Future<void> disconnect() async {
    _reset();
    await _pending;
  }

  @override
  void dispose() {
    _disposed = true;
    _reset();
    unawaited(_topology?.cancel());
    unawaited(_messages.close());
    _counts.dispose();
    _retry.dispose();
    super.dispose();
  }
}
