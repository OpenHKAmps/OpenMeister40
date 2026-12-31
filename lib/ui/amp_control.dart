import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'browser_shell_stub.dart'
    if (dart.library.js_interop) 'browser_shell_web.dart';

/// Focus and input behavior shared by the faceplate controls. Values are
/// updated relative to the drag origin, avoiding rounding loss for slow swipes.
class AmpControl extends StatefulWidget {
  const AmpControl({
    super.key,
    required this.label,
    required this.child,
    this.value,
    this.stepDescription,
    this.onTap,
    this.onHold,
    this.onReset,
    this.onAdjust,
    this.onDrag,
    this.onDragEnd,
  });

  final String label;
  final String? value;
  final String Function(int delta)? stepDescription;
  final Widget child;
  final VoidCallback? onTap, onHold, onDragEnd;

  /// Only continuous dials support returning to the bottom of the range.
  final VoidCallback? onReset;
  final ValueChanged<int>? onAdjust;
  final ValueChanged<double>? onDrag;

  @override
  State<AmpControl> createState() => _AmpControlState();
}

class _AmpControlState extends State<AmpControl> {
  bool _focus = false;
  // A recognizer participates in Flutter's gesture arena. Scrolling,
  // cancellation and secondary clicks cannot leave an armed timer behind.
  Widget _withHold(Widget child) {
    final hold = widget.onHold;
    if (hold == null) return child;
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                duration: const Duration(seconds: 3),
              ),
              (recognizer) => recognizer.onLongPress = hold,
            ),
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final adjust = widget.onAdjust;
    final drag = widget.onDrag;
    final hold = widget.onHold;
    final tap = widget.onTap;
    final reset = widget.onReset;
    // A stored tone in Compare is still readable. Keep its label and value
    // without exposing a button, slider, shortcut or gesture recognizer.
    if (adjust == null &&
        drag == null &&
        hold == null &&
        tap == null &&
        reset == null) {
      return Semantics(
        container: true,
        excludeSemantics: true,
        label: widget.label,
        value: widget.value,
        enabled: false,
        child: MouseRegion(
          cursor: SystemMouseCursors.basic,
          child: widget.child,
        ),
      );
    }
    // The native compact layout scrolls inside Flutter. An embedded desktop
    // panel can also scroll in its browser even without a Flutter Scrollable.
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    return Semantics(
      label: widget.label,
      value: widget.value,
      increasedValue: widget.stepDescription?.call(1),
      decreasedValue: widget.stepDescription?.call(-1),
      button: adjust == null,
      slider: adjust != null,
      onTap: tap,
      onLongPress: hold,
      customSemanticsActions: reset == null
          ? null
          : {const CustomSemanticsAction(label: 'Reset to minimum'): reset},
      onIncrease: adjust == null ? null : () => adjust(1),
      onDecrease: adjust == null ? null : () => adjust(-1),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.home, includeRepeats: false):
              ?reset,
          if (adjust != null)
            for (final (key, delta) in [
              (LogicalKeyboardKey.arrowUp, 1),
              (LogicalKeyboardKey.arrowDown, -1),
              (LogicalKeyboardKey.arrowLeft, -1),
              (LogicalKeyboardKey.arrowRight, 1),
            ])
              SingleActivator(key): () => adjust(delta),
          if (tap != null) ...{
            const SingleActivator(
              LogicalKeyboardKey.enter,
              includeRepeats: false,
            ): tap,
            const SingleActivator(
              LogicalKeyboardKey.space,
              includeRepeats: false,
            ): tap,
          },
          const SingleActivator(
            LogicalKeyboardKey.enter,
            shift: true,
            includeRepeats: false,
          ): ?hold,
        },
        child: FocusableActionDetector(
          mouseCursor: drag == null
              ? SystemMouseCursors.click
              : SystemMouseCursors.resizeUpDown,
          onShowFocusHighlight: (value) => setState(() => _focus = value),
          child: Listener(
            onPointerSignal: adjust == null || scrollable != null
                ? null
                : (event) {
                    if (event is PointerScrollEvent &&
                        event.scrollDelta.dy != 0 &&
                        !browserPageCanScroll) {
                      GestureBinding.instance.pointerSignalResolver.register(
                        event,
                        (_) {
                          adjust(-event.scrollDelta.dy.sign.toInt());
                        },
                      );
                    }
                  },
            child: _withHold(
              GestureDetector(
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onTap: tap,
                onDoubleTap: reset,
                onPanUpdate: drag == null
                    ? null
                    : (details) => drag(details.delta.dx - details.delta.dy),
                onPanEnd: drag == null ? null : (_) => widget.onDragEnd?.call(),
                onPanCancel: widget.onDragEnd,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: _focus ? Border.all(color: Colors.white) : null,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: ExcludeSemantics(child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
