part of 'amp_session.dart';

/// Recovery probes establish reachability only. A retained draft is isolated
/// from spontaneous power-up reports and delayed input until explicit refresh.
extension _PanelRecovery on AmpSession {
  void _holdDraft() {
    _recoveredDraft = true;
    _refreshRequired = true;
    _havePanel = false;
    _panelAddress = null;
    _reportedSlot = null;
    _expectedProgram = null;
    _values[7] = defaultValues[7]!;
    _values[20] = defaultValues[20]!;
    _forgetPerformance();
    _forgetEffects();
    for (final cc in AmpSession._effectSwitch.values) {
      _switches[cc] = (_values[cc]!, EffectIndicatorSource.draft);
    }
  }

  void _interruptRecoveredRead() {
    _recoveryPanelReceived = false;
    if (_read == _Read.editBuffer) {
      _error = 'Program changed during panel read. Refresh the panel.';
      _finish();
    }
    if (_pair != null) _pairInterrupted = true;
    _announce();
  }

  bool _protectFromReport(GmFrame frame) {
    switch (frame.command) {
      case 0x40:
        if (!frame.isEditBuffer) {
          _interruptRecoveredRead();
        } else if (_read == _Read.editBuffer && _dispatched && !_answered) {
          // Stage explicit refresh too. A failed send after a synchronous
          // reply must leave the original draft intact.
          _stagedPanel = frame;
          _answer();
          _announce();
        }
        return true;
      case 0x04:
        if (frame.parameterId == 16) _interruptRecoveredRead();
        // Mute and STORE remain safety feedback, independent of the draft.
        return frame.parameterId != 80 && frame.parameterId != 9;
      default:
        return false;
    }
  }

  bool _protectFromChannel(AmpMessage event) {
    if (!omni && event.channel != channel) return true;
    if (event is ProgramChange || event is ControlChange && event.cc == 16) {
      _interruptRecoveredRead();
    }
    return event is! ControlChange || (event.cc != 80 && event.cc != 9);
  }
}
