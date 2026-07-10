library;

// ignore_for_file: prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:block_editor/block_editor.dart';

import '../../rendering/embedded_text_editing_shortcuts.dart';
import '../../rendering/source_syntax_highlighter.dart';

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
/// Font **family** prefers host mono (IDE code editor stack). Font **size** and
/// line height match the document body ([MarkdownDocumentThemeData.paragraphStyle])
/// so fenced text reads at the same scale as surrounding prose — not the
/// denser source-mode editor size.
CodeFenceMetrics resolveCodeFenceMetrics({
  required BlockEditorThemeData editorTheme,
  required MarkdownDocumentThemeData markdownTheme,
  TextStyle? hostStyle,
  CodeBlockConfig? config,
}) {
  final themeMono = editorTheme.monoStyle;
  final body = markdownTheme.paragraphStyle;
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
  // Body size first — config may still force a size; host mono size is ignored
  // so IDE source density (e.g. 13px) does not shrink markdown fences.
  final fontSize =
      config?.fontSize ?? body.fontSize ?? hostStyle?.fontSize ?? 16.0;
  final height = body.height ?? hostStyle?.height ?? themeMono.height ?? 1.58;
  final baseStyle = (hostStyle ?? themeMono).copyWith(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: fontSize,
    color: hostStyle?.color ?? markdownTheme.codeBlockForeground,
    height: height,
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

class _CodeBlockWidgetState extends State<_CodeBlockWidget> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  ValueChanged<bool>? _embeddedInputFocusChanged;
  bool _reportedFocus = false;

  String get _code => _controller.text;
  String get _language =>
      widget.node.attributes['language'] as String? ?? 'plaintext';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _codeForNode(widget.node));
    _focusNode = FocusNode(
      onKeyEvent: (_, event) =>
          handleEmbeddedTextEditingShortcut(_controller, event),
    );
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _embeddedInputFocusChanged = BlockEditorScope.maybeOf(
      context,
    )?.onEmbeddedInputFocusChanged;
  }

  @override
  void didUpdateWidget(covariant _CodeBlockWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextCode = _codeForNode(widget.node);
    if (!_focusNode.hasFocus && nextCode != _controller.text) {
      _controller.text = nextCode;
    }
  }

  @override
  void dispose() {
    if (_reportedFocus) {
      _embeddedInputFocusChanged?.call(false);
    }
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (_reportedFocus == focused) return;
    _reportedFocus = focused;
    _embeddedInputFocusChanged?.call(focused);
  }

  void _handleChanged(String value) {
    setState(() {});
    widget.onEvent(CodeBlockChangedEvent(blockId: widget.node.id, text: value));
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
    final highlightListenable = scope?.sourceEditingConfig
        ?.highlightListenable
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
    final showLineNumbers = config?.showLineNumbers ?? true;
    final showLanguageSelector = config?.showLanguageSelector ?? true;
    final highlightedCode = buildHighlightedCodeSpan(
      _code,
      context: context,
      blockId: widget.node.id,
      language: _language,
      baseStyle: textStyle,
      editorTheme: editorTheme,
      markdownTheme: markdownTheme,
    );
    final transparentTextStyle = metrics.transparentStyle;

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
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showLanguageSelector)
                  SizedBox(height: markdownTheme.scaleSurfaceDimension(24)),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showLineNumbers)
                      Padding(
                        padding: EdgeInsets.only(
                          right: markdownTheme.scaleSurfaceDimension(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: List.generate(
                            _lineCount,
                            (i) => Text(
                              '${i + 1}',
                              style: metrics.lineNumberStyle.copyWith(
                                color: markdownTheme.codeBlockMutedForeground,
                              ),
                              textHeightBehavior: metrics.textHeightBehavior,
                              strutStyle: metrics.strutStyle,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: readOnly
                          ? SelectableText.rich(
                              highlightedCode,
                              textHeightBehavior: metrics.textHeightBehavior,
                              strutStyle: metrics.strutStyle,
                            )
                          : Material(
                              color: Colors.transparent,
                              // Field under glyphs: selection paints under
                              // Text.rich so highlights never wash out tokens.
                              child: Stack(
                                alignment: AlignmentDirectional.topStart,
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
                                      keyboardType: TextInputType.multiline,
                                      textInputAction: TextInputAction.newline,
                                      style: transparentTextStyle,
                                      // TextField has no textHeightBehavior
                                      // param on this Flutter line; strut +
                                      // shared style/height keep overlay
                                      // alignment (W1 contract).
                                      strutStyle: metrics.strutStyle,
                                      cursorColor:
                                          BlockEditorScope.maybeOf(
                                            context,
                                          )?.cursorColor ??
                                          editorTheme.cursor,
                                      // Match body caret height (stable size).
                                      cursorHeight:
                                          (markdownTheme
                                                  .paragraphStyle
                                                  .fontSize ??
                                              16) *
                                          (markdownTheme
                                                  .paragraphStyle
                                                  .height ??
                                              1.58),
                                      cursorWidth: 2,
                                      decoration:
                                          _embeddedCodeInputDecoration(),
                                      onChanged: _handleChanged,
                                    ),
                                  ),
                                  IgnorePointer(
                                    child: Text.rich(
                                      highlightedCode,
                                      textHeightBehavior:
                                          metrics.textHeightBehavior,
                                      strutStyle: metrics.strutStyle,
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
            if (showLanguageSelector)
              Positioned(
                top: 0,
                right: 0,
                child: GestureDetector(
                  onTap: () => widget.onEvent(
                    CustomBlockEvent(
                      blockId: widget.node.id,
                      eventType: 'code_language_change_requested',
                      payload: _language,
                    ),
                  ),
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
                        _language,
                        style: metrics.labelStyle.copyWith(
                          color: markdownTheme.codeBlockMutedForeground,
                        ),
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
