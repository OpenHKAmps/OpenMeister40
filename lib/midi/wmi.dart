/// A normal scan covers two nominal 2-second announcements. Enrollment
/// gives the bridge more than the manual's 60-second WPS discovery window.
enum WmiScan {
  quick(Duration(milliseconds: 4500)),
  enrollment(Duration(seconds: 65));

  const WmiScan(this.duration);
  final Duration duration;
}

/// One untrusted, unauthenticated WiFly advertisement. Always require the
/// musician to choose the target before opening a TCP connection.
final class WmiDevice {
  const WmiDevice(
    this.name,
    this.host,
    this.port, {
    this.mac,
    this.channel,
    this.firmware,
    this.simulated = false,
  });

  final String name;
  final String host;
  final int port;

  /// The access point's MAC, potentially shared by multiple clients.
  /// See Microchip DS50002230B, figure 3-12.
  final String? mac;
  final int? channel;
  final String? firmware;
  final bool simulated;

  /// Layout observed in a published WMI-1 capture, see docs/midi.md.
  /// Require the reported firmware family, and preserve user-defined names.
  static WmiDevice? parse(List<int> bytes, String sender) {
    if (bytes.length != 110 ||
        !String.fromCharCodes(bytes, 32, 64).startsWith('wifly-')) {
      return null;
    }
    final port = bytes[8] * 256 + bytes[9];
    final label = bytes.skip(60).take(32).takeWhile((b) => b != 0).toList();
    if (port == 0 || label.isEmpty || label.any((b) => b < 32 || b > 126)) {
      return null;
    }
    final address = bytes.take(6);
    final version = bytes.skip(32).take(28).takeWhile((b) => b != 0);
    return WmiDevice(
      String.fromCharCodes(label),
      sender,
      port,
      mac: address.every((b) => b == 0) || address.every((b) => b == 255)
          ? null
          : address
                .map((b) => b.toRadixString(16).padLeft(2, '0'))
                .join(':')
                .toUpperCase(),
      channel: bytes[6] >= 1 && bytes[6] <= 14 ? bytes[6] : null,
      firmware: version.every((b) => b >= 32 && b <= 126)
          ? String.fromCharCodes(version).trimRight()
          : null,
    );
  }
}

/// A single connection. No queued requests may migrate to a new connection.
abstract interface class WmiLink {
  Stream<List<int>> get messages;

  /// Hand off synchronously, then complete once flushed. The caller must
  /// serialize submissions and recheck authorization before each call.
  Future<void> write(List<int> bytes);
  void close();
}

/// Incremental filter for CC, Program Change and SysEx, including running
/// status. WMI TCP segment boundaries can occur anywhere in a message.
final class WmiDecoder {
  final _pending = <int>[];
  int? _running;

  Iterable<List<int>> add(List<int> chunk) sync* {
    for (final byte in chunk) {
      if (byte >= 0xf8) continue; // Real-time events can interrupt any frame.
      if (byte == 0xf7 && _pending.firstOrNull == 0xf0) {
        yield [..._pending, byte];
        _pending.clear();
      } else if (byte >= 0x80) {
        // Any other status abandons partial data, even malformed SysEx.
        _pending.clear();
        _running = byte >= 0xb0 && byte < 0xd0 ? byte : null;
        if (byte == 0xf0) _pending.add(byte);
      } else if (_running case final status?) {
        _pending.add(byte);
        if (status >= 0xc0 || _pending.length == 2) {
          yield [status, ..._pending];
          _pending.clear();
        }
      } else if (_pending.isNotEmpty) {
        // A missing terminator must never cause unbounded allocation.
        if (_pending.length >= 65535) {
          _pending.clear();
        } else {
          _pending.add(byte);
        }
      }
    }
  }
}
