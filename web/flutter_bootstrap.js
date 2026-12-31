{{flutter_js}}
{{flutter_build_config}}

// Embed the application once. Browser resizing moves the surrounding page
// without reallocating the Flutter canvas or rebuilding the controls.
const editor = document.getElementById('editor');
// Only the tab that acquired the Web Lock needs the full scrollable area.
editor.hidden = false;
editor.addEventListener('wheel', event => {
  // Leave browser zoom and horizontal scrolling to the browser, including
  // when the cursor is over a knob that normally accepts wheel adjustment.
  if (event.ctrlKey || event.metaKey || event.shiftKey || event.deltaX) {
    event.stopPropagation();
  }
}, { capture: true, passive: true });

_flutter.loader.load({ config: { hostElement: editor } });
