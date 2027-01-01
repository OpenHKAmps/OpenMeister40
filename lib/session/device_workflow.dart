part of 'workstation.dart';

/// A one-use comparison tied to an exact route, backup and immutable payload.
/// No callbacks capture mutable editor state after the review is presented.
final class BankReview {
  BankReview._(
    this._owner,
    this.plan,
    this._proposal,
    this.label,
    this._generation,
    this._controlRevision,
  );
  final Workstation _owner;
  final TransferPlan plan;
  final MidiWritePlan? _proposal;
  final String label;
  final int _generation;
  final int _controlRevision;

  /// A checkpoint failure after the amplifier bank already matched.
  /// It must never be used as a reason to repeat a verified transfer.
  String? get journalError => _journalError;
  String? _journalError;
  bool get _controlsCurrent => _owner._bankControlRevision == _controlRevision;
  void cancel() => _proposal?.cancel();

  Future<void> commit(void Function(TransferProgress) progress) async {
    final amp = _owner.amp;
    if (!_controlsCurrent ||
        _proposal == null ||
        amp.routeGeneration != _generation ||
        amp.busy ||
        amp.storeArmed ||
        _owner._transfer != null) {
      cancel();
      throw StateError('Review the connection and changes again.');
    }
    final permit = _proposal.authorize();
    try {
      final transfer = BankTransfer(
        plan,
        send: permit.exchange,
        isCurrent: () =>
            _controlsCurrent &&
            permit.active &&
            amp.routeGeneration == _generation &&
            !amp.storeArmed,
        checkpoint: _owner.journal.start(_owner._routeLabel),
        onProgress: progress,
      );
      _owner._transfer = transfer;
      _owner._transferRoute = _generation;
      final result = await transfer.run();
      if (!result.success ||
          !_controlsCurrent ||
          !permit.active ||
          amp.routeGeneration != _generation) {
        // A control interruption already invalidated the old panel before
        // applying the announcement. Do not erase that newer slot identity.
        if (_controlsCurrent && amp.routeGeneration == _generation) {
          amp.invalidatePanel(invalidateBank: true);
        }
        throw StateError(
          '${result.error ?? "Route changed."} '
          '${result.verified.length} slots verified. '
          '${result.uncertainSlot == null ? "" : "Check slot ${result.uncertainSlot! + 1}. "}'
          'Review transfer history before retrying.',
        );
      }
      _owner._pending = null;
      _owner.comparing = false;
      _owner._resolved.addAll(plan.slots);
      amp.applyVerifiedBank(result.readback!);
      _journalError = result.journalError;
    } finally {
      _owner._transfer = null;
      _owner._transferRoute = null;
      permit.close();
    }
  }
}

extension DeviceWorkflow on Workstation {
  void cancelTransfer() => _transfer?.cancel();

  void _receive(List<int> bytes) {
    final transfer = _transfer;
    if (BankTransfer.interruptsReview(bytes)) {
      _bankControlRevision++;
      if (transfer != null && _transferRoute == amp.routeGeneration) {
        transfer.receive(bytes);
        amp.invalidatePanel(invalidateBank: true);
      }
      // Forward the event even when the transfer stopped. The session must
      // see the new program or STORE state, including a subsequent release.
      amp.receive(bytes);
      _scheduleProgramRead();
      if (amp.live &&
          (bytes.first == 0xf0 ||
              amp.omni ||
              (bytes.first & 15) + 1 == amp.channel)) {
        amp.disableLive();
      }
      return;
    }
    if (transfer == null || _transferRoute != amp.routeGeneration) {
      amp.receive(bytes);
      return;
    }
    // Slot verification reports are not recalls. Keep them out of the
    // sounding panel. External controllers invalidate the transfer.
    if (bytes.isNotEmpty && bytes.first < 0xf0) {
      transfer.cancel();
      amp.receive(bytes);
    } else {
      transfer.receive(bytes);
    }
  }

  Future<Uint8List> _readBank(int generation) async {
    final revision = _bankControlRevision;
    void check() {
      if (revision != _bankControlRevision ||
          !midi.connected ||
          amp.routeGeneration != generation ||
          amp.simulated ||
          amp.busy ||
          _transfer != null ||
          amp.storeArmed) {
        throw StateError('Check the MIDI route and make sure STORE is off.');
      }
    }

    if (amp.connectionCheck != null) await waitForConnectionCheck();
    check();
    await amp.requestBank();
    check();
    if (amp.error != null || amp.bankDump == null) {
      throw StateError(amp.error ?? 'Missing bank report.');
    }
    return Uint8List.fromList(amp.bankDump!);
  }

  Future<Memory> _protect(int generation, {bool explicitBackup = false}) async {
    final revision = _bankControlRevision;
    void checkRoute() {
      if (revision != _bankControlRevision ||
          generation != amp.routeGeneration ||
          !midi.connected ||
          _transfer != null ||
          amp.storeArmed) {
        throw StateError('Route or STORE state changed during backup.');
      }
    }

    checkRoute();
    final first = await amp.readMatchingBank();
    checkRoute();
    final now = DateTime.now();
    final copy = fromDump(
      first,
      '$_routeLabel • ${now.toIso8601String()}',
      capture: explicitBackup ? BankCapture(_routeLabel, now) : null,
    );
    await catalog.add(copy, activate: false);
    checkRoute();
    if (explicitBackup) _baseline ??= copy;
    return copy;
  }

  Future<BankReview> reviewBank({
    int? destination,
    bool compareOnly = false,
  }) async {
    if (!compareOnly && !midi.allowsStore) {
      throw StateError('This connection supports backup and comparison only.');
    }
    final generation = amp.routeGeneration;
    final revision = _bankControlRevision;
    final memory = catalog.current;
    final source = destination == null ? null : _pending ?? _snapshot();
    final before = compareOnly
        ? await _readBank(generation)
        : (await _protect(generation)).dump!;
    if (revision != _bankControlRevision || generation != amp.routeGeneration) {
      throw StateError('AMP changed during review. Read the bank again.');
    }
    final original = GmSysex.decode(before).bank;
    final target = destination == null && memory.dump != null
        ? memory.dump!
        : GmSysex.reportBank([
            for (final (i, base) in original.indexed)
              if (destination != null && i != destination)
                base
              else
                GmPreset.fromValues(
                  (source ?? memory.library.presets[i]).toSysex(),
                  base: base,
                ),
          ]);
    final plan = TransferPlan(
      before: before,
      target: target,
      slot: destination,
    );
    return BankReview._(
      this,
      plan,
      compareOnly ||
              plan.slots.isEmpty ||
              (!midi.allowsPowerTransfer &&
                  (plan.changesPower || plan.changesOpaque))
          ? null
          : midi.prepareWrite(plan.messages),
      source?.name ?? memory.library.name,
      generation,
      revision,
    );
  }

  Future<List<TransferRecord>> history() => journal.history(_routeLabel);

  Future<RecoveryReport> inspectTransfer(TransferRecord entry) async {
    final generation = amp.routeGeneration;
    final records = await history();
    if (!records.any(
      (r) =>
          r.plan.beforeHash == entry.plan.beforeHash &&
          r.plan.targetHash == entry.plan.targetHash,
    )) {
      throw StateError('This transfer belongs to another route.');
    }
    return entry.plan.compareRecovery(await _readBank(generation));
  }
}
