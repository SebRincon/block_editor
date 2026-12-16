library;

import 'package:characters/characters.dart';

import 'package:block_editor/block_editor.dart';

/// Performs all character-level editing operations on a [BlockController].
///
/// [EditorEditingOperations] is a pure-Dart helper with no Flutter dependency.
/// [BlockEditorWidget] holds one instance and delegates all keyboard editing
/// events to it. Every method is independently testable without a widget tree.
///
/// All operations manipulate [TextDelta.ops] directly, preserving inline
/// formatting across every insertion, deletion, and block split.
///
/// When a formatting shortcut such as [applyBold] is invoked with no active
/// [ExpandedSelection], the attribute is stored as a pending attribute.
/// The next call to [insertCharacter] applies all pending attributes to the
/// inserted character and clears them.
class EditorEditingOperations {
  /// Creates an [EditorEditingOperations] bound to [controller].
  EditorEditingOperations(this.controller);

  /// The controller whose document and selection are mutated.
  final BlockController controller;

  InlineAttributes _pending = const InlineAttributes();

  /// Pastes [text] at the current selection as a single undoable unit.
  ///
  /// Multi-line or structural Markdown (headings, lists, fences, …) is
  /// decoded via [BlockMarkdownCodec] and inserted as real blocks — so
  /// copying an H3 does not re-insert literal `###` markers into the text.
  /// Plain single-line text is inserted as one delta update (not char-by-char)
  /// so Cmd/Ctrl+Z undoes the whole paste.
  void pasteText(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (normalized.isEmpty) return;
    controller.runBatch(() {
      final sel = controller.selection;
      if (sel is ExpandedSelection) {
        _deleteSelectedRange(sel);
      }
      if (controller.selection is! CollapsedSelection) return;

      final decoded = BlockMarkdownCodec.decode(normalized);
      if (_shouldPasteAsBlocks(normalized, decoded)) {
        _pasteBlocks(
          decoded.blocks.map(_freshPastedBlock).toList(growable: false),
        );
        return;
      }
      _pastePlainText(normalized);
    });
  }

  bool _shouldPasteAsBlocks(String text, BlockDocument decoded) {
    if (decoded.blocks.isEmpty) return false;
    if (decoded.blocks.length > 1) return true;
    final only = decoded.blocks.single;
    if (only.type != BlockTypes.paragraph) return true;
    // Multi-line plain markdown becomes multiple paragraphs / structure.
    if (text.contains('\n')) return true;
    return false;
  }

  BlockNode _freshPastedBlock(BlockNode source) {
    final cleaned = Map<String, dynamic>.of(source.attributes)
      ..removeWhere(
        (key, _) =>
            key.startsWith('source') ||
            key == 'number' ||
            key == BlockMarkdownCodec.sourceStartLineAttribute ||
            key == BlockMarkdownCodec.sourceEndLineAttribute ||
            key == BlockMarkdownCodec.sourceStartOffsetAttribute ||
            key == BlockMarkdownCodec.sourceEndOffsetAttribute ||
            key == BlockMarkdownCodec.sourceMarkdownAttribute ||
            key == BlockMarkdownCodec.sourceFingerprintAttribute,
      );
    // Always allocate a new id so we never collide with existing blocks.
    return BlockNode(
      type: source.type,
      attributes: cleaned,
      delta: source.delta,
      children: source.children.map(_freshPastedBlock).toList(growable: false),
    );
  }

  void _pasteBlocks(List<BlockNode> blocks) {
    if (blocks.isEmpty) return;
    final sel = controller.selection;
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;

    final delta = node.delta ?? TextDelta.empty();
    final length = delta.plainText.length;
    final before = delta.slice(0, offset);
    final after = delta.slice(offset, length);
    // Empty host blocks (paragraph or empty structural) can be replaced by
    // the first pasted block so we never leave a blank sibling behind.
    final atEmptyHost =
        node.type == BlockTypes.paragraph &&
        node.children.isEmpty &&
        delta.isEmpty;

    if (atEmptyHost) {
      final first = blocks.first;
      controller.update(
        blockId,
        BlockNode(
          id: blockId,
          type: first.type,
          attributes: first.attributes,
          delta: first.delta,
          children: first.children,
        ),
      );
      var prevId = blockId;
      for (var i = 1; i < blocks.length; i++) {
        controller.insertSibling(prevId, blocks[i]);
        prevId = blocks[i].id;
      }
      final last = blocks.last;
      final end = last.delta?.plainText.length ?? 0;
      controller.collapseSelection(blocks.length == 1 ? blockId : last.id, end);
      return;
    }

    // Keep text before the caret in the current block; append the rest after
    // the pasted sequence as a trailing paragraph when needed.
    if (_joinable(node)) controller.updateDelta(blockId, before);
    var prevId = blockId;
    for (final block in blocks) {
      controller.insertSibling(prevId, block);
      prevId = block.id;
    }
    if (_joinable(node) && after.isNotEmpty) {
      final trailing = BlockNode(type: BlockTypes.paragraph, delta: after);
      controller.insertSibling(prevId, trailing);
    }
    final lastPasted = blocks.last;
    final end = lastPasted.delta?.plainText.length ?? 0;
    controller.collapseSelection(lastPasted.id, end);
  }

  void _pastePlainText(String text) {
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) insertNewline();
      final line = lines[i];
      if (line.isEmpty) continue;
      _insertString(line);
    }
  }

  /// Inserts [text] at the caret in one delta mutation (no mid-string
  /// markdown shortcuts — paste already handles structural Markdown).
  void _insertString(String text) {
    if (text.isEmpty) return;
    final sel = controller.selection;
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    final baseAttrs = _attributesAtOffset(delta.ops, offset);
    final mergedAttrs = _mergePending(baseAttrs);
    final newOps = _insertIntoOps(delta.ops, offset, text, mergedAttrs);
    _pending = const InlineAttributes();
    controller.updateDelta(blockId, TextDelta(newOps));
    controller.collapseSelection(blockId, offset + text.length);
  }

  /// Inserts [character] at the current cursor position.
  ///
  /// Inherits [InlineAttributes] from the character immediately to the left,
  /// merged with any pending attributes set by formatting shortcuts. Pending
  /// attributes are cleared after each insertion. Does nothing when the
  /// current selection is not a [CollapsedSelection] or [character] is empty.
  ///
  /// When the selection is expanded, the selected range is deleted first and
  /// [character] replaces it (standard editor type-over-selection).
  ///
  /// After insert, completing a Markdown wrap (`**bold**`, `` `code` ``,
  /// `~~strike~~`, `*em*` / `_em_`) applies the mark and strips delimiters
  /// as a single undo step (Spec 081 Wave A).
  void insertCharacter(String character) {
    if (character.isEmpty) return;
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      controller.runBatch(() {
        _deleteSelectedRange(sel);
        if (controller.selection is CollapsedSelection) {
          insertCharacter(character);
        }
      });
      return;
    }
    final afterDelete = controller.selection;
    if (afterDelete is! CollapsedSelection) return;
    final blockId = afterDelete.point.blockId;
    final offset = afterDelete.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    if (character == ' ' && _tryApplyMarkdownShortcut(node, offset)) return;
    if (_tryInsertWithWrapAutoformat(node, offset, character)) return;
    final baseAttrs = _attributesAtOffset(delta.ops, offset);
    final mergedAttrs = _mergePending(baseAttrs);
    final newOps = _insertIntoOps(delta.ops, offset, character, mergedAttrs);
    _pending = const InlineAttributes();
    controller.updateDelta(blockId, TextDelta(newOps));
    controller.collapseSelection(
      blockId,
      offset + character.length,
      afterTyping: true,
    );
  }

  // Only prose blocks may share a text delta. A fence, table, image or
  // container owns data that cannot be represented by a paragraph join.
  bool _joinable(BlockNode node) =>
      node.children.isEmpty &&
      kTurnIntoTextLikeTypes.contains(node.type) &&
      node.type != BlockTypes.code &&
      node.type != BlockTypes.callout &&
      node.type != BlockTypes.toggle;

  // Model offsets are UTF-16. Expanding one code unit to a CharacterRange
  // also repairs a cursor supplied in the middle of a grapheme cluster.
  static (int, int) _characterAt(String text, int index) {
    if (text.isEmpty) return (0, 0);
    final start = index.clamp(0, text.length - 1);
    final range = CharacterRange.at(text, start, start + 1);
    return (range.stringBeforeLength, text.length - range.stringAfterLength);
  }

  String _textOf(String id) =>
      controller.document.findById(id)?.delta?.plainText ?? '';

  /// Deletes the character before the cursor or the selected range.
  void backspace() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      _deleteSelectedRange(sel);
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    if (offset == 0 && _handleListBackspace(node)) return;
    if (offset > 0) {
      final delta = node.delta ?? TextDelta.empty();
      final (start, end) = _characterAt(delta.plainText, offset - 1);
      final newOps = _deleteRangeFromOps(delta.ops, start, end);
      controller.updateDelta(blockId, TextDelta(newOps));
      controller.collapseSelection(blockId, start);
      return;
    }
    // Sibling-aware: a nested block merges with its previous sibling inside
    // the same container. indexWhere over root blocks returns -1 for nested
    // blocks, which used to index blocks[-2] and crash.
    final siblings = controller.siblingsOf(blockId);
    final index = siblings.indexWhere((b) => b.id == blockId);
    if (index < 0) return;
    if (index == 0) {
      // First child of a container: lift it out to sit after the container
      // (Notion's un-nest), rather than merging into the container's own text.
      final parentId = controller.parentIdOf(blockId);
      if (parentId == null) return;
      final lifted = BlockNode(
        type: node.type,
        attributes: Map.of(node.attributes),
        delta: node.delta,
        children: node.children,
      );
      controller.runBatch(() {
        controller.delete(blockId);
        if (controller.insertSibling(parentId, lifted)) {
          controller.collapseSelection(lifted.id, 0);
        }
      });
      return;
    }
    final prevNode = siblings[index - 1];
    if (!_joinable(prevNode) || !_joinable(node)) return;
    final prevDelta = prevNode.delta ?? TextDelta.empty();
    final joinOffset = prevDelta.plainText.length;
    final thisDelta = node.delta ?? TextDelta.empty();
    controller.runBatch(() {
      controller.updateDelta(prevNode.id, prevDelta.concat(thisDelta));
      controller.delete(blockId);
      controller.collapseSelection(prevNode.id, joinOffset);
    });
  }

  /// Deletes the character at the cursor or the selected range.
  void delete() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      _deleteSelectedRange(sel);
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    if (offset < delta.plainText.length) {
      final (start, end) = _characterAt(delta.plainText, offset);
      final newOps = _deleteRangeFromOps(delta.ops, start, end);
      controller.updateDelta(blockId, TextDelta(newOps));
      controller.collapseSelection(blockId, start);
      return;
    }
    // Sibling-aware: joining pulls in the next block inside the same
    // container. Root-only indexWhere returned -1 for nested blocks, which
    // silently merged blocks[0] — the wrong block entirely.
    final siblings = controller.siblingsOf(blockId);
    final index = siblings.indexWhere((b) => b.id == blockId);
    if (index < 0 || index == siblings.length - 1) return;
    final nextNode = siblings[index + 1];
    if (!_joinable(nextNode) || !_joinable(node)) return;
    final nextDelta = nextNode.delta ?? TextDelta.empty();
    controller.runBatch(() {
      controller.updateDelta(blockId, delta.concat(nextDelta));
      controller.delete(nextNode.id);
      controller.collapseSelection(blockId, offset);
    });
  }

  /// Deletes the previous word (Option/Ctrl+Backspace).
  void deleteWordBackward() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      _deleteSelectedRange(sel);
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    if (offset == 0) {
      backspace();
      return;
    }
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    final text = delta.plainText;
    final start = _prevWordBoundary(text, offset);
    if (start >= offset) return;
    final newOps = _deleteRangeFromOps(delta.ops, start, offset);
    controller.updateDelta(blockId, TextDelta(newOps));
    controller.collapseSelection(blockId, start);
  }

  /// Deletes the next word (Option/Ctrl+Delete).
  void deleteWordForward() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      _deleteSelectedRange(sel);
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    final text = delta.plainText;
    if (offset >= text.length) {
      delete();
      return;
    }
    final end = _nextWordBoundary(text, offset);
    if (end <= offset) return;
    final newOps = _deleteRangeFromOps(delta.ops, offset, end);
    controller.updateDelta(blockId, TextDelta(newOps));
    controller.collapseSelection(blockId, offset);
  }

  /// Deletes from the caret to the start of the current block (Cmd+Backspace).
  void deleteToLineStart() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      _deleteSelectedRange(sel);
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    if (offset == 0) {
      backspace();
      return;
    }
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    final newOps = _deleteRangeFromOps(delta.ops, 0, offset);
    controller.updateDelta(blockId, TextDelta(newOps));
    controller.collapseSelection(blockId, 0);
  }

  /// Deletes from the caret to the end of the current block (Cmd+Delete).
  void deleteToLineEnd() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      _deleteSelectedRange(sel);
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    final text = delta.plainText;
    if (offset >= text.length) {
      delete();
      return;
    }
    final newOps = _deleteRangeFromOps(delta.ops, offset, text.length);
    controller.updateDelta(blockId, TextDelta(newOps));
    controller.collapseSelection(blockId, offset);
  }

  /// Splits the current block at the cursor or transforms an empty list block.
  ///
  /// When the current paragraph is only a thematic break marker (`---`,
  /// `***`, `___`, GFM-style), converts it to a divider and opens a new
  /// paragraph below (Spec 081 Wave A).
  void insertNewline() => controller.runBatch(_splitBlock);

  void _splitBlock() {
    final selection = controller.selection;
    if (selection is ExpandedSelection) _deleteSelectedRange(selection);
    final sel = controller.selection;
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();
    if (_tryConvertHorizontalRule(node, offset)) return;

    // Enter from a toggle's summary drops into its body (Notion): a generic
    // split would otherwise mint a second toggle. Start the body when empty,
    // else put the caret at the end of the first child.
    if (node.type == BlockTypes.toggle && offset >= delta.plainText.length) {
      if (node.children.isEmpty) {
        final child = BlockNode(
          type: BlockTypes.paragraph,
          delta: TextDelta.empty(),
        );
        controller.runBatch(() {
          if (controller.appendChild(blockId, child)) {
            controller.collapseSelection(child.id, 0);
          }
        });
      } else {
        final first = node.children.first;
        controller.collapseSelection(
          first.id,
          first.delta?.plainText.length ?? 0,
        );
      }
      return;
    }

    final isListType = _isListType(node.type);
    if (isListType && delta.isEmpty) {
      if (_dedentEmptyListItem(node)) return;
      _replaceWithParagraph(node, delta: delta);
      controller.collapseSelection(blockId, 0);
      return;
    }
    // Styling belongs to the text, not the line (Notion model): Enter at
    // the start of a non-empty block inserts an empty line ABOVE and the
    // block moves down unchanged, caret staying with its text. Lists
    // continue their own type; everything else gets a plain paragraph.
    if (offset == 0 && delta.plainText.isNotEmpty) {
      final above = BlockNode(
        type: isListType ? node.type : BlockTypes.paragraph,
        attributes: {
          if (isListType) ..._indentAttributes(node),
          if (node.type == BlockTypes.todo) 'checked': false,
        },
        delta: TextDelta.empty(),
      );
      if (!controller.insertSibling(blockId, above, before: true)) {
        final blocks = controller.document.blocks;
        final index = blocks.indexWhere((b) => b.id == blockId);
        if (index < 0) return;
        controller.insertAt(index, above);
      }
      controller.collapseSelection(blockId, 0);
      return;
    }

    final isHeading =
        node.type == BlockTypes.heading1 ||
        node.type == BlockTypes.heading2 ||
        node.type == BlockTypes.heading3 ||
        node.type == BlockTypes.heading4 ||
        node.type == BlockTypes.heading5 ||
        node.type == BlockTypes.heading6;
    final length = delta.plainText.length;
    final before = delta.slice(0, offset);
    final after = delta.slice(offset, length);
    // Enter at the END of a heading starts plain prose below; a mid-text
    // split keeps the tail's heading styling with the tail (text owns its
    // styling — same rule as the offset-0 branch above).
    final endEnter = after.plainText.isEmpty;
    final newType = (isHeading && endEnter) || node.type == BlockTypes.toggle
        ? BlockTypes.paragraph
        : node.type;
    controller.updateDelta(blockId, before);
    final newNode = BlockNode(
      type: newType,
      attributes: newType == node.type
          ? (Map.of(node.attributes)
              ..remove('checked')
              ..removeWhere((key, _) => key.startsWith('source')))
          : const {},
      delta: after,
    );
    // Sibling-aware: a split inside a toggle's child stays inside the toggle.
    if (!controller.insertSibling(blockId, newNode)) {
      final blocks = controller.document.blocks;
      final index = blocks.indexWhere((b) => b.id == blockId);
      if (index < 0) return;
      controller.insertAt(index + 1, newNode);
    }
    controller.collapseSelection(newNode.id, 0);
  }

  /// Increments the indent level of the current list block by 1.
  void indent() => _changeIndent(1);

  /// Decrements the indent level of the current list block by 1.
  void dedent() => _changeIndent(-1);

  void _changeIndent(int direction) {
    if (direction == 0) return;
    final ids = controller.selectedBlockIds;
    if (ids.isEmpty) return;
    final updates = <String, Map<String, dynamic>>{};
    for (final id in ids) {
      final node = controller.document.findById(id);
      if (node == null || !_isListType(node.type)) continue;
      final current = node.attributes['indent'] as int? ?? 0;
      final next = (current + direction).clamp(0, 8).toInt();
      if (next == current) continue;
      updates[node.id] = {'indent': next};
    }
    controller.updateAttributesForBlocks(updates);
  }

  bool _tryApplyMarkdownShortcut(BlockNode node, int offset) {
    final text = node.delta?.plainText ?? '';
    if (offset != text.length) return false;
    final marker = text.substring(0, offset);
    final todoReplacement = _todoShortcutReplacement(marker);
    if (todoReplacement != null &&
        (node.type == BlockTypes.paragraph ||
            node.type == BlockTypes.bulletList)) {
      controller.update(
        node.id,
        node.copyWith(
          type: BlockTypes.todo,
          attributes: {
            ..._indentAttributes(node),
            'checked': todoReplacement.checked,
          },
          delta: TextDelta.empty(),
        ),
      );
      controller.collapseSelection(node.id, 0);
      return true;
    }
    if (node.type != BlockTypes.paragraph) return false;
    final replacement = _markdownShortcutReplacement(marker);
    if (replacement == null) return false;

    controller.update(
      node.id,
      BlockNode(
        id: node.id,
        type: replacement.type,
        attributes: replacement.attributes,
        delta: TextDelta.empty(),
      ),
    );
    controller.collapseSelection(node.id, 0);
    return true;
  }

  /// Eligible prose-like blocks for wrap autoformat (not fences / raw / table).
  bool _allowsInlineWrapAutoformat(String type) {
    return type == BlockTypes.paragraph ||
        type == BlockTypes.heading1 ||
        type == BlockTypes.heading2 ||
        type == BlockTypes.heading3 ||
        type == BlockTypes.heading4 ||
        type == BlockTypes.heading5 ||
        type == BlockTypes.heading6 ||
        type == BlockTypes.quote ||
        type == BlockTypes.callout ||
        type == BlockTypes.bulletList ||
        type == BlockTypes.numberedList ||
        type == BlockTypes.todo;
  }

  bool _couldCloseWrapDelimiter(String character) {
    return character == '*' ||
        character == '_' ||
        character == '`' ||
        character == '~';
  }

  /// Inserts [character] and, if it completes a wrap, strips delimiters and
  /// applies the mark in one undo batch.
  bool _tryInsertWithWrapAutoformat(
    BlockNode node,
    int offset,
    String character,
  ) {
    if (!_allowsInlineWrapAutoformat(node.type)) return false;
    if (!_couldCloseWrapDelimiter(character)) return false;

    final delta = node.delta ?? TextDelta.empty();
    final text = delta.plainText;
    if (offset < 0 || offset > text.length) return false;

    final prospective =
        text.substring(0, offset) + character + text.substring(offset);
    final caret = offset + character.length;
    final match = _matchWrapEndingAt(prospective, caret);
    if (match == null) return false;

    final baseAttrs = _attributesAtOffset(delta.ops, offset);
    final mergedAttrs = _mergePending(baseAttrs);

    controller.runBatch(() {
      final afterInsertOps = _insertIntoOps(
        delta.ops,
        offset,
        character,
        mergedAttrs,
      );
      final afterInsert = TextDelta(afterInsertOps);
      final before = afterInsert.slice(0, match.openStart);
      final body = afterInsert.slice(match.bodyStart, match.bodyEnd);
      final after = afterInsert.slice(
        match.closeEnd,
        afterInsert.plainText.length,
      );
      final marked = _forceInlineMark(body, match.attributes);
      final result = before.concat(marked).concat(after);
      _pending = const InlineAttributes();
      controller.updateDelta(node.id, result);
      controller.collapseSelection(
        node.id,
        match.openStart + (match.bodyEnd - match.bodyStart),
      );
    });
    return true;
  }

  /// Finds a Markdown wrap that ends exactly at [end] (caret after insert).
  ///
  /// Longest delimiters first: `**`, `~~`, then `` ` ``, then `*` / `_`.
  _WrapAutoformatMatch? _matchWrapEndingAt(String text, int end) {
    if (end <= 0 || end > text.length) return null;
    final slice = text.substring(0, end);

    final bold = _matchDelimitedWrap(
      slice,
      open: '**',
      close: '**',
      attributes: const InlineAttributes(bold: true),
      bodyForbidden: null,
    );
    if (bold != null) return bold;

    final strike = _matchDelimitedWrap(
      slice,
      open: '~~',
      close: '~~',
      attributes: const InlineAttributes(strikethrough: true),
      bodyForbidden: '~',
    );
    if (strike != null) return strike;

    final code = _matchDelimitedWrap(
      slice,
      open: '`',
      close: '`',
      attributes: const InlineAttributes(inlineCode: true),
      bodyForbidden: '`',
    );
    if (code != null) return code;

    // Italic *…* only when not closing ** (already handled) and not empty.
    final starItalic = _matchStarItalic(slice);
    if (starItalic != null) return starItalic;

    final underItalic = _matchDelimitedWrap(
      slice,
      open: '_',
      close: '_',
      attributes: const InlineAttributes(italic: true),
      bodyForbidden: '_',
    );
    if (underItalic != null) return underItalic;

    return null;
  }

  _WrapAutoformatMatch? _matchDelimitedWrap(
    String slice, {
    required String open,
    required String close,
    required InlineAttributes attributes,
    required String? bodyForbidden,
  }) {
    if (!slice.endsWith(close)) return null;
    if (slice.length < open.length + close.length + 1) return null;
    final bodyEnd = slice.length - close.length;
    final beforeClose = slice.substring(0, bodyEnd);
    final openIdx = beforeClose.lastIndexOf(open);
    if (openIdx < 0) return null;
    final bodyStart = openIdx + open.length;
    if (bodyStart >= bodyEnd) return null;
    final body = beforeClose.substring(bodyStart);
    if (body.trim().isEmpty) return null;
    if (bodyForbidden != null && body.contains(bodyForbidden)) return null;
    // Avoid matching a single-char open that is the second char of a longer
    // delimiter still forming (e.g. first `*` of incomplete `**`).
    if (open.length == 1 && openIdx > 0 && slice[openIdx - 1] == open) {
      return null;
    }
    return _WrapAutoformatMatch(
      openStart: openIdx,
      bodyStart: bodyStart,
      bodyEnd: bodyEnd,
      closeEnd: slice.length,
      attributes: attributes,
    );
  }

  /// Italic `*body*` — close is a single `*` not part of `**`.
  _WrapAutoformatMatch? _matchStarItalic(String slice) {
    if (!slice.endsWith('*') || slice.endsWith('**')) return null;
    if (slice.length < 3) return null;
    final bodyEnd = slice.length - 1;
    // Find an opening `*` that is not part of `**` and leaves non-empty body.
    for (var i = bodyEnd - 1; i >= 0; i--) {
      if (slice[i] != '*') continue;
      final prevIsStar = i > 0 && slice[i - 1] == '*';
      final nextIsStar = i + 1 < slice.length && slice[i + 1] == '*';
      if (prevIsStar || nextIsStar) continue;
      final bodyStart = i + 1;
      if (bodyStart >= bodyEnd) continue;
      final body = slice.substring(bodyStart, bodyEnd);
      if (body.trim().isEmpty) continue;
      if (body.contains('*')) continue;
      return _WrapAutoformatMatch(
        openStart: i,
        bodyStart: bodyStart,
        bodyEnd: bodyEnd,
        closeEnd: slice.length,
        attributes: const InlineAttributes(italic: true),
      );
    }
    return null;
  }

  /// Applies [mark] onto every text span in [body] (force on, no toggle).
  TextDelta _forceInlineMark(TextDelta body, InlineAttributes mark) {
    if (body.isEmpty) return body;
    final result = <DeltaOp>[];
    for (final op in body.ops) {
      if (op is! TextOp) {
        result.add(op);
        continue;
      }
      final a = op.attributes;
      result.add(
        TextOp(
          op.text,
          attributes: InlineAttributes(
            bold: mark.bold == true ? true : a.bold,
            italic: mark.italic == true ? true : a.italic,
            underline: mark.underline == true ? true : a.underline,
            strikethrough: mark.strikethrough == true ? true : a.strikethrough,
            inlineCode: mark.inlineCode == true ? true : a.inlineCode,
            highlight: mark.highlight == true ? true : a.highlight,
            link: a.link,
            wikiLink: a.wikiLink,
            embed: a.embed,
            footnote: a.footnote,
            color: a.color,
            backgroundColor: a.backgroundColor,
          ),
        ),
      );
    }
    return TextDelta(result);
  }

  /// Converts a paragraph that is only a thematic-break marker into a divider.
  ///
  /// Requires the caret at the end of the line (standard Enter-after-marker).
  bool _tryConvertHorizontalRule(BlockNode node, int offset) {
    if (node.type != BlockTypes.paragraph) return false;
    final text = node.delta?.plainText ?? '';
    if (offset != text.length) return false;
    final trimmed = text.trim();
    // GFM thematic break: three or more -, *, or _ (optional internal spaces).
    if (!_isThematicBreakMarker(trimmed)) return false;

    controller.runBatch(() {
      controller.update(
        node.id,
        BlockNode(id: node.id, type: BlockTypes.divider),
      );
      final next = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.empty(),
      );
      controller.insertAfter(node.id, next);
      controller.collapseSelection(next.id, 0);
    });
    return true;
  }

  bool _isThematicBreakMarker(String text) {
    if (text.isEmpty) return false;
    // Match codec-style: (([-*_])\s*){3,} on the trimmed line.
    return RegExp(r'^(([-*_])\s*){3,}$').hasMatch(text);
  }

  ({String type, Map<String, dynamic> attributes})?
  _markdownShortcutReplacement(String marker) {
    return switch (marker) {
      '#' => (type: BlockTypes.heading1, attributes: const {}),
      '##' => (type: BlockTypes.heading2, attributes: const {}),
      '###' => (type: BlockTypes.heading3, attributes: const {}),
      '####' => (type: BlockTypes.heading4, attributes: const {}),
      '#####' => (type: BlockTypes.heading5, attributes: const {}),
      '######' => (type: BlockTypes.heading6, attributes: const {}),
      '-' || '*' || '+' => (type: BlockTypes.bulletList, attributes: const {}),
      '- []' ||
      '* []' ||
      '+ []' ||
      '- [ ]' ||
      '* [ ]' ||
      '+ [ ]' => (type: BlockTypes.todo, attributes: const {'checked': false}),
      '- [x]' ||
      '* [x]' ||
      '+ [x]' ||
      '- [X]' ||
      '* [X]' ||
      '+ [X]' => (type: BlockTypes.todo, attributes: const {'checked': true}),
      '1.' || '1)' => (type: BlockTypes.numberedList, attributes: const {}),
      '>' => (type: BlockTypes.quote, attributes: const {}),
      '[]' ||
      '[ ]' => (type: BlockTypes.todo, attributes: const {'checked': false}),
      '[x]' ||
      '[X]' => (type: BlockTypes.todo, attributes: const {'checked': true}),
      '```mermaid' => (type: BlockTypes.mermaid, attributes: const {}),
      '```' => (type: BlockTypes.code, attributes: const {}),
      r'$$' => (type: BlockTypes.math, attributes: const {}),
      _ => null,
    };
  }

  ({bool checked})? _todoShortcutReplacement(String marker) {
    return switch (marker) {
      '[]' || '[ ]' => (checked: false),
      '[x]' || '[X]' => (checked: true),
      _ => null,
    };
  }

  /// Turns the focused block (or multi-block selection) into [targetType].
  ///
  /// Content-preserving for text-like pairs (Spec 081). One undo batch.
  /// Returns whether any block changed.
  bool turnInto(String targetType) {
    final ids = _targetBlockIds();
    if (ids.isEmpty) return false;
    var changed = false;
    controller.runBatch(() {
      for (final id in ids) {
        final node = controller.document.findById(id);
        if (node == null) continue;
        if (node.children.isNotEmpty || !canTurnInto(node.type, targetType)) {
          continue;
        }
        if (node.type == targetType) continue;
        final mapped = mapTurnInto(node, targetType);
        controller.update(id, mapped);
        changed = true;
      }
    });
    if (changed && ids.length == 1) {
      final id = ids.single;
      final length =
          controller.document.findById(id)?.delta?.plainText.length ?? 0;
      controller.collapseSelection(id, length.clamp(0, length));
    }
    return changed;
  }

  /// Deletes focused or selected blocks (Spec 081 slash `/delete`).
  ///
  /// Selects a sensible neighbor afterward. One undo batch for multi-delete.
  bool deleteFocusedOrSelectedBlocks() {
    final ids = _targetBlockIds();
    if (ids.isEmpty) return false;
    final all = controller.document.blocks;
    if (all.isEmpty) return false;

    // Prefer focusing the block before the first deleted root block.
    final firstIndex = all.indexWhere((b) => b.id == ids.first);
    final neighborId = () {
      if (firstIndex > 0) return all[firstIndex - 1].id;
      for (final b in all) {
        if (!ids.contains(b.id)) return b.id;
      }
      return null;
    }();

    controller.runBatch(() {
      // Delete high indices first so list positions stay valid.
      final ordered = List<String>.of(ids);
      ordered.sort((a, b) {
        final ai = all.indexWhere((n) => n.id == a);
        final bi = all.indexWhere((n) => n.id == b);
        return bi.compareTo(ai);
      });
      for (final id in ordered) {
        controller.delete(id);
      }
      // Ensure the document is never empty.
      if (controller.document.blocks.isEmpty) {
        final empty = BlockNode(
          type: BlockTypes.paragraph,
          delta: TextDelta.empty(),
        );
        controller.append(empty);
        controller.collapseSelection(empty.id, 0);
      } else if (neighborId != null &&
          controller.document.findById(neighborId) != null) {
        final n = controller.document.findById(neighborId)!;
        controller.collapseSelection(
          neighborId,
          n.delta?.plainText.length ?? 0,
        );
      } else {
        final first = controller.document.blocks.first;
        controller.collapseSelection(first.id, 0);
      }
    });
    return true;
  }

  /// Moves focused or selected blocks one slot up ([direction] < 0) or down.
  ///
  /// Selection rides along: it addresses blocks by id, so the caret stays in
  /// the moved text at the same offset (VS Code's move-line behaviour).
  bool moveFocusedOrSelectedBlocks({required int direction}) {
    if (direction == 0) return false;
    final ids = _targetBlockIds();
    if (ids.isEmpty) return false;
    final all = controller.document.blocks;
    final indices =
        ids
            .map((id) => all.indexWhere((b) => b.id == id))
            .where((index) => index >= 0)
            .toList()
          ..sort();
    if (indices.isEmpty) return false;
    // Already against the edge of the document.
    if (direction < 0 && indices.first == 0) return false;
    if (direction > 0 && indices.last == all.length - 1) return false;

    final movingIds = [for (final index in indices) all[index].id];
    controller.runBatch(() {
      if (direction < 0) {
        for (var i = 0; i < indices.length; i++) {
          controller.move(movingIds[i], indices[i] - 1);
        }
      } else {
        // Bottom-up so earlier moves do not shift the rest.
        for (var i = indices.length - 1; i >= 0; i--) {
          controller.move(movingIds[i], indices[i] + 1);
        }
      }
    });
    return true;
  }

  /// Inserts an empty paragraph after ([below]) or before the focused block
  /// and puts the caret in it.
  bool insertBlockAround({required bool below}) {
    final ids = _targetBlockIds();
    if (ids.isEmpty) return false;
    final anchorId = below ? ids.last : ids.first;
    final node = BlockNode(
      type: BlockTypes.paragraph,
      delta: TextDelta.empty(),
    );
    var inserted = false;
    controller.runBatch(() {
      inserted = controller.insertSibling(anchorId, node, before: !below);
      if (inserted) controller.collapseSelection(node.id, 0);
    });
    return inserted;
  }

  /// Duplicates focused or selected blocks below the selection (Spec 081).
  bool duplicateFocusedOrSelectedBlocks() {
    final ids = _targetBlockIds();
    if (ids.isEmpty) return false;
    controller.runBatch(() {
      // Duplicate in document order; each clone inserts after its source,
      // so walk reverse to keep relative order of clones.
      final all = controller.document.blocks;
      final ordered = List<String>.of(ids)
        ..sort((a, b) {
          final ai = all.indexWhere((n) => n.id == a);
          final bi = all.indexWhere((n) => n.id == b);
          return ai.compareTo(bi);
        });
      String? lastCloneId;
      for (final id in ordered) {
        final before = controller.document.blocks;
        final index = before.indexWhere((b) => b.id == id);
        if (index < 0) continue;
        controller.duplicate(id);
        // Fresh clone is immediately after original (or after previous clone
        // if we duplicated in order — original index shifts after inserts).
        final after = controller.document.blocks;
        // Find the block after the (possibly shifted) original.
        final newIndex = after.indexWhere((b) => b.id == id);
        if (newIndex >= 0 && newIndex + 1 < after.length) {
          lastCloneId = after[newIndex + 1].id;
        }
      }
      if (lastCloneId != null) {
        final n = controller.document.findById(lastCloneId);
        controller.collapseSelection(
          lastCloneId,
          n?.delta?.plainText.length ?? 0,
        );
      }
    });
    return true;
  }

  /// Block ids targeted by the current selection (expanded range or focus).
  List<String> _targetBlockIds() {
    final selected = controller.selectedBlockIds;
    if (selected.isNotEmpty) return selected;
    final sel = controller.selection;
    if (sel is CollapsedSelection) return [sel.point.blockId];
    return const [];
  }

  /// Applies bold to the selection or stores it as a pending attribute.
  void applyBold() => _applyOrPend(const InlineAttributes(bold: true));

  /// Applies italic to the selection or stores it as a pending attribute.
  void applyItalic() => _applyOrPend(const InlineAttributes(italic: true));

  /// Applies underline to the selection or stores it as a pending attribute.
  void applyUnderline() =>
      _applyOrPend(const InlineAttributes(underline: true));

  /// Applies strikethrough to the selection or stores it as a pending attribute.
  void applyStrikethrough() =>
      _applyOrPend(const InlineAttributes(strikethrough: true));

  /// Applies inline code to the selection or stores it as a pending attribute.
  void applyInlineCode() =>
      _applyOrPend(const InlineAttributes(inlineCode: true));

  /// Applies Obsidian-style highlight to the selection or stores it pending.
  void applyHighlight() =>
      _applyOrPend(const InlineAttributes(highlight: true));

  /// Applies link to the selection or stores it as a pending attribute.
  void applyLink(String? link) =>
      _applyOrPend(InlineAttributes(link: link ?? ''));

  /// Applies [attributes] to the current expanded selection.
  ///
  /// Does nothing when the selection is collapsed.
  void applyAttributes(InlineAttributes attributes) => _applyOrPend(attributes);

  /// Moves the cursor to the start of the current block.
  void moveToLineStart() {
    final sel = controller.selection;
    if (sel is! CollapsedSelection) return;
    controller.collapseSelection(sel.point.blockId, 0);
  }

  /// Moves the cursor to the end of the current block.
  void moveToLineEnd() {
    final sel = controller.selection;
    if (sel is! CollapsedSelection) return;
    final node = controller.document.findById(sel.point.blockId);
    if (node == null) return;
    controller.collapseSelection(
      sel.point.blockId,
      node.delta?.plainText.length ?? 0,
    );
  }

  /// Moves the cursor to offset 0 of the first block.
  void moveToDocumentStart() {
    final blocks = controller.document.blocks;
    if (blocks.isEmpty) return;
    controller.collapseSelection(blocks.first.id, 0);
  }

  /// Moves the cursor to the last offset of the last block.
  void moveToDocumentEnd() {
    final blocks = controller.document.blocks;
    if (blocks.isEmpty) return;
    final last = blocks.last;
    controller.collapseSelection(last.id, last.delta?.plainText.length ?? 0);
  }

  /// Selects the word under [offset] inside [blockId] (VS Code / Notion style).
  ///
  /// Empty blocks collapse to offset 0. Offsets on whitespace snap to the
  /// nearest word when one exists.
  void selectWordAt(String blockId, int offset) {
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final text = node.delta?.plainText ?? '';
    if (text.isEmpty) {
      controller.collapseSelection(blockId, 0);
      return;
    }
    final range = wordRangeAt(text, offset);
    if (range.$1 == range.$2) {
      controller.collapseSelection(blockId, range.$1);
      return;
    }
    controller.updateSelection(
      ExpandedSelection(
        anchor: SelectionPoint(blockId: blockId, offset: range.$1),
        focus: SelectionPoint(blockId: blockId, offset: range.$2),
      ),
    );
  }

  /// Selects the entire textual content of [blockId].
  void selectBlockContents(String blockId) {
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final length = node.delta?.plainText.length ?? 0;
    if (length == 0) {
      controller.collapseSelection(blockId, 0);
      return;
    }
    controller.updateSelection(
      ExpandedSelection(
        anchor: SelectionPoint(blockId: blockId, offset: 0),
        focus: SelectionPoint(blockId: blockId, offset: length),
      ),
    );
  }

  /// Inclusive-start exclusive-end word range around [offset] in [text].
  ///
  /// Exposed for multi-click selection and tests.
  static (int, int) wordRangeAt(String text, int offset) {
    if (text.isEmpty) return (0, 0);
    var o = offset.clamp(0, text.length);
    bool isWs(int i) => text[i].trim().isEmpty;

    if (o == text.length || isWs(o)) {
      if (o > 0 && !isWs(o - 1)) {
        o = o - 1;
      } else {
        var n = o;
        while (n < text.length && isWs(n)) {
          n++;
        }
        if (n < text.length) {
          o = n;
        } else {
          var p = o;
          while (p > 0 && isWs(p - 1)) {
            p--;
          }
          if (p == 0) return (0, 0);
          o = p - 1;
        }
      }
    }

    var start = o;
    while (start > 0 && !isWs(start - 1)) {
      start--;
    }
    var end = o + 1;
    while (end < text.length && !isWs(end)) {
      end++;
    }
    return (start, end);
  }

  /// Moves the cursor one word to the left.
  void moveWordLeft() {
    final sel = controller.selection;
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final text = node.delta?.plainText ?? '';
    if (offset == 0) {
      final blocks = controller.document.blocks;
      final index = blocks.indexWhere((b) => b.id == blockId);
      if (index == 0) return;
      final prev = blocks[index - 1];
      controller.collapseSelection(prev.id, prev.delta?.plainText.length ?? 0);
      return;
    }
    controller.collapseSelection(blockId, _prevWordBoundary(text, offset));
  }

  /// Moves the cursor one word to the right.
  void moveWordRight() {
    final sel = controller.selection;
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    if (node == null) return;
    final text = node.delta?.plainText ?? '';
    if (offset >= text.length) {
      final blocks = controller.document.blocks;
      final index = blocks.indexWhere((b) => b.id == blockId);
      if (index == blocks.length - 1) return;
      controller.collapseSelection(blocks[index + 1].id, 0);
      return;
    }
    controller.collapseSelection(blockId, _nextWordBoundary(text, offset));
  }

  /// Moves the cursor one character to the left.
  void moveCharLeft() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      final ids = controller.document.flatten().map((b) => b.id).toList();
      final resolved = sel.resolveOrder(ids);
      controller.collapseSelection(
        resolved.start.blockId,
        resolved.start.offset,
      );
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    if (offset > 0) {
      controller.collapseSelection(
        blockId,
        _characterAt(_textOf(blockId), offset - 1).$1,
      );
      return;
    }
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == blockId);
    if (index <= 0) return;
    final prev = blocks[index - 1];
    controller.collapseSelection(prev.id, prev.delta?.plainText.length ?? 0);
  }

  /// Moves the cursor one character to the right.
  void moveCharRight() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      final ids = controller.document.flatten().map((b) => b.id).toList();
      final resolved = sel.resolveOrder(ids);
      controller.collapseSelection(resolved.end.blockId, resolved.end.offset);
      return;
    }
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = controller.document.findById(blockId);
    final length = node?.delta?.plainText.length ?? 0;
    if (offset < length) {
      controller.collapseSelection(
        blockId,
        _characterAt(_textOf(blockId), offset).$2,
      );
      return;
    }
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == blockId);
    if (index >= blocks.length - 1) return;
    controller.collapseSelection(blocks[index + 1].id, 0);
  }

  /// Moves the cursor to the end of the previous block.
  void moveLineUp() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      final ids = controller.document.flatten().map((b) => b.id).toList();
      final resolved = sel.resolveOrder(ids);
      controller.collapseSelection(
        resolved.start.blockId,
        resolved.start.offset,
      );
      return;
    }
    if (sel is! CollapsedSelection) return;
    _moveToPrevBlockEnd(sel.point.blockId);
  }

  /// Moves the cursor to the start of the next block.
  void moveLineDown() {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      final ids = controller.document.flatten().map((b) => b.id).toList();
      final resolved = sel.resolveOrder(ids);
      controller.collapseSelection(resolved.end.blockId, resolved.end.offset);
      return;
    }
    if (sel is! CollapsedSelection) return;
    _moveToNextBlockStart(sel.point.blockId);
  }

  void _moveToPrevBlockEnd(String blockId) {
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == blockId);
    if (index <= 0) return;
    final prev = blocks[index - 1];
    controller.collapseSelection(prev.id, prev.delta?.plainText.length ?? 0);
  }

  void _moveToNextBlockStart(String blockId) {
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == blockId);
    if (index >= blocks.length - 1) return;
    controller.collapseSelection(blocks[index + 1].id, 0);
  }

  /// Extends the selection one character to the left.
  void extendSelectionLeft() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    if (focus.offset > 0) {
      controller.updateSelection(
        ExpandedSelection(
          anchor: anchor,
          focus: SelectionPoint(
            blockId: focus.blockId,
            offset: _characterAt(_textOf(focus.blockId), focus.offset - 1).$1,
          ),
        ),
      );
      return;
    }
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == focus.blockId);
    if (index <= 0) return;
    final prev = blocks[index - 1];
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(
          blockId: prev.id,
          offset: prev.delta?.plainText.length ?? 0,
        ),
      ),
    );
  }

  /// Extends the selection one character to the right.
  void extendSelectionRight() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    final node = controller.document.findById(focus.blockId);
    final length = node?.delta?.plainText.length ?? 0;
    if (focus.offset < length) {
      controller.updateSelection(
        ExpandedSelection(
          anchor: anchor,
          focus: SelectionPoint(
            blockId: focus.blockId,
            offset: _characterAt(_textOf(focus.blockId), focus.offset).$2,
          ),
        ),
      );
      return;
    }
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == focus.blockId);
    if (index >= blocks.length - 1) return;
    final next = blocks[index + 1];
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(blockId: next.id, offset: 0),
      ),
    );
  }

  /// Extends the selection up one block.
  void extendSelectionUp() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == focus.blockId);
    if (index <= 0) return;
    final prev = blocks[index - 1];
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(
          blockId: prev.id,
          offset: prev.delta?.plainText.length ?? 0,
        ),
      ),
    );
  }

  /// Extends the selection down one block.
  void extendSelectionDown() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    final blocks = controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == focus.blockId);
    if (index >= blocks.length - 1) return;
    final next = blocks[index + 1];
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(
          blockId: next.id,
          offset: next.delta?.plainText.length ?? 0,
        ),
      ),
    );
  }

  /// Extends the selection to the start of the focus block.
  void extendSelectionToLineStart() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(blockId: focus.blockId, offset: 0),
      ),
    );
  }

  /// Extends the selection to the end of the focus block.
  void extendSelectionToLineEnd() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    final node = controller.document.findById(focus.blockId);
    final length = node?.delta?.plainText.length ?? 0;
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(blockId: focus.blockId, offset: length),
      ),
    );
  }

  /// Extends the selection to offset 0 of the first block.
  void extendSelectionToDocumentStart() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final blocks = controller.document.blocks;
    if (blocks.isEmpty) return;
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(blockId: blocks.first.id, offset: 0),
      ),
    );
  }

  /// Extends the selection to the last offset of the last block.
  void extendSelectionToDocumentEnd() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final blocks = controller.document.blocks;
    if (blocks.isEmpty) return;
    final last = blocks.last;
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(
          blockId: last.id,
          offset: last.delta?.plainText.length ?? 0,
        ),
      ),
    );
  }

  /// Extends the selection one word to the left.
  void extendSelectionWordLeft() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    final blockId = focus.blockId;
    final offset = focus.offset;
    final node = controller.document.findById(blockId);
    final text = node?.delta?.plainText ?? '';
    if (offset == 0) {
      final blocks = controller.document.flatten();
      final index = blocks.indexWhere((b) => b.id == blockId);
      if (index <= 0) return;
      final prev = blocks[index - 1];
      controller.updateSelection(
        ExpandedSelection(
          anchor: anchor,
          focus: SelectionPoint(
            blockId: prev.id,
            offset: prev.delta?.plainText.length ?? 0,
          ),
        ),
      );
      return;
    }
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(
          blockId: blockId,
          offset: _prevWordBoundary(text, offset),
        ),
      ),
    );
  }

  /// Extends the selection one word to the right.
  void extendSelectionWordRight() {
    final sel = controller.selection;
    final anchor = _anchorPoint(sel);
    if (anchor == null) return;
    final focus = _focusPoint(sel);
    if (focus == null) return;
    final blockId = focus.blockId;
    final offset = focus.offset;
    final node = controller.document.findById(blockId);
    final text = node?.delta?.plainText ?? '';
    if (offset >= text.length) {
      final blocks = controller.document.flatten();
      final index = blocks.indexWhere((b) => b.id == blockId);
      if (index >= blocks.length - 1) return;
      controller.updateSelection(
        ExpandedSelection(
          anchor: anchor,
          focus: SelectionPoint(blockId: blocks[index + 1].id, offset: 0),
        ),
      );
      return;
    }
    controller.updateSelection(
      ExpandedSelection(
        anchor: anchor,
        focus: SelectionPoint(
          blockId: blockId,
          offset: _nextWordBoundary(text, offset),
        ),
      ),
    );
  }

  SelectionPoint? _anchorPoint(EditorSelection sel) {
    if (sel is CollapsedSelection) return sel.point;
    if (sel is ExpandedSelection) return sel.anchor;
    return null;
  }

  SelectionPoint? _focusPoint(EditorSelection sel) {
    if (sel is CollapsedSelection) return sel.point;
    if (sel is ExpandedSelection) return sel.focus;
    return null;
  }

  void _applyOrPend(InlineAttributes attributes) {
    final sel = controller.selection;
    if (sel is ExpandedSelection) {
      controller.runBatch(() => _applyInline(attributes));
    } else if (sel is CollapsedSelection) {
      _pending = _mergeIntoAttributes(_pending, attributes);
    }
  }

  InlineAttributes _mergeIntoAttributes(
    InlineAttributes base,
    InlineAttributes overlay,
  ) {
    return InlineAttributes(
      bold: overlay.bold ?? base.bold,
      italic: overlay.italic ?? base.italic,
      underline: overlay.underline ?? base.underline,
      strikethrough: overlay.strikethrough ?? base.strikethrough,
      inlineCode: overlay.inlineCode ?? base.inlineCode,
      link: overlay.link ?? base.link,
      color: overlay.color ?? base.color,
      backgroundColor: overlay.backgroundColor ?? base.backgroundColor,
    );
  }

  InlineAttributes _mergePending(InlineAttributes base) {
    if (_pending.isEmpty) return base;
    return _mergeIntoAttributes(base, _pending);
  }

  List<DeltaOp> _insertIntoOps(
    List<DeltaOp> ops,
    int offset,
    String character,
    InlineAttributes attrs,
  ) {
    if (ops.isEmpty) return [TextOp(character, attributes: attrs)];
    final result = <DeltaOp>[];
    var cursor = 0;
    var inserted = false;
    for (final op in ops) {
      if (op is! TextOp) {
        if (!inserted && cursor == offset) {
          result.add(TextOp(character, attributes: attrs));
          inserted = true;
        }
        result.add(op);
        cursor++;
        continue;
      }
      final opEnd = cursor + op.text.length;
      if (!inserted && offset >= cursor && offset <= opEnd) {
        final splitAt = offset - cursor;
        final before = op.text.substring(0, splitAt);
        final after = op.text.substring(splitAt);
        if (before.isNotEmpty) {
          result.add(TextOp(before, attributes: op.attributes));
        }
        result.add(TextOp(character, attributes: attrs));
        if (after.isNotEmpty) {
          result.add(TextOp(after, attributes: op.attributes));
        }
        inserted = true;
      } else {
        result.add(op);
      }
      cursor = opEnd;
    }
    if (!inserted) result.add(TextOp(character, attributes: attrs));
    return result;
  }

  List<DeltaOp> _deleteRangeFromOps(List<DeltaOp> ops, int start, int end) {
    final result = <DeltaOp>[];
    var cursor = 0;
    for (final op in ops) {
      if (op is! TextOp) {
        if (cursor < start || cursor >= end) result.add(op);
        cursor++;
        continue;
      }
      final opStart = cursor;
      final opEnd = cursor + op.text.length;
      cursor = opEnd;
      if (opEnd <= start || opStart >= end) {
        result.add(op);
        continue;
      }
      final keepBefore = op.text.substring(
        0,
        (start - opStart).clamp(0, op.text.length),
      );
      final keepAfter = op.text.substring(
        (end - opStart).clamp(0, op.text.length),
      );
      if (keepBefore.isNotEmpty) {
        result.add(TextOp(keepBefore, attributes: op.attributes));
      }
      if (keepAfter.isNotEmpty) {
        result.add(TextOp(keepAfter, attributes: op.attributes));
      }
    }
    return result;
  }

  InlineAttributes _attributesAtOffset(List<DeltaOp> ops, int offset) {
    if (offset == 0 || ops.isEmpty) return const InlineAttributes();
    var cursor = 0;
    for (final op in ops) {
      if (op is! TextOp) {
        cursor++;
        continue;
      }
      final opEnd = cursor + op.text.length;
      if (offset > cursor && offset <= opEnd) return op.attributes;
      cursor = opEnd;
    }
    final last = ops.lastWhere((op) => op is TextOp, orElse: () => ops.last);
    return last is TextOp ? last.attributes : const InlineAttributes();
  }

  void _deleteSelectedRange(ExpandedSelection sel) =>
      controller.runBatch(() => _deleteRange(sel));

  void _deleteRange(ExpandedSelection sel) {
    final ids = controller.document.flatten().map((b) => b.id).toList();
    final resolved = sel.resolveOrder(ids);
    final startId = resolved.start.blockId;
    final endId = resolved.end.blockId;
    final startOffset = resolved.start.offset;
    final endOffset = resolved.end.offset;
    if (startId == endId) {
      final node = controller.document.findById(startId);
      if (node == null) return;
      final delta = node.delta ?? TextDelta.empty();
      final newOps = _deleteRangeFromOps(delta.ops, startOffset, endOffset);
      controller.updateDelta(startId, TextDelta(newOps));
      controller.collapseSelection(startId, startOffset);
      return;
    }
    final startNode = controller.document.findById(startId);
    final endNode = controller.document.findById(endId);
    if (startNode == null || endNode == null) return;
    if (controller.parentIdOf(startId) != controller.parentIdOf(endId) ||
        !_joinable(startNode) ||
        !_joinable(endNode)) {
      // Whole-block actions are explicit. A partial text selection cannot
      // merge a subtree into prose without losing structure.
      return;
    }
    final startDelta = startNode.delta ?? TextDelta.empty();
    final endDelta = endNode.delta ?? TextDelta.empty();
    final merged = startDelta
        .slice(0, startOffset)
        .concat(endDelta.slice(endOffset, endDelta.plainText.length));
    final allBlocks = controller.document.flatten();
    final startIndex = allBlocks.indexWhere((b) => b.id == startId);
    final endIndex = allBlocks.indexWhere((b) => b.id == endId);
    for (var i = endIndex; i > startIndex; i--) {
      controller.delete(allBlocks[i].id);
    }
    controller.updateDelta(startId, merged);
    controller.collapseSelection(startId, startOffset);
  }

  void _applyInline(InlineAttributes attributes) {
    final sel = controller.selection;
    if (sel is! ExpandedSelection) return;
    final ids = controller.document.flatten().map((b) => b.id).toList();
    final resolved = sel.resolveOrder(ids);
    if (resolved.start.blockId == resolved.end.blockId) {
      controller.applyInlineAttributes(
        resolved.start.blockId,
        resolved.start.offset,
        resolved.end.offset,
        attributes,
      );
      return;
    }
    final startNode = controller.document.findById(resolved.start.blockId);
    if (startNode != null) {
      controller.applyInlineAttributes(
        resolved.start.blockId,
        resolved.start.offset,
        startNode.delta?.plainText.length ?? 0,
        attributes,
      );
    }
    final allBlocks = controller.document.flatten();
    final startIndex = allBlocks.indexWhere(
      (b) => b.id == resolved.start.blockId,
    );
    final endIndex = allBlocks.indexWhere((b) => b.id == resolved.end.blockId);
    for (var i = startIndex + 1; i < endIndex; i++) {
      final node = allBlocks[i];
      final length = node.delta?.plainText.length ?? 0;
      if (length > 0) {
        controller.applyInlineAttributes(node.id, 0, length, attributes);
      }
    }
    controller.applyInlineAttributes(
      resolved.end.blockId,
      0,
      resolved.end.offset,
      attributes,
    );
  }

  bool _isListType(String type) =>
      type == BlockTypes.bulletList ||
      type == BlockTypes.numberedList ||
      type == BlockTypes.todo;

  bool _handleListBackspace(BlockNode node) {
    if (!_isListType(node.type)) return false;
    final indent = _indentOf(node);
    if (indent > 0) {
      _setListIndent(node, indent - 1);
      controller.collapseSelection(node.id, 0);
      return true;
    }
    _replaceWithParagraph(node, delta: node.delta ?? TextDelta.empty());
    controller.collapseSelection(node.id, 0);
    return true;
  }

  bool _dedentEmptyListItem(BlockNode node) {
    final indent = _indentOf(node);
    if (indent <= 0) return false;
    _setListIndent(node, indent - 1);
    controller.collapseSelection(node.id, 0);
    return true;
  }

  void _setListIndent(BlockNode node, int indent) {
    final attributes = Map<String, dynamic>.of(node.attributes);
    if (indent <= 0) {
      attributes.remove('indent');
    } else {
      attributes['indent'] = indent;
    }
    if (node.type == BlockTypes.todo) {
      attributes['checked'] = false;
    }
    controller.update(node.id, node.copyWith(attributes: attributes));
  }

  void _replaceWithParagraph(BlockNode node, {required TextDelta delta}) {
    controller.update(
      node.id,
      node.copyWith(
        type: BlockTypes.paragraph,
        attributes: const {},
        delta: delta,
      ),
    );
  }

  int _indentOf(BlockNode node) => node.attributes['indent'] as int? ?? 0;

  Map<String, dynamic> _indentAttributes(BlockNode node) {
    final indent = _indentOf(node);
    return indent <= 0 ? const {} : {'indent': indent};
  }

  int _prevWordBoundary(String text, int offset) {
    // Defensive: a caret arriving from a stale selection may sit past the end
    // of the text, and indexing it raw throws.
    var i = offset.clamp(0, text.length) - 1;
    while (i > 0 && _isWhitespace(text[i - 1])) {
      i--;
    }
    while (i > 0 && !_isWhitespace(text[i - 1])) {
      i--;
    }
    return i;
  }

  int _nextWordBoundary(String text, int offset) {
    var i = offset.clamp(0, text.length);
    while (i < text.length && _isWhitespace(text[i])) {
      i++;
    }
    while (i < text.length && !_isWhitespace(text[i])) {
      i++;
    }
    return i;
  }

  bool _isWhitespace(String char) => char.trim().isEmpty;
}

/// Match for Spec 081 wrap autoformat ending at the caret.
final class _WrapAutoformatMatch {
  const _WrapAutoformatMatch({
    required this.openStart,
    required this.bodyStart,
    required this.bodyEnd,
    required this.closeEnd,
    required this.attributes,
  });

  final int openStart;
  final int bodyStart;
  final int bodyEnd;
  final int closeEnd;
  final InlineAttributes attributes;
}
