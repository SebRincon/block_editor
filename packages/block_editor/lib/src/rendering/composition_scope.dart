import 'package:flutter/widgets.dart';

/// Pre-edit underline for the active rich-text renderer within a block.
/// A nested toggle's child has its own scope, independent of its summary.
class CompositionScope extends InheritedWidget {
  const CompositionScope({
    required this.blockId,
    required this.range,
    required super.child,
    super.key,
  });

  final String blockId;
  final TextRange range;

  static TextRange? rangeOf(BuildContext context, String blockId) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<CompositionScope>();
    if (scope == null ||
        scope.blockId != blockId ||
        !scope.range.isValid ||
        scope.range.isCollapsed) {
      return null;
    }
    return scope.range;
  }

  @override
  bool updateShouldNotify(CompositionScope oldWidget) =>
      oldWidget.blockId != blockId || oldWidget.range != range;
}
