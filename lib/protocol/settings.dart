import 'dart:typed_data';

import 'sysex.dart';

/// Offline editing for two incompatible candidate GM40 setup layouts.
/// See docs/settings.md for the evidence and remaining ambiguities.
///
/// This class performs no transport operations. A valid checksum or a matching
/// readback does not prove what a bit controls on physical hardware.
abstract final class GmSettings {
  // Known masks in payload order. Status is report-only in the long format.
  static const _longMask = [0x1f, 0x0f, 0x25, 0x07];
  static const _shortMask = [0x03, 0x0f];

  static bool _knownFields(GmConfig config) {
    final masks = config.compact ? _shortMask : _longMask;
    for (var i = 0; i < masks.length; i++) {
      if ((config.bytes[i] & ~masks[i]) != 0) return false;
    }
    return true;
  }

  /// Unknown bits are safe to inspect but we cannot determine how to
  /// preserve them on a write. Retain the undecoded report for research.
  static bool canEdit(GmConfig base) => base.fromAmp && _knownFields(base);

  static int _withFlag(int byte, int mask, bool enabled) =>
      enabled ? byte | mask : byte & ~mask;

  /// Build a candidate configuration message from an existing report.
  /// Omitted values retain their state. This never generates a CC30 change,
  /// a reset command, a MIDI Learn change or a mute toggle.
  static Uint8List edit(
    GmConfig base, {
    int? midiChannel,
    bool? omni,
    bool? globalEq,
    bool? globalSoak,
  }) {
    if (!canEdit(base)) {
      throw const FormatException('Unknown or outbound setup baseline');
    }
    if (midiChannel != null) {
      RangeError.checkValueInInterval(midiChannel, 1, 16, 'midiChannel');
    }
    final bytes = base.bytes.toList();
    if (base.compact) {
      if (midiChannel != null || omni != null) {
        throw UnsupportedError('Compact setup has no MIDI channel or Omni');
      }
      // Short-form flags encode per-preset rather than global operation.
      bytes[0] = _withFlag(bytes[0], 1, !(globalSoak ?? base.globalSoak));
      bytes[0] = _withFlag(bytes[0], 2, !(globalEq ?? base.globalEq));
    } else {
      if (midiChannel != null) {
        bytes[0] = (bytes[0] & 0x10) | (midiChannel - 1);
      }
      if (omni != null) bytes[0] = _withFlag(bytes[0], 0x10, omni);
      if (globalEq != null) bytes[2] = _withFlag(bytes[2], 4, globalEq);
      if (globalSoak != null) bytes[2] = _withFlag(bytes[2], 0x20, globalSoak);
      bytes[3] = 0;
    }
    return GmSysex.configFrame(bytes, fromAmp: false);
  }

  static GmConfig _decodeWrite(List<int> message) {
    if (message.length != 14 && message.length != 16) {
      throw const FormatException('Unexpected setup message length');
    }
    final frame = GmSysex.decode(message);
    if (frame.command != 0x50 || frame.fromAmp) {
      throw const FormatException('Expected an outbound setup message');
    }
    final config = frame.config;
    if (!_knownFields(config) || (!config.compact && config.bytes[3] != 0)) {
      throw const FormatException('Unexpected status or reserved setup bits');
    }
    return config;
  }

  /// Structural validation only. Use [apply] with the current baseline to
  /// catch a changed layout, mute mask or MIDI Learn bit.
  static bool isWrite(List<int> message) {
    try {
      _decodeWrite(message);
      return true;
    } on FormatException {
      return false;
    }
  }

  /// Predict a report for local comparison or simulation. Status flags
  /// are retained from the baseline without copying them into the command.
  static GmConfig apply(GmConfig base, List<int> message) {
    final next = _decodeWrite(message);
    if (!canEdit(base) || next.compact != base.compact) {
      throw const FormatException('Setup layout or baseline changed');
    }
    if (next.bytes[1] != base.bytes[1] || next.midiLearn != base.midiLearn) {
      throw const FormatException('Setup would alter mutes or MIDI Learn');
    }
    final bytes = next.bytes.toList();
    if (!base.compact) bytes[3] = base.bytes[3];
    return GmSysex.decode(GmSysex.reportConfig(bytes)).config;
  }

  /// Require every non-status bit to match a report with the same layout.
  /// A response in the opposite direction is never confirmation.
  static bool matches(GmConfig expected, GmConfig actual) {
    if (!canEdit(expected) ||
        !canEdit(actual) ||
        expected.compact != actual.compact) {
      return false;
    }
    final count = expected.compact ? 2 : 3;
    for (var i = 0; i < count; i++) {
      if (expected.bytes[i] != actual.bytes[i]) return false;
    }
    return true;
  }
}
