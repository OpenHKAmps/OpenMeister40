part of 'remote.dart';

String _slots(List<int> indexes) =>
    indexes.isEmpty ? 'None' : indexes.map((i) => i + 1).join(', ');

extension _DeviceDialogs on _RemoteState {
  Future<bool> _approve(
    String phrase,
    String detail, {
    required bool power,
    BankComparison? comparison,
    String? outputAcknowledgement,
  }) async {
    var input = '';
    var acknowledge = false;
    final midi = studio.midi;
    final route = midi.wmiHost == null
        ? '${midi.inputId} → ${midi.outputId}'
        : '${midi.wmiHost}:${midi.wmiPort}';
    return await showDialog<bool>(
          context: context,
          builder: (dialog) => StatefulBuilder(
            builder: (dialog, update) => AlertDialog(
              title: Text('Confirm $phrase'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$route\n\n$detail\n\nCheck the amp, turn down Master and leave other controllers idle.',
                  ),
                  if (comparison != null)
                    TextButton(
                      onPressed: () => _showComparison(comparison),
                      child: const Text('Review individual changes'),
                    ),
                  if (power)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        outputAcknowledgement ??
                            (phrase == 'SOAK'
                                ? 'I have a suitable speaker cabinet connected and authorize possible output power changes.'
                                : 'I authorize possible power and speaker output changes.'),
                      ),

                      value: acknowledge,
                      onChanged: (v) => update(() => acknowledge = v == true),
                    ),
                  TextField(
                    decoration: InputDecoration(labelText: 'Type $phrase'),
                    onChanged: (v) => update(() => input = v),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: input == phrase && (!power || acknowledge)
                      ? () => Navigator.pop(dialog, true)
                      : null,
                  child: const Text('Send to AMP'),
                ),
              ],
            ),
          ),
        ) ??
        false;
  }

  Future<void> _command(
    PhysicalOperation operation,
    String phrase,
    String description, {
    bool power = true,
    String? outputAcknowledgement,
  }) async {
    final generation = studio.amp.routeGeneration;
    final midi = studio.midi;
    final wasLive = studio.amp.live;
    final identity = midi.verifiedIdentity;
    final route = midi.routeRevision;
    final hardware = studio.hardware;
    // Planning a write revokes Live and its undo point. Freeze the operation
    // and route before review, but leave both intact if the user cancels.
    if (!operation.isMute) {
      if (!await _approve(
            phrase,
            description,
            power: power,
            outputAcknowledgement: outputAcknowledgement,
          ) ||
          !mounted) {
        return;
      }
      if (studio.amp.connectionCheck != null &&
          !await _afterConnectionCheck()) {
        return;
      }
      if (!identical(identity, midi.verifiedIdentity) ||
          route != midi.routeRevision ||
          generation != studio.amp.routeGeneration ||
          hardware != studio.hardware ||
          studio.storing ||
          (outputAcknowledgement != null && studio.comparing) ||
          studio.amp.storeArmed ||
          studio.amp.busy ||
          !studio.amp.panelCurrent) {
        throw StateError('AMP changed. Review the operation again.');
      }
    }
    final plan = midi.prepareWrite([operation.message]);
    try {
      if (!mounted) return;
      final permit = plan.authorize();
      try {
        await operation.execute(
          permit.send,
          isCurrent: () =>
              mounted &&
              permit.active &&
              (outputAcknowledgement == null ||
                  (identical(identity, midi.verifiedIdentity) &&
                      route == midi.routeRevision &&
                      generation == studio.amp.routeGeneration)),
        );
        if (!mounted ||
            !permit.active ||
            !midi.connected ||
            midi.routeRevision != plan.routeRevision ||
            studio.amp.routeGeneration != generation) {
          throw StateError(
            'Connection changed. Check the AMP before continuing.',
          );
        }
        // The mute lamp already shows the verified result. A change to
        // Live still needs a separate explanation.
        if (operation.isMute) {
          if (wasLive) _notice('Live edits are now off.');
        } else {
          _notice(
            operation.hasReadback
                ? 'AMP readback matched $phrase.'
                : 'Pedal command sent. No position readback is available.',
          );
        }
      } finally {
        permit.close();
      }
    } finally {
      plan.cancel();
    }
  }

  Future<void> _selectPhysical(int slot) async {
    if (_outputPending) return;
    final amp = studio.amp;
    final midi = studio.midi;
    final identity = midi.verifiedIdentity;
    final route = midi.routeRevision;
    final canRecall =
        midi.allowsRecall &&
        amp.panelCurrent &&
        !amp.storeArmed &&
        !amp.foregroundBusy &&
        !studio.comparing &&
        !studio.storing;
    final generation = amp.routeGeneration;
    final action = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('AMP slot ${slot + 1}'),
        content: Text(
          canRecall
              ? 'Preview reads the stored tone locally. Recall changes the sounding preset on your amplifier.'
              : 'Preview only. The sounding preset will stay unchanged. Recall needs a current amp tone, a verified connection, a connected speaker cabinet and Store off.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, 'preview'),
            child: const Text('Preview'),
          ),
          if (canRecall)
            TextButton(
              onPressed: () => Navigator.pop(dialog, 'recall'),
              child: const Text('Review recall'),
            ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    void checkRoute() {
      if (generation != amp.routeGeneration ||
          !studio.hardware ||
          studio.storing ||
          route != midi.routeRevision ||
          !identical(identity, midi.verifiedIdentity)) {
        throw StateError('AMP connection changed. Select a slot again.');
      }
    }

    checkRoute();
    if (action == 'preview') {
      if (!amp.bank.containsKey(slot)) await amp.requestBank();
      if (amp.error != null) throw StateError(amp.error!);
      if (!mounted) return;
      checkRoute();
      studio.recall(slot);
      return;
    }
    await _reviewOutput(slot: slot);
  }

  /// A program change can select a different output power. Both paths need
  /// fresh settings, the existing panel and a separate, explicit review.
  Future<void> _reviewOutput({int? slot, int? power}) async {
    final amp = studio.amp;
    if (_outputPending) return;
    if (amp.connectionCheck != null) {
      await studio.waitForConnectionCheck();
      if (!mounted || _outputPending) return;
    }
    final midi = studio.midi;
    final generation = amp.routeGeneration;
    final route = midi.routeRevision;
    final identity = midi.verifiedIdentity;
    final hardware = studio.hardware;
    final soak = byCc[30]!;
    void check() {
      if (generation != amp.routeGeneration ||
          route != midi.routeRevision ||
          !identical(identity, midi.verifiedIdentity) ||
          hardware != studio.hardware ||
          !amp.panelCurrent ||
          studio.storing ||
          studio.comparing ||
          amp.storeArmed ||
          amp.busy) {
        throw StateError(
          'Read the current AMP tone and turn off Store and Compare first.',
        );
      }
    }

    if (identity == null && !midi.allowsSpeakerOff && !midi.allowsRecall) {
      _notice(_ampControlStatus);
      return;
    }
    check();
    _outputPending = true;
    try {
      if (power == null && slot == null) {
        if (!midi.allowsSpeakerOff && !midi.allowsPower) {
          _notice('Read full AMP settings before selecting Power Soak.');
          return;
        }
        power = await showDialog<int>(
          context: context,
          builder: (dialog) => SimpleDialog(
            title: const Text('Power Soak'),
            children: [
              for (final (index, label) in soak.choices.indexed)
                if (index == 0 ? midi.allowsSpeakerOff : midi.allowsPower)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(dialog, soak.rawFor(index)),
                    child: Text(index == 0 ? 'Speaker Off' : label),
                  ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
            ],
          ),
        );
        if (power == null || !mounted) return;
        if (amp.connectionCheck != null && !await _afterConnectionCheck()) {
          return;
        }
        check();
      }
      await amp.requestConfig();
      if (!mounted) return;
      check();
      final config = amp.config;
      if (amp.error != null || config == null || config.compact) {
        throw StateError(amp.error ?? 'Read full AMP settings first.');
      }
      if (identity != null &&
          config.omni != true &&
          config.midiChannel != amp.channel) {
        throw StateError(
          'Match the APP MIDI channel to the amp before continuing.',
        );
      }
      final off = power == 0;
      final allowed = slot != null
          ? midi.allowsRecall
          : off
          ? midi.allowsSpeakerOff
          : midi.allowsPower;
      if (!allowed ||
          (!off && identity != null && config.speakerConnected != true)) {
        throw StateError(
          'Output change blocked. Check the amp and speaker connection, then recheck the speaker jack.',
        );
      }
      final operation = slot != null
          ? amp.prepareRecall(slot, verifyPanel: identity != null)
          : amp.prepareSoak(power!, verifyPanel: identity != null);
      final target = slot != null
          ? 'Recall slot ${slot + 1} (bank ${slot ~/ 4 + 1}${"ABCD"[slot % 4]}) on MIDI channel ${amp.channel}. An armed amp could overwrite this preset. The preset may change speaker output and volume.'
          : 'Set Power Soak to ${off ? "Speaker Off" : soak.display(power!)}. This is independent of Global Mute.';
      await _command(
        operation,
        slot != null ? 'RECALL ${slot + 1}' : 'POWER',
        '$target Unsaved AMP edits may be lost. Live edits will stop.',
        outputAcknowledgement: off
            ? 'The physical STORE light is off. Switch the speaker output off.'
            : 'The physical STORE light is off and a suitable speaker cabinet is connected to the amp. I authorize possible output power changes.',
      );
    } finally {
      _outputPending = false;
    }
  }

  Future<void> _reviewGlobalMode({
    required bool eq,
    required bool enabled,
  }) async {
    final amp = studio.amp;
    final generation = amp.routeGeneration;
    await amp.requestConfig();
    if (!mounted || generation != amp.routeGeneration) return;
    final config = amp.config;
    if (amp.error != null ||
        config == null ||
        config.compact ||
        !studio.midi.allowsSetup) {
      throw StateError('Check the amp connection and read settings again.');
    }
    if (!eq && !studio.midi.allowsGlobalSoak) {
      _notice(
        'Speaker cable no longer detected at the amp. Global Power Soak was left unchanged.',
      );
      return;
    }
    if ((eq ? config.globalEq : config.globalSoak) == enabled) {
      _notice('The amp already reports this setting.');
      return;
    }
    final mode = eq ? 'Global EQ' : 'Global Power Soak';
    final effect = eq
        ? (enabled
              ? 'Share Resonance and Presence across presets.'
              : 'Use each preset’s Resonance and Presence on recall.')
        : (enabled
              ? 'Share one output setting across presets.'
              : 'Each preset can select its own output level on recall.');
    await _command(
      amp.prepareSettings(
        globalEq: eq ? enabled : null,
        globalSoak: eq ? null : enabled,
      ),
      eq ? 'EQ' : 'SOAK',
      'Turn $mode ${enabled ? "on" : "off"}. $effect This request changes only the selected flag. Check the resulting setting on the amp before playing.',
      power: !eq,
    );
  }

  Future<void> _configureAmp() async {
    final amp = studio.amp;
    final midi = studio.midi;
    final generation = amp.routeGeneration;
    final route = midi.routeRevision;
    final identity = midi.verifiedIdentity;
    void checkRoute() {
      if (generation != amp.routeGeneration ||
          route != midi.routeRevision ||
          !identical(identity, midi.verifiedIdentity) ||
          !midi.allowsSetup) {
        throw StateError('AMP connection changed. Read settings again.');
      }
    }

    await amp.requestConfig();
    if (!mounted) return;
    checkRoute();
    final config = amp.config;
    if (amp.error != null || config == null || config.compact) {
      throw StateError(amp.error ?? 'A full AMP settings report is required.');
    }
    final allowPower = midi.allowsPowerTransfer;
    var channel = config.midiChannel!;
    var omni = config.omni!;
    var eq = config.globalEq;
    var soak = config.globalSoak;
    var defaults = false;
    final review = await showDialog<SettingsReview>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => defaults
            ? AmpDefaults(
                channel: config.midiChannel!,
                omni: config.omni!,
                globalEq: config.globalEq,
                globalSoak: config.globalSoak,
                canChangeSoak: midi.allowsGlobalSoak,
                onBack: () => update(() => defaults = false),
              )
            : SimpleDialog(
                title: const Text('Amplifier settings'),
                children: [
                  ListTile(
                    title: const SettingLabel(
                      'MIDI channel',
                      SettingHelp.ampChannel,
                    ),
                    trailing: DropdownButton<int>(
                      value: channel,
                      items: [
                        for (var i = 1; i <= 16; i++)
                          DropdownMenuItem(value: i, child: Text('$i')),
                      ],
                      onChanged: (v) => update(() => channel = v!),
                    ),
                  ),
                  SwitchListTile(
                    title: const SettingLabel('Omni mode', SettingHelp.ampOmni),
                    value: omni,
                    onChanged: (v) => update(() => omni = v),
                  ),
                  if (allowPower) ...[
                    SwitchListTile(
                      title: const SettingLabel(
                        'Global power amp EQ',
                        SettingHelp.eq,
                      ),
                      value: eq,
                      onChanged: (v) => update(() => eq = v),
                    ),
                    SwitchListTile(
                      title: const SettingLabel(
                        'Global power soak',
                        SettingHelp.soak,
                      ),
                      value: soak,
                      onChanged: (v) => update(() => soak = v),
                    ),
                  ],
                  TextButton(
                    onPressed:
                        channel != config.midiChannel ||
                            omni != config.omni ||
                            eq != config.globalEq ||
                            soak != config.globalSoak
                        ? () => Navigator.pop(dialog, SettingsReview.edits)
                        : null,
                    child: const Text('Review changes'),
                  ),
                  TextButton(
                    onPressed: () => update(() => defaults = true),
                    child: const Text('Review amp defaults'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
      ),
    );
    if (!mounted || review == null) return;
    if (amp.connectionCheck != null && !await _afterConnectionCheck()) {
      return;
    }
    checkRoute();
    // Compare the reviewed bytes, including jack and status bits.
    if (!listEquals(amp.config?.bytes, config.bytes)) {
      throw StateError('Settings changed. Read again.');
    }
    if (review == SettingsReview.defaultEq ||
        review == SettingsReview.defaultSoak) {
      return _reviewGlobalMode(
        eq: review == SettingsReview.defaultEq,
        enabled: false,
      );
    }
    if (review == SettingsReview.defaultRouting) {
      channel = 1;
      omni = true;
    }
    final includePower = allowPower && review == SettingsReview.edits;
    await _command(
      amp.prepareSettings(
        midiChannel: channel,
        omni: omni,
        globalEq: includePower ? eq : null,
        globalSoak: includePower ? soak : null,
      ),
      'SETTINGS',
      includePower
          ? 'Set channel $channel, Omni $omni, global EQ $eq and global Power Soak $soak. This may interrupt MIDI control.'
          : 'Set AMP channel $channel and turn Omni ${omni ? "on" : "off"}. Global EQ and Power Soak stay unchanged. This may interrupt MIDI control.',
      power: includePower,
    );
  }

  Future<void> _history() async {
    final records = await studio.history();
    if (!mounted) return;
    final selected = await showDialog<int>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Transfer history'),
        children: [
          const ListTile(
            title: Text(
              'Select a transfer to compare with a fresh AMP read. Verify the connected amp. Ports may be reused.',
            ),
          ),
          for (final warning in studio.journal.warnings) Text(warning),
          if (records.isEmpty)
            const ListTile(title: Text('No transfers on this route.')),
          for (final (index, r) in records.indexed)
            ListTile(
              title: Text(r.description),
              subtitle: Text(
                r.complete
                    ? 'Completed'
                    : 'Interrupted • ${r.uncertainSlot == null ? "check bank" : "check slot ${r.uncertainSlot! + 1}"}',
              ),
              onTap: () => Navigator.pop(dialog, index),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final report = await studio.inspectTransfer(records[selected]);
    if (!mounted) return;
    await _report(
      'Recovery comparison',
      'Applied • ${_slots(report.applied)}\nUnchanged • ${_slots(report.unchanged)}\nConflicts • ${_slots(report.conflicts)}\n\nReview the backup in Library before starting a new transfer. Nothing is retried automatically.',
    );
  }

  Future<void> _report(String title, String description) => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(description),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Future<void> _showComparison(BankComparison comparison) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ComparisonPage(comparison: comparison),
    ),
  );

  /// A mixed bank must not turn into an implicit partial transfer. Leave
  /// every slot intact and let the user inspect the exact proposed changes.
  Future<void> _blockedTransfer(
    BankComparison comparison,
    TransferPlan plan,
  ) async {
    final affected = [
      for (final row in comparison.changes)
        if (row.fields.any((f) => f.field == byCc[30]!.label)) row.slot,
    ];
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(
          plan.changesPower ? 'Power Soak mismatch' : 'Reserved data mismatch',
        ),
        content: Text(
          [
            'Nothing was written to AMP. A protected backup is in Library.',
            if (plan.changesPower)
              'Power Soak must match the AMP destination. Check slot${affected.length == 1 ? "" : "s"} ${_slots(affected)}. Edit and store matching values in APP before trying again.',
            if (plan.changesOpaque) 'Reserved data differs. Use a backup with matching reserved data or store individual APP presets.',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => _showComparison(comparison),
            child: const Text('Compare changes'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _review({int? destination, bool compareOnly = false}) async {
    if (!compareOnly && !studio.midi.allowsStore) {
      _notice(
        'AMP writes are unavailable. Hold COMPARE to compare all 128 slots.',
      );
      return;
    }
    final host = Navigator.of(context, rootNavigator: true);
    final preparing = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(compareOnly ? 'Reading AMP' : 'Verifying AMP backup'),
          content: const LinearProgressIndicator(),
        ),
      ),
    );
    final BankReview review;
    try {
      review = await studio.reviewBank(
        destination: destination,
        compareOnly: compareOnly,
      );
    } finally {
      if (host.mounted) host.pop();
      await preparing;
    }
    final plan = review.plan;
    try {
      if (!mounted) return;
      final detail =
          '${review.label}\n${plan.slots.length} of 128 slots differ\n${_slots(plan.slots)}';
      final comparison = BankComparison.frames(
        plan.before,
        plan.target,
        target: review.label,
      );
      if (compareOnly || plan.slots.isEmpty) {
        await _showComparison(comparison);
        return;
      }
      if ((plan.changesPower || plan.changesOpaque) &&
          !studio.midi.allowsPowerTransfer) {
        await _blockedTransfer(comparison, plan);
        return;
      }
      final phrase = destination == null
          ? 'RESTORE ${plan.slots.length}'
          : 'STORE ${destination + 1}';
      if (!await _approve(
            phrase,
            '$detail\n\nTwo matching bank reads saved to Library. The listed slots will be overwritten. ${plan.changesPower ? "Stored Power Soak settings differ." : "Stored Power Soak settings stay unchanged."}',
            power: studio.midi.allowsPowerTransfer,
            comparison: comparison,
          ) ||
          !mounted) {
        return;
      }
      final progress = ValueNotifier<TransferProgress?>(null);
      final navigator = Navigator.of(context, rootNavigator: true);
      final popup = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => PopScope(
          canPop: false,
          child: ValueListenableBuilder(
            valueListenable: progress,
            builder: (context, p, _) => AlertDialog(
              title: Text(phrase),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${p?.phase.name ?? "Starting"} • ${p?.verified.length ?? 0} of ${plan.slots.length} verified',
                  ),
                  LinearProgressIndicator(
                    value: (p?.verified.length ?? 0) / plan.slots.length,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: studio.cancelTransfer,
                  child: const Text('Stop transfer'),
                ),
              ],
            ),
          ),
        ),
      );
      try {
        await review.commit((p) => progress.value = p);
        _notice(
          review.journalError == null
              ? 'All 128 slots match. Read the current tone before editing.'
              : 'All 128 slots match. Transfer history could not be updated. Do not repeat the transfer.',
        );
      } finally {
        if (navigator.mounted) navigator.pop();
        await popup;
        progress.dispose();
      }
    } finally {
      review.cancel();
    }
  }

  Future<void> _store(int slot) async {
    if (studio.hardware && !studio.amp.simulated) {
      return _review(destination: slot);
    }
    await studio.store(slot);
    _notice('Preset stored.');
  }
}
