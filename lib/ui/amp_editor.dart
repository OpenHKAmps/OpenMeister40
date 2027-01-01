import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../amp/parameters.dart'
    show
        delayCodeForMs,
        delayMsForCode,
        modulationRateControl,
        nativeLevelFields;
import '../amp/tap_tempo.dart';
import 'amp_control.dart';
import 'amp_display.dart';
import 'amp_hardware.dart';
import 'amp_help.dart';
import 'amp_faceplate.dart';
import 'preset_menu.dart';

enum _PickerMode { select, compare }

enum EditorAction {
  info,
  library,
  backup,
  transfer,
  memory,
  settings,
  mute,
  store,
  compare,
  compareHold,
  storeHold,
}

/// The faceplate is a controlled widget. No transport, persistence or write
/// authorization lives here. Slots and MIDI values are zero-based.
class AmpEditor extends StatefulWidget {
  const AmpEditor({
    super.key,
    required this.values,
    required this.onChange,
    this.onDelayTime,
    this.onNativeLevel,
    required this.slot,
    this.initialShowValues = true,
    this.onShowValues,
    this.createTapClock = Stopwatch.new,
    this.slotKnown = true,
    this.panelSlotHint,
    this.comparisonSlot,
    this.onCompareSlot,
    this.awaitingPanel = false,
    required this.names,
    required this.onSelect,
    this.onPanelSelect,
    required this.libraryName,
    required this.hardware,
    required this.onAction,
    this.onRename,
    this.editableName,
    this.author = '',
    this.authors = const [],
    this.onAuthor,
    this.globalEq = false,
    this.globalSoak = false,
    this.muted = false,
    this.comparing = false,
    this.storing = false,
    this.revertPreview,
    this.redo = false,
    this.onRevert,
    this.onReviewPower,
    this.connected = false,
    this.changed = const {},
    this.speakerConnected,
    this.delayMs,
    this.delayRaw8,
    this.rawValues,
    this.faceplate = const AmpFaceplate(),
  });

  final bool initialShowValues;
  final ValueChanged<bool>? onShowValues;

  /// Use monotonic time between taps, even when the editor renders no frames.
  /// Tests can supply the widget binding's virtual stopwatch.
  final Stopwatch Function() createTapClock;
  final AmpFaceplate faceplate;
  final Map<int, int> values;
  final void Function(int, int) onChange;

  /// Receives the native 0–255 Delay Time code. CC-only hosts omit this.
  final ValueChanged<int>? onDelayTime;

  /// Receives exact 0–255 codes for [nativeLevelFields]. Without a native
  /// value for the field, the dial still adjusts via [onChange].
  final void Function(int field, int code)? onNativeLevel;
  final int slot;

  /// A fresh edit-buffer report identifies a tone but no stored preset.
  final bool slotKnown;

  /// Provisional zero-based address. This can anchor a deliberate step or
  /// letter press. It never authorizes a Store hold or confirms the slot.
  final int? panelSlotHint;

  /// Temporary comparison reference. It never selects a Store destination.
  final int? comparisonSlot;

  /// When the amp gives no usable address, let the user pick a reference
  /// without invoking the normal preview, recall or Store callbacks.
  final ValueChanged<int>? onCompareSlot;

  /// No current hardware report or explicit stored preview is available.
  /// Cached values must not appear to describe the sounding tone.
  final bool awaitingPanel;
  final List<String> names, authors;

  /// The preset list and explicit Store destinations use this callback.
  final ValueChanged<int> onSelect;

  /// A PRESET step or A–D press outside Store can recall a hardware preset
  /// directly. Hosts without a separate panel action use [onSelect].
  final ValueChanged<int>? onPanelSelect;
  final String libraryName, author;
  final bool hardware,
      globalEq,
      globalSoak,
      muted,
      comparing,
      storing,
      connected;
  final ValueChanged<EditorAction> onAction;

  /// Summarizes the effect of the next tap, including the physical destination.
  final String? revertPreview;
  final bool redo;

  /// Null when the current draft cannot safely be reverted or redone.
  final VoidCallback? onRevert;

  /// Tap the physical output selector to choose a level. Dragging is disabled.
  /// Individual wattage labels apply their exact target directly.
  final VoidCallback? onReviewPower;

  /// Actual APP title, including an empty string when the LCD uses a
  /// placeholder. Defaults to the displayed title when omitted.
  final String? editableName;

  /// Omit either callback to make that display read-only. AMP names and
  /// authors are always read-only. Tapping either LCD still opens the list.
  final ValueChanged<String>? onRename;
  final ValueChanged<String>? onAuthor;
  final Set<int> changed;
  final bool? speakerConnected;

  /// Original preset or SysEx time. A seven-bit CC projection may lose a
  /// few milliseconds, which can also change the displayed integer tempo.
  final int? delayMs;

  /// Native eight-bit SysEx values preserve percentage and tempo precision.
  /// Native parameter 12 packs the modulation rate into its lower six bits.
  final int? delayRaw8;
  final Map<int, int>? rawValues;

  @override
  State<AmpEditor> createState() => _AmpEditorState();
}

class _AmpEditorState extends State<AmpEditor> {
  AmpFaceplate get _panel => widget.faceplate;
  Color get _blue => _panel.ink;
  Color get _rule => _panel.rule;
  bool get _waiting => widget.hardware && widget.awaitingPanel;
  bool get _slotKnown => widget.slotKnown && !_waiting;
  int? get _hint =>
      widget.hardware &&
          !_waiting &&
          !_slotKnown &&
          (!widget.storing || widget.onPanelSelect != null)
      ? widget.panelSlotHint
      : null;

  // The reported address is useful for navigation even before a bank read.
  // Keep a missing position unknown rather than defaulting to bank 1.
  int? get _navigationSlot => _slotKnown
      ? widget.slot
      : widget.onPanelSelect != null
      ? _hint
      : null;

  // BANK stages a letter without recalling a sound. STORE stages PRESET
  // changes too. Keep the upper LCD and all controls on the active tone.
  int? _pendingSlot;
  int? get _indicatorSlot => _pendingSlot ?? (_slotKnown ? widget.slot : _hint);
  int get _displaySlot => _pendingSlot ?? _navigationSlot ?? widget.slot;

  @override
  void didUpdateWidget(AmpEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The AMP title also changes when entering or leaving Live. A tap on a
    // different tone or in Monitor must never start a Live tempo edit.
    final targetChanged =
        oldWidget.slot != widget.slot ||
        oldWidget.slotKnown != widget.slotKnown ||
        oldWidget.awaitingPanel != widget.awaitingPanel ||
        oldWidget.hardware != widget.hardware ||
        oldWidget.libraryName != widget.libraryName;
    if (_pickerMode == _PickerMode.compare &&
        (targetChanged || widget.onCompareSlot == null || widget.storing)) {
      _pickerMode = null;
    }
    if (targetChanged ||
        oldWidget.storing != widget.storing ||
        oldWidget.connected != widget.connected ||
        oldWidget.panelSlotHint != widget.panelSlotHint) {
      _pendingSlot = null;
    }
    if (targetChanged ||
        oldWidget.panelSlotHint != widget.panelSlotHint ||
        oldWidget.connected != widget.connected ||
        oldWidget.comparing != widget.comparing ||
        oldWidget.storing != widget.storing) {
      _tempoHistory.reset();
      // Do not carry the first tap or a pending drag into another tone or
      // from Monitor into Live. Cancel the old dial gesture recognizers.
      _toneGeneration++;
      _drag.clear();
    }
  }

  void _browse() => setState(() => _pickerMode = _PickerMode.select);

  void _compare() {
    if (widget.comparing || widget.onCompareSlot == null) {
      _act(EditorAction.compare);
    } else {
      setState(() => _pickerMode = _PickerMode.compare);
    }
  }

  void _closeMenu() => setState(() => _pickerMode = null);

  void _step(int delta, {required bool bank}) {
    if (_navigationSlot == null) return _browse();
    if (widget.names.isEmpty) return;
    final next = (_displaySlot + delta * (bank ? 4 : 1)) % widget.names.length;
    if (bank || widget.storing) {
      setState(() => _pendingSlot = next == _navigationSlot ? null : next);
    } else {
      _choose(next, fromPanel: true);
    }
  }

  late bool _show = widget.initialShowValues;
  _PickerMode? _pickerMode;
  bool get _menu => _pickerMode != null;
  bool _info = false;
  late final _tapClock = widget.createTapClock()..start();
  final _tempoHistory = TapTempo();
  int _toneGeneration = 0;
  final _drag = <int, double>{};

  int _raw(int cc) => widget.values[cc] ?? _panel.controls[cc]!.initial;
  int? get _delayCode => widget.delayRaw8 ?? widget.rawValues?[4];
  bool _nativeDelay(int cc) =>
      cc == 4 && _delayCode != null && widget.onDelayTime != null;

  int? _nativeLevelCode(int cc) {
    if (widget.onNativeLevel == null || !nativeLevelFields.contains(cc)) {
      return null;
    }
    return widget.rawValues?[cc];
  }

  int _index(int cc) {
    if (_nativeDelay(cc)) return _delayCode!;
    if (_nativeLevelCode(cc) case final code?) return code;
    if (cc == 26) {
      final packed = widget.rawValues?[12];
      return packed == null ? _raw(26) >> 1 : packed & 63;
    }
    return _panel.controls[cc]!.indexFor(_raw(cc));
  }

  int _maximum(int cc) {
    if (_nativeDelay(cc) || _nativeLevelCode(cc) != null) return 255;
    if (cc == 26) return 63;
    final choices = _panel.controls[cc]!.choices;
    return choices.isEmpty ? 127 : choices.length - 1;
  }

  // Compute BPM before rounding to whole milliseconds. In particular, the
  // published 510 BPM tone (code 13) rounds to 118 ms but 60000 / 118 ≈ 508.
  double get _delayTime {
    final code = _delayCode;
    if (code != null) return delayMsForCode(code);
    return ((widget.delayMs ?? 0) > 0
            ? widget.delayMs!
            : _panel.delayTime(_raw(4)))
        .toDouble();
  }

  int get _bpm => (60000 / _delayTime).round();

  double _dialPosition(int cc) {
    final native = widget.rawValues;
    if (cc == 26) return _index(cc) / 63;
    if (cc == 4) return _panel.delayPosition(_delayTime);
    final code = native?[cc];
    return code == null ? _raw(cc) / 127 : code / 255;
  }

  void _act(EditorAction action) => widget.onAction(action);

  // Compare displays the stored tone. A callback captured before entering
  // Compare must not reach the draft, even after the user exits Compare.
  bool get _editableTone => mounted && !_waiting && !widget.comparing;

  VoidCallback? _toneAction(VoidCallback? action) {
    if (!_editableTone || action == null) return null;
    final generation = _toneGeneration;
    return () {
      if (_editableTone && generation == _toneGeneration) action();
    };
  }

  ValueChanged<T>? _toneAdjustment<T>(ValueChanged<T> adjust) {
    if (!_editableTone) return null;
    final generation = _toneGeneration;
    return (value) {
      if (_editableTone && generation == _toneGeneration) adjust(value);
    };
  }

  void _set(int cc, int index) {
    if (!_editableTone) return;
    final def = _panel.controls[cc]!;
    final next = index.clamp(0, _maximum(cc));
    if (_index(cc) == next) return;
    if (_nativeDelay(cc)) {
      widget.onDelayTime!(next);
      return;
    }
    if (_nativeLevelCode(cc) != null) {
      widget.onNativeLevel!(cc, next);
      return;
    }
    final raw = switch (cc) {
      12 => _panel.selectModulation(next, modulationRateControl(_index(26))),
      26 => modulationRateControl(next),
      _ => def.rawFor(next),
    };
    widget.onChange(cc, raw);
  }

  void _turn(int cc, double pixels) {
    final discrete = _panel.controls[cc]!.choices.isNotEmpty;
    final max = _maximum(cc);
    // Keep the drag distance constant across six-, seven- and eight-bit dials.
    final pixelsPerStep = discrete ? 32 : 1.35 * 127 / max;
    final value = (_drag[cc] ?? _index(cc).toDouble()) + pixels / pixelsPerStep;
    _drag[cc] = value.clamp(0.0, max.toDouble());
    _set(cc, value.round());
  }

  void _setDelayMs(double ms) => _set(
    4,
    _nativeDelay(4) ? delayCodeForMs(ms) : _panel.delayValue(ms.round()),
  );

  void _tapTempo() {
    final delay = _tempoHistory.tapMilliseconds(_tapClock.elapsed);
    if (delay != null) _setDelayMs(delay);
  }

  Future<void> _edit(
    String title,
    String initial,
    ValueChanged<String> save, {
    bool tempo = false,
  }) async {
    final generation = _toneGeneration;
    final slot = widget.slot;
    final memory = widget.hardware;
    final library = widget.libraryName;
    final result = await showDialog<String>(
      context: context,
      builder: (context) =>
          _Input(title: title, initial: initial, tempo: tempo),
    );
    if (_editableTone &&
        generation == _toneGeneration &&
        widget.slot == slot &&
        widget.hardware == memory &&
        widget.libraryName == library &&
        result != null) {
      save(result);
    }
  }

  void _choose(int slot, {bool fromPanel = false}) {
    if (slot >= 0 && slot < widget.names.length) {
      _tempoHistory.reset();
      setState(() {
        _pickerMode = null;
        if (!widget.storing) _pendingSlot = null;
      });
      final select = fromPanel && !widget.storing
          ? widget.onPanelSelect ?? widget.onSelect
          : widget.onSelect;
      select(slot);
    }
  }

  String _author(int slot) => widget.authors.length > slot
      ? widget.authors[slot]
      : slot == widget.slot
      ? widget.author
      : '';

  ValueChanged<String>? _metadataEditor(bool author) {
    if (widget.hardware || !_slotKnown || !_editableTone) return null;
    return author ? widget.onAuthor : widget.onRename;
  }

  Widget _name(bool author) {
    if (widget.comparisonSlot case final slot?) {
      final text = author
          ? 'STORED PRESET ${slot + 1}'
          : 'COMPARE ${slot ~/ 4 + 1}${"ABCD"[slot % 4]}';
      return AmpControl(
        label: author ? 'Comparison preset' : 'Comparison bank',
        value: text,
        onTap: _browse,
        child: AmpDisplay(text, grain: _panel.grainyDisplay),
      );
    }
    if (!_slotKnown) {
      final hint = _hint;
      final text = author
          ? hint == null
                ? 'SLOT UNKNOWN'
                : 'AMP ${hint ~/ 4 + 1}${'ABCD'[hint % 4]}'
          : _waiting
          ? 'AWAITING PANEL'
          : 'CURRENT TONE';
      return AmpControl(
        label: author ? 'Preset slot' : 'Preset name',
        value: text,
        onTap: _browse,
        child: AmpDisplay(text, grain: _panel.grainyDisplay),
      );
    }
    final name = author ? _author(widget.slot) : widget.names[widget.slot];
    final label = author ? 'Author' : 'Preset name';
    return AmpControl(
      key: ValueKey((widget.slot, widget.hardware, widget.libraryName, author)),
      label: label,
      value: name,
      onTap: _browse,
      onHold: _metadataEditor(author) == null
          ? null
          : _toneAction(
              () => _edit(
                label,
                author ? name : widget.editableName ?? name,
                // A library can become read-only while the dialog is open.
                (text) => _metadataEditor(author)?.call(text),
              ),
            ),
      child: AmpDisplay(
        name,
        number: author ? null : widget.slot + 1,
        grain: _panel.grainyDisplay,
        marker: !author && _panel.showChangeMarker && widget.changed.isNotEmpty,
      ),
    );
  }

  // A dim neutral cap carries no stale angle, readout or keyboard action.
  Widget _unavailable(String label, HardwareStyle style, double size) =>
      Semantics(
        label: label,
        value: 'Awaiting panel',
        enabled: false,
        child: Opacity(opacity: .32, child: _cap(style, size)),
      );

  // Adjacent codes can share a whole-number LCD reading, including 0 and 1.
  // Describe every step distinctly without widening the faceplate readout.
  String _levelDescription(int code) =>
      '${(code * 100 / 255).toStringAsFixed(1)}%, $code of 255';

  Widget _dial(int cc, String caption) {
    final def = _panel.controls[cc]!;
    final raw = _index(cc);
    final nativeLevel = _nativeLevelCode(cc) != null;
    final position = _dialPosition(cc);
    final number = cc == 4 ? _delayTime.round() : (position * 100).round();
    return Column(
      key: ValueKey((cc, _toneGeneration)),
      children: [
        _label(caption),
        const SizedBox(height: 6),
        if (_waiting)
          _unavailable(def.label, HardwareStyle.dial, 90)
        else
          AmpControl(
            key: ValueKey('cc-$cc'),
            label: def.label,
            value: nativeLevel
                ? _levelDescription(raw)
                : cc == 4
                ? '$number ms'
                : '$number%',
            stepDescription: widget.comparing
                ? null
                : (delta) {
                    final amount = (raw + delta).clamp(0, _maximum(cc));
                    if (nativeLevel) return _levelDescription(amount);
                    if (_nativeDelay(cc)) {
                      return '${delayMsForCode(amount).round()} ms';
                    }
                    return cc == 4
                        ? def.display(amount)
                        : '${(amount * 100 / _maximum(cc)).round()}%';
                  },
            onDrag: _toneAdjustment<double>((delta) => _turn(cc, delta)),
            onDragEnd: _toneAction(() => _drag.remove(cc)),
            onAdjust: _toneAdjustment<int>((delta) => _set(cc, raw + delta)),
            onReset: _toneAction(() => _set(cc, 0)),
            child: SizedBox.square(
              dimension: 90,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  _cap(
                    HardwareStyle.dial,
                    90,
                    angle: (position - .5) * math.pi * 1.5,
                    global: widget.globalEq && (cc == 24 || cc == 25),
                    changed: widget.comparing && widget.changed.contains(cc),
                  ),
                  if (_show)
                    Positioned(
                      left: 23,
                      top: 30,
                      width: 42,
                      height: 32,
                      child: SegmentText('$number', color: Colors.black),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _selector(int cc, List<String> labels) {
    final power = cc == 30;
    final review = power ? widget.onReviewPower : null;
    final memory = cc == 0;
    final choices = power ? 4 : labels.length;
    final index = memory
        ? (widget.hardware ? 0 : 1)
        : _index(cc) - (power ? 1 : 0);
    final unavailable = !memory && _waiting;
    final available =
        !unavailable && (!power || widget.speakerConnected != false);
    final ValueChanged<int>? adjust = memory
        ? (step) {
            if ((index + step).clamp(0, 1) != index) _act(EditorAction.memory);
          }
        : available
        ? _toneAdjustment<int>((step) => _set(cc, _index(cc) + step))
        : null;
    final canDrag = !memory && adjust != null && review == null;

    // Each label and lamp is also a direct target. Keep the selector's
    // center available for stepping and dragging between adjacent choices.
    Widget target(int choice, Widget child) {
      if (adjust == null) return child;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () => adjust(choice - index),
          child: child,
        ),
      );
    }

    final label = memory ? 'Memory selector' : _panel.controls[cc]!.label;
    final value = memory
        ? labels[index]
        : review != null && index < 0
        ? 'Speaker Off'
        : _panel.controls[cc]!.display(_raw(cc));
    return Opacity(
      opacity: available ? 1 : .48,
      child: Stack(
        children: [
          for (var i = 0; i < choices; i++) ...[
            _center(
              75 +
                  (i / (choices - 1) - .5) * (memory ? 88 : 108) +
                  (cc == 31 && i == 1 ? -5 : 0),
              memory ? 8 : (i == 0 || i == choices - 1 ? 21 : 6),
              45,
              14,
              target(i, _label(labels[i])),
            ),
            _center(
              75 + (i / (choices - 1) - .5) * 88,
              memory ? 24 : (i == 0 || i == choices - 1 ? 36 : 21),
              14,
              14,
              target(i, _led(!unavailable && index == i)),
            ),
          ],
          _center(
            75,
            memory ? 70 : 82,
            92,
            92,
            unavailable
                ? _unavailable(label, HardwareStyle.selector, 92)
                : AmpControl(
                    key: ValueKey(memory ? 'memory' : 'cc-$cc'),
                    label: label,
                    value: value,
                    stepDescription: adjust == null || review != null
                        ? null
                        : (delta) {
                            final options = memory
                                ? labels
                                : _panel.controls[cc]!.choices;
                            final current = memory ? index : _index(cc);
                            return options[(current + delta).clamp(
                              0,
                              options.length - 1,
                            )];
                          },
                    onTap: adjust == null
                        ? null
                        : memory
                        ? () => _act(EditorAction.memory)
                        : _toneAction(
                            review ??
                                () => _set(
                                  cc,
                                  (_index(cc) + 1) %
                                      _panel.controls[cc]!.choices.length,
                                ),
                          ),
                    onAdjust: review == null ? adjust : null,
                    onDrag: canDrag
                        ? _toneAdjustment<double>((pixels) => _turn(cc, pixels))
                        : null,
                    onDragEnd: canDrag
                        ? _toneAction(() => _drag.remove(cc))
                        : null,
                    child: _cap(
                      HardwareStyle.selector,
                      92,
                      // Approximate stripe slant in the historical factory images.
                      angle: (index / (choices - 1) - .5) * math.pi / 2 + .042,
                      global:
                          power &&
                          _panel.supportsGlobalSoak &&
                          widget.globalSoak,
                      changed: widget.comparing && widget.changed.contains(cc),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _toggle(int cc, String label, {bool above = false}) => _button(
    label,
    _toneAction(() => _set(cc, 1 - _index(cc))),
    available: !_waiting,
    active: _index(cc) == 1,
    above: above,
    changed: widget.comparing && widget.changed.contains(cc),
  );

  Widget _button(
    String label,
    VoidCallback? onTap, {
    bool above = false,
    bool available = true,
    bool? active,
    bool changed = false,
    VoidCallback? onHold,
    String? description,
  }) {
    final cap = _cap(
      HardwareStyle.switchCap,
      32,
      active: available && active == true,
      changed: available && changed,
    );
    return AmpControl(
      key: onHold == null
          ? null
          : ValueKey((
              widget.slot,
              _slotKnown,
              widget.hardware,
              widget.libraryName,
              label,
            )),
      label: description ?? label.replaceAll('\n', ' '),
      value: !available
          ? 'Awaiting panel'
          : active == null
          ? null
          : active
          ? 'On'
          : 'Off',
      onTap: available ? onTap : null,
      onHold: onHold,
      child: above
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [_label(label), const SizedBox(height: 9), cap],
            )
          : Row(
              children: [
                cap,
                if (label.isNotEmpty) ...[
                  SizedBox(width: label.contains('\n') ? 10 : 5),
                  Expanded(
                    child: Transform.translate(
                      offset: Offset(0, label.contains('\n') ? 0 : 2),
                      child: _label(label, left: true),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _tempo() => _waiting
      ? AmpDisplay('--', grain: _panel.grainyDisplay)
      : AmpControl(
          label: 'Beats per minute',
          value: '$_bpm',
          onTap: _toneAction(
            () => _edit('Beats per minute', '$_bpm', (text) {
              _setDelayMs(60000 / int.parse(text));
            }, tempo: true),
          ),
          child: AmpDisplay('$_bpm', grain: _panel.grainyDisplay),
        );

  Widget _navbar() => ColoredBox(
    color: const Color(0xff141414),
    child: Row(
      children: [
        SizedBox(
          width: 85,
          child: TextButton(
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 20),
            ),
            onPressed: () => setState(() => _info = !_info),
            child: Text('Info', style: TextStyle(color: _blue, fontSize: 17)),
          ),
        ),
        Expanded(
          child: Text(
            widget.libraryName,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 17,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        SizedBox(
          width: 85,
          child: TextButton(
            onPressed: () => _act(EditorAction.library),
            child: Text(
              'Library',
              style: TextStyle(color: _blue, fontSize: 17),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _backup() =>
      _button('BACKUP\nSELECTED\nMEMORY', () => _act(EditorAction.backup));
  Widget _transfer() => _button(
    'TRANSFER\nAPP MEMORY\nTO AMP',
    () => _act(EditorAction.transfer),
  );

  Widget _options() => Column(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      SizedBox(
        height: 46,
        child: _button('SHOW VALUES', () {
          setState(() => _show = !_show);
          widget.onShowValues?.call(_show);
        }, active: _show),
      ),
      SizedBox(
        height: 46,
        child: _button('GLOBAL SETTINGS', () => _act(EditorAction.settings)),
      ),
      SizedBox(
        height: 46,
        child: _button(
          'GLOBAL MUTE',
          () => _act(EditorAction.mute),
          available: !_waiting,
          active: widget.muted,
        ),
      ),
    ],
  );

  Widget _revert() {
    final tap = widget.storing ? null : _toneAction(widget.onRevert);
    final label = widget.redo ? 'REDO' : 'REVERT';
    final preview = widget.revertPreview ?? 'No changes available to revert';
    // A changed target cancels any press that started on the previous tone.
    return Tooltip(
      key: ValueKey((
        label,
        widget.hardware,
        widget.slot,
        preview,
        tap != null,
      )),
      // The full set of controls can exceed a phone's landscape height.
      // Scrolling the preview must not dismiss it or scroll the faceplate.
      richMessage: WidgetSpan(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 360,
            maxHeight: MediaQuery.sizeOf(context).height * .6,
          ),
          child: SingleChildScrollView(
            primary: false,
            child: Text(preview, textAlign: TextAlign.left),
          ),
        ),
      ),
      excludeFromSemantics: true,
      showOnFocus: true,
      enableTapToDismiss: false,
      ignorePointer: false,
      preferBelow: false,
      waitDuration: const Duration(milliseconds: 350),
      showDuration: const Duration(seconds: 8),
      child: Semantics(
        tooltip: preview,
        enabled: tap != null,
        child: _button(label, tap, active: tap != null),
      ),
    );
  }

  static const _pedalCenters = <double>[44, 133, 218.5, 306.5];

  Widget _footswitches() => Stack(
    children: [
      for (var i = 0; i < 4; i++) ...[
        _center(
          _pedalCenters[i],
          9,
          16,
          16,
          _pendingSlot != null && i == _indicatorSlot?.remainder(4)
              ? const _PendingPedalLight()
              : _led(i == _indicatorSlot?.remainder(4)),
        ),
        _center(
          _pedalCenters[i],
          58,
          60,
          60,
          AmpControl(
            label: 'Preset ${'ABCD'[i]}',
            value: i != _indicatorSlot?.remainder(4)
                ? null
                : _pendingSlot != null
                ? 'Pending, bank ${_displaySlot ~/ 4 + 1}'
                : _slotKnown
                ? 'Selected'
                : 'Reported by amp',
            onTap: _navigationSlot != null
                ? () => _choose(_displaySlot ~/ 4 * 4 + i, fromPanel: true)
                : _browse,
            child: _cap(HardwareStyle.footswitch, 60),
          ),
        ),
        _center(_pedalCenters[i], 100, 20, 20, _label('ABCD'[i], size: 16)),
      ],
      _at(
        70,
        106,
        88,
        44,
        _button(
          'STORE',
          widget.comparisonSlot == null ? () => _act(EditorAction.store) : null,
          active: widget.storing,
          // Keep the recognizer and Shift+Enter binding while armed. A
          // consumed hold must neither store the old slot nor cancel by tap.
          onHold: widget.comparisonSlot != null
              ? null
              : () {
                  // A blinking bank is a preview. Never overwrite the still-active
                  // slot while the lower display is pointing at another destination.
                  if (!widget.storing && _pendingSlot == null) {
                    _act(EditorAction.storeHold);
                  }
                },
        ),
      ),
      _at(158, 106, 89, 44, _revert()),
      _at(
        247,
        106,
        100,
        44,
        _button(
          'COMPARE',
          _compare,
          active: !_waiting && widget.comparing,
          changed: !_waiting && widget.changed.isNotEmpty,
          onHold: () => _act(EditorAction.compareHold),
        ),
      ),
    ],
  );

  Widget _stepper(bool bank) {
    final label = bank ? 'BANK' : 'PRESET';
    final amount = bank ? 4 : 1;
    final hint = _hint;
    final provisional = hint == null ? '--' : '${hint ~/ amount + 1}';
    return Stack(
      children: [
        _at(50, 0, 100, 14, _label(label)),
        _at(
          50,
          15,
          100,
          38,
          !_slotKnown && _pendingSlot == null
              ? AmpControl(
                  label: 'Choose preset',
                  value: hint == null
                      ? null
                      : 'Amp reported $label $provisional',
                  onTap: _browse,
                  child: AmpDisplay(provisional, grain: _panel.grainyDisplay),
                )
              : !bank && widget.storing
              ? AmpControl(
                  label: 'Store to preset ${_displaySlot + 1}',
                  onTap: () => _choose(_displaySlot),
                  child: AmpDisplay(
                    '${_displaySlot + 1}',
                    grain: _panel.grainyDisplay,
                  ),
                )
              : AmpDisplay(
                  '${_displaySlot ~/ amount + 1}',
                  grain: _panel.grainyDisplay,
                ),
        ),
        for (final delta in [-1, 1])
          _center(
            100 + 77.0 * delta,
            26,
            46,
            55,
            _button(
              delta < 0 ? 'DOWN' : 'UP',
              () => _step(delta, bank: bank),
              above: true,
              description: '$label ${delta < 0 ? 'DOWN' : 'UP'}',
            ),
          ),
      ],
    );
  }

  Widget _power() => Stack(
    children: [
      _at(
        56,
        3,
        150,
        130,
        _selector(30, _panel.controls[30]!.choices.sublist(1)),
      ),
      if (!_waiting &&
          (_panel.showJackAtRest || widget.speakerConnected == false))
        _at(
          0,
          9,
          64,
          28,
          CustomPaint(
            painter: SpeakerSymbol(
              widget.speakerConnected == false ? Colors.red : _blue,
              jack: true,
            ),
          ),
        ),
      _at(22, 38, 24, 28, CustomPaint(painter: SpeakerSymbol(_blue))),
      _center(
        32,
        94,
        32,
        44,
        _button(
          '',
          _toneAction(() {
            if (widget.onReviewPower != null) {
              if (_index(30) == 0) {
                widget.onReviewPower!();
              } else {
                _set(30, 0);
              }
            } else if (widget.speakerConnected != false) {
              _set(30, _index(30) == 0 ? 1 : 0);
            }
          }),
          available: !_waiting,
          active: _index(30) == 0,
          changed: widget.comparing && widget.changed.contains(30),
          description: 'Speaker off',
        ),
      ),
    ],
  );

  // Positions use a 1024-point landscape faceplate. The system status bar is
  // supplied by the host, leaving 748 points for controls and navigation.
  Widget _desktop() => SizedBox(
    width: 1024,
    height: 748,
    child: _layers(
      Stack(
        children: [
          _line(13, 60, 162),
          if (_panel.bottomRules) _line(13, 192, 162),
          _at(26, 66, 144, 58, _backup()),
          _at(26, 126, 144, 58, _transfer()),
          _at(187, 54, 651, 65, _name(false)),
          _at(187, 129, 651, 65, _name(true)),
          _section(851, 59, 161, 'MEMORY SELECTOR'),
          if (_panel.bottomRules) _line(851, 190, 50),
          if (_panel.bottomRules) _line(973, 190, 39),
          _at(864, 76, 150, 117, _selector(0, const ['AMP', 'APP'])),
          _at(26, 215, 115, 44, _toggle(54, 'REVERB')),
          _at(199, 215, 80, 44, _toggle(53, 'DELAY')),
          _line(274, 238, 178),
          _at(454, 231, 26, 14, _label('BPM')),
          _at(487, 218, 101, 38, _tempo()),
          _at(624, 215, 110, 44, _toggle(52, 'MODULATION')),
          _line(734, 238, 278),
          _at(24.5, 257, 90, 114, _dial(29, 'LEVEL')),
          _at(120, 291.5, 72, 58, _toggle(55, 'FX LOOP', above: true)),
          _at(198, 257, 90, 114, _dial(28, 'LEVEL')),
          _at(300, 257, 90, 114, _dial(27, 'FEEDBACK')),
          _at(397.5, 257, 90, 114, _dial(4, 'TIME')),
          _at(
            495,
            291.5,
            80,
            58,
            _button(
              'TAP TEMPO',
              _toneAction(_tapTempo),
              above: true,
              available: !_waiting,
            ),
          ),
          _at(622.5, 257, 90, 114, _dial(26, 'RATE')),
          _at(723.5, 257, 90, 114, _dial(1, 'INTENSITY')),
          _at(
            864,
            252,
            150,
            130,
            _selector(12, const ['CH', 'FL', 'PH', 'TREM']),
          ),
          _section(13, 401, 200, 'POWER AMP EQ'),
          _section(300, 401, 287, 'PREAMP EQ'),
          _section(625, 401, 387, 'CHANNEL', center: 93),
          _at(24.5, 419, 90, 114, _dial(25, 'PRESENCE')),
          _at(124.5, 419, 90, 114, _dial(24, 'RESONANCE')),
          _at(216, 451.5, 80, 58, _toggle(63, 'NOISE GATE', above: true)),
          _at(300, 419, 90, 114, _dial(23, 'TREBLE')),
          _at(397.5, 419, 90, 114, _dial(22, 'MID')),
          _at(498.5, 419, 90, 114, _dial(21, 'BASS')),
          _at(622.5, 419, 90, 114, _dial(57, 'VOLUME')),
          _at(724.5, 419, 90, 114, _dial(56, 'GAIN')),
          _at(816, 451.5, 60, 58, _toggle(64, 'BOOST', above: true)),
          _at(
            864,
            414,
            150,
            130,
            _selector(31, const ['CLEAN', 'CRUNCH', 'LEAD', 'ULTRA']),
          ),
          _line(13, 561, 999),
          _at(210, 581, 1, 153, ColoredBox(color: _rule)),
          _at(805, 581, 1, 153, ColoredBox(color: _rule)),
          _at(26, 579, 177, 146, _options()),
          _at(226, 574, 352, 151, _footswitches()),
          _at(587, 600, 200, 55, _stepper(true)),
          _at(587, 669, 200, 55, _stepper(false)),
          _at(808, 587, 206, 140, _power()),
        ],
      ),
    ),
  );

  // Keep the scroll position and draft widgets mounted, but prevent hidden
  // controls from receiving input through focus traversal or accessibility.
  Widget _layers(Widget controls, {bool compact = false}) => Stack(
    children: [
      Positioned.fill(
        top: compact ? 45 : 0,
        child: ExcludeFocus(
          excluding: _info || _menu,
          child: ExcludeSemantics(
            excluding: _info || _menu,
            child: AbsorbPointer(absorbing: _info || _menu, child: controls),
          ),
        ),
      ),
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: 45,
        child: ExcludeFocus(
          excluding: _menu,
          child: ExcludeSemantics(excluding: _menu, child: _navbar()),
        ),
      ),
      if (_menu) ...[
        Positioned.fill(child: ModalBarrier(onDismiss: _closeMenu)),
        if (compact)
          Positioned(top: 55, left: 8, right: 8, bottom: 16, child: _picker())
        else
          _at(188, 201, 648, 535, _picker()),
      ],
      if (_info)
        Positioned.fill(
          top: 45,
          child: Focus(
            autofocus: true,
            skipTraversal: true,
            child: _help(compact: compact),
          ),
        ),
    ],
  );

  Widget _picker() {
    final forComparison = _pickerMode == _PickerMode.compare;
    final menu = PresetMenu(
      names: List.generate(widget.names.length, (i) {
        final author = _author(i);
        final name = widget.names[i];
        return author.isEmpty ? name : '$name - $author';
      }),
      slot: _pendingSlot ?? (_slotKnown ? widget.slot : null),
      onSelect: forComparison
          ? (slot) {
              // If the connection changed while the picker was open, drop
              // the choice. Never fall back to the ordinary slot action.
              if (_pickerMode != _PickerMode.compare) return;
              _closeMenu();
              widget.onCompareSlot?.call(slot);
            }
          : _choose,
    );
    if (!forComparison) return menu;
    return Column(
      children: [
        Material(
          color: const Color(0xff18191d),
          child: Row(
            children: [
              const SizedBox(width: 16),
              const Expanded(
                child: Text(
                  'Choose a preset to compare',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
              IconButton(
                tooltip: 'Cancel comparison',
                onPressed: _closeMenu,
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ],
          ),
        ),
        Expanded(child: menu),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black,
    child: DecoratedBox(
      decoration: BoxDecoration(gradient: _panel.background),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            final wide = bounds.maxWidth >= 740 && bounds.maxHeight >= 510;
            return CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    setState(() {
                      if (!_info && !widget.storing) {
                        _pendingSlot = null;
                      }
                      _pickerMode = null;
                      _info = false;
                    }),
              },
              child: Focus(
                skipTraversal: true,
                autofocus: true,
                child: wide
                    ? SizedBox.expand(child: FittedBox(child: _desktop()))
                    : _compact(),
              ),
            );
          },
        ),
      ),
    ),
  );

  // On phones controls reflow into rows. Horizontal drags still change dials
  // and the display remains above the scroll area while choosing a patch.
  Widget _compact() => _layers(
    SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 510),
          child: AspectRatio(
            aspectRatio: 410 / 1490,
            child: FittedBox(
              child: SizedBox(
                width: 410,
                height: 1490,
                child: Stack(
                  children: [
                    _at(8, 5, 394, 48, _name(false)),
                    _at(8, 55, 394, 48, _name(true)),
                    _section(10, 120, 390, 'CHANNEL'),
                    _at(8, 138, 90, 114, _dial(57, 'VOLUME')),
                    _at(103, 138, 90, 114, _dial(56, 'GAIN')),
                    _at(194, 165, 60, 58, _toggle(64, 'BOOST', above: true)),
                    _at(
                      254,
                      133,
                      150,
                      130,
                      _selector(31, const ['CLEAN', 'CRUNCH', 'LEAD', 'ULTRA']),
                    ),
                    _section(10, 275, 390, 'PREAMP EQ'),
                    _at(8, 292, 90, 114, _dial(23, 'TREBLE')),
                    _at(109, 292, 90, 114, _dial(22, 'MID')),
                    _at(210, 292, 90, 114, _dial(21, 'BASS')),
                    _at(
                      310,
                      318,
                      90,
                      58,
                      _toggle(63, 'NOISE GATE', above: true),
                    ),
                    _section(10, 427, 200, 'POWER AMP EQ'),
                    _at(8, 444, 90, 114, _dial(25, 'PRESENCE')),
                    _at(109, 444, 90, 114, _dial(24, 'RESONANCE')),
                    _at(210, 405, 107, 44, _toggle(54, 'REVERB')),
                    _at(210, 444, 90, 114, _dial(29, 'LEVEL')),
                    _at(310, 470, 90, 58, _toggle(55, 'FX LOOP', above: true)),
                    _at(10, 570, 100, 44, _toggle(53, 'DELAY')),
                    _line(100, 592, 140),
                    _at(250, 585, 35, 14, _label('BPM')),
                    _at(300, 573, 100, 38, _tempo()),
                    _at(8, 618, 90, 114, _dial(28, 'LEVEL')),
                    _at(109, 618, 90, 114, _dial(27, 'FEEDBACK')),
                    _at(210, 618, 90, 114, _dial(4, 'TIME')),
                    _at(
                      310,
                      643,
                      90,
                      58,
                      _button(
                        'TAP TEMPO',
                        _toneAction(_tapTempo),
                        above: true,
                        available: !_waiting,
                      ),
                    ),
                    _at(10, 746, 130, 44, _toggle(52, 'MODULATION')),
                    _line(140, 768, 260),
                    _at(8, 790, 90, 114, _dial(26, 'RATE')),
                    _at(109, 790, 90, 114, _dial(1, 'INTENSITY')),
                    _at(
                      239,
                      784,
                      150,
                      130,
                      _selector(12, const ['CH', 'FL', 'PH', 'TREM']),
                    ),
                    _line(10, 930, 390),
                    _at(28, 950, 352, 151, _footswitches()),
                    _at(3, 1110, 200, 55, _stepper(true)),
                    _at(207, 1110, 200, 55, _stepper(false)),
                    _line(10, 1180, 390),
                    _at(10, 1195, 175, 146, _options()),
                    _at(200, 1190, 206, 140, _power()),
                    _section(240, 1350, 160, 'MEMORY SELECTOR'),
                    _at(
                      244,
                      1366,
                      150,
                      117,
                      _selector(0, const ['AMP', 'APP']),
                    ),
                    _at(10, 1350, 190, 58, _backup()),
                    _at(10, 1410, 190, 58, _transfer()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    compact: true,
  );

  Widget _help({bool compact = false}) => AmpHelp(
    compact: compact,
    copy: _panel.help,
    onDismiss: () => setState(() => _info = false),
    onGuide: () {
      setState(() => _info = false);
      _act(EditorAction.info);
    },
  );
  Widget _label(String text, {double size = 12, bool left = false}) =>
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: left ? Alignment.centerLeft : Alignment.center,
        child: Align(
          widthFactor: .84,
          child: Transform.scale(
            scaleX: .84,
            child: Text(
              text,
              style: TextStyle(
                fontSize: size,
                fontWeight: FontWeight.w700,
                height: 1.2,
                color: _blue,
                letterSpacing: -.2,
                shadows: const [
                  Shadow(color: Color(0x99367dc2), offset: Offset(.4, .22)),
                ],
              ),
              textScaler: TextScaler.noScaling,
            ),
          ),
        ),
      );

  Widget _at(double x, double y, double w, double h, Widget child) =>
      Positioned(left: x, top: y, width: w, height: h, child: child);

  Widget _center(double x, double y, double w, double h, Widget child) =>
      _at(x - w / 2, y - h / 2, w, h, child);

  Widget _line(double x, double y, double width) =>
      _at(x, y, width, 1, ColoredBox(color: _rule));

  Widget _section(
    double x,
    double y,
    double width,
    String title, {
    double? center,
  }) => _at(
    x,
    y - 8,
    width,
    16,
    Stack(
      alignment: Alignment.center,
      children: [
        Divider(color: _rule, thickness: 1),
        Positioned(
          left: (center ?? width / 2) - width / 2,
          width: width,
          child: Center(
            child: ColoredBox(
              color: Colors.black,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _label(title),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _cap(
  HardwareStyle style,
  double size, {
  bool active = false,
  double angle = 0,
  bool global = false,
  bool changed = false,
}) => SizedBox.square(
  dimension: size,
  child: RepaintBoundary(
    child: CustomPaint(
      painter: AmpHardware(
        style,
        panel: true,
        active: active,
        angle: angle,
        global: global,
        changed: changed,
      ),
    ),
  ),
);

Widget _led(bool on) =>
    Center(child: _cap(HardwareStyle.led, on ? 15 : 8, active: on));

/// Only this lamp repaints while browsing. Reduced motion uses a steady ring.
class _PendingPedalLight extends StatefulWidget {
  const _PendingPedalLight();

  @override
  State<_PendingPedalLight> createState() => _PendingPedalLightState();
}

class _PendingPedalLightState extends State<_PendingPedalLight> {
  Timer? _blink;
  bool _lit = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _blink?.cancel();
    _blink = null;
    if (TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context)) {
      _blink = Timer.periodic(const Duration(milliseconds: 500), (_) {
        setState(() => _lit = !_lit);
      });
    }
  }

  @override
  void dispose() {
    _blink?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: _blink != null
        ? _led(_lit)
        : DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white),
            ),
            child: _led(true),
          ),
  );
}

class _Input extends StatefulWidget {
  const _Input({
    required this.title,
    required this.initial,
    required this.tempo,
  });
  final String title, initial;
  final bool tempo;
  @override
  State<_Input> createState() => _InputState();
}

class _InputState extends State<_Input> {
  late final _controller = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final text = _controller.text.trim();
    final bpm = int.tryParse(text);
    if (widget.tempo && (bpm == null || bpm < 44 || bpm > 1176)) {
      setState(() => _error = 'Enter a tempo from 44 to 1176 BPM');
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: widget.tempo ? TextInputType.number : TextInputType.text,
      inputFormatters: widget.tempo
          ? [FilteringTextInputFormatter.digitsOnly]
          : null,
      decoration: InputDecoration(errorText: _error),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
