library;

import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';

/// Paints a stable highlight rectangle over a fully selected block.
///
/// Used by [BlockSelectionOverlay] when isCovered is true. Blocks that
/// are only partially covered — the start and end blocks of an
/// [ExpandedSelection] with inline-selectable content — are highlighted
/// inline by [RichTextRenderer] and do not use this painter.
///
/// The fill is painted as a **foreground** layer so opaque surfaces
/// (code fences, tables, media chrome) still show the selection wash.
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

/// Wraps a block widget and paints a full-width selection highlight over
/// it when the block is fully covered by the current selection.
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
  /// [highlightColor] defaults to a semi-transparent blue consistent with
  /// the inline highlight color used by [RichTextRenderer].
  const BlockSelectionOverlay({
    super.key,
    required this.child,
    required this.isCovered,
    this.highlightColor = const Color(0x663B82F6),
  });

  /// The block widget to wrap.
  final Widget child;

  /// Whether this block is fully covered by the current selection.
  final bool isCovered;

  /// The color of the full-width highlight rectangle.
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    // Foreground so the wash sits above opaque code/table/media surfaces.
    return CustomPaint(
      foregroundPainter: SelectionHighlightPainter(
        color: highlightColor,
        isCovered: isCovered,
      ),
      child: child,
    );
  }
}
