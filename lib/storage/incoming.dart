import 'catalog.dart';
import 'document_receiver.dart';
import 'exchange.dart';

/// Always append a separate record. An open or drop must not change the
/// current editor buffer, overwrite a namesake or send MIDI.
final class IncomingMemories {
  final _receiver = DocumentReceiver();

  void start(Catalog catalog, void Function(String) notice) {
    _receiver.start(
      gm36: false,
      notice: notice,
      onOpen: (document) async {
        final memory = decodeMemoryDocument(
          document.bytes,
          document.name ?? 'Incoming backup',
        );
        final saved = await catalog.addImported(memory, activate: false);
        return 'Imported “${saved.library.name}” into Library.';
      },
    );
  }

  void dispose() => _receiver.dispose();
}
