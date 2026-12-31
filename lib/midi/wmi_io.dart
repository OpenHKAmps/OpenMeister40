import 'dart:async';
import 'dart:io';

import 'wmi.dart';

Future<RawDatagramSocket> _bind(int port) =>
    RawDatagramSocket.bind(InternetAddress.anyIPv4, port);

/// A one-shot list for callers that want only the completed quick scan.
Future<List<WmiDevice>> discover({
  Future<RawDatagramSocket> Function(int) bind = _bind,
}) => scan(WmiScan.quick, bind: bind).toList();

/// Listen for announcements without sending packets or selecting a device.
/// Cancel the subscription to release both ports immediately, including while
/// a different port is still binding. Late successful binds close themselves.
Stream<WmiDevice> scan(
  WmiScan mode, {
  Future<RawDatagramSocket> Function(int) bind = _bind,
}) {
  final seen = <String>{};
  final sockets = <RawDatagramSocket>[];
  late final StreamController<WmiDevice> events;
  Timer? deadline;
  Object? failure;
  var stopped = false;

  void stop() {
    if (stopped) return;
    stopped = true;
    deadline?.cancel();
    for (final socket in sockets) {
      socket.close();
    }
  }

  void finish() {
    if (stopped) return;
    stop();
    if (seen.isEmpty && failure != null) events.addError(failure!);
    unawaited(events.close());
  }

  Future<void> listen() async {
    deadline = Timer(mode.duration, finish);
    for (final port in [48437, 55555]) {
      try {
        final socket = await bind(port);
        if (stopped) {
          socket.close();
          return;
        }
        sockets.add(socket);
        socket.listen((event) {
          if (stopped || event != RawSocketEvent.read) return;
          final packet = socket.receive();
          if (packet == null) return;
          final host = packet.address.address;
          final device = WmiDevice.parse(packet.data, host);
          if (device != null && seen.add('$host:${device.port}')) {
            events.add(device);
          }
        }, onError: (Object error) => failure = error);
      } catch (error) {
        if (stopped) return;
        failure = error;
      }
    }
    if (sockets.isEmpty) finish();
  }

  events = StreamController<WmiDevice>(
    onListen: () => unawaited(listen()),
    onCancel: stop,
  );
  return events.stream;
}

Future<WmiLink> open(String host, int port) async {
  final socket = await Socket.connect(
    host,
    port,
    timeout: const Duration(seconds: 5),
  );
  socket.setOption(SocketOption.tcpNoDelay, true);
  return _TcpLink(socket);
}

final class _TcpLink implements WmiLink {
  _TcpLink(this._socket);
  final Socket _socket;
  final _decoder = WmiDecoder();

  @override
  Stream<List<int>> get messages => _socket.expand(_decoder.add);

  @override
  Future<void> write(List<int> bytes) {
    // The owner serializes requests. Add synchronously so Live revocation
    // can drop queued messages right up to the last transport boundary.
    _socket.add(bytes);
    return _socket.flush().timeout(const Duration(seconds: 5));
  }

  @override
  void close() => _socket.destroy();
}
