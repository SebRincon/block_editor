import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show LucideIcons;

import 'reference_editor.dart';

/// Compact controls for file-editor references. Image rendering still goes
/// through the original plugin, including the host's image builder.
class ReferenceCard extends StatefulWidget {
  const ReferenceCard({super.key, required this.node, this.preview});
  final BlockNode node;
  final Widget? preview;

  @override
  State<ReferenceCard> createState() => _ReferenceCardState();
}

class _ReferenceCardState extends State<ReferenceCard> {
  bool _failed = false;
  bool _opening = false;

  Future<void> _edit(BlockEditorScope scope) async {
    final node = widget.node;
    final controller = scope.controller!;
    final result = await showGeneralDialog<BlockReference>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Cancel',
      barrierColor: Colors.black.withValues(alpha: .16),
      transitionDuration: const Duration(milliseconds: 100),
      pageBuilder: (context, _, _) => SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: SizedBox(
              width: SlashCommandMenu.preferredWidth,
              child: BlockEditorPopupSurface(
                elevated: true,
                child: ReferenceEditor(
                  type: node.type,
                  initial: node,
                  actions: scope.referenceActions,
                  onCancel: () => Navigator.of(context).pop(),
                  onAccept: (ref) => Navigator.of(context).pop(ref),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted ||
        result == null ||
        controller.document.findById(node.id) != node) {
      return;
    }
    setState(() => _failed = false);
    controller.updateAttributes(node.id, result.toNode().attributes);
  }

  Future<void> _open(BlockEditorScope scope) async {
    if (_opening) return;
    final node = widget.node;
    setState(() {
      _opening = true;
      _failed = false;
    });
    bool ok = false;
    try {
      final ref = BlockReference.parse(
        node.type,
        node.attributes['url'] as String? ?? '',
        '',
      );
      final action = scope.referenceActions?.open;
      if (action != null) {
        ok = await action(node.type, ref.target);
      } else if (scope.onInlineLinkActivated != null) {
        scope.onInlineLinkActivated!(
          InlineLinkActivation(
            blockId: node.id,
            target: ref.target,
            kind: InlineLinkKind.url,
          ),
        );
        ok = true;
      }
    } catch (_) {
      ok = false;
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _failed = !ok && widget.node == node;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = BlockEditorScope.maybeOf(context)!;
    final t = BlockEditorThemeData.fromContext(context);
    final node = widget.node;
    final type = node.type;
    final target = node.attributes['url'] as String? ?? '';
    final caption =
        node.attributes[type == BlockTypes.image ? 'alt' : 'title']
            as String? ??
        '';
    final canOpen =
        scope.referenceActions?.open != null ||
        scope.onInlineLinkActivated != null;
    final name = BlockReference.names[type]!;
    final title = caption.isEmpty ? name : caption;
    final openLabel = type == BlockTypes.youtube
        ? 'Watch on YouTube'
        : 'Open ${name.toLowerCase()}';
    final subtitle = target.replaceAll('%20', ' ');
    return Container(
      constraints: const BoxConstraints(maxWidth: 520),
      decoration: BoxDecoration(
        color: t.muted.withValues(alpha: .34),
        borderRadius: BorderRadius.circular(t.radiusLg),
        border: Border.all(color: t.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.preview != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 2),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(t.radiusMd),
                child: widget.preview,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
            child: Row(
              children: [
                Icon(referenceIcons[type], size: 18, color: t.mutedForeground),
                const SizedBox(width: 10),
                Expanded(
                  child: MouseRegion(
                    cursor: canOpen
                        ? SystemMouseCursors.click
                        : MouseCursor.defer,
                    child: BlockEditorTooltip(
                      message: subtitle == title ? title : '$title\n$subtitle',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: canOpen ? () => _open(scope) : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.smallStyle.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: t.foreground,
                              ),
                            ),
                            if (subtitle.isNotEmpty && subtitle != title)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.xSmallStyle.copyWith(
                                  fontSize: 12,
                                  color: t.mutedForeground,
                                ),
                              ),
                            if (_failed)
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  'Could not open this destination',
                                  style: t.xSmallStyle.copyWith(
                                    fontSize: 12,
                                    color: t.destructive,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (!scope.readOnly && scope.controller != null)
                  BlockEditorIconButton(
                    key: const ValueKey('reference-edit'),
                    icon: LucideIcons.pencil,
                    tooltip: 'Edit destination',
                    onPressed: () => _edit(scope),
                  ),
                if (canOpen)
                  BlockEditorIconButton(
                    key: const ValueKey('reference-open'),
                    icon: LucideIcons.arrowUpRight,
                    tooltip: openLabel,
                    onPressed: () => _open(scope),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
