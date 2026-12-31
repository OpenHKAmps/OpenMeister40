import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef IncomingDocument = ({Uint8List bytes, String? name});

/// One engine has one native document channel. Each registration owns a fresh
/// queue. A replaced or disposed owner cannot consume waiting files, announce
/// a late result or unregister a newer handler. Already started catalog writes
/// finish normally.
final class DocumentReceiver {
  static const _channel = MethodChannel(
    'org.openhkamp.openmeister40/documents',
  );
  static Object? _owner;
  Object? _registration;

  void start({
    required bool gm36,
    required Future<String> Function(IncomingDocument) onOpen,
    required void Function(String) notice,
  }) {
    final platform = defaultTargetPlatform;
    if (_registration != null ||
        kIsWeb ||
        !const {
          TargetPlatform.android,
          TargetPlatform.iOS,
          TargetPlatform.macOS,
          TargetPlatform.linux,
          TargetPlatform.windows,
        }.contains(platform)) {
      return;
    }
    final registration = Object();
    _owner = _registration = registration;
    void announce(String message) {
      if (_owner == registration) notice(message);
    }

    Future<void> pending = Future.value();
    _channel.setMethodCallHandler((call) {
      final task = pending.then((_) async {
        if (_owner != registration) return;
        String message;
        try {
          message = switch (call.method) {
            'error' => call.arguments as String,
            'open' => await onOpen(
              _decode(call.arguments, platform: platform, gm36: gm36),
            ),
            _ => throw MissingPluginException(call.method),
          };
        } catch (error) {
          final kind = gm36 ? 'GM36 memory' : 'memory';
          message = 'Cannot import $kind. $error';
        }
        announce(message);
      });
      // A failing notice callback must not poison all later opens. The
      // individual call still returns its error to the host.
      pending = task.catchError((Object _) {});
      return task;
    });
    unawaited(_ready(announce));
  }

  static Future<void> _ready(void Function(String) notice) async {
    try {
      await _channel.invokeMethod<void>('ready');
    } on MissingPluginException {
      // A file picker remains available on hosts without a document receiver.
    } on PlatformException catch (error) {
      notice('Document receiver unavailable. ${error.message}');
    }
  }

  void dispose() {
    if (_registration != null && _owner == _registration) {
      _owner = null;
      _channel.setMethodCallHandler(null);
    }
    _registration = null;
  }

  /// On Windows the host sends only the display basename and data. Neither
  /// paths nor unlabeled buffers can select a text format. Reject a mismatched
  /// SysEx suffix before the picker's signature-based dispatch can override it.
  static IncomingDocument _decode(
    Object? args, {
    required TargetPlatform platform,
    required bool gm36,
  }) {
    const invalid = FormatException('Invalid incoming document');
    final windows = platform == TargetPlatform.windows;
    if (!windows && args is Uint8List) return (bytes: args, name: null);
    if ((!windows && !gm36) ||
        args is! Map ||
        args.length != 2 ||
        !args.containsKey('name')) {
      throw invalid;
    }
    final bytes = args['bytes'];
    final name = args['name'];
    if (bytes is! Uint8List || (name != null && name is! String)) throw invalid;
    if (windows) {
      if (name is! String ||
          name.length > 255 ||
          name.contains(RegExp(r'[\x00-\x1f<>:"/\\|?*]'))) {
        throw invalid;
      }
      final dot = name.lastIndexOf('.');
      // As with Library > Import, .gmp text has no model identifier. The
      // editor chosen by the user determines the two upper power positions.
      final extensions = gm36
          ? const {'gm36memory', 'gm36', 'gmp', 'syx'}
          : const {'gm40memory', 'gm40', 'gmp', 'syx'};
      final extension = name.substring(dot + 1).toLowerCase();
      if (dot <= 0 ||
          name.substring(0, dot).trim().isEmpty ||
          !extensions.contains(extension)) {
        throw const FormatException('Unsupported file type for this editor');
      }
      if (bytes.isNotEmpty && (bytes.first == 0xf0) != (extension == 'syx')) {
        throw const FormatException('File type and data disagree');
      }
    }
    return (bytes: bytes, name: name as String?);
  }
}
