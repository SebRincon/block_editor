import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show LucideIcons;

const referenceIcons = {
  BlockTypes.link: LucideIcons.link,
  BlockTypes.image: LucideIcons.image,
  BlockTypes.file: LucideIcons.paperclip,
  BlockTypes.video: LucideIcons.film,
  BlockTypes.youtube: LucideIcons.squarePlay,
};

/// Only the confirmed value leaves this form. Cancel and picker dismissal
/// leave both the slash query and the editor undo stack untouched.
class ReferenceEditor extends StatefulWidget {
  const ReferenceEditor({
    super.key,
    required this.type,
    required this.onCancel,
    required this.onAccept,
    this.initial,
    this.inlineTarget,
    this.onRemove,
    this.onFragment,
    this.actions,
  });
  final String type;
  final BlockNode? initial;

  /// Non-null when editing the URL of a text selection. Its label is the text.
  final String? inlineTarget;
  final VoidCallback? onRemove;
  final ValueChanged<String>? onFragment;
  final BlockReferenceActions? actions;
  final VoidCallback onCancel;
  final ValueChanged<BlockReference> onAccept;
  @override
  State<ReferenceEditor> createState() => _ReferenceEditorState();
}

class _ReferenceEditorState extends State<ReferenceEditor> {
  late final _target = TextEditingController(
    text: widget.inlineTarget ?? widget.initial?.attributes['url'] as String?,
  );
  late final _label = TextEditingController(
    text:
        widget.initial?.attributes[widget.type == BlockTypes.image
                ? 'alt'
                : 'title']
            as String?,
  );
  final _focus = FocusNode();
  final _labelFocus = FocusNode();
  late bool _showLabel = widget.initial != null;
  bool _picking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // A slash invocation starts with the document already focused. A passive
    // autofocus request in the same scope would leave typing in the editor.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _label.dispose();
    _target.dispose();
    _labelFocus.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (_picking) return;
    final target = _target.text.trim();
    if (widget.inlineTarget != null &&
        target.startsWith('#') &&
        target.length > 1 &&
        !target.contains(RegExp(r'[\s()]'))) {
      widget.onFragment?.call(target);
      return;
    }
    try {
      widget.onAccept(
        BlockReference.parse(widget.type, _target.text, _label.text),
      );
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      _focus.requestFocus();
    }
  }

  Future<void> _browse() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final path = await widget.actions!.pick!(widget.type);
      if (mounted && path != null) {
        _target.value = TextEditingValue(
          text: path,
          selection: TextSelection.collapsed(offset: path.length),
        );
        _error = null;
      }
    } catch (_) {
      if (mounted) {
        _error = 'Could not choose a file. Try again or paste a path.';
      }
    } finally {
      if (mounted) {
        setState(() => _picking = false);
        _focus.requestFocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = BlockEditorThemeData.fromContext(context);
    final type = widget.type;
    final name = BlockReference.names[type]!;
    final canPick =
        widget.actions?.pick != null &&
        BlockReference.localTypes.contains(type);
    final hint = switch (type) {
      BlockTypes.youtube => 'YouTube URL or video ID',
      BlockTypes.link => 'Paste a link or file path',
      _ => '$name URL or file path',
    };
    final labelHint = switch (type) {
      BlockTypes.image => 'Alt text',
      BlockTypes.link => 'Link text',
      _ => 'Display name',
    };
    final radius = BorderRadius.circular(t.radiusMd);
    final small = DefaultTextStyle.of(context).style
        .merge(t.smallStyle)
        .copyWith(
          fontSize: 13,
          height: 1.35,
          fontWeight: FontWeight.w400,
          color: t.popoverForeground,
        );
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: color),
    );
    Widget field(
      String key,
      TextEditingController controller,
      String placeholder, {
      bool primary = false,
    }) {
      return TextField(
        key: ValueKey(key),
        controller: controller,
        focusNode: primary ? _focus : _labelFocus,
        enabled: !_picking,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: primary
            ? (_) {
                if (_error != null) setState(() => _error = null);
              }
            : null,
        onSubmitted: (_) => _submit(),
        onEditingComplete: () {},
        style: small,
        cursorColor: t.cursor,
        textInputAction: TextInputAction.done,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          visualDensity: VisualDensity.standard,
          hintText: placeholder,
          hintStyle: small.copyWith(color: t.mutedForeground),
          isDense: true,
          filled: true,
          fillColor: t.background,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 7,
          ),
          prefixIcon: Icon(
            primary ? referenceIcons[type] : LucideIcons.type,
            size: 16,
            color: t.mutedForeground,
          ),
          prefixIconConstraints: const BoxConstraints.tightFor(width: 32),
          suffixIconConstraints: const BoxConstraints(),
          suffixIcon: primary && canPick
              ? Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: BlockEditorTooltip(
                    message: 'Choose a local file',
                    child: IconButton(
                      key: const ValueKey('reference-browse'),
                      onPressed: _picking ? null : _browse,
                      icon: const Icon(
                        LucideIcons.folderOpen,
                        size: 16,
                        semanticLabel: 'Choose a local file',
                      ),
                      style: IconButton.styleFrom(
                        visualDensity: VisualDensity.standard,
                        foregroundColor: t.popoverForeground,
                        minimumSize: const Size.square(28),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(t.radiusSm),
                        ),
                      ),
                    ),
                  ),
                )
              : null,
          border: border(t.border),
          enabledBorder: border(t.border),
          focusedBorder: border(t.ring),
          hoverColor: Colors.transparent,
        ),
      );
    }

    Widget action(
      String text,
      VoidCallback? onTap, {
      bool primary = false,
      bool add = false,
    }) {
      final color = primary
          ? t.primaryForeground
          : add
          ? t.mutedForeground
          : t.popoverForeground;
      return TextButton(
        key: add ? const ValueKey('reference-add-label') : null,
        onPressed: onTap,
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.standard,
          foregroundColor: color,
          backgroundColor: primary ? t.primary : Colors.transparent,
          minimumSize: const Size(0, 28),
          padding: EdgeInsets.symmetric(horizontal: add ? 5 : 10, vertical: 5),
          shape: RoundedRectangleBorder(borderRadius: radius),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (add) ...[
              Icon(LucideIcons.plus, size: 14, color: color),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                text,
                style: small.copyWith(
                  color: color,
                  fontWeight: primary ? FontWeight.w500 : FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
      },
      child: FocusTraversalGroup(
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                field('reference-target', _target, hint, primary: true),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(3, 6, 3, 0),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: small.copyWith(
                          color: t.destructive,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                if (_showLabel) ...[
                  const SizedBox(height: 6),
                  field('reference-label', _label, '$labelHint (optional)'),
                ],
                const SizedBox(height: 8),
                OverflowBar(
                  alignment: _showLabel || widget.inlineTarget != null
                      ? MainAxisAlignment.end
                      : MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.end,
                  overflowSpacing: 4,
                  spacing: 4,
                  children: [
                    if (!_showLabel && widget.inlineTarget == null)
                      action(
                        labelHint,
                        _picking
                            ? null
                            : () {
                                setState(() => _showLabel = true);
                                _labelFocus.requestFocus();
                              },
                        add: true,
                      ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (widget.inlineTarget?.isNotEmpty == true)
                          action('Remove', widget.onRemove),
                        action('Cancel', widget.onCancel),
                        action(
                          widget.inlineTarget != null
                              ? 'Apply'
                              : widget.initial == null
                              ? 'Insert'
                              : 'Save',
                          _picking ? null : _submit,
                          primary: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
