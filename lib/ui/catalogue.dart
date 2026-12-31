import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../library/catalogue.dart';
import '../library/codec.dart';
import '../library/text_bank.dart';
import '../storage/catalog.dart';
import '../storage/exchange.dart';

/// Imports references without activating them, editing a draft or issuing MIDI.
class BankCatalogue extends StatefulWidget {
  const BankCatalogue({super.key, required this.catalog});
  final Catalog catalog;

  @override
  State<BankCatalogue> createState() => _BankCatalogueState();
}

class _BankCatalogueState extends State<BankCatalogue> {
  String? _busy;
  double? _progress;
  http.Client? _client;

  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(String name, Future<void> Function() operation) async {
    if (_busy != null) return;
    setState(() {
      _busy = name;
      _progress = null;
    });
    try {
      await operation();
    } catch (error) {
      _notice('Could not add $name. $error');
    } finally {
      _client?.close();
      _client = null;
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _save(Memory memory, String digest) async {
    if (!mounted) return;
    if (widget.catalog.hasReference(digest)) {
      _notice('This reference is already in the Library.');
      return;
    }
    await widget.catalog.addReference(memory, digest);
    _notice('Added ${memory.library.name} to the Library.');
  }

  Future<Uint8List?> _choose() async {
    final file = await openFile();
    if (file == null) return null;
    if (await file.length() > 4 * 1024 * 1024) {
      throw const FormatException('Memory exceeds 4 MiB.');
    }
    return file.readAsBytes();
  }

  Future<void> _import(ArtistBank bank, {required bool online}) =>
      _run(bank.name, () async {
        final Gm40Library library;
        if (online) {
          final client = _client = http.Client();
          library = await bank.download(client, (value) {
            if (mounted) setState(() => _progress = value);
          });
        } else {
          final bytes = await _choose();
          if (bytes == null) return;
          library = bank.verify(bytes);
        }
        await _save(Memory(library), bank.digest);
      });

  Future<void> _factory() => _run('Factory reference', () async {
    final bytes = await _choose();
    if (bytes == null || !mounted) return;
    final digest = sha256.convert(bytes).toString();
    final known = digest == communityFactoryHash;
    final name = known
        ? 'Factory presets (community)'
        : 'Factory reference (user file)';
    final Memory memory;
    if (bytes.isNotEmpty && bytes.first == 0xf0) {
      memory = fromDump(bytes, name);
    } else if (bytes.isNotEmpty && bytes.first == 0x62) {
      memory = Memory(Gm40Library.decode(bytes));
    } else {
      memory = Memory(TextBank.decode(bytes, name: name));
    }
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add factory reference?'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${memory.library.name} • 128 presets'),
            const SizedBox(height: 12),
            Text(
              known
                  ? 'Presets 1–90 match the names and tones in the official GM40Remote 1.1.1 tables. Those tables do not include presets 91–128.'
                  : 'This file passed format checks. Its factory origin is unverified.',
            ),
            const SizedBox(height: 12),
            SelectableText('SHA-256\n$digest'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add read-only'),
          ),
        ],
      ),
    );
    if (accepted == true) await _save(memory, digest);
  });

  Future<void> _copy(String url) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      _notice('Copied source link.');
    } catch (error) {
      _notice('Could not copy the link. $error');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: const Text('Preset catalogue')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: widget.catalog,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'References stay read-only in your Library. Duplicate one to edit it. Adding a memory leaves your current selection and amplifier unchanged.',
              ),
            ),
            ExpansionTile(
              leading: const Icon(Icons.folder_open),
              title: const Text('Factory presets'),
              subtitle: const Text('From your own file'),
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Choose a complete .gm40memory, .gm40 or SysEx bank. The manufacturer’s PDF is a visual guide only.',
                  ),
                ),
                Wrap(
                  children: [
                    TextButton.icon(
                      onPressed: _busy == null ? _factory : null,
                      icon: const Icon(Icons.file_open_outlined),
                      label: const Text('Choose bank'),
                    ),
                    TextButton(
                      onPressed: () => _copy(
                        'https://hughes-and-kettner.com/?jet_download=14a4b07fcb863dea805c3660e3bff70d7e5f28c9',
                      ),
                      child: const Text('Copy PDF link'),
                    ),
                  ],
                ),
                if (_busy == 'Factory reference')
                  const LinearProgressIndicator(),
              ],
            ),
            const Divider(),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Hughes & Kettner • Cloud of Tone\nDownload an artist’s bank directly from the manufacturer. If your browser blocks the download, copy the link and choose the saved file.',
              ),
            ),
            for (final bank in artistBanks) _artist(bank),
          ],
        ),
      ),
    ),
  );

  Widget _artist(ArtistBank bank) {
    final stored = widget.catalog.hasReference(bank.digest);
    final enabled = !stored && _busy == null;
    return ExpansionTile(
      key: ValueKey(bank.digest),
      title: Text(bank.name),
      subtitle: Text(
        stored
            ? 'In Library'
            : bank.namedCount == 0
            ? 'All 128 slots are unnamed'
            : '${bank.namedCount} named presets',
      ),
      leading: Icon(stored ? Icons.lock_outline : Icons.album_outlined),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SelectableText(
            'SHA-256\n${bank.digest}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (_busy == bank.name)
          LinearProgressIndicator(
            value: _progress,
            semanticsLabel: 'Importing ${bank.name}',
          ),
        Wrap(
          children: [
            if (!stored)
              TextButton.icon(
                onPressed: enabled ? () => _import(bank, online: true) : null,
                icon: const Icon(Icons.download),
                label: const Text('Download'),
              ),
            if (!stored)
              TextButton(
                onPressed: enabled ? () => _import(bank, online: false) : null,
                child: const Text('Choose file'),
              ),
            TextButton(
              onPressed: () => _copy(bank.url.toString()),
              child: const Text('Copy link'),
            ),
          ],
        ),
      ],
    );
  }
}
