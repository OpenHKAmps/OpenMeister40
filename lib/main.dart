import 'package:material_ui/material_ui.dart';

import 'licenses.dart';
import 'midi/transport.dart';
import 'session/workstation.dart';
import 'storage/catalog.dart';
import 'storage/display_preferences.dart';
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

  Future<Workstation> _open() async {
    final catalog = Catalog();
    await catalog.open();
    try {
      await _preferences.open();
    } catch (_) {
      catalog.warnings.add(
        'Using display defaults. Saved preferences could not be read.',
      );
    }
    return Workstation(catalog, MidiTransport());
  }

  late Future<Workstation> _ready = _open();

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
                  SelectableText('Cannot open memories.\n${state.error}'),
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
