library;

import '../model/block_node.dart';
import '../model/block_types.dart';
import '../model/text_delta.dart';

/// Block types that participate in content-preserving Turn into (Spec 081).
const Set<String> kTurnIntoTextLikeTypes = {
  BlockTypes.paragraph,
  BlockTypes.heading1,
  BlockTypes.heading2,
  BlockTypes.heading3,
  BlockTypes.heading4,
  BlockTypes.heading5,
  BlockTypes.heading6,
  BlockTypes.bulletList,
  BlockTypes.numberedList,
  BlockTypes.todo,
  BlockTypes.quote,
  BlockTypes.callout,
  BlockTypes.code,
  BlockTypes.toggle,
};

/// Whether [fromType] may be turned into [toType] without dropping the block.
bool canTurnInto(String fromType, String toType) {
  if (fromType == toType) return true;
  if (!kTurnIntoTextLikeTypes.contains(fromType)) return false;
  if (!kTurnIntoTextLikeTypes.contains(toType)) return false;
  return true;
}

/// Returns a copy of [node] with [targetType], remapping attributes for a
/// content-preserving transform. Returns [node] unchanged when unsupported.
BlockNode mapTurnInto(BlockNode node, String targetType) {
  if (node.type == targetType) return node;
  if (!canTurnInto(node.type, targetType)) return node;

  final attrs = Map<String, dynamic>.of(node.attributes);
  var delta = node.delta;

  // Drop type-specific attrs when leaving a type.
  if (node.type == BlockTypes.todo && targetType != BlockTypes.todo) {
    attrs.remove('checked');
  }
  if (node.type == BlockTypes.callout && targetType != BlockTypes.callout) {
    // Fold title into body when leaving callout so text is not lost.
    final title = (attrs.remove('title') as String?)?.trim();
    attrs.remove('variant');
    if (title != null && title.isNotEmpty) {
      final body = delta?.plainText ?? '';
      final merged = body.isEmpty ? title : '$title\n$body';
      delta = TextDelta.fromPlainText(merged);
    }
  }
  if (node.type == BlockTypes.code && targetType != BlockTypes.code) {
    attrs.remove('language');
    attrs.remove('code');
  }
  if (!_isListType(targetType)) {
    attrs.remove('indent');
  } else if (node.type != BlockTypes.bulletList &&
      node.type != BlockTypes.numberedList &&
      node.type != BlockTypes.todo) {
    // Keep indent only when staying in list family.
  }

  // Defaults when entering a type.
  if (targetType == BlockTypes.todo) {
    attrs.putIfAbsent('checked', () => false);
  }
  if (targetType == BlockTypes.callout) {
    attrs.putIfAbsent('variant', () => 'info');
  }
  if (targetType == BlockTypes.code) {
    attrs.putIfAbsent('language', () => 'plaintext');
    delta ??= TextDelta.empty();
  }
  if (targetType == BlockTypes.toggle) {
    attrs.putIfAbsent('body', () => '');
  }

  // Headings/paragraphs/quote: clear list-only attrs already handled.
  if (targetType == BlockTypes.paragraph ||
      targetType.startsWith('heading') ||
      targetType == BlockTypes.quote) {
    attrs.remove('checked');
    attrs.remove('variant');
    attrs.remove('title');
    attrs.remove('language');
  }

  return BlockNode(
    id: node.id,
    type: targetType,
    attributes: attrs,
    children: node.children,
    delta: delta,
  );
}

/// Human labels / slash filter aliases for turn-into targets.
const List<({String type, String label, String aliases})> kTurnIntoTargets = [
  (type: BlockTypes.paragraph, label: 'Text', aliases: 'paragraph, text, p'),
  (
    type: BlockTypes.heading1,
    label: 'Heading 1',
    aliases: 'h1, heading 1, turn h1',
  ),
  (
    type: BlockTypes.heading2,
    label: 'Heading 2',
    aliases: 'h2, heading 2, turn h2',
  ),
  (
    type: BlockTypes.heading3,
    label: 'Heading 3',
    aliases: 'h3, heading 3, turn h3',
  ),
  (
    type: BlockTypes.bulletList,
    label: 'Bullet list',
    aliases: 'bullet, ul, turn bullet',
  ),
  (
    type: BlockTypes.numberedList,
    label: 'Numbered list',
    aliases: 'numbered, ol, turn numbered',
  ),
  (type: BlockTypes.todo, label: 'To-do', aliases: 'todo, task, checkbox'),
  (type: BlockTypes.quote, label: 'Quote', aliases: 'quote, blockquote'),
  (type: BlockTypes.callout, label: 'Callout', aliases: 'callout, tip'),
  (type: BlockTypes.code, label: 'Code', aliases: 'code, fence'),
];

bool _isListType(String type) =>
    type == BlockTypes.bulletList ||
    type == BlockTypes.numberedList ||
    type == BlockTypes.todo;
