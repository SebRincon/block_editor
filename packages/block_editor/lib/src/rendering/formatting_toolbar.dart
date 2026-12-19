library;

import 'dart:math' as math;

import 'reference_editor.dart';

import 'package:flutter/material.dart';
import 'package:block_editor/block_editor.dart';

/// Compact editorial swatches (not the Material rainbow).
const List<Color> _kPaletteColors = [
  Color(0xFF0F172A), // slate-900
  Color(0xFF64748B), // slate-500
  Color(0xFFF8FAFC), // slate-50
  Color(0xFFDC2626), // red-600
  Color(0xFFEA580C), // orange-600
  Color(0xFFCA8A04), // yellow-600
  Color(0xFF16A34A), // green-600
  Color(0xFF0891B2), // cyan-600
  Color(0xFF2563EB), // blue-600
  Color(0xFF7C3AED), // violet-600
  Color(0xFFDB2777), // pink-600
  Color(0xFF92400E), // amber-800
];

String _colorToHex(Color color) {
  final r = (color.r * 255).round().toRadixString(16).padLeft(2, '0');
  final g = (color.g * 255).round().toRadixString(16).padLeft(2, '0');
  final b = (color.b * 255).round().toRadixString(16).padLeft(2, '0');
  return '#$r$g$b';
}

Color? _hexToColor(String? hex) {
  if (hex == null) return null;
  try {
    return Color(int.parse(hex.replaceFirst('#', '0xFF')));
  } catch (_) {
    return null;
  }
}

enum _AttributeState { inactive, active, mixed }

class _SelectionAttributes {
  const _SelectionAttributes({
    required this.bold,
    required this.italic,
    required this.underline,
    required this.strikethrough,
    required this.inlineCode,
    required this.highlight,
    required this.link,
    required this.textColor,
    required this.backgroundColor,
  });

  final _AttributeState bold;
  final _AttributeState italic;
  final _AttributeState underline;
  final _AttributeState strikethrough;
  final _AttributeState inlineCode;
  final _AttributeState highlight;
  final _AttributeState link;
  final _AttributeState textColor;
  final _AttributeState backgroundColor;

  static _SelectionAttributes resolve(
    ExpandedSelection sel,
    BlockDocument document,
  ) {
    final ids = document.flatten().map((b) => b.id).toList();
    final resolved = sel.resolveOrder(ids);
    final ops = <TextOp>[];

    if (resolved.start.blockId == resolved.end.blockId) {
      final node = document.findById(resolved.start.blockId);
      if (node != null) {
        ops.addAll(
          _opsInRange(node, resolved.start.offset, resolved.end.offset),
        );
      }
    } else {
      final allBlocks = document.flatten();
      final startIndex = allBlocks.indexWhere(
        (b) => b.id == resolved.start.blockId,
      );
      final endIndex = allBlocks.indexWhere(
        (b) => b.id == resolved.end.blockId,
      );
      final startNode = document.findById(resolved.start.blockId);
      if (startNode != null) {
        final len = startNode.delta?.plainText.length ?? 0;
        ops.addAll(_opsInRange(startNode, resolved.start.offset, len));
      }
      for (var i = startIndex + 1; i < endIndex; i++) {
        final node = allBlocks[i];
        final len = node.delta?.plainText.length ?? 0;
        ops.addAll(_opsInRange(node, 0, len));
      }
      final endNode = document.findById(resolved.end.blockId);
      if (endNode != null) {
        ops.addAll(_opsInRange(endNode, 0, resolved.end.offset));
      }
    }

    if (ops.isEmpty) {
      return const _SelectionAttributes(
        bold: _AttributeState.inactive,
        italic: _AttributeState.inactive,
        underline: _AttributeState.inactive,
        strikethrough: _AttributeState.inactive,
        inlineCode: _AttributeState.inactive,
        highlight: _AttributeState.inactive,
        link: _AttributeState.inactive,
        textColor: _AttributeState.inactive,
        backgroundColor: _AttributeState.inactive,
      );
    }

    return _SelectionAttributes(
      bold: _stateFor(ops, (a) => a.bold == true),
      italic: _stateFor(ops, (a) => a.italic == true),
      underline: _stateFor(ops, (a) => a.underline == true),
      strikethrough: _stateFor(ops, (a) => a.strikethrough == true),
      inlineCode: _stateFor(ops, (a) => a.inlineCode == true),
      highlight: _stateFor(ops, (a) => a.highlight == true),
      link: _stateFor(ops, (a) => a.link != null),
      textColor: _stateFor(ops, (a) => a.color != null),
      backgroundColor: _stateFor(ops, (a) => a.backgroundColor != null),
    );
  }

  static List<TextOp> _opsInRange(BlockNode node, int start, int end) {
    if (start >= end) return const [];
    final delta = node.delta;
    if (delta == null) return const [];
    final result = <TextOp>[];
    var cursor = 0;
    for (final op in delta.ops) {
      if (op is! TextOp) {
        cursor++;
        continue;
      }
      final opEnd = cursor + op.text.length;
      if (opEnd > start && cursor < end) result.add(op);
      cursor = opEnd;
    }
    return result;
  }

  static _AttributeState _stateFor(
    List<TextOp> ops,
    bool Function(InlineAttributes) test,
  ) {
    final count = ops.where((op) => test(op.attributes)).length;
    if (count == 0) return _AttributeState.inactive;
    if (count == ops.length) return _AttributeState.active;
    return _AttributeState.mixed;
  }
}

/// A context-sensitive formatting toolbar that appears over selected text.
///
/// [FormattingToolbar] is placed inside an [OverlayPortal] owned by
/// [BlockEditorWidget] and is only shown when the editor has an active
/// [ExpandedSelection] and readOnly is false.
///
/// **Display modes** are determined by comparing [availableWidth] to
/// [toolbarBreakpoint]. When the editor is wide, the toolbar floats above the
/// anchor block's render box. When narrow or when no anchor position can be
/// resolved, it pins to the bottom of the editor's own render box.
///
/// **Attribute state** — each formatting button reflects whether the
/// entire selection has the attribute (active), none of it does (inactive),
/// or only part does (mixed).
///
/// **Color buttons** — when [onColorPickerRequested] is null a built-in
/// 12-swatch palette popover opens. When non-null the callback is awaited
/// and the returned [Color] is applied if non-null. Colors are stored and
/// applied as `#RRGGBB` hex strings in [InlineAttributes].
class FormattingToolbar extends StatefulWidget {
  /// Creates a [FormattingToolbar].
  ///
  /// [anchorKey] is the [GlobalKey] of the block that anchors the floating
  /// position. May be null, in which case the bottom-pin fallback is used.
  const FormattingToolbar({
    super.key,
    required this.controller,
    required this.ops,
    required this.anchorKey,
    required this.editorKey,
    required this.toolbarBreakpoint,
    required this.availableWidth,
    this.markdownOnly = false,
    this.onColorPickerRequested,
  });

  /// The controller whose selection and document state are read.
  final BlockController controller;

  /// The editing operations delegate used to apply inline formatting.
  final EditorEditingOperations ops;

  /// Hide formatting without a portable Markdown representation.
  final bool markdownOnly;

  /// The [GlobalKey] of the anchor block widget for wide-screen positioning.
  final GlobalKey? anchorKey;

  /// The [GlobalKey] of the [BlockEditorWidget] for narrow-screen positioning.
  final GlobalKey editorKey;

  /// Width threshold in logical pixels controlling display mode.
  final double toolbarBreakpoint;

  /// Current available width of the editor in logical pixels.
  final double availableWidth;

  /// Optional callback for custom color pickers.
  ///
  /// Receives the current color of the selection as a [Color] converted from
  /// the stored hex string, or null if no color is set. When non-null this is
  /// awaited and the returned [Color] is converted to a `#RRGGBB` hex string
  /// and applied. When null the built-in palette popover is used.
  final Future<Color?> Function(Color? currentColor)? onColorPickerRequested;

  @override
  State<FormattingToolbar> createState() => _FormattingToolbarState();
}

class _FormattingToolbarState extends State<FormattingToolbar> {
  /// Approximate shrink-wrap width for clamping; real bar sizes itself.
  static const double _toolbarWidth = 320.0;
  static const double _toolbarHeight = 40.0;

  Offset _computePosition(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final isWide = widget.availableWidth >= widget.toolbarBreakpoint;

    if (isWide && widget.anchorKey != null) {
      final anchorBox =
          widget.anchorKey!.currentContext?.findRenderObject() as RenderBox?;
      if (anchorBox != null && anchorBox.hasSize) {
        final global = anchorBox.localToGlobal(Offset.zero);
        final rawX = global.dx + anchorBox.size.width / 2 - _toolbarWidth / 2;
        final x = rawX.clamp(8.0, screenSize.width - _toolbarWidth - 8.0);
        final y = (global.dy - _toolbarHeight - 10.0).clamp(
          8.0,
          screenSize.height - _toolbarHeight - 8.0,
        );
        return Offset(x, y);
      }
    }

    final editorBox =
        widget.editorKey.currentContext?.findRenderObject() as RenderBox?;
    if (editorBox != null && editorBox.hasSize) {
      final global = editorBox.localToGlobal(Offset.zero);
      final rawX = global.dx + editorBox.size.width / 2 - _toolbarWidth / 2;
      return Offset(
        rawX.clamp(8.0, screenSize.width - _toolbarWidth - 8.0),
        (global.dy + editorBox.size.height - _toolbarHeight).clamp(
          8.0,
          screenSize.height - _toolbarHeight - 8.0,
        ),
      );
    }

    return Offset(
      (screenSize.width - _toolbarWidth) / 2,
      screenSize.height - _toolbarHeight - 16.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection) return const SizedBox.shrink();

    final position = _computePosition(context);
    final editorTheme = BlockEditorThemeData.fromContext(context);

    return Positioned(
      left: position.dx,
      top: position.dy,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: editorTheme.popover,
          borderRadius: BorderRadius.circular(editorTheme.radiusMd + 2),
          border: Border.all(color: editorTheme.border.withValues(alpha: 0.9)),
          boxShadow: [
            BoxShadow(
              color: editorTheme.foreground.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
            BoxShadow(
              color: editorTheme.foreground.withValues(alpha: 0.04),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: FormattingToolbarControls(
            controller: widget.controller,
            ops: widget.ops,
            markdownOnly: widget.markdownOnly,
            onColorPickerRequested: widget.onColorPickerRequested,
            mainAxisAlignment: MainAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
          ),
        ),
      ),
    );
  }
}

/// Inline formatting controls for an active [ExpandedSelection].
///
/// Unlike [FormattingToolbar], this widget does not position itself in an
/// overlay. Hosts can embed it in their own chrome, for example a pinned editor
/// toolbar. It renders nothing when the controller selection is not expanded.
class FormattingToolbarControls extends StatefulWidget {
  /// Creates inline formatting controls.
  const FormattingToolbarControls({
    super.key,
    required this.controller,
    required this.ops,
    this.markdownOnly = false,
    this.onColorPickerRequested,
    this.editorFocusNode,
    this.boundsKey,
    this.selectionAnchor,
    this.mainAxisAlignment = MainAxisAlignment.spaceEvenly,
    this.mainAxisSize = MainAxisSize.max,
  });

  /// The controller whose selection and document state are read.
  final BlockController controller;

  /// The editing operations delegate used to apply inline formatting.
  final EditorEditingOperations ops;

  /// Hide formatting without a portable Markdown representation.
  final bool markdownOnly;

  /// Optional callback for custom color pickers.
  final Future<Color?> Function(Color? currentColor)? onColorPickerRequested;

  /// How controls are distributed along the row.
  final MainAxisAlignment mainAxisAlignment;

  /// Return keyboard input to the host document after a popover closes.
  final FocusNode? editorFocusNode;

  /// The host pane's toolbar, when the controls are pinned.
  final GlobalKey? boundsKey;

  /// Measure the text on demand, only when opening an inline editor.
  final Rect? Function()? selectionAnchor;

  /// Whether the row should consume all horizontal space or shrink-wrap.
  final MainAxisSize mainAxisSize;

  @override
  State<FormattingToolbarControls> createState() =>
      _FormattingToolbarControlsState();
}

class _FormattingToolbarControlsState extends State<FormattingToolbarControls> {
  final _textKey = GlobalKey();
  final _backgroundKey = GlobalKey();
  final _linkKey = GlobalKey();
  final _moreKey = GlobalKey();

  Rect _bounds(GlobalKey? key) {
    final box =
        (key?.currentContext ?? context).findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<T?> _popup<T>(
    GlobalKey key,
    double width,
    WidgetBuilder builder,
  ) async {
    final pane = widget.boundsKey == null ? null : _bounds(widget.boundsKey);
    final selection = key == _linkKey ? widget.selectionAnchor?.call() : null;
    final anchor =
        selection != null &&
            selection.top >= (pane?.bottom ?? 0) &&
            selection.bottom + 130 < MediaQuery.sizeOf(context).height
        ? selection
        : _bounds(key);
    final value = await showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Cancel',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 90),
      pageBuilder: (ctx, _, _) => LayoutBuilder(
        builder: (context, constraints) {
          final left = math.max(8.0, (pane?.left ?? 0.0) + 8.0);
          final right =
              math.min(constraints.maxWidth, pane?.right ?? double.infinity) -
              8;
          final w = math.min(width, math.max(0.0, right - left));
          final x =
              (anchor == selection ? anchor.left : anchor.center.dx - w / 2)
                  .clamp(left, math.max(left, right - w));
          final above =
              anchor.bottom + 140 > constraints.maxHeight && anchor.top > 150;
          return Stack(
            children: [
              Positioned(
                left: x.toDouble(),
                width: w,
                top: above ? null : anchor.bottom + 8,
                bottom: above ? constraints.maxHeight - anchor.top + 8 : null,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(
                      0.0,
                      (above
                              ? anchor.top
                              : constraints.maxHeight - anchor.bottom) -
                          16,
                    ),
                  ),
                  child: BlockEditorPopupSurface(
                    elevated: true,
                    child: builder(ctx),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (mounted) widget.editorFocusNode?.requestFocus();
    return value;
  }

  Future<void> _handleColorButton({required bool isBackground}) async {
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection) return;

    final ids = widget.controller.document.flatten().map((b) => b.id).toList();
    final resolved = sel.resolveOrder(ids);
    final node = widget.controller.document.findById(resolved.start.blockId);

    String? currentHex;
    if (node?.delta != null) {
      var offset = 0;
      for (final op in node!.delta!.ops) {
        offset += op is TextOp ? op.text.length : 1;
        if (op is TextOp && offset > resolved.start.offset) {
          currentHex = isBackground
              ? op.attributes.backgroundColor
              : op.attributes.color;
          break;
        }
      }
    }

    final picker = widget.onColorPickerRequested;
    final picked = picker != null
        ? await picker(_hexToColor(currentHex))
        : await _popup<Color>(
            isBackground ? _backgroundKey : _textKey,
            196,
            (ctx) => _PalettePopover(
              currentHex: currentHex,
              onColorSelected: (value) => Navigator.of(ctx).pop(value),
            ),
          );
    if (picked == null || !mounted || widget.controller.selection != sel) {
      return;
    }
    _applyColorHex(
      picked.a == 0 ? '' : _colorToHex(picked),
      isBackground: isBackground,
    );
  }

  void _applyColorHex(String hex, {required bool isBackground}) {
    final attrs = isBackground
        ? InlineAttributes(backgroundColor: hex)
        : InlineAttributes(color: hex);
    widget.ops.applyAttributes(attrs);
  }

  Future<void> _promptLink() async {
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection) return;
    String initial = '';
    final ids = widget.controller.document.flatten().map((b) => b.id).toList();
    final resolved = sel.resolveOrder(ids);
    if (resolved.start.blockId == resolved.end.blockId) {
      final node = widget.controller.document.findById(resolved.start.blockId);
      var cursor = 0;
      for (final op in node?.delta?.ops ?? const <DeltaOp>[]) {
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
    final url = await _popup<String>(
      _linkKey,
      SlashCommandMenu.preferredWidth,
      (ctx) => ReferenceEditor(
        type: BlockTypes.link,
        inlineTarget: initial,
        onCancel: () => Navigator.of(ctx).pop(),
        onRemove: () => Navigator.of(ctx).pop(''),
        onFragment: (target) => Navigator.of(ctx).pop(target),
        onAccept: (ref) => Navigator.of(ctx).pop(ref.target),
      ),
    );
    if (url == null || !mounted || widget.controller.selection != sel) return;
    widget.ops.applyLink(url.isEmpty ? null : url);
  }

  Future<void> _more(List<_ToolbarButton> hidden) async {
    final selection = widget.controller.selection;
    final button = _bounds(_moreKey);
    final pane = widget.boundsKey == null ? null : _bounds(widget.boundsKey);
    // The shared menu nudges its origin eight pixels to the right.
    final x = pane == null
        ? button.left
        : button.left.clamp(pane.left, math.max(pane.left, pane.right - 200));
    final action = await showBlockEditorDropdown<_ToolbarButton>(
      context: context,
      globalPosition: Offset(x.toDouble(), button.bottom),
      options: [
        for (final item in hidden)
          BlockEditorMenuOption(
            value: item,
            label: item.label,
            leading: Icon(item.icon, size: 15),
            selected: item.state == _AttributeState.active,
          ),
      ],
    );
    if (!mounted || widget.controller.selection != selection) return;
    widget.editorFocusNode?.requestFocus();
    action?.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.controller.selection;
    if (sel is! ExpandedSelection) return const SizedBox.shrink();

    final attrs = _SelectionAttributes.resolve(sel, widget.controller.document);
    final editorTheme = BlockEditorThemeData.fromContext(context);

    final actions = [
      _ToolbarButton(
        icon: Icons.format_bold,
        label: 'Bold',
        state: attrs.bold,
        onPressed: widget.ops.applyBold,
      ),
      _ToolbarButton(
        icon: Icons.format_italic,
        label: 'Italic',
        state: attrs.italic,
        onPressed: widget.ops.applyItalic,
      ),
      if (!widget.markdownOnly)
        _ToolbarButton(
          icon: Icons.format_underline,
          label: 'Underline',
          state: attrs.underline,
          onPressed: widget.ops.applyUnderline,
        ),
      _ToolbarButton(
        icon: Icons.format_strikethrough,
        label: 'Strikethrough',
        state: attrs.strikethrough,
        onPressed: widget.ops.applyStrikethrough,
      ),
      _ToolbarButton(
        icon: Icons.code,
        label: 'Inline code',
        state: attrs.inlineCode,
        onPressed: widget.ops.applyInlineCode,
      ),
      _ToolbarButton(
        icon: Icons.highlight,
        label: 'Highlight',
        state: attrs.highlight,
        onPressed: widget.ops.applyHighlight,
      ),
      _ToolbarButton(
        key: _linkKey,
        icon: Icons.link,
        label: 'Link',
        state: attrs.link,
        onPressed: _promptLink,
      ),
      if (!widget.markdownOnly) ...[
        _ToolbarButton(
          key: _textKey,
          icon: Icons.format_color_text,
          label: 'Text color',
          state: attrs.textColor,
          onPressed: () => _handleColorButton(isBackground: false),
        ),
        _ToolbarButton(
          key: _backgroundKey,
          icon: Icons.format_color_fill,
          label: 'Background color',
          state: attrs.backgroundColor,
          onPressed: () => _handleColorButton(isBackground: true),
        ),
      ],
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final slots = constraints.hasBoundedWidth
            ? ((constraints.maxWidth + 1) / 29).floor()
            : actions.length;
        final more = slots < actions.length;
        final visible = more ? math.max(0, slots - 1) : actions.length;
        return IconTheme(
          data: IconThemeData(color: editorTheme.foreground, size: 15),
          child: Row(
            mainAxisAlignment: widget.mainAxisAlignment,
            mainAxisSize: widget.mainAxisSize,
            children: [
              for (final item in actions.take(visible)) ...[
                item,
                if (more || item != actions.last) const SizedBox(width: 1),
              ],
              if (more)
                Flexible(
                  child: _ToolbarButton(
                    key: _moreKey,
                    icon: Icons.more_horiz,
                    label: 'More formatting',
                    state: _AttributeState.inactive,
                    onPressed: () => _more(actions.skip(visible).toList()),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ToolbarButton extends StatefulWidget {
  const _ToolbarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.state,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final _AttributeState state;
  final VoidCallback onPressed;

  @override
  State<_ToolbarButton> createState() => _ToolbarButtonState();
}

class _ToolbarButtonState extends State<_ToolbarButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isActive = widget.state == _AttributeState.active;
    final isMixed = widget.state == _AttributeState.mixed;
    final editorTheme = BlockEditorThemeData.fromContext(context);

    final Color bg;
    if (isActive) {
      bg = editorTheme.accent;
    } else if (isMixed) {
      bg = editorTheme.muted.withValues(alpha: 0.7);
    } else if (_hovered) {
      bg = editorTheme.muted.withValues(alpha: 0.55);
    } else {
      bg = Colors.transparent;
    }

    final Color iconColor;
    if (isActive) {
      iconColor = editorTheme.foreground;
    } else if (isMixed) {
      iconColor = editorTheme.foreground.withValues(alpha: 0.78);
    } else {
      iconColor = editorTheme.mutedForeground;
    }

    return BlockEditorTooltip(
      message: widget.label,
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            width: 28,
            height: 28,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(editorTheme.radiusSm),
              color: bg,
            ),
            child: Icon(widget.icon, size: 15, color: iconColor),
          ),
        ),
      ),
    );
  }
}

class _PalettePopover extends StatelessWidget {
  const _PalettePopover({
    required this.currentHex,
    required this.onColorSelected,
  });

  final String? currentHex;
  final ValueChanged<Color> onColorSelected;

  @override
  Widget build(BuildContext context) {
    const names = [
      'Ink',
      'Slate',
      'White',
      'Red',
      'Orange',
      'Yellow',
      'Green',
      'Cyan',
      'Blue',
      'Violet',
      'Pink',
      'Amber',
    ];
    final theme = BlockEditorThemeData.fromContext(context);
    return Material(
      type: MaterialType.transparency,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                for (final (i, color) in _kPaletteColors.indexed)
                  _Swatch(
                    color: color,
                    label: names[i],
                    selected: currentHex == _colorToHex(color),
                    onTap: () => onColorSelected(color),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: () => onColorSelected(Colors.transparent),
              icon: const Icon(Icons.format_color_reset_outlined, size: 15),
              label: const Text('Default color'),
              style: TextButton.styleFrom(
                foregroundColor: theme.popoverForeground,
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = BlockEditorThemeData.fromContext(context);
    return BlockEditorTooltip(
      message: label,
      child: Semantics(
        label: label,
        selected: selected,
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(5),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: selected ? theme.ring : theme.border),
              ),
              child: selected
                  ? Icon(
                      Icons.check,
                      size: 14,
                      color: color.computeLuminance() > .4
                          ? Colors.black
                          : Colors.white,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
