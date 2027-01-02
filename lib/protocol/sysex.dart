import 'dart:typed_data';

/// A single 32-byte GM40 record, including the bytes of unknown purpose.
///
/// [values] uses the editor convention for selectors. The information on wire
/// for a channel or soak setting is its ordinal, not a continuous CC position.
final class GmPreset {
  GmPreset._(this.bytes);

  static const _continuous = [56, 21, 22, 57, 23, 24, 25, 29, 28, 4, 27, 1, 12];
  final List<int> bytes;

  factory GmPreset.fromBytes(List<int> bytes) {
    if (bytes.length != 32 || !bytes.every(_isData)) {
      throw const FormatException('Expected 32 MIDI data bytes');
    }
    for (var i = 0; i < 26; i += 2) {
      if (bytes[i] > 1) {
        throw FormatException('Out-of-range knob at offset $i');
      }
    }
    if (bytes[31] >> 4 > 4) {
      throw const FormatException('Unrecognized Power Soak index');
    }
    return GmPreset._(List.unmodifiable(bytes));
  }

  /// Build a complete preset. Missing controls are errors, especially soak.
  /// Supply [base] to retain unknown bits when editing a received record.
  factory GmPreset.fromValues(Map<int, int> values, {GmPreset? base}) {
    int read(int id, {int max = 255, int step = 1}) {
      final raw = values[id];
      if (raw == null || raw < 0 || raw > max || raw % step != 0) {
        throw ArgumentError.value(
          raw,
          'controller $id',
          'Invalid preset value',
        );
      }
      return raw ~/ step;
    }

    int flag(int id) => read(id, max: 127, step: 127);
    final bytes = base?.bytes.toList() ?? List.filled(32, 0);
    for (final (index, id) in _continuous.indexed) {
      final value = read(id);
      bytes[index * 2] = value >> 7;
      bytes[index * 2 + 1] = value & 127;
    }
    bytes[30] = (bytes[30] & 0x7e) | flag(63);
    bytes[31] =
        read(31, max: 126, step: 42) |
        (flag(64) << 2) |
        (flag(55) << 3) |
        (read(30, max: 124, step: 31) << 4);
    return GmPreset.fromBytes(bytes);
  }

  late final Map<int, int> values = Map.unmodifiable({
    for (final (index, id) in _continuous.indexed) id: _pair(bytes, index * 2),
    63: (bytes[30] & 1) * 127,
    31: (bytes[31] & 3) * 42,
    64: ((bytes[31] >> 2) & 1) * 127,
    55: ((bytes[31] >> 3) & 1) * 127,
    30: (bytes[31] >> 4) * 31,
  });
}

int _pair(List<int> bytes, int offset) =>
    (bytes[offset] << 7) | bytes[offset + 1];

bool _isData(int byte) => byte >= 0 && byte <= 127;

/// States named by GM40Remote 1.1.1. Their physical behavior is unverified.
/// Use them only to restrict writes, never to establish device safety.
enum GmMonitorReason { powerFailure, testMode, globalMenu, midiMenu }

/// Candidate configuration interpretations from two editors. An unknown
/// property is null. Do not make safety decisions from these flags.
final class GmConfig {
  GmConfig._(this.bytes, this.fromAmp);

  /// Only a report can supply an editing baseline. This distinguishes
  /// direction on the wire, not provenance or authenticity.
  final bool fromAmp;

  final List<int> bytes;
  bool get compact => bytes.length == 2;
  int? get midiChannel => compact ? null : (bytes[0] & 15) + 1;
  bool? get omni => compact ? null : bytes[0] & 16 != 0;

  // Isolated CC9/52/53/54 readbacks on one wired GM40. The compact
  // candidate has a separate, unverified assignment of the effect bits.
  static const longGlobalMute = 0x01;
  static const longModulationMute = 0x02;
  static const longDelayMute = 0x04;
  static const longReverbMute = 0x08;

  bool get globalMute => bytes[1] & (compact ? 1 : longGlobalMute) != 0;
  bool get modulationMuted =>
      bytes[1] & (compact ? 8 : longModulationMute) != 0;
  bool get delayMuted => bytes[1] & (compact ? 2 : longDelayMute) != 0;
  bool get reverbMuted => bytes[1] & (compact ? 4 : longReverbMute) != 0;

  bool get globalEq => compact ? bytes[0] & 2 == 0 : bytes[2] & 4 != 0;
  bool get globalSoak => compact ? bytes[0] & 1 == 0 : bytes[2] & 32 != 0;
  bool? get midiLearn => compact ? null : bytes[2] & 1 != 0;

  // GM40Remote reads and packs these bits in the four-byte layout only.
  bool? get midiMenu => compact ? null : bytes[2] & 0x02 != 0;
  bool? get globalMenu => compact ? null : bytes[2] & 0x08 != 0;
  bool? get testMode => compact ? null : bytes[2] & 0x10 != 0;
  bool? get powerFail => compact ? null : bytes[3] & 0x08 != 0;

  /// Prefer faults over menus when several status flags are set.
  GmMonitorReason? get monitorReason {
    if (powerFail == true) return GmMonitorReason.powerFailure;
    if (testMode == true) return GmMonitorReason.testMode;
    if (globalMenu == true) return GmMonitorReason.globalMenu;
    if (midiMenu == true) return GmMonitorReason.midiMenu;
    return null;
  }

  /// Candidate speaker jack bit. A set bit cannot establish a suitable load.
  /// Compact reports do not include this status.
  bool? get speakerConnected => compact ? null : bytes[3] & 1 != 0;
  bool? get modified => compact ? null : bytes[3] & 2 != 0;
  bool? get fxAccess => compact ? null : bytes[3] & 4 != 0;
}

/// A validated complete frame. Getters check the command before reading data.
final class GmFrame {
  GmFrame._(this.command, this.fromAmp, this.payload);

  final int command;
  final bool fromAmp;
  final List<int> payload;

  List<int> _for(int type) {
    if (command != type) throw StateError('Expected command $type');
    return payload;
  }

  List<int> get _address => _for(command == 0 ? 0 : 0x40);

  /// Zero-based slot. When [isEditBuffer] is true this byte does not
  /// reliably identify a stored preset.
  int get slot => _address[2];
  bool get isEditBuffer => _address[0] == 127;
  int get parameterId => _for(4)[0];
  int get value => _pair(_for(4), 1);
  bool get acknowledged => _for(0x4f).first == 127;
  GmConfig get config => GmConfig._(_for(0x50), fromAmp);
  late final GmPreset preset = GmPreset.fromBytes(_for(0x40).sublist(3));
  // Distinct getters prevent factory replies from becoming user backups.
  late final List<GmPreset> bank = _records(0x41);
  late final List<GmPreset> factoryBank = _records(0x51);

  List<GmPreset> _records(int type) => List.unmodifiable([
    for (var start = 0; start < _for(type).length; start += 32)
      GmPreset.fromBytes(payload.sublist(start, start + 32)),
  ]);
}

/// Stateless GM40 codec. No method here sends MIDI. Only [isReadRequest]
/// should be used to admit bytes to a read-only physical transport.
abstract final class GmSysex {
  static const _prefix = [0xf0, 0, 0x20, 0x44, 0, 0x10, 0];
  static const maxLength = 4108;

  static int _checksum(Iterable<int> bytes) =>
      bytes.fold(0, (sum, byte) => sum ^ byte) & 127;

  /// Recognize only a complete host-to-FSM preset notification on a shared
  /// port. Field 90 accompanies Program Change and cannot verify an amp slot.
  static bool isFsmPresetEcho(List<int> bytes) {
    const header = [..._prefix, 0x05, 0, 0x04, 0x5a, 0];
    if (bytes.length != 15 || bytes[7] != 5 || bytes.last != 0xf7) return false;
    for (var i = 0; i < header.length; i++) {
      if (bytes[i] != header[i]) return false;
    }
    return _isData(bytes[12]) && bytes[13] == _checksum(bytes.take(13));
  }

  static Uint8List _encode(int command, List<int> payload, {bool amp = false}) {
    if (!payload.every(_isData)) {
      throw ArgumentError('Invalid MIDI data bytes');
    }
    final body = [..._prefix, amp ? 10 : 9, 0, command, ...payload];
    return Uint8List.fromList([...body, _checksum(body), 0xf7]);
  }

  static Uint8List requestConfig() => _encode(0x10, []);
  static Uint8List requestBank() => _encode(1, []);
  static Uint8List requestFactoryBank() => _encode(0x11, []);
  static Uint8List requestEditBuffer() => _encode(0, [127, 127, 0]);
  static Uint8List requestPreset(int slot) => _encode(0, [0, 0, slot]);

  static Uint8List _parameter(int id, int value, bool amp) {
    RangeError.checkValueInInterval(value, 0, 255, 'value');
    return _encode(4, [id, value >> 7, value & 127], amp: amp);
  }

  static Uint8List writeParameter(int id, int value) =>
      _parameter(id, value, false);
  static Uint8List writePreset(int slot, GmPreset preset) =>
      _encode(0x40, [0, 0, slot, ...preset.bytes]);
  static Uint8List writeEditBuffer(GmPreset preset) =>
      _encode(0x40, [127, 127, 0, ...preset.bytes]);

  // Simulator replies. Amp-origin frames can never pass isReadRequest.
  static Uint8List reportParameter(int id, int value) =>
      _parameter(id, value, true);
  static Uint8List reportAck(bool ok) =>
      _encode(0x4f, [ok ? 127 : 0], amp: true);
  static Uint8List reportConfig(List<int> bytes) =>
      configFrame(bytes, fromAmp: true);

  /// Low-level framing only. Use GmSettings.edit for field validation.
  static Uint8List configFrame(List<int> bytes, {required bool fromAmp}) {
    if (bytes.length != 2 && bytes.length != 4) {
      throw ArgumentError('Expected 2 or 4 bytes');
    }
    return _encode(0x50, bytes, amp: fromAmp);
  }

  static Uint8List reportPreset(
    int slot,
    GmPreset preset, {
    bool editBuffer = false,
  }) {
    final marker = editBuffer ? 127 : 0;
    return _encode(0x40, [marker, marker, slot, ...preset.bytes], amp: true);
  }

  static Uint8List reportBank(List<GmPreset> bank) {
    if (bank.length != 128) throw ArgumentError('Expected exactly 128 presets');
    return _encode(0x41, [
      for (final preset in bank) ...preset.bytes,
    ], amp: true);
  }

  static bool isReadRequest(List<int> bytes) {
    if (bytes.length != 12 && bytes.length != 15) return false;
    try {
      final frame = decode(bytes);
      return !frame.fromAmp && const {0, 1, 0x10, 0x11}.contains(frame.command);
    } on FormatException {
      return false;
    }
  }

  /// Input is one reassembled SysEx message with realtime bytes removed.
  /// Fail closed for bad checks, lengths, direction, records or addresses.
  static GmFrame decode(List<int> bytes) {
    if (bytes.length < 12 ||
        bytes.length > maxLength ||
        bytes.last != 0xf7 ||
        bytes[8] != 0 ||
        (bytes[7] != 9 && bytes[7] != 10) ||
        !bytes.getRange(1, bytes.length - 1).every(_isData)) {
      throw const FormatException('Invalid GM40 envelope');
    }
    for (final (index, byte) in _prefix.indexed) {
      if (bytes[index] != byte) {
        throw const FormatException('Wrong MIDI family');
      }
    }
    final amp = bytes[7] == 10;
    final command = bytes[9];
    final length = bytes.length;
    final valid = switch (command) {
      0 => !amp && length == 15,
      1 || 0x10 || 0x11 => !amp && length == 12,
      4 => length == 15 && bytes[11] <= 1,
      0x40 => length == 47,
      0x41 || 0x51 => amp && length == maxLength,
      0x4f => amp && (length == 12 || length == 13),
      0x50 => length == 14 || length == 16,
      _ => false,
    };
    if (!valid) throw const FormatException('Unexpected GM40 command or size');
    final bareAck = command == 0x4f && length == 12;
    final end = length - (bareAck ? 1 : 2);
    if (!bareAck && _checksum(bytes.take(end)) != bytes[end]) {
      throw const FormatException('Bad GM40 checksum');
    }

    if (command == 0 || command == 0x40) {
      final stored = bytes[10] == 0 && bytes[11] == 0;
      final edit = bytes[10] == 127 && bytes[11] == 127;
      if (!stored && !(edit && (amp || bytes[12] == 0))) {
        throw const FormatException('Unexpected GM40 address');
      }
    }
    final frame = GmFrame._(
      command,
      amp,
      List.unmodifiable(bytes.getRange(10, end)),
    );
    // Validate all records before the caller can accept any part of a dump.
    if (command == 0x40) frame.preset;
    if (command == 0x41) frame.bank;
    if (command == 0x51) frame.factoryBank;
    return frame;
  }
}

/// Universal MIDI identity, independent of the GM40 command/checksum format.
/// The response identifies a product family, not an individual amplifier.
final class GmIdentity {
  GmIdentity._(this.deviceId, this.version);

  static const _query = [0xf0, 0x7e, 0x7f, 6, 1, 0xf7];

  /// One universal non-realtime inquiry, as observed on a wired GM40.
  /// Keep it separate from the ordinary model-specific read allowlist.
  static Uint8List request() => Uint8List.fromList(_query);

  static bool isRequest(List<int> bytes) {
    if (bytes.length != _query.length) return false;
    for (final (index, byte) in _query.indexed) {
      if (bytes[index] != byte) return false;
    }
    return true;
  }

  final int deviceId;
  final List<int> version;

  /// Some versions report ASCII, such as "1.16". Preserve binary versions.
  String? get firmware => version.every((byte) => byte >= 32 && byte <= 126)
      ? String.fromCharCodes(version)
      : null;

  static GmIdentity? tryDecode(List<int> message) {
    const discriminator = [6, 2, 0, 0x20, 0x44, 0x10, 0, 9, 0];
    if (message.length != 17 ||
        message[0] != 0xf0 ||
        message[1] != 0x7e ||
        message.last != 0xf7 ||
        !message.getRange(2, 16).every(_isData)) {
      return null;
    }
    for (final (index, byte) in discriminator.indexed) {
      if (message[index + 3] != byte) return null;
    }
    return GmIdentity._(
      message[2],
      List.unmodifiable(message.getRange(12, 16)),
    );
  }
}
