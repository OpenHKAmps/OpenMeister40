import '../amp/conversion.dart';
import '../amp/midi.dart';
import '../amp/parameters.dart';
import '../protocol/restore.dart';
import '../protocol/sysex.dart';

/// Synthetic instrument, isolated from transport. No factory preset data.
///
/// Stored presets and the edit buffer have independent lifetimes. Channel
/// changes retain gain, EQ, channel volume and boost for each channel,
/// following published observations (see docs/session.md).
class SimulatedAmp {
  SimulatedAmp() {
    _recall(0);
  }

  List<GmPreset> _bank = List.generate(128, (i) {
    final cc = {...defaultValues, 31: byCc[31]!.rawFor(i % 4), 56: i};
    return GmPreset.fromValues(ccToSysex(cc));
  });
  int _slot = 0;
  Map<int, int> _buffer = {};
  bool _muted = false;
  int _bypasses = 0;
  static const _effectMasks = {
    52: GmConfig.longModulationMute,
    53: GmConfig.longDelayMute,
    54: GmConfig.longReverbMute,
  };

  /// One wired GM40 retained the mute bit after MIDI CC57 and CC31.
  /// Manual §8.3 describes release on volume or channel changes. Physical
  /// knobs and audible output were not tested. A new instance starts unmuted.
  bool get muted => _muted;
  final _channels = <int, Map<int, int>>{};
  static const _local = [56, 21, 22, 57, 23, 24, 25, 64];

  void _recall(int slot) {
    _slot = slot;
    load(_bank[slot].values);
  }

  List<int> _report() => GmSysex.reportPreset(
    _slot,
    GmPreset.fromValues(_buffer, base: _bank[_slot]),
    editBuffer: true,
  );

  /// The simulator speaks the same message format as the session decoder.
  /// It deliberately does not pass messages to any other output.
  List<int> exchange(List<int> message) {
    if (message.first == 0xf0) {
      final frame = GmSysex.decode(message);
      if (frame.fromAmp) throw const FormatException('Expected request');
      return switch (frame.command) {
        0x00 =>
          frame.isEditBuffer
              ? _report()
              : GmSysex.reportPreset(frame.slot, _bank[frame.slot]),
        0x01 => GmSysex.reportBank(_bank),
        0x04
            when frame.parameterId == 4 ||
                nativeLevelFields.contains(frame.parameterId) =>
          _setNative(frame.parameterId, frame.value),
        0x10 => GmSysex.reportConfig([
          0,
          _bypasses | (_muted ? GmConfig.longGlobalMute : 0),
          0,
          0,
        ]),
        _ => throw const FormatException('Unexpected simulator command'),
      };
    }
    final event = AmpMessage.decode(message);
    if (event is ProgramChange) {
      _recall(event.program);
      return GmSysex.reportPreset(_slot, _bank[_slot]);
    }
    if (event is! ControlChange || !byCc.containsKey(event.cc)) {
      throw const FormatException('Unsupported MIDI event');
    }
    final id = event.cc;
    final raw = event.value;
    if (id == 9) {
      _muted = raw >= 64;
      return GmSysex.reportParameter(9, _muted ? 127 : 0);
    }
    if (_effectMasks[id] case final mask?) {
      final enabled = raw >= 64;
      _bypasses = enabled ? _bypasses & ~mask : _bypasses | mask;
      return GmSysex.reportParameter(id, enabled ? 127 : 0);
    }
    if (byCc[id]!.isTransient) return message;
    if (id == 12 || id == 26) {
      final packed = modulationFromControl(id, raw, _buffer[12]!);
      _buffer[12] = packed;
      return GmSysex.reportParameter(12, packed);
    }
    final cc = sysexToCc(_buffer);
    if (id == 31) {
      final channel = byCc[31]!;
      _channels[channel.indexFor(cc[31]!)] = {
        for (final key in _local) key: _buffer[key]!,
      };
      _buffer.addAll(
        _channels[channel.indexFor(raw)] ??
            {for (final key in _local) key: ccToSysex(defaultValues)[key]!},
      );
      _buffer[31] = ccToSysex({...cc, 31: raw})[31]!;
      return _report();
    }
    cc[id] = raw;
    if (id == 4) return _setNative(id, raw << 1);
    _buffer[id] = ccToSysex(cc, original: _buffer)[id]!;
    return GmSysex.reportParameter(id, _buffer[id]!);
  }

  List<int> _setNative(int field, int code) {
    _buffer[field] = code;
    return GmSysex.reportParameter(field, code);
  }

  /// Replace an edited tone without the side effects of a program recall.
  /// Keep the simulator's mute, channel memories and effect bypasses intact.
  void revertBuffer(Map<int, int> raw) {
    _buffer = {...GmPreset.fromValues(raw).values};
  }

  void load(Map<int, int> raw) {
    final next = GmPreset.fromValues(raw).values;
    // Program recalls and full tone loads are a separate, unverified
    // simulator convention. The CC31/57 observations did not test these.
    if (next[31] != _buffer[31] || next[57] != _buffer[57]) _muted = false;
    // Synthetic recalls discard transient bypasses, just like session
    // previews. A stored level of zero is independent of a mute bit.
    _bypasses = 0;
    _buffer = {...next};
    _channels.clear();
  }

  void store(int slot) {
    final edited = GmPreset.fromValues(_buffer, base: _bank[slot]);
    _commit(RestorePlan.single(slot, edited));
    _slot = slot;
  }

  /// Replace all slots atomically after validation of the whole frame.
  void restore(List<GmPreset> presets) {
    if (presets.length != 128) {
      throw const FormatException('Expected 128 slots');
    }
    _commit(RestorePlan.bank(presets));
    _recall(_slot);
  }

  void _commit(RestorePlan plan) {
    final result = plan.rehearse(_bank);
    if (result.failure != null) {
      throw StateError('Simulator transfer failed: ${result.failure}');
    }
    _bank = result.after;
  }
}
