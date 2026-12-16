library;

import 'package:flutter/material.dart';
import 'package:block_editor/block_editor.dart';

/// Draws a static caret for the block identified by [blockId].
///
/// [BlockCursor] passes a solid [cursorColor] into its [child] subtree via
/// [CursorColorScope]. Every [RichTextRenderer] in the subtree paints its own
/// caret when [selection] is a [CollapsedSelection] pointing at its block.
///
/// The caret is intentionally **non-blinking** (Notion-style solid bar). An
/// optional external [animation] is still accepted for hosts that want a
/// custom blink, but the default is a static full-opacity cursor.
class BlockCursor extends StatelessWidget {
  /// Creates a [BlockCursor] for the block identified by [blockId].
  const BlockCursor({
    super.key,
    required this.blockId,
    required this.delta,
    required this.selection,
    this.baseStyle,
    this.cursorColor = const Color(0xFF000000),
    this.cursorWidth = 2.0,
    this.animation,

    /// Retained for API compatibility; ignored when [animation] is null
    /// (static caret). Used only when a host supplies a custom [animation].
    this.blinkDuration = const Duration(milliseconds: 1060),
    this.child,
  });

  /// The id of the block this cursor belongs to.
  final String blockId;

  /// The inline content of the block.
  final TextDelta delta;

  /// The current editor selection.
  final EditorSelection selection;

  /// Unused — retained for API compatibility. Each [RichTextRenderer] uses
  /// its own [baseStyle].
  final TextStyle? baseStyle;

  /// The solid color of the cursor line.
  final Color cursorColor;

  /// The width of the cursor line in logical pixels.
  final double cursorWidth;

  /// Optional host-driven opacity animation. When null, the caret is static.
  final Animation<double>? animation;

  /// Unused by the static default path; kept for API compatibility.
  final Duration blinkDuration;

  /// The subtree to render beneath the cursor.
  final Widget? child;

  bool get _shouldShowCursor {
    final sel = selection;
    if (sel is! CollapsedSelection) return false;
    return sel.point.blockId == blockId;
  }

  @override
  Widget build(BuildContext context) {
    final child =
        this.child ??
        RichTextRenderer(
          delta: delta,
          blockId: blockId,
          selection: selection,
          baseStyle: baseStyle,
        );

    if (!_shouldShowCursor) return child;

    final animation = this.animation;
    if (animation == null) {
      // Solid, non-blinking caret (Notion-style).
      return CursorColorScope(
        color: cursorColor,
        cursorWidth: cursorWidth,
        child: child,
      );
    }

    return AnimatedBuilder(
      animation: animation,
      builder: (_, inner) {
        final t = Curves.easeInOut.transform(animation.value.clamp(0.0, 1.0));
        final alpha = 0.22 + (0.78 * t);
        return CursorColorScope(
          color: cursorColor.withValues(alpha: alpha),
          cursorWidth: cursorWidth,
          child: inner!,
        );
      },
      child: child,
    );
  }
}

/// Provides public access to [CursorPainter] for external test use.
///
/// The actual cursor painting is performed by _InlineCursorPainter inside
/// [RichTextRenderer]. This class is retained for API compatibility with
/// existing tests.
class CursorPainter extends CustomPainter {
  /// Creates a [CursorPainter]. Prefer using [RichTextRenderer] with
  /// [cursorColor] for cursor rendering.
  CursorPainter({
    required this.delta,
    required this.cursorOffset,
    this.baseStyle,
    required this.cursorColor,
    required this.cursorWidth,
  });

  /// The inline content used for layout measurement.
  final TextDelta delta;

  /// The character offset at which to draw the caret.
  final int cursorOffset;

  /// The base text style for measurement.
  final TextStyle? baseStyle;

  /// The color of the caret.
  final Color cursorColor;

  /// The width of the caret in logical pixels.
  final double cursorWidth;

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool shouldRepaint(CursorPainter old) => false;
}
