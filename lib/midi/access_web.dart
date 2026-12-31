import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('navigator.requestMIDIAccess')
external JSAny? get _requestMidiAccess;

/// Inspect the API without asking for permission or enumerating devices.
bool get hasMidiApi {
  try {
    return _requestMidiAccess.typeofEquals('function');
  } catch (_) {
    // A restricted browser can hide the property behind a throwing getter.
    return false;
  }
}

/// An access policy or user decision is different from a temporary MIDI
/// backend failure. Use the standard exception name, never localized text.
bool isMidiPermissionDenied(Object error) {
  final value = error as JSAny;
  if (!value.isA<web.DOMException>()) return false;
  final name = (value as web.DOMException).name;
  return name == 'SecurityError' || name == 'NotAllowedError';
}
