/// GrandMeister 36 read requests, reports and channel messages.
///
/// No transport or hardware action is performed here. Model-specific endpoint
/// validation precedes any shared 32-byte preset interpretation. Never change
/// the endpoint byte on a GM40 frame to make it pass the GM36 decoder.
library;

import 'dart:typed_data';

import '../amp/gm36.dart' show gm36ByCc;
import '../amp/midi.dart';
import 'sysex.dart' show GmPreset;

/// MIDI channel messages have no product ID. Call only on the selected
/// model's route. A Program Change can store if physical STORE is armed.
abstract final class Gm36Midi {
  static AmpMessage? decode(List<int> bytes) {
    final message = AmpMessage.decode(bytes);
    if (message is ControlChange && !gm36ByCc.containsKey(message.cc)) {
      return null;
    }
    return message;
  }

  static List<int> control(int channel, int cc, int value) {
    if (!gm36ByCc.containsKey(cc)) {
      throw ArgumentError.value(cc, 'cc', 'Not in the GM36 MIDI chart');
    }
    return ControlChange(channel, cc, value).encode();
  }

  static List<int> program(int channel, int slot) =>
      ProgramChange(channel, slot).encode();
}

bool _data(int byte) => byte >= 0 && byte < 128;

/// Passive candidate identity from the Ctrlr receiver. The identity member
/// is provisional. Version bytes can be binary and are preserved verbatim.
final class Gm36Identity {
  Gm36Identity._(this.deviceId, this.version);

  final int deviceId;
  final List<int> version;
  String? get firmware => version.every((b) => b >= 32 && b <= 126)
      ? String.fromCharCodes(version)
      : null;

  static Gm36Identity? tryDecode(List<int> message) {
    if (message.length != 17 ||
        message.first != 0xf0 ||
        message[1] != 0x7e ||
        message.last != 0xf7 ||
        !message.getRange(2, 16).every(_data)) {
      return null;
    }
    const identity = [6, 2, 0, 0x20, 0x44, 0x10, 0, 6, 0];
    for (final (offset, byte) in identity.indexed) {
      if (message[3 + offset] != byte) return null;
    }
    return Gm36Identity._(
      message[2],
      List.unmodifiable(message.getRange(12, 16)),
    );
  }
}

/// Four-byte report. The MIDI channel is one-based. Status bits are
/// editor-derived interpretations, never a substitute for a physical check.
final class Gm36Config {
  Gm36Config._(this.bytes);
  final List<int> bytes;

  int get midiChannel => (bytes[0] & 15) + 1;
  bool get omni => bytes[0] & 16 != 0;
  bool get modulationMuted => bytes[1] & 1 != 0;
  bool get delayMuted => bytes[1] & 2 != 0;
  bool get reverbMuted => bytes[1] & 4 != 0;
  bool get globalMute => bytes[1] & 8 != 0;
  bool get midiLearn => bytes[2] & 1 != 0;
  bool get globalEq => bytes[2] & 4 != 0;
  bool get speakerConnected => bytes[3] & 1 != 0;
  bool get modified => bytes[3] & 2 != 0;
  bool get fxAccess => bytes[3] & 4 != 0;
}

/// A fully validated request or report from the GM36 endpoint pair only.
final class Gm36Frame {
  Gm36Frame._(this.command, this.fromAmp, this.payload);
  final int command;
  final bool fromAmp;
  final List<int> payload;

  List<int> _for(int type) {
    if (command != type) throw StateError('Expected command $type');
    return payload;
  }

  List<int> get _address => _for(command == 0 ? 0 : 0x40);

  /// A zero-based slot only when [isEditBuffer] is false. Otherwise this
  /// is an uninterpreted address byte, including nonzero startup values.
  int get slot => _address[2];
  bool get isEditBuffer => _address[0] == 127;
  int get parameterId => _for(4).first;
  int get value => (_for(4)[1] << 7) | payload[2];
  bool get acknowledged => _for(0x4f).first == 127;
  Gm36Config get config => Gm36Config._(_for(0x50));
  late final GmPreset preset = GmPreset.fromBytes(_for(0x40).sublist(3));
  late final List<GmPreset> bank = List.unmodifiable([
    for (var start = 0; start < _for(0x41).length; start += 32)
      GmPreset.fromBytes(payload.sublist(start, start + 32)),
  ]);
}

/// A narrow GM36 dialect. Only the four read operations have host encoders.
/// Report builders exist for the isolated simulator. Never send report bytes
/// to a physical output. Deluxe 40 tests cannot verify this dialect.
abstract final class Gm36Sysex {
  static const _prefix = [0xf0, 0, 0x20, 0x44, 0, 0x10, 0];
  static const _host = 0x05;
  static const _amp = 0x06;
  static const maxLength = 4108;

  static int _check(Iterable<int> data) =>
      data.fold(0, (value, byte) => value ^ byte) & 127;

  static Uint8List _frame(int endpoint, int command, List<int> payload) {
    if (!payload.every(_data)) throw ArgumentError('Invalid MIDI data byte');
    final body = [..._prefix, endpoint, 0, command, ...payload];
    return Uint8List.fromList([...body, _check(body), 0xf7]);
  }

  static Uint8List requestConfig() => _frame(_host, 0x10, []);
  static Uint8List requestBank() => _frame(_host, 1, []);
  static Uint8List requestPreset(int slot) => _frame(_host, 0, [0, 0, slot]);
  static Uint8List requestEditBuffer() => _frame(_host, 0, [127, 127, 0]);

  static Uint8List reportConfig(List<int> bytes) {
    if (bytes.length != 4) {
      throw ArgumentError('Expected four GM36 config bytes');
    }
    return _frame(_amp, 0x50, bytes);
  }

  static Uint8List reportParameter(int id, int value) {
    RangeError.checkValueInInterval(value, 0, 255, 'value');
    return _frame(_amp, 4, [id, value >> 7, value & 127]);
  }

  static Uint8List reportPreset(
    int slot,
    GmPreset preset, {
    bool editBuffer = false,
  }) {
    final marker = editBuffer ? 127 : 0;
    return _frame(_amp, 0x40, [marker, marker, slot, ...preset.bytes]);
  }

  static Uint8List reportBank(List<GmPreset> bank) {
    if (bank.length != 128) throw ArgumentError('Expected all 128 GM36 slots');
    return _frame(_amp, 0x41, [for (final record in bank) ...record.bytes]);
  }

  static bool isReadRequest(List<int> message) {
    if (message.length != 12 && message.length != 15) return false;
    try {
      final frame = decode(message);
      return !frame.fromAmp && const {0, 1, 0x10}.contains(frame.command);
    } on FormatException {
      return false;
    }
  }

  /// Input must already be assembled. An invalid record anywhere fails the
  /// bank before any part of it can be accepted as a backup.
  static Gm36Frame decode(List<int> message) {
    final length = message.length;
    if (length < 12 ||
        length > maxLength ||
        message.last != 0xf7 ||
        !message.getRange(1, length - 1).every(_data) ||
        message[8] != 0 ||
        (message[7] != _host && message[7] != _amp)) {
      throw const FormatException('Invalid GM36 envelope');
    }
    for (final (i, byte) in _prefix.indexed) {
      if (message[i] != byte) {
        throw const FormatException('Unexpected MIDI family');
      }
    }
    final command = message[9];
    final amp = message[7] == _amp;
    final valid = switch (command) {
      0 => !amp && length == 15,
      1 || 0x10 => !amp && length == 12,
      4 => amp && length == 15 && message[11] <= 1,
      0x40 => amp && length == 47,
      0x41 => amp && length == maxLength,
      0x4f => amp && length == 13,
      0x50 => amp && length == 16,
      _ => false,
    };
    if (!valid) {
      throw const FormatException(
        'Unsupported GM36 direction, command or length',
      );
    }
    if (_check(message.take(length - 2)) != message[length - 2]) {
      throw const FormatException('Invalid GM36 checksum');
    }
    if (command == 0 || command == 0x40) {
      final stored = message[10] == 0 && message[11] == 0;
      final edit = message[10] == 127 && message[11] == 127;
      if (!stored && !(edit && (amp || message[12] == 0))) {
        throw const FormatException('Invalid GM36 address');
      }
    }
    final frame = Gm36Frame._(
      command,
      amp,
      List.unmodifiable(message.getRange(10, length - 2)),
    );
    if (command == 0x40) frame.preset;
    if (command == 0x41) frame.bank;
    return frame;
  }
}
