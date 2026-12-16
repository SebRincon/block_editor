// ignore_for_file: close_sinks

library;

import 'dart:async';
import 'dart:ui' show TextAffinity;

import 'package:block_editor/block_editor.dart';

/// Describes the structural change that occurred to the document.
enum ChangeType { insert, delete, update, move, replace }

/// Describes one high-level block operation inside a document change.
enum BlockOperationType { insert, delete, update, move, replace }

/// Structured operation data emitted with [DocumentChange].
///
/// This is intentionally higher-level than text offsets. It records the block
/// operation that occurred so Markdown save paths can later derive focused
/// source patches instead of treating every mutation as a whole-document
/// rewrite.
final class BlockDocumentOperation {
  /// Creates a structured block operation record.
  const BlockDocumentOperation({
    required this.type,
    this.blockId,
    this.before,
    this.after,
    this.fromIndex,
    this.toIndex,
  });

  /// Operation kind.
  final BlockOperationType type;

  /// Primary affected block id, when the operation targets a single block.
  final String? blockId;

  /// Block state before the operation, when available.
  final BlockNode? before;

  /// Block state after the operation, when available.
  final BlockNode? after;

  /// Root index before the operation, when relevant.
  final int? fromIndex;

  /// Root index after the operation, when relevant.
  final int? toIndex;
}

/// Carries a document mutation event emitted by [BlockController.changes].
///
/// Every mutation that modifies document structure produces one
/// [DocumentChange]. Selection changes are emitted separately on
/// [BlockController.selectionStream] and do not produce a [DocumentChange].
final class DocumentChange {
  /// Creates a [DocumentChange] of the given [type] for [document].
  const DocumentChange({
    required this.type,
    required this.document,
    this.affectedIds = const [],
    this.operations = const [],
  });

  /// The kind of structural mutation that occurred.
  final ChangeType type;

  /// The document state after the mutation.
  final BlockDocument document;

  /// The ids of blocks directly involved in the mutation.
  final List<String> affectedIds;

  /// Structured operation records for this mutation.
  final List<BlockDocumentOperation> operations;
}

/// One undo/redo stack entry: document bytes plus caret/selection.
final class _HistoryEntry {
  const _HistoryEntry(this.document, this.selection);

  final BlockDocument document;
  final EditorSelection selection;
}

/// The central state engine for a block editor document.
///
/// [BlockController] owns the [BlockDocument], the undo and redo stacks,
/// the current [EditorSelection], and the broadcast streams that the
/// rendering layer subscribes to.
///
/// Every document mutation is atomic: a snapshot is pushed to the undo stack,
/// a new document is built immutably, and a [DocumentChange] is emitted.
/// Selection mutations emit on [selectionStream] only and never push an undo
/// snapshot.
final class BlockController {
  /// Creates a [BlockController] optionally seeded with [document].
  ///
  /// [maxUndoSteps] caps the undo stack depth. Defaults to 100.
  ///
  /// [typingCoalesceWindow] merges consecutive [updateDelta] calls on the
  /// same block into one undo step when they arrive within this duration.
  BlockController({
    BlockDocument? document,
    int maxUndoSteps = 100,
    this.typingCoalesceWindow = const Duration(milliseconds: 500),
  }) : _document = document ?? BlockDocument.empty(),
       _maxUndoSteps = maxUndoSteps < 0 ? 0 : maxUndoSteps;

  /// Window for coalescing consecutive typing updates into one undo step.
  final Duration typingCoalesceWindow;

  BlockDocument _document;
  final int _maxUndoSteps;
  final _undoStack = <_HistoryEntry>[];
  final _redoStack = <_HistoryEntry>[];
  final _streamController = StreamController<DocumentChange>.broadcast();
  final _selectionStreamController =
      StreamController<EditorSelection>.broadcast();
  final _revealStreamController = StreamController<String>.broadcast();
  final _focusStreamController = StreamController<String>.broadcast();
  final _blockStreamControllers = <String, StreamController<BlockNode>>{};
  EditorSelection _selection = EditorSelection.none;

  int _batchDepth = 0;
  _HistoryEntry? _pendingBatch;
  String? _composingBlock;
  _HistoryEntry? _compositionStart;

  /// Whether platform text input has an active pre-edit.
  bool get isComposing => _composingBlock != null;

  /// Starts a single undo unit for an IME pre-edit, independent of delays.
  void beginComposition(String id) {
    if (_composingBlock == id) return;
    endComposition();
    _breakTypingCoalesce();
    _composingBlock = id;
    _compositionStart = _HistoryEntry(_document, _selection);
  }

  /// Ends IME grouping on commit, focus loss, or external replacement.
  void endComposition() {
    if (!isComposing) return;
    final start = _compositionStart!;
    _composingBlock = null;
    _compositionStart = null;
    _breakTypingCoalesce();
    // A cancelled pre-edit must leave the prior redo chain intact.
    if (start.document != _document) _remember(start);
  }

  DateTime? _lastTypingAt;
  (String, String?)? _lastTypingTarget;

  /// Emits a [DocumentChange] on every structural document mutation.
  ///
  /// Selection changes do not appear on this stream. Subscribe to
  /// [selectionStream] for selection updates.
  Stream<DocumentChange> get changes => _streamController.stream;

  /// Emits the new [EditorSelection] whenever the selection changes.
  ///
  /// Document mutations do not appear on this stream. Subscribe to [changes]
  /// for structural document updates.
  Stream<EditorSelection> get selectionStream =>
      _selectionStreamController.stream;

  // Session state survives lazy-list recycling and never changes Markdown.
  final _expandedToggles = <String>{};

  /// Whether the toggle was opened by the user or by navigation.
  bool toggleExpanded(String id) => _expandedToggles.contains(id);

  /// Sets the visible state of a toggle without recording a document edit.
  void setToggleExpanded(String id, bool expanded) {
    if (expanded) {
      _expandedToggles.add(id);
    } else {
      _expandedToggles.remove(id);
      final selection = _selection;
      if (selection is CollapsedSelection &&
          _ancestorIdsOf(selection.point.blockId).contains(id)) {
        collapseSelection(
          id,
          _document.findById(id)?.delta?.plainText.length ?? 0,
        );
      }
    }
  }

  /// Requests the editor shell to scroll a block into view (e.g. find match).
  Stream<String> get revealRequests => _revealStreamController.stream;

  /// Asks the rendering shell to scroll [blockId] into view.
  void revealBlock(String blockId) {
    if (!_revealStreamController.isClosed) {
      _expandedToggles.addAll(_ancestorIdsOf(blockId));
      _revealStreamController.add(blockId);
    }
  }

  /// Requests an embedded input (code fence, etc.) to take keyboard focus.
  Stream<String> get focusRequests => _focusStreamController.stream;

  /// Asks the block widget for [blockId] to claim primary input focus.
  ///
  /// Used after slash-insert of code/tables so the user can type immediately.
  void requestBlockFocus(String blockId) {
    if (!_focusStreamController.isClosed) {
      _focusStreamController.add(blockId);
    }
    revealBlock(blockId);
  }

  /// Monotonic counter bumped on every structural change.
  ///
  /// Agent clients pass it back as a precondition so an edit fails rather
  /// than applying to a document that moved under them.
  int get revision => _revision;
  int _revision = 0;

  /// The current document state.
  BlockDocument get document => _document;

  /// The current selection state.
  EditorSelection get selection => _selection;

  /// All block ids fully or partially covered by the current [selection].
  ///
  /// Returns an empty list when [selection] is [NoSelection].
  /// Returns a single id when [selection] is [CollapsedSelection].
  /// Returns all ids from the start block to the end block inclusive when
  /// [selection] is [ExpandedSelection].
  List<String> get selectedBlockIds {
    final sel = _selection;
    switch (sel) {
      case NoSelection():
        return [];
      case CollapsedSelection():
        return [sel.point.blockId];
      case ExpandedSelection():
        final ids = _document.flatten().map((b) => b.id).toList();
        final resolved = sel.resolveOrder(ids);
        final startIndex = ids.indexOf(resolved.start.blockId);
        final endIndex = ids.indexOf(resolved.end.blockId);
        if (startIndex == -1 || endIndex == -1) return [];
        return ids.sublist(startIndex, endIndex + 1);
    }
  }

  /// Returns a [Stream] that emits the updated [BlockNode] whenever the block
  /// identified by [blockId] changes.
  ///
  /// The stream is created on first access and reused for subsequent calls
  /// with the same [blockId]. It is closed automatically when the block is
  /// deleted from the document.
  ///
  /// Subscribers should cancel their subscription when the block widget is
  /// disposed to avoid receiving events after the widget is removed.
  Stream<BlockNode> streamForBlock(String blockId) {
    if (!_blockStreamControllers.containsKey(blockId)) {
      _blockStreamControllers[blockId] =
          StreamController<BlockNode>.broadcast();
    }
    return _blockStreamControllers[blockId]!.stream;
  }

  void _breakTypingCoalesce() {
    _lastTypingAt = null;
    _lastTypingTarget = null;
  }

  void _pushSnapshot() {
    // Capture selection at batch entry, but do not consume undo/redo for a
    // cancelled operation or a batch containing only cursor movements.
    if (_batchDepth > 0 && _pendingBatch == null) return;
    _breakTypingCoalesce();
    endComposition();
    _remember(_pendingBatch ?? _HistoryEntry(_document, _selection));
    _pendingBatch = null;
  }

  void _remember(_HistoryEntry entry) {
    _undoStack.add(entry);
    if (_undoStack.length > _maxUndoSteps) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  /// Runs [body] as a single undoable unit.
  ///
  /// Nested [runBatch] calls nest safely: only the outermost batch pushes a
  /// snapshot. Use for paste, multi-block transforms, and other compound
  /// edits that must undo atomically.
  void runBatch(void Function() body) {
    final isOuter = _batchDepth == 0;
    if (isOuter) {
      endComposition();
      _breakTypingCoalesce();
      _pendingBatch = _HistoryEntry(_document, _selection);
    }
    _batchDepth++;
    try {
      body();
    } finally {
      _batchDepth--;
      if (isOuter) {
        _pendingBatch = null;
        _breakTypingCoalesce();
      }
    }
  }

  void _emit(DocumentChange change) {
    _document = change.document;
    _revision++;
    _reconcileSelection();
    if (isComposing && _document.findById(_composingBlock!) == null) {
      endComposition();
    }
    _streamController.add(change);
    // Notify the changed blocks AND their ancestors. Only root blocks have
    // list items subscribed, so editing a nested child (a toggle's body)
    // would otherwise update the document with nothing repainting.
    final notified = <String>{};
    for (final id in change.affectedIds) {
      for (final target in [..._ancestorIdsOf(id), id]) {
        if (!notified.add(target)) continue;
        final node = _document.findById(target);
        final sc = _blockStreamControllers[target];
        if (sc == null || sc.isClosed || node == null) continue;
        sc.add(node);
      }
    }
  }

  /// Moves [id] so it sits directly before [targetId], at any depth.
  ///
  /// Unlike [move] (root indices only) this works across containers, so a
  /// block can be dragged into or out of a toggle. Refuses to move a
  /// container into its own subtree, which would detach it from the
  /// document.
  bool moveBefore(String id, String targetId) {
    if (id == targetId) return false;
    final node = _document.findById(id);
    final target = _document.findById(targetId);
    if (node == null || target == null) return false;
    // Dropping a container inside itself would orphan the whole subtree.
    if (_ancestorIdsOf(targetId).contains(id)) return false;

    _pushSnapshot();
    final without = _removeFromList(_document.blocks, id);
    final inserted = _insertRelativeToList(
      without,
      targetId,
      node,
      before: true,
    );
    if (inserted == null) return false;
    _emit(
      DocumentChange(
        type: ChangeType.move,
        document: _document.copyWith(blocks: inserted),
        affectedIds: [id, targetId],
        operations: [
          BlockDocumentOperation(
            type: BlockOperationType.move,
            blockId: id,
            before: node,
            after: node,
          ),
        ],
      ),
    );
    return true;
  }

  /// Id of the container directly holding [id], or null when [id] is a root
  /// block (or absent).
  String? parentIdOf(String id) {
    final path = _ancestorIdsOf(id);
    return path.isEmpty ? null : path.last;
  }

  /// The sibling list [id] belongs to: its parent's children, or the root
  /// blocks. Empty when [id] is not in the document.
  List<BlockNode> siblingsOf(String id) {
    final parentId = parentIdOf(id);
    if (parentId == null) {
      return _document.blocks.any((b) => b.id == id)
          ? _document.blocks
          : const [];
    }
    return _document.findById(parentId)?.children ?? const [];
  }

  /// Ids of every container holding [id], outermost first.
  List<String> _ancestorIdsOf(String id) {
    final path = <String>[];
    bool walk(List<BlockNode> nodes) {
      for (final node in nodes) {
        if (node.id == id) return true;
        if (node.children.isEmpty) continue;
        path.add(node.id);
        if (walk(node.children)) return true;
        path.removeLast();
      }
      return false;
    }

    return walk(_document.blocks) ? path : const [];
  }

  /// Keeps the caret inside the document after it changes.
  ///
  /// Edits (undo, host round-trips, block replacement) can shrink or remove
  /// the block a selection points at, leaving offsets past the end of the
  /// text. Downstream code indexes those offsets directly, so a stale caret
  /// surfaces as a RangeError — clamp instead, and drop selections whose
  /// blocks are gone.
  void _reconcileSelection() {
    final selection = _selection;
    if (selection is CollapsedSelection) {
      final next = _clampPoint(selection.point);
      if (next == null) {
        _selection = EditorSelection.none;
        _selectionStreamController.add(_selection);
      } else if (next != selection.point) {
        _selection = CollapsedSelection(next);
        _selectionStreamController.add(_selection);
      }
      return;
    }
    if (selection is ExpandedSelection) {
      final anchor = _clampPoint(selection.anchor);
      final focus = _clampPoint(selection.focus);
      if (anchor == null || focus == null) {
        _selection = EditorSelection.none;
        _selectionStreamController.add(_selection);
      } else if (anchor != selection.anchor || focus != selection.focus) {
        _selection = ExpandedSelection(anchor: anchor, focus: focus);
        _selectionStreamController.add(_selection);
      }
    }
  }

  /// Returns [point] clamped to its block's text, or null when the block is
  /// no longer in the document.
  SelectionPoint? _clampPoint(SelectionPoint point) {
    final node = _document.findById(point.blockId);
    if (node == null) return null;
    final length = node.delta?.plainText.length ?? 0;
    if (point.offset >= 0 && point.offset <= length) return point;
    return SelectionPoint(
      blockId: point.blockId,
      offset: point.offset.clamp(0, length),
      affinity: point.affinity,
    );
  }

  List<BlockNode> _replaceInList(
    List<BlockNode> nodes,
    String id,
    BlockNode Function(BlockNode) updater,
  ) {
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      if (node.id == id) return List.of(nodes)..[i] = updater(node);
      if (node.children.isEmpty) continue;
      final children = _replaceInList(node.children, id, updater);
      if (!identical(children, node.children)) {
        return List.of(nodes)..[i] = node.copyWith(children: children);
      }
    }
    return nodes;
  }

  List<BlockNode> _mergeAttributesInList(
    List<BlockNode> nodes,
    Map<String, Map<String, dynamic>> attributesById,
    List<String> affectedIds,
  ) {
    return nodes.map((node) {
      var updatedNode = node;
      final attributes = attributesById[node.id];
      if (attributes != null) {
        updatedNode = updatedNode.copyWith(
          attributes: {...updatedNode.attributes, ...attributes},
        );
        affectedIds.add(node.id);
      }
      if (updatedNode.children.isNotEmpty) {
        updatedNode = updatedNode.copyWith(
          children: _mergeAttributesInList(
            updatedNode.children,
            attributesById,
            affectedIds,
          ),
        );
      }
      return updatedNode;
    }).toList();
  }

  List<BlockNode> _removeFromList(List<BlockNode> nodes, String id) {
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      if (node.id == id) return List.of(nodes)..removeAt(i);
      if (node.children.isEmpty) continue;
      final children = _removeFromList(node.children, id);
      if (identical(children, node.children)) continue;
      final attributes = Map.of(node.attributes);
      if (node.type == BlockTypes.toggle && children.isEmpty) {
        // Never resurrect the legacy body after deleting the last child.
        attributes.remove('body');
      }
      return List.of(nodes)
        ..[i] = node.copyWith(children: children, attributes: attributes);
    }
    return nodes;
  }

  /// Inserts [node] at [index] in the root block list.
  ///
  /// Throws [RangeError] if [index] is out of bounds.
  void insertAt(int index, BlockNode node) {
    RangeError.checkValueInInterval(index, 0, _document.blocks.length, 'index');
    _pushSnapshot();
    final updated = List.of(_document.blocks)..insert(index, node);
    _emit(
      DocumentChange(
        type: ChangeType.insert,
        document: _document.copyWith(blocks: updated),
        affectedIds: [node.id],
        operations: [
          BlockDocumentOperation(
            type: BlockOperationType.insert,
            blockId: node.id,
            after: node,
            toIndex: index,
          ),
        ],
      ),
    );
  }

  /// Appends [node] after the last root block.
  void append(BlockNode node) => insertAt(_document.blocks.length, node);

  /// Inserts [node] immediately after the block identified by [afterId].
  ///
  /// Throws [StateError] if no root block with [afterId] exists.
  void insertAfter(String afterId, BlockNode node) {
    final index = _document.blocks.indexWhere((b) => b.id == afterId);
    if (index == -1) throw StateError('No root block with id $afterId');
    insertAt(index + 1, node);
  }

  /// Inserts [node] next to [anchorId] inside the same parent list.
  ///
  /// Unlike [insertAfter] this works at any depth, so Enter inside a toggle's
  /// child creates a sibling child instead of a root-level block. Returns
  /// false when [anchorId] is not in the document.
  bool insertSibling(String anchorId, BlockNode node, {bool before = false}) {
    final updated = _insertRelativeToList(
      _document.blocks,
      anchorId,
      node,
      before: before,
    );
    if (updated == null) return false;
    _pushSnapshot();
    _emit(
      DocumentChange(
        type: ChangeType.insert,
        document: _document.copyWith(blocks: updated),
        affectedIds: [node.id],
        operations: [
          BlockDocumentOperation(
            type: BlockOperationType.insert,
            blockId: node.id,
            after: node,
          ),
        ],
      ),
    );
    return true;
  }

  /// Returns [nodes] with [node] inserted beside [anchorId] at any depth, or
  /// null when [anchorId] is not present in this subtree.
  static List<BlockNode>? _insertRelativeToList(
    List<BlockNode> nodes,
    String anchorId,
    BlockNode node, {
    required bool before,
  }) {
    final index = nodes.indexWhere((n) => n.id == anchorId);
    if (index >= 0) {
      return List.of(nodes)..insert(before ? index : index + 1, node);
    }
    for (var i = 0; i < nodes.length; i++) {
      final child = nodes[i];
      if (child.children.isEmpty) continue;
      final updatedChildren = _insertRelativeToList(
        child.children,
        anchorId,
        node,
        before: before,
      );
      if (updatedChildren == null) continue;
      final list = List.of(nodes);
      list[i] = child.copyWith(children: updatedChildren);
      return list;
    }
    return null;
  }

  /// Appends [node] to [parentId]'s children.
  ///
  /// Returns false when [parentId] is not in the document.
  bool appendChild(String parentId, BlockNode node) {
    final parent = _document.findById(parentId);
    if (parent == null) return false;
    _pushSnapshot();
    final updated = _replaceInList(
      _document.blocks,
      parentId,
      (current) => current.copyWith(children: [...current.children, node]),
    );
    _emit(
      DocumentChange(
        type: ChangeType.insert,
        document: _document.copyWith(blocks: updated),
        affectedIds: [node.id, parentId],
        operations: [
          BlockDocumentOperation(
            type: BlockOperationType.insert,
            blockId: node.id,
            after: node,
          ),
        ],
      ),
    );
    return true;
  }

  /// Removes the block identified by [id] from the document.
  ///
  /// Does nothing if no block with [id] exists. Closes and removes the
  /// per-block stream for [id] if one is open.
  void delete(String id) {
    final index = _document.blocks.indexWhere((block) => block.id == id);
    final deleted = _document.findById(id);
    if (deleted == null) return;
    _pushSnapshot();
    final updated = _removeFromList(_document.blocks, id);
    _emit(
      DocumentChange(
        type: ChangeType.delete,
        document: _document.copyWith(blocks: updated),
        affectedIds: [id],
        operations: [
          BlockDocumentOperation(
            type: BlockOperationType.delete,
            blockId: id,
            before: deleted,
            fromIndex: index < 0 ? null : index,
          ),
        ],
      ),
    );
    final sc = _blockStreamControllers.remove(id);
    if (sc != null && !sc.isClosed) sc.close();
  }

  /// Replaces the block identified by [id] with [updatedNode].
  ///
  /// Does nothing if no block with [id] exists.
  ///
  /// When [recordUndo] is false, the mutation is folded into the previous
  /// undo step (used for typing coalesce).
  void update(String id, BlockNode updatedNode, {bool recordUndo = true}) {
    final before = _document.findById(id);
    if (before == null || before == updatedNode) return;
    if (recordUndo) _pushSnapshot();
    final updated = _replaceInList(_document.blocks, id, (_) => updatedNode);
    _emit(
      DocumentChange(
        type: ChangeType.update,
        document: _document.copyWith(blocks: updated),
        affectedIds: [id],
        operations: [
          BlockDocumentOperation(
            type: BlockOperationType.update,
            blockId: id,
            before: before,
            after: updatedNode,
          ),
        ],
      ),
    );
  }

  /// Replaces the [TextDelta] of the block identified by [id].
  ///
  /// Consecutive typing updates on the same block within
  /// [typingCoalesceWindow] share one undo snapshot.
  void updateDelta(String id, TextDelta delta) {
    final node = _document.findById(id);
    if (node == null) return;
    if (node.delta == delta) return;
    _recordTyping(id, null);
    update(id, node.copyWith(delta: delta), recordUndo: false);
  }

  void _recordTyping(String id, String? field) {
    if (_composingBlock == id) return;
    final now = DateTime.now();
    final coalesce =
        _batchDepth == 0 &&
        _lastTypingTarget == (id, field) &&
        _lastTypingAt != null &&
        now.difference(_lastTypingAt!) < typingCoalesceWindow;
    if (!coalesce) _pushSnapshot();
    _lastTypingAt = now;
    _lastTypingTarget = (id, field);
  }

  /// Merges [attributes] into the block attributes of the block identified
  /// by [id]. Existing keys not present in [attributes] are preserved.
  ///
  /// Pass [typingField] for continuous typing in the same embedded title or
  /// table cell. Structural operations omit it and always start a new step.
  void updateAttributes(
    String id,
    Map<String, dynamic> attributes, {
    String? typingField,
  }) {
    final node = _document.findById(id);
    if (node == null) return;
    final next = node.copyWith(attributes: {...node.attributes, ...attributes});
    if (node == next) return;
    if (typingField != null) _recordTyping(id, typingField);
    update(id, next, recordUndo: typingField == null);
  }

  /// Merges attributes into several blocks as a single undoable mutation.
  ///
  /// Unknown block ids are ignored. Existing keys not present in each block's
  /// attribute patch are preserved.
  void updateAttributesForBlocks(
    Map<String, Map<String, dynamic>> attributesById,
  ) {
    if (attributesById.isEmpty) return;
    final affectedIds = <String>[];
    final updated = _mergeAttributesInList(
      _document.blocks,
      attributesById,
      affectedIds,
    );
    if (affectedIds.isEmpty) return;
    final updatedDocument = _document.copyWith(blocks: updated);
    _pushSnapshot();
    _emit(
      DocumentChange(
        type: ChangeType.update,
        document: updatedDocument,
        affectedIds: affectedIds,
        operations: [
          for (final id in affectedIds)
            BlockDocumentOperation(
              type: BlockOperationType.update,
              blockId: id,
              before: _document.findById(id),
              after: updatedDocument.findById(id),
            ),
        ],
      ),
    );
  }

  /// Changes the type of the block identified by [id] to [type].
  ///
  /// Uses content-preserving attribute remapping ([mapTurnInto]) for
  /// text-like blocks (Spec 081). Unsupported pairs are no-ops.
  void transformType(String id, String type) {
    final node = _document.findById(id);
    if (node == null) return;
    if (node.type == type) return;
    if (node.children.isNotEmpty || !canTurnInto(node.type, type)) return;
    update(id, mapTurnInto(node, type));
  }

  /// Applies [attributes] to the inline range [[start], [end]) within the
  /// block identified by [id].
  void applyInlineAttributes(
    String id,
    int start,
    int end,
    InlineAttributes attributes,
  ) {
    final node = _document.findById(id);
    if (node == null || node.delta == null) return;
    update(
      id,
      node.copyWith(delta: node.delta!.applyAttributes(start, end, attributes)),
    );
  }

  /// Moves the root block identified by [id] to [newIndex].
  ///
  /// Throws [StateError] if [id] does not identify a root-level block.
  void move(String id, int newIndex) {
    final currentIndex = _document.blocks.indexWhere((b) => b.id == id);
    if (currentIndex == -1) {
      throw StateError('Block $id is not a root-level block');
    }
    _pushSnapshot();
    final list = List.of(_document.blocks);
    final node = list.removeAt(currentIndex);
    final targetIndex = newIndex.clamp(0, list.length);
    list.insert(targetIndex, node);
    _emit(
      DocumentChange(
        type: ChangeType.move,
        document: _document.copyWith(blocks: list),
        affectedIds: [id],
        operations: [
          BlockDocumentOperation(
            type: BlockOperationType.move,
            blockId: id,
            before: node,
            after: node,
            fromIndex: currentIndex,
            toIndex: targetIndex,
          ),
        ],
      ),
    );
  }

  /// Inserts a copy of the block identified by [blockId] immediately below it.
  ///
  /// The duplicate is a new [BlockNode] with a fresh UUID, identical type,
  /// attributes, children, and delta to the original. Does nothing when
  /// no block with [blockId] exists in the document.
  void duplicate(String blockId) {
    final original = document.findById(blockId);
    if (original == null) return;
    BlockNode clone(BlockNode block) => BlockNode(
      type: block.type,
      attributes: block.attributes,
      children: block.children.map(clone).toList(),
      delta: block.delta,
    );
    insertSibling(blockId, clone(original));
  }

  /// Whether the undo stack has any steps to revert.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Whether the redo stack has any steps to re-apply.
  bool get canRedo => _redoStack.isNotEmpty;

  /// Reverts the most recent document mutation and restores selection.
  ///
  /// Does nothing when [canUndo] is false.
  void undo() {
    endComposition();
    if (!canUndo) return;
    _restore(_undoStack, _redoStack);
  }

  /// Re-applies the most recently undone mutation and restores selection.
  void redo() {
    endComposition();
    if (!canRedo) return;
    _restore(_redoStack, _undoStack);
  }

  void _restore(List<_HistoryEntry> from, List<_HistoryEntry> to) {
    _breakTypingCoalesce();
    to.add(_HistoryEntry(_document, _selection));
    final restored = from.removeLast();
    _selection = restored.selection;
    _emit(
      DocumentChange(
        type: ChangeType.replace,
        document: restored.document,
        operations: const [
          BlockDocumentOperation(type: BlockOperationType.replace),
        ],
      ),
    );
    if (restored.selection case CollapsedSelection(:final point)) {
      _expandedToggles.addAll(_ancestorIdsOf(point.blockId));
    }
    _selectionStreamController.add(_selection);
    _notifyAllBlockStreams();
  }

  void _notifyAllBlockStreams() {
    for (final block in _document.flatten()) {
      final sc = _blockStreamControllers[block.id];
      if (sc != null && !sc.isClosed) sc.add(block);
    }
  }

  /// Replaces the entire document with [newDocument].
  ///
  /// The replacement is undoable unless [recordUndo] is false. A changed
  /// non-undoable document becomes a new baseline (e.g. an external reload).
  void replaceDocument(BlockDocument newDocument, {bool recordUndo = true}) {
    if (identical(_document, newDocument)) return;
    endComposition();
    if (recordUndo) {
      _pushSnapshot();
    } else {
      _breakTypingCoalesce();
      _undoStack.clear();
      _redoStack.clear();
    }
    _emit(
      DocumentChange(
        type: ChangeType.replace,
        document: newDocument,
        operations: const [
          BlockDocumentOperation(type: BlockOperationType.replace),
        ],
      ),
    );
    _notifyAllBlockStreams();
  }

  /// Updates the current selection and emits on [selectionStream].
  ///
  /// Does not push an undo snapshot.
  void updateSelection(EditorSelection selection, {bool afterTyping = false}) {
    if (!afterTyping) _breakTypingCoalesce();
    if (selection is! CollapsedSelection ||
        selection.point.blockId != _composingBlock) {
      endComposition();
    }
    final previous = _selection;
    _selection = selection;
    _selectionStreamController.add(_selection);
    if (selection is CollapsedSelection &&
        (previous is! CollapsedSelection ||
            previous.point.blockId != selection.point.blockId)) {
      final id = selection.point.blockId;
      if (_ancestorIdsOf(
        id,
      ).any((parent) => !_expandedToggles.contains(parent))) {
        revealBlock(id);
      }
    }
  }

  /// Collapses the selection to a caret at [offset] inside [blockId].
  void collapseSelection(
    String blockId,
    int offset, {
    TextAffinity affinity = TextAffinity.downstream,
    bool afterTyping = false,
  }) {
    updateSelection(
      CollapsedSelection(
        SelectionPoint(blockId: blockId, offset: offset, affinity: affinity),
      ),
      afterTyping: afterTyping,
    );
  }

  /// Expands the selection to cover the entire document.
  ///
  /// Does nothing when the document has no blocks.
  void selectAll() {
    final flat = _document.flatten();
    if (flat.isEmpty) return;
    final first = flat.first;
    final last = flat.last;
    final lastOffset = last.delta?.plainText.length ?? 0;
    updateSelection(
      ExpandedSelection(
        anchor: SelectionPoint(blockId: first.id, offset: 0),
        focus: SelectionPoint(blockId: last.id, offset: lastOffset),
      ),
    );
  }

  /// Clears the selection, setting it to [EditorSelection.none].
  void clearSelection() {
    updateSelection(EditorSelection.none);
  }

  /// Returns all unique tag strings present anywhere in the current document.
  ///
  /// Walks every block's [TextDelta] and collects the [TagOp.tag] value from
  /// every [TagOp] encountered. The returned set preserves insertion order and
  /// contains no duplicates. The document is never modified by this call.
  Set<String> get tags {
    final result = <String>{};
    for (final block in _document.flatten()) {
      final delta = block.delta;
      if (delta == null) continue;
      for (final op in delta.ops) {
        if (op is TagOp) result.add(op.tag);
      }
    }
    return result;
  }

  /// Releases all stream resources.
  ///
  /// Call when the controller is no longer needed.
  void dispose() {
    _streamController.close();
    _selectionStreamController.close();
    _revealStreamController.close();
    _focusStreamController.close();
    for (final sc in _blockStreamControllers.values) {
      if (!sc.isClosed) sc.close();
    }
    _blockStreamControllers.clear();
  }
}
