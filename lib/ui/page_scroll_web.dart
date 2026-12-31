import 'package:web/web.dart' as web;

/// Reserve wheel gestures for page navigation while the editor is clipped.
/// Check at input time, including at the end of the page, so resizing does
/// not rebuild the controls or turn a continuing scroll into a live edit.
bool get browserPageCanScroll {
  final page = web.document.scrollingElement;
  if (page == null) return true;
  // Pinch zoom can shrink what is visible without changing the page layout.
  final visible = web.window.visualViewport;
  return page.scrollHeight > (visible?.height.round() ?? page.clientHeight) ||
      page.scrollWidth > (visible?.width.round() ?? page.clientWidth);
}
