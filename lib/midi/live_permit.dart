part of 'transport.dart';

/// A transient, single-channel Live session. Pass [send] to the editor and
/// [close] the grant as soon as the user turns Live off. A callback retained
/// by an old editor can never acquire the authority of a later session.
final class MidiLivePermit {
  MidiLivePermit._(this._route, this.channel, this.controllers, this._onRevoked)
    : routeRevision = _route.routeRevision;

  final MidiTransport _route;
  final int routeRevision;
  final int channel;
  final Set<int> controllers;
  final VoidCallback? _onRevoked;

  bool get active => identical(_route._live, this);

  /// Relinquish this grant without notifying its owner. Idempotent even if a
  /// replacement grant has been issued on the same route.
  void close() {
    if (active) _route._live = null;
  }

  /// Validate the immutable channel message before queuing. The transport
  /// repeats the authority check after every wait, immediately before output.
  Future<void> send(List<int> bytes) async {
    _check();
    final frozen = List<int>.unmodifiable(bytes);
    final cc = AmpMessage.decode(frozen);
    if (cc is! ControlChange ||
        cc.channel != channel ||
        !controllers.contains(cc.cc)) {
      if (active) _route.revokeLive();
      throw StateError('Control does not match the Live permission.');
    }
    _check();
    await _route._write(frozen, live: this);
    // Bytes already handed off cannot be recalled. Do not use a late
    // completion as permission to continue an interrupted audition.
    _check();
  }

  void _check() {
    if (!active ||
        routeRevision != _route.routeRevision ||
        !_route._canBeginLive ||
        _route.liveChannelMismatch(channel) != null) {
      throw StateError('Live MIDI permission expired.');
    }
  }
}
