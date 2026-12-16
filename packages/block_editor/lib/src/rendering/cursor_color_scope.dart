library;

import 'package:flutter/widgets.dart';

/// An [InheritedWidget] that carries the cursor color and width down to
/// RichTextRenderer without requiring any parameter threading through
/// BlockPlugin.build.
///
/// Placed in the widget tree by `BlockCursor` when a cursor should be shown.
/// RichTextRenderer reads from it in build via [maybeOf]. By default the color
/// is solid (static caret); a host may still animate opacity via a custom
/// `BlockCursor.animation`.
class CursorColorScope extends InheritedWidget {
  /// Creates a `CursorColorScope`.
  const CursorColorScope({
    super.key,
    required this.color,
    required this.cursorWidth,
    required super.child,
  });

  /// The cursor color (solid by default; opacity may be animated by a host).
  final Color color;

  /// The width of the caret in logical pixels.
  final double cursorWidth;

  /// Returns the nearest `CursorColorScope` ancestor, or null if none exists.
  static CursorColorScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CursorColorScope>();

  @override
  bool updateShouldNotify(CursorColorScope old) =>
      old.color != color || old.cursorWidth != cursorWidth;
}
