import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Preset picker over the amplifier face. Dimensions are in iPad points.
/// Slot numbers are zero-based internally and one-based on the display.
class PresetMenu extends StatefulWidget {
  const PresetMenu({
    super.key,
    required this.names,
    required this.slot,
    required this.onSelect,
  });

  final List<String> names;

  /// Null means no stored slot was identified on the current connection.
  final int? slot;
  final ValueChanged<int> onSelect;

  @override
  State<PresetMenu> createState() => _PresetMenuState();
}

class _PresetMenuState extends State<PresetMenu> {
  static const _rowHeight = 44.0;
  late final _scroll = ScrollController(
    initialScrollOffset:
        ((widget.slot ?? 0) - 3).clamp(0, widget.names.length) * _rowHeight,
  );

  int? _highlight;

  // Browsing the list must not recall a sound (or complete an armed Store)
  // until the user commits the highlighted row.
  KeyEventResult _navigate(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || widget.names.isEmpty) {
      return KeyEventResult.ignored;
    }
    final current = _highlight ?? widget.slot ?? -1;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent && current >= 0) widget.onSelect(current);
      return KeyEventResult.handled;
    }
    final end = widget.names.length - 1;
    final page = (_scroll.position.viewportDimension / _rowHeight)
        .floor()
        .clamp(1, widget.names.length);
    final next = switch (key) {
      LogicalKeyboardKey.arrowUp => current - 1,
      LogicalKeyboardKey.arrowDown => current + 1,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => end,
      LogicalKeyboardKey.pageUp => current - page,
      LogicalKeyboardKey.pageDown => current + page,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    final index = next.clamp(0, end);
    setState(() => _highlight = index);
    final top = index * _rowHeight;
    final bottom = top + _rowHeight - _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (bottom > _scroll.offset) {
      _scroll.jumpTo(bottom.clamp(0.0, _scroll.position.maxScrollExtent));
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      child: Focus(
        autofocus: true,
        onKeyEvent: _navigate,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Material(
              color: const Color(0xd818191d),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                controller: _scroll,
                itemExtent: _rowHeight,
                itemCount: widget.names.length,
                itemBuilder: (context, index) {
                  final selected = widget.slot == index;
                  final highlighted = _highlight == index;
                  return Semantics(
                    selected: selected,
                    button: true,
                    child: Ink(
                      color: highlighted
                          ? const Color(0x99344463)
                          : selected
                          ? const Color(0xb1490c0c)
                          : null,
                      child: InkWell(
                        canRequestFocus: false,
                        onTap: () => widget.onSelect(index),
                        child: Container(
                          alignment: Alignment.centerLeft,
                          margin: const EdgeInsets.only(left: 15),
                          decoration: const BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: Colors.black54),
                            ),
                          ),
                          child: Text(
                            '${index + 1}. ${widget.names[index].toUpperCase()}',
                            style: const TextStyle(
                              fontSize: 20,
                              color: Color(0xffff0000),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
