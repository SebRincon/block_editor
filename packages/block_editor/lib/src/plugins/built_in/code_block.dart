library;

// ignore_for_file: prefer_interpolation_to_compose_strings

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:block_editor/block_editor.dart';
import '../../rendering/embedded_document_editing.dart';

import '../../rendering/embedded_text_editing_shortcuts.dart';
import '../../rendering/source_syntax_highlighter.dart';
import 'code_tab_stops.dart';

/// Shared metrics for the dual-layer code fence (highlight overlay + field).
///
/// Overlay, transparent [TextField], and line numbers must share the same
/// height, strut, and text-height behavior so token color upgrades never reflow
/// the block.
@immutable
final class CodeFenceMetrics {
  /// Creates fence metrics.
  const CodeFenceMetrics({
    required this.baseStyle,
    required this.transparentStyle,
    required this.lineNumberStyle,
    required this.labelStyle,
    required this.textHeightBehavior,
    required this.strutStyle,
  });

  final TextStyle baseStyle;
  final TextStyle transparentStyle;
  final TextStyle lineNumberStyle;
  final TextStyle labelStyle;
  final TextHeightBehavior textHeightBehavior;
  final StrutStyle strutStyle;
}

/// Resolves mono style + layout metrics for fenced code blocks.
///
/// Font **family** prefers host mono (IDE code editor stack). Font **size**
/// follows the Document Mono Ladder (14.5 comfortable) — not body 16 and not
/// IDE source density 13 — so fences match inline code and stay subordinate
/// to prose.
CodeFenceMetrics resolveCodeFenceMetrics({
  required BlockEditorThemeData editorTheme,
  required MarkdownDocumentThemeData markdownTheme,
  TextStyle? hostStyle,
  CodeBlockConfig? config,
}) {
  final themeMono = editorTheme.monoStyle;
  final ladder = DocumentTypographyLadder.forDensity(markdownTheme.density);
  final fontFamily =
      hostStyle?.fontFamily ??
      config?.fontFamily ??
      themeMono.fontFamily ??
      'monospace';
  final fontFamilyFallback =
      hostStyle?.fontFamilyFallback ??
      config?.fontFamilyFallback ??
      themeMono.fontFamilyFallback ??
      const <String>['monospace'];
  // Ladder first — host mono size is ignored so IDE source density (13) and
  // body size (16) do not fight. Config may still force a size for demos.
  final file = markdownTheme.fileLayout;
  final mono = file
      ? const TextStyle(
          inherit: false,
          textBaseline: TextBaseline.alphabetic,
          fontWeight: FontWeight.w400,
        )
      : hostStyle ?? themeMono;
  final baseStyle = mono.copyWith(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize:
        config?.fontSize ??
        (file ? markdownTheme.inlineCodeStyle.fontSize : ladder.monoSize),
    color: file
        ? markdownTheme.codeBlockForeground
        : hostStyle?.color ?? markdownTheme.codeBlockForeground,
    height: file ? markdownTheme.inlineCodeStyle.height : ladder.monoHeight,
    letterSpacing: 0,
  );
  const textHeightBehavior = TextHeightBehavior(
    applyHeightToFirstAscent: false,
    applyHeightToLastDescent: false,
  );
  final strutStyle = StrutStyle.fromTextStyle(
    baseStyle,
    forceStrutHeight: true,
  );
  return CodeFenceMetrics(
    baseStyle: baseStyle,
    transparentStyle: baseStyle.copyWith(
      color: Colors.transparent,
      decorationColor: Colors.transparent,
    ),
    lineNumberStyle: baseStyle.copyWith(
      color: markdownTheme.codeBlockMutedForeground,
    ),
    labelStyle: baseStyle.copyWith(
      fontSize: 12,
      height: 1,
      color: markdownTheme.codeBlockMutedForeground,
    ),
    textHeightBehavior: textHeightBehavior,
    strutStyle: strutStyle,
  );
}

InputDecoration _embeddedCodeInputDecoration() {
  return const InputDecoration(
    isDense: true,
    filled: false,
    fillColor: Colors.transparent,
    hoverColor: Colors.transparent,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
    contentPadding: EdgeInsets.zero,
  );
}

TextSelectionThemeData _embeddedCodeSelectionTheme(
  BuildContext context,
  BlockEditorThemeData editorTheme,
) {
  final scope = BlockEditorScope.maybeOf(context);
  final cursor = scope?.cursorColor ?? editorTheme.cursor;
  // Dual-layer fence paints glyphs above the field; keep selection readable
  // if a host still stacks layers the other way or paints span backgrounds.
  final selection = blockEditorSelectionFill(
    scope?.selectionColor ?? editorTheme.selection,
  );
  return TextSelectionThemeData(
    cursorColor: cursor,
    selectionColor: selection,
    selectionHandleColor: cursor,
  );
}

/// [BlockPlugin] for [BlockTypes.code].
///
/// Stores code content in [BlockNode.delta] for Markdown-backed documents.
/// Legacy nodes may still provide the code string in [BlockNode.attributes]:
///
/// - `code` — the code string to display.
/// - `language` — the language identifier (e.g. `'dart'`, `'python'`).
///
/// Renders the code in a monospace multiline editor. When
/// [CodeBlockConfig.showLineNumbers] is true, line numbers are shown to the
/// left of each line. When
/// [CodeBlockConfig.showLanguageSelector] is true, a tappable language label
/// is shown in the top-right corner — tapping it emits a [CustomBlockEvent]
/// with `eventType: 'code_language_change_requested'` carrying the current
/// language as payload.
///
/// Configuration is read from [CodeBlockConfig] via [BlockEditorScope].
final class CodeBlock extends BlockPlugin {
  /// Creates a [CodeBlock].
  CodeBlock();

  @override
  String get blockType => BlockTypes.code;

  @override
  Widget build(
    BlockNode node,
    EditorSelection selection,
    void Function(BlockEvent) onEvent,
  ) {
    return _CodeBlockWidget(node: node, onEvent: onEvent);
  }

  @override
  Map<String, dynamic> serialize(BlockNode node) => node.toJson();

  @override
  BlockNode deserialize(Map<String, dynamic> json) => BlockNode.fromJson(json);

  @override
  SlashCommandConfig slashCommandItem() => SlashCommandConfig(
    label: 'Code',
    group: 'Basic',
    description: 'code fence, ```',
    icon: const Icon(Icons.code),
    onSelected: () {},
  );

  @override
  String slashCommandGroup() => 'Basic';
}

class _CodeBlockWidget extends StatefulWidget {
  const _CodeBlockWidget({required this.node, required this.onEvent});

  final BlockNode node;
  final void Function(BlockEvent) onEvent;

  @override
  State<_CodeBlockWidget> createState() => _CodeBlockWidgetState();
}

// RenderEditable reserves the cursor width and a one-pixel gap when
// breaking lines. The separate syntax layer must wrap at the same column.
const _fenceCursorWidth = 2.0;
const _fenceCaretMargin = _fenceCursorWidth + 1.0;

class _CodeBlockWidgetState extends State<_CodeBlockWidget> {
  late final FenceEditingController _controller;
  late final FocusNode _focusNode;
  late final _documentEditing = EmbeddedDocumentEditing(
    _controller,
    _focusNode,
    () => widget.node.id,
  );
  ValueChanged<bool>? _embeddedInputFocusChanged;
  StreamSubscription<String>? _focusRequestSub;
  bool _reportedFocus = false;
  bool _hovering = false;
  bool _copiedFlash = false;

  /// Common fence languages (Notion/Typora-style short list).
  static const _languageOptions = <String>[
    'plaintext',
    'dart',
    'javascript',
    'typescript',
    'python',
    'go',
    'rust',
    'java',
    'kotlin',
    'swift',
    'json',
    'yaml',
    'markdown',
    'html',
    'css',
    'sql',
    'shell',
    'bash',
    'c',
    'cpp',
    'csharp',
  ];

  String get _code => _controller.text;
  String get _language {
    final raw = widget.node.attributes['language'] as String? ?? '';
    if (raw.trim().isEmpty) return 'plaintext';
    return raw;
  }

  @override
  void initState() {
    super.initState();
    _controller = FenceEditingController(text: _codeForNode(widget.node));
    _focusNode = FocusNode(
      onKeyEvent: (_, event) =>
          _documentEditing.historyKey(event) ??
          handleEmbeddedTextEditingShortcut(
            _controller,
            event,
            // Word/line deletes update the controller without TextField.onChanged —
            // must rebuild the highlight overlay + emit CodeBlockChangedEvent.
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
    final controller = scope?.controller;
    // Rebind when scope controller becomes available (slash insert → focus).
    _focusRequestSub?.cancel();
    _focusRequestSub = controller?.focusRequests.listen((blockId) {
      if (!mounted || blockId != widget.node.id) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!_focusNode.hasFocus) _focusNode.requestFocus();
      });
    });
  }

  @override
  void didUpdateWidget(covariant _CodeBlockWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextCode = _codeForNode(widget.node);
    if (nextCode != _codeForNode(oldWidget.node)) {
      _documentEditing.sync(nextCode);
    }
  }

  @override
  void dispose() {
    if (_reportedFocus) {
      _embeddedInputFocusChanged?.call(false);
    }
    _focusRequestSub?.cancel();
    _documentEditing.dispose();
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (_reportedFocus == focused) return;
    setState(() => _reportedFocus = focused);
    _embeddedInputFocusChanged?.call(focused);
  }

  void _handleChanged(String value) {
    setState(() {});
    widget.onEvent(CodeBlockChangedEvent(blockId: widget.node.id, text: value));
  }

  Future<void> _copyCode() async {
    final text = _code;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copiedFlash = true);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (mounted) setState(() => _copiedFlash = false);
  }

  Future<void> _pickLanguage(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        topLeft.dy + box.size.height + 4,
        topLeft.dx + 200,
        topLeft.dy,
      ),
      items: [
        for (final lang in _languageOptions)
          PopupMenuItem<String>(
            value: lang,
            child: Text(
              lang,
              style: TextStyle(
                fontWeight: lang == _language
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
            ),
          ),
      ],
    );
    if (selected == null || selected == _language || !mounted) return;
    widget.onEvent(
      CustomBlockEvent(
        blockId: widget.node.id,
        eventType: 'code_language_set',
        payload: selected == 'plaintext' ? '' : selected,
      ),
    );
  }

  int get _lineCount {
    if (_code.isEmpty) return 1;
    return '\n'.allMatches(_code).length + 1;
  }

  static String _codeForNode(BlockNode node) =>
      node.delta?.plainText ?? (node.attributes['code'] as String? ?? '');

  @override
  Widget build(BuildContext context) {
    final scope = BlockEditorScope.maybeOf(context);
    // Build body first so the host highlighter can create its per-block
    // adapter/listenable, then re-subscribe if one appears after the first
    // highlight call (cold TextMate path).
    final content = _buildFenceBody(context, scope);
    final highlightListenable = scope?.sourceEditingConfig?.highlightListenable
        ?.call(widget.node.id);
    if (highlightListenable == null) return content;
    return ListenableBuilder(
      listenable: highlightListenable,
      builder: (context, _) => _buildFenceBody(context, scope),
    );
  }

  Widget _buildFenceBody(BuildContext context, BlockEditorScope? scope) {
    final config = scope?.codeConfig;
    final readOnly = scope?.readOnly ?? false;
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final configuredSourceStyle = scope?.sourceEditingConfig?.textStyle;
    final metrics = resolveCodeFenceMetrics(
      editorTheme: editorTheme,
      markdownTheme: markdownTheme,
      hostStyle: configuredSourceStyle,
      config: config,
    );
    final textStyle = metrics.baseStyle;
    // Spec 080: line numbers off by default for note-like density.
    final showLineNumbers = config?.showLineNumbers ?? false;
    final showLanguageSelector = config?.showLanguageSelector ?? true;
    final tokens = buildHighlightedCodeSpan(
      _code,
      context: context,
      blockId: widget.node.id,
      language: _language,
      baseStyle: textStyle,
      editorTheme: editorTheme,
      markdownTheme: markdownTheme,
    );
    final file = markdownTheme.fileLayout;
    final tabSize = config?.tabSize ?? 4;
    final scaler = MediaQuery.textScalerOf(context);
    final stops = file && _code.contains('\t')
        ? (size: tabSize, advance: cellWidth(textStyle, scaler))
        : null;
    _controller.stops = stops;
    TextSpan layoutTabs(TextSpan span) =>
        stops == null ? span : withTabStops(span, stops.size, stops.advance);
    final highlightedCode = layoutTabs(tokens);
    final transparentTextStyle = metrics.transparentStyle;
    final horizontalPad = file ? 30.0 : markdownTheme.scaleSurfaceDimension(28);
    final lineNumberGap = showLineNumbers
        ? markdownTheme.scaleSurfaceDimension(16)
        : 0.0;
    final lineNumberWidth = showLineNumbers
        ? measureLongestLineWidth('$_lineCount', metrics.lineNumberStyle) +
              lineNumberGap
        : 0.0;
    double measure(TextSpan text) => TextPainter.computeWidth(
      text: text,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    );
    final languageChipWidth = showLanguageSelector
        ? measure(TextSpan(text: _language, style: metrics.labelStyle)) +
              markdownTheme.scaleSurfaceDimension(20)
        : 0.0;
    // Full-width fences only need the first line to position hover controls.
    // A very long line always gets its own header, without shaping it twice.
    double firstLineWidth() {
      final end = _code.indexOf('\n');
      final length = end < 0 ? _code.length : end;
      if (length > 256) return double.infinity;
      return measure(
        layoutTabs(
          TextSpan(text: _code.substring(0, length), style: textStyle),
        ),
      );
    }

    final codeWidth = file
        ? firstLineWidth()
        : measureLongestLineWidth(_code.isEmpty ? ' ' : _code, textStyle);
    // Caret + language chip should not force the card past content need.
    final contentNeed =
        codeWidth + lineNumberWidth + horizontalPad + 12 /* caret */;

    return LayoutBuilder(
      builder: (context, constraints) {
        // During a split or window restore the available width may be
        // smaller than even the language chip. The pane always wins.
        final width = file && constraints.hasBoundedWidth
            ? constraints.maxWidth
            : math.min(
                constraints.maxWidth,
                math.max(
                  contentNeed,
                  math.max(160.0, languageChipWidth + horizontalPad),
                ),
              );
        // Short samples have room for hover controls beside their first
        // line. Reserve a header before hover if text would sit under them.
        final showChip =
            showLanguageSelector &&
            (!file || width >= horizontalPad + languageChipWidth + 40);
        final reserveHeader =
            !file ||
            contentNeed + (showChip ? languageChipWidth : 0) + 36 > width;
        final showChrome = _hovering || _focusNode.hasFocus || _copiedFlash;
        final showHeader =
            showChrome || (file && showChip && _language.isNotEmpty);
        return MouseRegion(
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: width,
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
                    file
                        ? const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 12,
                          )
                        : const EdgeInsets.fromLTRB(14, 12, 14, 14),
                  ),
                  child: Stack(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Reserve header row so copy/language never reflow text.
                          if (reserveHeader)
                            SizedBox(
                              height: file
                                  ? math.max(24, scaler.scale(12) + 10)
                                  : markdownTheme.scaleSurfaceDimension(24),
                            ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (showLineNumbers)
                                Padding(
                                  padding: EdgeInsets.only(
                                    right: lineNumberGap,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: List.generate(
                                      _lineCount,
                                      (i) => Text(
                                        '${i + 1}',
                                        style: metrics.lineNumberStyle.copyWith(
                                          color: markdownTheme
                                              .codeBlockMutedForeground,
                                        ),
                                        textHeightBehavior:
                                            metrics.textHeightBehavior,
                                        strutStyle: metrics.strutStyle,
                                      ),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: readOnly
                                    ? SelectableText.rich(
                                        highlightedCode,
                                        textHeightBehavior:
                                            metrics.textHeightBehavior,
                                        strutStyle: metrics.strutStyle,
                                      )
                                    : Material(
                                        color: Colors.transparent,
                                        // Field under glyphs: selection paints under
                                        // Text.rich so highlights never wash out tokens.
                                        child: Stack(
                                          alignment:
                                              AlignmentDirectional.topStart,
                                          children: [
                                            TextSelectionTheme(
                                              data: _embeddedCodeSelectionTheme(
                                                context,
                                                editorTheme,
                                              ),
                                              child: TextField(
                                                controller: _controller,
                                                focusNode: _focusNode,
                                                minLines: _lineCount,
                                                maxLines: null,
                                                keyboardType:
                                                    TextInputType.multiline,
                                                textInputAction:
                                                    TextInputAction.newline,
                                                style: transparentTextStyle,
                                                strutStyle: metrics.strutStyle,
                                                cursorColor:
                                                    BlockEditorScope.maybeOf(
                                                      context,
                                                    )?.cursorColor ??
                                                    editorTheme.cursor,
                                                cursorHeight: file
                                                    ? null
                                                    : (textStyle.fontSize ??
                                                              DocumentTypographyLadder
                                                                  .comfortable
                                                                  .monoSize) *
                                                          (textStyle.height ??
                                                              DocumentTypographyLadder
                                                                  .comfortable
                                                                  .monoHeight),
                                                cursorWidth: _fenceCursorWidth,
                                                decoration:
                                                    _embeddedCodeInputDecoration(),
                                                onChanged: _handleChanged,
                                              ),
                                            ),
                                            IgnorePointer(
                                              child: Padding(
                                                padding:
                                                    EdgeInsetsDirectional.only(
                                                      end: file
                                                          ? _fenceCaretMargin
                                                          : 0,
                                                    ),
                                                child: Text.rich(
                                                  highlightedCode,
                                                  textHeightBehavior: metrics
                                                      .textHeightBehavior,
                                                  strutStyle:
                                                      metrics.strutStyle,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (file &&
                          _code.isEmpty &&
                          !_focusNode.hasFocus &&
                          !readOnly)
                        IgnorePointer(
                          child: Text(
                            'Type code',
                            style: textStyle.copyWith(
                              color: markdownTheme.codeBlockMutedForeground,
                            ),
                          ),
                        ),
                      Positioned(
                        top: 0,
                        right: 0,
                        child: AnimatedOpacity(
                          opacity: showHeader ? 1 : 0,
                          duration: const Duration(milliseconds: 120),
                          child: IgnorePointer(
                            ignoring: !showHeader,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Visibility(
                                  visible: showChrome,
                                  maintainState: true,
                                  maintainAnimation: true,
                                  maintainSize: true,
                                  child: _CodeFenceChromeButton(
                                    tooltip: _copiedFlash ? 'Copied' : 'Copy',
                                    icon: _copiedFlash
                                        ? Icons.check
                                        : Icons.copy_outlined,
                                    onTap: _copyCode,
                                    editorTheme: editorTheme,
                                    markdownTheme: markdownTheme,
                                  ),
                                ),
                                if (showChip) ...[
                                  SizedBox(
                                    width: markdownTheme.scaleSurfaceDimension(
                                      6,
                                    ),
                                  ),
                                  Builder(
                                    builder: (chipContext) {
                                      return GestureDetector(
                                        onTap: readOnly
                                            ? null
                                            : () => _pickLanguage(chipContext),
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: editorTheme.background
                                                .withValues(alpha: 0.66),
                                            border: Border.all(
                                              color: markdownTheme
                                                  .codeBlockBorder
                                                  .withValues(alpha: 0.72),
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              editorTheme.radiusSm,
                                            ),
                                          ),
                                          child: Padding(
                                            padding: markdownTheme
                                                .scaleSurfaceInsets(
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 3,
                                                  ),
                                                ),
                                            child: Text(
                                              _language,
                                              style: metrics.labelStyle.copyWith(
                                                color: markdownTheme
                                                    .codeBlockMutedForeground,
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @visibleForTesting
  TextSpan buildHighlightedCodeSpan(
    String code, {
    required BuildContext context,
    required String blockId,
    required String language,
    required TextStyle baseStyle,
    required BlockEditorThemeData editorTheme,
    required MarkdownDocumentThemeData markdownTheme,
  }) {
    final highlighter = BlockEditorScope.maybeOf(
      context,
    )?.sourceEditingConfig?.highlighter;
    if (highlighter != null) {
      try {
        return highlighter(
          BlockSourceHighlightRequest(
            blockId: blockId,
            source: code,
            language: language,
            baseStyle: baseStyle,
            editorTheme: editorTheme,
            markdownTheme: markdownTheme,
          ),
        );
      } catch (_) {
        // Syntax highlighting should never break editing.
      }
    }
    return buildHighlightedSourceSpan(
      code,
      language: language,
      baseStyle: baseStyle,
      editorTheme: editorTheme,
      markdownTheme: markdownTheme,
    );
  }
}

class _CodeFenceChromeButton extends StatelessWidget {
  const _CodeFenceChromeButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    required this.editorTheme,
    required this.markdownTheme,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final BlockEditorThemeData editorTheme;
  final MarkdownDocumentThemeData markdownTheme;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(editorTheme.radiusSm),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: editorTheme.background.withValues(alpha: 0.66),
              border: Border.all(
                color: markdownTheme.codeBlockBorder.withValues(alpha: 0.72),
              ),
              borderRadius: BorderRadius.circular(editorTheme.radiusSm),
            ),
            child: Padding(
              padding: markdownTheme.scaleSurfaceInsets(
                const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              ),
              child: Icon(
                icon,
                size: 14,
                color: markdownTheme.codeBlockMutedForeground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
