/// A single complete MIDI channel message of a type used by the GM40.
/// No method sends data. Program Change can write to an armed amplifier.
sealed class AmpMessage {
  AmpMessage(int channel)
    : channel = RangeError.checkValueInInterval(channel, 1, 16, 'channel');

  /// One-based MIDI channel, distinct from the amp's four voicings.
  final int channel;

  List<int> encode();

  /// The transport must reassemble packet fragments and running status first.
  /// Return null for malformed or unrelated messages on a shared MIDI bus.
  static AmpMessage? decode(List<int> bytes) {
    if (bytes.length != 2 && bytes.length != 3) return null;
    final status = bytes.first;
    if (status < 0xb0 || status > 0xcf) return null;
    if (bytes.skip(1).any((byte) => byte < 0 || byte > 127)) return null;
    final channel = (status & 15) + 1;
    if (status < 0xc0 && bytes.length == 3) {
      return ControlChange(channel, bytes[1], bytes[2]);
    }
    if (status >= 0xc0 && bytes.length == 2) {
      return ProgramChange(channel, bytes[1]);
    }
    return null;
  }
}

/// All valid CCs are accepted, including those from other devices. Check
/// the amplifier definition before interpreting a CC as a known control.
final class ControlChange extends AmpMessage {
  ControlChange(super.channel, int cc, int value)
    : cc = RangeError.checkValueInInterval(cc, 0, 127, 'cc'),
      value = RangeError.checkValueInInterval(value, 0, 127, 'value');

  final int cc;
  final int value;

  @override
  List<int> encode() => [0xb0 + channel - 1, cc, value];
}

final class ProgramChange extends AmpMessage {
  ProgramChange(super.channel, int program)
    : program = RangeError.checkValueInInterval(program, 0, 127, 'program');

  /// Zero-based wire number. Front panel bank numbers start at one.
  final int program;
  int get bank => program ~/ 4 + 1;
  String get button => 'ABCD'[program % 4];

  @override
  List<int> encode() => [0xc0 + channel - 1, program];
}
