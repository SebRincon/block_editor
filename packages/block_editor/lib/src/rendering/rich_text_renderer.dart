library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, RenderProxyBox;
import 'package:block_editor/block_editor.dart';
import 'editor_span_builder.dart';
import 'composition_scope.dart';

/// Ensures a selection fill leaves glyphs readable.
///
/// Host themes often supply **opaque** code-editor selection colors
/// (e.g. VS Code `#264F78`). Full-block washes also paint over text for
/// intermediate multi-block spans — high alpha turns prose “underblown”.
/// Cap every fill to [opaqueCap] (default ~22%) so light glyphs stay legible
/// on dark surfaces while the wash remains visible.
Color blockEditorSelectionFill(Color color, {double opaqueCap = 0.22}) {
  if (color.a <= 0) return color.withValues(alpha: opaqueCap);
  if (color.a <= opaqueCap) return color;
  return color.withValues(alpha: opaqueCap);
}

/// Built spans for an unchanged delta — see `_buildSpans` cache notes.
final Expando<_CachedSpans> _spanCacheByDelta = Expando<_CachedSpans>();

class _CachedSpans {
  _CachedSpans({
    required this.baseStyle,
    required this.markdownTheme,
    required this.spans,
    required this.codeRanges,
  });

  final TextStyle baseStyle;
  final MarkdownDocumentThemeData markdownTheme;
  final List<TextSpan> spans;
  final List<TextSelection> codeRanges;
}

/// Converts a [TextDelta] into an inline-styled `Text.rich` widget.
///
/// When `CursorColorScope` is present and [selection] is a [CollapsedSelection]
/// for [blockId], a solid caret is painted over the same `Text.rich` widget
/// that renders the text. Caret **height follows the block base style**
/// (paragraph, H2, H3, …) so it aligns with that line’s metrics, without
/// jumping for inline styles (bold/code) inside the same block.
///
/// Markdown links and wiki links are tappable when the host supplies
/// [BlockEditorScope.onInlineLinkActivated].
class RichTextRenderer extends StatefulWidget {
  /// Creates a [RichTextRenderer] for [delta].
  const RichTextRenderer({
    super.key,
    required this.delta,
    required this.blockId,
    this.baseStyle,
    this.selection = EditorSelection.none,
    this.selectionColor,
    this.inlineCodeColor,
    this.textAlign = TextAlign.start,
    this.composingRange,
    this.cursorColor,
    this.cursorWidth = 2.0,
  });

  /// The content to render.
  final TextDelta delta;

  /// The id of the block this renderer belongs to.
  final String blockId;

  /// The base [TextStyle] inherited by all spans.
  final TextStyle? baseStyle;

  /// The current editor selection, used to paint inline highlights.
  final EditorSelection selection;

  /// Background color applied to selected character ranges.
  final Color? selectionColor;

  /// Background color applied to inline code runs.
  final Color? inlineCodeColor;

  /// How the text should be aligned horizontally.
  final TextAlign textAlign;

  /// The active IME composing region, or null when no composition is active.
  final TextRange? composingRange;

  /// When non-null and [selection] is a [CollapsedSelection] for [blockId],
  /// a blinking caret is painted at the cursor position with this color.
  final Color? cursorColor;

  /// The width of the caret in logical pixels.
  final double cursorWidth;

  @override
  State<RichTextRenderer> createState() => _RichTextRendererState();
}

class _RichTextRendererState extends State<RichTextRenderer> {
  final Map<String, TapGestureRecognizer> _linkRecognizers = {};

  @override
  void dispose() {
    for (final recognizer in _linkRecognizers.values) {
      recognizer.dispose();
    }
    _linkRecognizers.clear();
    super.dispose();
  }

  TapGestureRecognizer? _linkRecognizerFor(TextOp op) {
    final link = op.attributes.link?.trim();
    final wiki = op.attributes.wikiLink?.trim();
    if ((link == null || link.isEmpty) && (wiki == null || wiki.isEmpty)) {
      return null;
    }
    final key = wiki != null && wiki.isNotEmpty
        ? 'wiki:$wiki'
        : 'link:${link ?? ''}';
    return _linkRecognizers.putIfAbsent(key, () {
      return TapGestureRecognizer()
        ..onTap = () {
          final cb = BlockEditorScope.maybeOf(context)?.onInlineLinkActivated;
          if (cb == null) return;
          if (wiki != null && wiki.isNotEmpty) {
            cb(
              InlineLinkActivation(
                blockId: widget.blockId,
                target: wiki,
                kind: InlineLinkKind.wiki,
              ),
            );
            return;
          }
          cb(
            InlineLinkActivation(
              blockId: widget.blockId,
              target: link!,
              kind: InlineLinkKind.url,
            ),
          );
        };
    });
  }

  @override
  Widget build(BuildContext context) {
    final variables = BlockEditorScope.maybeOf(context)?.variables ?? const {};
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final effectiveBase = resolveBlockEditorTextStyle(
      context,
      widget.baseStyle,
    );
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final runs = _buildSpans(
      variables,
      editorTheme,
      markdownTheme,
      effectiveBase,
    );
    final textSpan = TextSpan(style: effectiveBase, children: runs.spans);
    Widget textWidget = Text.rich(
      textSpan,
      textAlign: widget.textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
      semanticsLabel: widget.delta.plainText,
      textHeightBehavior: blockEditorTextHeightBehavior,
    );

    if (runs.codeRanges.isNotEmpty) {
      textWidget = _InlineCodeBackground(
        ranges: runs.codeRanges,
        color: widget.inlineCodeColor ?? markdownTheme.inlineCodeBackground,
        child: textWidget,
      );
    }

    final sel = widget.selection;
    final isCursorBlock =
        sel is CollapsedSelection &&
        sel.point.blockId == widget.blockId &&
        sel.point.offset >= 0;

    if (!isCursorBlock) return textWidget;

    final scope = CursorColorScope.maybeOf(context);
    final activeCursorColor = widget.cursorColor ?? scope?.color;
    if (activeCursorColor == null) return textWidget;

    final effectiveCursorWidth = scope?.cursorWidth ?? widget.cursorWidth;
    final cursorOff = (sel).point.offset;
    final cursorAffinity = sel.point.affinity;
    // Match this block's type scale (H2/H3 taller, body shorter). Do not use
    // per-glyph full height so bold/inline-code mid-line does not resize it.
    final caretHeight = _caretHeightForStyle(
      effectiveBase,
      textDirection: textDirection,
      textScaler: textScaler,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final textWidth = constraints.maxWidth;
        return CustomPaint(
          foregroundPainter: _InlineCursorPainter(
            delta: widget.delta,
            textSpan: textSpan,
            baseStyle: effectiveBase,
            variables: variables,
            cursorOffset: cursorOff,
            cursorAffinity: cursorAffinity,
            cursorColor: activeCursorColor,
            cursorWidth: effectiveCursorWidth,
            cursorHeight: caretHeight,
            textWidth: textWidth,
            textAlign: widget.textAlign,
            textDirection: textDirection,
            textScaler: textScaler,
          ),
          child: textWidget,
        );
      },
    );
  }

  /// True when [delta]'s spans depend only on the markdown theme + base
  /// style: no variables (scope map), no tags (editor theme color), no links
  /// (recognizers are owned by this State and die with it).
  static bool _deltaIsCacheSafe(TextDelta delta) {
    for (final op in delta.ops) {
      if (op is! TextOp) return false;
      final link = op.attributes.link;
      final wiki = op.attributes.wikiLink;
      if (link != null && link.trim().isNotEmpty) return false;
      if (wiki != null && wiki.trim().isNotEmpty) return false;
    }
    return true;
  }

  TextRange? get _preedit =>
      widget.composingRange ??
      CompositionScope.rangeOf(context, widget.blockId);

  _CachedSpans _buildSpans(
    Map<String, String> variables,
    BlockEditorThemeData editorTheme,
    MarkdownDocumentThemeData markdownTheme,
    TextStyle baseStyle,
  ) {
    final spans = <TextSpan>[];
    List<TextSelection>? codeRanges;
    var offset = 0;
    var extraVisualUnits = 0;

    final selRange = _resolvedSelectionRange();

    // Remounting an unchanged block (scroll away and back, click-jump
    // landings) must not re-run the span pipeline — that cost is what makes
    // mounting a viewport of rows expensive. Keyed on the delta OBJECT:
    // edits produce a new TextDelta, so entries invalidate naturally and are
    // garbage-collected with their delta.
    final cacheable =
        selRange == null && _preedit == null && _deltaIsCacheSafe(widget.delta);
    if (cacheable) {
      final cached = _spanCacheByDelta[widget.delta];
      if (cached != null &&
          cached.baseStyle == baseStyle &&
          identical(cached.markdownTheme, markdownTheme)) {
        return cached;
      }
    }
    final scopeSelection = BlockEditorScope.maybeOf(context)?.selectionColor;
    final activeSelectionColor = blockEditorSelectionFill(
      widget.selectionColor ?? scopeSelection ?? editorTheme.selection,
    );

    for (final op in widget.delta.ops) {
      if (op is VariableOp) {
        final resolved = variables[op.variableName] ?? '{{${op.variableName}}}';
        extraVisualUnits += resolved.length - 1;
        final opStart = offset;
        final opEnd = offset + 1;
        final highlight =
            selRange != null && opStart >= selRange.$1 && opEnd <= selRange.$2
            ? activeSelectionColor
            : null;
        spans.add(
          TextSpan(
            text: resolved,
            style: TextStyle(
              color: editorTheme.variable,
              backgroundColor: highlight,
            ),
          ),
        );
        offset += 1;
        continue;
      }
      if (op is TagOp) {
        extraVisualUnits += op.tag.length; // "#tag" replaces one model unit.
        final opStart = offset;
        final opEnd = offset + 1;
        final highlight =
            selRange != null && opStart >= selRange.$1 && opEnd <= selRange.$2
            ? activeSelectionColor
            : null;
        spans.add(
          TextSpan(
            text: '#${op.tag}',
            style: TextStyle(
              color: editorTheme.tag,
              backgroundColor: highlight,
            ),
          ),
        );
        offset += 1;
        continue;
      }
      if (op is! TextOp) {
        offset++;
        continue;
      }
      final length = op.text.length;
      final opStart = offset;
      final opEnd = offset + length;
      if (markdownTheme.fileLayout && op.attributes.inlineCode == true) {
        // Selection and IME split spans inside a run. Keep one background
        // across those splits and use expanded variable/tag offsets.
        final ranges = codeRanges ??= [];
        var start = opStart + extraVisualUnits;
        if (ranges.isNotEmpty && ranges.last.end == start) {
          start = ranges.removeLast().start;
        }
        ranges.add(
          TextSelection(
            baseOffset: start,
            extentOffset: opEnd + extraVisualUnits,
          ),
        );
      }
      if (_preedit != null && _overlaps(opStart, opEnd, _preedit!)) {
        spans.addAll(
          _buildSpansWithComposing(
            op,
            opStart,
            opEnd,
            markdownTheme,
            baseStyle,
          ),
        );
      } else if (selRange != null &&
          _overlaps(
            opStart,
            opEnd,
            TextRange(start: selRange.$1, end: selRange.$2),
          )) {
        spans.addAll(
          _buildSpansWithSelection(
            op,
            opStart,
            opEnd,
            selRange.$1,
            selRange.$2,
            editorTheme,
            markdownTheme,
            baseStyle,
          ),
        );
      } else {
        spans.add(_buildSpan(op, opStart, opEnd, markdownTheme, baseStyle));
      }
      offset = opEnd;
    }
    final runs = _CachedSpans(
      baseStyle: baseStyle,
      markdownTheme: markdownTheme,
      spans: spans,
      codeRanges: codeRanges ?? const [],
    );
    if (cacheable) _spanCacheByDelta[widget.delta] = runs;
    return runs;
  }

  (int, int)? _resolvedSelectionRange() {
    final sel = widget.selection;
    if (sel is! ExpandedSelection) return null;
    final anchorId = sel.anchor.blockId;
    final focusId = sel.focus.blockId;
    if (anchorId == focusId) {
      if (widget.blockId != anchorId) return null;
      final s = sel.anchor.offset <= sel.focus.offset
          ? sel.anchor.offset
          : sel.focus.offset;
      final e = sel.anchor.offset <= sel.focus.offset
          ? sel.focus.offset
          : sel.anchor.offset;
      return (s, e);
    }
    if (widget.blockId == anchorId) {
      return (sel.anchor.offset, widget.delta.plainText.length);
    }
    if (widget.blockId == focusId) {
      return (0, sel.focus.offset);
    }
    if (widget.blockId != anchorId && widget.blockId != focusId) {
      return (0, widget.delta.plainText.length);
    }
    return null;
  }

  List<TextSpan> _buildSpansWithSelection(
    TextOp op,
    int opStart,
    int opEnd,
    int selStart,
    int selEnd,
    BlockEditorThemeData editorTheme,
    MarkdownDocumentThemeData markdownTheme,
    TextStyle baseStyle,
  ) {
    final result = <TextSpan>[];
    final clipStart = selStart.clamp(opStart, opEnd);
    final clipEnd = selEnd.clamp(opStart, opEnd);
    if (clipStart > opStart) {
      result.add(
        _buildSpan(
          TextOp(
            op.text.substring(0, clipStart - opStart),
            attributes: op.attributes,
          ),
          opStart,
          clipStart,
          markdownTheme,
          baseStyle,
        ),
      );
    }
    if (clipEnd > clipStart) {
      final selected = TextOp(
        op.text.substring(clipStart - opStart, clipEnd - opStart),
        attributes: op.attributes,
      );
      var style = _spanStyle(selected, markdownTheme, baseStyle);
      final scopeSel = BlockEditorScope.maybeOf(context)?.selectionColor;
      style = style.copyWith(
        backgroundColor: blockEditorSelectionFill(
          widget.selectionColor ?? scopeSel ?? editorTheme.selection,
        ),
      );
      result.add(
        TextSpan(
          text: selected.text,
          style: style,
          recognizer: _linkRecognizerFor(selected),
          mouseCursor: _linkRecognizerFor(selected) != null
              ? SystemMouseCursors.click
              : MouseCursor.defer,
        ),
      );
    }
    if (clipEnd < opEnd) {
      result.add(
        _buildSpan(
          TextOp(
            op.text.substring(clipEnd - opStart),
            attributes: op.attributes,
          ),
          clipEnd,
          opEnd,
          markdownTheme,
          baseStyle,
        ),
      );
    }
    return result;
  }

  TextStyle _spanStyle(
    TextOp op,
    MarkdownDocumentThemeData markdownTheme,
    TextStyle baseStyle,
  ) {
    final attrs = op.attributes;
    final isCode = attrs.inlineCode ?? false;
    final isLink = attrs.link != null && attrs.link!.trim().isNotEmpty;
    final isWikiLink =
        attrs.wikiLink != null && attrs.wikiLink!.trim().isNotEmpty;
    final isFootnote = attrs.footnote != null;
    final codeStyle = markdownTheme.inlineCodeStyle;
    final style = TextStyle(
      fontWeight: (attrs.bold ?? false) ? FontWeight.bold : null,
      fontStyle: (attrs.italic ?? false) ? FontStyle.italic : null,
      decoration: _buildDecoration(attrs),
      fontFamily: isCode ? codeStyle.fontFamily ?? 'monospace' : null,
      fontFamilyFallback: isCode ? codeStyle.fontFamilyFallback : null,
      fontSize: isCode ? codeStyle.fontSize : null,
      height: isCode ? codeStyle.height : null,
      backgroundColor: _resolveBackgroundColor(attrs, markdownTheme),
      color: _resolveColor(
        attrs,
        isLink: isLink,
        isWikiLink: isWikiLink,
        isFootnote: isFootnote,
        markdownTheme: markdownTheme,
      ),
    );
    if (!isFootnote) return style;
    return buildFootnoteMarkerStyle(
      baseStyle,
      markdownTheme,
      backgroundColor: style.backgroundColor,
    ).merge(style);
  }

  bool _overlaps(int opStart, int opEnd, TextRange range) =>
      opStart < range.end && opEnd > range.start;

  List<TextSpan> _buildSpansWithComposing(
    TextOp op,
    int opStart,
    int opEnd,
    MarkdownDocumentThemeData markdownTheme,
    TextStyle baseStyle,
  ) {
    final range = _preedit!;
    final compStart = range.start.clamp(opStart, opEnd);
    final compEnd = range.end.clamp(opStart, opEnd);
    final result = <TextSpan>[];
    if (compStart > opStart) {
      result.add(
        _buildSpan(
          TextOp(
            op.text.substring(0, compStart - opStart),
            attributes: op.attributes,
          ),
          opStart,
          compStart,
          markdownTheme,
          baseStyle,
        ),
      );
    }
    if (compEnd > compStart) {
      result.add(
        _buildSpanWithComposingUnderline(
          TextOp(
            op.text.substring(compStart - opStart, compEnd - opStart),
            attributes: op.attributes,
          ),
          compStart,
          compEnd,
          markdownTheme,
          baseStyle,
        ),
      );
    }
    if (compEnd < opEnd) {
      result.add(
        _buildSpan(
          TextOp(
            op.text.substring(compEnd - opStart),
            attributes: op.attributes,
          ),
          compEnd,
          opEnd,
          markdownTheme,
          baseStyle,
        ),
      );
    }
    return result;
  }

  TextSpan _buildSpanWithComposingUnderline(
    TextOp op,
    int start,
    int end,
    MarkdownDocumentThemeData markdownTheme,
    TextStyle baseStyle,
  ) {
    final attrs = op.attributes;
    final isCode = attrs.inlineCode ?? false;
    final isLink = attrs.link != null && attrs.link!.trim().isNotEmpty;
    final isWikiLink =
        attrs.wikiLink != null && attrs.wikiLink!.trim().isNotEmpty;
    final isFootnote = attrs.footnote != null;
    final decorations = <TextDecoration>[TextDecoration.underline];
    if (attrs.underline ?? false) decorations.add(TextDecoration.underline);
    if (attrs.strikethrough ?? false) {
      decorations.add(TextDecoration.lineThrough);
    }
    final codeStyle = markdownTheme.inlineCodeStyle;
    final style = TextStyle(
      fontWeight: (attrs.bold ?? false) ? FontWeight.bold : null,
      fontStyle: (attrs.italic ?? false) ? FontStyle.italic : null,
      decoration: TextDecoration.combine(decorations),
      fontFamily: isCode ? codeStyle.fontFamily ?? 'monospace' : null,
      fontFamilyFallback: isCode ? codeStyle.fontFamilyFallback : null,
      fontSize: isCode ? codeStyle.fontSize : null,
      height: isCode ? codeStyle.height : null,
      backgroundColor: _resolveBackgroundColor(attrs, markdownTheme),
      color: _resolveColor(
        attrs,
        isLink: isLink,
        isWikiLink: isWikiLink,
        isFootnote: isFootnote,
        markdownTheme: markdownTheme,
      ),
    );
    final recognizer = _linkRecognizerFor(op);
    if (!isFootnote) {
      return TextSpan(
        text: op.text,
        style: style,
        recognizer: recognizer,
        mouseCursor: recognizer != null
            ? SystemMouseCursors.click
            : MouseCursor.defer,
      );
    }
    return TextSpan(
      text: op.text,
      style: buildFootnoteMarkerStyle(
        baseStyle,
        markdownTheme,
        backgroundColor: style.backgroundColor,
      ).merge(style),
      recognizer: recognizer,
      mouseCursor: recognizer != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
    );
  }

  TextSpan _buildSpan(
    TextOp op,
    int start,
    int end,
    MarkdownDocumentThemeData markdownTheme,
    TextStyle baseStyle,
  ) {
    final style = _spanStyle(op, markdownTheme, baseStyle);
    final recognizer = _linkRecognizerFor(op);
    final isFootnote = op.attributes.footnote != null;
    if (!isFootnote) {
      return TextSpan(
        text: op.text,
        style: style,
        recognizer: recognizer,
        mouseCursor: recognizer != null
            ? SystemMouseCursors.click
            : MouseCursor.defer,
      );
    }
    return TextSpan(
      text: op.text,
      style: buildFootnoteMarkerStyle(
        baseStyle,
        markdownTheme,
        backgroundColor: style.backgroundColor,
      ).merge(style),
      recognizer: recognizer,
      mouseCursor: recognizer != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
    );
  }

  TextDecoration? _buildDecoration(InlineAttributes attrs) {
    final d = <TextDecoration>[];
    final isLink =
        (attrs.link != null && attrs.link!.trim().isNotEmpty) ||
        (attrs.wikiLink != null && attrs.wikiLink!.trim().isNotEmpty);
    if (isLink || (attrs.underline ?? false)) {
      d.add(TextDecoration.underline);
    }
    if (attrs.strikethrough ?? false) d.add(TextDecoration.lineThrough);
    if (d.isEmpty) return null;
    return TextDecoration.combine(d);
  }

  Color? _resolveColor(
    InlineAttributes attrs, {
    required bool isLink,
    required bool isWikiLink,
    required bool isFootnote,
    required MarkdownDocumentThemeData markdownTheme,
  }) {
    if (attrs.color != null) {
      return Color(int.parse(attrs.color!.replaceFirst('#', '0xFF')));
    }
    if (isLink) return markdownTheme.linkColor;
    if (isWikiLink) return markdownTheme.wikiLinkColor;
    if (isFootnote) return markdownTheme.footnoteColor;
    if (attrs.inlineCode ?? false) return markdownTheme.inlineCodeForeground;
    if (attrs.highlight == true) return markdownTheme.highlightForeground;
    return null;
  }

  Color? _resolveBackgroundColor(
    InlineAttributes attrs,
    MarkdownDocumentThemeData markdownTheme,
  ) {
    final isCode = attrs.inlineCode ?? false;
    if (isCode) {
      if (markdownTheme.fileLayout) return null;
      return widget.inlineCodeColor ?? markdownTheme.inlineCodeBackground;
    }
    if (attrs.highlight == true) return markdownTheme.highlightBackground;
    if (attrs.wikiLink != null && attrs.embed == true) {
      return markdownTheme.embedBackground;
    }
    if (attrs.wikiLink != null) return markdownTheme.wikiLinkBackground;
    if (attrs.footnote != null) return markdownTheme.footnoteBackground;
    if (attrs.backgroundColor != null) {
      return Color(int.parse(attrs.backgroundColor!.replaceFirst('#', '0xFF')));
    }
    return null;
  }
}

// Use the laid-out paragraph for each wrapped fragment. Keeping the source
// as plain spans preserves selection offsets, wrapping, copy and caret metrics.
class _InlineCodeBackground extends SingleChildRenderObjectWidget {
  const _InlineCodeBackground({
    required this.ranges,
    required this.color,
    required super.child,
  });

  final List<TextSelection> ranges;
  final Color color;

  @override
  _RenderInlineCodeBackground createRenderObject(BuildContext context) =>
      _RenderInlineCodeBackground(ranges, color);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderInlineCodeBackground renderObject,
  ) {
    renderObject.update(ranges, color);
  }
}

class _RenderInlineCodeBackground extends RenderProxyBox {
  _RenderInlineCodeBackground(this._ranges, this._color);
  List<TextSelection> _ranges;
  Color _color;

  void update(List<TextSelection> ranges, Color color) {
    if (identical(ranges, _ranges) && color == _color) return;
    _ranges = ranges;
    _color = color;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Text.rich can wrap its paragraph in semantics proxies.
    RenderBox? paragraph = child;
    while (paragraph is RenderProxyBox) {
      paragraph = paragraph.child;
    }
    if (paragraph is RenderParagraph) {
      final paint = Paint()..color = _color;
      for (final range in _ranges) {
        for (final box in paragraph.getBoxesForSelection(range)) {
          final rect = box.toRect();
          if (rect.isEmpty) continue;
          context.canvas.drawRRect(
            RRect.fromRectAndRadius(
              rect.shift(offset).inflate(1),
              const Radius.circular(3),
            ),
            paint,
          );
        }
      }
    }
    super.paint(context, offset);
  }
}

/// Line height for the caret from the block's base [style].
double _caretHeightForStyle(
  TextStyle style, {
  required TextDirection textDirection,
  required TextScaler textScaler,
}) {
  final painter = TextPainter(
    text: TextSpan(text: 'Hg', style: style),
    textDirection: textDirection,
    textScaler: textScaler,
    textHeightBehavior: blockEditorTextHeightBehavior,
  )..layout();
  return painter.preferredLineHeight;
}

class _InlineCursorPainter extends CustomPainter {
  _InlineCursorPainter({
    required this.delta,
    required this.textSpan,
    required this.baseStyle,
    required this.variables,
    required this.cursorOffset,
    required this.cursorAffinity,
    required this.cursorColor,
    required this.cursorWidth,
    required this.cursorHeight,
    required this.textWidth,
    required this.textAlign,
    required this.textDirection,
    required this.textScaler,
  });

  final TextDelta delta;
  final TextSpan textSpan;
  final TextStyle baseStyle;
  final Map<String, String> variables;
  final int cursorOffset;
  final TextAffinity cursorAffinity;
  final Color cursorColor;
  final double cursorWidth;
  final double cursorHeight;
  final double textWidth;
  final TextAlign textAlign;
  final TextDirection textDirection;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    if (cursorOffset < 0) return;

    final maxWidth = size.width.isFinite && size.width > 0
        ? size.width
        : textWidth.isFinite
        ? textWidth
        : double.infinity;
    final painter = TextPainter(
      text: textSpan,
      textAlign: textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
      textHeightBehavior: blockEditorTextHeightBehavior,
    )..layout(maxWidth: maxWidth);

    final visualOffset = modelToVisualOffset(delta, cursorOffset, variables);
    final plainVisualLength = textSpan.toPlainText().length;
    final clampedOffset = visualOffset.clamp(0, plainVisualLength);

    final position = TextPosition(
      offset: clampedOffset,
      affinity: cursorAffinity,
    );
    // Prototype height must match the drawn caret so Flutter's caret origin
    // aligns with the painted bar (short body caret on tall H2/H3 was off).
    final caretPrototype = Rect.fromLTWH(0, 0, cursorWidth, cursorHeight);
    final caretOffset = painter.getOffsetForCaret(position, caretPrototype);

    canvas.drawRect(
      Rect.fromLTWH(caretOffset.dx, caretOffset.dy, cursorWidth, cursorHeight),
      Paint()
        ..color = cursorColor
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(_InlineCursorPainter old) =>
      old.cursorOffset != cursorOffset ||
      old.cursorAffinity != cursorAffinity ||
      old.cursorColor != cursorColor ||
      old.cursorWidth != cursorWidth ||
      old.cursorHeight != cursorHeight ||
      old.delta != delta ||
      old.textSpan != textSpan ||
      old.baseStyle != baseStyle ||
      old.variables != variables ||
      old.textWidth != textWidth ||
      old.textAlign != textAlign ||
      old.textDirection != textDirection ||
      old.textScaler != textScaler;
}
