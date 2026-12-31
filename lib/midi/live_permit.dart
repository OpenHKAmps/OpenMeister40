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

  /// Send an eight-bit level on a verified wired route. The native field
  /// must also belong to this grant's frozen controller subset. Delay Time
  /// has a separate entry point and packed fields have no native grant.
  Future<void> sendNativeLevel(int field, int code) async {
    _check();
    if (!_route._wiredBeta ||
        !nativeLevelFields.contains(field) ||
        !controllers.contains(field)) {
      _route.revokeLive();
      throw StateError(
        'Native level does not match the wired Live permission.',
      );
    }
    // The codec range-checks the full integer before packing the two bytes.
    final message = List<int>.unmodifiable(GmSysex.writeParameter(field, code));
    await _route._write(message, live: this);
    _check();
  }

  /// Construct the Delay Time frame here so an editor
  /// cannot supply another parameter, address or command. The output queue
  /// rechecks this same grant and wired identity before driver handoff.
  Future<void> sendDelayTime(int code) async {
    _check();
    if (!_route._wiredBeta || !controllers.contains(4)) {
      _route.revokeLive();
      throw StateError(
        'Native Delay Time requires a verified GM40 Live route.',
      );
    }
    final message = GmSysex.writeParameter(4, code);
    await _route._write(message, live: this);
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
