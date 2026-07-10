import 'package:flutter_test/flutter_test.dart';
import 'package:block_editor/block_editor.dart';

BlockController makeController() =>
    BlockController(document: const BlockDocument([]));

BlockNode plainBlock(String text, {String type = BlockTypes.paragraph}) {
  return BlockNode(type: type, delta: TextDelta.fromPlainText(text));
}

BlockNode richBlock(List<DeltaOp> deltaOps) {
  return BlockNode(type: BlockTypes.paragraph, delta: TextDelta(deltaOps));
}

void main() {
  group('applyBold', () {
    test('toggles bold off when selection is fully bold', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = richBlock([
        const TextOp('hi', attributes: InlineAttributes(bold: true)),
      ]);
      controller.append(node);
      controller.updateSelection(
        ExpandedSelection(
          anchor: SelectionPoint(blockId: node.id, offset: 0),
          focus: SelectionPoint(blockId: node.id, offset: 2),
        ),
      );
      ops.applyBold();
      final delta = controller.document.findById(node.id)!.delta!;
      expect(delta.plainText, 'hi');
      expect((delta.ops.single as TextOp).attributes.bold, isNull);
      controller.dispose();
    });
  });

  group('insertCharacter', () {
    test('inserts into empty block', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('');
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.insertCharacter('a');
      expect(controller.document.findById(node.id)!.delta!.plainText, 'a');
      controller.dispose();
    });

    test('inserts at start', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('bc');
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.insertCharacter('a');
      expect(controller.document.findById(node.id)!.delta!.plainText, 'abc');
      controller.dispose();
    });

    test('inserts at end', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('ab');
      controller.append(node);
      controller.collapseSelection(node.id, 2);
      ops.insertCharacter('c');
      expect(controller.document.findById(node.id)!.delta!.plainText, 'abc');
      controller.dispose();
    });

    test('inserts in middle', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('ac');
      controller.append(node);
      controller.collapseSelection(node.id, 1);
      ops.insertCharacter('b');
      expect(controller.document.findById(node.id)!.delta!.plainText, 'abc');
      controller.dispose();
    });

    test('inherits bold formatting from left neighbour', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = richBlock([
        const TextOp('hello', attributes: InlineAttributes(bold: true)),
      ]);
      controller.append(node);
      controller.collapseSelection(node.id, 5);
      ops.insertCharacter('!');
      final delta = controller.document.findById(node.id)!.delta!;
      expect(delta.plainText, 'hello!');
      expect(delta.ops.length, 1);
      expect((delta.ops.first as TextOp).attributes.bold, true);
      controller.dispose();
    });

    test('inherits no formatting when inserting at offset 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = richBlock([
        const TextOp('hello', attributes: InlineAttributes(bold: true)),
      ]);
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.insertCharacter('A');
      final delta = controller.document.findById(node.id)!.delta!;
      expect(delta.plainText, 'Ahello');
      expect((delta.ops.first as TextOp).attributes.bold, isNull);
      controller.dispose();
    });

    test(
      'preserves formatting of op to the right when inserting at boundary',
      () {
        final controller = makeController();
        final ops = EditorEditingOperations(controller);
        final node = richBlock([
          const TextOp('ab', attributes: InlineAttributes(bold: true)),
          const TextOp('cd', attributes: InlineAttributes(italic: true)),
        ]);
        controller.append(node);
        controller.collapseSelection(node.id, 2);
        ops.insertCharacter('X');
        final delta = controller.document.findById(node.id)!.delta!;
        expect(delta.plainText, 'abXcd');
        final boldOp = delta.ops[0] as TextOp;
        final italicOp = delta.ops[1] as TextOp;
        expect(boldOp.text, 'abX');
        expect(boldOp.attributes.bold, true);
        expect(italicOp.text, 'cd');
        expect(italicOp.attributes.italic, true);
        controller.dispose();
      },
    );

    test('replaces expanded selection (type-over-selection)', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('abc');
      controller.append(node);
      controller.updateSelection(
        ExpandedSelection(
          anchor: SelectionPoint(blockId: node.id, offset: 0),
          focus: SelectionPoint(blockId: node.id, offset: 2),
        ),
      );
      ops.insertCharacter('X');
      expect(controller.document.findById(node.id)!.delta!.plainText, 'Xc');
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.offset, 1);
      controller.dispose();
    });

    test('advances cursor by character length', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('ab');
      controller.append(node);
      controller.collapseSelection(node.id, 1);
      ops.insertCharacter('X');
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.offset, 2);
      controller.dispose();
    });

    test('space after Markdown heading marker transforms the block', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('###');
      controller.append(node);
      controller.collapseSelection(node.id, 3);

      ops.insertCharacter(' ');

      final updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.heading3);
      expect(updated.delta?.plainText, '');
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.offset, 0);
      controller.dispose();
    });

    test('space after Markdown list markers transforms list blocks', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final bullet = plainBlock('-');
      final numbered = plainBlock('1.');
      final todo = plainBlock('[]');
      controller
        ..append(bullet)
        ..append(numbered)
        ..append(todo);

      controller.collapseSelection(bullet.id, 1);
      ops.insertCharacter(' ');
      controller.collapseSelection(numbered.id, 2);
      ops.insertCharacter(' ');
      controller.collapseSelection(todo.id, 2);
      ops.insertCharacter(' ');

      expect(
        controller.document.findById(bullet.id)!.type,
        BlockTypes.bulletList,
      );
      expect(
        controller.document.findById(numbered.id)!.type,
        BlockTypes.numberedList,
      );
      final todoBlock = controller.document.findById(todo.id)!;
      expect(todoBlock.type, BlockTypes.todo);
      expect(todoBlock.attributes['checked'], isFalse);
      controller.dispose();
    });

    test('space after todo marker inside bullet transforms to todo', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final bullet = BlockNode(
        type: BlockTypes.bulletList,
        attributes: const {'indent': 2},
        delta: TextDelta.fromPlainText('[x]'),
      );
      controller.append(bullet);
      controller.collapseSelection(bullet.id, 3);

      ops.insertCharacter(' ');

      final updated = controller.document.findById(bullet.id)!;
      expect(updated.type, BlockTypes.todo);
      expect(updated.attributes['checked'], isTrue);
      expect(updated.attributes['indent'], 2);
      expect(updated.delta?.plainText, '');
      controller.dispose();
    });

    test('space after full todo marker transforms paragraph to todo', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('- [ ]');
      controller.append(node);
      controller.collapseSelection(node.id, 5);

      ops.insertCharacter(' ');

      final updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.todo);
      expect(updated.attributes['checked'], isFalse);
      expect(updated.delta?.plainText, '');
      controller.dispose();
    });

    test(
      'space after source markers transforms code, mermaid, and math blocks',
      () {
        final controller = makeController();
        final ops = EditorEditingOperations(controller);
        final code = plainBlock('```');
        final mermaid = plainBlock('```mermaid');
        final math = plainBlock(r'$$');
        controller
          ..append(code)
          ..append(mermaid)
          ..append(math);

        controller.collapseSelection(code.id, 3);
        ops.insertCharacter(' ');
        controller.collapseSelection(mermaid.id, 10);
        ops.insertCharacter(' ');
        controller.collapseSelection(math.id, 2);
        ops.insertCharacter(' ');

        expect(controller.document.findById(code.id)!.type, BlockTypes.code);
        expect(
          controller.document.findById(mermaid.id)!.type,
          BlockTypes.mermaid,
        );
        expect(controller.document.findById(math.id)!.type, BlockTypes.math);
        controller.dispose();
      },
    );
  });

  group('backspace', () {
    test('deletes character before cursor', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('abc');
      controller.append(node);
      controller.collapseSelection(node.id, 2);
      ops.backspace();
      expect(controller.document.findById(node.id)!.delta!.plainText, 'ac');
      controller.dispose();
    });

    test('preserves formatting after deletion', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = richBlock([
        const TextOp('ab', attributes: InlineAttributes(bold: true)),
        const TextOp('cd', attributes: InlineAttributes(italic: true)),
      ]);
      controller.append(node);
      controller.collapseSelection(node.id, 2);
      ops.backspace();
      final delta = controller.document.findById(node.id)!.delta!;
      expect(delta.plainText, 'acd');
      expect((delta.ops[0] as TextOp).attributes.bold, true);
      expect((delta.ops[1] as TextOp).attributes.italic, true);
      controller.dispose();
    });

    test('merges with previous block preserving both deltas', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final prev = richBlock([
        const TextOp('hello', attributes: InlineAttributes(bold: true)),
      ]);
      final curr = richBlock([
        const TextOp('world', attributes: InlineAttributes(italic: true)),
      ]);
      controller.append(prev);
      controller.append(curr);
      controller.collapseSelection(curr.id, 0);
      ops.backspace();
      expect(controller.document.blocks.length, 1);
      final delta = controller.document.blocks.first.delta!;
      expect(delta.plainText, 'helloworld');
      expect((delta.ops[0] as TextOp).attributes.bold, true);
      expect((delta.ops[1] as TextOp).attributes.italic, true);
      controller.dispose();
    });

    test('does nothing at offset 0 of first block', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('abc');
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.backspace();
      expect(controller.document.blocks.length, 1);
      expect(controller.document.findById(node.id)!.delta!.plainText, 'abc');
      controller.dispose();
    });

    test('dedents indented list item at offset 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.bulletList,
        attributes: const {'indent': 2},
        delta: TextDelta.fromPlainText('child'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);

      ops.backspace();

      final updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.bulletList);
      expect(updated.attributes['indent'], 1);
      expect(updated.delta?.plainText, 'child');
      controller.dispose();
    });

    test('converts top-level list item to paragraph at offset 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.todo,
        attributes: const {'checked': true},
        delta: TextDelta.fromPlainText('task'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);

      ops.backspace();

      final updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.paragraph);
      expect(updated.attributes, isEmpty);
      expect(updated.delta?.plainText, 'task');
      controller.dispose();
    });

    test('deletes expanded selection', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('abcde');
      controller.append(node);
      controller.updateSelection(
        ExpandedSelection(
          anchor: SelectionPoint(blockId: node.id, offset: 1),
          focus: SelectionPoint(blockId: node.id, offset: 4),
        ),
      );
      ops.backspace();
      expect(controller.document.findById(node.id)!.delta!.plainText, 'ae');
      controller.dispose();
    });
  });

  group('delete', () {
    test('deletes character at cursor', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('abc');
      controller.append(node);
      controller.collapseSelection(node.id, 1);
      ops.delete();
      expect(controller.document.findById(node.id)!.delta!.plainText, 'ac');
      controller.dispose();
    });

    test('preserves formatting after deletion', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = richBlock([
        const TextOp('ab', attributes: InlineAttributes(bold: true)),
        const TextOp('cd', attributes: InlineAttributes(italic: true)),
      ]);
      controller.append(node);
      controller.collapseSelection(node.id, 1);
      ops.delete();
      final delta = controller.document.findById(node.id)!.delta!;
      expect(delta.plainText, 'acd');
      expect((delta.ops[0] as TextOp).attributes.bold, true);
      expect((delta.ops[1] as TextOp).attributes.italic, true);
      controller.dispose();
    });

    test('merges with next block preserving both deltas', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final curr = richBlock([
        const TextOp('hello', attributes: InlineAttributes(bold: true)),
      ]);
      final next = richBlock([
        const TextOp('world', attributes: InlineAttributes(italic: true)),
      ]);
      controller.append(curr);
      controller.append(next);
      controller.collapseSelection(curr.id, 5);
      ops.delete();
      expect(controller.document.blocks.length, 1);
      final delta = controller.document.blocks.first.delta!;
      expect(delta.plainText, 'helloworld');
      expect((delta.ops[0] as TextOp).attributes.bold, true);
      expect((delta.ops[1] as TextOp).attributes.italic, true);
      controller.dispose();
    });

    test('does nothing at end of last block', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('abc');
      controller.append(node);
      controller.collapseSelection(node.id, 3);
      ops.delete();
      expect(controller.document.blocks.length, 1);
      controller.dispose();
    });
  });

  group('insertNewline', () {
    test('splits block at cursor preserving formatting on both halves', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = richBlock([
        const TextOp('hel', attributes: InlineAttributes(bold: true)),
        const TextOp('lo', attributes: InlineAttributes(italic: true)),
      ]);
      controller.append(node);
      controller.collapseSelection(node.id, 3);
      ops.insertNewline();
      expect(controller.document.blocks.length, 2);
      final first = controller.document.blocks[0].delta!;
      final second = controller.document.blocks[1].delta!;
      expect(first.plainText, 'hel');
      expect((first.ops.first as TextOp).attributes.bold, true);
      expect(second.plainText, 'lo');
      expect((second.ops.first as TextOp).attributes.italic, true);
      controller.dispose();
    });

    test('transforms empty list block to paragraph', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.bulletList,
        delta: TextDelta.empty(),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.insertNewline();
      expect(controller.document.blocks.length, 1);
      expect(controller.document.blocks.first.type, BlockTypes.paragraph);
      controller.dispose();
    });

    test('dedents empty nested list block before exiting list', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.todo,
        attributes: const {'checked': true, 'indent': 2},
        delta: TextDelta.empty(),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);

      ops.insertNewline();

      var updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.todo);
      expect(updated.attributes['checked'], isFalse);
      expect(updated.attributes['indent'], 1);

      ops.insertNewline();

      updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.todo);
      expect(updated.attributes['indent'], isNull);

      ops.insertNewline();

      updated = controller.document.findById(node.id)!;
      expect(updated.type, BlockTypes.paragraph);
      expect(updated.attributes, isEmpty);
      controller.dispose();
    });

    test('splitting deep heading creates a paragraph below', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('deep heading', type: BlockTypes.heading6);
      controller.append(node);
      controller.collapseSelection(node.id, 4);

      ops.insertNewline();

      expect(controller.document.blocks.first.type, BlockTypes.heading6);
      expect(controller.document.blocks[1].type, BlockTypes.paragraph);
      expect(controller.document.blocks[1].delta?.plainText, ' heading');
      controller.dispose();
    });

    test('new block cursor is at offset 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('hello');
      controller.append(node);
      controller.collapseSelection(node.id, 3);
      ops.insertNewline();
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.offset, 0);
      expect(sel.point.blockId, controller.document.blocks[1].id);
      controller.dispose();
    });
  });

  group('_deleteSelectedRange cross-block', () {
    test('merges blocks preserving formatting on both sides', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final first = richBlock([
        const TextOp('hello', attributes: InlineAttributes(bold: true)),
      ]);
      final second = richBlock([
        const TextOp('world', attributes: InlineAttributes(italic: true)),
      ]);
      controller.append(first);
      controller.append(second);
      controller.updateSelection(
        ExpandedSelection(
          anchor: SelectionPoint(blockId: first.id, offset: 3),
          focus: SelectionPoint(blockId: second.id, offset: 2),
        ),
      );
      ops.backspace();
      expect(controller.document.blocks.length, 1);
      final delta = controller.document.blocks.first.delta!;
      expect(delta.plainText, 'helrld');
      expect((delta.ops[0] as TextOp).attributes.bold, true);
      expect((delta.ops[1] as TextOp).attributes.italic, true);
      controller.dispose();
    });
  });

  group('indent / dedent', () {
    test('increments indent on list block', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.bulletList,
        delta: TextDelta.fromPlainText('item'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.indent();
      expect(controller.document.findById(node.id)!.attributes['indent'], 1);
      controller.dispose();
    });

    test('decrements indent on list block', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.bulletList,
        attributes: const {'indent': 3},
        delta: TextDelta.fromPlainText('item'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.dedent();
      expect(controller.document.findById(node.id)!.attributes['indent'], 2);
      controller.dispose();
    });

    test('does nothing on paragraph', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('text');
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.indent();
      expect(
        controller.document.findById(node.id)!.attributes['indent'],
        isNull,
      );
      controller.dispose();
    });

    test('clamps indent at 8', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.bulletList,
        attributes: const {'indent': 8},
        delta: TextDelta.fromPlainText('item'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.indent();
      expect(controller.document.findById(node.id)!.attributes['indent'], 8);
      controller.dispose();
    });

    test('clamps dedent at 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = BlockNode(
        type: BlockTypes.bulletList,
        attributes: const {'indent': 0},
        delta: TextDelta.fromPlainText('item'),
      );
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.dedent();
      expect(controller.document.findById(node.id)!.attributes['indent'], 0);
      controller.dispose();
    });
  });

  group('cursor movement', () {
    test('moveToLineStart sets offset to 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('hello');
      controller.append(node);
      controller.collapseSelection(node.id, 3);
      ops.moveToLineStart();
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.offset, 0);
      controller.dispose();
    });

    test('moveToLineEnd sets offset to text length', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('hello');
      controller.append(node);
      controller.collapseSelection(node.id, 0);
      ops.moveToLineEnd();
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.offset, 5);
      controller.dispose();
    });

    test('moveToDocumentStart moves to first block offset 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final a = plainBlock('aaa');
      final b = plainBlock('bbb');
      controller.append(a);
      controller.append(b);
      controller.collapseSelection(b.id, 3);
      ops.moveToDocumentStart();
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, a.id);
      expect(sel.point.offset, 0);
      controller.dispose();
    });

    test('moveToDocumentEnd moves to last block end', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final a = plainBlock('aaa');
      final b = plainBlock('bbb');
      controller.append(a);
      controller.append(b);
      controller.collapseSelection(a.id, 0);
      ops.moveToDocumentEnd();
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, b.id);
      expect(sel.point.offset, 3);
      controller.dispose();
    });

    test('moveWordLeft jumps to previous block end when at offset 0', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final a = plainBlock('hello');
      final b = plainBlock('world');
      controller.append(a);
      controller.append(b);
      controller.collapseSelection(b.id, 0);
      ops.moveWordLeft();
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, a.id);
      expect(sel.point.offset, 5);
      controller.dispose();
    });

    test('moveWordRight jumps to next block start when at end', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final a = plainBlock('hello');
      final b = plainBlock('world');
      controller.append(a);
      controller.append(b);
      controller.collapseSelection(a.id, 5);
      ops.moveWordRight();
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, b.id);
      expect(sel.point.offset, 0);
      controller.dispose();
    });
  });

  group('pasteText', () {
    test('undo reverts a multi-character paste in one step', () {
      // Default empty() document is a single empty paragraph.
      final controller = BlockController();
      final ops = EditorEditingOperations(controller);
      final node = controller.document.blocks.single;
      controller.collapseSelection(node.id, 0);

      ops.pasteText('hello world');
      expect(
        controller.document.findById(node.id)!.delta?.plainText,
        'hello world',
      );
      expect(controller.canUndo, isTrue);

      controller.undo();
      expect(
        controller.document.findById(node.id)!.delta?.plainText ?? '',
        '',
      );
      controller.dispose();
    });

    test('pasting a markdown heading does not leave hash markers in text', () {
      final controller = BlockController();
      final ops = EditorEditingOperations(controller);
      final node = controller.document.blocks.single;
      controller.collapseSelection(node.id, 0);

      ops.pasteText('### Hello title');
      final pasted = controller.document.blocks.single;
      expect(pasted.type, BlockTypes.heading3);
      expect(pasted.delta!.plainText, 'Hello title');
      expect(pasted.delta!.plainText, isNot(contains('###')));
      controller.dispose();
    });

    test('undo reverts a markdown heading paste in one step', () {
      final controller = BlockController();
      final ops = EditorEditingOperations(controller);
      final node = controller.document.blocks.single;
      controller.collapseSelection(node.id, 0);

      ops.pasteText('### Hello title');
      expect(controller.document.blocks.single.type, BlockTypes.heading3);

      controller.undo();
      final restored = controller.document.blocks.single;
      expect(restored.type, BlockTypes.paragraph);
      expect(restored.delta?.plainText ?? '', '');
      controller.dispose();
    });
  });

  group('selectWordAt / selectBlockContents', () {
    test('wordRangeAt finds the word under the caret', () {
      expect(EditorEditingOperations.wordRangeAt('hello world', 1), (0, 5));
      expect(EditorEditingOperations.wordRangeAt('hello world', 7), (6, 11));
      expect(EditorEditingOperations.wordRangeAt('hello world', 5), (0, 5));
    });

    test('selectWordAt expands to the full word', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('hello world');
      controller.append(node);
      ops.selectWordAt(node.id, 1);
      final sel = controller.selection as ExpandedSelection;
      expect(sel.anchor.offset, 0);
      expect(sel.focus.offset, 5);
      controller.dispose();
    });

    test('selectBlockContents selects the full block text', () {
      final controller = makeController();
      final ops = EditorEditingOperations(controller);
      final node = plainBlock('hello world');
      controller.append(node);
      ops.selectBlockContents(node.id);
      final sel = controller.selection as ExpandedSelection;
      expect(sel.anchor.offset, 0);
      expect(sel.focus.offset, 11);
      controller.dispose();
    });
  });
}
