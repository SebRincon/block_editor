import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

BlockNode paragraph({String? id, String text = ''}) => BlockNode(
  id: id,
  type: BlockTypes.paragraph,
  delta: TextDelta.fromPlainText(text),
);

Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

/// Creating a block must leave it ready to type into.
///
/// A new block that takes the caret but not the keyboard reads as broken: the
/// cursor is visibly there and typing goes nowhere.
void main() {
  late BlockController controller;

  setUp(() {
    controller = BlockController(
      document: BlockDocument([paragraph(id: 'b1', text: 'First')]),
    );
  });

  tearDown(() => controller.dispose());

  testWidgets('a newly inserted block holds the caret and accepts text', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(BlockEditorWidget(controller: controller)));
    await tester.pump();

    // The same operation the add-block affordance performs.
    final created = BlockNode(
      type: BlockTypes.paragraph,
      delta: TextDelta.empty(),
    );
    controller.insertAt(1, created);
    controller.collapseSelection(created.id, 0);
    await tester.pump();

    final selection = controller.selection;
    expect(
      selection,
      isA<CollapsedSelection>(),
      reason: 'a new block must own the caret',
    );
    expect((selection as CollapsedSelection).point.blockId, created.id);

    // Typing must land in the block the caret is in.
    final ops = EditorEditingOperations(controller);
    for (final ch in 'hello'.split('')) {
      ops.insertCharacter(ch);
    }
    await tester.pump();

    expect(
      controller.document.findById(created.id)?.delta?.plainText,
      'hello',
      reason: 'typing after creation must reach the new block',
    );
    expect(
      controller.document.findById('b1')?.delta?.plainText,
      'First',
      reason: 'the previous block must be untouched',
    );
  });
}
