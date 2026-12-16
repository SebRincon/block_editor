library;

import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';

/// Paints a stable highlight rectangle for a fully selected block.
///
/// Used by [BlockSelectionOverlay] when isCovered is true. Blocks that
/// are only partially covered — the start and end blocks of an
/// [ExpandedSelection] with inline-selectable content — are highlighted
/// inline by [RichTextRenderer] and do not use this painter.
///
/// When `paintOverContent` is false (prose), the fill is a **background**
/// layer so glyphs stay crisp. When true (code/table/media), it is a
/// **foreground** layer so opaque surfaces still show the wash.
class SelectionHighlightPainter extends CustomPainter {
  /// Creates a [SelectionHighlightPainter] with the given [color].
  const SelectionHighlightPainter({
    required this.color,
    required this.isCovered,
  });

  /// The color of the highlight rectangle.
  final Color color;

  /// Whether the highlight should be painted.
  final bool isCovered;

  @override
  void paint(Canvas canvas, Size size) {
    if (!isCovered || size.isEmpty) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
  }

  @override
  bool shouldRepaint(SelectionHighlightPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.isCovered != isCovered;
  }
}

/// Wraps a block widget and paints a full-width selection highlight when
/// the block is fully covered by the current selection.
///
/// [isCovered] must be computed by the parent from the current
/// [EditorSelection] and the flattened document order. [BlockSelectionOverlay]
/// is a pure presentation widget — it has no knowledge of document structure.
///
/// Fully covered blocks include:
/// - intermediate blocks of a multi-block [ExpandedSelection]
/// - structural blocks (code, table, media, …) that participate in a
///   multi-block selection (they have no partial inline highlight path)
///
/// The paint layer is kept in the tree even when [isCovered] is false so
/// toggling bulk selection does not swap render object types or perturb the
/// measured size of component blocks.
class BlockSelectionOverlay extends StatelessWidget {
  /// Creates a [BlockSelectionOverlay] for [child].
  ///
  /// [isCovered] is true when this block should receive a full-block wash.
  ///
  /// [highlightColor] defaults to a soft semi-transparent blue; hosts should
  /// pass [blockEditorSelectionFill] so opaque IDE colors stay readable.
  ///
  /// `paintOverContent` — false (default) paints **behind** text (prose);
  /// true paints **over** the child (opaque structural chrome).
  const BlockSelectionOverlay({
    super.key,
    required this.child,
    required this.isCovered,
    this.highlightColor = const Color(0x383B82F6),
    this.paintOverContent = false,
  });

  /// The block widget to wrap.
  final Widget child;

  /// Whether this block is fully covered by the current selection.
  final bool isCovered;

  /// The color of the full-width highlight rectangle.
  final Color highlightColor;

  /// When true, paint the wash above [child] (code/table/media). When false,
  /// paint under [child] so prose glyphs are not tinted/underexposed.
  final bool paintOverContent;

  @override
  Widget build(BuildContext context) {
    final painter = SelectionHighlightPainter(
      color: highlightColor,
      isCovered: isCovered,
    );
    return CustomPaint(
      painter: paintOverContent ? null : painter,
      foregroundPainter: paintOverContent ? painter : null,
      child: child,
    );
  }
}
