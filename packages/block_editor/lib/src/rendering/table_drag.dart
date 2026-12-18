part of 'block_widgets.dart';

typedef _TableReorderCallbacks = ({
  GestureDragStartCallback start,
  GestureDragUpdateCallback update,
  GestureDragEndCallback end,
  GestureDragCancelCallback cancel,
});

class _TableReorderGrip extends StatelessWidget {
  const _TableReorderGrip({
    required this.axis,
    required this.color,
    required this.tooltipAnchor,
    required this.reorder,
  });

  final Alignment tooltipAnchor;
  final Axis axis;
  final Color color;
  final _TableReorderCallbacks? reorder;

  @override
  Widget build(BuildContext context) {
    final isRow = axis == Axis.vertical;
    return BlockEditorTooltip(
      message: isRow ? 'Drag to reorder row' : 'Drag to reorder column',
      anchorAlignment: tooltipAnchor,
      waitDuration: const Duration(milliseconds: 500),
      preferBelow: false,
      child: MouseRegion(
        cursor: reorder == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.grab,
        // Flutter can dispatch a pan end for an accepted drag on pointer
        // cancellation. Clear the preview before that callback can commit.
        child: Listener(
          onPointerCancel: (_) => reorder?.cancel(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: reorder?.start,
            onPanUpdate: reorder?.update,
            onPanEnd: reorder?.end,
            onPanCancel: reorder?.cancel,
            child: SizedBox(
              height: isRow ? _TableInlineControls.gripExtent : null,
              width: isRow ? null : _TableInlineControls.gripExtent,
              child: Icon(Icons.drag_indicator_rounded, size: 14, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// Slots are the distances the selected band travels as each neighbor
/// takes its old place. The grip itself can be far from the band center.
class _TableDrag {
  _TableDrag(this.axis, this.from, this.origin, List<Rect> bands, this.contents)
    : to = from,
      source = bands[from] {
    final reverse = !isRow && bands.first.left > bands.last.left;
    slots = [
      for (var i = 0; i < bands.length; i++)
        if (isRow)
          i < from ? bands[i].top - source.top : bands[i].bottom - source.bottom
        else if ((i < from) != reverse)
          bands[i].left - source.left
        else
          bands[i].right - source.right,
    ];
  }

  final Axis axis;
  final int from;
  final Offset origin;
  final Rect source;
  final Widget contents;
  final distance = ValueNotifier<double>(0);
  late final List<double> slots;
  int to;
  bool get isRow => axis == Axis.vertical;

  Rect at(double d) => source.translate(isRow ? 0 : d, isRow ? d : 0);

  int track(Offset position) {
    final delta = position - origin;
    distance.value = (isRow ? delta.dy : delta.dx).clamp(
      math.min(slots.first, slots.last),
      math.max(slots.first, slots.last),
    );
    // Advance at the neighbor's midpoint. Most moves stay in the same slot.
    final d = distance.value;
    var index = to;
    while (index + 1 < slots.length &&
        (slots[index + 1] - d).abs() < (slots[index] - d).abs()) {
      index++;
    }
    while (index > 0 &&
        (slots[index - 1] - d).abs() < (slots[index] - d).abs()) {
      index--;
    }
    return index;
  }
}

class _TableDragFeedback extends StatelessWidget {
  const _TableDragFeedback({
    required this.drag,
    required this.flipRow,
    required this.flipColumn,
  });

  final _TableDrag drag;
  final bool flipRow;
  final bool flipColumn;

  @override
  Widget build(BuildContext context) {
    final theme = BlockEditorThemeData.fromContext(context);
    final accent = theme.primary;
    final row = drag.isRow;
    final slot = drag.at(drag.slots[drag.to]);
    final lift = row
        ? Offset(flipRow ? 5 : -5, 0)
        : Offset(0, flipColumn ? 5 : -5);
    final edge = drag.slots[drag.to] < 0;
    final mark = row
        ? Rect.fromLTWH(
            slot.left,
            (edge ? slot.top : slot.bottom) - 1,
            slot.width,
            2,
          )
        : Rect.fromLTWH(
            (edge ? slot.left : slot.right) - 1,
            slot.top,
            2,
            slot.height,
          );

    return ExcludeSemantics(
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fromRect(
              rect: slot,
              child: ColoredBox(
                key: const ValueKey('table-drag-slot'),
                color: Color.alphaBlend(
                  accent.withValues(alpha: .13),
                  theme.background,
                ),
              ),
            ),
            // The insertion rule must never draw through the moving text.
            Positioned.fromRect(
              rect: mark,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
            ValueListenableBuilder<double>(
              valueListenable: drag.distance,
              child: DecoratedBox(
                key: const ValueKey('table-drag-preview'),
                decoration: BoxDecoration(
                  color: Color.alphaBlend(
                    accent.withValues(alpha: .08),
                    theme.popover,
                  ),
                  borderRadius: BorderRadius.circular(5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .22),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: accent.withValues(alpha: .82)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: RepaintBoundary(child: drag.contents),
                  ),
                ),
              ),
              builder: (context, value, child) => Positioned.fromRect(
                rect: drag.at(value).shift(lift),
                child: child!,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Portal contents paint above the workbench. Constrain drag feedback to
/// the document pane even if the table extends beyond its scroll viewport.
class _TableDragClip extends CustomClipper<Rect> {
  const _TableDragClip(this.bounds);
  final Rect bounds;

  @override
  Rect getClip(Size size) => bounds;

  @override
  bool shouldReclip(_TableDragClip oldClipper) => bounds != oldClipper.bounds;
}
