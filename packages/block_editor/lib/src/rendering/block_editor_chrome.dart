library;

import 'dart:async';

import 'package:flutter/material.dart' as material;
import 'package:flutter/widgets.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shadcn;

import '../theme/block_editor_theme.dart';

/// Whether a shadcn [shadcn.Theme] is in scope.
///
/// Editor chrome renders with real shadcn components (menus, tooltips) in
/// shadcn hosts — the IDE and the package's example app — and falls back to
/// Material equivalents elsewhere, mirroring how
/// [BlockEditorThemeData.fromContext] resolves its tokens. Widget tests that
/// mount a bare `MaterialApp` therefore keep working without a shadcn
/// ancestor.
bool blockEditorUsesShadcn(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<shadcn.Theme>() != null;

/// Tooltip matching host chrome: shadcn's tooltip surface when available.
class BlockEditorTooltip extends StatelessWidget {
  /// Creates a tooltip wrapper for [child].
  const BlockEditorTooltip({
    super.key,
    required this.message,
    required this.child,
    this.waitDuration = const Duration(milliseconds: 450),
    this.preferBelow = true,
    this.anchorAlignment,
  });

  /// Tooltip text.
  final String message;

  /// The widget the tooltip describes.
  final Widget child;

  /// Hover delay before the tooltip appears.
  final Duration waitDuration;

  /// Whether the tooltip prefers to sit below its anchor.
  final bool preferBelow;

  /// Overrides the vertical preference for side-mounted shadcn controls.
  final Alignment? anchorAlignment;

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return child;
    if (!blockEditorUsesShadcn(context)) {
      return material.Tooltip(
        message: message,
        waitDuration: waitDuration,
        preferBelow: preferBelow,
        child: child,
      );
    }
    final anchor =
        anchorAlignment ??
        (preferBelow ? Alignment.bottomCenter : Alignment.topCenter);
    return shadcn.Tooltip(
      waitDuration: waitDuration,
      alignment: -anchor,
      anchorAlignment: anchor,
      tooltip: (_) => _BlockTooltipSurface(message: message),
      child: child,
    );
  }
}

/// Keep the document controls and the host toolbar on the same popover tokens.
class _BlockTooltipSurface extends StatelessWidget {
  const _BlockTooltipSurface({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = shadcn.Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.popover,
          border: Border.all(color: theme.colorScheme.border),
          borderRadius: BorderRadius.circular(6),
          boxShadow: [
            BoxShadow(
              color: material.Colors.black.withValues(alpha: 0.35),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: shadcn.Text(
            message,
            style: theme.typography.sans.copyWith(
              fontSize: 12,
              height: 1.18,
              color: theme.colorScheme.popoverForeground,
              fontWeight: FontWeight.normal,
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating surface for the editor's own popups (slash menu, block action
/// menu) — the same `ModalContainer` shadcn's [shadcn.MenuPopup] paints, so
/// they pick up host surface blur/opacity instead of reading as flat
/// Material cards next to the app's menus.
class BlockEditorPopupSurface extends StatelessWidget {
  /// Wraps [child] in the host popup surface.
  const BlockEditorPopupSurface({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.elevated = false,
  });

  /// Separate a floating menu from text directly behind it.
  final bool elevated;

  /// Popup content.
  final Widget child;

  /// Inset applied inside the surface.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final radius = BorderRadius.circular(
      elevated ? editorTheme.radiusLg : editorTheme.radiusMd,
    );
    if (!blockEditorUsesShadcn(context)) {
      return material.Material(
        elevation: elevated ? 5 : 0,
        color: editorTheme.popover,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: editorTheme.border),
        ),
        child: Padding(padding: padding, child: child),
      );
    }
    final theme = shadcn.Theme.of(context);
    return shadcn.ModalContainer(
      filled: true,
      fillColor: editorTheme.popover,
      borderColor: editorTheme.border,
      borderRadius: radius,
      boxShadow: elevated
          ? [
              BoxShadow(
                color: material.Colors.black.withValues(
                  alpha: theme.brightness == Brightness.dark ? .32 : .13,
                ),
                blurRadius: 18,
                offset: const Offset(0, 5),
              ),
            ]
          : null,
      surfaceBlur: theme.surfaceBlur,
      surfaceOpacity: theme.surfaceOpacity,
      padding: padding,
      child: child,
    );
  }
}

/// One row in a [showBlockEditorDropdown] menu.
@immutable
class BlockEditorMenuOption<T> {
  /// Creates a menu option carrying [value].
  const BlockEditorMenuOption({
    required this.value,
    required this.label,
    this.leading,
    this.selected = false,
  });

  /// Result reported when this row is chosen.
  final T value;

  /// Row text.
  final String label;

  /// Optional leading icon/graphic.
  final Widget? leading;

  /// Whether this row is the current value.
  final bool selected;
}

/// Opens the app's standard dropdown at [globalPosition] and resolves to the
/// chosen value, or null when dismissed.
///
/// In shadcn hosts this is the same chrome as the IDE's context menus
/// (`OverlayManager.showMenu` + `MenuGroup` + `MenuPopup` + `MenuButton`), so
/// editor dropdowns match the rest of the product. Non-shadcn hosts fall back
/// to a Material menu.
Future<T?> showBlockEditorDropdown<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<BlockEditorMenuOption<T>> options,
  double minWidth = 180,
}) {
  if (options.isEmpty) return Future<T?>.value();
  if (!blockEditorUsesShadcn(context)) {
    return _showMaterialFallback<T>(
      context: context,
      globalPosition: globalPosition,
      options: options,
      minWidth: minWidth,
    );
  }

  final theme = shadcn.Theme.of(context);
  final overlayManager = shadcn.OverlayManager.of(context);
  final key = GlobalKey<shadcn.OverlayHandlerStateMixin>();
  final completer = Completer<T?>();
  void finish(T? value) {
    if (!completer.isCompleted) completer.complete(value);
  }

  overlayManager
      .showMenu<void>(
        key: key,
        context: context,
        // Match shadcn ContextMenu: nudge so the cursor isn't on the edge.
        position: globalPosition + const Offset(8, 0),
        alignment: Alignment.topLeft,
        anchorAlignment: Alignment.topRight,
        regionGroupId: key,
        modal: true,
        follow: false,
        consumeOutsideTaps: false,
        dismissBackdropFocus: false,
        overlayBarrier: shadcn.OverlayBarrier(
          borderRadius: BorderRadius.circular(theme.radiusMd),
          barrierColor: const Color(0xB2000000),
        ),
        builder: (popoverContext) {
          final isSheetOverlay = shadcn.SheetOverlayHandler.isSheetOverlay(
            popoverContext,
          );
          return ConstrainedBox(
            constraints: BoxConstraints(minWidth: minWidth),
            child: shadcn.MenuGroup(
              itemPadding: isSheetOverlay
                  ? const EdgeInsets.symmetric(horizontal: 8) * theme.scaling
                  : EdgeInsets.zero,
              direction: Axis.vertical,
              regionGroupId: key,
              subMenuOffset: const Offset(8, -4),
              onDismissed: () {
                finish(null);
                shadcn.closeOverlay<void>(popoverContext);
              },
              builder: (context, children) {
                final compTheme = shadcn
                    .ComponentTheme.maybeOf<shadcn.ContextMenuTheme>(context);
                return shadcn.MenuPopup(
                  surfaceOpacity: compTheme?.surfaceOpacity,
                  surfaceBlur: compTheme?.surfaceBlur,
                  children: children,
                );
              },
              children: [
                for (final option in options)
                  shadcn.MenuButton(
                    leading: option.leading,
                    trailing: option.selected
                        ? const Icon(shadcn.LucideIcons.check, size: 14)
                        : null,
                    onPressed: (_) {
                      finish(option.value);
                      shadcn.closeOverlay<void>(popoverContext);
                    },
                    child: Text(option.label),
                  ),
              ],
            ),
          );
        },
      )
      .future
      .whenComplete(() => finish(null));

  return completer.future;
}

Future<T?> _showMaterialFallback<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<BlockEditorMenuOption<T>> options,
  required double minWidth,
}) {
  final overlay =
      material.Overlay.of(context).context.findRenderObject() as RenderBox?;
  final overlaySize = overlay?.size ?? const Size(400, 400);
  final local = overlay?.globalToLocal(globalPosition) ?? globalPosition;
  return material.showMenu<T>(
    context: context,
    position: RelativeRect.fromLTRB(
      local.dx,
      local.dy,
      overlaySize.width - local.dx,
      overlaySize.height - local.dy,
    ),
    constraints: BoxConstraints(minWidth: minWidth),
    items: [
      for (final option in options)
        material.PopupMenuItem<T>(
          value: option.value,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (option.leading != null) ...[
                option.leading!,
                const SizedBox(width: 8),
              ],
              Text(
                option.label,
                style: TextStyle(
                  fontWeight: option.selected
                      ? FontWeight.w600
                      : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

/// Flat hover icon button matching host chrome — no Material ink ripple.
class BlockEditorIconButton extends StatefulWidget {
  /// Creates an icon button.
  const BlockEditorIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 28,
    this.iconSize = 15,
    this.preferTooltipBelow = true,
  });

  /// Glyph to paint.
  final IconData icon;

  /// Tap handler; null disables the button.
  final VoidCallback? onPressed;

  /// Optional hover description.
  final String? tooltip;

  /// Square hit/paint size.
  final double size;

  /// Glyph size.
  final double iconSize;

  /// Whether the tooltip prefers to sit below.
  final bool preferTooltipBelow;

  @override
  State<BlockEditorIconButton> createState() => _BlockEditorIconButtonState();
}

class _BlockEditorIconButtonState extends State<BlockEditorIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final editorTheme = BlockEditorThemeData.fromContext(context);
    final enabled = widget.onPressed != null;
    final button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          width: widget.size,
          height: widget.size,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(editorTheme.radiusSm),
            color: enabled && _hovered
                ? editorTheme.accent.withValues(alpha: 0.85)
                : const Color(0x00000000),
          ),
          child: Icon(
            widget.icon,
            size: widget.iconSize,
            color: enabled
                ? (_hovered
                      ? editorTheme.accentForeground
                      : editorTheme.mutedForeground)
                : editorTheme.mutedForeground.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip == null || tooltip.isEmpty) return button;
    return BlockEditorTooltip(
      message: tooltip,
      preferBelow: widget.preferTooltipBelow,
      child: button,
    );
  }
}
