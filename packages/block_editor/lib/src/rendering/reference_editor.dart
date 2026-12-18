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
    this.actions,
  });
  final String type;
  final BlockNode? initial;
  final BlockReferenceActions? actions;
  final VoidCallback onCancel;
  final ValueChanged<BlockReference> onAccept;
  @override
  State<ReferenceEditor> createState() => _ReferenceEditorState();
}

class _ReferenceEditorState extends State<ReferenceEditor> {
  late final _target = TextEditingController(
    text: widget.initial?.attributes['url'] as String?,
  );
  late final _label = TextEditingController(
    text:
        widget.initial?.attributes[widget.type == BlockTypes.image
                ? 'alt'
                : 'title']
            as String?,
  );
  final _focus = FocusNode();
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
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (_picking) return;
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
    final title =
        (widget.initial == null ? 'Insert ' : 'Edit ') +
        (type == BlockTypes.youtube ? 'YouTube video' : name.toLowerCase());
    final canPick =
        widget.actions?.pick != null &&
        BlockReference.localTypes.contains(type);
    final hint = switch (type) {
      BlockTypes.youtube => 'YouTube URL or video ID',
      BlockTypes.link => 'URL or file path',
      _ => '$name URL or path',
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
        focusNode: primary ? _focus : null,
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
        decoration: InputDecoration(
          visualDensity: VisualDensity.standard,
          hintText: placeholder,
          hintStyle: small.copyWith(color: t.mutedForeground),
          isDense: true,
          filled: true,
          fillColor: t.background,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 10,
          ),
          border: border(t.border),
          enabledBorder: border(t.border),
          focusedBorder: border(t.ring),
          hoverColor: Colors.transparent,
        ),
      );
    }

    Widget action(String text, VoidCallback? onTap, {bool primary = false}) =>
        TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.standard,
            textStyle: small,
            foregroundColor: primary
                ? t.primaryForeground
                : t.popoverForeground,
            backgroundColor: primary ? t.primary : Colors.transparent,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            shape: RoundedRectangleBorder(borderRadius: radius),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            text,
            style: small.copyWith(
              color: primary ? t.primaryForeground : t.popoverForeground,
              fontWeight: FontWeight.w500,
            ),
          ),
        );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
      },
      child: FocusTraversalGroup(
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      referenceIcons[type],
                      color: t.mutedForeground,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: small.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: field(
                        'reference-target',
                        _target,
                        hint,
                        primary: true,
                      ),
                    ),
                    if (canPick) ...[
                      const SizedBox(width: 7),
                      Semantics(
                        label: 'Choose file',
                        button: true,
                        child: BlockEditorTooltip(
                          message: 'Choose a local file',
                          child: IconButton(
                            key: const ValueKey('reference-browse'),
                            icon: const Icon(LucideIcons.folderOpen, size: 16),
                            onPressed: _picking ? null : _browse,
                            style: IconButton.styleFrom(
                              foregroundColor: t.popoverForeground,
                              minimumSize: const Size(38, 38),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: radius,
                                side: BorderSide(color: t.border),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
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
                const SizedBox(height: 8),
                field('reference-label', _label, '$labelHint (optional)'),
                const SizedBox(height: 14),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    action('Cancel', widget.onCancel),
                    action(
                      widget.initial == null ? 'Insert' : 'Save',
                      _picking ? null : _submit,
                      primary: true,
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
