import 'package:material_ui/material_ui.dart';

import '../amp/parameters.dart';

/// Searchable offline workflows, physical controls and MIDI reference.
/// Opening or searching this route never touches a MIDI connection.
class GuideSearch extends StatefulWidget {
  const GuideSearch({super.key, required this.title, required this.topics});
  final String title;
  final List<GuideTopic> topics;

  @override
  State<GuideSearch> createState() => _GuideSearchState();
}

class _GuideSearchState extends State<GuideSearch> {
  final _search = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter(String value) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final matches = _searchTopics(widget.topics, _search.text);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xff151515),
        foregroundColor: Colors.white,
        title: Text(widget.title),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SearchBar(
                    controller: _search,
                    leading: const Icon(Icons.search),
                    hintText: 'Search topics or CC 31',
                    onChanged: _filter,
                    trailing: [
                      if (_search.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _search.clear();
                            _filter('');
                          },
                          icon: const Icon(Icons.clear),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: matches.isEmpty
                      ? const Center(
                          child: Text(
                            'No matching topics',
                            style: TextStyle(color: Colors.white),
                          ),
                        )
                      : ListView.separated(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                          itemCount: matches.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 32,
                            color: Color(0xff223e5e),
                          ),
                          itemBuilder: (_, index) => matches[index],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// A controller address is an exact lookup, independent of other numbers
// mentioned in its description. Leave mixed text like “bank 1” searchable.
final _controllerToken = RegExp(r'(?:^|\s)(?:cc\s*#?\s*|#)([0-9]+)\b');
// Keep “reset” distinct from “preset” while retaining partial topic searches.
final _reset = RegExp(r'\breset');
final _onlyDigits = RegExp(r'^[0-9]+$');

List<GuideTopic> _searchTopics(List<GuideTopic> topics, String query) {
  var text = query.trim().toLowerCase();
  if (text.isEmpty) return topics;
  int? cc;
  final token = _controllerToken.firstMatch(text);
  if (token != null) {
    cc = int.tryParse(token[1]!);
    if (cc == null) return const [];
    text = text.replaceRange(token.start, token.end, ' ').trim();
  } else if (_onlyDigits.hasMatch(text)) {
    cc = int.tryParse(text);
    if (cc == null) return const [];
    text = '';
  }
  final terms = text.isEmpty ? const <String>[] : text.split(RegExp(r'\s+'));
  return [
    for (final topic in topics)
      if ((cc == null || topic.cc == cc) && topic.matches(terms)) topic,
  ];
}

class GuideTopic extends StatelessWidget {
  const GuideTopic(this.title, this.source, this.body, {super.key, this.cc});

  factory GuideTopic.controller(
    AmpParameter parameter,
    String source, {
    String? note,
  }) {
    final ranges = _ranges(parameter);
    return GuideTopic(
      'CC ${parameter.cc} · ${parameter.label}',
      source,
      note == null ? ranges : '$ranges\n\n$note',
      cc: parameter.cc,
    );
  }

  final String title;
  final String source;
  final String body;
  final int? cc;

  String get index => '$title $source $body'.toLowerCase();

  bool matches(List<String> terms) {
    final text = index;
    return terms.every(
      (term) => term == 'reset' ? _reset.hasMatch(text) : text.contains(term),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: const TextStyle(
              color: Color(0xff69baff),
              fontSize: 19,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 6),
        SelectableText(
          body,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          source,
          style: const TextStyle(color: Colors.white60, fontSize: 13),
        ),
      ],
    );
  }
}

/// Derive inclusive input sectors from the same decoder used by the editor.
/// Representative output values (for example 31 for 1 W) are not boundaries.
String _ranges(AmpParameter parameter) {
  final lines = <String>[];
  if (parameter.choices.isEmpty) {
    lines.add('Continuous MIDI values from 0 to 127.');
  } else {
    var start = 0;
    for (var raw = 1; raw <= 128; raw++) {
      if (raw == 128 || parameter.indexFor(raw) != parameter.indexFor(start)) {
        lines.add('$start–${raw - 1}  ${parameter.display(start)}');
        start = raw;
      }
    }
  }
  return lines.join('\n');
}
