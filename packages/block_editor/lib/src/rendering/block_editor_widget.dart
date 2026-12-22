library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:block_editor/block_editor.dart';
import 'editor_span_builder.dart';
import 'composition_scope.dart';
import 'table_reorder.dart';

/// Selection / IME chrome shared to block items without rebuilding the list.
@immutable
final class _BlockChrome {
  const _BlockChrome({required this.selection, required this.composing});

  final EditorSelection selection;
  final TextRange composing;

  static const empty = _BlockChrome(
    selection: EditorSelection.none,
    composing: TextRange.empty,
  );

  @override
  bool operator ==(Object other) {
    return other is _BlockChrome &&
        other.selection == selection &&
        other.composing == composing;
  }

  @override
  int get hashCode => Object.hash(selection, composing);
}

/// The root widget of the block editor.
///
/// [BlockEditorWidget] assembles the full rendering pipeline — block layout,
/// cursor, selection highlight, keyboard routing, scroll, IME input, the
/// context-sensitive formatting toolbar, and the slash command menu — on top
/// of a [BlockController] supplied by the caller.
///
/// The caller owns the [controller] and is responsible for calling
/// [BlockController.dispose] when it is no longer needed.
///
/// Setting [readOnly] to true switches the editor into a clean viewer mode.
/// All editing operations, keyboard shortcuts, IME input, and the formatting
/// toolbar are disabled.
///
/// ## Formatting toolbar display modes
///
/// The toolbar appears whenever the editor has an active [ExpandedSelection]
/// and [readOnly] is false. Its layout adapts to the available screen width
/// compared to [toolbarBreakpoint]:
///
/// - **Wide** (available width ≥ [toolbarBreakpoint]): the toolbar floats
///   above the selected block, horizontally centered and clamped to screen
///   edges.
/// - **Narrow / desktop**: the toolbar is pinned to the bottom of the
///   editor's own bounds.
///
/// ## Color picker
///
/// The toolbar includes text color and background color buttons. Their
/// behavior depends on [onColorPickerRequested]:
///
/// **Zero-config (default, [onColorPickerRequested] is null):**
/// ```dart
/// BlockEditorWidget(controller: controller)
/// ```
/// Tapping either color button opens a built-in 12-swatch palette popover
/// with a clear option. The palette is a private implementation detail of the
/// toolbar and is not part of the public API.
///
/// **Custom color picker ([onColorPickerRequested] is non-null):**
/// ```dart
/// BlockEditorWidget(
///   controller: controller,
///   onColorPickerRequested: (currentColor) async {
///     final picked = await showMyColorPicker(
///       context: context,
///       initialColor: currentColor,
///     );
///     return picked;
///   },
/// )
/// ```
/// The callback receives the current color of the first op in the selection
/// (may be null if no color is set) and must return a [Future<Color?>].
/// When the future resolves to a non-null [Color] that color is applied to
/// the selection. When it resolves to null no change is made. The built-in
/// palette is never shown when this callback is provided.
class BlockEditorWidget extends StatefulWidget {
  const BlockEditorWidget({
    super.key,
    required this.controller,
    this.focusNode,
    this.scrollController,
    this.readOnly = false,
    this.padding = const EdgeInsets.all(16),
    this.cursorColor,
    this.selectionColor,
    this.onCustomEvent,
    this.onInlineLinkActivated,
    this.variables = const {},
    this.toolbarBreakpoint = 768.0,
    this.showFormattingToolbar = true,
    this.markdownOnly = false,
    this.agentBlockId,
    this.onPasteText,
    this.slashCommandAllowlist,
    this.onColorPickerRequested,
    this.sourceEditingConfig,
    this.referenceActions,
    this.imageConfig,
    this.videoConfig,
    this.youTubeConfig,
    this.fileConfig,
    this.codeConfig,
    this.calloutConfig,
    this.linkConfig,
  });

  /// The controller that owns the document and selection state.
  final BlockController controller;

  /// Optional focus node used by the editor keyboard and IME pipeline.
  ///
  /// Supplying this lets hosts integrate the block editor into an existing
  /// focus system, for example a tab-level workbench focus handle.
  final FocusNode? focusNode;

  /// An optional scroll controller for the block list.
  final ScrollController? scrollController;

  /// When true the editor is in read-only viewer mode.
  final bool readOnly;

  /// Padding around the block list.
  final EdgeInsets padding;

  /// The color of the blinking cursor.
  final Color? cursorColor;

  /// The color of selection highlights.
  final Color? selectionColor;

  /// Called when a third-party block plugin emits a [CustomBlockEvent].
  final void Function(CustomBlockEvent)? onCustomEvent;

  /// Called when the user activates an inline markdown / wiki link.
  final ValueChanged<InlineLinkActivation>? onInlineLinkActivated;

  /// The variable resolution map for inline [VariableOp] embeds.
  final Map<String, String> variables;

  /// The screen width threshold in logical pixels that determines the
  /// formatting toolbar display mode. Defaults to 768.
  final double toolbarBreakpoint;

  /// Whether the editor owns and displays the floating formatting toolbar.
  ///
  /// Hosts that render [FormattingToolbarControls] in their own chrome can set
  /// this to false to avoid showing a duplicate floating toolbar.
  final bool showFormattingToolbar;

  /// Expose only actions that can be saved in a Markdown file.
  final bool markdownOnly;

  /// Paints a noninteractive agent marker beside this block. The host owns
  /// the lifetime of the signal and all edit permissions.
  final ValueListenable<String?>? agentBlockId;

  /// Restrict the slash palette to insertions of the given block types.
  final Set<String>? slashCommandAllowlist;

  /// Gives a host first refusal for paste commands.
  ///
  /// Return null to continue with the platform plain-text clipboard. Return a
  /// string to paste that value instead; an empty string claims the command
  /// without changing the document. This lets hosts turn clipboard images
  /// into managed Markdown references without exposing file paths here.
  final Future<String?> Function()? onPasteText;

  /// Optional callback invoked when the user taps a color button in the
  /// formatting toolbar.
  ///
  /// When null the built-in 12-swatch palette popover is shown. When
  /// non-null this callback is awaited and its returned [Color] is applied
  /// if non-null. See the class-level documentation for full usage details.
  final Future<Color?> Function(Color? currentColor)? onColorPickerRequested;

  /// Optional shared styling/highlighting for embedded source editors such as
  /// code fences, Mermaid source, math source, and raw Markdown blocks.
  final BlockSourceEditingConfig? sourceEditingConfig;

  /// Optional configuration for image blocks (local base directory, etc.).
  final ImageBlockConfig? imageConfig;

  /// File selection and opening provided by the host.
  final BlockReferenceActions? referenceActions;

  /// Optional configuration for video blocks.
  final VideoBlockConfig? videoConfig;

  /// Optional configuration for YouTube blocks.
  final YouTubeBlockConfig? youTubeConfig;

  /// Optional configuration for file blocks.
  final FileBlockConfig? fileConfig;

  /// Optional configuration for code blocks.
  final CodeBlockConfig? codeConfig;

  /// Optional configuration for callout blocks.
  final CalloutBlockConfig? calloutConfig;

  /// Optional configuration for link cards.
  final LinkBlockConfig? linkConfig;

  /// Current selected text in global coordinates, for a host toolbar.
  /// A recycled or off-screen row has no reliable anchor.
  static Rect? selectionAnchor(GlobalKey key) {
    final state = key.currentState;
    if (state is! _BlockEditorWidgetState) return null;
    final selection = state.widget.controller.selection;
    if (selection is! ExpandedSelection) return null;
    final range = selection.resolveOrder(
      state.widget.controller.document.flatten().map((b) => b.id).toList(),
    );
    final start = range.start;
    return state._glyphBounds(
      start.blockId,
      start.offset,
      start.blockId == range.end.blockId ? range.end.offset : start.offset + 1,
    );
  }

  @override
  State<BlockEditorWidget> createState() => _BlockEditorWidgetState();
}

class _BlockEditorWidgetState extends State<BlockEditorWidget>
    implements TextInputClient {
  late StreamSubscription<DocumentChange> _changesSub;
  late StreamSubscription<EditorSelection> _selectionSub;
  late StreamSubscription<String> _revealSub;
  late FocusNode _focusNode;
  late bool _ownsFocusNode;
  late EditorEditingOperations _ops;
  late KeyboardShortcutHandler _shortcuts;
  final GlobalKey _editorKey = GlobalKey();
  final Map<String, GlobalKey> _blockKeys = {};
  final OverlayPortalController _toolbarController = OverlayPortalController();
  final OverlayPortalController _slashMenuController =
      OverlayPortalController();
  final GlobalKey<SlashCommandMenuState> _slashMenuKey =
      GlobalKey<SlashCommandMenuState>();
  final OverlayPortalController _actionMenuController =
      OverlayPortalController();
  ScrollController? _internalScrollController;
  TextInputConnection? _inputConnection;
  int? _viewId;
  TextRange _composingRange = TextRange.empty;
  bool _toolbarVisible = false;
  bool _slashMenuVisible = false;
  String? _slashTriggerBlockId;
  int _slashTriggerOffset = 0;
  bool _actionMenuVisible = false;
  String? _actionMenuBlockId;
  Offset _actionMenuPosition = Offset.zero;
  int? _selectionPointer;
  Offset? _selectionPointerStart;
  SelectionPoint? _selectionDragAnchor;
  bool _selectionDragActive = false;
  int _embeddedInputFocusDepth = 0;

  /// Multi-click tracking for double-click word / triple-click block select.
  DateTime? _lastClickAt;
  Offset? _lastClickPosition;
  int _clickCount = 0;
  DateTime? _multiClickSelectionAt;

  /// Sticky horizontal caret position for visual-line ↑/↓ (logical px).
  double? _desiredCaretX;

  int _revealGeneration = 0;

  /// Selection/composing without rebuilding every list child via [setState].
  final ValueNotifier<_BlockChrome> _chrome = ValueNotifier<_BlockChrome>(
    _BlockChrome.empty,
  );

  ScrollController get _scrollController =>
      widget.scrollController ?? _internalScrollController!;

  void _publishChrome({EditorSelection? selection, TextRange? composing}) {
    final next = _BlockChrome(
      selection: selection ?? widget.controller.selection,
      composing: composing ?? _composingRange,
    );
    final changed = _chrome.value != next;
    if (!changed) return;
    _chrome.value = next;
  }

  KeyboardShortcutHandler _createShortcutHandler() {
    return KeyboardShortcutHandler(
      controller: widget.controller,
      ops: _ops,
      keymap: widget.markdownOnly
          ? EditorKeymap(
              bindings: EditorKeymap.standard.bindings.where(
                (b) => b.commandId != EditorCommandIds.formatUnderline,
              ),
            )
          : EditorKeymap.standard,
      commandRegistry: _createCommandRegistry(),
      onPostCommand: _handlePostCommand,
    );
  }

  EditorCommandRegistry _createCommandRegistry() {
    return EditorCommandRegistry([
      EditorCommand(
        id: EditorCommandIds.moveToLineStart,
        title: 'Move To Visual Line Start',
        category: 'Navigation',
        execute: (_) {
          _desiredCaretX = null;
          _moveToVisualLineBoundary(end: false, expand: false);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.moveToLineEnd,
        title: 'Move To Visual Line End',
        category: 'Navigation',
        execute: (_) {
          _desiredCaretX = null;
          _moveToVisualLineBoundary(end: true, expand: false);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.extendSelectionToLineStart,
        title: 'Extend Selection To Visual Line Start',
        category: 'Selection',
        execute: (_) {
          _desiredCaretX = null;
          _moveToVisualLineBoundary(end: false, expand: true);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.extendSelectionToLineEnd,
        title: 'Extend Selection To Visual Line End',
        category: 'Selection',
        execute: (_) {
          _desiredCaretX = null;
          _moveToVisualLineBoundary(end: true, expand: true);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.moveLineUp,
        title: 'Move Visual Line Up',
        category: 'Navigation',
        execute: (_) {
          _moveVisualLine(down: false, expand: false);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.moveLineDown,
        title: 'Move Visual Line Down',
        category: 'Navigation',
        execute: (_) {
          _moveVisualLine(down: true, expand: false);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.extendSelectionUp,
        title: 'Extend Selection Visual Line Up',
        category: 'Selection',
        execute: (_) {
          _moveVisualLine(down: false, expand: true);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.extendSelectionDown,
        title: 'Extend Selection Visual Line Down',
        category: 'Selection',
        execute: (_) {
          _moveVisualLine(down: true, expand: true);
          return const EditorCommandResult.handled();
        },
      ),
      EditorCommand(
        id: EditorCommandIds.formatLink,
        title: 'Add Link',
        category: 'Formatting',
        execute: (_) {
          unawaited(_promptAndApplyLink());
          return const EditorCommandResult.handled();
        },
      ),
      ...EditorCommands.standard,
    ]);
  }

  @override
  void initState() {
    super.initState();
    _ops = EditorEditingOperations(widget.controller);
    _shortcuts = _createShortcutHandler();
    _ownsFocusNode = widget.focusNode == null;
    _focusNode = widget.focusNode ?? FocusNode();
    _focusNode.addListener(_onFocusChange);
    if (widget.scrollController == null) {
      _internalScrollController = ScrollController();
    }
    _publishChrome();
    _changesSub = widget.controller.changes.listen((change) {
      if (!mounted) return;
      // Structural inserts/deletes need a list rebuild; per-block text updates
      // already flow through streamForBlock without parent setState.
      if (change.type != ChangeType.update) {
        setState(() {});
      }
      _ensureIMEConnectionForSelection();
      _syncIMEState();
    });
    _selectionSub = widget.controller.selectionStream.listen((sel) {
      if (!mounted) return;
      // Critical: do NOT setState the whole list on caret/selection moves.
      _publishChrome(selection: sel);
      _ensureIMEConnectionForSelection();
      _syncIMEState();
      _updateToolbarVisibility(sel);
    });
    _revealSub = widget.controller.revealRequests.listen(_revealBlock);
    _updateToolbarVisibility(widget.controller.selection);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ensureIMEConnectionForSelection();
      _syncIMEState();
    });
  }

  // A lazy ListView has no context for a distant match. Seek towards its
  // root using the currently mounted window, then align the actual target.
  // Each new request cancels earlier attempts (e.g. rapid Find Next).
  void _revealBlock(String blockId) {
    final generation = ++_revealGeneration;
    final controller = widget.controller;
    var rootId = blockId;
    while (true) {
      final parent = controller.parentIdOf(rootId);
      if (parent == null) break;
      rootId = parent;
    }
    if (rootId != blockId) setState(() {});
    void seek(int attempt) {
      if (!mounted ||
          widget.controller != controller ||
          generation != _revealGeneration ||
          !_scrollController.hasClients) {
        return;
      }
      final ctx =
          _blockKeys[blockId]?.currentContext ??
          _blockKeys[rootId]?.currentContext;
      if (ctx != null) {
        unawaited(Scrollable.ensureVisible(ctx, alignment: .25));
        return;
      }
      if (attempt >= 12) return;
      final blocks = controller.document.blocks;
      final index = blocks.indexWhere((b) => b.id == rootId);
      if (index == -1) return;
      final position = _scrollController.position;
      final upper = position.maxScrollExtent;
      var estimate = upper * index / math.max(1, blocks.length - 1);
      if (attempt > 0) {
        final first = blocks.indexWhere(
          (b) => _blockKeys[b.id]?.currentContext != null,
        );
        final last = blocks.lastIndexWhere(
          (b) => _blockKeys[b.id]?.currentContext != null,
        );
        if (first >= 0) {
          final average = (upper + position.viewportDimension) / blocks.length;
          final distance = index < first ? index - first : index - last;
          estimate = position.pixels + distance * average;
        }
      }
      _scrollController.jumpTo(estimate.clamp(0.0, upper));
      WidgetsBinding.instance.addPostFrameCallback((_) => seek(attempt + 1));
      WidgetsBinding.instance.scheduleFrame();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => seek(0));
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void didUpdateWidget(BlockEditorWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.markdownOnly != widget.markdownOnly) {
      _shortcuts = _createShortcutHandler();
    }
    if (oldWidget.readOnly != widget.readOnly && widget.readOnly) {
      _closeIMEConnection();
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.endComposition();
      _composingRange = TextRange.empty;
      _ops = EditorEditingOperations(widget.controller);
      _shortcuts = _createShortcutHandler();
      _changesSub.cancel();
      _selectionSub.cancel();
      _revealSub.cancel();
      _changesSub = widget.controller.changes.listen((change) {
        if (!mounted) return;
        if (change.type != ChangeType.update) {
          setState(() {});
        }
        _ensureIMEConnectionForSelection();
        _syncIMEState();
      });
      _selectionSub = widget.controller.selectionStream.listen((sel) {
        if (!mounted) return;
        _publishChrome(selection: sel);
        _ensureIMEConnectionForSelection();
        _syncIMEState();
        _updateToolbarVisibility(sel);
      });
      _revealSub = widget.controller.revealRequests.listen(_revealBlock);
      _publishChrome();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      _focusNode.removeListener(_onFocusChange);
      if (_ownsFocusNode) _focusNode.dispose();
      _ownsFocusNode = widget.focusNode == null;
      _focusNode = widget.focusNode ?? FocusNode();
      _focusNode.addListener(_onFocusChange);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _ensureIMEConnectionForSelection();
        _syncIMEState();
      });
    }
    if (oldWidget.scrollController != widget.scrollController) {
      if (widget.scrollController == null &&
          _internalScrollController == null) {
        _internalScrollController = ScrollController();
      } else if (widget.scrollController != null) {
        _internalScrollController?.dispose();
        _internalScrollController = null;
      }
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.readOnly != widget.readOnly ||
        oldWidget.showFormattingToolbar != widget.showFormattingToolbar) {
      _updateToolbarVisibility(widget.controller.selection);
    }
  }

  @override
  void dispose() {
    _changesSub.cancel();
    _selectionSub.cancel();
    _revealSub.cancel();
    _focusNode.removeListener(_onFocusChange);
    if (_ownsFocusNode) _focusNode.dispose();
    _inputConnection?.close();
    _internalScrollController?.dispose();
    widget.controller.endComposition();
    _chrome.dispose();
    super.dispose();
  }

  void _updateToolbarVisibility(EditorSelection sel) {
    if (widget.readOnly || !widget.showFormattingToolbar) {
      if (_toolbarVisible) {
        _toolbarController.hide();
        setState(() => _toolbarVisible = false);
      }
      return;
    }
    final shouldShow = sel is ExpandedSelection;
    if (shouldShow && !_toolbarVisible) {
      _toolbarController.show();
      setState(() => _toolbarVisible = true);
    } else if (!shouldShow && _toolbarVisible) {
      _toolbarController.hide();
      setState(() => _toolbarVisible = false);
    }
  }

  void _handleSelectionPointerDown(PointerDownEvent event) {
    if (widget.readOnly) return;
    // Code/table TextFields own intra-block selection; do not start a
    // document drag while an embedded editor is focused.
    if (_embeddedInputFocusDepth > 0) return;
    if ((event.buttons & kPrimaryButton) == 0) return;
    final point = _selectionPointAtGlobal(event.position, requireTextHit: true);
    if (point == null) return;
    // Never anchor a document drag on a structural block — those surfaces
    // use their own TextField selection for word/range picks.
    final pointNode = widget.controller.document.findById(point.blockId);
    if (pointNode != null && _usesBlockLevelSelection(pointNode.type)) {
      return;
    }

    final now = DateTime.now();
    final lastAt = _lastClickAt;
    final lastPos = _lastClickPosition;
    final isMultiClick =
        lastAt != null &&
        lastPos != null &&
        now.difference(lastAt) < const Duration(milliseconds: 450) &&
        (lastPos - event.position).distance < 8;
    _clickCount = isMultiClick ? (_clickCount + 1).clamp(1, 3) : 1;
    _lastClickAt = now;
    _lastClickPosition = event.position;

    // Shift+click extends from the existing caret / selection anchor.
    if (HardwareKeyboard.instance.isShiftPressed) {
      final existing = widget.controller.selection;
      final SelectionPoint? extendAnchor = switch (existing) {
        final CollapsedSelection collapsed => collapsed.point,
        final ExpandedSelection expanded => expanded.anchor,
        _ => null,
      };
      if (extendAnchor != null) {
        widget.controller.updateSelection(
          ExpandedSelection(anchor: extendAnchor, focus: point),
        );
        _focusNode.requestFocus();
        _selectionPointer = event.pointer;
        _selectionPointerStart = event.position;
        _selectionDragAnchor = extendAnchor;
        _selectionDragActive = true;
        return;
      }
    }

    // Double-click → word, triple-click → whole block (VS Code / Notion).
    if (_clickCount == 2) {
      _ops.selectWordAt(point.blockId, point.offset);
      _multiClickSelectionAt = now;
      _focusNode.requestFocus();
      _selectionPointer = event.pointer;
      _selectionPointerStart = event.position;
      _selectionDragAnchor = point;
      _selectionDragActive = false;
      return;
    }
    if (_clickCount >= 3) {
      _ops.selectBlockContents(point.blockId);
      _multiClickSelectionAt = now;
      _focusNode.requestFocus();
      _selectionPointer = event.pointer;
      _selectionPointerStart = event.position;
      _selectionDragAnchor = point;
      _selectionDragActive = false;
      return;
    }

    _selectionPointer = event.pointer;
    _selectionPointerStart = event.position;
    _selectionDragAnchor = point;
    _selectionDragActive = false;
  }

  void _handleSelectionPointerMove(PointerMoveEvent event) {
    if (widget.readOnly) return;
    if (event.pointer != _selectionPointer) return;
    // If the user focused a code/table field mid-gesture, yield to it.
    if (_embeddedInputFocusDepth > 0) {
      _clearSelectionDrag();
      return;
    }
    if ((event.buttons & kPrimaryButton) == 0) {
      _clearSelectionDrag();
      return;
    }

    final anchor = _selectionDragAnchor;
    final start = _selectionPointerStart;
    if (anchor == null || start == null) return;
    if (!_selectionDragActive && (event.position - start).distance < 3.0) {
      return;
    }

    final focus = _selectionPointAtGlobal(
      event.position,
      requireTextHit: false,
    );
    if (focus == null) return;

    // Same-block drag on a structural surface is never a document selection —
    // the embedded field handles partial ranges. Multi-block inclusion of
    // structural blocks still works when the anchor is prose.
    if (anchor.blockId == focus.blockId) {
      final node = widget.controller.document.findById(anchor.blockId);
      if (node != null && _usesBlockLevelSelection(node.type)) {
        _clearSelectionDrag();
        return;
      }
    }

    _selectionDragActive = true;
    _focusNode.requestFocus();
    if (anchor.blockId == focus.blockId && anchor.offset == focus.offset) {
      widget.controller.collapseSelection(
        anchor.blockId,
        anchor.offset,
        affinity: anchor.affinity,
      );
      return;
    }

    widget.controller.updateSelection(
      ExpandedSelection(anchor: anchor, focus: focus),
    );
  }

  void _handleSelectionPointerUp(PointerUpEvent event) {
    if (event.pointer != _selectionPointer) return;
    // Single click without drag: place caret and take keyboard focus so
    // Cmd/Shift arrows work immediately (same as VS Code).
    if (!_selectionDragActive &&
        _selectionDragAnchor != null &&
        _clickCount == 1 &&
        !HardwareKeyboard.instance.isShiftPressed) {
      final anchor = _selectionDragAnchor!;
      widget.controller.collapseSelection(
        anchor.blockId,
        anchor.offset,
        affinity: anchor.affinity,
      );
      _focusNode.requestFocus();
    }
    _clearSelectionDrag();
  }

  void _handleSelectionPointerCancel(PointerCancelEvent event) {
    if (event.pointer == _selectionPointer) _clearSelectionDrag();
  }

  void _clearSelectionDrag() {
    _selectionPointer = null;
    _selectionPointerStart = null;
    _selectionDragAnchor = null;
    _selectionDragActive = false;
  }

  bool get _shouldIgnoreTapCollapse {
    final at = _multiClickSelectionAt;
    if (at == null) return false;
    return DateTime.now().difference(at) < const Duration(milliseconds: 500);
  }

  // Use the laid-out glyph so inline styles, prefixes, wrapped lines and
  // expanded variables all place the menu at the slash, even after filtering.
  Rect? _slashAnchor() {
    final id = _slashTriggerBlockId;
    if (id == null || _slashTriggerOffset < 1) return null;
    return _glyphBounds(id, _slashTriggerOffset - 1, _slashTriggerOffset);
  }

  Rect? _glyphBounds(String id, int start, int end) {
    final renderer = _findRichTextRenderer(id);
    if (renderer == null) return null;
    RenderParagraph? paragraph;
    void visit(RenderObject child) {
      if (paragraph != null) return;
      if (child is RenderParagraph) {
        paragraph = child;
      } else {
        child.visitChildren(visit);
      }
    }

    final root = renderer.context.findRenderObject();
    if (root == null) return null;
    visit(root);
    final text = paragraph;
    if (text == null || !text.hasSize) return null;
    int visual(int index) =>
        modelToVisualOffset(renderer.widget.delta, index, widget.variables);
    final boxes = text.getBoxesForSelection(
      TextSelection(baseOffset: visual(start), extentOffset: visual(end)),
    );
    if (boxes.isEmpty) return null;
    final box = boxes
        .map((b) => b.toRect())
        .reduce((a, b) => a.expandToInclude(b));
    return Rect.fromPoints(
      text.localToGlobal(box.topLeft),
      text.localToGlobal(box.bottomRight),
    );
  }

  void _showSlashMenu({required String blockId, required int triggerOffset}) {
    setState(() {
      _slashTriggerBlockId = blockId;
      _slashTriggerOffset = triggerOffset;
      _slashMenuVisible = true;
    });
    _slashMenuController.show();
  }

  void _hideSlashMenu() {
    if (!_slashMenuVisible) return;
    _slashMenuController.hide();
    setState(() {
      _slashMenuVisible = false;
      _slashTriggerBlockId = null;
      _slashTriggerOffset = 0;
    });
  }

  void _openMarkdownLink(InlineLinkActivation link) {
    if (link.target.startsWith('#')) {
      final slug = Uri.tryParse(link.target)?.fragment;
      if (slug != null) {
        final heading = TocBlockWidget.uniqueHeading(
          widget.controller.document,
          slug,
        );
        if (heading != null) {
          widget.controller.collapseSelection(heading.id, 0);
          widget.controller.revealBlock(heading.id);
          return;
        }
      }
    }
    widget.onInlineLinkActivated?.call(link);
  }

  void _showActionMenu(String blockId, Offset globalPosition) {
    setState(() {
      _actionMenuBlockId = blockId;
      _actionMenuPosition = globalPosition;
      _actionMenuVisible = true;
    });
    _actionMenuController.show();
  }

  void _hideActionMenu() {
    if (!_actionMenuVisible) return;
    _actionMenuController.hide();
    setState(() {
      _actionMenuVisible = false;
      _actionMenuBlockId = null;
      _actionMenuPosition = Offset.zero;
    });
  }

  /// Focuses the editor now and again after the frame settles.
  ///
  /// Insertion is usually triggered by tapping an affordance (the hover "+",
  /// a toggle's add-child). That tap can settle focus onto the button *after*
  /// this handler runs, leaving a new block that shows a caret but swallows
  /// typing. Re-requesting post-frame makes the editor win that race.
  void _focusEditorAfterInsert() {
    _focusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_focusNode.hasFocus) _focusNode.requestFocus();
    });
  }

  void _insertParagraphAfterBlock(String blockId) {
    final blocks = widget.controller.document.blocks;
    final index = blocks.indexWhere((block) => block.id == blockId);
    if (index < 0) return;
    final node = BlockNode(
      type: BlockTypes.paragraph,
      delta: TextDelta.empty(),
    );
    widget.controller.insertAt(index + 1, node);
    widget.controller.collapseSelection(node.id, 0);
    _focusEditorAfterInsert();
  }

  /// Builds a nested child block with the same chrome as a root block.
  ///
  /// Container blocks (toggles) delegate here so children behave like
  /// ordinary blocks: their own caret and selection via [_BlockItemWidget],
  /// plus the hover drag handle with its add-block and action-menu
  /// affordances.
  Widget _buildNestedBlock(BlockNode node, int number) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final transient = node.type == BlockTypes.numberedList
        ? node.copyWith(attributes: {...node.attributes, 'number': number})
        : node;
    final item = _BlockItemWidget(
      key: _keyForBlock(node.id),
      agentBlockId: widget.agentBlockId,
      editorFocusNode: _focusNode,
      initialNode: transient,
      controller: widget.controller,
      chromeListenable: _chrome,
      paintSelectionOverContent: _usesBlockLevelSelection(node.type),
      cursorColor: widget.cursorColor ?? editorTheme.cursor,
      selectionColor: blockEditorSelectionFill(
        widget.selectionColor ?? editorTheme.selection,
      ),
      onEvent: _handleEvent,
    );
    if (widget.readOnly) return item;
    // Drag identity is the block id, so nested blocks drag and accept drops
    // exactly like root blocks. index is unused by the id-based path.
    return BlockDropTarget(
      index: -1,
      blockId: node.id,
      onEvent: _handleEvent,
      totalBlocks: widget.controller.document.blocks.length,
      blockIdResolver: (_) => null,
      child: BlockDragHandle(
        index: -1,
        blockId: node.id,
        onEvent: _handleEvent,
        readOnly: widget.readOnly,
        onActionMenuRequested: _showActionMenu,
        onAddBlockRequested: () => _insertNestedBlockAfter(node.id),
        feedbackWidget: BlockGhost(node: node, width: _dragGhostMaxWidth()),
        child: item,
      ),
    );
  }

  /// Adds a sibling paragraph after a nested block and focuses it.
  void _insertNestedBlockAfter(String blockId) {
    final node = BlockNode(
      type: BlockTypes.paragraph,
      delta: TextDelta.empty(),
    );
    if (widget.controller.insertSibling(blockId, node)) {
      widget.controller.collapseSelection(node.id, 0);
      _focusEditorAfterInsert();
    }
  }

  GlobalKey _keyForBlock(String blockId) =>
      _blockKeys.putIfAbsent(blockId, () => GlobalKey());

  GlobalKey? _anchorKeyForSelection() {
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection) return null;
    return _blockKeys[sel.anchor.blockId];
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus) {
      _openIMEConnection();
    } else {
      _closeIMEConnection();
    }
  }

  TextInputConfiguration _imeConfiguration() {
    // The IME session must be bound to the hosting view: in multi-view
    // embeddings the implicit view can lack a native window, and a config
    // without viewId attaches the platform text input there — keystrokes
    // then never reach the editor.
    _viewId = View.maybeOf(context)?.viewId;
    return TextInputConfiguration(
      viewId: _viewId,
      inputType: TextInputType.multiline,
      inputAction: TextInputAction.newline,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final connection = _inputConnection;
    if (connection != null &&
        connection.attached &&
        View.maybeOf(context)?.viewId != _viewId) {
      connection.updateConfig(_imeConfiguration());
    }
  }

  void _openIMEConnection() {
    if (widget.readOnly || _embeddedInputFocusDepth > 0) return;
    final sel = widget.controller.selection;
    if (sel is! CollapsedSelection) return;
    _inputConnection?.close();
    _inputConnection = TextInput.attach(this, _imeConfiguration());
    _inputConnection!.show();
    _syncIMEState();
  }

  void _ensureIMEConnectionForSelection() {
    if (!_focusNode.hasFocus) return;
    if (widget.readOnly || _embeddedInputFocusDepth > 0) return;
    if (widget.controller.selection is! CollapsedSelection) return;
    final connection = _inputConnection;
    if (connection != null && connection.attached) return;
    _openIMEConnection();
  }

  void _closeIMEConnection() {
    _inputConnection?.close();
    _inputConnection = null;
    if (!mounted) return;
    widget.controller.endComposition();
    _composingRange = TextRange.empty;
    _publishChrome(composing: TextRange.empty);
  }

  void _syncIMEState() {
    if (_embeddedInputFocusDepth > 0) return;
    if (!widget.controller.isComposing && _composingRange.isValid) {
      _composingRange = TextRange.empty;
      _publishChrome();
    }
    final connection = _inputConnection;
    if (connection == null || !connection.attached) return;
    final sel = widget.controller.selection;
    if (sel is! CollapsedSelection) return;
    final node = widget.controller.document.findById(sel.point.blockId);
    if (node == null) return;
    final text = node.delta?.plainText ?? '';
    final offset = sel.point.offset.clamp(0, text.length);
    connection.setEditingState(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: offset),
        composing: _composingRange,
      ),
    );
  }

  @override
  void updateEditingValue(TextEditingValue value) {
    if (widget.readOnly || _embeddedInputFocusDepth > 0) return;
    final sel = widget.controller.selection;
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final node = widget.controller.document.findById(blockId);
    if (node == null) return;
    final currentText = node.delta?.plainText ?? '';
    final newText = value.text;
    final composing =
        value.isComposingRangeValid && !value.composing.isCollapsed;
    if (composing) widget.controller.beginComposition(blockId);
    if (newText != currentText) {
      _applyTextChange(
        blockId,
        currentText,
        newText,
        value.selection.baseOffset,
        value.selection.affinity,
      );
    }
    if (!mounted) return;
    if (!composing) widget.controller.endComposition();
    if (newText == currentText &&
        value.selection.isValid &&
        value.selection.extentOffset <= newText.length &&
        value.selection.extentOffset != sel.point.offset) {
      widget.controller.collapseSelection(
        blockId,
        value.selection.extentOffset,
        afterTyping: composing,
        affinity: value.selection.affinity,
      );
    }
    final range = composing ? value.composing : TextRange.empty;
    if (_composingRange == range) return;
    _composingRange = range;
    _publishChrome();
  }

  void _applyTextChange(
    String blockId,
    String currentText,
    String newText,
    int newCursorOffset,
    TextAffinity affinity,
  ) {
    final node = widget.controller.document.findById(blockId);
    if (node == null) return;
    final delta = node.delta ?? TextDelta.empty();

    int prefixLen = 0;
    while (prefixLen < currentText.length &&
        prefixLen < newText.length &&
        currentText[prefixLen] == newText[prefixLen]) {
      prefixLen++;
    }
    int suffixLen = 0;
    while (suffixLen < currentText.length - prefixLen &&
        suffixLen < newText.length - prefixLen &&
        currentText[currentText.length - 1 - suffixLen] ==
            newText[newText.length - 1 - suffixLen]) {
      suffixLen++;
    }

    final deleteStart = prefixLen;
    final deleteEnd = currentText.length - suffixLen;
    final insertedText = newText.substring(
      prefixLen,
      newText.length - suffixLen,
    );

    List<DeltaOp> ops = List.of(delta.ops);
    if (deleteEnd > deleteStart) {
      ops = _deleteRangeFromOps(ops, deleteStart, deleteEnd);
    }
    if (insertedText.isNotEmpty) {
      ops = _insertIntoOps(ops, deleteStart, insertedText);
    }

    widget.controller.updateDelta(blockId, TextDelta(ops));
    widget.controller.collapseSelection(
      blockId,
      newCursorOffset.clamp(0, newText.length),
      afterTyping: true,
      affinity: affinity,
    );
  }

  List<DeltaOp> _insertIntoOps(List<DeltaOp> ops, int offset, String text) {
    final attrs = _attributesAtOffset(ops, offset);
    if (ops.isEmpty) return [TextOp(text, attributes: attrs)];
    final result = <DeltaOp>[];
    var cursor = 0;
    var inserted = false;
    for (final op in ops) {
      if (op is! TextOp) {
        if (!inserted && cursor == offset) {
          result.add(TextOp(text, attributes: attrs));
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
        result.add(TextOp(text, attributes: attrs));
        if (after.isNotEmpty) {
          result.add(TextOp(after, attributes: op.attributes));
        }
        inserted = true;
      } else {
        result.add(op);
      }
      cursor = opEnd;
    }
    if (!inserted) result.add(TextOp(text, attributes: attrs));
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

  @override
  void performAction(TextInputAction action) {
    if (widget.readOnly ||
        widget.controller.isComposing ||
        _embeddedInputFocusDepth > 0) {
      return;
    }
    if (action == TextInputAction.newline) _ops.insertNewline();
  }

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}
  @override
  void insertContent(KeyboardInsertedContent content) {}
  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}
  @override
  void showAutocorrectionPromptRect(int start, int end) {}
  @override
  void connectionClosed() {
    _inputConnection = null;
    if (!mounted) return;
    widget.controller.endComposition();
    _composingRange = TextRange.empty;
    _publishChrome(composing: TextRange.empty);
  }

  // `TextInputClient.onFocusReceived` exists from Flutter 3.45 onward (iOS
  // Safari autofill refocus). This state `implements` the mixin, so newer SDKs
  // require the member; on 3.41.x it is not in the interface yet. Keep the
  // method and annotation for both lines until the 3.41 floor is dropped.
  @override
  // ignore: override_on_non_overriding_member
  bool onFocusReceived() {
    if (mounted && !_focusNode.hasFocus && _focusNode.canRequestFocus) {
      _focusNode.requestFocus();
      return true;
    }
    return false;
  }

  @override
  void didChangeInputControl(TextInputControl? o, TextInputControl? n) {}
  @override
  void insertTextPlaceholder(Size size) {}
  @override
  void removeTextPlaceholder() {}
  @override
  void performSelector(String selectorName) {
    if (widget.readOnly || _embeddedInputFocusDepth > 0) return;
    switch (selectorName) {
      case 'copy:':
      case 'copy':
        unawaited(_copySelectionToClipboard());
        return;
      case 'cut:':
      case 'cut':
        _cutSelectionToClipboard();
        return;
      case 'paste:':
      case 'paste':
        unawaited(_pasteFromClipboard());
        return;
    }
  }

  @override
  void showToolbar() {}

  @override
  TextEditingValue get currentTextEditingValue {
    final sel = widget.controller.selection;
    if (sel is! CollapsedSelection) return TextEditingValue.empty;
    final node = widget.controller.document.findById(sel.point.blockId);
    if (node == null) return TextEditingValue.empty;
    final text = node.delta?.plainText ?? '';
    final offset = sel.point.offset.clamp(0, text.length);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
      composing: _composingRange,
    );
  }

  @override
  AutofillScope? get currentAutofillScope => null;

  void _handleEvent(BlockEvent event) {
    if (widget.readOnly) return;
    switch (event) {
      case TapEvent():
        // Multi-click word/block select already handled the gesture; ignore
        // the follow-up GestureDetector onTap so it does not collapse.
        if (_shouldIgnoreTapCollapse) {
          return;
        }
        final offset = event.offset < 0 ? 0 : event.offset;
        widget.controller.collapseSelection(
          event.blockId,
          offset,
          affinity: event.affinity,
        );
        _focusNode.requestFocus();
      case CheckboxToggledEvent():
        widget.controller.updateAttributes(event.blockId, {
          'checked': event.checked,
        });
      case TableCellChangedEvent():
        _updateTableCell(event);
      case TableRowInsertedEvent():
        _insertTableRow(event);
      case TableColumnInsertedEvent():
        _insertTableColumn(event);
      case TableRowDeletedEvent():
        _deleteTableRow(event);
      case TableColumnDeletedEvent():
        _deleteTableColumn(event);
      case TableColumnAlignmentChangedEvent():
        _alignTableColumn(event);
      case TableColumnResizedEvent():
        _resizeTableColumn(event);
      case TableRowResizedEvent():
        _resizeTableRow(event);
      case TableRowMovedEvent():
        _moveTableRow(event);
      case TableColumnMovedEvent():
        _moveTableColumn(event);
      case CodeBlockChangedEvent():
        _updateCodeBlock(event);
      case MathBlockChangedEvent():
        _updateMathBlock(event);
      case MermaidBlockChangedEvent():
        _updateMermaidBlock(event);
      case RawMarkdownChangedEvent():
        _updateRawMarkdownBlock(event);
      case CalloutTitleChangedEvent():
        _updateCalloutTitle(event);
      case CalloutVariantChangedEvent():
        _updateCalloutVariant(event);
      case ToggleChildInsertRequestedEvent():
        _insertToggleChild(event.blockId);
      case ToggleContentChangedEvent():
        _updateToggleContent(event);
      case BlockReorderedEvent():
        widget.controller.move(event.blockId, event.newIndex);
      case BlockMovedBeforeEvent():
        widget.controller.moveBefore(event.blockId, event.targetBlockId);
      case CustomBlockEvent():
        if (event.eventType == 'code_language_set' && event.payload is String) {
          final node = widget.controller.document.findById(event.blockId);
          if (node != null && node.type == BlockTypes.code) {
            widget.controller.updateAttributes(event.blockId, {
              ...node.attributes,
              'language': event.payload as String,
            });
          }
        }
        widget.onCustomEvent?.call(event);
    }
  }

  void _handleEmbeddedInputFocusChanged(bool focused) {
    if (focused) {
      _embeddedInputFocusDepth++;
      _closeIMEConnection();
      return;
    }

    if (_embeddedInputFocusDepth > 0) _embeddedInputFocusDepth--;
    if (_embeddedInputFocusDepth > 0) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _embeddedInputFocusDepth > 0) return;
      // Escape (and other unfocus paths) from table/code fields should return
      // keyboard ownership to the root block editor, not leave focus nowhere.
      // A click may already have transferred keyboard ownership to another
      // pane, a search field or a dialog. Only reclaim an unowned focus scope.
      final target = FocusManager.instance.primaryFocus;
      if (target != null && target is! FocusScopeNode && target != _focusNode) {
        return;
      }
      if (!_focusNode.hasFocus) _focusNode.requestFocus();
      if (_focusNode.hasPrimaryFocus) _openIMEConnection();
    });
  }

  void _updateTableCell(TableCellChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    final rows = _tableRows(node, headers.length);
    if (event.columnIndex < 0 || event.columnIndex >= headers.length) return;

    if (event.header) {
      headers[event.columnIndex] = event.text;
    } else {
      if (event.rowIndex < 0 || event.rowIndex >= rows.length) return;
      rows[event.rowIndex][event.columnIndex] = event.text;
    }

    widget.controller.updateAttributes(
      event.blockId,
      {'headers': headers, 'rows': rows},
      typingField:
          'cell:${event.header}:${event.rowIndex}:${event.columnIndex}',
    );
  }

  void _insertTableRow(TableRowInsertedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    final rows = _tableRows(node, headers.length);
    final index = event.index.clamp(0, rows.length);
    rows.insert(index, List.filled(headers.length, ''));

    widget.controller.updateAttributes(event.blockId, {
      'headers': headers,
      'rows': rows,
      'tableRowHeights': _insertDimensionAttribute(
        node.attributes['tableRowHeights'],
        index,
      ),
    });
  }

  void _insertTableColumn(TableColumnInsertedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    final rows = _tableRows(node, headers.length);
    final index = event.index.clamp(0, headers.length);
    headers.insert(index, 'Column ${headers.length + 1}');
    for (final row in rows) {
      row.insert(index, '');
    }

    final updatedAttributes = <String, dynamic>{
      'headers': headers,
      'rows': rows,
      'tableColumnWidths': _insertDimensionAttribute(
        node.attributes['tableColumnWidths'],
        index,
      ),
    };
    final alignments = _tableAlignments(node);
    if (alignments.isNotEmpty) {
      while (alignments.length < headers.length - 1) {
        alignments.add('');
      }
      alignments.insert(index, '');
      updatedAttributes['alignments'] = alignments;
    }
    widget.controller.updateAttributes(event.blockId, updatedAttributes);
  }

  void _deleteTableRow(TableRowDeletedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    final rows = _tableRows(node, headers.length);
    if (rows.length <= 1) return;

    final index = event.index.clamp(0, rows.length - 1);
    rows.removeAt(index);

    widget.controller.updateAttributes(event.blockId, {
      'headers': headers,
      'rows': rows,
      'tableRowHeights': _deleteDimensionAttribute(
        node.attributes['tableRowHeights'],
        index,
      ),
    });
  }

  void _deleteTableColumn(TableColumnDeletedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    if (headers.length <= 1) return;

    final rows = _tableRows(node, headers.length);
    final index = event.index.clamp(0, headers.length - 1);
    headers.removeAt(index);
    for (final row in rows) {
      if (index < row.length) row.removeAt(index);
    }

    final updatedAttributes = <String, dynamic>{
      'headers': headers,
      'rows': rows,
      'tableColumnWidths': _deleteDimensionAttribute(
        node.attributes['tableColumnWidths'],
        index,
      ),
    };
    final alignments = _tableAlignments(node);
    if (alignments.isNotEmpty) {
      while (alignments.length < headers.length + 1) {
        alignments.add('');
      }
      alignments.removeAt(index);
      updatedAttributes['alignments'] = alignments;
    }
    widget.controller.updateAttributes(event.blockId, updatedAttributes);
  }

  void _alignTableColumn(TableColumnAlignmentChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    if (event.columnIndex < 0 || event.columnIndex >= headers.length) return;
    final alignments = _tableAlignments(node);
    while (alignments.length < headers.length) {
      alignments.add('');
    }
    final alignment = event.alignment;
    alignments[event.columnIndex] = alignment == null || alignment.isEmpty
        ? ''
        : alignment;

    widget.controller.updateAttributes(event.blockId, {
      'alignments': alignments,
    });
  }

  void _resizeTableColumn(TableColumnResizedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;
    final headers = _tableHeaders(node);
    if (event.columnIndex < 0 || event.columnIndex >= headers.length) return;
    final widths = _tableDimensionMap(node.attributes['tableColumnWidths']);
    widths[event.columnIndex] = event.width;
    widget.controller.updateAttributes(event.blockId, {
      'tableColumnWidths': _dimensionAttributeMap(widths),
    });
  }

  void _resizeTableRow(TableRowResizedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;
    final rows = _tableRows(node, _tableHeaders(node).length);
    if (event.rowIndex < 0 || event.rowIndex >= rows.length) return;
    final heights = _tableDimensionMap(node.attributes['tableRowHeights']);
    heights[event.rowIndex] = event.height;
    widget.controller.updateAttributes(event.blockId, {
      'tableRowHeights': _dimensionAttributeMap(heights),
    });
  }

  void _moveTableRow(TableRowMovedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    final rows = _tableRows(node, headers.length);
    if (rows.length <= 1) return;
    final from = event.fromIndex.clamp(0, rows.length - 1).toInt();
    final to = event.toIndex.clamp(0, rows.length - 1).toInt();
    if (from == to) return;

    final moved = rows.removeAt(from);
    rows.insert(to, moved);

    widget.controller.updateAttributes(event.blockId, {
      'headers': headers,
      'rows': rows,
      'tableRowHeights': _dimensionAttributeMap(
        movedTableDimensions(
          _tableDimensionMap(node.attributes['tableRowHeights']),
          from,
          to,
          rows.length,
        ),
      ),
    });
  }

  void _moveTableColumn(TableColumnMovedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.table) return;

    final headers = _tableHeaders(node);
    final rows = _tableRows(node, headers.length);
    if (headers.length <= 1) return;
    final from = event.fromIndex.clamp(0, headers.length - 1).toInt();
    final to = event.toIndex.clamp(0, headers.length - 1).toInt();
    if (from == to) return;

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

    final updatedAttributes = <String, dynamic>{
      'headers': headers,
      'rows': rows,
      'tableColumnWidths': _dimensionAttributeMap(
        movedTableDimensions(
          _tableDimensionMap(node.attributes['tableColumnWidths']),
          from,
          to,
          columnCount,
        ),
      ),
    };

    final alignments = _tableAlignments(node);
    if (alignments.isNotEmpty) {
      while (alignments.length < columnCount) {
        alignments.add('');
      }
      final movedAlign = alignments.removeAt(from);
      alignments.insert(to, movedAlign);
      updatedAttributes['alignments'] = alignments;
    }

    widget.controller.updateAttributes(event.blockId, updatedAttributes);
  }

  void _updateCodeBlock(CodeBlockChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.code) return;
    widget.controller.updateDelta(
      event.blockId,
      TextDelta.fromPlainText(event.text),
    );
  }

  void _updateMathBlock(MathBlockChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.math) return;
    widget.controller.updateDelta(
      event.blockId,
      TextDelta.fromPlainText(event.text),
    );
  }

  void _updateMermaidBlock(MermaidBlockChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.mermaid) return;
    widget.controller.updateDelta(
      event.blockId,
      TextDelta.fromPlainText(event.text),
    );
  }

  void _updateRawMarkdownBlock(RawMarkdownChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.rawMarkdown) return;
    widget.controller.updateDelta(
      event.blockId,
      TextDelta.fromPlainText(event.text),
    );
  }

  void _updateCalloutTitle(CalloutTitleChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.callout) return;
    widget.controller.updateAttributes(event.blockId, {
      'title': event.title,
    }, typingField: 'title');
  }

  /// Appends an empty paragraph inside [toggleId] and focuses it.
  void _insertToggleChild(String toggleId) {
    if (widget.readOnly) return;
    final node = widget.controller.document.findById(toggleId);
    if (node == null || node.type != BlockTypes.toggle) return;
    final child = BlockNode(
      type: BlockTypes.paragraph,
      delta: TextDelta.empty(),
    );
    widget.controller.runBatch(() {
      if (widget.controller.appendChild(toggleId, child)) {
        widget.controller.collapseSelection(child.id, 0);
      }
    });
    _focusEditorAfterInsert();
  }

  void _updateToggleContent(ToggleContentChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.toggle) return;
    widget.controller.update(
      event.blockId,
      node.copyWith(
        delta: TextDelta.fromPlainText(event.summary),
        attributes: {...node.attributes, 'body': event.body},
      ),
    );
  }

  void _updateCalloutVariant(CalloutVariantChangedEvent event) {
    final node = widget.controller.document.findById(event.blockId);
    if (node == null || node.type != BlockTypes.callout) return;
    widget.controller.updateAttributes(event.blockId, {
      'variant': event.variant,
    });
  }

  // Give a folded source row a keyboard stop without inserting a paragraph.
  bool _focusAdjacentSource(KeyEvent event) {
    if (event is! KeyDownEvent || !_focusNode.hasPrimaryFocus) return false;
    final down = event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!down && event.logicalKey != LogicalKeyboardKey.arrowUp) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed ||
        keys.isAltPressed ||
        keys.isControlPressed ||
        keys.isMetaPressed ||
        !MarkdownDocumentThemeData.fromContext(context).fileLayout) {
      return false;
    }
    final selection = widget.controller.selection;
    if (selection is! CollapsedSelection) return false;
    final blocks = widget.controller.document.blocks;
    final index = blocks.indexWhere((b) => b.id == selection.point.blockId);
    final next = index + (down ? 1 : -1);
    if (index < 0 || next < 0 || next >= blocks.length) return false;
    if (selection.point.offset !=
        (down ? blocks[index].delta?.plainText.length : 0)) {
      return false;
    }
    final target = blocks[next];
    if (target.type != BlockTypes.rawMarkdown ||
        !const {
          'htmlComment',
          'referenceDefinition',
        }.contains(target.attributes['rawKind'])) {
      return false;
    }
    widget.controller.requestBlockFocus(target.id);
    return true;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    // During pre-edit the platform owns Enter, Backspace and arrow keys.
    if (widget.readOnly || widget.controller.isComposing) {
      return KeyEventResult.ignored;
    }
    if (_embeddedInputFocusDepth > 0) {
      return KeyEventResult.ignored;
    }

    // Slash menu: route overlay keys without stealing editor focus.
    if (_slashMenuVisible) {
      final menu = _slashMenuKey.currentState;
      if (menu != null) {
        final overlay = menu.handleKey(event, mutateDocument: false);
        if (overlay == KeyEventResult.handled) return overlay;
      }
    }

    if (_focusAdjacentSource(event)) return KeyEventResult.handled;
    if (!_focusNode.hasPrimaryFocus &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    final clipboardResult = _handleClipboardShortcut(event);
    if (clipboardResult == KeyEventResult.handled) {
      return clipboardResult;
    }
    final result = _shortcuts.handle(event, ModifierKeys.fromHardware());
    if (result == KeyEventResult.handled) {
      _checkSlashTrigger(event);
      // After text edits, keep slash filter in sync / dismiss if `/` gone.
      if (_slashMenuVisible) {
        _slashMenuKey.currentState?.syncFilterFromDocument();
      }
    }
    return result;
  }

  void _handlePostCommand() {
    _syncIMEState();
  }

  KeyEventResult _handleClipboardShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final hardware = HardwareKeyboard.instance;
    final primaryPressed = hardware.isMetaPressed || hardware.isControlPressed;
    if (!primaryPressed || hardware.isAltPressed) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.keyC) {
      unawaited(_copySelectionToClipboard());
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyX) {
      _cutSelectionToClipboard();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyV) {
      unawaited(_pasteFromClipboard());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _copySelectionToClipboard() async {
    final selectedText = _selectedClipboardText();
    if (selectedText == null) return;
    await Clipboard.setData(ClipboardData(text: selectedText));
  }

  void _cutSelectionToClipboard() {
    final selectedText = _selectedClipboardText();
    if (selectedText == null) return;
    unawaited(Clipboard.setData(ClipboardData(text: selectedText)));
    _ops.delete();
    _syncIMEState();
  }

  Future<void> _pasteFromClipboard() async {
    final controller = widget.controller;
    final revision = controller.revision;
    final selection = controller.selection;
    final intercepted = await widget.onPasteText?.call();
    if (!mounted) return;
    final text =
        intercepted ?? (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted ||
        widget.readOnly ||
        controller != widget.controller ||
        revision != controller.revision ||
        selection != controller.selection ||
        controller.isComposing ||
        text == null ||
        text.isEmpty) {
      return;
    }
    // Single undo unit + Markdown-aware block insert (no char-by-char).
    _ops.pasteText(text);
    _syncIMEState();
  }

  String? _selectedClipboardText() {
    return _selectedWholeBlockMarkdown() ?? _selectedPlainText();
  }

  String? _selectedWholeBlockMarkdown() {
    final selectedBlocks = _selectedWholeBlocks();
    if (selectedBlocks == null || selectedBlocks.isEmpty) return null;
    return BlockMarkdownCodec.encode(BlockDocument(selectedBlocks));
  }

  List<BlockNode>? _selectedWholeBlocks() {
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection) return null;

    final blocks = widget.controller.document.flatten();
    final ids = blocks.map((block) => block.id).toList();
    final resolved = sel.resolveOrder(ids);
    final startIndex = ids.indexOf(resolved.start.blockId);
    final endIndex = ids.indexOf(resolved.end.blockId);
    if (startIndex < 0 || endIndex < 0) return null;

    final startBlock = blocks[startIndex];
    final endBlock = blocks[endIndex];
    final startLength = startBlock.delta?.plainText.length ?? 0;
    final endLength = endBlock.delta?.plainText.length ?? 0;
    final startsAtBlockStart = resolved.start.offset <= 0;
    final endsAtBlockEnd = resolved.end.offset >= endLength;
    final emptySingleBlock =
        startIndex == endIndex && startLength == 0 && resolved.end.offset == 0;
    if ((!startsAtBlockStart || !endsAtBlockEnd) && !emptySingleBlock) {
      return null;
    }

    return blocks.sublist(startIndex, endIndex + 1);
  }

  String? _selectedPlainText() {
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection) return null;

    final blocks = widget.controller.document.flatten();
    final ids = blocks.map((block) => block.id).toList();
    final resolved = sel.resolveOrder(ids);
    final startIndex = ids.indexOf(resolved.start.blockId);
    final endIndex = ids.indexOf(resolved.end.blockId);
    if (startIndex < 0 || endIndex < 0) return null;

    final lines = <String>[];
    for (var i = startIndex; i <= endIndex; i++) {
      final block = blocks[i];
      final text = block.delta?.plainText ?? '';
      final start = i == startIndex
          ? resolved.start.offset.clamp(0, text.length).toInt()
          : 0;
      final end = i == endIndex
          ? resolved.end.offset.clamp(0, text.length).toInt()
          : text.length;
      if (end < start) continue;
      lines.add(text.substring(start, end));
    }
    return lines.join('\n');
  }

  void _moveToVisualLineBoundary({required bool end, required bool expand}) {
    final sel = widget.controller.selection;
    final focus = switch (sel) {
      CollapsedSelection() => sel.point,
      ExpandedSelection() => sel.focus,
      NoSelection() => null,
    };
    if (focus == null) return;

    final target = _resolveVisualLineBoundary(focus, end: end);
    if (target == null) return;

    if (!expand) {
      widget.controller.collapseSelection(
        target.blockId,
        target.offset,
        affinity: target.affinity,
      );
      return;
    }

    final anchor = switch (sel) {
      CollapsedSelection() => sel.point,
      ExpandedSelection() => sel.anchor,
      NoSelection() => null,
    };
    if (anchor == null) return;
    widget.controller.updateSelection(
      ExpandedSelection(anchor: anchor, focus: target),
    );
  }

  SelectionPoint? _resolveVisualLineBoundary(
    SelectionPoint point, {
    required bool end,
  }) {
    final node = widget.controller.document.findById(point.blockId);
    final delta = node?.delta ?? TextDelta.empty();
    final textLength = delta.plainText.length;
    final renderer = _findRichTextRenderer(point.blockId);
    if (renderer == null) {
      return SelectionPoint(
        blockId: point.blockId,
        offset: end ? textLength : 0,
        affinity: end ? TextAffinity.upstream : TextAffinity.downstream,
      );
    }

    final box = renderer.context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return SelectionPoint(
        blockId: point.blockId,
        offset: end ? textLength : 0,
        affinity: end ? TextAffinity.upstream : TextAffinity.downstream,
      );
    }

    final variables =
        BlockEditorScope.maybeOf(renderer.context)?.variables ??
        widget.variables;
    final effectiveBase = resolveBlockEditorTextStyle(
      renderer.context,
      renderer.widget.baseStyle,
    );
    final span = buildMeasurementSpan(
      delta,
      effectiveBase,
      variables,
      MarkdownDocumentThemeData.fromContext(renderer.context),
    );
    final textDirection = Directionality.of(renderer.context);
    final textScaler = MediaQuery.textScalerOf(renderer.context);
    final painter = TextPainter(
      text: span,
      textAlign: renderer.widget.textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
      textHeightBehavior: blockEditorTextHeightBehavior,
    )..layout(maxWidth: box.size.width);

    final visualOffset = modelToVisualOffset(delta, point.offset, variables);
    final plainVisualLength = span.toPlainText().length;
    final visualPosition = TextPosition(
      offset: visualOffset.clamp(0, plainVisualLength),
      affinity: point.affinity,
    );
    final targetVisualOffset = _visualLineBoundaryOffset(
      painter,
      visualPosition,
      end: end,
    );
    final targetOffset = visualToModelOffset(
      delta,
      targetVisualOffset,
      variables,
    ).clamp(0, textLength);

    return SelectionPoint(
      blockId: point.blockId,
      offset: targetOffset,
      affinity: end ? TextAffinity.upstream : TextAffinity.downstream,
    );
  }

  /// Visual-line ↑/↓ with sticky [desired-x] across wraps and blocks.
  void _moveVisualLine({required bool down, required bool expand}) {
    final sel = widget.controller.selection;
    final SelectionPoint point;
    final SelectionPoint anchor;
    if (sel is CollapsedSelection) {
      point = sel.point;
      anchor = sel.point;
    } else if (sel is ExpandedSelection) {
      point = sel.focus;
      anchor = sel.anchor;
    } else {
      return;
    }

    final painterData = _painterForBlock(point.blockId);
    if (painterData == null) {
      // Structural block — fall back to block-boundary jump.
      if (down) {
        _ops.moveLineDown();
      } else {
        _ops.moveLineUp();
      }
      _desiredCaretX = null;
      return;
    }

    final (painter, delta, textLength, variables) = painterData;
    final visualOffset = modelToVisualOffset(
      delta,
      point.offset,
      variables,
    ).clamp(0, painter.text?.toPlainText().length ?? 0);
    final caretPrototype = Rect.fromLTWH(0, 0, 1, painter.preferredLineHeight);
    final caretOffset = painter.getOffsetForCaret(
      TextPosition(offset: visualOffset, affinity: point.affinity),
      caretPrototype,
    );
    _desiredCaretX ??= caretOffset.dx;

    final lines = painter.computeLineMetrics();
    if (lines.isEmpty) {
      if (down) {
        _ops.moveLineDown();
      } else {
        _ops.moveLineUp();
      }
      return;
    }

    // Find current visual line index.
    var lineIndex = 0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final top = line.baseline - line.ascent;
      final bottom = top + line.height;
      if (caretOffset.dy >= top - 0.5 && caretOffset.dy <= bottom + 0.5) {
        lineIndex = i;
        break;
      }
      if (i == lines.length - 1) lineIndex = i;
    }

    final targetLineIndex = down ? lineIndex + 1 : lineIndex - 1;
    if (targetLineIndex >= 0 && targetLineIndex < lines.length) {
      final line = lines[targetLineIndex];
      final lineTop = line.baseline - line.ascent;
      final midY = lineTop + line.height / 2;
      final x = _desiredCaretX!.clamp(line.left, line.left + line.width + 0.1);
      final pos = painter.getPositionForOffset(Offset(x, midY));
      final model = visualToModelOffset(
        delta,
        pos.offset,
        variables,
      ).clamp(0, textLength);
      final target = SelectionPoint(
        blockId: point.blockId,
        offset: model,
        affinity: pos.affinity,
      );
      if (expand) {
        widget.controller.updateSelection(
          ExpandedSelection(anchor: anchor, focus: target),
        );
      } else {
        widget.controller.collapseSelection(
          target.blockId,
          target.offset,
          affinity: target.affinity,
        );
      }
      return;
    }

    // Cross block boundary, preserve desired X when possible.
    final blocks = widget.controller.document.flatten();
    final index = blocks.indexWhere((b) => b.id == point.blockId);
    if (index < 0) return;
    final nextIndex = down ? index + 1 : index - 1;
    if (nextIndex < 0 || nextIndex >= blocks.length) return;
    final next = blocks[nextIndex];
    final nextData = _painterForBlock(next.id);
    if (nextData == null) {
      if (down) {
        widget.controller.collapseSelection(next.id, 0);
      } else {
        widget.controller.collapseSelection(
          next.id,
          next.delta?.plainText.length ?? 0,
        );
      }
      return;
    }
    final (nextPainter, nextDelta, nextLen, nextVars) = nextData;
    final nextLines = nextPainter.computeLineMetrics();
    if (nextLines.isEmpty) {
      widget.controller.collapseSelection(next.id, down ? 0 : nextLen);
      return;
    }
    final line = down ? nextLines.first : nextLines.last;
    final lineTop = line.baseline - line.ascent;
    final midY = lineTop + line.height / 2;
    final x = (_desiredCaretX ?? 0).clamp(
      line.left,
      line.left + line.width + 0.1,
    );
    final pos = nextPainter.getPositionForOffset(Offset(x, midY));
    final model = visualToModelOffset(
      nextDelta,
      pos.offset,
      nextVars,
    ).clamp(0, nextLen);
    final target = SelectionPoint(
      blockId: next.id,
      offset: model,
      affinity: pos.affinity,
    );
    if (expand) {
      widget.controller.updateSelection(
        ExpandedSelection(anchor: anchor, focus: target),
      );
    } else {
      widget.controller.collapseSelection(
        target.blockId,
        target.offset,
        affinity: target.affinity,
      );
    }
  }

  (TextPainter, TextDelta, int, Map<String, String>)? _painterForBlock(
    String blockId,
  ) {
    final node = widget.controller.document.findById(blockId);
    if (node == null || node.delta == null) return null;
    final renderer = _findRichTextRenderer(blockId);
    if (renderer == null) return null;
    final box = renderer.context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final variables =
        BlockEditorScope.maybeOf(renderer.context)?.variables ??
        widget.variables;
    final effectiveBase = resolveBlockEditorTextStyle(
      renderer.context,
      renderer.widget.baseStyle,
    );
    final delta = node.delta!;
    final span = buildMeasurementSpan(
      delta,
      effectiveBase,
      variables,
      MarkdownDocumentThemeData.fromContext(renderer.context),
    );
    final painter = TextPainter(
      text: span,
      textAlign: renderer.widget.textAlign,
      textDirection: Directionality.of(renderer.context),
      textScaler: MediaQuery.textScalerOf(renderer.context),
      textHeightBehavior: blockEditorTextHeightBehavior,
    )..layout(maxWidth: box.size.width);
    return (painter, delta, delta.plainText.length, variables);
  }

  Future<void> _promptAndApplyLink() async {
    if (widget.readOnly) return;
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection && sel is! CollapsedSelection) return;

    String initial = '';
    if (sel is ExpandedSelection) {
      final ids = widget.controller.document
          .flatten()
          .map((b) => b.id)
          .toList();
      final resolved = sel.resolveOrder(ids);
      if (resolved.start.blockId == resolved.end.blockId) {
        final node = widget.controller.document.findById(
          resolved.start.blockId,
        );
        final ops = node?.delta?.ops ?? const <DeltaOp>[];
        // Prefer existing link on first selected op.
        var cursor = 0;
        for (final op in ops) {
          if (op is! TextOp) {
            cursor++;
            continue;
          }
          final end = cursor + op.text.length;
          if (end > resolved.start.offset && cursor < resolved.end.offset) {
            initial = op.attributes.link ?? '';
            break;
          }
          cursor = end;
        }
      }
    }

    final context = _editorKey.currentContext;
    if (context == null || !context.mounted) return;
    final controller = TextEditingController(text: initial);
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final theme = BlockEditorThemeData.fromContext(ctx);
        return AlertDialog(
          backgroundColor: theme.popover,
          title: Text('Add link', style: theme.smallStyle),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'https://…',
              hintStyle: theme.mutedStyle,
            ),
            style: theme.paragraphStyle.copyWith(fontSize: 14),
            onSubmitted: (value) => Navigator.of(ctx).pop(value.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Cancel', style: theme.mutedStyle),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(
                'Apply',
                style: theme.smallStyle.copyWith(color: theme.primary),
              ),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (url == null || url.isEmpty) return;
    if (widget.controller.selection is ExpandedSelection) {
      _ops.applyLink(url);
    } else {
      // No selection: insert linked text using the URL as label.
      _ops.applyLink(url);
      _ops.insertCharacter(url);
    }
  }

  int _visualLineBoundaryOffset(
    TextPainter painter,
    TextPosition position, {
    required bool end,
  }) {
    final caretPrototype = Rect.fromLTWH(0, 0, 1, painter.preferredLineHeight);
    final textLength = painter.text?.toPlainText().length ?? 0;
    final probeY =
        _probeLineY(painter, position, textLength) ??
        painter.getOffsetForCaret(position, caretPrototype).dy;
    final lines = painter.computeLineMetrics();
    if (lines.isEmpty) return 0;

    LineMetrics line = lines.last;
    for (final candidate in lines) {
      final top = candidate.baseline - candidate.ascent;
      final bottom = top + candidate.height;
      if (probeY >= top - 0.5 && probeY <= bottom + 0.5) {
        line = candidate;
        break;
      }
    }

    final lineTop = line.baseline - line.ascent;
    final lineMiddleY = lineTop + line.height / 2;
    final lineX = end ? line.left + line.width + 1 : line.left;
    final target = painter.getPositionForOffset(Offset(lineX, lineMiddleY));
    return target.offset;
  }

  double? _probeLineY(
    TextPainter painter,
    TextPosition position,
    int textLength,
  ) {
    if (textLength == 0) return null;
    final start = position.affinity == TextAffinity.upstream
        ? (position.offset - 1).clamp(0, textLength - 1)
        : position.offset.clamp(0, textLength - 1);
    final end = (start + 1).clamp(0, textLength);
    if (end <= start) return null;
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: end),
    );
    if (boxes.isEmpty) return null;
    final box = boxes.first;
    return box.top + (box.bottom - box.top) / 2;
  }

  _RichTextRendererEntry? _findRichTextRenderer(String blockId) {
    final rootContext = _blockKeys[blockId]?.currentContext;
    if (rootContext == null) return null;
    _RichTextRendererEntry? found;

    void visit(Element element) {
      if (found != null) return;
      final widget = element.widget;
      if (widget is RichTextRenderer && widget.blockId == blockId) {
        found = _RichTextRendererEntry(context: element, widget: widget);
        return;
      }
      element.visitChildren(visit);
    }

    rootContext.visitChildElements(visit);
    return found;
  }

  SelectionPoint? _selectionPointAtGlobal(
    Offset globalPosition, {
    required bool requireTextHit,
  }) {
    _RichTextRendererEntry? bestEntry;
    String? bestBlockId;
    BlockNode? bestStructural;
    RenderBox? bestStructuralBox;
    var bestScore = double.infinity;

    for (final block in widget.controller.document.flatten()) {
      // Code / table / media have no primary RichTextRenderer. Include them
      // only while *extending* a document drag (requireTextHit: false) so
      // multi-block spans can wash the whole fence/table. Never on the
      // initial down hit — that would steal word selection from the
      // embedded TextField (which only maps to 0 or end-of-block).
      if (_usesBlockLevelSelection(block.type)) {
        if (requireTextHit) continue;
        final box =
            _blockKeys[block.id]?.currentContext?.findRenderObject()
                as RenderBox?;
        if (box == null || !box.hasSize) continue;
        final origin = box.localToGlobal(Offset.zero);
        final rect = origin & box.size;
        final score = _rectDistanceScore(globalPosition, rect);
        if (score < bestScore) {
          bestScore = score;
          bestEntry = null;
          bestBlockId = block.id;
          bestStructural = block;
          bestStructuralBox = box;
        }
        continue;
      }

      final entry = _findRichTextRenderer(block.id);
      if (entry == null) continue;
      final box = entry.context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;

      final origin = box.localToGlobal(Offset.zero);
      final rect = origin & box.size;
      if (requireTextHit && !rect.inflate(6).contains(globalPosition)) {
        continue;
      }

      final score = _rectDistanceScore(globalPosition, rect);
      if (score < bestScore) {
        bestScore = score;
        bestEntry = entry;
        bestBlockId = block.id;
        bestStructural = null;
        bestStructuralBox = null;
      }
    }

    if (bestBlockId == null) return null;
    if (bestStructural != null && bestStructuralBox != null) {
      return _selectionPointFromStructuralBlock(
        bestStructural,
        bestStructuralBox,
        globalPosition,
      );
    }
    if (bestEntry == null) return null;
    return _selectionPointFromRenderer(bestBlockId, bestEntry, globalPosition);
  }

  /// Maps a pointer over a structural block to a selection point.
  ///
  /// Top half → start of block content, bottom half → end, so dragging
  /// through the block expands to the full surface (combined with
  /// whole-block selection wash for multi-block spans).
  SelectionPoint _selectionPointFromStructuralBlock(
    BlockNode block,
    RenderBox box,
    Offset globalPosition,
  ) {
    final length = block.delta?.plainText.length ?? 0;
    final local = box.globalToLocal(globalPosition);
    final t = box.size.height <= 0
        ? 0.0
        : (local.dy / box.size.height).clamp(0.0, 1.0);
    final offset = t < 0.5 ? 0 : length;
    return SelectionPoint(
      blockId: block.id,
      offset: offset,
      affinity: t < 0.5 ? TextAffinity.downstream : TextAffinity.upstream,
    );
  }

  double _rectDistanceScore(Offset point, Rect rect) {
    final dx = point.dx < rect.left
        ? rect.left - point.dx
        : point.dx > rect.right
        ? point.dx - rect.right
        : 0.0;
    final dy = point.dy < rect.top
        ? rect.top - point.dy
        : point.dy > rect.bottom
        ? point.dy - rect.bottom
        : 0.0;
    return dy * 10000 + dx;
  }

  SelectionPoint _selectionPointFromRenderer(
    String blockId,
    _RichTextRendererEntry entry,
    Offset globalPosition,
  ) {
    final box = entry.context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return SelectionPoint(blockId: blockId, offset: 0);
    }

    final delta = entry.widget.delta;
    final variables =
        BlockEditorScope.maybeOf(entry.context)?.variables ?? widget.variables;
    final effectiveBase = resolveBlockEditorTextStyle(
      entry.context,
      entry.widget.baseStyle,
    );
    final span = buildMeasurementSpan(
      delta,
      effectiveBase,
      variables,
      MarkdownDocumentThemeData.fromContext(entry.context),
    );
    final painter = TextPainter(
      text: span,
      textAlign: entry.widget.textAlign,
      textDirection: Directionality.of(entry.context),
      textScaler: MediaQuery.textScalerOf(entry.context),
      textHeightBehavior: blockEditorTextHeightBehavior,
    )..layout(maxWidth: box.size.width);

    final local = box.globalToLocal(globalPosition);
    final clampedLocal = Offset(
      local.dx.clamp(0.0, box.size.width),
      local.dy.clamp(0.0, box.size.height),
    );
    final visualPosition = painter.getPositionForOffset(clampedLocal);
    final offset = visualToModelOffset(
      delta,
      visualPosition.offset,
      variables,
    ).clamp(0, delta.plainText.length);

    return SelectionPoint(
      blockId: blockId,
      offset: offset,
      affinity: visualPosition.affinity,
    );
  }

  void _checkSlashTrigger(KeyEvent event) {
    if (event.character != '/') return;
    final sel = widget.controller.selection;
    if (sel is! CollapsedSelection) return;
    final blockId = sel.point.blockId;
    final offset = sel.point.offset;
    final node = widget.controller.document.findById(blockId);
    if (node == null) return;
    final text = node.delta?.plainText ?? '';
    final isAtStart = offset == 1;
    final isAfterSpace = offset >= 2 && text[offset - 2] == ' ';
    if (isAtStart || isAfterSpace) {
      _showSlashMenu(blockId: blockId, triggerOffset: offset);
    }
  }

  /// Blocks that do not paint partial inline selection via [RichTextRenderer]
  /// on their primary surface. Multi-block selection must wash the whole
  /// block so code fences, tables, and media match surrounding prose.
  bool _usesBlockLevelSelection(String type) {
    switch (type) {
      case BlockTypes.code:
      case BlockTypes.table:
      case BlockTypes.image:
      case BlockTypes.video:
      case BlockTypes.youtube:
      case BlockTypes.file:
      case BlockTypes.divider:
      case BlockTypes.math:
      case BlockTypes.mermaid:
      case BlockTypes.rawMarkdown:
      case BlockTypes.link:
      case BlockTypes.toc:
      case BlockTypes.toggle:
        return true;
      default:
        return false;
    }
  }

  int _resolveNumber(List<BlockNode> blocks, int index) {
    final currentIndent = _listIndentLevel(blocks[index]);
    var count = 0;
    var first = blocks[index];
    for (var i = index - 1; i >= 0; i--) {
      final previousIndent = _listIndentLevel(blocks[i]);
      if (previousIndent > currentIndent) continue;
      if (previousIndent < currentIndent) break;
      if (blocks[i].type == BlockTypes.numberedList) {
        count++;
        first = blocks[i];
      } else {
        break;
      }
    }
    final marker = first.attributes['listMarker'] as String?;
    return count +
        (marker == null || marker.isEmpty
            ? 1
            : int.tryParse(marker.substring(0, marker.length - 1)) ?? 1);
  }

  int _listIndentLevel(BlockNode block) =>
      (block.attributes['indent'] as int? ?? 0).clamp(0, 8).toInt();

  EdgeInsets _spacingForBlock(
    BuildContext context,
    List<BlockNode> blocks,
    int index,
  ) {
    final type = blocks[index].type;
    final previousType = index > 0 ? blocks[index - 1].type : null;
    final nextType = index < blocks.length - 1 ? blocks[index + 1].type : null;
    final first = index == 0;
    final theme = MarkdownDocumentThemeData.fromContext(context);
    final spacingScale = theme.blockSpacingScale;
    if (theme.fileLayout) {
      // Assign the gap once, to the following block. A nested list remains
      // part of its parent group even when its marker changes.
      if (!widget.readOnly &&
          (type == BlockTypes.table || previousType == BlockTypes.table)) {
        // The overlay must fit between blocks even before the pointer enters.
        // Reuse page insets at the document boundaries.
        const gutter = TableWidget.controlGutter;
        return EdgeInsets.only(
          top: first ? math.max(0, gutter - theme.pagePadding.top) : gutter,
          bottom: type == BlockTypes.table && nextType == null
              ? math.max(0, gutter - theme.pagePadding.bottom)
              : 0,
        );
      }
      if (first) return EdgeInsets.zero;
      final double gap;
      if (_isListType(type) && _isListType(previousType)) {
        final sameDepth =
            _listIndentLevel(blocks[index]) ==
            _listIndentLevel(blocks[index - 1]);
        gap = type != previousType && sameDepth ? 12 : 4;
      } else if (type == BlockTypes.heading1 || type == BlockTypes.heading2) {
        gap = 26;
      } else if (type == BlockTypes.heading3 ||
          type == BlockTypes.heading4 ||
          type == BlockTypes.heading5 ||
          type == BlockTypes.heading6) {
        gap = 20;
      } else {
        gap = switch (previousType) {
          BlockTypes.heading1 => 13,
          BlockTypes.heading2 ||
          BlockTypes.heading3 ||
          BlockTypes.heading4 ||
          BlockTypes.heading5 ||
          BlockTypes.heading6 => 10,
          BlockTypes.paragraph when type == BlockTypes.paragraph => 11,
          BlockTypes.toggle when type == BlockTypes.toggle => 2,
          _ => 12,
        };
      }
      return EdgeInsets.only(top: gap * spacingScale);
    }

    if (_isListType(type)) {
      return _scaleVerticalSpacing(
        EdgeInsets.only(
          top: _isListType(previousType) ? 0 : 4,
          bottom: _isListType(nextType) ? 3 : 10,
        ),
        spacingScale,
      );
    }

    return _scaleVerticalSpacing(switch (type) {
      BlockTypes.heading1 => EdgeInsets.only(top: first ? 0 : 26, bottom: 10),
      BlockTypes.heading2 => EdgeInsets.only(top: first ? 0 : 22, bottom: 8),
      BlockTypes.heading3 => EdgeInsets.only(top: first ? 0 : 18, bottom: 6),
      BlockTypes.heading4 => EdgeInsets.only(top: first ? 0 : 16, bottom: 6),
      BlockTypes.heading5 => EdgeInsets.only(top: first ? 0 : 14, bottom: 5),
      BlockTypes.heading6 => EdgeInsets.only(top: first ? 0 : 12, bottom: 5),
      BlockTypes.paragraph => const EdgeInsets.only(top: 2, bottom: 10),
      BlockTypes.quote => const EdgeInsets.only(top: 8, bottom: 12),
      BlockTypes.code => const EdgeInsets.only(top: 10, bottom: 14),
      BlockTypes.math => const EdgeInsets.only(top: 10, bottom: 14),
      BlockTypes.mermaid => const EdgeInsets.only(top: 10, bottom: 14),
      BlockTypes.rawMarkdown => const EdgeInsets.only(top: 10, bottom: 14),
      BlockTypes.table => const EdgeInsets.only(top: 10, bottom: 14),
      // Notion-like toggle: tight vertical rhythm with surrounding prose.
      BlockTypes.toggle => const EdgeInsets.only(top: 1, bottom: 1),
      BlockTypes.toc => const EdgeInsets.only(top: 10, bottom: 14),
      BlockTypes.divider => const EdgeInsets.symmetric(vertical: 14),
      _ => const EdgeInsets.only(top: 4, bottom: 10),
    }, spacingScale);
  }

  EdgeInsets _scaleVerticalSpacing(EdgeInsets insets, double scale) {
    if (scale == 1) return insets;
    return EdgeInsets.fromLTRB(
      insets.left,
      insets.top * scale,
      insets.right,
      insets.bottom * scale,
    );
  }

  double _dragGhostMaxWidth() {
    final editorWidth = _editorWidth();
    final paddedWidth = editorWidth - widget.padding.horizontal - 54;
    return math.max(160, paddedWidth);
  }

  bool _isListType(String? type) {
    return type == BlockTypes.bulletList ||
        type == BlockTypes.numberedList ||
        type == BlockTypes.todo;
  }

  double _editorWidth() {
    final context = _editorKey.currentContext;
    if (context == null || !context.mounted) return widget.toolbarBreakpoint;
    final RenderObject? renderObject;
    try {
      renderObject = context.findRenderObject();
    } on FlutterError {
      return widget.toolbarBreakpoint;
    }
    final box = renderObject as RenderBox?;
    if (box == null || !box.hasSize) return widget.toolbarBreakpoint;
    return box.size.width;
  }

  @override
  Widget build(BuildContext context) {
    final blocks = widget.controller.document.blocks;
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final cursorColor = widget.cursorColor ?? editorTheme.cursor;
    // Cap opaque host selection colors so full-block washes match inline
    // span fills and stay readable over code/table surfaces.
    final selectionColor = blockEditorSelectionFill(
      widget.selectionColor ?? editorTheme.selection,
    );

    final list = LayoutBuilder(
      builder: (context, constraints) {
        // Fit the grip inside the existing page inset on compact file panes.
        final compactGrip =
            widget.markdownOnly &&
            !widget.readOnly &&
            widget.padding.left >= 20 &&
            constraints.maxWidth - widget.padding.horizontal < 600;
        return ListView.builder(
          controller: _scrollController,
          physics: const ClampingScrollPhysics(
            parent: RangeMaintainingScrollPhysics(),
          ),
          padding: compactGrip
              ? widget.padding.copyWith(left: widget.padding.left - 20)
              : widget.padding,
          itemCount: blocks.length,
          itemBuilder: (context, index) {
            // Text changes notify mounted items directly. A recycled row must
            // still mount from the live document, not the builder's old snapshot.
            final liveBlocks = widget.controller.document.blocks;
            if (index >= liveBlocks.length) return null;
            final rawNode = liveBlocks[index];
            final blockKey = _keyForBlock(rawNode.id);
            final number = rawNode.type == BlockTypes.numberedList
                ? _resolveNumber(blocks, index)
                : 1;
            final node = rawNode.type == BlockTypes.numberedList
                ? rawNode.copyWith(
                    attributes: {...rawNode.attributes, 'number': number},
                  )
                : rawNode;

            final spacing = _spacingForBlock(context, blocks, index);
            final child = BlockDropTarget(
              index: index,
              blockId: rawNode.id,
              onEvent: _handleEvent,
              totalBlocks: blocks.length,
              blockIdResolver: (dragIndex) =>
                  dragIndex < blocks.length ? blocks[dragIndex].id : null,
              child: Padding(
                padding: spacing,
                child: BlockDragHandle(
                  compact: compactGrip,
                  index: index,
                  blockId: rawNode.id,
                  onEvent: _handleEvent,
                  readOnly: widget.readOnly,
                  onActionMenuRequested: widget.readOnly
                      ? null
                      : _showActionMenu,
                  onAddBlockRequested: widget.readOnly
                      ? null
                      : () => _insertParagraphAfterBlock(rawNode.id),
                  feedbackWidget: BlockGhost(
                    node: rawNode,
                    width: _dragGhostMaxWidth(),
                  ),
                  child: KeyedSubtree(
                    key: blockKey,
                    child: _BlockItemWidget(
                      agentBlockId: widget.agentBlockId,
                      editorFocusNode: _focusNode,
                      initialNode: node,
                      controller: widget.controller,
                      chromeListenable: _chrome,
                      paintSelectionOverContent: _usesBlockLevelSelection(
                        rawNode.type,
                      ),
                      cursorColor: cursorColor,
                      selectionColor: selectionColor,
                      onEvent: _handleEvent,
                    ),
                  ),
                ),
              ),
            );
            return child;
          },
        );
      },
    );
    final selectionSurface = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handleSelectionPointerDown,
      onPointerMove: _handleSelectionPointerMove,
      onPointerUp: _handleSelectionPointerUp,
      onPointerCancel: _handleSelectionPointerCancel,
      child: list,
    );

    if (widget.readOnly) {
      return BlockEditorScope(
        controller: widget.controller,
        variables: widget.variables,
        readOnly: true,
        cursorColor: cursorColor,
        selectionColor: selectionColor,
        sourceEditingConfig: widget.sourceEditingConfig,
        referenceActions: widget.referenceActions,
        imageConfig: widget.imageConfig,
        videoConfig: widget.videoConfig,
        youTubeConfig: widget.youTubeConfig,
        fileConfig: widget.fileConfig,
        codeConfig: widget.codeConfig,
        calloutConfig: widget.calloutConfig,
        linkConfig: widget.linkConfig,
        nestedBlockBuilder: _buildNestedBlock,
        child: selectionSurface,
      );
    }

    final focusedEditor = Focus(
      key: _editorKey,
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: selectionSurface,
    );

    final menuLayer = OverlayPortal(
      controller: _slashMenuController,
      overlayChildBuilder: (_) => SlashCommandMenu(
        key: _slashMenuKey,
        controller: widget.controller,
        ops: _ops,
        anchorKey: _slashTriggerBlockId != null
            ? _blockKeys[_slashTriggerBlockId]
            : null,
        editorKey: _editorKey,
        editorFocusNode: _focusNode,
        triggerBlockId: _slashTriggerBlockId ?? '',
        triggerOffset: _slashTriggerOffset,
        onDismiss: _hideSlashMenu,
        allowedBlockTypes: widget.slashCommandAllowlist,
        triggerRect: _slashAnchor,
        editorScrollController: _scrollController,
      ),
      child: OverlayPortal(
        controller: _actionMenuController,
        overlayChildBuilder: (_) => BlockActionMenu(
          controller: widget.controller,
          blockId: _actionMenuBlockId ?? '',
          globalPosition: _actionMenuPosition,
          markdownOnly: widget.markdownOnly,
          editorKey: _editorKey,
          onDismiss: _hideActionMenu,
        ),
        child: focusedEditor,
      ),
    );

    final editorChild = widget.showFormattingToolbar
        ? OverlayPortal(
            controller: _toolbarController,
            overlayChildBuilder: (_) => FormattingToolbar(
              markdownOnly: widget.markdownOnly,
              controller: widget.controller,
              ops: _ops,
              anchorKey: _anchorKeyForSelection(),
              editorKey: _editorKey,
              toolbarBreakpoint: widget.toolbarBreakpoint,
              availableWidth: _editorWidth(),
              onColorPickerRequested: widget.onColorPickerRequested,
            ),
            child: menuLayer,
          )
        : menuLayer;

    return BlockEditorScope(
      controller: widget.controller,
      variables: widget.variables,
      readOnly: false,
      cursorColor: cursorColor,
      selectionColor: selectionColor,
      onEmbeddedInputFocusChanged: _handleEmbeddedInputFocusChanged,
      onInlineLinkActivated: widget.markdownOnly
          ? _openMarkdownLink
          : widget.onInlineLinkActivated,
      sourceEditingConfig: widget.sourceEditingConfig,
      referenceActions: widget.referenceActions,
      imageConfig: widget.imageConfig,
      videoConfig: widget.videoConfig,
      youTubeConfig: widget.youTubeConfig,
      fileConfig: widget.fileConfig,
      codeConfig: widget.codeConfig,
      calloutConfig: widget.calloutConfig,
      linkConfig: widget.linkConfig,
      nestedBlockBuilder: _buildNestedBlock,
      child: editorChild,
    );
  }
}

List<String> _tableHeaders(BlockNode node) {
  final raw = node.attributes['headers'];
  if (raw is Iterable<Object?>) {
    final headers = raw.map((item) => item?.toString() ?? '').toList();
    if (headers.isNotEmpty) return headers;
  }
  return ['Column 1', 'Column 2'];
}

List<List<String>> _tableRows(BlockNode node, int columnCount) {
  final raw = node.attributes['rows'];
  if (raw is Iterable<Object?>) {
    final rows = raw
        .whereType<Iterable<Object?>>()
        .map((row) => _normalizeTableRow(row, columnCount))
        .toList();
    if (rows.isNotEmpty) return rows;
  }
  return List.generate(2, (_) => List.filled(columnCount, '', growable: true));
}

List<String> _tableAlignments(BlockNode node) {
  final raw = node.attributes['alignments'];
  if (raw is! Iterable<Object?>) return <String>[];
  return raw.map((item) => item?.toString() ?? '').toList();
}

Map<int, double> _tableDimensionMap(Object? raw) {
  if (raw is! Map) return <int, double>{};
  final result = <int, double>{};
  for (final entry in raw.entries) {
    final index = int.tryParse(entry.key.toString());
    final dimension = _parseDimension(entry.value);
    if (index == null || dimension == null || !dimension.isFinite) continue;
    result[index] = dimension;
  }
  return result;
}

Map<String, double> _dimensionAttributeMap(Map<int, double> dimensions) {
  return {
    for (final entry in dimensions.entries)
      if (entry.value.isFinite) entry.key.toString(): entry.value,
  };
}

Map<String, double> _insertDimensionAttribute(Object? raw, int index) {
  final dimensions = _tableDimensionMap(raw);
  if (dimensions.isEmpty) return const {};
  final shifted = <int, double>{};
  for (final entry in dimensions.entries) {
    shifted[entry.key >= index ? entry.key + 1 : entry.key] = entry.value;
  }
  return _dimensionAttributeMap(shifted);
}

Map<String, double> _deleteDimensionAttribute(Object? raw, int index) {
  final dimensions = _tableDimensionMap(raw);
  if (dimensions.isEmpty) return const {};
  final shifted = <int, double>{};
  for (final entry in dimensions.entries) {
    if (entry.key == index) continue;
    shifted[entry.key > index ? entry.key - 1 : entry.key] = entry.value;
  }
  return _dimensionAttributeMap(shifted);
}

double? _parseDimension(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}

List<String> _normalizeTableRow(Iterable<Object?> row, int columnCount) {
  final cells = row.map((item) => item?.toString() ?? '').toList();
  if (cells.length == columnCount) return cells;
  if (cells.length > columnCount) return cells.sublist(0, columnCount);
  return [...cells, ...List.filled(columnCount - cells.length, '')];
}

final class _RichTextRendererEntry {
  const _RichTextRendererEntry({required this.context, required this.widget});

  final BuildContext context;
  final RichTextRenderer widget;
}

class _BlockItemWidget extends StatefulWidget {
  const _BlockItemWidget({
    super.key,
    this.agentBlockId,
    required this.editorFocusNode,
    required this.initialNode,
    required this.controller,
    required this.chromeListenable,
    required this.cursorColor,
    required this.selectionColor,
    required this.onEvent,
    this.paintSelectionOverContent = false,
  });

  final ValueListenable<String?>? agentBlockId;
  final FocusNode editorFocusNode;

  final BlockNode initialNode;
  final BlockController controller;
  final ValueListenable<_BlockChrome> chromeListenable;
  final Color cursorColor;
  final Color selectionColor;
  final void Function(BlockEvent) onEvent;

  /// True for code/table/media — wash paints above opaque surfaces.
  final bool paintSelectionOverContent;

  @override
  State<_BlockItemWidget> createState() => _BlockItemWidgetState();
}

class _BlockItemWidgetState extends State<_BlockItemWidget> {
  late BlockNode _node;
  StreamSubscription<BlockNode>? _blockSub;
  late _BlockChrome _chrome;
  late EditorSelection _localSelection;
  late bool _covered;
  late bool _wholeBlockFocus;
  late TextRange _composing;

  /// Blocks with no inline caret of their own: when a collapsed selection
  /// lands on them (arrow navigation, tap), the whole block highlights so
  /// the cursor never disappears (Notion-style).
  static bool _blockLevelCaretType(String type) {
    switch (type) {
      case BlockTypes.divider:
      case BlockTypes.image:
      case BlockTypes.video:
      case BlockTypes.youtube:
      case BlockTypes.file:
      case BlockTypes.link:
      case BlockTypes.toc:
      case BlockTypes.math:
      case BlockTypes.mermaid:
      case BlockTypes.rawMarkdown:
        return true;
      default:
        return false;
    }
  }

  BlockNode _applyTransientAttributes(BlockNode updated) {
    final transientNumber = widget.initialNode.attributes['number'];
    if (widget.initialNode.type != BlockTypes.numberedList ||
        transientNumber == null) {
      return updated;
    }
    return updated.copyWith(
      attributes: {...updated.attributes, 'number': transientNumber},
    );
  }

  void _applyChrome(_BlockChrome chrome, {required bool notify}) {
    final blockId = widget.initialNode.id;
    final selection = chrome.selection;
    final involves = _selectionInvolves(selection, blockId);
    final covered = _isBlockCovered(selection, blockId);
    final focused =
        selection is CollapsedSelection && selection.point.blockId == blockId;
    final composing = focused ? chrome.composing : TextRange.empty;
    final wholeBlockFocus =
        focused && _blockLevelCaretType(widget.initialNode.type);
    final local = involves
        ? (covered ? EditorSelection.none : selection)
        : EditorSelection.none;

    final changed =
        covered != _covered ||
        wholeBlockFocus != _wholeBlockFocus ||
        local != _localSelection ||
        composing != _composing;
    _chrome = chrome;
    _covered = covered;
    _wholeBlockFocus = wholeBlockFocus;
    _localSelection = local;
    _composing = composing;
    if (notify && changed && mounted) {
      setState(() {});
    }
  }

  bool _selectionInvolves(EditorSelection sel, String blockId) {
    if (sel is CollapsedSelection) return sel.point.blockId == blockId;
    if (sel is! ExpandedSelection) return false;
    final ids = widget.controller.selectedBlockIds;
    return ids.contains(blockId);
  }

  bool _isBlockCovered(EditorSelection sel, String blockId) {
    if (sel is! ExpandedSelection) return false;
    final covered = widget.controller.selectedBlockIds;
    if (!covered.contains(blockId)) return false;
    final node = widget.controller.document.findById(blockId);
    if (node == null) return false;
    if (covered.length >= 3 &&
        covered.sublist(1, covered.length - 1).contains(blockId)) {
      return true;
    }
    if (covered.length >= 2 && widget.paintSelectionOverContent) {
      return true;
    }
    if (covered.length == 1 && covered.single == blockId) {
      final length = node.delta?.plainText.length ?? 0;
      final ids = widget.controller.document
          .flatten()
          .map((b) => b.id)
          .toList();
      final resolved = sel.resolveOrder(ids);
      if (resolved.start.blockId != blockId ||
          resolved.end.blockId != blockId) {
        return false;
      }
      if (widget.paintSelectionOverContent && length == 0) return true;
      return resolved.start.offset == 0 && resolved.end.offset >= length;
    }
    return false;
  }

  void _onChrome() => _applyChrome(widget.chromeListenable.value, notify: true);

  @override
  void initState() {
    super.initState();
    _node = widget.initialNode;
    _chrome = widget.chromeListenable.value;
    _covered = false;
    _wholeBlockFocus = false;
    _localSelection = EditorSelection.none;
    _composing = TextRange.empty;
    _applyChrome(_chrome, notify: false);
    widget.chromeListenable.addListener(_onChrome);
    _blockSub = widget.controller.streamForBlock(widget.initialNode.id).listen((
      updated,
    ) {
      if (mounted) setState(() => _node = _applyTransientAttributes(updated));
    });
  }

  @override
  void didUpdateWidget(_BlockItemWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chromeListenable != widget.chromeListenable) {
      oldWidget.chromeListenable.removeListener(_onChrome);
      widget.chromeListenable.addListener(_onChrome);
      _applyChrome(widget.chromeListenable.value, notify: true);
    }
    if (oldWidget.initialNode.id != widget.initialNode.id ||
        oldWidget.controller != widget.controller) {
      _blockSub?.cancel();
      _node = widget.initialNode;
      _blockSub = widget.controller
          .streamForBlock(widget.initialNode.id)
          .listen((updated) {
            if (mounted) {
              setState(() => _node = _applyTransientAttributes(updated));
            }
          });
      _applyChrome(widget.chromeListenable.value, notify: true);
    } else {
      _node = widget.initialNode;
    }
  }

  @override
  void dispose() {
    widget.chromeListenable.removeListener(_onChrome);
    _blockSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveSelection = _covered
        ? EditorSelection.none
        : _localSelection;
    return BlockSelectionOverlay(
      // Whole-block focus keeps the cursor visible on caret-less blocks.
      isCovered: _covered || _wholeBlockFocus,
      highlightColor: widget.selectionColor,
      paintOverContent: widget.paintSelectionOverContent,
      child: ListenableBuilder(
        listenable: widget.editorFocusNode,
        builder: (context, child) => BlockCursor(
          blockId: _node.id,
          delta: _node.delta ?? TextDelta.empty(),
          selection: effectiveSelection,
          cursorColor: widget.editorFocusNode.hasPrimaryFocus
              ? widget.cursorColor
              : Colors.transparent,
          child: child,
        ),
        child: _AgentMarker(
          signal: widget.agentBlockId,
          blockId: _node.id,
          child: CompositionScope(
            blockId: _node.id,
            range: _composing,
            child: BlockRenderer(
              node: _node,
              onEvent: widget.onEvent,
              selection: effectiveSelection,
            ),
          ),
        ),
      ),
    );
  }
}

class _AgentMarker extends StatelessWidget {
  const _AgentMarker({
    required this.signal,
    required this.blockId,
    required this.child,
  });

  final ValueListenable<String?>? signal;
  final String blockId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final listenable = signal;
    if (listenable == null) return child;
    const color = Color(0xff6544c8);
    return ValueListenableBuilder<String?>(
      valueListenable: listenable,
      child: child,
      builder: (context, activeId, content) => Stack(
        clipBehavior: Clip.none,
        children: [
          content!,
          if (activeId == blockId)
            const Positioned(
              left: -3,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: ColoredBox(color: color, child: SizedBox(width: 2)),
              ),
            ),
          if (activeId == blockId)
            const Positioned(
              right: 0,
              top: -8,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    child: Text(
                      'Agent',
                      style: TextStyle(color: Colors.white, fontSize: 10),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
