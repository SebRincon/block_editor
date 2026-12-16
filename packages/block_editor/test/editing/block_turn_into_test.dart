import 'package:block_editor/block_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('mapTurnInto / canTurnInto', () {
    test('paragraph → heading2 keeps text', () {
      final node = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('Hello'),
      );
      final mapped = mapTurnInto(node, BlockTypes.heading2);
      expect(mapped.type, BlockTypes.heading2);
      expect(mapped.delta!.plainText, 'Hello');
      expect(mapped.id, node.id);
    });

    test('bullet → todo defaults checked false and keeps indent', () {
      final node = BlockNode(
        type: BlockTypes.bulletList,
        attributes: const {'indent': 2},
        delta: TextDelta.fromPlainText('task'),
      );
      final mapped = mapTurnInto(node, BlockTypes.todo);
      expect(mapped.type, BlockTypes.todo);
      expect(mapped.attributes['checked'], isFalse);
      expect(mapped.attributes['indent'], 2);
      expect(mapped.delta!.plainText, 'task');
    });

    test('callout → quote folds title into body', () {
      final node = BlockNode(
        type: BlockTypes.callout,
        attributes: const {'variant': 'warning', 'title': 'Note'},
        delta: TextDelta.fromPlainText('body'),
      );
      final mapped = mapTurnInto(node, BlockTypes.quote);
      expect(mapped.type, BlockTypes.quote);
      expect(mapped.attributes.containsKey('variant'), isFalse);
      expect(mapped.attributes.containsKey('title'), isFalse);
      expect(mapped.delta!.plainText, 'Note\nbody');
    });

    test('paragraph → code sets language default', () {
      final node = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('print(1)'),
      );
      final mapped = mapTurnInto(node, BlockTypes.code);
      expect(mapped.type, BlockTypes.code);
      expect(mapped.attributes['language'], 'plaintext');
      expect(mapped.delta!.plainText, 'print(1)');
    });

    test('table cannot turn into paragraph', () {
      final node = BlockNode(
        type: BlockTypes.table,
        attributes: const {
          'headers': ['A'],
          'rows': [
            ['1'],
          ],
        },
      );
      expect(canTurnInto(node.type, BlockTypes.paragraph), isFalse);
      expect(mapTurnInto(node, BlockTypes.paragraph), same(node));
    });
  });

  group('EditorEditingOperations.turnInto', () {
    test('paragraph → h2 encodes as ##', () {
      final controller = BlockController(document: const BlockDocument([]));
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('Title'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);

      expect(ops.turnInto(BlockTypes.heading2), isTrue);
      final updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.heading2);
      final md = BlockMarkdownCodec.encode(controller.document);
      expect(md.trim(), startsWith('## Title'));
      controller.dispose();
    });

    test('bullet → todo encodes task list', () {
      final controller = BlockController(document: const BlockDocument([]));
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.bulletList,
        delta: TextDelta.fromPlainText('Do it'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);

      expect(ops.turnInto(BlockTypes.todo), isTrue);
      final md = BlockMarkdownCodec.encode(controller.document);
      expect(md, contains('- [ ] Do it'));
      controller.dispose();
    });

    test('multi-block turn into applies to each selected block', () {
      final controller = BlockController(document: const BlockDocument([]));
      final ops = EditorEditingOperations(controller);
      final a = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('A'),
      );
      final b = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('B'),
      );
      controller
        ..append(a)
        ..append(b);
      controller.updateSelection(
        ExpandedSelection(
          anchor: SelectionPoint(blockId: a.id, offset: 0),
          focus: SelectionPoint(blockId: b.id, offset: 1),
        ),
      );

      expect(ops.turnInto(BlockTypes.quote), isTrue);
      expect(controller.document.findById(a.id)!.type, BlockTypes.quote);
      expect(controller.document.findById(b.id)!.type, BlockTypes.quote);
      controller.dispose();
    });
  });

  group('delete / duplicate focused or selected', () {
    test('duplicate inserts clone below', () {
      final controller = BlockController(document: const BlockDocument([]));
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('x'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 1);

      expect(ops.duplicateFocusedOrSelectedBlocks(), isTrue);
      expect(controller.document.blocks.length, 2);
      expect(controller.document.blocks[1].delta!.plainText, 'x');
      expect(controller.document.blocks[1].id, isNot(node.id));
      controller.dispose();
    });

    test('delete removes block and selects neighbor', () {
      final controller = BlockController(document: const BlockDocument([]));
      final ops = EditorEditingOperations(controller);
      final a = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('a'),
      );
      final b = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('b'),
      );
      controller
        ..append(a)
        ..append(b);
      controller.collapseSelection(b.id, 0);

      expect(ops.deleteFocusedOrSelectedBlocks(), isTrue);
      expect(controller.document.blocks.length, 1);
      expect(controller.document.blocks.single.id, a.id);
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, a.id);
      controller.dispose();
    });

    test('delete last remaining block leaves empty paragraph', () {
      final controller = BlockController(document: const BlockDocument([]));
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('only'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);

      expect(ops.deleteFocusedOrSelectedBlocks(), isTrue);
      expect(controller.document.blocks.length, 1);
      expect(controller.document.blocks.single.type, BlockTypes.paragraph);
      expect(controller.document.blocks.single.delta?.plainText ?? '', isEmpty);
      controller.dispose();
    });
  });
}
