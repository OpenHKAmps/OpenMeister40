import 'wmi.dart';

Never _unsupported() => throw UnsupportedError(
  'Browsers cannot open WMI-1 TCP sockets. Select a Web MIDI device instead.',
);

Stream<WmiDevice> scan(WmiScan mode) async* {
  _unsupported();
}

Future<WmiLink> open(String host, int port) async => _unsupported();
