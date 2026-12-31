part of 'transport.dart';

/// A one-shot challenge on an eligible GM40 route. Driver handoff and reply
/// can arrive in either order. Neither is enough on its own. A replacement
/// check has a different object identity even if the port ID is unchanged.
final class _WiredCheck {
  _WiredCheck(this.route) {
    _timer = Timer(const Duration(seconds: 8), _fail);
  }

  final MidiTransport route;
  late Timer _timer;
  bool _delivered = false;
  int? _panelAddress;
  bool awaitingIdentity = false;
  GmIdentity? _reply;

  void cancel() => _timer.cancel();

  void _fail([String reason = 'Amp check interrupted']) {
    if (identical(route._check, this)) {
      route._firstPanel = false;
      route.forgetPanel(reason);
    }
  }

  void panel(int address) {
    if (_panelAddress != null) return _fail();
    _panelAddress = address;
    route._outputCheckNeeded = false;
    _advance();
  }

  void identity(GmIdentity reply) {
    if (!awaitingIdentity || _reply != null) return _fail();
    _reply = reply;
    _advance();
  }

  void delivered() {
    _delivered = true;
    _advance();
  }

  void _advance() {
    if (!identical(route._check, this) ||
        !_delivered ||
        _panelAddress == null) {
      return;
    }
    if (!route.canCheckIdentity) return _fail();
    if (!awaitingIdentity) {
      _delivered = false;
      // A driver may synchronously echo a response during write(). Leave
      // the incoming stream callback before starting the second request.
      scheduleMicrotask(_inquire);
    } else if (_reply != null) {
      cancel();
      route._check = null;
      route._firstPanel = false;
      route._panelAddress = _panelAddress;
      route._identity = _reply;
      route._retry.reset();
      route._notify();
    }
  }

  Future<void> _inquire() async {
    if (!identical(route._check, this)) return;
    if (!route.canCheckIdentity || route._permit != null) return _fail();
    cancel();
    _timer = Timer(
      const Duration(seconds: 3),
      () => _fail('Identity timed out'),
    );
    awaitingIdentity = true;
    try {
      await route._write(
        List<int>.unmodifiable(GmIdentity.request()),
        identity: this,
      );
      delivered();
    } catch (_) {
      // Transport failures already invalidate the connection. No retry.
      _fail();
    }
  }
}
