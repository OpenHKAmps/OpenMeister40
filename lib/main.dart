import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'licenses.dart';
import 'midi/transport.dart';
import 'session/workstation.dart';
import 'storage/catalog.dart';
import 'storage/display_preferences.dart';
import 'ui/browser_shell_stub.dart'
    if (dart.library.js_interop) 'ui/browser_shell_web.dart';
import 'ui/remote.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerProjectLicenses();
  runApp(const OpenMeister());
}

class OpenMeister extends StatefulWidget {
  const OpenMeister({super.key});
  @override
  State<OpenMeister> createState() => _OpenMeisterState();
}

class _OpenMeisterState extends State<OpenMeister> {
  final _preferences = DisplayPreferences();
  late Future<Workstation> _ready;

  @override
  void initState() {
    super.initState();
    // The web shell stays visible until the real library has opened. A
    // separate availability probe would miss private-mode and quota errors.
    if (kIsWeb) {
      final binding = WidgetsBinding.instance;
      binding.deferFirstFrame();
      _ready = _open().whenComplete(binding.allowFirstFrame);
    } else {
      _ready = _open();
    }
  }

  Future<Workstation> _open() async {
    final catalog = Catalog();
    try {
      await catalog.open();
    } catch (_) {
      catalog.dispose();
      reportLibraryFailure();
      rethrow;
    }
    try {
      await _preferences.open();
    } catch (_) {
      catalog.warnings.add(
        'Using display defaults. Saved preferences could not be read.',
      );
    }
    return Workstation(catalog, MidiTransport());
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'OpenMeister',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: Colors.blue,
      scaffoldBackgroundColor: Colors.black,
      appBarTheme: const AppBarTheme(backgroundColor: Color(0xff101010)),
    ),
    home: FutureBuilder(
      future: _ready,
      builder: (context, state) {
        if (state.hasError) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SelectableText(
                    kIsWeb
                        ? 'Couldn’t load the editor. Please try again.'
                        : 'Cannot open memories.\n${state.error}',
                  ),
                  TextButton(
                    onPressed: () => setState(() => _ready = _open()),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        }
        if (!state.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return Remote(studio: state.data!, preferences: _preferences);
      },
    ),
  );
}
