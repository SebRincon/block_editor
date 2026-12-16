library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:block_editor/block_editor.dart';

const List<String> _kBuiltInGroupOrder = [
  'Text',
  'Basic',
  'Headings',
  'Lists',
  'Media',
  'Embeds',
  'Advanced',
  // Spec 081 actions last so default `/` still surfaces insert types first.
  'Actions',
];

/// A floating menu that appears when the user types `/` at the start of an
/// empty block or immediately after a space, listing all block types
/// registered in [BlockRegistry] that declare a [SlashCommandConfig] with
/// a `'/'` trigger.
///
/// Entries are grouped by [BlockPlugin.slashCommandGroup]. Built-in groups
/// appear in the fixed order: Text, Headings, Lists, Media, Embeds, Advanced.
/// External groups appear after, sorted alphabetically. Entries whose group
/// is null appear under "Other".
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
  String _filter = '';
  StreamSubscription<DocumentChange>? _docSub;

  static const double _menuWidth = 280.0;
  static const double _maxMenuHeight = 320.0;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _allEntries = _buildEntries();
    // Apply empty filter so turn-into noise stays hidden until the user types.
    _filter = '';
    _filtered = _allEntries
        .where(
          (e) => !(e.kind == _MenuEntryKind.action && e.actionId == 'turnInto'),
        )
        .toList();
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
  void dispose() {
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
          group: group,
        ),
      );
    }

    entries.sort((a, b) {
      final ai = _groupSortKey(a.group);
      final bi = _groupSortKey(b.group);
      if (ai != bi) return ai.compareTo(bi);
      return a.config.label.compareTo(b.config.label);
    });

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
          icon: const Icon(Icons.delete_outline),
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
          icon: const Icon(Icons.copy_outlined),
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
            icon: const Icon(Icons.transform_outlined),
            onSelected: () {},
          ),
          group: actionsGroup,
        ),
      );
    }
    return actions;
  }

  int _groupSortKey(String group) {
    final i = _kBuiltInGroupOrder.indexOf(group);
    return i >= 0 ? i : _kBuiltInGroupOrder.length;
  }

  void _applyFilter(String query) {
    setState(() {
      _filter = query;
      final lower = query.trim().toLowerCase();
      _filtered = _allEntries.where((e) {
        // Default `/` list: inserts + delete/duplicate only.
        // "Turn into …" flood is reserved for an intentional query
        // (h2, turn, todo, …) so the menu stays Notion-short.
        if (e.kind == _MenuEntryKind.action &&
            e.actionId == 'turnInto' &&
            lower.isEmpty) {
          return false;
        }
        if (lower.isEmpty) return true;
        return _entryMatchesFilter(e, lower);
      }).toList();
      // Prefer starts-with matches so typing `c` lands on Code before Callout.
      if (lower.isNotEmpty) {
        _filtered.sort((a, b) {
          final as = _matchRank(a, lower);
          final bs = _matchRank(b, lower);
          if (as != bs) return as.compareTo(bs);
          final ag = _groupSortKey(a.group);
          final bg = _groupSortKey(b.group);
          if (ag != bg) return ag.compareTo(bg);
          return a.config.label.compareTo(b.config.label);
        });
      }
      _highlighted = 0;
      _syncEntryKeys();
    });
    _ensureHighlightedVisible(
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }

  bool _entryMatchesFilter(_MenuEntry entry, String lower) {
    final label = entry.config.label.toLowerCase();
    final description = entry.config.description?.toLowerCase() ?? '';
    final group = entry.group.toLowerCase();
    if (label.contains(lower) ||
        description.contains(lower) ||
        group.contains(lower)) {
      return true;
    }
    // Match individual alias tokens from description ("h2, heading 2, …").
    for (final token in description.split(RegExp(r'[,/]'))) {
      final t = token.trim();
      if (t.isNotEmpty && (t.contains(lower) || lower.contains(t))) {
        return true;
      }
    }
    return false;
  }

  /// Lower rank = better match (starts-with beats contains).
  int _matchRank(_MenuEntry entry, String lower) {
    final label = entry.config.label.toLowerCase();
    if (label.startsWith(lower)) return 0;
    final description = entry.config.description?.toLowerCase() ?? '';
    for (final token in description.split(RegExp(r'[,/]'))) {
      final t = token.trim();
      if (t.startsWith(lower)) return 1;
    }
    if (label.contains(lower)) return 2;
    if (description.contains(lower)) return 3;
    return 4;
  }

  void _moveHighlight(int delta) {
    if (_filtered.isEmpty) return;
    final next = (_highlighted + delta).clamp(0, _filtered.length - 1);
    if (next == _highlighted) return;
    setState(() => _highlighted = next);
    _ensureHighlightedVisible(
      alignmentPolicy: delta < 0
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  void _jumpHighlight(int index) {
    if (_filtered.isEmpty) return;
    final next = index.clamp(0, _filtered.length - 1);
    if (next == _highlighted) return;
    final previous = _highlighted;
    setState(() => _highlighted = next);
    _ensureHighlightedVisible(
      alignmentPolicy: next < previous
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  void _ensureHighlightedVisible({
    required ScrollPositionAlignmentPolicy alignmentPolicy,
  }) {
    if (_highlighted < 0 || _highlighted >= _entryKeys.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final context = _entryKeys[_highlighted].currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        alignmentPolicy: alignmentPolicy,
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
    widget.controller.runBatch(() => _execute(entry));
    _dismiss();
  }

  void _execute(_MenuEntry entry) {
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

  Offset _computePosition(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;

    if (widget.anchorKey != null) {
      final box =
          widget.anchorKey!.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final global = box.localToGlobal(Offset.zero);
        final rawX = global.dx.clamp(8.0, screenSize.width - _menuWidth - 8.0);
        final spaceBelow =
            screenSize.height - (global.dy + box.size.height) - 8.0;
        final y = spaceBelow >= _maxMenuHeight
            ? global.dy + box.size.height + 4.0
            : (global.dy - _maxMenuHeight - 4.0).clamp(
                8.0,
                screenSize.height - _maxMenuHeight - 8.0,
              );
        return Offset(rawX, y);
      }
    }

    final editorBox =
        widget.editorKey.currentContext?.findRenderObject() as RenderBox?;
    if (editorBox != null && editorBox.hasSize) {
      final global = editorBox.localToGlobal(Offset.zero);
      return Offset(
        (global.dx + 16.0).clamp(8.0, screenSize.width - _menuWidth - 8.0),
        (global.dy + editorBox.size.height / 2).clamp(
          8.0,
          screenSize.height - _maxMenuHeight - 8.0,
        ),
      );
    }

    return Offset(
      (screenSize.width - _menuWidth) / 2,
      screenSize.height / 2 - _maxMenuHeight / 2,
    );
  }

  @override
  Widget build(BuildContext context) {
    final position = _computePosition(context);
    final editorTheme = BlockEditorThemeData.fromContext(context);

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: _dismiss,
            behavior: HitTestBehavior.opaque,
            child: const ColoredBox(color: Colors.transparent),
          ),
        ),
        Positioned(
          left: position.dx,
          top: position.dy,
          width: _menuWidth,
          // No Focus steal — editor keeps the caret and key stream.
          // Host popup surface (same as the app's menus).
          child: BlockEditorPopupSurface(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _maxMenuHeight),
              child: _filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('No results', style: editorTheme.mutedStyle),
                    )
                  : _buildList(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildList() {
    final rows = <Widget>[];
    String? lastGroup;
    var entryIndex = 0;

    for (final entry in _filtered) {
      if (entry.group != lastGroup) {
        rows.add(_GroupHeader(label: entry.group));
        lastGroup = entry.group;
      }
      final i = entryIndex;
      rows.add(
        _EntryRow(
          key: _entryKeys[i],
          showDescription: widget.allowedBlockTypes == null,
          entry: entry,
          isHighlighted: i == _highlighted,
          onTap: () => _confirm(entry),
          onHover: () => setState(() => _highlighted = i),
        ),
      );
      entryIndex++;
    }

    return Scrollbar(
      controller: _scrollController,
      thumbVisibility: _filtered.length > 5,
      child: ListView(
        controller: _scrollController,
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: rows,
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
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Text(
        label.toUpperCase(),
        style: editorTheme.xSmallStyle.copyWith(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    super.key,
    required this.entry,
    required this.isHighlighted,
    required this.showDescription,
    required this.onTap,
    required this.onHover,
  });

  final _MenuEntry entry;
  final bool isHighlighted;
  final bool showDescription;
  final VoidCallback onTap;
  final VoidCallback onHover;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);

    return MouseRegion(
      onEnter: (_) => onHover(),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(editorTheme.radiusSm),
            // Soft primary wash (command-palette language), not opaque accent.
            color: isHighlighted
                ? editorTheme.primary.withValues(alpha: 0.14)
                : Colors.transparent,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(width: 24, height: 24, child: entry.config.icon),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.config.label, style: editorTheme.smallStyle),
                    if (showDescription && entry.config.description != null)
                      Text(
                        entry.config.description!,
                        style: editorTheme.xSmallStyle,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
