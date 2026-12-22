library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show
        DragStartBehavior,
        GestureBinding,
        PointerCancelEvent,
        PointerDownEvent,
        PointerMoveEvent,
        PointerScrollEvent,
        PointerUpEvent,
        kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderTable;
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:block_editor/block_editor.dart';
import 'embedded_document_editing.dart';
import 'embedded_text_editing_shortcuts.dart';
import 'editor_span_builder.dart';
import 'source_syntax_highlighter.dart';
import 'table_reorder.dart';

part 'table_drag.dart';

InputDecoration _embeddedTextFieldDecoration({
  EdgeInsetsGeometry contentPadding = EdgeInsets.zero,
  String? hintText,
  TextStyle? hintStyle,
  bool isCollapsed = false,
}) {
  return InputDecoration(
    isDense: true,
    isCollapsed: isCollapsed,
    filled: false,
    fillColor: Colors.transparent,
    hoverColor: Colors.transparent,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
    contentPadding: contentPadding,
    hintText: hintText,
    hintStyle: hintStyle,
  );
}

double _textLineHeight(TextStyle style) {
  final fontSize = style.fontSize ?? 16;
  return fontSize * (style.height ?? 1.0);
}

/// Longest single-line width of [text] under [style] (for shrink-wrapping cards).
/// Measures the longest line width for shrink-wrapped block surfaces.
///
/// Large fences: pick the longest lines by character length first (cheap),
/// then run [TextPainter] only on a small candidate set. Caps work on
/// promote frames after deferred scroll.
double measureLongestLineWidth(
  String text,
  TextStyle style, {
  int maxLinesToMeasure = 24,
}) {
  if (text.isEmpty) {
    final painter = TextPainter(
      text: TextSpan(text: ' ', style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return painter.width;
  }
  final lines = text.split('\n');
  // Rank by UTF-16 length — good enough for monospace-ish fence width.
  final ranked = List<int>.generate(lines.length, (i) => i)
    ..sort((a, b) => lines[b].length.compareTo(lines[a].length));
  final take = math.min(maxLinesToMeasure, ranked.length);
  var maxWidth = 0.0;
  for (var i = 0; i < take; i++) {
    final line = lines[ranked[i]];
    final painter = TextPainter(
      text: TextSpan(text: line.isEmpty ? ' ' : line, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    if (painter.width > maxWidth) maxWidth = painter.width;
  }
  return maxWidth;
}

/// Pins a decorated block surface to [preferredWidth] (capped by parent max),
/// instead of stretching the full document column.
///
/// Prefer a pre-measured width over [IntrinsicWidth] — many block surfaces
/// embed [TextField]/[LayoutBuilder], which cannot report intrinsics.
Widget contentWidthBlockSurface({
  required Widget child,
  required double preferredWidth,
  AlignmentGeometry alignment = AlignmentDirectional.centerStart,
  double minWidth = 120,
}) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final width = math.min(
        math.max(minWidth, preferredWidth),
        constraints.maxWidth,
      );
      // Fill the list row (Expanded gives full width) but pin the card to the
      // start edge so shrink-wrapped surfaces left-align with prose.
      return Align(
        alignment: alignment,
        child: SizedBox(width: width, child: child),
      );
    },
  );
}

TextStyle _sourceEditorTextStyle(
  BuildContext context,
  MarkdownDocumentThemeData markdownTheme,
) {
  final configuredStyle = BlockEditorScope.maybeOf(
    context,
  )?.sourceEditingConfig?.textStyle;
  final editorTheme = BlockEditorThemeData.fromContext(context);
  final themeMono = editorTheme.monoStyle;
  final body = markdownTheme.paragraphStyle;
  final base =
      configuredStyle ??
      themeMono.copyWith(
        fontFamily: themeMono.fontFamily ?? 'monospace',
        fontFamilyFallback:
            themeMono.fontFamilyFallback ?? const <String>['monospace'],
        letterSpacing: 0,
      );
  // Match prose body size; keep mono family from host/theme.
  return base.copyWith(
    color: base.color ?? markdownTheme.codeBlockForeground,
    fontSize: markdownTheme.fileLayout
        ? markdownTheme.inlineCodeStyle.fontSize
        : body.fontSize ?? base.fontSize ?? 16,
    height: body.height ?? base.height ?? 1.58,
    letterSpacing: 0,
  );
}

TextStyle _sourceLabelTextStyle(TextStyle sourceStyle, Color color) {
  return TextStyle(
    fontFamily: sourceStyle.fontFamily,
    fontFamilyFallback: sourceStyle.fontFamilyFallback,
    fontSize: 12,
    color: color,
    height: 1,
    letterSpacing: 0,
  );
}

Color _effectiveCursorColor(
  BuildContext context,
  BlockEditorThemeData editorTheme,
) {
  return BlockEditorScope.maybeOf(context)?.cursorColor ?? editorTheme.cursor;
}

Color _effectiveSelectionColor(
  BuildContext context,
  BlockEditorThemeData editorTheme,
) {
  return BlockEditorScope.maybeOf(context)?.selectionColor ??
      editorTheme.selection;
}

TextSelectionThemeData _embeddedTextSelectionTheme(
  BuildContext context,
  BlockEditorThemeData editorTheme,
) {
  final cursor = _effectiveCursorColor(context, editorTheme);
  final selection = blockEditorSelectionFill(
    _effectiveSelectionColor(context, editorTheme),
  );
  return TextSelectionThemeData(
    cursorColor: cursor,
    selectionColor: selection,
    selectionHandleColor: cursor,
  );
}

TextSpan _highlightEmbeddedSource(
  BuildContext context, {
  required String blockId,
  required String source,
  required String language,
  required TextStyle baseStyle,
}) {
  final editorTheme = BlockEditorThemeData.fromContext(context);
  final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
  final highlighter = BlockEditorScope.maybeOf(
    context,
  )?.sourceEditingConfig?.highlighter;
  if (highlighter != null) {
    try {
      return highlighter(
        BlockSourceHighlightRequest(
          blockId: blockId,
          source: source,
          language: language,
          baseStyle: baseStyle,
          editorTheme: editorTheme,
          markdownTheme: markdownTheme,
        ),
      );
    } catch (_) {
      // Embedded source highlighting is decorative. Keep editing available if a
      // host highlighter rejects a language or is not warmed up yet.
    }
  }
  return buildHighlightedSourceSpan(
    source,
    language: language,
    baseStyle: baseStyle,
    editorTheme: editorTheme,
    markdownTheme: markdownTheme,
  );
}

Widget _offsetMarker(double dy, Widget child) {
  if (dy == 0) return child;
  return Transform.translate(offset: Offset(0, dy), child: child);
}

/// Resolves the caret offset for a tap at [globalPosition] over the rich text
/// rendered under `key`.
///
/// Exposed so block widgets outside this library (toggle summaries, custom
/// plugins) can host editor-driven text lines with a working caret.
({int offset, TextAffinity affinity}) resolveBlockTapOffset({
  required GlobalKey textKey,
  required Offset globalPosition,
  required TextDelta delta,
  required TextStyle baseStyle,
  Map<String, String> variables = const {},
  TextAlign textAlign = TextAlign.left,
}) => _resolveOffset(
  textKey,
  globalPosition,
  delta,
  baseStyle,
  variables,
  textAlign,
);

({int offset, TextAffinity affinity}) _resolveOffset(
  GlobalKey key,
  Offset globalPosition,
  TextDelta delta,
  TextStyle baseStyle,
  Map<String, String> variables, [
  TextAlign textAlign = TextAlign.left,
]) {
  final renderBox = key.currentContext?.findRenderObject() as RenderBox?;
  if (renderBox == null) {
    return (offset: 0, affinity: TextAffinity.downstream);
  }

  final context = key.currentContext!;
  final localPosition = renderBox.globalToLocal(globalPosition);
  final constrainedWidth = renderBox.size.width;
  final renderedHeight = renderBox.size.height;
  final effectiveBase = resolveBlockEditorTextStyle(context, baseStyle);
  final markdownTheme = MarkdownDocumentThemeData.fromContext(context);

  final span = buildMeasurementSpan(
    delta,
    effectiveBase,
    variables,
    markdownTheme,
  );
  final painter = TextPainter(
    text: span,
    textAlign: textAlign,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    textHeightBehavior: blockEditorTextHeightBehavior,
  )..layout(maxWidth: constrainedWidth);

  final scale = renderedHeight > 0 && painter.height > 0
      ? painter.height / renderedHeight
      : 1.0;
  final scaledPosition = Offset(localPosition.dx, localPosition.dy * scale);

  final visualPosition = painter.getPositionForOffset(scaledPosition);
  return (
    offset: visualToModelOffset(delta, visualPosition.offset, variables),
    affinity: visualPosition.affinity,
  );
}

TextAlign _textAlignForAttributes(Map<String, dynamic> attributes) {
  final value = attributes['textAlign']?.toString();
  return switch (value) {
    'center' => TextAlign.center,
    'right' || 'end' => TextAlign.right,
    _ => TextAlign.left,
  };
}

AlignmentDirectional _blockAlignmentForAttributes(
  Map<String, dynamic> attributes,
) {
  final value = attributes['textAlign']?.toString();
  return switch (value) {
    'center' => AlignmentDirectional.topCenter,
    'right' || 'end' => AlignmentDirectional.topEnd,
    _ => AlignmentDirectional.topStart,
  };
}

CrossAxisAlignment _crossAxisAlignmentForAttributes(
  Map<String, dynamic> attributes,
) {
  final value = attributes['textAlign']?.toString();
  return switch (value) {
    'center' => CrossAxisAlignment.center,
    'right' || 'end' => CrossAxisAlignment.end,
    _ => CrossAxisAlignment.start,
  };
}

/// A paragraph block widget.
class ParagraphWidget extends StatefulWidget {
  /// Creates a [ParagraphWidget] for the block identified by [blockId].
  const ParagraphWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.attributes = const {},
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<ParagraphWidget> createState() => _ParagraphWidgetState();
}

class _ParagraphWidgetState extends State<ParagraphWidget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final baseStyle = markdownTheme.paragraphStyle;
    final textAlign = _textAlignForAttributes(widget.attributes);
    final isEmpty = widget.delta.plainText.isEmpty;
    final readOnly = BlockEditorScope.maybeOf(context)?.readOnly ?? false;
    // Notion-style: only the *focused* empty paragraph shows the slash hint.
    // Showing it on every blank line (after Enter) clutters the surface and
    // reads as "hints instead of clean new lines".
    final isFocusedEmpty =
        isEmpty &&
        !readOnly &&
        widget.selection is CollapsedSelection &&
        (widget.selection as CollapsedSelection).point.blockId ==
            widget.blockId;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
            textAlign,
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: SizedBox(
          width: double.infinity,
          // Keep a line-box height for empty paragraphs so taps hit.
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight:
                  (baseStyle.fontSize ?? 16) * (baseStyle.height ?? 1.58),
            ),
            child: Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                if (isFocusedEmpty)
                  IgnorePointer(
                    child: Text(
                      "Type '/' for commands",
                      style: baseStyle.copyWith(
                        color: Color.alphaBlend(
                          editorTheme.foreground.withValues(alpha: 0.72),
                          editorTheme.background,
                        ),
                      ),
                    ),
                  ),
                RichTextRenderer(
                  key: _textKey,
                  delta: widget.delta,
                  blockId: widget.blockId,
                  selection: widget.selection,
                  baseStyle: baseStyle,
                  textAlign: textAlign,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A heading level 1 block widget.
class H1Widget extends StatefulWidget {
  /// Creates an [H1Widget] for the block identified by [blockId].
  const H1Widget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.attributes = const {},
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<H1Widget> createState() => _H1WidgetState();
}

class _H1WidgetState extends State<H1Widget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.heading1Style;
    final textAlign = _textAlignForAttributes(widget.attributes);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
            textAlign,
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: SizedBox(
          width: double.infinity,
          child: RichTextRenderer(
            key: _textKey,
            delta: widget.delta,
            blockId: widget.blockId,
            selection: widget.selection,
            baseStyle: baseStyle,
            textAlign: textAlign,
          ),
        ),
      ),
    );
  }
}

/// A heading level 2 block widget.
class H2Widget extends StatefulWidget {
  /// Creates an [H2Widget] for the block identified by [blockId].
  const H2Widget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.attributes = const {},
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<H2Widget> createState() => _H2WidgetState();
}

class _H2WidgetState extends State<H2Widget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.heading2Style;
    final textAlign = _textAlignForAttributes(widget.attributes);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
            textAlign,
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: SizedBox(
          width: double.infinity,
          child: RichTextRenderer(
            key: _textKey,
            delta: widget.delta,
            blockId: widget.blockId,
            selection: widget.selection,
            baseStyle: baseStyle,
            textAlign: textAlign,
          ),
        ),
      ),
    );
  }
}

/// A heading level 3 block widget.
class H3Widget extends StatefulWidget {
  /// Creates an [H3Widget] for the block identified by [blockId].
  const H3Widget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.attributes = const {},
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<H3Widget> createState() => _H3WidgetState();
}

class _H3WidgetState extends State<H3Widget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.heading3Style;
    final textAlign = _textAlignForAttributes(widget.attributes);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
            textAlign,
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: SizedBox(
          width: double.infinity,
          child: RichTextRenderer(
            key: _textKey,
            delta: widget.delta,
            blockId: widget.blockId,
            selection: widget.selection,
            baseStyle: baseStyle,
            textAlign: textAlign,
          ),
        ),
      ),
    );
  }
}

/// A heading level 4 block widget.
class H4Widget extends StatefulWidget {
  /// Creates an [H4Widget] for the block identified by [blockId].
  const H4Widget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.attributes = const {},
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<H4Widget> createState() => _H4WidgetState();
}

class _H4WidgetState extends State<H4Widget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.heading4Style;
    final textAlign = _textAlignForAttributes(widget.attributes);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
            textAlign,
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: SizedBox(
          width: double.infinity,
          child: RichTextRenderer(
            key: _textKey,
            delta: widget.delta,
            blockId: widget.blockId,
            selection: widget.selection,
            baseStyle: baseStyle,
            textAlign: textAlign,
          ),
        ),
      ),
    );
  }
}

/// A heading level 5 block widget.
class H5Widget extends StatefulWidget {
  /// Creates an [H5Widget] for the block identified by [blockId].
  const H5Widget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.attributes = const {},
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<H5Widget> createState() => _H5WidgetState();
}

class _H5WidgetState extends State<H5Widget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.heading5Style;
    final textAlign = _textAlignForAttributes(widget.attributes);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
            textAlign,
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: SizedBox(
          width: double.infinity,
          child: RichTextRenderer(
            key: _textKey,
            delta: widget.delta,
            blockId: widget.blockId,
            selection: widget.selection,
            baseStyle: baseStyle,
            textAlign: textAlign,
          ),
        ),
      ),
    );
  }
}

/// A heading level 6 block widget.
class H6Widget extends StatefulWidget {
  /// Creates an [H6Widget] for the block identified by [blockId].
  const H6Widget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.attributes = const {},
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<H6Widget> createState() => _H6WidgetState();
}

class _H6WidgetState extends State<H6Widget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.heading6Style;
    final textAlign = _textAlignForAttributes(widget.attributes);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
            textAlign,
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: SizedBox(
          width: double.infinity,
          child: RichTextRenderer(
            key: _textKey,
            delta: widget.delta,
            blockId: widget.blockId,
            selection: widget.selection,
            baseStyle: baseStyle,
            textAlign: textAlign,
          ),
        ),
      ),
    );
  }
}

/// A bullet list item block widget.
class BulletListWidget extends StatefulWidget {
  /// Creates a [BulletListWidget] for the block identified by [blockId].
  const BulletListWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.attributes,
    required this.onEvent,
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// The block attributes. Used to read the indent level.
  final Map<String, dynamic> attributes;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<BulletListWidget> createState() => _BulletListWidgetState();
}

// Keep each marker on the first line even when the list text wraps.
// A long ordinal scales down within the gutter instead of moving the text.
Widget _listMarker(
  BuildContext context,
  MarkdownDocumentThemeData theme, {
  required Widget child,
  required double offset,
  bool ordered = false,
  bool task = false,
}) {
  final style = theme.paragraphStyle;
  if (theme.fileLayout) {
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize ?? 16) *
        (style.height ?? 1.5);
    return SizedBox(
      width: theme.listMarkerWidth,
      height: line,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 8),
        child: Center(
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        ),
      ),
    );
  }
  if (task) {
    return SizedBox(
      width: theme.listMarkerWidth,
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: Padding(
          padding: EdgeInsets.only(top: offset),
          child: child,
        ),
      ),
    );
  }
  return Padding(
    padding: EdgeInsetsDirectional.only(end: ordered ? 4 : 0),
    child: SizedBox(
      width: theme.listMarkerWidth + (ordered ? 4 : 0),
      height: _textLineHeight(style),
      child: _offsetMarker(
        offset,
        Align(
          alignment: ordered
              ? AlignmentDirectional.centerEnd
              : Alignment.center,
          child: child,
        ),
      ),
    ),
  );
}

class _BulletListWidgetState extends State<BulletListWidget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final indent = (widget.attributes['indent'] as int? ?? 0).clamp(0, 10);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.paragraphStyle;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: indent * markdownTheme.listIndentWidth,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _listMarker(
            context,
            markdownTheme,
            offset: markdownTheme.bulletListMarkerVerticalOffset,
            child: _BulletMarker(
              indent: indent.toInt(),
              style: markdownTheme.listMarkerStyle,
            ),
          ),
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.text,
              child: GestureDetector(
                onTapDown: (details) {
                  final position = _resolveOffset(
                    _textKey,
                    details.globalPosition,
                    widget.delta,
                    baseStyle,
                    BlockEditorScope.maybeOf(context)?.variables ?? const {},
                  );
                  widget.onEvent(
                    TapEvent(
                      blockId: widget.blockId,
                      offset: position.offset,
                      affinity: position.affinity,
                    ),
                  );
                },
                child: RichTextRenderer(
                  key: _textKey,
                  delta: widget.delta,
                  blockId: widget.blockId,
                  selection: widget.selection,
                  baseStyle: baseStyle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _BulletMarkerVariant { filledCircle, invertedCircle, invertedSquare }

class _BulletMarker extends StatelessWidget {
  const _BulletMarker({required this.indent, required this.style});

  final int indent;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final color = style.color ?? editorTheme.mutedForeground;
    final variant = switch (indent % 3) {
      1 => _BulletMarkerVariant.invertedCircle,
      2 => _BulletMarkerVariant.invertedSquare,
      _ => _BulletMarkerVariant.filledCircle,
    };
    final size = switch (variant) {
      _BulletMarkerVariant.filledCircle => 5.5,
      _BulletMarkerVariant.invertedCircle => 7.0,
      _BulletMarkerVariant.invertedSquare => 6.0,
    };

    return Semantics(
      label: 'Bullet marker',
      child: CustomPaint(
        key: ValueKey<String>('block-editor-bullet-marker-${variant.name}'),
        size: Size.square(size),
        painter: _BulletMarkerPainter(
          variant: variant,
          color: color,
          surface: editorTheme.background,
        ),
      ),
    );
  }
}

class _BulletMarkerPainter extends CustomPainter {
  const _BulletMarkerPainter({
    required this.variant,
    required this.color,
    required this.surface,
  });

  final _BulletMarkerVariant variant;
  final Color color;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()..isAntiAlias = true;

    switch (variant) {
      case _BulletMarkerVariant.filledCircle:
        canvas.drawCircle(
          center,
          size.shortestSide / 2,
          paint..color = color.withValues(alpha: 0.86),
        );
      case _BulletMarkerVariant.invertedCircle:
        canvas.drawCircle(
          center,
          size.shortestSide / 2 - 0.6,
          paint..color = surface,
        );
        canvas.drawCircle(
          center,
          size.shortestSide / 2 - 0.8,
          Paint()
            ..isAntiAlias = true
            ..color = color.withValues(alpha: 0.82)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.25,
        );
      case _BulletMarkerVariant.invertedSquare:
        final rect = Rect.fromCenter(
          center: center,
          width: size.width,
          height: size.height,
        );
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(1.6));
        canvas.drawRRect(rrect, paint..color = surface);
        canvas.drawRRect(
          rrect.deflate(0.6),
          Paint()
            ..isAntiAlias = true
            ..color = color.withValues(alpha: 0.82)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.15,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _BulletMarkerPainter oldDelegate) {
    return oldDelegate.variant != variant ||
        oldDelegate.color != color ||
        oldDelegate.surface != surface;
  }
}

/// A numbered list item block widget.
class NumberedListWidget extends StatefulWidget {
  /// Creates a [NumberedListWidget] for the block identified by [blockId].
  const NumberedListWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.attributes,
    required this.number,
    required this.onEvent,
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// The block attributes. Used to read the indent level.
  final Map<String, dynamic> attributes;

  /// The visible ordinal number shown to the left of the content.
  final int number;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<NumberedListWidget> createState() => _NumberedListWidgetState();
}

class _NumberedListWidgetState extends State<NumberedListWidget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final indent = (widget.attributes['indent'] as int? ?? 0).clamp(0, 10);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.paragraphStyle;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: indent * markdownTheme.listIndentWidth,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _listMarker(
            context,
            markdownTheme,
            ordered: true,
            offset: markdownTheme.numberedListMarkerVerticalOffset,
            child: Text(
              '${widget.number}.',
              textAlign: TextAlign.end,
              style: markdownTheme.listMarkerStyle.copyWith(height: 1),
            ),
          ),
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.text,
              child: GestureDetector(
                onTapDown: (details) {
                  final position = _resolveOffset(
                    _textKey,
                    details.globalPosition,
                    widget.delta,
                    baseStyle,
                    BlockEditorScope.maybeOf(context)?.variables ?? const {},
                  );
                  widget.onEvent(
                    TapEvent(
                      blockId: widget.blockId,
                      offset: position.offset,
                      affinity: position.affinity,
                    ),
                  );
                },
                child: RichTextRenderer(
                  key: _textKey,
                  delta: widget.delta,
                  blockId: widget.blockId,
                  selection: widget.selection,
                  baseStyle: baseStyle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A todo (checkbox) block widget.
class TodoWidget extends StatefulWidget {
  /// Creates a [TodoWidget] for the block identified by [blockId].
  const TodoWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.checked,
    required this.attributes,
    required this.onEvent,
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Whether the todo item is currently checked.
  final bool checked;

  /// The block attributes. Used to read the indent level.
  final Map<String, dynamic> attributes;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<TodoWidget> createState() => _TodoWidgetState();
}

class _TodoWidgetState extends State<TodoWidget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final indent = (widget.attributes['indent'] as int? ?? 0).clamp(0, 10);
    final baseStyle = markdownTheme.paragraphStyle.copyWith(
      decoration: widget.checked ? TextDecoration.lineThrough : null,
      color: widget.checked ? editorTheme.mutedForeground : null,
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: indent * markdownTheme.listIndentWidth,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _listMarker(
            context,
            markdownTheme,
            task: true,
            offset: markdownTheme.todoMarkerVerticalOffset,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => widget.onEvent(
                  CheckboxToggledEvent(
                    blockId: widget.blockId,
                    checked: !widget.checked,
                  ),
                ),
                child: _Checkbox(checked: widget.checked),
              ),
            ),
          ),
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.text,
              child: GestureDetector(
                onTapDown: (details) {
                  final position = _resolveOffset(
                    _textKey,
                    details.globalPosition,
                    widget.delta,
                    baseStyle,
                    BlockEditorScope.maybeOf(context)?.variables ?? const {},
                  );
                  widget.onEvent(
                    TapEvent(
                      blockId: widget.blockId,
                      offset: position.offset,
                      affinity: position.affinity,
                    ),
                  );
                },
                child: RichTextRenderer(
                  key: _textKey,
                  delta: widget.delta,
                  blockId: widget.blockId,
                  selection: widget.selection,
                  baseStyle: baseStyle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Checkbox extends StatelessWidget {
  const _Checkbox({required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final theme = MarkdownDocumentThemeData.fromContext(context);
    final size = theme.fileLayout ? 16.0 : 18.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        border: Border.all(
          color: theme.fileLayout
              ? (checked
                    ? editorTheme.primary
                    : theme.listMarkerStyle.color ??
                          editorTheme.mutedForeground)
              : editorTheme.border,
        ),
        borderRadius: BorderRadius.circular(editorTheme.radiusXs),
        color: checked ? editorTheme.primary : null,
      ),
      child: checked
          ? Icon(
              Icons.check,
              size: size - 4,
              color: editorTheme.primaryForeground,
            )
          : null,
    );
  }
}

/// A block quote widget.
class QuoteWidget extends StatefulWidget {
  /// Creates a [QuoteWidget] for the block identified by [blockId].
  const QuoteWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.selection = EditorSelection.none,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The inline content to render.
  final TextDelta delta;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  /// The current editor selection.
  final EditorSelection selection;

  @override
  State<QuoteWidget> createState() => _QuoteWidgetState();
}

class _QuoteWidgetState extends State<QuoteWidget> {
  final _textKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = markdownTheme.quoteStyle;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          final position = _resolveOffset(
            _textKey,
            details.globalPosition,
            widget.delta,
            baseStyle,
            BlockEditorScope.maybeOf(context)?.variables ?? const {},
          );
          widget.onEvent(
            TapEvent(
              blockId: widget.blockId,
              offset: position.offset,
              affinity: position.affinity,
            ),
          );
        },
        child: contentWidthBlockSurface(
          preferredWidth: markdownTheme.fileLayout
              ? double.infinity
              : measureLongestLineWidth(
                      widget.delta.plainText.isEmpty
                          ? ' '
                          : widget.delta.plainText,
                      baseStyle,
                    ) +
                    20,
          minWidth: 80,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: markdownTheme.quoteBorder, width: 3),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.only(
                left: markdownTheme.fileLayout ? 14 : 12,
              ),
              child: RichTextRenderer(
                key: _textKey,
                delta: widget.delta,
                blockId: widget.blockId,
                selection: widget.selection,
                baseStyle: baseStyle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A horizontal divider block widget.
class DividerWidget extends StatelessWidget {
  /// Creates a [DividerWidget] for the block identified by [blockId].
  const DividerWidget({
    super.key,
    required this.blockId,
    required this.onEvent,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    // Taller hit target so a click can land the (whole-block) cursor on the
    // divider; the painted rule stays 1px.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => onEvent(TapEvent(blockId: blockId, offset: 0)),
      child: SizedBox(
        height: 9,
        width: double.infinity,
        child: Center(
          child: Divider(height: 1, thickness: 1, color: editorTheme.border),
        ),
      ),
    );
  }
}

/// A display math block with a readable preview and editable source.
class MathBlockWidget extends StatelessWidget {
  /// Creates a [MathBlockWidget] for the block identified by [blockId].
  const MathBlockWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The raw display math source.
  final TextDelta delta;

  /// Called when the user edits this block.
  final void Function(BlockEvent) onEvent;

  @override
  Widget build(BuildContext context) {
    return _PreviewSourceBlock(
      blockId: blockId,
      delta: delta,
      label: 'math',
      minLines: 1,
      emptyText: 'Empty math block',
      splitPreviewWhileEditing: true,
      onChanged: (text) =>
          onEvent(MathBlockChangedEvent(blockId: blockId, text: text)),
      previewBuilder: (context, source, style) =>
          _MathPreview(source: source, style: style),
    );
  }
}

/// A Mermaid diagram block with a source-backed preview.
class MermaidBlockWidget extends StatelessWidget {
  /// Creates a [MermaidBlockWidget] for the block identified by [blockId].
  const MermaidBlockWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The raw Mermaid source.
  final TextDelta delta;

  /// Called when the user edits this block.
  final void Function(BlockEvent) onEvent;

  @override
  Widget build(BuildContext context) {
    return _PreviewSourceBlock(
      blockId: blockId,
      delta: delta,
      label: 'mermaid',
      minLines: 3,
      emptyText: 'Empty Mermaid diagram',
      splitPreviewWhileEditing: true,
      splitPreviewHeightBuilder: _MermaidPreview.preferredHeight,
      onChanged: (text) =>
          onEvent(MermaidBlockChangedEvent(blockId: blockId, text: text)),
      previewBuilder: (context, source, style) =>
          _MermaidPreview(source: source, style: style),
    );
  }
}

class _PreviewSourceBlock extends StatefulWidget {
  const _PreviewSourceBlock({
    required this.blockId,
    required this.delta,
    required this.label,
    required this.minLines,
    required this.emptyText,
    this.splitPreviewWhileEditing = false,
    this.splitPreviewHeightBuilder,
    required this.onChanged,
    required this.previewBuilder,
  });

  final String blockId;
  final TextDelta delta;
  final String label;
  final int minLines;
  final String emptyText;
  final bool splitPreviewWhileEditing;
  final double Function(String source)? splitPreviewHeightBuilder;
  final ValueChanged<String> onChanged;
  final Widget Function(BuildContext context, String source, TextStyle style)
  previewBuilder;

  @override
  State<_PreviewSourceBlock> createState() => _PreviewSourceBlockState();
}

class _PreviewSourceBlockState extends State<_PreviewSourceBlock> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  late final _documentEditing = EmbeddedDocumentEditing(
    _controller,
    _focusNode,
    () => widget.blockId,
  );
  ValueChanged<bool>? _embeddedInputFocusChanged;
  bool _reportedFocus = false;
  bool _splitPreviewActive = false;

  String get _source => _controller.text;

  int get _lineCount {
    if (_source.isEmpty) return widget.minLines;
    final lines = '\n'.allMatches(_source).length + 1;
    return lines < widget.minLines ? widget.minLines : lines;
  }

  @override
  void initState() {
    super.initState();
    _controller = _createSourceController(
      text: widget.delta.plainText,
      blockId: widget.blockId,
      label: widget.label,
    );
    _focusNode = FocusNode(
      onKeyEvent: (_, event) =>
          _documentEditing.historyKey(event) ??
          handleEmbeddedTextEditingShortcut(
            _controller,
            event,
            onTextChanged: _handleChanged,
          ),
    );
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = BlockEditorScope.maybeOf(context);
    _embeddedInputFocusChanged = scope?.onEmbeddedInputFocusChanged;
    _documentEditing.bind(scope?.controller);
  }

  @override
  void didUpdateWidget(covariant _PreviewSourceBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSource = widget.delta.plainText;
    if (widget.delta != oldWidget.delta) _documentEditing.sync(nextSource);
  }

  @override
  void dispose() {
    if (_reportedFocus) {
      _embeddedInputFocusChanged?.call(false);
    }
    _documentEditing.dispose();
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (focused &&
        widget.splitPreviewWhileEditing &&
        !_splitPreviewActive &&
        mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_focusNode.hasFocus) return;
        setState(() => _splitPreviewActive = true);
      });
    } else if (!focused && _splitPreviewActive && mounted) {
      setState(() => _splitPreviewActive = false);
    }
    if (_reportedFocus == focused) return;
    _reportedFocus = focused;
    _embeddedInputFocusChanged?.call(focused);
    if (mounted) setState(() {});
  }

  void _handleChanged(String value) {
    setState(() {});
    widget.onChanged(value);
  }

  void _focusSource() {
    if (_focusNode.hasFocus) return;
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final scope = BlockEditorScope.maybeOf(context);
    final readOnly = scope?.readOnly ?? false;
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final textStyle = _sourceEditorTextStyle(context, markdownTheme);
    final hiddenStyle = textStyle.copyWith(
      color: Colors.transparent,
      decorationColor: Colors.transparent,
    );
    final splitPreview =
        !readOnly && _splitPreviewActive && widget.splitPreviewWhileEditing;
    final showPreview = readOnly || !_focusNode.hasFocus;
    final source = _source;
    final splitMinHeight = math.max(
      widget.label == 'mermaid' ? 100.0 : 52.0,
      _lineCount * _textLineHeight(textStyle) + 22.0,
    );
    final splitPreviewHeight = widget.splitPreviewHeightBuilder?.call(source);
    final splitPanelHeight = math.max(splitMinHeight, splitPreviewHeight ?? 0);
    Widget sourceEditor({required TextStyle style, required bool showCursor}) {
      return Material(
        color: Colors.transparent,
        child: TextSelectionTheme(
          data: _embeddedTextSelectionTheme(context, editorTheme),
          child: TextField(
            controller: _controller,
            focusNode: _focusNode,
            minLines: _lineCount,
            maxLines: null,
            showCursor: showCursor,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            style: style,
            cursorColor: _effectiveCursorColor(context, editorTheme),
            decoration: _embeddedTextFieldDecoration(),
            onChanged: _handleChanged,
          ),
        ),
      );
    }

    final sourceWidth = measureLongestLineWidth(
      _source.isEmpty ? widget.emptyText : _source,
      textStyle,
    );
    // Diagrams need a usable canvas; math/source cards hug content more tightly.
    final comfortMin = widget.label == 'mermaid' ? 520.0 : 220.0;

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final maxW =
            outerConstraints.maxWidth.isFinite && outerConstraints.maxWidth > 0
            ? outerConstraints.maxWidth
            : 800.0;
        // Mermaid: prefer wide enough for side-by-side edit/preview when room.
        final target = (splitPreview || markdownTheme.fileLayout)
            ? maxW
            : widget.label == 'mermaid'
            ? math.max(comfortMin, math.min(maxW, 720.0))
            : math.max(sourceWidth + 48, comfortMin);
        final preferred = math.min(maxW, target).toDouble();
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: preferred,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: markdownTheme.codeBlockBackground,
                borderRadius: BorderRadius.all(
                  Radius.circular(editorTheme.radiusMd),
                ),
                border: Border.all(color: markdownTheme.codeBlockBorder),
              ),
              child: Padding(
                padding: markdownTheme.scaleSurfaceInsets(
                  const EdgeInsets.fromLTRB(14, 10, 14, 14),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: editorTheme.background.withValues(alpha: 0.66),
                          border: Border.all(
                            color: markdownTheme.codeBlockBorder.withValues(
                              alpha: 0.72,
                            ),
                          ),
                          borderRadius: BorderRadius.circular(
                            editorTheme.radiusSm,
                          ),
                        ),
                        child: Padding(
                          padding: markdownTheme.scaleSurfaceInsets(
                            const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                          ),
                          child: Text(
                            widget.label,
                            style: _sourceLabelTextStyle(
                              textStyle,
                              markdownTheme.codeBlockMutedForeground,
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: markdownTheme.scaleSurfaceDimension(8)),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      clipBehavior: Clip.none,
                      child: splitPreview
                          ? LayoutBuilder(
                              builder: (context, constraints) {
                                final preview = widget.previewBuilder(
                                  context,
                                  source,
                                  textStyle,
                                );
                                final editor = SizedBox(
                                  key: ValueKey(
                                    'block-editor-source-editor-${widget.blockId}',
                                  ),
                                  height: constraints.maxWidth < 560
                                      ? splitMinHeight
                                      : splitPanelHeight,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: editorTheme.background.withValues(
                                        alpha: 0.48,
                                      ),
                                      border: Border.all(
                                        color: markdownTheme.codeBlockBorder
                                            .withValues(alpha: 0.62),
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        editorTheme.radiusSm,
                                      ),
                                    ),
                                    child: Padding(
                                      padding: markdownTheme.scaleSurfaceInsets(
                                        const EdgeInsets.all(10),
                                      ),
                                      child: sourceEditor(
                                        style: textStyle,
                                        showCursor: true,
                                      ),
                                    ),
                                  ),
                                );
                                final boundedPreview = SizedBox(
                                  key: ValueKey(
                                    'block-editor-source-preview-${widget.blockId}',
                                  ),
                                  height: widget.label == 'math'
                                      ? null
                                      : splitPanelHeight,
                                  child: preview,
                                );
                                // Prefer side-by-side once there is room for two panels
                                // (account for outer card padding reducing maxWidth).
                                if (constraints.maxWidth < 560) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      editor,
                                      SizedBox(
                                        height: markdownTheme
                                            .scaleSurfaceDimension(10),
                                      ),
                                      boundedPreview,
                                    ],
                                  );
                                }
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: editor),
                                    const SizedBox(width: 10),
                                    Expanded(child: boundedPreview),
                                  ],
                                );
                              },
                            )
                          : Stack(
                              alignment: Alignment.topLeft,
                              children: [
                                if (!readOnly)
                                  sourceEditor(
                                    style: showPreview
                                        ? hiddenStyle
                                        : textStyle,
                                    showCursor: !showPreview,
                                  ),
                                if (showPreview)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: readOnly ? null : _focusSource,
                                    child: widget.previewBuilder(
                                      context,
                                      source,
                                      textStyle,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

TextEditingController _createSourceController({
  required String text,
  required String blockId,
  required String label,
}) {
  return _HighlightedSourceController(
    text: text,
    blockId: blockId,
    language: _sourceLanguageForLabel(label),
  );
}

class _HighlightedSourceController extends TextEditingController {
  _HighlightedSourceController({
    required String text,
    required this.blockId,
    required this.language,
  }) : super(text: text);

  final String blockId;
  final String language;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? const TextStyle();
    if (baseStyle.color == Colors.transparent) {
      return TextSpan(style: baseStyle, text: text);
    }
    return _highlightEmbeddedSource(
      context,
      blockId: blockId,
      source: text,
      language: language,
      baseStyle: baseStyle,
    );
  }
}

class _MarkdownInlineEditingController extends TextEditingController {
  _MarkdownInlineEditingController({
    required String text,
    this.hideSyntaxMarkers = false,
  }) : super(text: text);

  final bool hideSyntaxMarkers;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? const TextStyle();
    if (baseStyle.color == Colors.transparent) {
      return TextSpan(style: baseStyle, text: text);
    }
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    return TextSpan(
      style: baseStyle,
      children: _buildMarkdownInlineEditingSpans(
        text,
        baseStyle,
        editorTheme,
        markdownTheme,
        hideSyntaxMarkers: hideSyntaxMarkers,
      ),
    );
  }
}

List<TextSpan> _buildMarkdownInlineEditingSpans(
  String input,
  TextStyle baseStyle,
  BlockEditorThemeData editorTheme,
  MarkdownDocumentThemeData markdownTheme, {
  required bool hideSyntaxMarkers,
}) {
  final spans = <TextSpan>[];
  var index = 0;
  while (index < input.length) {
    final token = _tryMarkdownInlineEditingToken(
      input,
      index,
      baseStyle,
      editorTheme,
      markdownTheme,
      hideSyntaxMarkers: hideSyntaxMarkers,
    );
    if (token != null) {
      spans.addAll(token.spans);
      index = token.end;
      continue;
    }

    final next = _nextMarkdownInlineEditingMarker(input, index + 1);
    spans.add(TextSpan(text: input.substring(index, next), style: baseStyle));
    index = next;
  }
  return spans;
}

({List<TextSpan> spans, int end})? _tryMarkdownInlineEditingToken(
  String input,
  int index,
  TextStyle baseStyle,
  BlockEditorThemeData editorTheme,
  MarkdownDocumentThemeData markdownTheme, {
  required bool hideSyntaxMarkers,
}) {
  final variableEnd = input.startsWith('{{', index)
      ? input.indexOf('}}', index + 2)
      : -1;
  if (variableEnd > index + 2) {
    return (
      spans: [
        TextSpan(
          text: input.substring(index, variableEnd + 2),
          style: baseStyle.copyWith(color: editorTheme.variable),
        ),
      ],
      end: variableEnd + 2,
    );
  }

  final embed = _tryMarkdownWikiEditingToken(
    input,
    index,
    baseStyle,
    markdownTheme,
    embed: true,
    hideSyntaxMarkers: hideSyntaxMarkers,
  );
  if (embed != null) return embed;

  final wiki = _tryMarkdownWikiEditingToken(
    input,
    index,
    baseStyle,
    markdownTheme,
    embed: false,
    hideSyntaxMarkers: hideSyntaxMarkers,
  );
  if (wiki != null) return wiki;

  if (input.startsWith('[^', index)) {
    final close = input.indexOf(']', index + 2);
    if (close > index + 2) {
      return (
        spans: [
          TextSpan(
            text: input.substring(index, close + 1),
            style: buildFootnoteMarkerStyle(baseStyle, markdownTheme),
          ),
        ],
        end: close + 1,
      );
    }
  }

  final link = _tryMarkdownLinkEditingToken(
    input,
    index,
    baseStyle,
    markdownTheme,
    hideSyntaxMarkers: hideSyntaxMarkers,
  );
  if (link != null) return link;

  final tag = _tryMarkdownTagEditingToken(input, index, baseStyle, editorTheme);
  if (tag != null) return tag;

  for (final candidate in [
    (
      delimiter: '***',
      attributes: const InlineAttributes(bold: true, italic: true),
    ),
    (delimiter: '**', attributes: const InlineAttributes(bold: true)),
    (delimiter: '~~', attributes: const InlineAttributes(strikethrough: true)),
    (delimiter: '==', attributes: const InlineAttributes(highlight: true)),
    (delimiter: '`', attributes: const InlineAttributes(inlineCode: true)),
    (delimiter: '*', attributes: const InlineAttributes(italic: true)),
  ]) {
    final token = _tryMarkdownDelimitedEditingToken(
      input,
      index,
      baseStyle,
      markdownTheme,
      delimiter: candidate.delimiter,
      attributes: candidate.attributes,
      hideSyntaxMarkers: hideSyntaxMarkers,
    );
    if (token != null) return token;
  }

  return null;
}

({List<TextSpan> spans, int end})? _tryMarkdownDelimitedEditingToken(
  String input,
  int index,
  TextStyle baseStyle,
  MarkdownDocumentThemeData markdownTheme, {
  required String delimiter,
  required InlineAttributes attributes,
  required bool hideSyntaxMarkers,
}) {
  if (!input.startsWith(delimiter, index)) return null;
  final close = input.indexOf(delimiter, index + delimiter.length);
  if (close <= index + delimiter.length) return null;
  final syntaxStyle = hideSyntaxMarkers
      ? _hiddenMarkdownInlineSyntaxStyle(baseStyle)
      : _markdownInlineSyntaxStyle(baseStyle, markdownTheme);
  final contentStyle = _markdownInlineContentStyle(
    attributes,
    baseStyle,
    markdownTheme,
  );
  return (
    spans: [
      TextSpan(text: delimiter, style: syntaxStyle),
      TextSpan(
        text: input.substring(index + delimiter.length, close),
        style: contentStyle,
      ),
      TextSpan(text: delimiter, style: syntaxStyle),
    ],
    end: close + delimiter.length,
  );
}

({List<TextSpan> spans, int end})? _tryMarkdownLinkEditingToken(
  String input,
  int index,
  TextStyle baseStyle,
  MarkdownDocumentThemeData markdownTheme, {
  required bool hideSyntaxMarkers,
}) {
  if (!input.startsWith('[', index)) return null;
  final closeLabel = input.indexOf('](', index + 1);
  if (closeLabel < 0) return null;
  final closeUrl = input.indexOf(')', closeLabel + 2);
  if (closeUrl < 0) return null;
  final syntaxStyle = hideSyntaxMarkers
      ? _hiddenMarkdownInlineSyntaxStyle(baseStyle)
      : _markdownInlineSyntaxStyle(baseStyle, markdownTheme);
  final linkStyle = baseStyle.copyWith(color: markdownTheme.linkColor);
  return (
    spans: [
      TextSpan(text: '[', style: syntaxStyle),
      TextSpan(text: input.substring(index + 1, closeLabel), style: linkStyle),
      TextSpan(
        text: input.substring(closeLabel, closeUrl + 1),
        style: syntaxStyle,
      ),
    ],
    end: closeUrl + 1,
  );
}

({List<TextSpan> spans, int end})? _tryMarkdownWikiEditingToken(
  String input,
  int index,
  TextStyle baseStyle,
  MarkdownDocumentThemeData markdownTheme, {
  required bool embed,
  required bool hideSyntaxMarkers,
}) {
  final prefix = embed ? '![[' : '[[';
  if (!input.startsWith(prefix, index)) return null;
  final close = input.indexOf(']]', index + prefix.length);
  if (close < 0) return null;
  final raw = input.substring(index + prefix.length, close);
  if (raw.trim().isEmpty) return null;
  final separator = raw.indexOf('|');
  final syntaxStyle = hideSyntaxMarkers
      ? _hiddenMarkdownInlineSyntaxStyle(baseStyle)
      : _markdownInlineSyntaxStyle(baseStyle, markdownTheme);
  final wikiStyle = baseStyle.copyWith(
    color: markdownTheme.wikiLinkColor,
    backgroundColor: embed
        ? markdownTheme.embedBackground
        : markdownTheme.wikiLinkBackground,
  );
  final spans = <TextSpan>[TextSpan(text: prefix, style: syntaxStyle)];
  if (separator >= 0) {
    spans
      ..add(TextSpan(text: raw.substring(0, separator + 1), style: syntaxStyle))
      ..add(TextSpan(text: raw.substring(separator + 1), style: wikiStyle));
  } else {
    spans.add(TextSpan(text: raw, style: wikiStyle));
  }
  spans.add(TextSpan(text: ']]', style: syntaxStyle));
  return (spans: spans, end: close + 2);
}

({List<TextSpan> spans, int end})? _tryMarkdownTagEditingToken(
  String input,
  int index,
  TextStyle baseStyle,
  BlockEditorThemeData editorTheme,
) {
  if (!input.startsWith('#', index)) return null;
  if (index > 0 && _isMarkdownTagBodyRune(input.codeUnitAt(index - 1))) {
    return null;
  }
  final start = index + 1;
  if (start >= input.length ||
      !_isMarkdownTagBodyRune(input.codeUnitAt(start))) {
    return null;
  }
  var end = start;
  while (end < input.length && _isMarkdownTagBodyRune(input.codeUnitAt(end))) {
    end++;
  }
  final tag = input.substring(start, end);
  if (!tag.contains(RegExp(r'[A-Za-z_]'))) return null;
  return (
    spans: [
      TextSpan(
        text: input.substring(index, end),
        style: baseStyle.copyWith(color: editorTheme.tag),
      ),
    ],
    end: end,
  );
}

bool _isMarkdownTagBodyRune(int codeUnit) {
  return (codeUnit >= 0x30 && codeUnit <= 0x39) ||
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
      codeUnit == 0x2D ||
      codeUnit == 0x2F ||
      codeUnit == 0x5F;
}

TextStyle _markdownInlineSyntaxStyle(
  TextStyle baseStyle,
  MarkdownDocumentThemeData markdownTheme,
) {
  return baseStyle.copyWith(
    color: markdownTheme.codeBlockMutedForeground.withValues(alpha: 0.74),
    backgroundColor: null,
    fontWeight: FontWeight.normal,
    fontStyle: FontStyle.normal,
    decoration: TextDecoration.none,
  );
}

TextStyle _hiddenMarkdownInlineSyntaxStyle(TextStyle baseStyle) {
  return baseStyle.copyWith(
    color: Colors.transparent,
    backgroundColor: Colors.transparent,
    decorationColor: Colors.transparent,
    fontSize: 0.01,
    letterSpacing: 0,
    wordSpacing: 0,
    height: 0.01,
    fontWeight: FontWeight.normal,
    fontStyle: FontStyle.normal,
    decoration: TextDecoration.none,
  );
}

TextStyle _markdownInlineContentStyle(
  InlineAttributes attributes,
  TextStyle baseStyle,
  MarkdownDocumentThemeData markdownTheme,
) {
  final isCode = attributes.inlineCode ?? false;
  final isLink = attributes.link != null && attributes.link!.isNotEmpty;
  final isWikiLink =
      attributes.wikiLink != null && attributes.wikiLink!.isNotEmpty;
  final isFootnote =
      attributes.footnote != null && attributes.footnote!.isNotEmpty;
  final base = isCode
      ? baseStyle.copyWith(
          fontFamily: markdownTheme.inlineCodeStyle.fontFamily,
          fontFamilyFallback: markdownTheme.inlineCodeStyle.fontFamilyFallback,
          color: markdownTheme.inlineCodeForeground,
          backgroundColor: markdownTheme.inlineCodeBackground,
        )
      : baseStyle;
  return base.copyWith(
    fontWeight: attributes.bold == true
        ? FontWeight.bold
        : attributes.bold == false
        ? FontWeight.normal
        : null,
    fontStyle: attributes.italic == true
        ? FontStyle.italic
        : attributes.italic == false
        ? FontStyle.normal
        : null,
    decoration: TextDecoration.combine([
      if (attributes.underline ?? false) TextDecoration.underline,
      if (attributes.strikethrough ?? false) TextDecoration.lineThrough,
    ]),
    color: isLink
        ? markdownTheme.linkColor
        : isWikiLink
        ? markdownTheme.wikiLinkColor
        : isFootnote
        ? markdownTheme.footnoteColor
        : attributes.highlight == true
        ? markdownTheme.highlightForeground
        : isCode
        ? markdownTheme.inlineCodeForeground
        : null,
    backgroundColor: isCode
        ? markdownTheme.inlineCodeBackground
        : attributes.highlight == true
        ? markdownTheme.highlightBackground
        : isWikiLink
        ? markdownTheme.wikiLinkBackground
        : isFootnote
        ? markdownTheme.footnoteBackground
        : null,
  );
}

int _nextMarkdownInlineEditingMarker(String input, int start) {
  var next = input.length;
  for (final marker in const [
    '{{',
    '![[',
    '[[',
    '[^',
    '[',
    '#',
    '***',
    '**',
    '~~',
    '==',
    '`',
    '*',
  ]) {
    final found = input.indexOf(marker, start);
    if (found >= 0 && found < next) next = found;
  }
  return next;
}

String _sourceLanguageForLabel(String label) {
  return switch (label.trim().toLowerCase()) {
    'math' => 'latex',
    'md' => 'markdown',
    _ => label,
  };
}

class _MathPreview extends StatelessWidget {
  const _MathPreview({required this.source, required this.style});

  final String source;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final mathSource = _normalizedMathSource(source);
    if (mathSource.isEmpty) {
      return Center(
        child: Text(
          'Empty math block',
          textAlign: TextAlign.center,
          style: style.copyWith(
            color: markdownTheme.codeBlockMutedForeground,
            height: 1.35,
          ),
        ),
      );
    }
    final displaySize = (style.fontSize ?? 16) * 1.35;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: LayoutBuilder(
          builder: (context, bounds) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Math.tex(
              mathSource,
              mathStyle: MathStyle.display,
              textStyle: TextStyle(
                fontSize: displaySize.clamp(18.0, 28.0),
                color: markdownTheme.codeBlockForeground,
                height: 1.2,
              ),
              onErrorFallback: (error) {
                // Retry once with common Markdown/KaTeX → TeX normalizations.
                final retry = _softNormalizeMath(mathSource);
                if (retry != mathSource) {
                  try {
                    return Math.tex(
                      retry,
                      mathStyle: MathStyle.display,
                      textStyle: TextStyle(
                        fontSize: displaySize.clamp(18.0, 28.0),
                        color: markdownTheme.codeBlockForeground,
                        height: 1.2,
                      ),
                      onErrorFallback: (inner) => _MathErrorPreview(
                        maxWidth: bounds.maxWidth,
                        source: mathSource,
                        message: inner.messageWithType,
                        style: style,
                      ),
                    );
                  } catch (_) {
                    // fall through
                  }
                }
                return _MathErrorPreview(
                  maxWidth: bounds.maxWidth,
                  source: mathSource,
                  message: error.messageWithType,
                  style: style,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

String _normalizedMathSource(String source) {
  var trimmed = source.trim();
  if (trimmed.startsWith(r'$$') && trimmed.endsWith(r'$$')) {
    trimmed = trimmed.substring(2, trimmed.length - 2).trim();
  }
  if (trimmed.startsWith(r'$') &&
      trimmed.endsWith(r'$') &&
      trimmed.length > 1) {
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  // Strip a single outer \( … \) / \[ … \] pair if present.
  if ((trimmed.startsWith(r'\[') && trimmed.endsWith(r'\]')) ||
      (trimmed.startsWith(r'\(') && trimmed.endsWith(r'\)'))) {
    trimmed = trimmed.substring(2, trimmed.length - 2).trim();
  }
  return _softNormalizeMath(trimmed);
}

/// Light TeX normalizations for common Markdown-authoring quirks.
String _softNormalizeMath(String source) {
  var s = source.trim();
  // Collapse accidental double backslashes from over-escaped MD.
  s = s.replaceAll(r'\\,', r'\,');
  s = s.replaceAll(r'\\;', r'\;');
  s = s.replaceAll(r'\\ ', r'\ ');
  // Prefer standard frac form if someone wrote latex-like without backslash.
  // (No-op for already-correct sources.)
  return s;
}

class _MathErrorPreview extends StatelessWidget {
  final double maxWidth;
  const _MathErrorPreview({
    required this.maxWidth,
    required this.source,
    required this.message,
    required this.style,
  });

  final String source;
  final String message;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    return SizedBox(
      width: maxWidth.isFinite ? maxWidth : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Invalid math',
            style: style.copyWith(
              color: markdownTheme.codeBlockForeground,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            style: style.copyWith(
              color: markdownTheme.codeBlockMutedForeground,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 6),
          Text(source, style: style),
        ],
      ),
    );
  }
}

class _MermaidPreview extends StatelessWidget {
  const _MermaidPreview({required this.source, required this.style});

  final String source;
  final TextStyle style;

  static double preferredHeight(String source) {
    final diagram = _MermaidDiagramParser.parse(source);
    if (diagram != null) return diagram.height + 24.0;
    final visibleLineCount = source
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .length;
    return 48.0 + math.min(4, math.max(1, visibleLineCount - 1)) * 27.0;
  }

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    if (source.trim().isEmpty) {
      return Center(
        child: Text(
          'Empty Mermaid diagram',
          textAlign: TextAlign.center,
          style: style.copyWith(color: markdownTheme.codeBlockMutedForeground),
        ),
      );
    }
    final diagram = _MermaidDiagramParser.parse(source);
    final paintSpec = _MermaidPaintSpec(
      surface: editorTheme.background,
      border: markdownTheme.codeBlockBorder,
      primary: editorTheme.primary,
      foreground: markdownTheme.codeBlockForeground,
      radius: editorTheme.radiusSm,
      labelStyle: style.copyWith(
        fontFamily: null,
        fontFamilyFallback: null,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        height: 1.2,
        color: markdownTheme.codeBlockForeground,
      ),
      mutedStyle: style.copyWith(
        fontFamily: null,
        fontFamilyFallback: null,
        fontSize: 11.5,
        height: 1.2,
        color: markdownTheme.codeBlockMutedForeground,
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: editorTheme.background.withValues(alpha: 0.58),
        border: Border.all(
          color: markdownTheme.codeBlockBorder.withValues(alpha: 0.72),
        ),
        borderRadius: BorderRadius.circular(editorTheme.radiusSm),
      ),
      child: Padding(
        padding: markdownTheme.scaleSurfaceInsets(const EdgeInsets.all(12)),
        child: diagram == null
            ? _MermaidSourceFallback(source: source, style: style)
            : LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.hasBoundedWidth
                      ? constraints.maxWidth
                      : 640.0;
                  return SizedBox(
                    width: width,
                    height: diagram.height,
                    // Belt: canvas drawing must never escape the panel even
                    // if a future layout misjudges its bounds.
                    child: ClipRect(
                      child: CustomPaint(
                        painter: _MermaidDiagramPainter(
                          diagram: diagram,
                          spec: paintSpec,
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _MermaidSourceFallback extends StatelessWidget {
  const _MermaidSourceFallback({required this.source, required this.style});

  final String source;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final lines = source
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final title = lines.isEmpty ? 'diagram' : lines.first;
    final edges = lines.skip(1).take(4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: style.copyWith(
            color: markdownTheme.codeBlockMutedForeground,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        for (final edge in edges)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.account_tree_outlined,
                  size: 14,
                  color: markdownTheme.codeBlockMutedForeground,
                ),
                const SizedBox(width: 8),
                Flexible(child: Text(edge, style: style)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Test hook — parsed flow node labels, edge count, and canvas height for a
/// mermaid [source] (labels paint on canvas, so widget finders can't see
/// them).
@visibleForTesting
(List<String> nodeLabels, int edgeCount, double height)? debugParseMermaidFlow(
  String source,
) {
  final diagram = _MermaidDiagramParser.parse(source);
  if (diagram is! _MermaidFlowDiagram) return null;
  return (
    [for (final node in diagram.nodes) node.label],
    diagram.edges.length,
    diagram.height,
  );
}

class _MermaidDiagramParser {
  const _MermaidDiagramParser._();

  static _MermaidDiagram? parse(String source) {
    final lines = source
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.startsWith('%%'))
        .toList();
    if (lines.isEmpty) return null;

    final header = lines.first.toLowerCase();
    if (header.startsWith('graph ') || header.startsWith('flowchart ')) {
      return _parseFlow(source, lines);
    }
    if (header.startsWith('sequencediagram')) {
      return _parseSequence(source, lines);
    }
    return null;
  }

  static _MermaidFlowDiagram? _parseFlow(String source, List<String> lines) {
    final horizontal = RegExp(
      r'\b(?:lr|rl)\b',
      caseSensitive: false,
    ).hasMatch(lines.first);
    final nodesById = <String, _MermaidFlowNode>{};
    final nodeOrder = <String>[];
    final edges = <_MermaidFlowEdge>[];

    void addNode(_MermaidFlowNode node) {
      final existing = nodesById[node.id];
      if (existing == null) {
        nodesById[node.id] = node;
        nodeOrder.add(node.id);
      } else if (existing.label == existing.id && node.label != node.id) {
        nodesById[node.id] = node;
      }
    }

    // Structural keywords must never become nodes ("subgraph"/"end" boxes).
    // Nodes declared inside subgraphs still parse; only the container syntax
    // itself is skipped (grouping frames are not painted).
    final keywordLine = RegExp(
      r'^(?:subgraph\b|end$|direction\b|classDef\b|class\b|style\b'
      r'|linkStyle\b|click\b|accTitle\b|accDescr\b)',
      caseSensitive: false,
    );

    for (final line in lines.skip(1)) {
      final normalized = line.replaceAll(';', '').trim();
      if (normalized.isEmpty || keywordLine.hasMatch(normalized)) continue;

      final lineEdges = _parseFlowEdges(normalized);
      if (lineEdges.isNotEmpty) {
        for (final edge in lineEdges) {
          addNode(edge.from);
          addNode(edge.to);
          edges.add(edge);
        }
        continue;
      }

      final node = _parseFlowNode(normalized);
      if (node != null) addNode(node);
    }

    if (nodesById.isEmpty || edges.isEmpty) return null;
    return _MermaidFlowDiagram(
      source: source,
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      nodes: [for (final id in nodeOrder) nodesById[id]!],
      edges: edges,
    );
  }

  /// Parses a full edge line, including chains: `A --> B --> C` yields two
  /// edges (the old single-match regex silently dropped every hop after the
  /// first, orphaning the tail nodes).
  static List<_MermaidFlowEdge> _parseFlowEdges(String line) {
    final parts = line.split(RegExp(r'\s*(?:-->|---|==>|-\.->|--x|--o)\s*'));
    if (parts.length < 2) return const [];

    final edges = <_MermaidFlowEdge>[];
    var from = _parseFlowNode(parts.first);
    for (var i = 1; i < parts.length; i++) {
      var part = parts[i].trim();
      var label = '';
      final labelMatch = RegExp(r'^\|([^|]+)\|\s*').firstMatch(part);
      if (labelMatch != null) {
        label = _cleanMermaidLabel(labelMatch.group(1)!);
        part = part.substring(labelMatch.end).trim();
      }
      final to = _parseFlowNode(part);
      if (from == null || to == null) break;
      edges.add(_MermaidFlowEdge(from: from, to: to, label: label));
      from = to;
    }
    return edges;
  }

  static _MermaidFlowNode? _parseFlowNode(String token) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return null;
    final match = RegExp(
      r'^([A-Za-z0-9_]+)\s*[\[\(\{]([^\]\)\}]+)[\]\)\}]$',
    ).firstMatch(trimmed);
    if (match != null) {
      final id = match.group(1)!;
      return _MermaidFlowNode(
        id: id,
        label: _cleanMermaidLabel(match.group(2) ?? id),
      );
    }

    final id = trimmed.split(RegExp(r'\s+')).first;
    if (id.isEmpty) return null;
    return _MermaidFlowNode(id: id, label: _cleanMermaidLabel(id));
  }

  static _MermaidSequenceDiagram? _parseSequence(
    String source,
    List<String> lines,
  ) {
    final participantsById = <String, String>{};
    final participantOrder = <String>[];
    final messages = <_MermaidSequenceMessage>[];

    void addParticipant(String id, [String? label]) {
      if (id.isEmpty) return;
      if (!participantsById.containsKey(id)) participantOrder.add(id);
      participantsById[id] = _cleanMermaidLabel(
        label ?? participantsById[id] ?? id,
      );
    }

    for (final line in lines.skip(1)) {
      final participant = _parseSequenceParticipant(line);
      if (participant != null) {
        addParticipant(participant.id, participant.label);
        continue;
      }

      final message = _parseSequenceMessage(line);
      if (message != null) {
        addParticipant(message.from);
        addParticipant(message.to);
        messages.add(message);
      }
    }

    if (participantOrder.length < 2 && messages.isEmpty) return null;
    return _MermaidSequenceDiagram(
      source: source,
      participants: [
        for (final id in participantOrder)
          _MermaidParticipant(id: id, label: participantsById[id] ?? id),
      ],
      messages: messages,
    );
  }

  static _MermaidParticipant? _parseSequenceParticipant(String line) {
    final match = RegExp(
      r'^participant\s+([A-Za-z0-9_]+)(?:\s+as\s+(.+))?$',
      caseSensitive: false,
    ).firstMatch(line.trim());
    if (match == null) return null;
    final id = match.group(1)!;
    return _MermaidParticipant(
      id: id,
      label: _cleanMermaidLabel(match.group(2) ?? id),
    );
  }

  static _MermaidSequenceMessage? _parseSequenceMessage(String line) {
    final match = RegExp(
      r'^([A-Za-z0-9_]+)\s*[-=]+[)>x-]*\s*([A-Za-z0-9_]+)\s*:\s*(.+)$',
    ).firstMatch(line.trim());
    if (match == null) return null;
    return _MermaidSequenceMessage(
      from: match.group(1)!,
      to: match.group(2)!,
      label: _cleanMermaidLabel(match.group(3) ?? ''),
    );
  }

  static String _cleanMermaidLabel(String value) {
    return value
        .trim()
        .replaceAll(RegExp(r'''^["']|["']$'''), '')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(r'\n', '\n');
  }
}

abstract class _MermaidDiagram {
  String get source;
  double get height;
  void paint(Canvas canvas, Size size, _MermaidPaintSpec spec);
}

class _MermaidPaintSpec {
  const _MermaidPaintSpec({
    required this.surface,
    required this.border,
    required this.primary,
    required this.foreground,
    required this.radius,
    required this.labelStyle,
    required this.mutedStyle,
  });

  final Color surface;
  final Color border;
  final Color primary;
  final Color foreground;
  final double radius;
  final TextStyle labelStyle;
  final TextStyle mutedStyle;
}

class _MermaidDiagramPainter extends CustomPainter {
  const _MermaidDiagramPainter({required this.diagram, required this.spec});

  final _MermaidDiagram diagram;
  final _MermaidPaintSpec spec;

  @override
  void paint(Canvas canvas, Size size) {
    diagram.paint(canvas, size, spec);
  }

  @override
  bool shouldRepaint(covariant _MermaidDiagramPainter oldDelegate) {
    return oldDelegate.diagram.source != diagram.source ||
        oldDelegate.spec.surface != spec.surface ||
        oldDelegate.spec.primary != spec.primary;
  }
}

class _MermaidFlowDiagram implements _MermaidDiagram {
  const _MermaidFlowDiagram({
    required this.source,
    required this.direction,
    required this.nodes,
    required this.edges,
  });

  @override
  final String source;
  final Axis direction;
  final List<_MermaidFlowNode> nodes;
  final List<_MermaidFlowEdge> edges;

  @override
  double get height {
    final levels = _levels();
    final groupSizes = <int, int>{};
    for (final node in nodes) {
      final level = levels[node.id] ?? 0;
      groupSizes[level] = (groupSizes[level] ?? 0) + 1;
    }
    if (direction == Axis.vertical) {
      final levelCount = math.max(1, groupSizes.length);
      return math.max(158.0, 72.0 + levelCount * 72.0);
    }
    // Horizontal: the tallest stacked column decides — sizing by column
    // COUNT let deep columns paint past the canvas bottom.
    final maxGroup = groupSizes.values.fold<int>(1, math.max);
    return math.max(158.0, 36.0 + maxGroup * 42.0 + (maxGroup - 1) * 16.0);
  }

  @override
  void paint(Canvas canvas, Size size, _MermaidPaintSpec spec) {
    final rects = _layout(size);
    final edgePaint = Paint()
      ..color = spec.foreground.withValues(alpha: 0.68)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (final edge in edges) {
      final from = rects[edge.from.id];
      final to = rects[edge.to.id];
      if (from == null || to == null) continue;
      final start = direction == Axis.vertical
          ? Offset(from.center.dx, from.bottom)
          : Offset(from.right, from.center.dy);
      final end = direction == Axis.vertical
          ? Offset(to.center.dx, to.top)
          : Offset(to.left, to.center.dy);
      _paintConnector(canvas, start, end, direction, edgePaint);
      if (edge.label.isNotEmpty) {
        _paintEdgeLabel(canvas, edge.label, start, end, spec);
      }
    }

    final incoming = <String>{for (final edge in edges) edge.to.id};
    for (final node in nodes) {
      final rect = rects[node.id];
      if (rect == null) continue;
      _paintFlowNode(
        canvas,
        rect,
        node,
        spec,
        root: !incoming.contains(node.id),
      );
    }
  }

  Map<String, int> _levels() {
    final ids = {for (final node in nodes) node.id};
    final incoming = <String, int>{for (final id in ids) id: 0};
    for (final edge in edges) {
      incoming[edge.to.id] = (incoming[edge.to.id] ?? 0) + 1;
    }
    final levels = <String, int>{
      for (final id in ids)
        if ((incoming[id] ?? 0) == 0) id: 0,
    };
    if (levels.isEmpty && nodes.isNotEmpty) levels[nodes.first.id] = 0;

    for (var pass = 0; pass < nodes.length; pass++) {
      var changed = false;
      for (final edge in edges) {
        final fromLevel = levels[edge.from.id];
        if (fromLevel == null) continue;
        final nextLevel = math.max(levels[edge.to.id] ?? 0, fromLevel + 1);
        if (levels[edge.to.id] != nextLevel) {
          levels[edge.to.id] = nextLevel;
          changed = true;
        }
      }
      if (!changed) break;
    }
    for (final node in nodes) {
      levels.putIfAbsent(node.id, () => 0);
    }
    return levels;
  }

  Map<String, Rect> _layout(Size size) {
    final levels = _levels();
    final groups = <int, List<_MermaidFlowNode>>{};
    for (final node in nodes) {
      groups.putIfAbsent(levels[node.id] ?? 0, () => []).add(node);
    }
    final orderedLevels = groups.keys.toList()..sort();
    final rects = <String, Rect>{};
    const hPadding = 18.0;
    const vPadding = 18.0;
    const nodeGap = 16.0;
    final maxNodeWidth = direction == Axis.vertical ? 172.0 : 150.0;

    if (direction == Axis.vertical) {
      final yStep = orderedLevels.length <= 1
          ? 0.0
          : (size.height - vPadding * 2 - 42) / (orderedLevels.length - 1);
      for (
        var levelIndex = 0;
        levelIndex < orderedLevels.length;
        levelIndex++
      ) {
        final group = groups[orderedLevels[levelIndex]]!;
        final widths = [
          for (final node in group) _nodeWidth(node.label, maxNodeWidth),
        ];
        final totalWidth =
            widths.fold<double>(0, (total, width) => total + width) +
            nodeGap * (group.length - 1);
        var left = math.max(hPadding, (size.width - totalWidth) / 2);
        final top = vPadding + yStep * levelIndex;
        for (var i = 0; i < group.length; i++) {
          final width = widths[i];
          rects[group[i].id] = Rect.fromLTWH(left, top, width, 42);
          left += width + nodeGap;
        }
      }
    } else {
      final xStep = orderedLevels.length <= 1
          ? 0.0
          : (size.width - hPadding * 2 - maxNodeWidth) /
                (orderedLevels.length - 1);
      for (
        var levelIndex = 0;
        levelIndex < orderedLevels.length;
        levelIndex++
      ) {
        final group = groups[orderedLevels[levelIndex]]!;
        final totalHeight = group.length * 42 + nodeGap * (group.length - 1);
        var top = math.max(vPadding, (size.height - totalHeight) / 2);
        final left = hPadding + xStep * levelIndex;
        for (final node in group) {
          final width = _nodeWidth(node.label, maxNodeWidth);
          rects[node.id] = Rect.fromLTWH(left, top, width, 42);
          top += 42 + nodeGap;
        }
      }
    }
    return rects;
  }

  static double _nodeWidth(String label, double maxWidth) {
    return math.min(maxWidth, math.max(84.0, label.length * 7.2 + 34));
  }
}

class _MermaidFlowNode {
  const _MermaidFlowNode({required this.id, required this.label});

  final String id;
  final String label;
}

class _MermaidFlowEdge {
  const _MermaidFlowEdge({
    required this.from,
    required this.to,
    required this.label,
  });

  final _MermaidFlowNode from;
  final _MermaidFlowNode to;
  final String label;
}

class _MermaidSequenceDiagram implements _MermaidDiagram {
  const _MermaidSequenceDiagram({
    required this.source,
    required this.participants,
    required this.messages,
  });

  @override
  final String source;
  final List<_MermaidParticipant> participants;
  final List<_MermaidSequenceMessage> messages;

  @override
  double get height => math.max(150.0, 104.0 + messages.length * 42.0);

  @override
  void paint(Canvas canvas, Size size, _MermaidPaintSpec spec) {
    if (participants.isEmpty) return;
    final xs = _participantPositions(size.width);
    final participantById = {for (final p in participants) p.id: p};
    final linePaint = Paint()
      ..color = spec.foreground.withValues(alpha: 0.68)
      ..strokeWidth = 1.3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final lifelinePaint = Paint()
      ..color = spec.foreground.withValues(alpha: 0.54)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    for (var i = 0; i < participants.length; i++) {
      final participant = participants[i];
      final x = xs[participant.id]!;
      final rect = Rect.fromCenter(
        center: Offset(x, 28),
        width: 108,
        height: 34,
      );
      _paintParticipant(canvas, rect, participant.label, spec);
      canvas.drawLine(
        Offset(x, rect.bottom + 10),
        Offset(x, size.height - 12),
        lifelinePaint,
      );
    }

    for (var index = 0; index < messages.length; index++) {
      final message = messages[index];
      final fromX = xs[message.from];
      final toX = xs[message.to];
      if (fromX == null || toX == null) continue;
      final y = 84 + index * 42.0;
      final from = participantById[message.from]?.label ?? message.from;
      final to = participantById[message.to]?.label ?? message.to;
      if (fromX == toX) {
        _paintSelfMessage(
          canvas,
          Offset(fromX, y),
          message.label,
          spec,
          linePaint,
        );
      } else {
        _paintStraightArrow(
          canvas,
          Offset(fromX, y),
          Offset(toX, y),
          linePaint,
        );
        _paintSequenceLabel(
          canvas,
          message.label,
          Offset((fromX + toX) / 2, y - 18),
          spec,
        );
      }
      _paintSequenceEndpointLabels(canvas, from, to, fromX, toX, y, spec);
    }
  }

  Map<String, double> _participantPositions(double width) {
    final positions = <String, double>{};
    if (participants.length == 1) {
      positions[participants.first.id] = width / 2;
      return positions;
    }
    const padding = 62.0;
    final step = (width - padding * 2) / (participants.length - 1);
    for (var i = 0; i < participants.length; i++) {
      positions[participants[i].id] = padding + step * i;
    }
    return positions;
  }
}

class _MermaidParticipant {
  const _MermaidParticipant({required this.id, required this.label});

  final String id;
  final String label;
}

class _MermaidSequenceMessage {
  const _MermaidSequenceMessage({
    required this.from,
    required this.to,
    required this.label,
  });

  final String from;
  final String to;
  final String label;
}

void _paintConnector(
  Canvas canvas,
  Offset start,
  Offset end,
  Axis direction,
  Paint paint,
) {
  final path = Path()..moveTo(start.dx, start.dy);
  if (direction == Axis.vertical) {
    final midY = (start.dy + end.dy) / 2;
    path.cubicTo(start.dx, midY, end.dx, midY, end.dx, end.dy);
  } else {
    final midX = (start.dx + end.dx) / 2;
    path.cubicTo(midX, start.dy, midX, end.dy, end.dx, end.dy);
  }
  canvas.drawPath(path, paint);
  _drawArrowHead(canvas, start, end, paint);
}

void _paintStraightArrow(Canvas canvas, Offset start, Offset end, Paint paint) {
  canvas.drawLine(start, end, paint);
  _drawArrowHead(canvas, start, end, paint);
}

void _drawArrowHead(Canvas canvas, Offset start, Offset end, Paint paint) {
  final angle = math.atan2(end.dy - start.dy, end.dx - start.dx);
  const arrowLength = 8.0;
  const arrowSpread = math.pi / 7;
  final path = Path()
    ..moveTo(end.dx, end.dy)
    ..lineTo(
      end.dx - arrowLength * math.cos(angle - arrowSpread),
      end.dy - arrowLength * math.sin(angle - arrowSpread),
    )
    ..moveTo(end.dx, end.dy)
    ..lineTo(
      end.dx - arrowLength * math.cos(angle + arrowSpread),
      end.dy - arrowLength * math.sin(angle + arrowSpread),
    );
  canvas.drawPath(path, paint);
}

void _paintFlowNode(
  Canvas canvas,
  Rect rect,
  _MermaidFlowNode node,
  _MermaidPaintSpec spec, {
  required bool root,
}) {
  final rrect = RRect.fromRectAndRadius(rect, Radius.circular(spec.radius + 2));
  final fill = root
      ? Color.alphaBlend(spec.primary.withValues(alpha: 0.10), spec.surface)
      : Color.alphaBlend(
          spec.foreground.withValues(alpha: 0.025),
          spec.surface,
        );
  final fillPaint = Paint()..color = fill;
  final borderPaint = Paint()
    ..color = root
        ? spec.primary.withValues(alpha: 0.5)
        : spec.border.withValues(alpha: 0.86)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.1;
  canvas.drawRRect(rrect, fillPaint);
  canvas.drawRRect(rrect, borderPaint);
  _paintCenteredText(canvas, node.label, rect.deflate(10), spec.labelStyle);
}

void _paintParticipant(
  Canvas canvas,
  Rect rect,
  String label,
  _MermaidPaintSpec spec,
) {
  final rrect = RRect.fromRectAndRadius(rect, Radius.circular(spec.radius + 2));
  canvas.drawRRect(
    rrect,
    Paint()
      ..color = Color.alphaBlend(
        spec.primary.withValues(alpha: 0.08),
        spec.surface,
      ),
  );
  canvas.drawRRect(
    rrect,
    Paint()
      ..color = spec.primary.withValues(alpha: 0.42)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1,
  );
  _paintCenteredText(canvas, label, rect.deflate(8), spec.labelStyle);
}

void _paintEdgeLabel(
  Canvas canvas,
  String label,
  Offset start,
  Offset end,
  _MermaidPaintSpec spec,
) {
  final center = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
  _paintLabelPill(canvas, label, center, spec, maxWidth: 96);
}

void _paintSequenceLabel(
  Canvas canvas,
  String label,
  Offset center,
  _MermaidPaintSpec spec,
) {
  if (label.isEmpty) return;
  _paintLabelPill(canvas, label, center, spec, maxWidth: 150);
}

void _paintSequenceEndpointLabels(
  Canvas canvas,
  String from,
  String to,
  double fromX,
  double toX,
  double y,
  _MermaidPaintSpec spec,
) {
  if ((toX - fromX).abs() < 150) return;
  _paintSmallText(
    canvas,
    from,
    Offset(fromX, y + 10),
    spec.mutedStyle,
    maxWidth: 80,
  );
  _paintSmallText(
    canvas,
    to,
    Offset(toX, y + 10),
    spec.mutedStyle,
    maxWidth: 80,
  );
}

void _paintSelfMessage(
  Canvas canvas,
  Offset origin,
  String label,
  _MermaidPaintSpec spec,
  Paint paint,
) {
  final path = Path()
    ..moveTo(origin.dx, origin.dy)
    ..relativeLineTo(42, 0)
    ..relativeLineTo(0, 24)
    ..relativeLineTo(-42, 0);
  canvas.drawPath(path, paint);
  _drawArrowHead(
    canvas,
    origin + const Offset(42, 24),
    origin + const Offset(0, 24),
    paint,
  );
  _paintSequenceLabel(canvas, label, origin + const Offset(42, -18), spec);
}

void _paintLabelPill(
  Canvas canvas,
  String text,
  Offset center,
  _MermaidPaintSpec spec, {
  required double maxWidth,
}) {
  if (text.isEmpty) return;
  final painter = TextPainter(
    text: TextSpan(text: text, style: spec.mutedStyle),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '...',
  )..layout(maxWidth: maxWidth);
  final rect = Rect.fromCenter(
    center: center,
    width: painter.width + 12,
    height: painter.height + 7,
  );
  final rrect = RRect.fromRectAndRadius(rect, Radius.circular(spec.radius));
  canvas.drawRRect(
    rrect,
    Paint()
      ..color = Color.alphaBlend(
        spec.foreground.withValues(alpha: 0.045),
        spec.surface,
      ),
  );
  canvas.drawRRect(
    rrect,
    Paint()
      ..color = spec.border.withValues(alpha: 0.64)
      ..style = PaintingStyle.stroke,
  );
  painter.paint(
    canvas,
    Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
  );
}

void _paintCenteredText(
  Canvas canvas,
  String text,
  Rect rect,
  TextStyle style,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
    maxLines: 2,
    ellipsis: '...',
  )..layout(maxWidth: rect.width);
  painter.paint(
    canvas,
    Offset(
      rect.left + (rect.width - painter.width) / 2,
      rect.top + (rect.height - painter.height) / 2,
    ),
  );
}

void _paintSmallText(
  Canvas canvas,
  String text,
  Offset center,
  TextStyle style, {
  required double maxWidth,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
    maxLines: 1,
    ellipsis: '...',
  )..layout(maxWidth: maxWidth);
  painter.paint(
    canvas,
    Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
  );
}

/// A source-preserving block for Markdown constructs without rich block UI.
class RawMarkdownWidget extends StatefulWidget {
  /// Creates a [RawMarkdownWidget] for the block identified by [blockId].
  const RawMarkdownWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.onEvent,
    this.isHtmlComment = false,
    this.isReferenceDefinition = false,
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// The codec identified a standalone HTML comment in this source block.
  final bool isHtmlComment;

  /// A Markdown reference target, such as `[guide]: docs/guide.md`.
  final bool isReferenceDefinition;

  /// The raw Markdown source to preserve.
  final TextDelta delta;

  /// Called when the user edits this block.
  final void Function(BlockEvent) onEvent;

  @override
  State<RawMarkdownWidget> createState() => _RawMarkdownWidgetState();
}

class _RawMarkdownWidgetState extends State<RawMarkdownWidget> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  late final _documentEditing = EmbeddedDocumentEditing(
    _controller,
    _focusNode,
    () => widget.blockId,
  );
  ValueChanged<bool>? _embeddedInputFocusChanged;
  bool _reportedFocus = false;
  bool _editingSource = false;
  bool get _foldable => widget.isHtmlComment || widget.isReferenceDefinition;
  final _rowFocus = FocusNode();
  StreamSubscription<String>? _requests;
  static final _definition = RegExp(r'^\[([^\]\^\n]+)\]:[ \t]+(\S+)$');
  String? get _label {
    if (!widget.isReferenceDefinition) return _commentBody;
    final m = _definition.firstMatch(_source.trim());
    return m == null ? null : '${m[1]} → ${m[2]}';
  }

  // The codec also preserves incomplete comments and lines with trailing
  // content. Only fold a single complete pair of delimiters. Recheck after
  // edits because the original rawKind stays with the block until reopening.
  String? get _commentBody {
    final text = _source.trim();
    if (!text.startsWith('<!--') ||
        text.length < 7 ||
        text.indexOf('-->', 4) != text.length - 3 ||
        text.indexOf('<!--', 4) != -1) {
      return null;
    }
    return text.substring(4, text.length - 3).trim();
  }

  void _openSource() {
    setState(() => _editingSource = true);
    final close = _source.lastIndexOf('-->');
    _controller.selection = TextSelection.collapsed(
      offset: close < 0 || widget.isReferenceDefinition
          ? _source.length
          : _source.substring(0, close).trimRight().length,
    );
    _focusNode.requestFocus();
  }

  String get _source => _controller.text;

  int get _lineCount {
    if (_source.isEmpty) return 3;
    final lines = '\n'.allMatches(_source).length + 1;
    return lines < 3 ? 3 : lines;
  }

  @override
  void initState() {
    super.initState();
    _controller = _HighlightedSourceController(
      text: widget.delta.plainText,
      blockId: widget.blockId,
      language: 'markdown',
    );
    _focusNode = FocusNode(
      onKeyEvent: (node, event) {
        if (_editingSource &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape &&
            _controller.value.composing.isCollapsed) {
          node.unfocus();
          return KeyEventResult.handled;
        }
        return _documentEditing.historyKey(event) ??
            handleEmbeddedTextEditingShortcut(
              _controller,
              event,
              onTextChanged: _handleChanged,
            );
      },
    );
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = BlockEditorScope.maybeOf(context);
    _embeddedInputFocusChanged = scope?.onEmbeddedInputFocusChanged;
    _documentEditing.bind(scope?.controller);
    _requests?.cancel();
    if (_foldable && scope?.readOnly != true) {
      _requests = scope?.controller?.focusRequests.listen((id) {
        if (!mounted || id != widget.blockId) return;
        if (_rowFocus.context != null) {
          _rowFocus.requestFocus();
          unawaited(Scrollable.ensureVisible(context, alignment: 0.5));
        } else if (_focusNode.context != null) {
          _focusNode.requestFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant RawMarkdownWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSource = widget.delta.plainText;
    if (widget.delta != oldWidget.delta) _documentEditing.sync(nextSource);
  }

  @override
  void dispose() {
    if (_reportedFocus) {
      _embeddedInputFocusChanged?.call(false);
    }
    _requests?.cancel();
    _rowFocus.dispose();
    _documentEditing.dispose();
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (_reportedFocus == focused) return;
    _reportedFocus = focused;
    if (!focused && _foldable) {
      setState(() => _editingSource = false);
    }
    _embeddedInputFocusChanged?.call(focused);
  }

  void _handleChanged(String value) {
    setState(() {});
    widget.onEvent(
      RawMarkdownChangedEvent(blockId: widget.blockId, text: value),
    );
  }

  Widget _sourceField(TextStyle style, {bool compact = false}) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    return TextSelectionTheme(
      data: _embeddedTextSelectionTheme(context, editorTheme),
      child: TextField(
        controller: _controller,
        focusNode: _focusNode,
        minLines: compact ? 1 : _lineCount,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        style: compact
            ? style.copyWith(
                fontFeatures: const [
                  FontFeature.disable('calt'),
                  FontFeature.disable('liga'),
                  FontFeature.disable('dlig'),
                ],
              )
            : style,
        cursorColor: _effectiveCursorColor(context, editorTheme),
        decoration: _embeddedTextFieldDecoration(
          contentPadding: compact
              ? const EdgeInsets.symmetric(horizontal: 6)
              : EdgeInsets.zero,
        ),
        onChanged: _handleChanged,
      ),
    );
  }

  static const _commentPadding = 5.0;
  static const _commentLineHeight = 20.0;

  Widget _sourceRow(String body, {required bool readOnly}) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final style = markdownTheme.quoteStyle.copyWith(
      fontSize: 14,
      height: _commentLineHeight / 14,
    );
    final row = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 6,
        vertical: _commentPadding,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 7),
            child: SizedBox(
              height:
                  MediaQuery.textScalerOf(context).scale(14) *
                  _commentLineHeight /
                  14,
              child: Icon(
                widget.isReferenceDefinition
                    ? Icons.link
                    : Icons.chat_bubble_outline_rounded,
                size: 14,
                color: style.color,
              ),
            ),
          ),
          Flexible(
            child: Text(body.isEmpty ? 'Empty comment' : body, style: style),
          ),
        ],
      ),
    );
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        button: !readOnly,
        label: widget.isReferenceDefinition
            ? (readOnly ? 'Link definition' : 'Edit link definition')
            : (readOnly ? 'HTML comment' : 'Edit HTML comment'),
        child: readOnly
            ? row
            : Material(
                type: MaterialType.transparency,
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter):
                        _openSource,
                    const SingleActivator(LogicalKeyboardKey.space):
                        _openSource,
                  },
                  child: InkWell(
                    borderRadius: BorderRadius.circular(editorTheme.radiusSm),
                    focusNode: _rowFocus,
                    onTap: _openSource,
                    hoverColor: editorTheme.foreground.withValues(alpha: 0.05),
                    focusColor: markdownTheme.linkColor.withValues(alpha: 0.14),
                    child: row,
                  ),
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = BlockEditorScope.maybeOf(context);
    final readOnly = scope?.readOnly ?? false;
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final textStyle = _sourceEditorTextStyle(context, markdownTheme);

    if (_foldable && markdownTheme.fileLayout) {
      if (_editingSource && !readOnly) {
        return Material(
          color: markdownTheme.codeBlockBackground,
          borderRadius: BorderRadius.circular(editorTheme.radiusSm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: _commentLineHeight + 2 * _commentPadding,
            ),
            child: Center(
              heightFactor: 1,
              child: _sourceField(textStyle, compact: true),
            ),
          ),
        );
      }
      // Finishing an incomplete comment in the full source field must
      // not replace the field under the caret. Fold it on blur instead.
      final body = _label;
      if (body != null && !_focusNode.hasFocus) {
        return _sourceRow(body, readOnly: readOnly);
      }
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: markdownTheme.codeBlockBackground,
        borderRadius: BorderRadius.all(Radius.circular(editorTheme.radiusMd)),
        border: Border.all(color: markdownTheme.codeBlockBorder),
      ),
      child: Padding(
        padding: markdownTheme.scaleSurfaceInsets(
          const EdgeInsets.fromLTRB(14, 12, 14, 14),
        ),
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.only(
                top: markdownTheme.scaleSurfaceDimension(24),
              ),
              child: readOnly
                  ? SelectableText(_source, style: textStyle)
                  : Material(
                      color: Colors.transparent,
                      child: _sourceField(textStyle),
                    ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: editorTheme.background.withValues(alpha: 0.66),
                  border: Border.all(
                    color: markdownTheme.codeBlockBorder.withValues(
                      alpha: 0.72,
                    ),
                  ),
                  borderRadius: BorderRadius.circular(editorTheme.radiusSm),
                ),
                child: Padding(
                  padding: markdownTheme.scaleSurfaceInsets(
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  ),
                  child: Text(
                    'markdown',
                    style: _sourceLabelTextStyle(
                      textStyle,
                      markdownTheme.codeBlockMutedForeground,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _TableCellNavigationDirection { previous, next, up, down }

enum _TableCellCaretPlacement {
  start,
  end,
  preserveColumnFromStart,
  preserveColumnFromEnd,
}

final class _TableCellNavigationIntent {
  const _TableCellNavigationIntent({
    required this.header,
    required this.rowIndex,
    required this.columnIndex,
    required this.direction,
    required this.placement,
    this.preferredColumn,
    this.insertRowAtEnd = false,
  });

  final bool header;
  final int rowIndex;
  final int columnIndex;
  final _TableCellNavigationDirection direction;
  final _TableCellCaretPlacement placement;
  final int? preferredColumn;
  final bool insertRowAtEnd;
}

final class _ResolvedTableCellNavigation {
  const _ResolvedTableCellNavigation({
    required this.header,
    required this.rowIndex,
    required this.columnIndex,
    required this.placement,
    required this.preferredColumn,
    this.insertRowAtEnd = false,
  });

  final bool header;
  final int rowIndex;
  final int columnIndex;
  final _TableCellCaretPlacement placement;
  final int? preferredColumn;
  final bool insertRowAtEnd;
}

/// A GitHub-style Markdown table block.
class TableWidget extends StatefulWidget {
  /// Space between a file table and adjacent content for the floating
  /// column toolbar (26 px plus clearance) and the append-row button.
  static const double controlGutter = 32;

  /// Creates a [TableWidget] for the block identified by [blockId].
  const TableWidget({
    super.key,
    required this.blockId,
    required this.headers,
    required this.rows,
    required this.alignments,
    required this.onEvent,
    this.attributes = const {},
  });

  /// The id of the block this widget represents.
  final String blockId;

  /// Header cell Markdown text.
  final List<String> headers;

  /// Body row cell Markdown text.
  final List<List<String>> rows;

  /// Optional per-column alignment values: left, center, or right.
  final List<String> alignments;

  /// Block-level rendering attributes such as `textAlign`.
  final Map<String, dynamic> attributes;

  /// Called when the user interacts with this block.
  final void Function(BlockEvent) onEvent;

  @override
  State<TableWidget> createState() => _TableWidgetState();
}

class _TableWidgetState extends State<TableWidget> {
  // The overlay follows the grid. None of these dimensions participate in
  // table layout, so controls neither indent idle tables nor reflow on hover.
  final _controlPortal = OverlayPortalController();
  final _gridLink = LayerLink();
  bool _overControls = false;
  static const double _columnControlGutter = TableWidget.controlGutter;
  static const double _rowHandleGutter = 34;
  static const double _edgeAddGutter = TableWidget.controlGutter;
  // Wide enough for grip + move arrows + align + add/delete (Spec 081).
  static const double _columnControlWidth = 188;

  /// Vertical row handle is narrow (stacked icons); keep within left gutter.
  static const double _rowControlWidth = 28;
  static const double _controlHeight = _TableInlineControls.columnHeight;
  static const double _edgeAddSize = 24;
  static const double _controlGap = (_columnControlGutter - _controlHeight) / 2;
  static const double _defaultColumnWidth = 180;
  static const double _minColumnWidth = 96;
  static const double _maxColumnWidth = 560;
  static const double _defaultRowMinHeight = 36;
  static const double _minRowHeight = 32;
  static const double _maxRowHeight = 360;

  final _horizontal = ScrollController();
  final GlobalKey _tableShellKey = GlobalKey();
  final GlobalKey _tableKey = GlobalKey();
  _TableDrag? _drag;

  final Map<int, GlobalKey> _headerCellKeys = {};
  final Map<int, GlobalKey> _rowCellKeys = {};
  final Map<String, GlobalKey<_TableCellContentState>> _cellStateKeys = {};
  final Map<int, double> _columnWidths = {};
  final Map<int, double> _rowMinHeights = {};
  int? _activeRowIndex;
  int? _activeColumnIndex;
  bool _showRowControls = false;
  bool _hoveringTable = false;

  /// Bumps to cancel deferred hover activations after pointer leave.
  int _hoverActivationEpoch = 0;
  bool _anchorUpdateScheduled = false;
  Rect? _activeColumnRect;
  Rect? _activeRowRect;
  int _structureVersion = 0;
  List<String>? _optimisticHeaders;
  List<List<String>>? _optimisticRows;
  List<String>? _optimisticAlignments;
  StreamSubscription<String>? _focusRequests;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _focusRequests?.cancel();
    _focusRequests = BlockEditorScope.maybeOf(context)
        ?.controller
        ?.focusRequests
        .listen((id) {
          if (!mounted || widget.blockId != id || widget.rows.isEmpty) return;
          _cellStateKey(
            header: false,
            rowIndex: 0,
            columnIndex: 0,
          ).currentState?.focusFromKeyboard(
            placement: _TableCellCaretPlacement.start,
            preferredColumn: null,
          );
        });
  }

  @override
  void dispose() {
    _focusRequests?.cancel();
    _horizontal.dispose();
    _resetDrag();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _syncDimensionAttributes();
  }

  @override
  void didUpdateWidget(covariant TableWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDimensionAttributes();
    if (!_hasOptimisticTable && _drag == null) return;
    final widgetChanged =
        !_sameStringList(widget.headers, oldWidget.headers) ||
        !_sameRows(widget.rows, oldWidget.rows) ||
        !_sameStringList(widget.alignments, oldWidget.alignments);
    if (widgetChanged || widget.blockId != oldWidget.blockId) _resetDrag();
    if (widgetChanged || _optimisticTableMatchesWidget()) {
      _optimisticHeaders = null;
      _optimisticRows = null;
      _optimisticAlignments = null;
    }
  }

  void _syncDimensionAttributes() {
    _replaceDimensions(
      _columnWidths,
      _dimensionMapFromAttribute(
        widget.attributes['tableColumnWidths'],
        min: _minColumnWidth,
        max: _maxColumnWidth,
      ),
    );
    _replaceDimensions(
      _rowMinHeights,
      _dimensionMapFromAttribute(
        widget.attributes['tableRowHeights'],
        min: _minRowHeight,
        max: _maxRowHeight,
      ),
    );
  }

  void _replaceDimensions(Map<int, double> target, Map<int, double> source) {
    target
      ..clear()
      ..addAll(source);
  }

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final readOnly = BlockEditorScope.maybeOf(context)?.readOnly ?? false;
    if (readOnly && _drag != null) _resetDrag();
    final sourceHeaders = _optimisticHeaders ?? widget.headers;
    final sourceRows = _optimisticRows ?? widget.rows;
    final sourceAlignments = _optimisticAlignments ?? widget.alignments;
    final effectiveHeaders = sourceHeaders.isEmpty
        ? const ['Column 1', 'Column 2']
        : sourceHeaders;
    final columnCount = effectiveHeaders.length;
    final effectiveRows = sourceRows.isEmpty
        ? [List.filled(columnCount, ''), List.filled(columnCount, '')]
        : sourceRows.map((row) => _normalizeRow(row, columnCount)).toList();
    final rowOrder = _order(Axis.vertical, effectiveRows.length);
    final columnOrder = _order(Axis.horizontal, columnCount);
    final activeRowIndex = _activeRow(effectiveRows.length);
    final activeColumnIndex = _activeColumn(columnCount);
    final allowControls = !readOnly;
    final hasFocusedField = _anyCellFocused();
    final hasTrackedCell =
        _activeRowIndex != null || _activeColumnIndex != null;
    final showControls =
        allowControls &&
        (_drag != null || _hoveringTable || hasFocusedField || hasTrackedCell);
    // Hover moves the toolbar anchors, not the insertion point. File tables
    // identify the editing cell by its ring and tint only the hovered cell.
    final showCrossBand = hasFocusedField && !markdownTheme.fileLayout;
    if (showControls && _drag == null) {
      _scheduleControlAnchorUpdate(activeRowIndex, activeColumnIndex);
    }

    return Align(
      alignment: _blockAlignmentForAttributes(widget.attributes),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: _crossAxisAlignmentForAttributes(widget.attributes),
        children: [
          Padding(
            // Reserve the part of the tool gutters missing from a compact
            // document inset. This never changes when entering or leaving.
            padding: markdownTheme.fileLayout && !readOnly
                ? EdgeInsets.only(
                    left: math.max(
                      0,
                      _rowHandleGutter - markdownTheme.pagePadding.left,
                    ),
                    right: math.max(
                      0,
                      _edgeAddGutter - markdownTheme.pagePadding.right,
                    ),
                  )
                : EdgeInsets.zero,
            child: MouseRegion(
              cursor: readOnly
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.text,
              onEnter: readOnly
                  ? null
                  : (_) {
                      if (!_hoveringTable) {
                        _controlPortal.show();
                        setState(() => _hoveringTable = true);
                      }
                    },
              onExit: readOnly ? null : (_) => _leaveTable(),
              child: _wrapReadonlyTap(
                readOnly: readOnly,
                child: OverlayPortal(
                  controller: _controlPortal,
                  overlayChildBuilder: (context) => !showControls
                      ? const SizedBox.shrink()
                      : _controlLayer(
                          rowCount: effectiveRows.length,
                          columnCount: columnCount,
                          alignments: sourceAlignments,
                          activeRowIndex: activeRowIndex,
                          activeColumnIndex: activeColumnIndex,
                        ),
                  child: CompositedTransformTarget(
                    link: _gridLink,
                    key: _tableShellKey,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(editorTheme.radiusSm),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: editorTheme.background,
                          border: Border.all(
                            color: markdownTheme.tableBorder,
                            width: 1,
                          ),
                          borderRadius: BorderRadius.circular(
                            editorTheme.radiusSm,
                          ),
                        ),
                        child: RawScrollbar(
                          controller: _horizontal,
                          thumbVisibility: true,
                          thickness: 4,
                          radius: const Radius.circular(4),
                          thumbColor: editorTheme.mutedForeground.withValues(
                            alpha: .62,
                          ),
                          child: SingleChildScrollView(
                            controller: _horizontal,
                            scrollDirection: Axis.horizontal,
                            // No rubber-band bounce on wide tables (match IDE).
                            physics: const ClampingScrollPhysics(
                              parent: RangeMaintainingScrollPhysics(),
                            ),
                            child: Table(
                              key: _tableKey,
                              defaultColumnWidth: const IntrinsicColumnWidth(),
                              columnWidths: {
                                for (
                                  var column = 0;
                                  column < columnCount;
                                  column++
                                )
                                  if (_columnWidths[columnOrder[column]] !=
                                      null)
                                    column: FixedColumnWidth(
                                      _columnWidths[columnOrder[column]]!,
                                    ),
                              },
                              border: TableBorder(
                                horizontalInside: BorderSide(
                                  color: markdownTheme.tableBorder,
                                  width: 0.8,
                                ),
                                verticalInside: BorderSide(
                                  color: markdownTheme.tableBorder,
                                  width: 0.8,
                                ),
                              ),
                              children: [
                                _buildRow(
                                  context,
                                  cells: effectiveHeaders,
                                  columnOrder: columnOrder,
                                  columnCount: columnCount,
                                  rowIndex: -1,
                                  header: true,
                                  readOnly: readOnly,
                                  rowCount: effectiveRows.length,
                                  activeRowIndex: activeRowIndex,
                                  activeColumnIndex: activeColumnIndex,
                                  alignments: sourceAlignments,
                                  showCrossBand: showCrossBand,
                                ),
                                for (final index in rowOrder)
                                  _buildRow(
                                    context,
                                    cells: effectiveRows[index],
                                    columnOrder: columnOrder,
                                    columnCount: columnCount,
                                    rowIndex: index,
                                    readOnly: readOnly,
                                    rowCount: effectiveRows.length,
                                    activeRowIndex: activeRowIndex,
                                    activeColumnIndex: activeColumnIndex,
                                    alignments: sourceAlignments,
                                    showCrossBand: showCrossBand,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _wrapReadonlyTap({required bool readOnly, required Widget child}) {
    if (!readOnly) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) =>
          widget.onEvent(TapEvent(blockId: widget.blockId, offset: 0)),
      child: child,
    );
  }

  int? _activeRow(int rowCount) {
    if (_activeRowIndex == null || rowCount <= 0) return null;
    return _activeRowIndex!.clamp(0, rowCount - 1).toInt();
  }

  int? _activeColumn(int columnCount) {
    if (_activeColumnIndex == null || columnCount <= 0) return null;
    return _activeColumnIndex!.clamp(0, columnCount - 1).toInt();
  }

  void _activateCell({
    required int rowIndex,
    required int columnIndex,
    required int rowCount,
    required int columnCount,
    required bool fromHover,
  }) {
    if (_drag != null) return;
    final fallbackRow = rowCount <= 0 ? 0 : rowCount - 1;
    final nextRow = rowIndex < 0
        ? _activeRow(rowCount) ?? fallbackRow
        : rowIndex.clamp(0, rowCount - 1).toInt();
    final nextColumn = columnIndex.clamp(0, columnCount - 1).toInt();
    final nextShowRowControls = rowIndex >= 0;
    final nextHoveringTable = _hoveringTable || fromHover;
    if (_activeRowIndex == nextRow &&
        _activeColumnIndex == nextColumn &&
        _showRowControls == nextShowRowControls &&
        _hoveringTable == nextHoveringTable) {
      return;
    }

    void apply() {
      if (!mounted) return;
      if (!_controlPortal.isShowing) _controlPortal.show();
      if (_activeRowIndex == nextRow &&
          _activeColumnIndex == nextColumn &&
          _showRowControls == nextShowRowControls &&
          _hoveringTable == nextHoveringTable) {
        return;
      }
      setState(() {
        _activeRowIndex = nextRow;
        _activeColumnIndex = nextColumn;
        _showRowControls = nextShowRowControls;
        _hoveringTable = nextHoveringTable;
      });
      _scheduleControlAnchorUpdate(nextRow, nextColumn);
    }

    // Hover runs inside hit-test; rebuilding every TextField there invalidates
    // TextPainters mid-frame ("Text layout not available"). Defer hover
    // activation to the next frame. Clicks/focus apply immediately.
    if (fromHover) {
      final epoch = ++_hoverActivationEpoch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Drop stale hover work after leave / newer hover / focus activate.
        if (!mounted || epoch != _hoverActivationEpoch) return;
        // Pointer already left the table — do not resurrect highlights.
        if (!_hoveringTable && !_anyCellFocused()) return;
        apply();
      });
      return;
    }
    // Real focus/click supersedes any pending hover activation.
    _hoverActivationEpoch++;
    apply();
  }

  void _handleCellNavigation(_TableCellNavigationIntent intent) {
    final headers = _currentHeaders();
    final rows = _currentRows(headers.length);
    final columnCount = headers.length;
    final rowCount = rows.length;
    if (columnCount <= 0) return;

    final target = _resolveNavigationTarget(
      intent,
      rowCount: rowCount,
      columnCount: columnCount,
    );
    if (target == null) return;

    if (target.insertRowAtEnd) {
      _emitTableAction(
        TableRowInsertedEvent(blockId: widget.blockId, index: rowCount),
        nextRowIndex: rowCount,
        nextColumnIndex: target.columnIndex,
      );
      _focusCellAfterFrame(
        header: false,
        rowIndex: rowCount,
        columnIndex: target.columnIndex,
        placement: target.placement,
        preferredColumn: target.preferredColumn,
      );
      return;
    }

    final nextRow = target.header ? null : target.rowIndex;
    setState(() {
      _activeRowIndex = nextRow;
      _activeColumnIndex = target.columnIndex;
      _showRowControls = !target.header;
      _hoveringTable = true;
    });
    _scheduleControlAnchorUpdate(nextRow, target.columnIndex);
    _focusCellAfterFrame(
      header: target.header,
      rowIndex: target.rowIndex,
      columnIndex: target.columnIndex,
      placement: target.placement,
      preferredColumn: target.preferredColumn,
    );
  }

  _ResolvedTableCellNavigation? _resolveNavigationTarget(
    _TableCellNavigationIntent intent, {
    required int rowCount,
    required int columnCount,
  }) {
    final sourceOrdinal = intent.header ? 0 : intent.rowIndex + 1;
    final totalOrdinals = rowCount + 1;
    var targetOrdinal = sourceOrdinal;
    var targetColumn = intent.columnIndex;

    switch (intent.direction) {
      case _TableCellNavigationDirection.previous:
        if (targetColumn > 0) {
          targetColumn--;
        } else if (targetOrdinal > 0) {
          targetOrdinal--;
          targetColumn = columnCount - 1;
        } else {
          return null;
        }
      case _TableCellNavigationDirection.next:
        if (targetColumn < columnCount - 1) {
          targetColumn++;
        } else if (targetOrdinal < totalOrdinals - 1) {
          targetOrdinal++;
          targetColumn = 0;
        } else if (intent.insertRowAtEnd) {
          return _ResolvedTableCellNavigation(
            header: false,
            rowIndex: rowCount,
            columnIndex: 0,
            placement: intent.placement,
            preferredColumn: intent.preferredColumn,
            insertRowAtEnd: true,
          );
        } else {
          return null;
        }
      case _TableCellNavigationDirection.up:
        if (targetOrdinal <= 0) return null;
        targetOrdinal--;
      case _TableCellNavigationDirection.down:
        if (targetOrdinal >= totalOrdinals - 1) return null;
        targetOrdinal++;
    }

    return _ResolvedTableCellNavigation(
      header: targetOrdinal == 0,
      rowIndex: targetOrdinal == 0 ? -1 : targetOrdinal - 1,
      columnIndex: targetColumn,
      placement: intent.placement,
      preferredColumn: intent.preferredColumn,
    );
  }

  void _focusCellAfterFrame({
    required bool header,
    required int rowIndex,
    required int columnIndex,
    required _TableCellCaretPlacement placement,
    required int? preferredColumn,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _cellStateKey(
        header: header,
        rowIndex: rowIndex,
        columnIndex: columnIndex,
      ).currentState?.focusFromKeyboard(
        placement: placement,
        preferredColumn: preferredColumn,
      );
    });
  }

  /// True when a cell [TextField] still holds focus (tap/keyboard edit).
  bool _anyCellFocused() {
    for (final key in _cellStateKeys.values) {
      final state = key.currentState;
      if (state != null && state._focusNode.hasFocus) return true;
    }
    return false;
  }

  void _leaveTable() {
    // The overlay and grid are separate hit-test branches. Allow the new
    // region's enter event to run before clearing the active anchors.
    _hoveringTable = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_hoveringTable && !_overControls) _clearHoverControls();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _clearHoverControls() {
    if (_drag != null) return;
    // Cancel any deferred hover activation so it cannot re-apply after leave.
    _hoverActivationEpoch++;
    // Cell states are keyed and can keep `_cellHover` if onExit was skipped
    // during a rebuild — force-clear every cell wash on table leave.
    for (final key in _cellStateKeys.values) {
      key.currentState?._forceClearHover();
    }
    // Leaving the table MouseRegion must not wipe a focused cell — controls
    // sit in dynamic gutters and the pointer often exits the grid first.
    // Pure hover activation (no focused field) still clears, for the
    // "hides controls outside hover" contract.
    final keepForFocus = _anyCellFocused();
    if (!keepForFocus) _controlPortal.hide();
    if (!_hoveringTable &&
        !keepForFocus &&
        _activeRowIndex == null &&
        _activeColumnIndex == null &&
        !_showRowControls &&
        _activeColumnRect == null &&
        _activeRowRect == null) {
      return;
    }
    setState(() {
      _hoveringTable = false;
      if (!keepForFocus) {
        _activeRowIndex = null;
        _activeColumnIndex = null;
        _showRowControls = false;
        _activeColumnRect = null;
        _activeRowRect = null;
      }
    });
  }

  List<int> _order(Axis axis, int length) {
    final drag = _drag;
    return List.generate(
      length,
      (slot) => drag?.axis == axis
          ? movedTableIndex(slot, drag!.to, drag.from)
          : slot,
    );
  }

  _TableReorderCallbacks _reorderCallbacks(Axis axis, int from) => (
    start: (details) => _startReorder(axis, from, details.globalPosition),
    update: (details) {
      final drag = _drag;
      if (drag == null) return;
      final to = drag.track(details.globalPosition);
      if (drag.to != to) setState(() => drag.to = to);
    },
    end: (_) => _finishReorder(commit: true),
    cancel: () => _finishReorder(commit: false),
  );

  void _startReorder(Axis axis, int from, Offset origin) {
    final table = _tableKey.currentContext?.findRenderObject() as RenderTable?;
    final shell =
        _tableShellKey.currentContext?.findRenderObject() as RenderBox?;
    if (_drag != null || table == null || shell == null) return;
    // Freeze the original boundaries. Measuring the reordered layout on
    // every move would make unequal columns swap back under a still pointer.
    final offset = table.localToGlobal(Offset.zero, ancestor: shell);
    final rows = List.generate(
      table.rows,
      (i) => table.getRowBox(i).shift(offset),
    );
    final columns = <Rect>[];
    for (var i = 0; i < table.columns; i++) {
      final box =
          _headerCellKey(i).currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final left = box.localToGlobal(Offset.zero, ancestor: shell).dx;
      columns.add(Rect.fromLTWH(left, 0, box.size.width, table.size.height));
    }
    final isRow = axis == Axis.vertical;
    final bands = isRow ? rows.sublist(1) : columns;
    if (from >= bands.length) return;
    final parts = <Widget>[];
    final theme = MarkdownDocumentThemeData.fromContext(context);
    final padding = theme.scaleSurfaceInsets(_TableCellContent.padding);
    for (var i = 0; i < (isRow ? columns.length : rows.length); i++) {
      final row = isRow ? from + 1 : i;
      final column = isRow ? i : from;
      final cell = _cellStateKey(
        header: row == 0,
        rowIndex: row - 1,
        columnIndex: column,
      ).currentState;
      if (cell == null) return;
      final bounds = rows[row]
          .intersect(columns[column])
          .shift(-bands[from].topLeft);
      parts.add(
        Positioned.fromRect(
          rect: bounds,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: row == 0 ? theme.tableHeaderBackground : null,
              border: Border.all(color: theme.tableBorder, width: 0.4),
            ),
            child: Padding(
              padding: padding,
              child: RichText(
                text: cell._controller.buildTextSpan(
                  context: cell.context,
                  style: cell.widget.baseStyle,
                  withComposing: false,
                ),
                textAlign: cell.widget.textAlign,
                textScaler: MediaQuery.textScalerOf(context),
              ),
            ),
          ),
        ),
      );
    }
    _hoverActivationEpoch++;
    HardwareKeyboard.instance.addHandler(_escapeReorder);
    setState(() {
      _drag = _TableDrag(axis, from, origin, bands, Stack(children: parts));
    });
  }

  bool _escapeReorder(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    _finishReorder(commit: false);
    return true;
  }

  void _resetDrag() {
    if (_drag == null) return;
    HardwareKeyboard.instance.removeHandler(_escapeReorder);
    _drag!.distance.dispose();
    _drag = null;
  }

  void _finishReorder({required bool commit}) {
    final drag = _drag;
    if (drag == null) return;
    final from = drag.from;
    final to = drag.to;
    setState(_resetDrag);
    if (commit && from != to) {
      final isRow = drag.axis == Axis.vertical;
      _emitTableAction(
        isRow
            ? TableRowMovedEvent(
                blockId: widget.blockId,
                fromIndex: from,
                toIndex: to,
              )
            : TableColumnMovedEvent(
                blockId: widget.blockId,
                fromIndex: from,
                toIndex: to,
              ),
        nextRowIndex: isRow ? to : _activeRowIndex,
        nextColumnIndex: isRow ? _activeColumnIndex : to,
      );
    }
    if (!_overControls && !_hoveringTable) _leaveTable();
  }

  void _resizeColumn(int column, double delta) {
    if (delta == 0) return;
    final current = _columnWidths[column] ?? _measuredColumnWidth(column);
    setState(() {
      _columnWidths[column] = (current + delta)
          .clamp(_minColumnWidth, _maxColumnWidth)
          .toDouble();
    });
    _scheduleControlAnchorUpdate(_activeRowIndex, _activeColumnIndex);
  }

  void _commitColumnResize(int column) {
    final width = _columnWidths[column];
    if (width == null) return;
    widget.onEvent(
      TableColumnResizedEvent(
        blockId: widget.blockId,
        columnIndex: column,
        width: _stableDimension(width),
      ),
    );
  }

  void _resizeRow(int row, double delta) {
    if (delta == 0) return;
    final current = _rowMinHeights[row] ?? _measuredRowHeight(row);
    setState(() {
      _rowMinHeights[row] = (current + delta)
          .clamp(_minRowHeight, _maxRowHeight)
          .toDouble();
    });
    _scheduleControlAnchorUpdate(_activeRowIndex, _activeColumnIndex);
  }

  void _commitRowResize(int row) {
    final height = _rowMinHeights[row];
    if (height == null) return;
    widget.onEvent(
      TableRowResizedEvent(
        blockId: widget.blockId,
        rowIndex: row,
        height: _stableDimension(height),
      ),
    );
  }

  double _measuredColumnWidth(int column) {
    final key = _headerCellKeys[column];
    final box = key?.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      return box.size.width.clamp(_minColumnWidth, _maxColumnWidth).toDouble();
    }
    return _defaultColumnWidth;
  }

  double _measuredRowHeight(int row) {
    final key = _rowCellKeys[row];
    final box = key?.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      return box.size.height.clamp(_minRowHeight, _maxRowHeight).toDouble();
    }
    return _defaultRowMinHeight;
  }

  TableRow _buildRow(
    BuildContext context, {
    required List<String> cells,
    required List<int> columnOrder,
    required int columnCount,
    required int rowIndex,
    required bool readOnly,
    required int rowCount,
    required int? activeRowIndex,
    required int? activeColumnIndex,
    required List<String> alignments,
    required bool showCrossBand,
    bool header = false,
  }) {
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final baseStyle = header
        ? markdownTheme.tableHeaderStyle
        : markdownTheme.tableCellStyle;
    final defaultRowMinHeight = markdownTheme.scaleSurfaceDimension(
      _defaultRowMinHeight,
    );
    final rowMinHeight = header
        ? defaultRowMinHeight
        : math.max(
            _rowMinHeights[rowIndex] ?? defaultRowMinHeight,
            _estimatedRowHeight(cells, baseStyle, markdownTheme),
          );
    return TableRow(
      key: ValueKey(rowIndex),
      decoration: BoxDecoration(
        color: header ? markdownTheme.tableHeaderBackground : null,
      ),
      children: [
        for (final column in columnOrder)
          _TableCellContent(
            key: _cellStateKey(
              header: header,
              rowIndex: rowIndex,
              columnIndex: column,
            ),
            cellKey: header
                ? _headerCellKey(column)
                : column == columnCount - 1
                ? _rowCellKey(rowIndex)
                : null,
            blockId: '${widget.blockId}_table_${rowIndex}_$column',
            tableBlockId: widget.blockId,
            text: column < cells.length ? cells[column] : '',
            baseStyle: baseStyle,
            textAlign: _alignmentFor(column, alignments),
            header: header,
            rowIndex: rowIndex,
            columnIndex: column,
            // "active" drives control anchoring only; cell fill uses focus/hover.
            active: header
                ? activeColumnIndex == column && !_showRowControls
                : activeRowIndex == rowIndex && activeColumnIndex == column,
            inActiveColumn:
                showCrossBand &&
                activeColumnIndex != null &&
                activeColumnIndex == column,
            inActiveRow:
                showCrossBand &&
                !header &&
                activeRowIndex != null &&
                activeRowIndex == rowIndex,
            readOnly: readOnly,
            minRowHeight: rowMinHeight,
            showColumnResizeHandle: !readOnly,
            showRowResizeHandle: !readOnly && !header,
            onColumnResizeDelta: (delta) => _resizeColumn(column, delta),
            onColumnResizeEnd: () => _commitColumnResize(column),
            onRowResizeDelta: !header
                ? (delta) => _resizeRow(rowIndex, delta)
                : null,
            onRowResizeEnd: !header ? () => _commitRowResize(rowIndex) : null,
            onBlur: () {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted &&
                    !_overControls &&
                    !_hoveringTable &&
                    !_anyCellFocused()) {
                  _clearHoverControls();
                }
              });
            },
            onActivate: () => _activateCell(
              rowIndex: rowIndex,
              columnIndex: column,
              rowCount: rowCount,
              columnCount: columnCount,
              fromHover: false,
            ),
            onHover: () => _activateCell(
              rowIndex: rowIndex,
              columnIndex: column,
              rowCount: rowCount,
              columnCount: columnCount,
              fromHover: true,
            ),
            onNavigate: _handleCellNavigation,
            onEvent: widget.onEvent,
          ),
      ],
    );
  }

  double _estimatedRowHeight(
    List<String> cells,
    TextStyle style,
    MarkdownDocumentThemeData markdownTheme,
  ) {
    final lineHeight = _textLineHeight(style);
    var maxLines = 1;
    for (final cell in cells) {
      final normalized = cell.replaceAll(
        RegExp(r'<br\s*/?>', caseSensitive: false),
        '\n',
      );
      maxLines = math.max(maxLines, '\n'.allMatches(normalized).length + 1);
    }
    return lineHeight * maxLines + markdownTheme.scaleSurfaceDimension(18);
  }

  Widget _controlLayer({
    required int rowCount,
    required int columnCount,
    required List<String> alignments,
    required int? activeRowIndex,
    required int? activeColumnIndex,
  }) {
    final grid =
        _tableShellKey.currentContext?.findRenderObject() as RenderBox?;
    if (grid == null || !grid.hasSize) return const SizedBox.shrink();
    final global = grid.localToGlobal(Offset.zero);
    final size = grid.size;
    var edgeRoom = MediaQuery.sizeOf(context).width - global.dx - size.width;
    var leftRoom = global.dx;
    // A split pane can start well inside the window. Prefer the free side
    // of the document viewport so the row grip does not cover its divider.
    final viewport = Scrollable.maybeOf(
      context,
      axis: Axis.vertical,
    )?.context.findRenderObject();
    var flipRow = global.dx < _rowHandleGutter;
    if (viewport is RenderBox && viewport.hasSize) {
      final x = viewport.globalToLocal(global).dx;
      final room = viewport.size.width - x - size.width;
      leftRoom = x;
      edgeRoom = room;
      flipRow =
          x <= _rowHandleGutter && room >= _rowHandleGutter + _edgeAddGutter;
    }
    var dragBounds = (Offset.zero & size).inflate(18);
    if (_drag != null && viewport is RenderBox && viewport.hasSize) {
      final pane = -viewport.globalToLocal(global) & viewport.size;
      dragBounds = dragBounds.intersect(pane);
    }
    final flipColumn = global.dy < _columnControlGutter;
    final left = flipRow ? 0.0 : _rowHandleGutter;
    final top = flipColumn ? 0.0 : _columnControlGutter;
    final shellSize = Size(
      size.width + _rowHandleGutter + _edgeAddGutter,
      size.height + _columnControlGutter + _edgeAddGutter,
    );
    final gridRect = Offset(left, top) & size;
    return Positioned.fill(
      child: CompositedTransformFollower(
        link: _gridLink,
        showWhenUnlinked: false,
        offset: Offset(-left, -top),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: 0,
              width: shellSize.width,
              height: shellSize.height,
              child: MouseRegion(
                opaque: _drag != null,
                cursor: _drag == null
                    ? MouseCursor.defer
                    : SystemMouseCursors.grabbing,
                hitTestBehavior: _drag == null
                    ? HitTestBehavior.translucent
                    : HitTestBehavior.opaque,
                onEnter: (_) => _overControls = true,
                onExit: (_) {
                  _overControls = false;
                  if (!_hoveringTable) _leaveTable();
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        ignoring: _drag != null,
                        child: Opacity(
                          opacity: _drag == null ? 1 : 0,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: _buildControlOverlays(
                              rowCount: rowCount,
                              columnCount: columnCount,
                              alignments: alignments,
                              activeRowIndex: activeRowIndex,
                              activeColumnIndex: activeColumnIndex,
                              shellSize: shellSize,
                              gridRect: gridRect,
                              flipRow: flipRow,
                              flipColumn: flipColumn,
                              edgeRoom: edgeRoom,
                              leftRoom: leftRoom,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_drag case final drag?)
                      Positioned.fromRect(
                        rect: gridRect,
                        child: ClipRect(
                          clipper: _TableDragClip(dragBounds),
                          child: _TableDragFeedback(
                            drag: drag,
                            flipRow: flipRow,
                            flipColumn: flipColumn,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildControlOverlays({
    required int rowCount,
    required int columnCount,
    required List<String> alignments,
    required int? activeRowIndex,
    required int? activeColumnIndex,
    required Size shellSize,
    required Rect gridRect,
    required bool flipRow,
    required bool flipColumn,
    required double edgeRoom,
    required double leftRoom,
  }) {
    final overlays = <Widget>[];
    final maxTop = math.max(0.0, shellSize.height - _controlHeight);
    final tableLeft = gridRect.left;
    final tableTop = gridRect.top;
    final tableRight = gridRect.right;
    final tableBottom = gridRect.bottom;
    final tableWidth = gridRect.width;
    final tableHeight = gridRect.height;
    final rightOffset = flipRow ? _rowHandleGutter : 0.0;
    final bottomOffset = flipColumn ? _columnControlGutter : 0.0;
    final edgeLimit = tableRight + edgeRoom - _edgeAddSize;
    // Notion-style edge + rails: append column / row at the table end.
    overlays.add(
      Positioned(
        left: math.min(
          edgeLimit,
          tableRight + rightOffset + (_edgeAddGutter - _edgeAddSize) / 2,
        ),
        top: tableTop + (tableHeight - _edgeAddSize) / 2,
        child: _TableEdgeAddButton(
          tooltip: 'Add column',
          onPressed: () => _emitTableAction(
            TableColumnInsertedEvent(
              blockId: widget.blockId,
              index: columnCount,
            ),
            nextRowIndex: activeRowIndex,
            nextColumnIndex: columnCount,
          ),
        ),
      ),
    );
    overlays.add(
      Positioned(
        left: tableLeft + (tableWidth - _edgeAddSize) / 2,
        top: tableBottom + bottomOffset + (_edgeAddGutter - _edgeAddSize) / 2,
        child: _TableEdgeAddButton(
          tooltip: 'Add row',
          onPressed: () => _emitTableAction(
            TableRowInsertedEvent(blockId: widget.blockId, index: rowCount),
            nextRowIndex: rowCount,
            nextColumnIndex: activeColumnIndex ?? 0,
          ),
        ),
      ),
    );

    if (activeColumnIndex != null && _activeColumnRect != null) {
      final column = activeColumnIndex;
      final rect = _activeColumnRect!.shift(gridRect.topLeft);
      final minLeft = math.max(0.0, tableLeft - leftRoom + 2);
      final maxLeft = math.max(
        minLeft,
        math.min(shellSize.width, tableRight + edgeRoom - 2) -
            _columnControlWidth,
      );
      overlays.add(
        Positioned(
          left: (rect.center.dx - _columnControlWidth / 2).clamp(
            minLeft,
            maxLeft,
          ),
          top: flipColumn
              ? tableBottom + _controlGap
              : (rect.top - _controlHeight - _controlGap).clamp(0.0, maxTop),
          child: _TableInlineControls(
            axis: Axis.horizontal,
            addTooltip: 'Add column right',
            deleteTooltip: 'Delete column ${column + 1}',
            activeAlignment: column < alignments.length
                ? alignments[column]
                : null,
            onAlign: (alignment) => _emitTableAction(
              TableColumnAlignmentChangedEvent(
                blockId: widget.blockId,
                columnIndex: column,
                alignment: alignment,
              ),
              nextRowIndex: activeRowIndex,
              nextColumnIndex: column,
            ),
            onAdd: () => _emitTableAction(
              TableColumnInsertedEvent(
                blockId: widget.blockId,
                index: column + 1,
              ),
              nextRowIndex: activeRowIndex,
              nextColumnIndex: column + 1,
            ),
            onDelete: columnCount > 1
                ? () => _emitTableAction(
                    TableColumnDeletedEvent(
                      blockId: widget.blockId,
                      index: column,
                    ),
                    nextRowIndex: activeRowIndex,
                    nextColumnIndex: column.clamp(0, columnCount - 2).toInt(),
                  )
                : null,
            onMoveEarlier: column > 0
                ? () => _emitTableAction(
                    TableColumnMovedEvent(
                      blockId: widget.blockId,
                      fromIndex: column,
                      toIndex: column - 1,
                    ),
                    nextRowIndex: activeRowIndex,
                    nextColumnIndex: column - 1,
                  )
                : null,
            onMoveLater: column < columnCount - 1
                ? () => _emitTableAction(
                    TableColumnMovedEvent(
                      blockId: widget.blockId,
                      fromIndex: column,
                      toIndex: column + 1,
                    ),
                    nextRowIndex: activeRowIndex,
                    nextColumnIndex: column + 1,
                  )
                : null,
            reorder: columnCount > 1
                ? _reorderCallbacks(Axis.horizontal, column)
                : null,
          ),
        ),
      );
    }

    if (_showRowControls && activeRowIndex != null) {
      final row = activeRowIndex;
      final column = activeColumnIndex ?? 0;
      // Prefer measured row rect; fall back to column rect / shell so row
      // controls still appear when hovering a non-last-column cell.
      final rect = (_activeRowRect ?? _activeColumnRect)?.shift(
        gridRect.topLeft,
      );
      // The row strip stacks a grip and two buttons vertically.
      // Center its full height, including at the last row of a short table.
      const stripHeight = _TableInlineControls.rowHeight;
      final top = ((rect ?? gridRect).center.dy - stripHeight / 2)
          .clamp(tableTop, math.max(tableTop, tableBottom - stripHeight))
          .toDouble();
      // Notion: row grip + actions sit on the LEFT of the grid.
      final left = flipRow
          ? math.min(tableRight + 2, tableRight + edgeRoom - _rowControlWidth)
          : math.max(
              tableLeft - leftRoom + 2,
              (_rowHandleGutter - _rowControlWidth) / 2,
            );
      overlays.add(
        Positioned(
          left: left,
          top: top,
          child: _TableInlineControls(
            axis: Axis.vertical,
            tooltipAnchor: flipRow
                ? Alignment.centerRight
                : Alignment.centerLeft,
            addTooltip: 'Add row below',
            deleteTooltip: 'Delete row ${row + 1}',
            onAdd: () => _emitTableAction(
              TableRowInsertedEvent(blockId: widget.blockId, index: row + 1),
              nextRowIndex: row + 1,
              nextColumnIndex: column,
            ),
            onDelete: rowCount > 1
                ? () => _emitTableAction(
                    TableRowDeletedEvent(blockId: widget.blockId, index: row),
                    nextRowIndex: row.clamp(0, rowCount - 2).toInt(),
                    nextColumnIndex: column,
                  )
                : null,
            reorder: rowCount > 1
                ? _reorderCallbacks(Axis.vertical, row)
                : null,
          ),
        ),
      );
    }
    return overlays;
  }

  void _emitTableAction(
    BlockEvent event, {
    required int? nextRowIndex,
    required int? nextColumnIndex,
  }) {
    final optimisticTable = _optimisticTableAfter(event);
    _optimisticallyApplyDimensionChange(event);
    setState(() {
      if (optimisticTable != null) {
        _optimisticHeaders = optimisticTable.headers;
        _optimisticRows = optimisticTable.rows;
        _optimisticAlignments = optimisticTable.alignments;
        _structureVersion++;
        _cellStateKeys.clear();
      }
      _activeRowIndex = nextRowIndex;
      _activeColumnIndex = nextColumnIndex;
      _showRowControls = _showRowControls && nextRowIndex != null;
    });
    _scheduleControlAnchorUpdate(nextRowIndex, nextColumnIndex);
    widget.onEvent(event);
  }

  void _optimisticallyApplyDimensionChange(BlockEvent event) {
    switch (event) {
      case TableColumnInsertedEvent():
        _shiftDimensionMapForInsert(_columnWidths, event.index);
      case TableColumnDeletedEvent():
        _shiftDimensionMapForDelete(_columnWidths, event.index);
      case TableRowInsertedEvent():
        _shiftDimensionMapForInsert(_rowMinHeights, event.index);
      case TableRowDeletedEvent():
        _shiftDimensionMapForDelete(_rowMinHeights, event.index);
      case TableRowMovedEvent():
        final nextRows = movedTableDimensions(
          _rowMinHeights,
          event.fromIndex,
          event.toIndex,
          (_optimisticRows ?? widget.rows).length,
        );
        _rowMinHeights
          ..clear()
          ..addAll(nextRows);
      case TableColumnMovedEvent():
        final nextCols = movedTableDimensions(
          _columnWidths,
          event.fromIndex,
          event.toIndex,
          (_optimisticHeaders ?? widget.headers).length,
        );
        _columnWidths
          ..clear()
          ..addAll(nextCols);
      default:
        break;
    }
  }

  ({List<String> headers, List<List<String>> rows, List<String> alignments})?
  _optimisticTableAfter(BlockEvent event) {
    final headers = _currentHeaders();
    final rows = _currentRows(headers.length);
    final alignments = List<String>.of(
      _optimisticAlignments ?? widget.alignments,
    );

    switch (event) {
      case TableRowInsertedEvent():
        final index = event.index.clamp(0, rows.length).toInt();
        rows.insert(index, List.filled(headers.length, ''));
      case TableRowDeletedEvent():
        if (rows.length <= 1) return null;
        final index = event.index.clamp(0, rows.length - 1).toInt();
        rows.removeAt(index);
      case TableColumnInsertedEvent():
        final index = event.index.clamp(0, headers.length).toInt();
        headers.insert(index, 'Column ${headers.length + 1}');
        for (final row in rows) {
          row.insert(index, '');
        }
        if (alignments.isNotEmpty) {
          while (alignments.length < headers.length - 1) {
            alignments.add('');
          }
          alignments.insert(index, '');
        }
      case TableColumnDeletedEvent():
        if (headers.length <= 1) return null;
        final index = event.index.clamp(0, headers.length - 1).toInt();
        headers.removeAt(index);
        for (final row in rows) {
          if (index < row.length) row.removeAt(index);
        }
        if (alignments.isNotEmpty) {
          while (alignments.length < headers.length + 1) {
            alignments.add('');
          }
          alignments.removeAt(index);
        }
      case TableColumnAlignmentChangedEvent():
        final index = event.columnIndex.clamp(0, headers.length - 1).toInt();
        while (alignments.length < headers.length) {
          alignments.add('');
        }
        alignments[index] = event.alignment == null ? '' : event.alignment!;
      case TableRowMovedEvent():
        if (rows.length <= 1) return null;
        final from = event.fromIndex.clamp(0, rows.length - 1).toInt();
        final to = event.toIndex.clamp(0, rows.length - 1).toInt();
        if (from == to) return null;
        final moved = rows.removeAt(from);
        rows.insert(to, moved);
      case TableColumnMovedEvent():
        if (headers.length <= 1) return null;
        final from = event.fromIndex.clamp(0, headers.length - 1).toInt();
        final to = event.toIndex.clamp(0, headers.length - 1).toInt();
        if (from == to) return null;
        final columnCount = headers.length;
        final header = headers.removeAt(from);
        headers.insert(to, header);
        for (final row in rows) {
          while (row.length < columnCount) {
            row.add('');
          }
          final cell = row.removeAt(from);
          row.insert(to, cell);
        }
        if (alignments.isNotEmpty) {
          while (alignments.length < columnCount) {
            alignments.add('');
          }
          final movedAlign = alignments.removeAt(from);
          alignments.insert(to, movedAlign);
        }
      default:
        return null;
    }

    return (headers: headers, rows: rows, alignments: alignments);
  }

  GlobalKey _headerCellKey(int column) =>
      _headerCellKeys.putIfAbsent(column, GlobalKey.new);

  GlobalKey _rowCellKey(int row) =>
      _rowCellKeys.putIfAbsent(row, GlobalKey.new);

  GlobalKey<_TableCellContentState> _cellStateKey({
    required bool header,
    required int rowIndex,
    required int columnIndex,
  }) {
    final key =
        '$_structureVersion:${header ? 'h' : 'r'}:$rowIndex:$columnIndex';
    return _cellStateKeys.putIfAbsent(
      key,
      GlobalKey<_TableCellContentState>.new,
    );
  }

  bool get _hasOptimisticTable =>
      _optimisticHeaders != null ||
      _optimisticRows != null ||
      _optimisticAlignments != null;

  bool _optimisticTableMatchesWidget() {
    final headers = _optimisticHeaders ?? widget.headers;
    final rows = _optimisticRows ?? widget.rows;
    final alignments = _optimisticAlignments ?? widget.alignments;
    return _sameStringList(headers, widget.headers) &&
        _sameRows(rows, widget.rows) &&
        _sameStringList(alignments, widget.alignments);
  }

  List<String> _currentHeaders() {
    final headers = _optimisticHeaders ?? widget.headers;
    return headers.isEmpty
        ? <String>['Column 1', 'Column 2']
        : List<String>.of(headers);
  }

  List<List<String>> _currentRows(int columnCount) {
    final rows = _optimisticRows ?? widget.rows;
    if (rows.isEmpty) {
      return List.generate(
        2,
        (_) => List.filled(columnCount, '', growable: true),
      );
    }
    return rows
        .map((row) => List<String>.of(_normalizeRow(row, columnCount)))
        .toList();
  }

  void _scheduleControlAnchorUpdate(int? rowIndex, int? columnIndex) {
    if (_anchorUpdateScheduled) return;
    _anchorUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _anchorUpdateScheduled = false;
      if (!mounted || _drag != null) return;
      final shellBox =
          _tableShellKey.currentContext?.findRenderObject() as RenderBox?;
      if (shellBox == null || !shellBox.hasSize) return;

      Rect? resolve(GlobalKey key) {
        final box = key.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return null;
        final offset = box.localToGlobal(Offset.zero, ancestor: shellBox);
        return offset & box.size;
      }

      final nextColumnRect = columnIndex == null
          ? null
          : resolve(_headerCellKey(columnIndex));
      // Prefer last-column row key; fall back to the active cell surface so
      // hovering a non-last column still anchors row controls.
      Rect? nextRowRect;
      if (rowIndex != null && _showRowControls) {
        nextRowRect = resolve(_rowCellKey(rowIndex));
        if (nextRowRect == null && columnIndex != null) {
          final activeCell =
              _cellStateKey(
                    header: false,
                    rowIndex: rowIndex,
                    columnIndex: columnIndex,
                  ).currentContext?.findRenderObject()
                  as RenderBox?;
          if (activeCell != null && activeCell.hasSize) {
            final offset = activeCell.localToGlobal(
              Offset.zero,
              ancestor: shellBox,
            );
            nextRowRect = offset & activeCell.size;
          }
        }
      }
      if (_activeColumnRect == nextColumnRect &&
          _activeRowRect == nextRowRect) {
        return;
      }
      setState(() {
        _activeColumnRect = nextColumnRect;
        _activeRowRect = nextRowRect;
      });
    });
  }

  TextAlign _alignmentFor(int column, List<String> alignments) {
    final value = column < alignments.length ? alignments[column] : null;
    return switch (value) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
  }

  bool _sameStringList(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _sameRows(List<List<String>> a, List<List<String>> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var row = 0; row < a.length; row++) {
      if (!_sameStringList(a[row], b[row])) return false;
    }
    return true;
  }

  Map<int, double> _dimensionMapFromAttribute(
    Object? raw, {
    required double min,
    required double max,
  }) {
    if (raw is! Map) return const {};
    final result = <int, double>{};
    for (final entry in raw.entries) {
      final index = int.tryParse(entry.key.toString());
      final dimension = _parseDimension(entry.value);
      if (index == null || dimension == null || !dimension.isFinite) continue;
      result[index] = dimension.clamp(min, max).toDouble();
    }
    return result;
  }

  double? _parseDimension(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  double _stableDimension(double value) {
    return (value * 10).roundToDouble() / 10;
  }

  void _shiftDimensionMapForInsert(Map<int, double> dimensions, int index) {
    if (dimensions.isEmpty) return;
    final shifted = <int, double>{};
    for (final entry in dimensions.entries) {
      shifted[entry.key >= index ? entry.key + 1 : entry.key] = entry.value;
    }
    dimensions
      ..clear()
      ..addAll(shifted);
  }

  void _shiftDimensionMapForDelete(Map<int, double> dimensions, int index) {
    if (dimensions.isEmpty) return;
    final shifted = <int, double>{};
    for (final entry in dimensions.entries) {
      if (entry.key == index) continue;
      shifted[entry.key > index ? entry.key - 1 : entry.key] = entry.value;
    }
    dimensions
      ..clear()
      ..addAll(shifted);
  }

  List<String> _normalizeRow(List<String> row, int columnCount) {
    if (row.length == columnCount) return row;
    if (row.length > columnCount) return row.sublist(0, columnCount);
    return [...row, ...List.filled(columnCount - row.length, '')];
  }
}

class _TableCellContent extends StatefulWidget {
  static const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 9);

  const _TableCellContent({
    super.key,
    required this.cellKey,
    required this.blockId,
    required this.tableBlockId,
    required this.text,
    required this.baseStyle,
    required this.textAlign,
    required this.header,
    required this.rowIndex,
    required this.columnIndex,
    required this.active,
    required this.inActiveColumn,
    required this.inActiveRow,
    required this.readOnly,
    required this.minRowHeight,
    required this.showColumnResizeHandle,
    required this.showRowResizeHandle,
    required this.onColumnResizeDelta,
    required this.onColumnResizeEnd,
    required this.onRowResizeDelta,
    required this.onRowResizeEnd,
    required this.onActivate,
    required this.onBlur,
    required this.onHover,
    required this.onNavigate,
    required this.onEvent,
  });

  final Key? cellKey;
  final String blockId;
  final String tableBlockId;
  final String text;
  final TextStyle baseStyle;
  final TextAlign textAlign;
  final bool header;
  final int rowIndex;
  final int columnIndex;
  final bool active;
  final bool inActiveColumn;
  final bool inActiveRow;
  final bool readOnly;

  final double minRowHeight;
  final bool showColumnResizeHandle;
  final bool showRowResizeHandle;
  final ValueChanged<double> onColumnResizeDelta;
  final VoidCallback onColumnResizeEnd;
  final ValueChanged<double>? onRowResizeDelta;
  final VoidCallback? onRowResizeEnd;
  final VoidCallback onActivate;
  final VoidCallback onBlur;
  final VoidCallback onHover;
  final ValueChanged<_TableCellNavigationIntent> onNavigate;
  final void Function(BlockEvent) onEvent;

  @override
  State<_TableCellContent> createState() => _TableCellContentState();
}

class _TableCellContentState extends State<_TableCellContent> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  late final _documentEditing = EmbeddedDocumentEditing(
    _controller,
    _focusNode,
    () => widget.tableBlockId,
  );
  ValueChanged<bool>? _embeddedInputFocusChanged;
  bool _reportedFocus = false;
  bool _editing = false;
  bool _cellHover = false;

  Key get _cellSurfaceKey => ValueKey<String>(
    'block-editor-table-cell-${widget.tableBlockId}-'
    '${widget.header ? 'header' : 'row'}-${widget.rowIndex}-${widget.columnIndex}',
  );

  @override
  void initState() {
    super.initState();
    _controller = _MarkdownInlineEditingController(
      text: widget.text,
      hideSyntaxMarkers: true,
    );
    _focusNode = FocusNode(onKeyEvent: _handleCellKeyEvent);
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = BlockEditorScope.maybeOf(context);
    _embeddedInputFocusChanged = scope?.onEmbeddedInputFocusChanged;
    _documentEditing.bind(scope?.controller);
  }

  void _handleFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (focused) widget.onActivate();
    if (!focused) widget.onBlur();
    if (!focused && _editing && mounted) {
      setState(() => _editing = false);
    }
    if (_reportedFocus == focused) return;
    _reportedFocus = focused;
    if (mounted) setState(() {});
    _embeddedInputFocusChanged?.call(focused);
  }

  void _activateEditorShell() {
    widget.onActivate();
    if (widget.readOnly) return;
    final shouldMoveCaretToEnd = !_editing && !_focusNode.hasFocus;
    if (!_editing) {
      setState(() => _editing = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
      if (shouldMoveCaretToEnd) {
        _controller.selection = TextSelection.collapsed(
          offset: _controller.text.length,
        );
      }
    });
  }

  void focusFromKeyboard({
    required _TableCellCaretPlacement placement,
    required int? preferredColumn,
  }) {
    widget.onActivate();
    if (widget.readOnly) return;
    if (!_editing && mounted) {
      setState(() => _editing = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
      // EditableText reveals just the caret. Reveal the entire cell first
      // so Tab and Shift+Tab also show the text the user is about to edit.
      final box = context.findRenderObject();
      final horizontal = Scrollable.maybeOf(context, axis: Axis.horizontal);
      if (box is RenderBox && horizontal != null && box.hasSize) {
        final position = horizontal.position;
        if (box.size.width <= position.viewportDimension) {
          position.ensureVisible(
            box,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
          position.ensureVisible(
            box,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          );
        }
      }
      _controller.selection = TextSelection.collapsed(
        offset: _offsetForPlacement(placement, preferredColumn),
      );
    });
  }

  @override
  void didUpdateWidget(_TableCellContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text) _documentEditing.sync(widget.text);
  }

  @override
  void dispose() {
    if (_reportedFocus) {
      _embeddedInputFocusChanged?.call(false);
    }
    _documentEditing.dispose();
    _focusNode.removeListener(_handleFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String _renderableCellText(String text) {
    return text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  }

  void _emitCellChanged(String value) {
    widget.onEvent(
      TableCellChangedEvent(
        blockId: widget.tableBlockId,
        header: widget.header,
        rowIndex: widget.rowIndex,
        columnIndex: widget.columnIndex,
        text: value,
      ),
    );
  }

  KeyEventResult _handleCellKeyEvent(FocusNode node, KeyEvent event) {
    final history = _documentEditing.historyKey(event);
    if (history != null) return history;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final result = _handleTableNavigationKey(event);
      if (result == KeyEventResult.handled) return result;
    }
    return handleEmbeddedTextEditingShortcut(
      _controller,
      event,
      markdownFormatting: true,
      onTextChanged: _emitCellChanged,
    );
  }

  KeyEventResult _handleTableNavigationKey(KeyEvent event) {
    final hardware = HardwareKeyboard.instance;
    final metaPressed = hardware.isMetaPressed;
    final controlPressed = hardware.isControlPressed;
    final altPressed = hardware.isAltPressed;
    final shiftPressed = hardware.isShiftPressed;
    final key = event.logicalKey;

    if (!metaPressed &&
        !controlPressed &&
        !altPressed &&
        key == LogicalKeyboardKey.tab) {
      widget.onNavigate(
        _navigationIntent(
          direction: shiftPressed
              ? _TableCellNavigationDirection.previous
              : _TableCellNavigationDirection.next,
          placement: shiftPressed
              ? _TableCellCaretPlacement.end
              : _TableCellCaretPlacement.start,
          insertRowAtEnd: !shiftPressed,
        ),
      );
      return KeyEventResult.handled;
    }

    if (!metaPressed &&
        !controlPressed &&
        !altPressed &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      _insertCellLineBreak();
      return KeyEventResult.handled;
    }

    if (metaPressed || controlPressed || altPressed || shiftPressed) {
      return KeyEventResult.ignored;
    }

    final selection = _controller.selection;
    if (!selection.isValid || !selection.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final text = _controller.text;
    final offset = selection.extentOffset.clamp(0, text.length);

    if (key == LogicalKeyboardKey.arrowLeft && offset == 0) {
      widget.onNavigate(
        _navigationIntent(
          direction: _TableCellNavigationDirection.previous,
          placement: _TableCellCaretPlacement.end,
        ),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight && offset == text.length) {
      widget.onNavigate(
        _navigationIntent(
          direction: _TableCellNavigationDirection.next,
          placement: _TableCellCaretPlacement.start,
        ),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp &&
        _lineStartOffset(text, offset) == 0) {
      widget.onNavigate(
        _navigationIntent(
          direction: _TableCellNavigationDirection.up,
          placement: _TableCellCaretPlacement.preserveColumnFromEnd,
          preferredColumn: _columnForOffset(text, offset),
        ),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown &&
        _lineEndOffset(text, offset) == text.length) {
      widget.onNavigate(
        _navigationIntent(
          direction: _TableCellNavigationDirection.down,
          placement: _TableCellCaretPlacement.preserveColumnFromStart,
          preferredColumn: _columnForOffset(text, offset),
        ),
      );
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  _TableCellNavigationIntent _navigationIntent({
    required _TableCellNavigationDirection direction,
    required _TableCellCaretPlacement placement,
    int? preferredColumn,
    bool insertRowAtEnd = false,
  }) {
    return _TableCellNavigationIntent(
      header: widget.header,
      rowIndex: widget.rowIndex,
      columnIndex: widget.columnIndex,
      direction: direction,
      placement: placement,
      preferredColumn: preferredColumn,
      insertRowAtEnd: insertRowAtEnd,
    );
  }

  void _insertCellLineBreak() {
    final value = _controller.value;
    final text = value.text;
    final selection = value.selection;
    if (!selection.isValid) return;
    final start = selection.start.clamp(0, text.length);
    final end = selection.end.clamp(0, text.length);
    final nextText = text.replaceRange(start, end, '\n');
    _controller.value = value.copyWith(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + 1),
      composing: TextRange.empty,
    );
    _emitCellChanged(nextText);
  }

  int _offsetForPlacement(
    _TableCellCaretPlacement placement,
    int? preferredColumn,
  ) {
    final text = _controller.text;
    return switch (placement) {
      _TableCellCaretPlacement.start => 0,
      _TableCellCaretPlacement.end => text.length,
      _TableCellCaretPlacement.preserveColumnFromStart => _offsetInFirstLine(
        text,
        preferredColumn ?? 0,
      ),
      _TableCellCaretPlacement.preserveColumnFromEnd => _offsetInLastLine(
        text,
        preferredColumn ?? 0,
      ),
    };
  }

  int _columnForOffset(String text, int offset) {
    return offset - _lineStartOffset(text, offset);
  }

  int _lineStartOffset(String text, int offset) {
    if (offset <= 0) return 0;
    return text.lastIndexOf('\n', offset - 1) + 1;
  }

  int _lineEndOffset(String text, int offset) {
    final index = text.indexOf('\n', offset.clamp(0, text.length));
    return index == -1 ? text.length : index;
  }

  int _offsetInFirstLine(String text, int column) {
    final lineEnd = _lineEndOffset(text, 0);
    return column.clamp(0, lineEnd).toInt();
  }

  int _offsetInLastLine(String text, int column) {
    final lineStart = _lineStartOffset(text, text.length);
    return (lineStart + column).clamp(lineStart, text.length).toInt();
  }

  /// Always paints a 1px border so focus ring never changes cell metrics.
  BoxDecoration _cellSurfaceDecoration({
    required MarkdownDocumentThemeData markdownTheme,
    required bool highlightActive,
  }) {
    final Color background;
    if (highlightActive) {
      background = markdownTheme.tableActiveCellBackground;
    } else if (widget.inActiveColumn || widget.inActiveRow) {
      background = markdownTheme.tableBandBackground;
    } else if (_cellHover) {
      background = markdownTheme.tableHoverCellBackground;
    } else {
      background = Colors.transparent;
    }
    return BoxDecoration(
      color: background,
      // Thin ring (1px) — hairline, not a heavy frame.
      border: Border.all(
        width: 1,
        color: highlightActive
            ? markdownTheme.tableFocusRing
            : Colors.transparent,
      ),
    );
  }

  void _setCellHover(bool hovering) {
    if (_cellHover == hovering) return;
    // Single-cell rebuild only — safe during pointer events (unlike table-wide
    // rebuilds). Apply immediately so exit cannot lose to a deferred enter.
    setState(() => _cellHover = hovering);
  }

  /// Called by the parent table when the pointer leaves the whole surface.
  void _forceClearHover() {
    if (!_cellHover) return;
    if (!mounted) {
      _cellHover = false;
      return;
    }
    setState(() => _cellHover = false);
  }

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final textStyle = widget.baseStyle;
    final cellConstraints = BoxConstraints(
      minWidth: 96,
      maxWidth: 560,
      minHeight: widget.minRowHeight,
    );
    final isEditing = !widget.readOnly && _editing;
    final renderableText = _renderableCellText(widget.text);
    // Strong fill + ring only while this field is focused/editing — not when
    // the parent merely tracks the cell for hover controls (that stuck before).
    final highlightActive = isEditing || _focusNode.hasFocus || _reportedFocus;
    final textSelectionTheme = _embeddedTextSelectionTheme(
      context,
      editorTheme,
    );
    final cursorColor = _effectiveCursorColor(context, editorTheme);
    // Unified idle/edit padding so activating a cell does not jump layout.
    final cellPadding = markdownTheme.scaleSurfaceInsets(
      _TableCellContent.padding,
    );
    final surfaceDecoration = _cellSurfaceDecoration(
      markdownTheme: markdownTheme,
      highlightActive: highlightActive,
    );
    final fontSize = textStyle.fontSize ?? 14.5;
    final lineHeight = textStyle.height ?? 1.42;
    // Force identical line metrics idle vs focused so text never jumps.
    final stableTextStyle = textStyle.copyWith(
      fontSize: fontSize,
      height: lineHeight,
      leadingDistribution: TextLeadingDistribution.even,
    );
    final strut = StrutStyle(
      fontSize: fontSize,
      height: lineHeight,
      forceStrutHeight: true,
      leadingDistribution: TextLeadingDistribution.even,
      fontFamily: stableTextStyle.fontFamily,
      fontWeight: stableTextStyle.fontWeight,
      fontStyle: stableTextStyle.fontStyle,
    );
    // Fixed caret box always reserved (transparent when idle) so left/center/
    // right alignment does not shift text when focus begins.
    const cursorWidth = 2.0;
    final cursorHeight = fontSize * lineHeight;

    // Editable cells always use TextField (never swap to RichText) so focus,
    // caret, and chrome never reflow cell size. Markdown markers are hidden by
    // the inline editing controller; read-only still uses RichTextRenderer.
    // Lite phase-1 cells borrow the read-only body (identical padding/strut)
    // and upgrade to fields on the next idle frame.
    final Widget cellBody;
    if (widget.readOnly) {
      cellBody = Padding(
        padding: cellPadding,
        child: RichTextRenderer(
          delta: BlockMarkdownCodec.parseInline(renderableText),
          blockId: widget.blockId,
          baseStyle: stableTextStyle,
          textAlign: widget.textAlign,
        ),
      );
    } else {
      cellBody = Padding(
        padding: cellPadding,
        child: Material(
          type: MaterialType.transparency,
          child: TextSelectionTheme(
            data: textSelectionTheme,
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              minLines: 1,
              maxLines: null,
              readOnly: false,
              canRequestFocus: true,
              // Always paint a caret slot (color only when editing) so alignment
              // does not reflow text when the real cursor appears.
              showCursor: true,
              cursorWidth: cursorWidth,
              cursorHeight: cursorHeight,
              cursorOpacityAnimates: false,
              strutStyle: strut,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              textAlign: widget.textAlign,
              textAlignVertical: TextAlignVertical.top,
              style: stableTextStyle,
              cursorColor: isEditing ? cursorColor : Colors.transparent,
              scrollPadding: EdgeInsets.zero,
              onTap: _activateEditorShell,
              decoration: _embeddedTextFieldDecoration(
                contentPadding: EdgeInsets.zero,
                isCollapsed: true,
                hintText: widget.header
                    ? 'Column ${widget.columnIndex + 1}'
                    : null,
                hintStyle: editorTheme.mutedStyle.copyWith(
                  color: isEditing
                      ? editorTheme.mutedForeground
                      : Colors.transparent,
                ),
              ),
              onChanged: _emitCellChanged,
            ),
          ),
        ),
      );
    }

    return MouseRegion(
      key: widget.cellKey,
      onEnter: widget.readOnly
          ? null
          : (_) {
              widget.onHover();
              _setCellHover(true);
            },
      onExit: widget.readOnly ? null : (_) => _setCellHover(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          if (widget.readOnly) {
            widget.onEvent(TapEvent(blockId: widget.tableBlockId, offset: 0));
          } else {
            _activateEditorShell();
          }
        },
        child: DecoratedBox(
          key: _cellSurfaceKey,
          decoration: surfaceDecoration,
          child: ConstrainedBox(
            constraints: cellConstraints,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                cellBody,
                if (widget.showColumnResizeHandle)
                  _TableCellResizeHandle(
                    key: ValueKey('${widget.blockId}-column-resize'),
                    axis: Axis.horizontal,
                    // Never light up with cell focus — only handle hover/drag.
                    active: false,
                    onDragDelta: widget.onColumnResizeDelta,
                    onDragEnd: widget.onColumnResizeEnd,
                  ),
                if (widget.showRowResizeHandle &&
                    widget.onRowResizeDelta != null)
                  _TableCellResizeHandle(
                    key: ValueKey('${widget.blockId}-row-resize'),
                    axis: Axis.vertical,
                    active: false,
                    onDragDelta: widget.onRowResizeDelta!,
                    onDragEnd: widget.onRowResizeEnd,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TableCellResizeHandle extends StatefulWidget {
  const _TableCellResizeHandle({
    super.key,
    required this.axis,
    required this.active,
    required this.onDragDelta,
    this.onDragEnd,
  });

  final Axis axis;
  final bool active;
  final ValueChanged<double> onDragDelta;
  final VoidCallback? onDragEnd;

  @override
  State<_TableCellResizeHandle> createState() => _TableCellResizeHandleState();
}

class _TableCellResizeHandleState extends State<_TableCellResizeHandle> {
  bool _hovered = false;
  bool _dragging = false;
  Offset? _lastDragPosition;

  void _startDrag(PointerDownEvent event) {
    if ((event.buttons & kPrimaryMouseButton) == 0) return;
    _dragging = true;
    _lastDragPosition = event.position;
  }

  void _updateDrag(PointerMoveEvent event) {
    if (!_dragging) return;
    if ((event.buttons & kPrimaryMouseButton) == 0) {
      _endDrag();
      return;
    }

    final lastPosition = _lastDragPosition;
    _lastDragPosition = event.position;
    if (lastPosition == null) return;

    final delta = event.position - lastPosition;
    final resizeDelta = widget.axis == Axis.horizontal ? delta.dx : delta.dy;
    if (resizeDelta != 0) widget.onDragDelta(resizeDelta);
  }

  void _endDrag([Object? _]) {
    final wasDragging = _dragging;
    _dragging = false;
    _lastDragPosition = null;
    if (wasDragging) widget.onDragEnd?.call();
  }

  Widget _ignoreScrollAndResizeOnlyOnPrimaryDrag(Widget child) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _startDrag,
      onPointerMove: _updateDrag,
      onPointerUp: (PointerUpEvent event) => _endDrag(event),
      onPointerCancel: (PointerCancelEvent event) => _endDrag(event),
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          GestureBinding.instance.pointerSignalResolver.register(event, (_) {});
        }
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    // Only paint when the pointer is on the handle (or dragging) — never as a
    // permanent right/bottom edge glow on the focused cell.
    final visible = _hovered || _dragging || widget.active;
    final trackColor = editorTheme.foreground.withValues(
      alpha: visible ? (_dragging ? 0.06 : 0.03) : 0.0,
    );
    final barColor = editorTheme.foreground.withValues(
      alpha: visible ? (_dragging ? 0.35 : 0.18) : 0.0,
    );
    if (widget.axis == Axis.horizontal) {
      return PositionedDirectional(
        top: 0,
        bottom: 0,
        end: 0,
        width: 7,
        child: _ignoreScrollAndResizeOnlyOnPrimaryDrag(
          MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: _TableResizeHandleTrack(
              axis: widget.axis,
              trackColor: trackColor,
              barColor: barColor,
            ),
          ),
        ),
      );
    }

    return PositionedDirectional(
      start: 0,
      end: 0,
      bottom: 0,
      height: 7,
      child: _ignoreScrollAndResizeOnlyOnPrimaryDrag(
        MouseRegion(
          cursor: SystemMouseCursors.resizeRow,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: _TableResizeHandleTrack(
            axis: widget.axis,
            trackColor: trackColor,
            barColor: barColor,
          ),
        ),
      ),
    );
  }
}

class _TableResizeHandleTrack extends StatelessWidget {
  const _TableResizeHandleTrack({
    required this.axis,
    required this.trackColor,
    required this.barColor,
  });

  final Axis axis;
  final Color trackColor;
  final Color barColor;

  @override
  Widget build(BuildContext context) {
    if (axis == Axis.horizontal) {
      return SizedBox.expand(
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                color: trackColor,
              ),
            ),
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: 2,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox.expand(
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              color: trackColor,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 2,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              decoration: BoxDecoration(
                color: barColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TableInlineControls extends StatelessWidget {
  static const buttonSize = 22.0;
  static const padding = 2.0;
  static const gripExtent = 18.0;
  static const rowHeight = 2 * padding + gripExtent + 2 * buttonSize;
  static const columnHeight = 2 * padding + buttonSize;

  const _TableInlineControls({
    required this.addTooltip,
    this.tooltipAnchor = Alignment.topCenter,
    required this.deleteTooltip,
    required this.onAdd,
    required this.onDelete,
    this.axis = Axis.horizontal,
    this.activeAlignment,
    this.onAlign,
    this.onMoveEarlier,
    this.onMoveLater,
    this.reorder,
  });

  final Axis axis;
  final Alignment tooltipAnchor;
  final String addTooltip;
  final String deleteTooltip;
  final VoidCallback? onAdd;
  final VoidCallback? onDelete;
  final String? activeAlignment;
  final ValueChanged<String?>? onAlign;

  /// Move row up / column left one step.
  final VoidCallback? onMoveEarlier;

  /// Move row down / column right one step.
  final VoidCallback? onMoveLater;

  final _TableReorderCallbacks? reorder;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final isRow = axis == Axis.vertical;
    final children = <Widget>[
      // Notion-style grip: drag to reorder, click arrows for one-step moves.
      _TableReorderGrip(
        axis: axis,
        tooltipAnchor: tooltipAnchor,
        reorder: reorder,
        color: editorTheme.mutedForeground.withValues(alpha: 0.72),
      ),
      if (onMoveEarlier != null || onMoveLater != null) ...[
        _TableActionButton(
          tooltip: isRow ? 'Move row up' : 'Move column left',
          icon: isRow
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_left_rounded,
          onPressed: onMoveEarlier,
        ),
        _TableActionButton(
          tooltip: isRow ? 'Move row down' : 'Move column right',
          icon: isRow
              ? Icons.keyboard_arrow_down_rounded
              : Icons.keyboard_arrow_right_rounded,
          onPressed: onMoveLater,
        ),
      ],
      if (onAlign != null) ...[
        _TableAlignmentButton(
          tooltip: 'Align left',
          icon: Icons.format_align_left,
          selected: activeAlignment == 'left',
          onPressed: () => onAlign!(activeAlignment == 'left' ? null : 'left'),
        ),
        _TableAlignmentButton(
          tooltip: 'Align center',
          icon: Icons.format_align_center,
          selected: activeAlignment == 'center',
          onPressed: () =>
              onAlign!(activeAlignment == 'center' ? null : 'center'),
        ),
        _TableAlignmentButton(
          tooltip: 'Align right',
          icon: Icons.format_align_right,
          selected: activeAlignment == 'right',
          onPressed: () =>
              onAlign!(activeAlignment == 'right' ? null : 'right'),
        ),
        SizedBox(width: isRow ? 0 : 2, height: isRow ? 2 : 0),
      ],
      _TableActionButton(
        tooltip: addTooltip,
        tooltipAnchor: tooltipAnchor,
        icon: Icons.add_rounded,
        onPressed: onAdd,
      ),
      _TableActionButton(
        tooltip: deleteTooltip,
        tooltipAnchor: tooltipAnchor,
        icon: Icons.remove_rounded,
        tone: _TableActionTone.destructive,
        onPressed: onDelete,
      ),
    ];

    return Material(
      color: Colors.transparent,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            editorTheme.foreground.withValues(alpha: 0.03),
            editorTheme.background,
          ),
          border: Border.all(color: editorTheme.border.withValues(alpha: 0.65)),
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(padding),
          child: isRow
              ? Column(mainAxisSize: MainAxisSize.min, children: children)
              : Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

/// Circular edge `+` for appending a row/column (Notion simple-table rails).
class _TableEdgeAddButton extends StatefulWidget {
  const _TableEdgeAddButton({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_TableEdgeAddButton> createState() => _TableEdgeAddButtonState();
}

class _TableEdgeAddButtonState extends State<_TableEdgeAddButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final fill = _hovered
        ? editorTheme.primary.withValues(alpha: 0.14)
        : Color.alphaBlend(
            editorTheme.foreground.withValues(alpha: 0.04),
            editorTheme.background,
          );
    final border = _hovered
        ? editorTheme.primary.withValues(alpha: 0.45)
        : editorTheme.border.withValues(alpha: 0.7);
    final iconColor = _hovered
        ? editorTheme.primary
        : editorTheme.mutedForeground;
    return BlockEditorTooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      preferBelow: false,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => widget.onPressed(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: fill,
              border: Border.all(color: border),
              borderRadius: BorderRadius.circular(999),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: _hovered ? 0.12 : 0.06),
                  blurRadius: _hovered ? 8 : 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Icon(Icons.add_rounded, size: 15, color: iconColor),
          ),
        ),
      ),
    );
  }
}

class _TableAlignmentButton extends StatelessWidget {
  const _TableAlignmentButton({
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final foreground = selected
        ? editorTheme.primary
        : editorTheme.mutedForeground;
    final background = selected
        ? editorTheme.primary.withValues(alpha: 0.14)
        : Colors.transparent;
    return BlockEditorTooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 650),
      preferBelow: false,
      child: Semantics(
        button: true,
        selected: selected,
        label: tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => onPressed(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                color: background,
              ),
              child: SizedBox.square(
                dimension: _TableInlineControls.buttonSize,
                child: Icon(icon, size: 13, color: foreground),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _TableActionTone { neutral, destructive }

class _TableActionButton extends StatefulWidget {
  const _TableActionButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.tone = _TableActionTone.neutral,
    this.tooltipAnchor = Alignment.topCenter,
  });

  final Alignment tooltipAnchor;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final _TableActionTone tone;

  @override
  State<_TableActionButton> createState() => _TableActionButtonState();
}

class _TableActionButtonState extends State<_TableActionButton> {
  bool _hovered = false;
  bool _pressed = false;

  void _setHoverState({required bool hovered, bool pressed = false}) {
    if (!mounted) return;
    setState(() {
      _hovered = hovered;
      _pressed = pressed;
    });
  }

  void _setPressed(bool pressed) {
    if (!mounted) return;
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final enabled = widget.onPressed != null;
    // Merely passing over a cell should not signal a destructive action.
    final destructive =
        enabled &&
        widget.tone == _TableActionTone.destructive &&
        (_hovered || _pressed);
    final accent = destructive
        ? editorTheme.destructive
        : editorTheme.mutedForeground;
    final foreground = enabled
        ? accent
        : editorTheme.mutedForeground.withValues(alpha: 0.32);
    final fillAlpha = _pressed
        ? 0.18
        : _hovered
        ? 0.12
        : 0.0;
    return BlockEditorTooltip(
      message: widget.tooltip,
      anchorAlignment: widget.tooltipAnchor,
      waitDuration: const Duration(milliseconds: 650),
      preferBelow: false,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.forbidden,
          onEnter: enabled ? (_) => _setHoverState(hovered: true) : null,
          onExit: enabled ? (_) => _setHoverState(hovered: false) : null,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: enabled
                ? (_) {
                    _setPressed(true);
                    widget.onPressed?.call();
                  }
                : null,
            onPointerUp: enabled ? (_) => _setPressed(false) : null,
            onPointerCancel: enabled ? (_) => _setPressed(false) : null,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: destructive
                      ? accent.withValues(alpha: 0.22)
                      : Colors.transparent,
                ),
                borderRadius: BorderRadius.circular(6),
                color: accent.withValues(alpha: fillAlpha),
              ),
              child: SizedBox.square(
                dimension: _TableInlineControls.buttonSize,
                child: Icon(widget.icon, size: 14, color: foreground),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
