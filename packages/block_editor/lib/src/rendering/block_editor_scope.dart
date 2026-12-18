library;

import 'package:flutter/widgets.dart';
import 'package:block_editor/block_editor.dart';

/// Ambient editor data inherited by all widgets in the block editor tree.
///
/// [BlockEditorScope] is placed at the root of the editor widget tree by
/// [BlockEditorWidget]. Any widget in the subtree can read scope data via
/// [BlockEditorScope.maybeOf] without requiring intermediate widgets to
/// forward parameters explicitly.
///
/// The scope carries the variable resolution map, the read-only flag, and
/// optional configuration objects for every built-in block type. New ambient
/// fields are added here as the editor grows — no plugin or intermediate
/// widget API is ever changed to thread ambient data.
class BlockEditorScope extends InheritedWidget {
  /// Creates a [BlockEditorScope] wrapping [child].
  ///
  /// All parameters are optional and default to their inactive states.
  /// Supply only the configuration objects for the blocks you want to
  /// customise — unset configs cause each block to use its own defaults.
  const BlockEditorScope({
    super.key,
    required super.child,
    this.controller,
    this.variables = const {},
    this.readOnly = false,
    this.cursorColor,
    this.selectionColor,
    this.onEmbeddedInputFocusChanged,
    this.onInlineLinkActivated,
    this.referenceActions,
    this.imageConfig,
    this.videoConfig,
    this.youTubeConfig,
    this.fileConfig,
    this.codeConfig,
    this.calloutConfig,
    this.linkConfig,
    this.sourceEditingConfig,
    this.nestedBlockBuilder,
  });

  /// Renders a nested child block with the editor's full chrome.
  ///
  /// Container blocks (toggles) call this instead of building a bare
  /// [BlockRenderer], so children get the same caret, selection, drag handle
  /// and action menu as root blocks. Null outside a [BlockEditorWidget],
  /// where containers fall back to a plain renderer.
  final Widget Function(BlockNode node, int number)? nestedBlockBuilder;

  /// Optional host controller (TOC heading scan, Spec 081).
  final BlockController? controller;

  /// The variable resolution map for inline variable embeds.
  ///
  /// When a variable name has no entry, the raw `{{variableName}}` placeholder
  /// is displayed. The document is never modified during resolution.
  final Map<String, String> variables;

  /// Whether the editor is in read-only viewer mode.
  final bool readOnly;

  /// The effective cursor color chosen by the editor host.
  final Color? cursorColor;

  /// The effective selection highlight color chosen by the editor host.
  final Color? selectionColor;

  /// Called when an embedded platform text input, such as an editable table
  /// cell, gains or loses focus.
  final ValueChanged<bool>? onEmbeddedInputFocusChanged;

  /// Called when the user activates an inline markdown / wiki link span.
  final ValueChanged<InlineLinkActivation>? onInlineLinkActivated;

  /// Optional configuration for image blocks.
  final ImageBlockConfig? imageConfig;

  /// File selection and opening provided by the host.
  final BlockReferenceActions? referenceActions;

  /// Optional configuration for video blocks.
  final VideoBlockConfig? videoConfig;

  /// Optional configuration for YouTube embed blocks.
  final YouTubeBlockConfig? youTubeConfig;

  /// Optional configuration for file attachment blocks.
  final FileBlockConfig? fileConfig;

  /// Optional configuration for code blocks.
  final CodeBlockConfig? codeConfig;

  /// Optional configuration for callout blocks.
  final CalloutBlockConfig? calloutConfig;

  /// Optional configuration for link blocks.
  final LinkBlockConfig? linkConfig;

  /// Optional configuration for embedded source-backed blocks.
  final BlockSourceEditingConfig? sourceEditingConfig;

  /// Returns the nearest [BlockEditorScope] ancestor, or null if none exists.
  static BlockEditorScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<BlockEditorScope>();
  }

  @override
  bool updateShouldNotify(BlockEditorScope oldWidget) {
    return controller != oldWidget.controller ||
        variables != oldWidget.variables ||
        readOnly != oldWidget.readOnly ||
        cursorColor != oldWidget.cursorColor ||
        selectionColor != oldWidget.selectionColor ||
        onEmbeddedInputFocusChanged != oldWidget.onEmbeddedInputFocusChanged ||
        onInlineLinkActivated != oldWidget.onInlineLinkActivated ||
        referenceActions != oldWidget.referenceActions ||
        imageConfig != oldWidget.imageConfig ||
        videoConfig != oldWidget.videoConfig ||
        youTubeConfig != oldWidget.youTubeConfig ||
        fileConfig != oldWidget.fileConfig ||
        codeConfig != oldWidget.codeConfig ||
        calloutConfig != oldWidget.calloutConfig ||
        linkConfig != oldWidget.linkConfig ||
        sourceEditingConfig != oldWidget.sourceEditingConfig;
  }
}

/// Kind of inline navigable span the user activated.
enum InlineLinkKind {
  /// Markdown `[label](url)` destination.
  url,

  /// Wiki / note link `[[target]]` or `[[target|label]]`.
  wiki,
}

/// Payload for [BlockEditorScope.onInlineLinkActivated].
final class InlineLinkActivation {
  /// Creates an activation for [target] inside [blockId].
  const InlineLinkActivation({
    required this.blockId,
    required this.target,
    required this.kind,
  });

  /// Block that owns the activated span.
  final String blockId;

  /// Raw destination: URL, wiki target, or relative path string.
  final String target;

  /// Whether [target] came from a markdown link or wiki link.
  final InlineLinkKind kind;
}
