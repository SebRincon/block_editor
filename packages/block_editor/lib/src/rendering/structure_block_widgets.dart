library;

import 'package:flutter/material.dart';
import 'package:block_editor/block_editor.dart';

/// Ambient depth for nested toggle previews (avoids infinite toggle recursion).
class _ToggleNestDepth extends InheritedWidget {
  const _ToggleNestDepth({required this.depth, required super.child});

  final int depth;

  static int of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_ToggleNestDepth>();
    return scope?.depth ?? 0;
  }

  @override
  bool updateShouldNotify(_ToggleNestDepth oldWidget) =>
      depth != oldWidget.depth;
}

/// Collapsible toggle section (Spec 081 Wave D).
///
/// Summary lives in [delta]; body markdown in `attributes['body']`.
/// Collapse state is session-local (not required on disk).
///
/// When expanded and not editing, the body is decoded and rendered as nested
/// blocks (lists, code, quotes, …) instead of raw Markdown text.
class ToggleBlockWidget extends StatefulWidget {
  /// Creates a [ToggleBlockWidget].
  const ToggleBlockWidget({
    super.key,
    required this.blockId,
    required this.delta,
    required this.body,
    required this.onEvent,
    this.selection = EditorSelection.none,
    this.children = const [],
  });

  final String blockId;
  final TextDelta delta;
  final String body;
  final void Function(BlockEvent) onEvent;

  /// Editor selection, so the summary hosts the real caret.
  final EditorSelection selection;

  /// Real child blocks living inside the toggle. These are ordinary document
  /// blocks, so caret, slash menu, shortcuts and selection all work in them.
  final List<BlockNode> children;

  @override
  State<ToggleBlockWidget> createState() => _ToggleBlockWidgetState();
}

class _ToggleBlockWidgetState extends State<ToggleBlockWidget> {
  /// Anchors the summary's rich text for tap-to-caret resolution.
  final GlobalKey _summaryKey = GlobalKey();

  /// Notion-like: start collapsed so nested body does not tax first paint.
  bool _localExpansion = false;

  void _toggleExpansion() {
    final controller = BlockEditorScope.maybeOf(context)?.controller;
    setState(() {
      final expanded =
          controller?.toggleExpanded(widget.blockId) ?? _localExpansion;
      _localExpansion = !expanded;
      controller?.setToggleExpanded(widget.blockId, !expanded);
    });
  }

  /// Blocks to render in the body: real children when present, else the
  /// legacy markdown string decoded for display (nodes built programmatically
  /// or by hosts that still write `attributes['body']`).
  List<BlockNode> get _bodyBlocks {
    if (widget.children.isNotEmpty) return widget.children;
    final legacy = widget.body.trim();
    if (legacy.isEmpty) return const [];
    return BlockMarkdownCodec.decode(legacy).blocks;
  }

  /// Adds a child block to the toggle and puts the caret in it.
  void _addChild() {
    if (BlockEditorScope.maybeOf(context)?.readOnly ?? false) return;
    widget.onEvent(ToggleChildInsertRequestedEvent(blockId: widget.blockId));
  }

  /// Click anywhere in the toggle's open space: put the caret at the end of
  /// the last child, or start one when the body is empty.
  ///
  /// Without this, a tap that misses child text leaves the caret on the
  /// summary, so typing lands in the title instead of the body.
  void _focusBodyEnd() {
    if (BlockEditorScope.maybeOf(context)?.readOnly ?? false) return;
    if (widget.children.isEmpty) {
      _addChild();
      return;
    }
    final last = widget.children.last;
    widget.onEvent(
      TapEvent(blockId: last.id, offset: last.delta?.plainText.length ?? 0),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required bool readOnly,
    required int nestDepth,
    required MarkdownDocumentThemeData markdownTheme,
    required BlockEditorThemeData editorTheme,
  }) {
    final blocks = _bodyBlocks;
    if (blocks.isEmpty) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: readOnly ? null : _addChild,
        child: Text(
          readOnly ? 'Empty' : 'Empty — click to add content',
          style: markdownTheme.paragraphStyle.copyWith(
            color: editorTheme.mutedForeground,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    }
    // Guard runaway toggle → toggle → … nesting.
    if (nestDepth > 3) {
      return Text(
        '${blocks.length} nested block(s)',
        style: markdownTheme.paragraphStyle.copyWith(
          color: editorTheme.mutedForeground,
          fontStyle: FontStyle.italic,
        ),
      );
    }

    // Children render through the editor's own chrome pipeline, so they get
    // the same caret, selection, drag handle and action menu as root blocks.
    // Outside a BlockEditorWidget (previews, direct widget use) fall back to
    // a plain renderer.
    final nestedBuilder = BlockEditorScope.maybeOf(context)?.nestedBlockBuilder;
    var number = 0;
    final rows = <Widget>[];
    for (final block in blocks) {
      final n = block.type == BlockTypes.numberedList ? ++number : 1;
      if (block.type != BlockTypes.numberedList) number = 0;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child:
              nestedBuilder?.call(block, n) ??
              BlockRenderer(
                node: block,
                number: n,
                selection: widget.selection,
                onEvent: widget.onEvent,
              ),
        ),
      );
    }
    // Click-catcher behind the children: Stack hit-tests topmost first, so
    // taps on child text reach the child and taps on empty body space fall
    // through to here instead of leaving the caret on the summary.
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: readOnly ? null : _focusBodyEnd,
            child: const SizedBox.expand(),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: rows,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final readOnly = BlockEditorScope.maybeOf(context)?.readOnly ?? false;
    // Notion: title matches body prose weight — hierarchy comes from the
    // chevron + indent, not a card chrome surface.
    final summaryStyle = markdownTheme.paragraphStyle;
    final nestDepth = _ToggleNestDepth.of(context);
    final expanded =
        BlockEditorScope.maybeOf(
          context,
        )?.controller?.toggleExpanded(widget.blockId) ??
        _localExpansion;

    return _ToggleNestDepth(
      depth: nestDepth + 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Keep the chevron next to the first line of a wrapped summary.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleExpansion,
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: Center(
                      child: AnimatedRotation(
                        turns: expanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 120),
                        child: Icon(
                          Icons.arrow_right_rounded,
                          size: 22,
                          color: editorTheme.mutedForeground.withValues(
                            alpha: 0.85,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: readOnly
                    ? GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _toggleExpansion,
                        child: Text(
                          widget.delta.plainText.isEmpty
                              ? 'Toggle'
                              : widget.delta.plainText,
                          style: summaryStyle,
                        ),
                      )
                    // Editor-driven line, not a nested TextField: the
                    // document's own caret, selection, arrow navigation and
                    // shortcuts all apply to the summary.
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (details) {
                          final position = resolveBlockTapOffset(
                            textKey: _summaryKey,
                            globalPosition: details.globalPosition,
                            delta: widget.delta,
                            baseStyle: summaryStyle,
                            variables:
                                BlockEditorScope.maybeOf(context)?.variables ??
                                const {},
                          );
                          widget.onEvent(
                            TapEvent(
                              blockId: widget.blockId,
                              offset: position.offset,
                              affinity: position.affinity,
                            ),
                          );
                        },
                        child: MouseRegion(
                          cursor: SystemMouseCursors.text,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight:
                                  (summaryStyle.fontSize ?? 16) *
                                  (summaryStyle.height ?? 1.58),
                            ),
                            child: Stack(
                              alignment: AlignmentDirectional.centerStart,
                              children: [
                                if (widget.delta.plainText.isEmpty)
                                  IgnorePointer(
                                    child: Text(
                                      'Toggle',
                                      style: summaryStyle.copyWith(
                                        color: editorTheme.mutedForeground
                                            .withValues(alpha: 0.55),
                                      ),
                                    ),
                                  ),
                                RichTextRenderer(
                                  key: _summaryKey,
                                  delta: widget.delta,
                                  blockId: widget.blockId,
                                  selection: widget.selection,
                                  baseStyle: summaryStyle,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
              if (!readOnly && expanded)
                BlockEditorIconButton(
                  tooltip: 'Add block inside',
                  icon: Icons.add,
                  onPressed: _addChild,
                ),
            ],
          ),
          if (expanded) ...[
            SizedBox(height: markdownTheme.scaleSurfaceDimension(2)),
            // Nested body: indent only — hairline rail like Notion.
            Padding(
              padding: const EdgeInsets.only(left: 10),
              // Stack, not IntrinsicHeight: the body may contain LayoutBuilder
              // (code fence width fit), which cannot answer intrinsics. The
              // positioned rail stretches to the body's height for free.
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 2,
                    bottom: 2,
                    child: Container(
                      width: 1.5,
                      color: editorTheme.mutedForeground.withValues(
                        alpha: 0.18,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 13.5),
                      child: _buildBody(
                        context,
                        readOnly: readOnly,
                        nestDepth: nestDepth,
                        markdownTheme: markdownTheme,
                        editorTheme: editorTheme,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class TocBlockWidget extends StatelessWidget {
  /// Creates a [TocBlockWidget].
  const TocBlockWidget({super.key, required this.blockId, this.maxLevel = 6});

  final String blockId;
  final int maxLevel;

  static bool isHeadingType(String type) =>
      type == BlockTypes.heading1 ||
      type == BlockTypes.heading2 ||
      type == BlockTypes.heading3 ||
      type == BlockTypes.heading4 ||
      type == BlockTypes.heading5 ||
      type == BlockTypes.heading6;

  static int headingLevel(String type) {
    return switch (type) {
      BlockTypes.heading1 => 1,
      BlockTypes.heading2 => 2,
      BlockTypes.heading3 => 3,
      BlockTypes.heading4 => 4,
      BlockTypes.heading5 => 5,
      BlockTypes.heading6 => 6,
      _ => 0,
    };
  }

  static String slugify(String text) => BlockMarkdownCodec.headingSlug(text);

  /// Resolve only unambiguous fragments, without relying on regenerated IDs.
  static BlockNode? uniqueHeading(BlockDocument document, String slug) {
    BlockNode? found;
    for (final node in document.flatten()) {
      if (!isHeadingType(node.type)) continue;
      final title = node.delta?.plainText.trim() ?? '';
      if (title.isEmpty || slugify(title) != slug) continue;
      if (found != null) return null;
      found = node;
    }
    return found;
  }

  /// Focus + select the heading and scroll it into view.
  static void _activateTocEntry(
    BlockController controller,
    ({String id, int level, String title}) entry,
  ) {
    final length =
        controller.document.findById(entry.id)?.delta?.plainText.length ?? 0;
    // Collapse first so caret lands even if selection was elsewhere.
    controller.collapseSelection(entry.id, 0);
    if (length > 0) {
      controller.updateSelection(
        ExpandedSelection(
          anchor: SelectionPoint(blockId: entry.id, offset: 0),
          focus: SelectionPoint(blockId: entry.id, offset: length),
        ),
      );
    }
    // Scroll the target heading into the viewport (was the main "dead" feel).
    controller.revealBlock(entry.id);
  }

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final markdownTheme = MarkdownDocumentThemeData.fromContext(context);
    final controller = BlockEditorScope.maybeOf(context)?.controller;
    return StreamBuilder<DocumentChange>(
      stream: controller?.changes.where(
        (change) =>
            change.type != ChangeType.update ||
            change.operations.any(
              (operation) =>
                  isHeadingType(operation.before?.type ?? '') ||
                  isHeadingType(operation.after?.type ?? ''),
            ),
      ),
      builder: (context, _) =>
          _contents(controller, editorTheme, markdownTheme),
    );
  }

  Widget _contents(
    BlockController? controller,
    BlockEditorThemeData editorTheme,
    MarkdownDocumentThemeData markdownTheme,
  ) {
    final entries = <({String id, int level, String title})>[];
    if (controller != null) {
      for (final block in controller.document.flatten()) {
        if (!isHeadingType(block.type)) continue;
        final level = headingLevel(block.type);
        if (level == 0 || level > maxLevel) continue;
        final title = block.delta?.plainText.trim() ?? '';
        if (title.isEmpty) continue;
        entries.add((id: block.id, level: level, title: title));
      }
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: markdownTheme.codeBlockBorder.withValues(alpha: 0.5),
        ),
        borderRadius: BorderRadius.circular(editorTheme.radiusSm),
        color: Color.alphaBlend(
          editorTheme.primary.withValues(alpha: 0.04),
          editorTheme.background,
        ),
      ),
      child: Padding(
        padding: markdownTheme.scaleSurfaceInsets(
          const EdgeInsets.fromLTRB(12, 10, 12, 12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Table of contents',
              style: markdownTheme.paragraphStyle.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: editorTheme.mutedForeground,
                letterSpacing: 0.3,
              ),
            ),
            SizedBox(height: markdownTheme.scaleSurfaceDimension(8)),
            if (entries.isEmpty)
              Text(
                'No headings yet',
                style: markdownTheme.paragraphStyle.copyWith(
                  color: editorTheme.mutedForeground,
                  fontStyle: FontStyle.italic,
                ),
              )
            else
              for (final entry in entries)
                Padding(
                  padding: EdgeInsets.only(
                    left: (entry.level - 1).clamp(0, 3) * 12.0,
                    bottom: 4,
                  ),
                  // No Material ink: host chrome uses flat hover states.
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      // Opaque so the editor-level selection Listener does not
                      // win the hit test over TOC navigation.
                      behavior: HitTestBehavior.opaque,
                      onTap: controller == null
                          ? null
                          : () => _activateTocEntry(controller, entry),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 2,
                          horizontal: 4,
                        ),
                        child: Text(
                          entry.title,
                          style: markdownTheme.paragraphStyle.copyWith(
                            color: editorTheme.primary,
                            fontSize: 14,
                            decoration: TextDecoration.underline,
                            decorationColor: editorTheme.primary.withValues(
                              alpha: 0.35,
                            ),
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
}
