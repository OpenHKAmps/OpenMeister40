import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart';
import '../app_version.dart';
import '../library/amp_labels.dart';
import '../library/catalogue.dart' show communityFactoryHash;
import '../protocol/transfer.dart';
import '../session/amp_session.dart';
import '../library/codec.dart';
import '../session/workstation.dart';
import '../storage/exchange.dart';
import '../storage/display_preferences.dart';
import '../storage/incoming.dart';
import '../library/comparison.dart';
import 'bank_comparison.dart';
import 'amp_editor.dart';
import 'amp_defaults.dart';
import 'connection.dart';
import 'connection_bar.dart';
import 'pedal_panel.dart';
import 'guide.dart';
import 'import_memory.dart';
import 'library_view.dart';
import 'memories.dart';
import 'midi_access.dart';
import 'settings_popover.dart';
import 'setting_help.dart';
import 'wordmark.dart';

part 'device_dialogs.dart';

class Remote extends StatefulWidget {
  const Remote({super.key, required this.studio, this.preferences});
  final DisplayPreferences? preferences;
  final Workstation studio;
  @override
  State<Remote> createState() => _RemoteState();
}

List<String> _names(Gm40Library library) => [
  for (final p in library.presets) p.displayName,
];

class _RemoteState extends State<Remote> {
  final _incoming = IncomingMemories();
  AmpLabels? _labels;
  Map<int, Map<int, int>>? _namedBank;
  List<AmpLabel> _slotLabels = const [];

  void _catalogChanged() {
    setState(() {
      _labels = null;
      _namedBank = null;
    });
  }

  /// Bank snapshots are immutable. Neither an incoming knob event nor
  /// dragging a dial should rescan the user's libraries.
  List<AmpLabel> _ampTitles() {
    final bank = studio.amp.rawBank;
    final catalog = studio.catalog;
    final labels = _labels ??= AmpLabels(
      active: catalog.library,
      references: catalog.references,
      factoryReference: catalog.referenceLibrary(communityFactoryHash),
    );
    if (!identical(_namedBank, bank)) {
      _slotLabels = List.generate(128, (i) => labels.forSlot(i, bank[i]));
      _namedBank = bank;
    }
    final prior = studio.comparing ? studio.previous : null;
    if (prior == null) return _slotLabels;
    return List.of(_slotLabels)
      ..[studio.slot] = labels.forSlot(studio.slot, prior.toSysex());
  }

  bool _auditionPending = false;
  bool _outputPending = false;
  Workstation get studio => widget.studio;
  @override
  void initState() {
    super.initState();
    studio.catalog.addListener(_catalogChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _incoming.start(studio.catalog, _notice);
      if (mounted && studio.catalog.warnings.isNotEmpty) {
        _notice(studio.catalog.warnings.join('\n'));
      }
    });
  }

  @override
  void dispose() {
    studio.catalog.removeListener(_catalogChanged);
    _incoming.dispose();
    studio.dispose();
    super.dispose();
  }

  void _notice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _guard(FutureOr<void> Function() operation) async {
    try {
      await operation();
      return true;
    } catch (e) {
      _notice('$e');
      return false;
    }
  }

  // A read that started before this gesture cannot authorize a write.
  // Wait only for the active health check, then use the usual validation.
  Future<bool> _afterConnectionCheck() async {
    await studio.waitForConnectionCheck();
    return mounted;
  }

  Future<void> _setLive(BuildContext dialog, bool enable) async {
    final amp = studio.amp;
    if (!enable) {
      amp.disableLive();
      return;
    }
    if (amp.connectionCheck != null) {
      await studio.waitForConnectionCheck();
      if (!mounted ||
          !dialog.mounted ||
          ModalRoute.of(dialog)?.isCurrent != true) {
        return;
      }
    }
    studio.enableLive();
  }

  String get _ampControlStatus {
    final midi = studio.midi;
    final issue = midi.accessIssue;
    if (!studio.amp.connected && issue != null) {
      return '${issue.message}. ${issue.detail}';
    }
    if (!midi.connected) return 'Disconnected. Select Connect amp.';
    if (!midi.canCheckIdentity) {
      return 'Monitor only on this route. Select the same wired MIDI interface for input and output.';
    }
    if (studio.amp.foregroundReading) return 'Waiting for the amp to reply.';
    final reason = midi.verifiedIdentity == null
        ? 'Deluxe 40 identity unconfirmed.'
        : 'Current amp tone unavailable.';
    return '$reason Try Global Settings → Read current tone.';
  }

  Future<void> _library() async {
    if (studio.amp.live) studio.amp.disableLive();
    final catalog = studio.catalog;
    final before = catalog.refAt(catalog.index);
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => Memories(
          catalog: catalog,
          appMemory: before.memory,
          appSlot: studio.app.slot,
        ),
      ),
    );
    if (!mounted) return;
    // A name change replaces the record but keeps the bank's identity.
    // Retain the APP draft and undo point when returning to the same bank.
    if (before.key != catalog.refAt(catalog.index).key) {
      studio.openLibrary();
    } else if (result == 'Open' && studio.hardware) {
      studio.switchMemory();
    }
    if (result == 'Manage') await _manage();
  }

  Future<void> _manage() async {
    final catalog = studio.catalog;
    if (catalog.locked) {
      _notice('Duplicate this read-only memory before managing presets.');
      return;
    }
    final lib = catalog.library;
    final originalRows = catalog.items;
    final expectedRows = List.of(originalRows);
    final originalIndex = catalog.index;
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (page) {
          void close([String? result]) => Navigator.pop(page, result);
          return LibraryView(
            activeIndex: originalIndex,
            onCommit: (save) => _guard(
              () => studio.saveCommit(
                save,
                originalRows,
                expectedRows: expectedRows,
              ),
            ),
            title: lib.name,
            names: _names(lib),
            originalNames: [for (final p in lib.presets) p.name],
            emptySlots: lib.emptySlots,
            authors: [for (final p in lib.presets) p.author],
            presets: [for (final p in lib.presets) p.values],
            nativeValues: [for (final p in lib.presets) p.toSysex()],
            selected: studio.app.slot,
            sources: [
              for (final (index, m) in originalRows.indexed)
                if (index != originalIndex)
                  LibrarySource(
                    readOnly: m.backup || m.library.readOnly,
                    activePresetNumber: m.library.activePresetNumber,
                    index: index,
                    title: m.library.name,
                    names: _names(m.library),
                    originalNames: [for (final p in m.library.presets) p.name],
                    emptySlots: m.library.emptySlots,
                    authors: [for (final p in m.library.presets) p.author],
                    presets: [for (final p in m.library.presets) p.values],
                    nativeValues: [
                      for (final p in m.library.presets) p.toSysex(),
                    ],
                  ),
            ],
            onSelect: (slot) {
              studio.openLibrary(slot);
              close();
            },
            onSave: (entries) => _guard(() => studio.saveDraft(entries)),
            onClose: close,
            onManage: () => close('Choose'),
            onImport: () => close('Import'),
            onExport: () => close('Export'),
          );
        },
      ),
    );
    if (!mounted) return;
    if (result == 'Export') return exportMemory(context, catalog.current);
    if (result == 'Choose') return _library();
    if (result == 'Import') {
      final memory = await chooseMemoryForImport(context);
      if (mounted && memory != null) {
        await catalog.addImported(memory);
        if (mounted) studio.openLibrary();
      }
    }
  }

  bool _findingAmp = false;

  /// Request browser MIDI access only on a user gesture. Never probe a list
  /// of devices or silently replace an existing or reconnecting route.
  Future<void> _connectAmp() async {
    final midi = studio.midi;
    if (_findingAmp) return;
    if (studio.amp.connected || midi.inputId != null || midi.wmiHost != null) {
      await _connection();
      return;
    }
    setState(() => _findingAmp = true);
    final revision = midi.routeRevision;
    try {
      await midi.refresh();
      if (!mounted ||
          midi.accessIssue != null ||
          ModalRoute.of(context)?.isCurrent != true ||
          revision != midi.routeRevision ||
          studio.amp.connected) {
        return;
      }
      final port = midi.quickConnectPort;
      if (port == null) {
        if (midi.ports.isEmpty && midi.error == null) {
          _notice('No MIDI devices found. Check the USB interface.');
        } else {
          await _connection();
        }
        return;
      }
      await midi.connect(port.id, port.id);
      if (mounted && !midi.connected) await _connection();
    } finally {
      if (mounted) setState(() => _findingAmp = false);
    }
  }

  Future<void> _connection() async {
    await showDialog<void>(
      context: context,
      builder: (dialog) {
        void change(bool simulate) {
          Navigator.pop(dialog);
          _guard(() => studio.switchConnection(simulate));
        }

        return AlertDialog(
          title: const SettingLabel('MIDI connection', SettingHelp.connection),
          scrollable: true,
          content: SizedBox(
            width: 430,
            child: ConnectionPanel(
              transport: studio.midi,
              onRetry: studio.retryConnection,
              simulated: studio.amp.simulated,
              onSimulate: () => change(true),
              onDisconnect: () => change(false),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Widget _settingsGroup(String? heading, List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (heading != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Text(
                heading,
                style: const TextStyle(
                  color: Color(0xff456481),
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                  letterSpacing: 1,
                ),
              ),
            ),
          ...rows,
        ],
      ),
    ),
  );

  Future<void> _settings() async {
    final amp = studio.amp;
    final size = MediaQuery.sizeOf(context);
    if (size.width >= 740 &&
        size.height >= 510 &&
        MediaQuery.textScalerOf(context).scale(17) <= 17 &&
        !amp.connected) {
      final choice = await showDialog<String>(
        context: context,
        barrierColor: const Color(0x08000000),
        builder: (_) => SettingsPopover(studio: studio),
      );
      if (!mounted) return;
      setState(() {});
      if (choice != 'more') return;
    }
    final outcome = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) {
          return ListenableBuilder(
            listenable: studio,
            builder: (dialog, _) {
              final physical = amp.connected && !amp.simulated;
              final midi = studio.midi;
              final cfg = physical ? amp.config : null;
              final identity = midi.verifiedIdentity;
              final requiredChannel = midi.liveChannelMismatch(amp.channel);
              final canSetPower = midi.allowsPower || midi.allowsSpeakerOff;
              final canReview =
                  midi.allowsSetup &&
                  cfg != null &&
                  !cfg.compact &&
                  amp.panelCurrent &&
                  !amp.foregroundBusy &&
                  !amp.storeArmed;
              return Theme(
                data: ThemeData.light().copyWith(
                  colorScheme: ColorScheme.fromSeed(
                    seedColor: const Color(0xff006ad4),
                  ),
                ),
                child: Dialog(
                  // Refresh revokes Live and briefly hides identity-dependent
                  // actions. Keep the header and read buttons under the pointer.
                  alignment: physical ? Alignment.topCenter : null,
                  insetPadding: const EdgeInsets.all(12),
                  backgroundColor: const Color(0xfff2f2f7),
                  child: SizedBox(
                    width: 460,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          title: const Text(
                            'Global Settings',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 19,
                            ),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: 'Close settings',
                            onPressed: () => Navigator.pop(dialog),
                          ),
                        ),
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _settingsGroup(null, [
                                  ListTile(
                                    leading: Icon(
                                      Icons.circle,
                                      size: 12,
                                      color: identity != null
                                          ? const Color(0xff00855b)
                                          : physical
                                          ? const Color(0xffac6100)
                                          : Colors.blueGrey,
                                    ),
                                    title: const SettingLabel(
                                      'MIDI connection',
                                      SettingHelp.connection,
                                    ),
                                    subtitle: Text(
                                      amp.simulated
                                          ? 'Simulator'
                                          : physical
                                          ? identity == null
                                                ? 'MIDI open · Amp unconfirmed'
                                                : 'GrandMeister Deluxe 40'
                                          : 'Offline',
                                    ),
                                    trailing: const Icon(Icons.chevron_right),
                                    onTap: () =>
                                        Navigator.pop(dialog, 'connect'),
                                  ),
                                  if (physical) ...[
                                    if (identity != null)
                                      ListTile(
                                        title: const Text('Firmware'),
                                        trailing: Text(
                                          identity.firmware ??
                                              identity.version.join('.'),
                                        ),
                                      ),
                                    if (midi.canCheckIdentity &&
                                        identity == null)
                                      const ListTile(
                                        title: Text(
                                          'Deluxe 40 identity unconfirmed',
                                        ),
                                      ),
                                    if (midi.allowsLive && !amp.hasPanel)
                                      const ListTile(
                                        title: Text(
                                          'Read current tone before live editing.',
                                        ),
                                      ),
                                    if (midi.allowsLive && amp.storeArmed)
                                      const ListTile(
                                        title: Text(
                                          'Hardware Store is armed. Live edits blocked.',
                                        ),
                                      ),
                                    if (!midi.allowsLive)
                                      ListTile(
                                        title: const SettingLabel(
                                          'Monitor only',
                                          SettingHelp.monitor,
                                        ),
                                        subtitle: Text(_ampControlStatus),
                                      )
                                    else
                                      SwitchListTile.adaptive(
                                        title: const SettingLabel(
                                          'Live edits',
                                          SettingHelp.live,
                                        ),
                                        subtitle: Text(
                                          requiredChannel != null
                                              ? 'Set APP MIDI channel to $requiredChannel to match the amp. AMP Omni is off.'
                                              : studio.storing
                                              ? 'Finish or cancel Store before enabling Live edits.'
                                              : amp.hasLocalDraft &&
                                                    amp.panelCurrent
                                              ? 'Live returns to the amp tone and discards unsent Monitor edits. Turn down Master first.'
                                              : 'Turn down Master first. Edits change the amp sound and volume.',
                                        ),
                                        value: amp.live,
                                        onChanged:
                                            !amp.live &&
                                                (requiredChannel != null ||
                                                    studio.storing ||
                                                    amp.storeArmed ||
                                                    !amp.panelCurrent ||
                                                    amp.foregroundBusy)
                                            ? null
                                            : (value) => _guard(
                                                () => _setLive(dialog, value),
                                              ),
                                      ),
                                    Wrap(
                                      alignment: WrapAlignment.spaceEvenly,
                                      children: [
                                        TextButton(
                                          onPressed: amp.foregroundReading
                                              ? null
                                              : () => _guard(amp.requestConfig),
                                          child: const Text(
                                            'Read amp settings',
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: amp.foregroundReading
                                              ? null
                                              : () => _guard(
                                                  studio.readCurrentTone,
                                                ),
                                          child: const Text(
                                            'Read current tone',
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (amp.error case final error?)
                                      ListTile(title: Text(error)),
                                  ],
                                ]),
                                _settingsGroup('APP MIDI', [
                                  SwitchListTile.adaptive(
                                    title: SettingHelp.appOmni.label,
                                    subtitle: Text(
                                      amp.omni
                                          ? 'Receive on all 16 channels.'
                                          : 'Receive on channel ${amp.channel} only.',
                                    ),
                                    value: amp.omni,
                                    onChanged: (v) => amp.omni = v,
                                  ),
                                  ListTile(
                                    title: SettingLabel(
                                      physical
                                          ? 'APP MIDI channel'
                                          : 'MIDI channel',
                                      SettingHelp.appChannel,
                                    ),
                                    subtitle: const Text(
                                      'Send on this channel.',
                                    ),
                                    trailing: DropdownButton<int>(
                                      value: amp.channel,
                                      items: [
                                        for (var n = 1; n <= 16; n++)
                                          DropdownMenuItem(
                                            value: n,
                                            child: Text('$n'),
                                          ),
                                      ],
                                      onChanged: (n) => amp.channel = n!,
                                    ),
                                  ),
                                ]),
                                _settingsGroup(physical ? 'AMPLIFIER' : 'APP ONLY', [
                                  if (physical &&
                                      cfg == null &&
                                      (amp.readingSettings &&
                                          amp.foregroundReading))
                                    const ListTile(
                                      title: Text('Reading amp settings…'),
                                    )
                                  else if (physical && cfg == null)
                                    const ListTile(
                                      title: Text(
                                        'AMP global EQ and Power Soak unknown',
                                      ),
                                      subtitle: Text(
                                        'Read amp settings to display them.',
                                      ),
                                    )
                                  else ...[
                                    SwitchListTile.adaptive(
                                      title: physical
                                          ? SettingHelp.eq.label
                                          : SettingHelp.appEq.label,
                                      value: cfg?.globalEq ?? studio.globalEq,
                                      onChanged: physical
                                          ? canReview
                                                ? (v) => Navigator.pop(
                                                    dialog,
                                                    v ? 'eq-on' : 'eq-off',
                                                  )
                                                : null
                                          : (v) => update(
                                              () => studio.globalEq = v,
                                            ),
                                    ),
                                    SwitchListTile.adaptive(
                                      title: physical
                                          ? SettingHelp.soak.label
                                          : SettingHelp.appSoak.label,
                                      value:
                                          cfg?.globalSoak ?? studio.globalSoak,
                                      subtitle: physical && !cfg!.compact
                                          ? Text(
                                              cfg.speakerConnected != true
                                                  ? 'No speaker cable detected at the amp. Global Power Soak is locked. Keep Speaker Off without a cabinet.'
                                                  : midi.needsOutputCheck
                                                  ? 'Speaker cable detected at the amp. Read current tone to check output power.'
                                                  : 'Speaker cable detected at the amp. Check the cabinet connection before changing power.',
                                            )
                                          : null,
                                      onChanged: physical
                                          ? canReview && midi.allowsGlobalSoak
                                                ? (v) => Navigator.pop(
                                                    dialog,
                                                    v ? 'soak-on' : 'soak-off',
                                                  )
                                                : null
                                          : (v) => update(
                                              () => studio.globalSoak = v,
                                            ),
                                    ),
                                    if (physical && !cfg!.compact)
                                      Align(
                                        alignment: Alignment.centerLeft,
                                        child: TextButton.icon(
                                          icon: const Icon(Icons.refresh),
                                          label: Text(
                                            (amp.readingSettings &&
                                                    amp.foregroundReading)
                                                ? 'Checking speaker jack…'
                                                : 'Recheck speaker jack',
                                          ),
                                          onPressed:
                                              amp.foregroundBusy ||
                                                  amp.storeArmed
                                              ? null
                                              : () => _guard(amp.requestConfig),
                                        ),
                                      ),
                                  ],
                                  if (amp.connected)
                                    ListTile(
                                      title: const Text('Expression pedals'),
                                      onTap: () =>
                                          Navigator.pop(dialog, 'pedals'),
                                    ),
                                  if (amp.simulated ||
                                      (amp.canAudition && midi.allowsAudition))
                                    TextButton(
                                      onPressed: amp.foregroundReading
                                          ? null
                                          : () => Navigator.pop(
                                              dialog,
                                              'audition',
                                            ),
                                      child: Text(
                                        'Audition APP slot ${studio.app.slot + 1}',
                                      ),
                                    ),
                                  if (physical) ...[
                                    if (midi.allowsSetup)
                                      ListTile(
                                        title: const Text(
                                          'Edit amplifier settings',
                                        ),
                                        subtitle: !amp.panelCurrent
                                            ? const Text(
                                                'Read the current tone first.',
                                              )
                                            : null,
                                        onTap:
                                            amp.foregroundBusy ||
                                                !amp.panelCurrent ||
                                                amp.storeArmed
                                            ? null
                                            : () => Navigator.pop(
                                                dialog,
                                                'configure',
                                              ),
                                      ),
                                    // Cached settings can keep the row visible,
                                    // but only fresh transport evidence unlocks it.
                                    if (canSetPower ||
                                        (midi.allowsSetup &&
                                            cfg != null &&
                                            !cfg.compact))
                                      ListTile(
                                        enabled: canSetPower,
                                        title: const Text(
                                          'Set amplifier Power Soak',
                                        ),
                                        subtitle: !amp.panelCurrent
                                            ? const Text(
                                                'Read the current tone first.',
                                              )
                                            : canSetPower && !midi.allowsPower
                                            ? const Text(
                                                'Speaker Off only. No speaker cable detected.',
                                              )
                                            : null,
                                        onTap:
                                            !canSetPower ||
                                                amp.foregroundBusy ||
                                                !amp.panelCurrent ||
                                                amp.storeArmed ||
                                                studio.storing ||
                                                studio.comparing ||
                                                _outputPending
                                            ? null
                                            : () => Navigator.pop(
                                                dialog,
                                                'power',
                                              ),
                                      ),
                                    ListTile(
                                      title: const Text('Transfer history'),
                                      onTap: () =>
                                          Navigator.pop(dialog, 'history'),
                                    ),
                                  ],
                                ]),
                                _settingsGroup(null, [
                                  TextButton(
                                    onPressed: () => update(() {
                                      amp.channel = 1;
                                      amp.omni = false;
                                      amp.disableLive();
                                      studio.globalEq = false;
                                      studio.globalSoak = false;
                                    }),
                                    child: Text(
                                      physical
                                          ? 'Reset APP defaults'
                                          : 'Default',
                                      style: const TextStyle(color: Colors.red),
                                    ),
                                  ),
                                  ListTile(
                                    title: const Text('Version'),
                                    subtitle: const Text(appVersion),
                                    onTap: () => showLicensePage(
                                      context: dialog,
                                      applicationName: 'OpenMeister',
                                      applicationVersion: appVersion,
                                    ),
                                  ),
                                ]),
                                if (MediaQuery.sizeOf(context).width < 720)
                                  const ColoredBox(
                                    color: Color(0xff101b2b),
                                    child: Padding(
                                      padding: EdgeInsets.all(10),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: MeisterWordmark(),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (outcome == 'pedals') {
      final choice = await showDialog<({int cc, int value})>(
        context: context,
        builder: (_) => ListenableBuilder(
          listenable: studio.midi,
          builder: (_, _) =>
              PedalPanel(amp: amp, allowSend: studio.midi.allowsPedals),
        ),
      );
      if (choice == null || !mounted) return;
      if (amp.connectionCheck != null && !await _afterConnectionCheck()) {
        return;
      }
      final label = byCc[choice.cc]!.label;
      return _command(
        amp.preparePedal(choice.cc, choice.value),
        'PEDAL ${choice.value}',
        'Send $label (CC ${choice.cc}) at ${choice.value} of 127 on channel ${amp.channel}. This changes the sounding tone. $pedalWarning',
        power: false,
      );
    }
    if (outcome == 'history') return _history();
    if (outcome == 'eq-on' || outcome == 'eq-off') {
      return _reviewGlobalMode(eq: true, enabled: outcome == 'eq-on');
    }
    if (outcome == 'soak-on' || outcome == 'soak-off') {
      return _reviewGlobalMode(eq: false, enabled: outcome == 'soak-on');
    }
    if (outcome == 'configure') return _configureAmp();
    if (outcome == 'power') return _reviewOutput();
    if (outcome == 'connect') await _connection();
    if (outcome == 'audition' && mounted) {
      if (amp.simulated) {
        amp.auditionSimulated(studio.app, globalEq: studio.globalEq);
      } else {
        final target = studio.midi.verifiedIdentity;
        final route = studio.midi.routeRevision;
        final tone = studio.app.values;
        final native = studio.app.rawValues;
        final accepted = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Audition the APP tone?'),
            content: const Text(
              'This changes the current sound and channel volume. Turn down Master first. No presets or power settings will be written.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Audition'),
              ),
            ],
          ),
        );
        if (!mounted || accepted != true) return;
        if (amp.connectionCheck != null && !await _afterConnectionCheck()) {
          return;
        }
        void checkRoute() {
          if (!mounted ||
              !studio.midi.allowsAudition ||
              !identical(target, studio.midi.verifiedIdentity) ||
              route != studio.midi.routeRevision ||
              !amp.canAudition) {
            throw StateError('AMP changed. Review the audition again.');
          }
        }

        // Audition skips the two power EQ controls in global mode. Never
        // decide that from a configuration cached before the confirmation.
        setState(() => _auditionPending = true);
        try {
          checkRoute();
          await amp.requestConfig();
          checkRoute();
          if (amp.error != null || amp.config?.compact != false) {
            throw StateError('Read full AMP settings before auditioning.');
          }
          await amp.audition(
            tone,
            delayCode: native[4],
            nativeLevels: {for (final id in nativeLevelFields) id: native[id]!},
          );
          if (amp.error != null) throw StateError(amp.error!);
        } finally {
          if (mounted) setState(() => _auditionPending = false);
        }
      }
      if (!studio.hardware) studio.switchMemory();
    }
  }

  Future<void> _transfer({bool compareOnly = false}) async {
    final amp = studio.amp;
    if (!amp.connected) {
      await _connection();
      return;
    }
    if (!amp.simulated) return _review(compareOnly: compareOnly);
    if (amp.reading) throw StateError('Wait for the current MIDI read.');
    await amp.requestBank();
    if (!mounted) return;
    if (amp.error != null) throw StateError(amp.error!);
    final dump = studio.transferData;
    final comparison = BankComparison.frames(
      amp.bankDump!,
      dump,
      target: studio.catalog.library.name,
    );
    if (compareOnly) return _showComparison(comparison);
    final diff = amp.compare(dump);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('${diff.length} of 128 slots differ'),
        scrollable: true,
        content: Text(
          [
            studio.catalog.library.name,
            if (diff.isNotEmpty) diff.map((n) => n + 1).join(', '),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => _showComparison(comparison),
            child: const Text('Review individual changes'),
          ),
          if (amp.simulated)
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Restore simulator'),
            ),
        ],
      ),
    );
    if (confirmed == true) {
      amp.restore(dump);
      if (amp.compare(dump).isNotEmpty) {
        throw StateError('Simulator readback mismatch.');
      }
      if (!studio.hardware) studio.switchMemory();
      _notice('Simulator restored and compared all 128 slots.');
    }
  }

  Future<void> _action(
    EditorAction action, {
    required bool displayedMute,
  }) async {
    if (_auditionPending || studio.amp.auditioning) return;
    switch (action) {
      case EditorAction.info:
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AmpGuide()),
        );
      case EditorAction.settings:
        await _settings();
      case EditorAction.library:
        await _library();
      case EditorAction.backup:
        await studio.backup();
        _notice('Backup saved to Library.');
      case EditorAction.memory:
        if (!studio.amp.connected) {
          await _connection();
          return;
        }
        if (!studio.hardware &&
            studio.storing &&
            !studio.amp.simulated &&
            !studio.midi.allowsStore) {
          _notice(
            'AMP writes are unavailable. Finish or cancel STORE in APP first.',
          );
          return;
        }
        studio.switchMemory();
      case EditorAction.transfer:
        await _transfer();
      case EditorAction.compareHold:
        await _transfer(compareOnly: true);
      case EditorAction.mute:
        if (!studio.hardware) {
          setState(() => studio.muted = !studio.muted);
          studio.edit(9, studio.muted ? 127 : 0);
          return;
        }
        final amp = studio.amp;
        if (amp.simulated) {
          studio.edit(9, amp.reportedMute == true ? 0 : 127);
          return;
        }
        if (!studio.midi.allowsMute || !amp.panelCurrent) {
          final issue = studio.midi.identityIssue;
          _notice(
            issue != null && studio.midi.canCheckIdentity
                ? 'AMP mute unavailable. $issue. Select Retry to check the amp.'
                : 'AMP mute unavailable. $_ampControlStatus',
          );
          return;
        }
        if (amp.connectionCheck != null && !await _afterConnectionCheck()) {
          return;
        }
        // Ignore overlapping taps while reading or applying the toggle.
        if (amp.busy || amp.storeArmed || studio.storing) return;
        final generation = amp.routeGeneration;
        await amp.requestConfig();
        if (!mounted || !studio.hardware || studio.storing) return;
        final current = amp.reportedMute;
        if (generation != amp.routeGeneration ||
            !studio.midi.allowsMute ||
            !amp.panelCurrent ||
            amp.error != null ||
            amp.config?.compact != false ||
            current == null ||
            current != amp.config?.globalMute) {
          throw StateError(
            amp.error ?? 'Read the current AMP mute setting again.',
          );
        }
        // The gesture requests the opposite of the displayed state. A fresh
        // read can satisfy it, never reverse it into an unintended unmute.
        final requested = !displayedMute;
        if (current == requested) {
          _notice(
            requested ? 'AMP is already muted.' : 'AMP is already unmuted.',
          );
          return;
        }
        return _command(
          amp.prepareMute(requested),
          requested ? 'MUTE' : 'UNMUTE',
          'Change amplifier output mute.',
        );
      case EditorAction.store:
        if (studio.hardware &&
            !studio.amp.simulated &&
            !studio.midi.allowsStore &&
            !studio.storing) {
          _notice(
            'AMP writes are unavailable. Select APP before editing a local preset.',
          );
          return;
        }
        studio.arm();
      case EditorAction.storeHold:
        if (studio.storing) {
          _notice('Choose a destination or tap STORE to cancel.');
          return;
        }
        if (!studio.slotKnown) {
          _notice(
            studio.midi.allowsStore
                ? 'AMP slot unknown. Tap STORE and choose a destination.'
                : 'AMP slot unknown. Preview a slot to compare its stored tone.',
          );
          return;
        }
        if (studio.previous != null) {
          final target = studio.slot;
          final mode = studio.comparing;
          final source = studio.previous;
          final direction = mode
              ? 'Restore previous backup to simulator'
              : 'Copy stored AMP tone to APP';
          if (mode && !studio.amp.simulated) {
            return _review(destination: target);
          }
          final ok = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: Text('$direction?'),
              content: Text(
                'Slot ${target + 1} differs from the last backup for this route. Verify the amplifier and memory before continuing.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: const Text('Continue'),
                ),
              ],
            ),
          );
          if (ok != true) return;
          if (target != studio.slot ||
              mode != studio.comparing ||
              source != studio.previous) {
            throw StateError('Selection changed. Compare again.');
          }
          await studio.resolveDrift();
          _notice('Slot ${target + 1} synchronized.');
          return;
        }
        await _store(studio.slot);
      case EditorAction.compare:
        studio.compare();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio,
    builder: (context, _) {
      final lib = studio.catalog.library;
      final amp = studio.amp;
      final hardware = studio.hardware;
      final titles = hardware ? _ampTitles() : null;
      final cfg = hardware ? amp.config : null;
      final muted = hardware ? amp.reportedMute == true : studio.muted;
      final locked = _auditionPending || amp.auditioning;
      final buffer = studio.buffer;
      final plan = locked || studio.storing || studio.comparing
          ? null
          : buffer.toneRevert;
      final awaitingPanel = hardware && !amp.simulated && !amp.hasStoreSource;
      final missingReply = awaitingPanel && !amp.reading && amp.error != null;
      return Scaffold(
        appBar: ConnectionBar(
          midi: studio.midi,
          amp: amp,
          finding: _findingAmp,
          onConnect: locked ? null : () => _guard(_connectAmp),
          onRetry: locked || amp.busy || amp.storeArmed || studio.storing
              ? null
              : () => _guard(studio.retryConnection),
        ),
        body: SafeArea(
          child: ExcludeFocus(
            excluding: locked,
            child: AbsorbPointer(
              absorbing: locked,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AmpEditor(
                      initialShowValues: widget.preferences?.showValues ?? true,
                      onShowValues: (enabled) {
                        final prefs = widget.preferences;
                        if (prefs != null) {
                          _guard(() => prefs.setShowValues(enabled));
                        }
                      },
                      revertPreview: plan?.preview,
                      redo: plan?.redo ?? false,
                      onRevert: plan == null
                          ? null
                          : () => _guard(() async {
                              if (hardware &&
                                  amp.connectionCheck != null &&
                                  !await _afterConnectionCheck()) {
                                return;
                              }
                              if (!identical(buffer, studio.buffer) ||
                                  studio.storing ||
                                  studio.comparing ||
                                  _auditionPending) {
                                return;
                              }
                              await buffer.revertTone(plan);
                            }),
                      values: studio.values,
                      delayMs: studio.delayMs,
                      delayRaw8: studio.rawValues[4],
                      rawValues: studio.rawValues,
                      onNativeLevel: buffer.canEditNativeLevels
                          ? (field, code) {
                              if (_auditionPending || amp.auditioning) return;
                              studio.editNativeLevel(field, code);
                            }
                          : null,
                      onDelayTime: buffer.canEditNativeDelay
                          ? (code) {
                              if (_auditionPending || amp.auditioning) return;
                              studio.editDelayTime(code);
                            }
                          : null,
                      onReviewPower: hardware && !amp.simulated
                          ? () => _guard(() => _reviewOutput())
                          : null,
                      onChange: (cc, raw) {
                        if (_auditionPending || amp.auditioning) return;
                        if (cc == 30 && hardware && !amp.simulated) {
                          _guard(() => _reviewOutput(power: raw));
                          return;
                        }
                        studio.edit(cc, raw);
                      },
                      slot: studio.slot,
                      slotKnown: studio.slotKnown,
                      panelSlotHint:
                          hardware && studio.midi.verifiedIdentity != null
                          ? amp.panelSlotHint
                          : null,
                      awaitingPanel: awaitingPanel,
                      names: titles == null
                          ? _names(lib)
                          : [for (final label in titles) label.name],
                      authors: titles == null
                          ? [for (final p in lib.presets) p.author ?? '']
                          : [for (final label in titles) label.credit],
                      onSelect: (n) => _guard(() async {
                        if (_auditionPending || amp.auditioning) return;
                        if (studio.storing) {
                          await _store(n);
                        } else if (hardware && !amp.simulated) {
                          await _selectPhysical(n);
                        } else {
                          studio.recall(n);
                        }
                      }),
                      libraryName: hardware
                          ? (amp.simulated
                                ? 'Simulator'
                                : amp.live
                                ? 'AMP • Live'
                                : amp.storeArmed
                                ? 'AMP • Store armed'
                                : awaitingPanel
                                ? missingReply
                                      ? 'AMP • Check MIDI'
                                      : 'AMP • Awaiting panel'
                                : !amp.hasPanel
                                ? 'AMP • Preview'
                                : 'AMP • Monitor')
                          : lib.name,
                      hardware: hardware,
                      onAction: (a) =>
                          _guard(() => _action(a, displayedMute: muted)),
                      editableName: hardware ? null : studio.preset.name ?? '',
                      onRename: hardware || studio.catalog.locked
                          ? null
                          : (s) => _guard(() => studio.rename(name: s)),
                      author: hardware ? '' : studio.preset.author ?? '',
                      onAuthor: hardware || studio.catalog.locked
                          ? null
                          : (s) => _guard(() => studio.rename(author: s)),
                      globalEq: studio.usesGlobalEq,
                      globalSoak: studio.usesGlobalSoak,
                      muted: muted,
                      comparing: studio.comparing,
                      storing: studio.storing,
                      connected: amp.connected,
                      changed: studio.changed,
                      speakerConnected: cfg?.speakerConnected,
                    ),
                  ),
                  // Keep every child positioned. Otherwise a thin progress
                  // bar becomes the Stack's only source of intrinsic height.
                  if (amp.foregroundReading || locked)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(
                        semanticsLabel: locked
                            ? _auditionPending
                                  ? 'Auditioning APP tone'
                                  : 'Updating AMP tone'
                            : 'Reading AMP',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
