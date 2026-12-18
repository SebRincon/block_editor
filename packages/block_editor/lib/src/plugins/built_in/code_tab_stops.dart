import 'package:flutter/material.dart';

/// Keep one UTF-16 code unit per literal tab in both the editable paragraph
/// and highlighted text. Expanding to spaces would break selection and copy.
class FenceEditingController extends TextEditingController {
  FenceEditingController({required super.text});

  // Both text layers receive the same measured advance on each build.
  ({int size, double advance})? stops;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final span = super.buildTextSpan(
      context: context,
      style: style,
      withComposing: withComposing,
    );
    final tab = stops;
    if (tab == null || !text.contains('\t')) return span;
    return withTabStops(span, tab.size, tab.advance);
  }
}

/// Use the actual glyph advance, including fractional pixels and text scaling.
double cellWidth(TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: '0', style: style),
    textScaler: scaler,
    textDirection: TextDirection.ltr,
  )..layout();
  final advance = painter
      .getOffsetForCaret(const TextPosition(offset: 1), Rect.zero)
      .dx;
  painter.dispose();
  return advance;
}

TextSpan withTabStops(TextSpan root, int tabSize, double advance) {
  if (tabSize < 2) return root;
  // A syntax token or the start of an IME composing range may split a line.
  // Only a newline resets the column.
  var column = 0;
  void advanceBy(String value) {
    final newline = value.lastIndexOf('\n');
    if (newline < 0) {
      column += value.characters.length;
    } else {
      column = value.substring(newline + 1).characters.length;
    }
  }

  TextSpan visit(TextSpan span) {
    final text = span.text ?? '';
    final split = text.contains('\t');
    if (!split) {
      advanceBy(text);
      if (span.children == null) return span;
    }
    final children = <InlineSpan>[];
    if (split) {
      var start = 0;
      for (final match in '\t'.allMatches(text)) {
        final prefix = text.substring(start, match.start);
        if (prefix.isNotEmpty) {
          advanceBy(prefix);
          children.add(TextSpan(text: prefix));
        }
        final cells = tabSize - column % tabSize;
        children.add(
          TextSpan(
            text: '\t',
            style: TextStyle(letterSpacing: (cells - 1) * advance),
          ),
        );
        column += cells;
        start = match.end;
      }
      if (start < text.length) {
        final tail = text.substring(start);
        advanceBy(tail);
        children.add(TextSpan(text: tail));
      }
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      children.add(child is TextSpan ? visit(child) : child);
    }
    return TextSpan(
      text: split ? null : span.text,
      style: span.style,
      children: children,
      semanticsLabel: span.semanticsLabel,
      recognizer: span.recognizer,
    );
  }

  return visit(root);
}
