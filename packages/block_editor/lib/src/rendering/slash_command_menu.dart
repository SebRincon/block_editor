library;

import 'reference_editor.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:block_editor/block_editor.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show LucideIcons;

const _basicOrder = [
  BlockTypes.paragraph,
  BlockTypes.todo,
  BlockTypes.heading1,
  BlockTypes.heading2,
  BlockTypes.heading3,
  BlockTypes.table,
  BlockTypes.bulletList,
  BlockTypes.numberedList,
  BlockTypes.toggle,
  BlockTypes.quote,
  BlockTypes.divider,
  BlockTypes.code,
  BlockTypes.callout,
  BlockTypes.link,
];

const _groupOrder = [
  'Basic blocks',
  'More headings',
  'Media',
  'Embeds',
  'Advanced',
];

String _section(String type, String group) {
  if (_basicOrder.contains(type)) return 'Basic blocks';
  if (const [
    BlockTypes.heading4,
    BlockTypes.heading5,
    BlockTypes.heading6,
  ].contains(type)) {
    return 'More headings';
  }
  return group == 'Basic' ? 'Basic blocks' : group;
}

const _syntax = {
  BlockTypes.todo: '- [ ]',
  BlockTypes.heading1: '#',
  BlockTypes.heading2: '##',
  BlockTypes.heading3: '###',
  BlockTypes.heading4: '####',
  BlockTypes.heading5: '#####',
  BlockTypes.heading6: '######',
  BlockTypes.bulletList: '-',
  BlockTypes.numberedList: '1.',
  BlockTypes.quote: '>',
  BlockTypes.divider: '---',
  BlockTypes.code: '```',
  BlockTypes.math: r'$$',
};

/// Shared by insert and conversion menus.
const blockCommandIcons = {
  ...referenceIcons,
  BlockTypes.paragraph: LucideIcons.type,
  BlockTypes.todo: LucideIcons.listTodo,
  BlockTypes.heading1: LucideIcons.heading1,
  BlockTypes.heading2: LucideIcons.heading2,
  BlockTypes.heading3: LucideIcons.heading3,
  BlockTypes.heading4: LucideIcons.heading4,
  BlockTypes.heading5: LucideIcons.heading5,
  BlockTypes.heading6: LucideIcons.heading6,
  BlockTypes.table: LucideIcons.table,
  BlockTypes.bulletList: LucideIcons.list,
  BlockTypes.numberedList: LucideIcons.listOrdered,
  BlockTypes.toggle: LucideIcons.chevronRight,
  BlockTypes.quote: LucideIcons.quote,
  BlockTypes.divider: LucideIcons.minus,
  BlockTypes.code: LucideIcons.code,
  BlockTypes.callout: LucideIcons.info,
  BlockTypes.toc: LucideIcons.tableOfContents,
  BlockTypes.rawMarkdown: LucideIcons.fileCode,
  BlockTypes.math: LucideIcons.sigma,
  BlockTypes.mermaid: LucideIcons.workflow,
};

/// A floating menu that appears when the user types `/` at the start of an
/// empty block or immediately after a space, listing all block types
/// registered in [BlockRegistry] that declare a [SlashCommandConfig] with
/// a `'/'` trigger.
///
/// Common blocks come first. Plugins keep their configured groups and
/// descriptions are searchable without adding a second line to each row.
///
/// The menu does **not** steal keyboard focus from the editor. Focus stays on
/// [editorFocusNode] so Flutter's key-up/key-down pairing stays consistent
/// (stealing focus mid-`/` was desyncing HardwareKeyboard and breaking
/// subsequent typing). The host routes navigation keys through
/// [SlashCommandMenuState.handleKey]; filter text is derived from the
/// document after `/`.
///
/// On confirmation the menu strips the `/` character and any filter text from
/// the triggering block, then either transforms the current block to the
/// selected type (when the block is otherwise empty) or inserts a new block
/// of that type immediately below (when the block has other content). The
/// plugin's own [SlashCommandConfig.onSelected] callback is then called.
class SlashCommandMenu extends StatefulWidget {
  /// Keep the list and its follow-up editors anchored to the same edge.
  static const double preferredWidth = 312;

  /// Creates a [SlashCommandMenu].
  const SlashCommandMenu({
    super.key,
    required this.controller,
    required this.ops,
    required this.anchorKey,
    required this.editorKey,
    required this.editorFocusNode,
    required this.triggerBlockId,
    required this.triggerOffset,
    required this.onDismiss,
    this.allowedBlockTypes,
    this.triggerRect,
    this.editorScrollController,
  });

  /// The controller used to read document state and perform block operations.
  final BlockController controller;

  /// The editing operations delegate.
  final EditorEditingOperations ops;

  /// The [GlobalKey] of the block widget that triggered the menu.
  final GlobalKey? anchorKey;

  /// The [GlobalKey] of the [BlockEditorWidget] for fallback positioning.
  final GlobalKey editorKey;

  /// The [FocusNode] of [BlockEditorWidget] — remains primary focus.
  final FocusNode editorFocusNode;

  /// The id of the block in which `/` was typed.
  final String triggerBlockId;

  /// The character offset immediately after the `/` character was inserted.
  final int triggerOffset;

  /// Called when the menu should be hidden without performing any insertion.
  final VoidCallback onDismiss;

  /// Global bounds of the typed slash, measured after the editor lays out.
  final Rect? Function()? triggerRect;

  /// Tracks movement of the document while the menu is open.
  final ScrollController? editorScrollController;

  /// A host can limit the palette to safe block insertions.
  final Set<String>? allowedBlockTypes;

  @override
  State<SlashCommandMenu> createState() => SlashCommandMenuState();
}

/// Public state so the editor shell can route keys without the menu taking focus.
class SlashCommandMenuState extends State<SlashCommandMenu> {
  late final ScrollController _scrollController;
  late List<_MenuEntry> _allEntries;
  late List<_MenuEntry> _filtered;
  late List<GlobalKey> _entryKeys;
  int _highlighted = 0;
  _MenuEntry? _pendingReference;
  String _filter = '';
  StreamSubscription<DocumentChange>? _docSub;

  static const double _maxMenuHeight = 412.0;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    widget.editorScrollController?.addListener(_measureAfterLayout);
    _allEntries = _buildEntries();
    _filtered = _matches('');
    _syncEntryKeys();
    _docSub = widget.controller.changes.listen((_) {
      if (!mounted) return;
      syncFilterFromDocument();
    });
    // Keep caret in the editor — never steal focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!widget.editorFocusNode.hasFocus) {
        widget.editorFocusNode.requestFocus();
      }
      syncFilterFromDocument();
    });
  }

  @override
  void didUpdateWidget(SlashCommandMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editorScrollController != widget.editorScrollController) {
      oldWidget.editorScrollController?.removeListener(_measureAfterLayout);
      widget.editorScrollController?.addListener(_measureAfterLayout);
    }
  }

  @override
  void dispose() {
    widget.editorScrollController?.removeListener(_measureAfterLayout);
    _docSub?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _syncEntryKeys() {
    _entryKeys = List.generate(_filtered.length, (_) => GlobalKey());
  }

  void _dismiss() {
    widget.onDismiss();
    // Focus should already be on the editor; re-assert without thrashing.
    if (!widget.editorFocusNode.hasFocus) {
      widget.editorFocusNode.requestFocus();
    }
  }

  /// Whether the trigger `/` is still present in the document.
  bool get slashStillPresent {
    final node = widget.controller.document.findById(widget.triggerBlockId);
    if (node == null) return false;
    final text = node.delta?.plainText ?? '';
    final slashPos = widget.triggerOffset - 1;
    if (slashPos < 0 || slashPos >= text.length) return false;
    return text[slashPos] == '/';
  }

  /// Rebuild filter text from characters after `/` in the trigger block.
  void syncFilterFromDocument() {
    if (!slashStillPresent) {
      _dismiss();
      return;
    }
    final node = widget.controller.document.findById(widget.triggerBlockId);
    final text = node?.delta?.plainText ?? '';
    final slashPos = widget.triggerOffset - 1;
    final next = text.substring(slashPos + 1, _filterEnd(text));
    if (_pendingReference != null && next != _filter) {
      _dismiss();
      return;
    }
    if (next == _filter) return;
    _applyFilter(next);
  }

  /// Handle navigation / confirm / escape. When [mutateDocument] is true
  /// (standalone tests), typing and backspace also edit the document.
  /// When false (live editor), only overlay keys are handled — text edits
  /// flow through the editor, then [syncFilterFromDocument].
  KeyEventResult handleKey(KeyEvent event, {bool mutateDocument = false}) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_pendingReference != null) {
      if (event.logicalKey == LogicalKeyboardKey.escape) _dismiss();
      return KeyEventResult.handled;
    }
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      _moveHighlight(5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      _moveHighlight(-5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _jumpHighlight(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _jumpHighlight(_filtered.length - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      if (_filtered.isNotEmpty) {
        _confirm(_filtered[_highlighted]);
      }
      return KeyEventResult.handled;
    }

    if (!mutateDocument) {
      // Live editor: leave text keys to the document path.
      return KeyEventResult.ignored;
    }

    // Standalone / test path — mutate document + filter (legacy behavior).
    if (key == LogicalKeyboardKey.backspace) {
      if (_filter.isEmpty) {
        _dismiss();
      } else {
        widget.ops.backspace();
        _applyFilter(_filter.substring(0, _filter.length - 1));
      }
      return KeyEventResult.handled;
    }
    if (event.character != null) {
      final char = event.character!;
      final code = char.codeUnitAt(0);
      if (code >= 32 && code != 127) {
        widget.ops.insertCharacter(char);
        _applyFilter(_filter + char);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  List<_MenuEntry> _buildEntries() {
    final entries = <_MenuEntry>[];
    final seen = <String>{};

    // Spec 081: slash actions (delete / duplicate / turn into).
    final allowed = widget.allowedBlockTypes;
    if (allowed == null) entries.addAll(_buildActionEntries());

    for (final plugin in BlockRegistry.instance.plugins) {
      final config = plugin.slashCommandItem();
      if (config == null || config.trigger != '/') continue;
      if (allowed != null && !allowed.contains(plugin.blockType)) continue;
      if (seen.contains(plugin.blockType)) continue;
      seen.add(plugin.blockType);
      final group = plugin.slashCommandGroup() ?? config.group ?? 'Other';
      entries.add(
        _MenuEntry(
          kind: _MenuEntryKind.insert,
          blockType: plugin.blockType,
          config: config,
          group: _section(plugin.blockType, group),
        ),
      );
    }

    entries.sort(_compareEntries);
    return entries;
  }

  List<_MenuEntry> _buildActionEntries() {
    const actionsGroup = 'Actions';
    final actions = <_MenuEntry>[
      _MenuEntry(
        kind: _MenuEntryKind.action,
        actionId: 'delete',
        config: SlashCommandConfig(
          label: 'Delete block',
          group: actionsGroup,
          description: 'delete, del, remove',
          icon: const Icon(LucideIcons.trash2),
          onSelected: () {},
        ),
        group: actionsGroup,
      ),
      _MenuEntry(
        kind: _MenuEntryKind.action,
        actionId: 'duplicate',
        config: SlashCommandConfig(
          label: 'Duplicate block',
          group: actionsGroup,
          description: 'duplicate, dup, copy block',
          icon: const Icon(LucideIcons.copy),
          onSelected: () {},
        ),
        group: actionsGroup,
      ),
    ];
    for (final target in kTurnIntoTargets) {
      actions.add(
        _MenuEntry(
          kind: _MenuEntryKind.action,
          actionId: 'turnInto',
          turnIntoType: target.type,
          config: SlashCommandConfig(
            label: 'Turn into ${target.label}',
            group: actionsGroup,
            description: 'turn into, turn, ${target.aliases}',
            icon: const Icon(LucideIcons.arrowRightLeft),
            onSelected: () {},
          ),
          group: actionsGroup,
        ),
      );
    }
    return actions;
  }

  // Preserve registry groups for extensions. Put destructive actions last.
  int _compareEntries(_MenuEntry a, _MenuEntry b) {
    int groupIndex(String group) {
      final i = _groupOrder.indexOf(group);
      return i == -1 ? _groupOrder.length : i;
    }

    if (a.kind != b.kind) return a.kind == _MenuEntryKind.insert ? -1 : 1;
    if (a.group != b.group) {
      final byGroup = groupIndex(a.group).compareTo(groupIndex(b.group));
      return byGroup != 0 ? byGroup : a.group.compareTo(b.group);
    }
    if (a.actionId != b.actionId) {
      if (a.actionId == 'delete') return 1;
      if (b.actionId == 'delete') return -1;
    }
    int order(_MenuEntry entry) {
      final i = _basicOrder.indexOf(
        entry.blockType ?? entry.turnIntoType ?? '',
      );
      return i < 0 ? _basicOrder.length : i;
    }

    final byType = order(a).compareTo(order(b));
    return byType != 0 ? byType : a.config.label.compareTo(b.config.label);
  }

  List<_MenuEntry> _matches(String query) {
    final lower = query.trim().toLowerCase();
    if (lower.isEmpty) {
      return _allEntries
          .where((entry) => entry.actionId != 'turnInto')
          .toList();
    }
    // Keep block insertions together, ahead of conversions and other actions.
    final scores = <_MenuEntry, int>{};
    for (final entry in _allEntries) {
      final score = entry.matchRank(lower);
      if (score != null) scores[entry] = score;
    }
    return scores.keys.toList()..sort((a, b) {
      if (a.kind != b.kind) return a.kind == _MenuEntryKind.insert ? -1 : 1;
      final rank = scores[a]!.compareTo(scores[b]!);
      return rank != 0 ? rank : _compareEntries(a, b);
    });
  }

  void _applyFilter(String query) {
    setState(() {
      _filter = query;
      _filtered = _matches(query);
      _highlighted = 0;
      _syncEntryKeys();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _moveHighlight(int delta) => _jumpHighlight(_highlighted + delta);

  void _jumpHighlight(int index) {
    if (_filtered.isEmpty) return;
    final next = index.clamp(0, _filtered.length - 1);
    final previous = _highlighted;
    setState(() => _highlighted = next);
    // A filter edit can replace every row in this same frame. Only reveal
    // the original target if it is still mounted and selected.
    final target = _entryKeys[next];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients || _highlighted != next) {
        return;
      }
      final row = target.currentContext?.findRenderObject();
      if (row == null) return;
      if (next == 0) {
        _scrollController.jumpTo(0);
        return;
      }
      _scrollController.position.ensureVisible(
        row,
        alignmentPolicy: next < previous
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  int _filterEnd(String text) {
    final selection = widget.controller.selection;
    if (selection is CollapsedSelection &&
        selection.point.blockId == widget.triggerBlockId &&
        selection.point.offset >= widget.triggerOffset) {
      return selection.point.offset.clamp(0, text.length);
    }
    return text.length;
  }

  void _confirm(_MenuEntry entry) {
    if (BlockReference.names.containsKey(entry.blockType) &&
        widget.allowedBlockTypes == null) {
      setState(() => _pendingReference = entry);
      return;
    }
    _commit(entry);
  }

  void _commit(_MenuEntry entry, [BlockReference? reference]) {
    if (!slashStillPresent) {
      _dismiss();
      return;
    }
    widget.controller.runBatch(() => _execute(entry, reference));
    _dismiss();
  }

  void _execute(_MenuEntry entry, BlockReference? reference) {
    final blockId = widget.triggerBlockId;
    final node = widget.controller.document.findById(blockId);
    if (node == null) return;

    // Strip `/` + filter text from the triggering block first.
    final fullText = node.delta?.plainText ?? '';
    final slashPos = widget.triggerOffset - 1;
    final removeStart = slashPos < 0 ? 0 : slashPos;

    if (removeStart < fullText.length && fullText[removeStart] == '/') {
      final delta = node.delta!;
      final trimmed = delta
          .slice(0, removeStart)
          .concat(delta.slice(_filterEnd(fullText), fullText.length));
      widget.controller.updateDelta(blockId, trimmed);
    }

    if (entry.kind == _MenuEntryKind.action) {
      _executeAction(entry, fallbackBlockId: blockId);
      entry.config.onSelected();
      return;
    }

    final updatedNode = widget.controller.document.findById(blockId);
    final isEmpty =
        node.children.isEmpty &&
        (updatedNode?.delta == null || updatedNode!.delta!.plainText.isEmpty);
    final insertType = entry.blockType!;
    String focusBlockId = blockId;

    if (reference != null) {
      final card = reference.toNode(id: isEmpty ? blockId : null);
      if (isEmpty) {
        widget.controller.update(blockId, card);
      } else {
        widget.controller.insertSibling(blockId, card);
      }
      // Reference blocks have no text cursor. Continue in a real paragraph.
      final next = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.empty(),
      );
      widget.controller.insertSibling(card.id, next);
      widget.controller.collapseSelection(next.id, 0);
      entry.config.onSelected();
      return;
    }

    if (isEmpty) {
      // Structural / non-text-like targets cannot use transformType (canTurnInto
      // rejects them — e.g. /divider was a silent no-op).
      if (_usesStructuralSlashInsert(insertType)) {
        widget.controller.update(
          blockId,
          _newNodeForSlashCommand(blockType: insertType, id: blockId),
        );
        if (insertType == BlockTypes.divider) {
          // Divider has no caret — open a fresh paragraph below for typing.
          final para = BlockNode(
            type: BlockTypes.paragraph,
            delta: TextDelta.empty(),
          );
          widget.controller.insertSibling(blockId, para);
          focusBlockId = para.id;
        }
      } else {
        widget.controller.transformType(blockId, insertType);
      }
      widget.controller.collapseSelection(focusBlockId, 0);
    } else {
      final newNode = _newNodeForSlashCommand(blockType: insertType);
      widget.controller.insertSibling(blockId, newNode);
      focusBlockId = newNode.id;
      if (insertType == BlockTypes.divider) {
        final para = BlockNode(
          type: BlockTypes.paragraph,
          delta: TextDelta.empty(),
        );
        widget.controller.insertSibling(newNode.id, para);
        focusBlockId = para.id;
      }
      widget.controller.collapseSelection(focusBlockId, 0);
    }

    // Embeds (code fence, table, …) need their own input focus, not just
    // model selection — otherwise `/code` inserts a mute box.
    final controller = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (controller.document.findById(focusBlockId) != null) {
        controller.requestBlockFocus(focusBlockId);
      }
    });

    entry.config.onSelected();
  }

  /// Types that must be inserted as whole nodes (not content-preserving
  /// transformType) because they are not text-like or need default attrs.
  bool _usesStructuralSlashInsert(String type) {
    return type == BlockTypes.table ||
        type == BlockTypes.divider ||
        type == BlockTypes.image ||
        type == BlockTypes.video ||
        type == BlockTypes.youtube ||
        type == BlockTypes.file ||
        type == BlockTypes.math ||
        type == BlockTypes.mermaid ||
        type == BlockTypes.rawMarkdown ||
        type == BlockTypes.toc;
  }

  void _executeAction(_MenuEntry entry, {required String fallbackBlockId}) {
    // Ensure selection targets the trigger block when collapsed elsewhere.
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection && sel is! CollapsedSelection) {
      widget.controller.collapseSelection(fallbackBlockId, 0);
    } else if (sel is CollapsedSelection &&
        sel.point.blockId != fallbackBlockId &&
        widget.controller.selectedBlockIds.isEmpty) {
      final node = widget.controller.document.findById(fallbackBlockId);
      final end = node?.delta?.plainText.length ?? 0;
      widget.controller.collapseSelection(fallbackBlockId, end);
    }

    switch (entry.actionId) {
      case 'delete':
        widget.ops.deleteFocusedOrSelectedBlocks();
      case 'duplicate':
        widget.ops.duplicateFocusedOrSelectedBlocks();
      case 'turnInto':
        final type = entry.turnIntoType;
        if (type != null) widget.ops.turnInto(type);
      default:
        break;
    }
  }

  ({Rect bounds, Rect anchor})? _position;
  bool _pendingMeasurement = false;

  void _measureAfterLayout() {
    if (_pendingMeasurement) return;
    _pendingMeasurement = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingMeasurement = false;
      if (!mounted) return;
      final overlay = context.findRenderObject() as RenderBox?;
      if (overlay == null || !overlay.hasSize) return;
      final origin = overlay.localToGlobal(Offset.zero);
      final available = origin & overlay.size;
      Rect? globalBounds(GlobalKey? key) {
        final box = key?.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return null;
        return box.localToGlobal(Offset.zero) & box.size;
      }

      final pane = available.intersect(
        globalBounds(widget.editorKey) ?? available,
      );
      if (pane.isEmpty) return;
      final bounds = pane.deflate(math.min(6.0, pane.shortestSide / 4));
      final trigger =
          widget.triggerRect?.call() ?? globalBounds(widget.anchorKey);
      if (widget.triggerRect != null &&
          (trigger == null || !pane.overlaps(trigger))) {
        widget.onDismiss();
        return;
      }
      final anchor = trigger ?? Rect.fromLTWH(bounds.left, bounds.top, 0, 0);
      final next = (
        bounds: bounds.shift(-origin),
        anchor: anchor.shift(-origin),
      );
      if (_position != next) setState(() => _position = next);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _measureAfterLayout();
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: _dismiss,
                behavior: HitTestBehavior.opaque,
                child: const ColoredBox(color: Colors.transparent),
              ),
            ),
            if (_position case final position?)
              _buildPopup(
                context,
                position.bounds,
                position.anchor,
                constraints.maxHeight,
              ),
          ],
        );
      },
    );
  }

  Widget _buildPopup(
    BuildContext context,
    Rect bounds,
    Rect anchor,
    double overlayHeight,
  ) {
    const gap = 6.0;
    final pending = _pendingReference;
    final width = math.min(SlashCommandMenu.preferredWidth, bounds.width);
    final left = anchor.left.clamp(
      bounds.left,
      math.max(bounds.left, bounds.right - width),
    );
    final below = bounds.bottom - anchor.bottom - gap;
    final above = anchor.top - gap - bounds.top;
    final opensBelow = below >= _maxMenuHeight || below >= above;
    final height = math.min(
      _maxMenuHeight,
      math.max(0.0, opensBelow ? below : above),
    );
    // Pin the near edge, so shrinking results stay attached above the line too.
    return Positioned(
      left: left.toDouble(),
      width: width,
      top: opensBelow ? anchor.bottom + gap : null,
      bottom: opensBelow ? null : (overlayHeight - anchor.top + gap),
      child: BlockEditorPopupSurface(
        elevated: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height),
          child: pending != null
              ? ReferenceEditor(
                  type: pending.blockType!,
                  actions: BlockEditorScope.maybeOf(context)?.referenceActions,
                  onCancel: _dismiss,
                  onAccept: (value) => _commit(pending, value),
                )
              : _filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Text(
                    'No results',
                    style: BlockEditorThemeData.fromContext(context).mutedStyle,
                  ),
                )
              : _buildList(width),
        ),
      ),
    );
  }

  Widget _buildList(double width) {
    final rows = <Widget>[];
    final searching = _filter.trim().isNotEmpty;
    final theme = BlockEditorThemeData.fromContext(context);
    final showHints =
        widget.allowedBlockTypes == null &&
        width >= 64 + MediaQuery.textScalerOf(context).scale(160);
    String? lastGroup;
    for (final (i, entry) in _filtered.indexed) {
      final group = searching && entry.kind == _MenuEntryKind.insert
          ? 'Blocks'
          : entry.group;
      if (group != lastGroup) {
        rows.add(_GroupHeader(label: group, divider: lastGroup != null));
        lastGroup = group;
      }
      rows.add(
        _EntryRow(
          key: _entryKeys[i],
          entry: entry,
          hint: showHints ? _syntax[entry.blockType] : null,
          isHighlighted: i == _highlighted,
          onTap: () => _confirm(entry),
          onHover: () {
            if (i != _highlighted) setState(() => _highlighted = i);
          },
        ),
      );
    }

    // The small palette needs all destinations mounted for Home/End and
    // large jumps. A lazy list has no RenderObject for a distant target.
    return RawScrollbar(
      controller: _scrollController,
      thumbVisibility: true,
      thumbColor: theme.popoverForeground.withValues(alpha: .2),
      thickness: 3,
      radius: const Radius.circular(3),
      mainAxisMargin: 7,
      crossAxisMargin: 2,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        // Keep the active row clear of both rounded edges, even after End.
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: SingleChildScrollView(
            controller: _scrollController,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
      ),
    );
  }
}

BlockNode _newNodeForSlashCommand({required String blockType, String? id}) {
  if (blockType == BlockTypes.table) {
    return BlockNode(
      id: id,
      type: blockType,
      attributes: {
        'headers': const ['Column 1', 'Column 2'],
        'rows': const [
          ['', ''],
          ['', ''],
        ],
      },
    );
  }
  if (blockType == BlockTypes.code) {
    return BlockNode(
      id: id,
      type: blockType,
      attributes: const {'language': 'plaintext'},
      delta: TextDelta.empty(),
    );
  }
  if (blockType == BlockTypes.divider) {
    return BlockNode(id: id, type: blockType);
  }
  if (blockType == BlockTypes.todo) {
    return BlockNode(
      id: id,
      type: blockType,
      attributes: const {'checked': false},
      delta: TextDelta.empty(),
    );
  }
  // Text-like blocks keep an empty delta so the caret can land.
  if (blockType == BlockTypes.paragraph ||
      blockType.startsWith('heading') ||
      blockType == BlockTypes.bulletList ||
      blockType == BlockTypes.numberedList ||
      blockType == BlockTypes.quote ||
      blockType == BlockTypes.callout ||
      blockType == BlockTypes.toggle) {
    return BlockNode(
      id: id,
      type: blockType,
      delta: TextDelta.empty(),
      attributes: blockType == BlockTypes.callout
          ? const {'variant': 'info'}
          : blockType == BlockTypes.toggle
          ? const {'body': ''}
          : const {},
    );
  }
  return BlockNode(id: id, type: blockType);
}

enum _MenuEntryKind { insert, action }

class _MenuEntry {
  const _MenuEntry({
    required this.kind,
    required this.config,
    required this.group,
    this.blockType,
    this.actionId,
    this.turnIntoType,
  });

  final _MenuEntryKind kind;
  final String? blockType;
  final String? actionId;
  final String? turnIntoType;
  final SlashCommandConfig config;
  final String group;

  String get label => switch (blockType) {
    BlockTypes.bulletList => 'Bulleted list',
    BlockTypes.numberedList => 'Numbered list',
    _ => config.label,
  };

  int? matchRank(String query) {
    final name = label.toLowerCase();
    final aliases = [
      ?blockType?.toLowerCase(),
      if (blockType == BlockTypes.paragraph) 'plain',
      if (label != config.label) config.label.toLowerCase(),
      if (blockType == BlockTypes.todo) 'to do',
      ?_syntax[blockType],
      ...?config.description
          ?.toLowerCase()
          .split(RegExp(r'[,/]'))
          .map((s) => s.trim()),
    ];
    if (name == query || aliases.contains(query)) return 0;
    if (name.startsWith(query)) return 1;
    if (aliases.any((s) => s.startsWith(query))) return 2;
    if (name.contains(query)) return 3;
    if (aliases.any((s) => s.contains(query))) return 4;
    if (group.toLowerCase().contains(query)) return 5;
    return null;
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.label, required this.divider});
  final String label;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final theme = BlockEditorThemeData.fromContext(context);
    return Container(
      margin: EdgeInsets.only(top: divider ? 5 : 0),
      decoration: divider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: theme.border)),
            )
          : null,
      padding: EdgeInsets.fromLTRB(15, divider ? 11 : 6, 12, 6),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.xSmallStyle.copyWith(
          fontSize: 12,
          height: 1.35,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    super.key,
    required this.entry,
    required this.hint,
    required this.isHighlighted,
    required this.onTap,
    required this.onHover,
  });

  final _MenuEntry entry;
  final String? hint;
  final bool isHighlighted;
  final VoidCallback onTap;
  final VoidCallback onHover;

  @override
  Widget build(BuildContext context) {
    final theme = BlockEditorThemeData.fromContext(context);
    final foreground = theme.popoverForeground;
    final icon = blockCommandIcons[entry.blockType];
    final title = theme.smallStyle.copyWith(
      color: foreground,
      fontSize: 14,
      height: 1.35,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
    );
    return Semantics(
      button: true,
      selected: isHighlighted,
      child: MouseRegion(
        // Enter events can come from scrolling the list below a stationary
        // mouse. Only actual pointer motion should take over from the keyboard.
        onHover: (_) => onHover(),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(theme.radiusSm),
              color: isHighlighted ? foreground.withValues(alpha: .085) : null,
            ),
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              children: [
                IconTheme(
                  data: IconThemeData(
                    size: 17,
                    color: Color.lerp(foreground, theme.popover, .22),
                  ),
                  child: SizedBox.square(
                    dimension: 18,
                    child: Center(
                      child: icon != null ? Icon(icon) : entry.config.icon,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: title,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    hint!,
                    style: theme.monoStyle.copyWith(
                      fontSize: 12,
                      height: 1.25,
                      color: theme.mutedForeground,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
