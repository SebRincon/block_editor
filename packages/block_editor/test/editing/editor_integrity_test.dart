import 'dart:convert';
import 'package:block_editor/block_editor.dart';
import 'package:flutter_test/flutter_test.dart';

BlockController setup(String text, {int pos = 0}) {
  final c = BlockController(document: BlockMarkdownCodec.decode(text));
  addTearDown(c.dispose);
  c.collapseSelection(c.document.blocks.first.id, pos);
  return c;
}

String encode(BlockController c) => BlockMarkdownCodec.encode(c.document);
String plain(BlockController c) => c.document.blocks.first.delta!.plainText;
int caret(BlockController c) =>
    (c.selection as CollapsedSelection).point.offset;
void main() {
  for (final e in {
    'emoji': '😀',
    'accent': 'e\u0301',
    'family': '👩‍👩‍👧‍👦',
    'flag': '🇲🇽',
    'skin': '👍🏽',
    'letter': 'x',
  }.entries) {
    final s = 'A${e.value}B';
    for (final op in ['backspace', 'delete', 'left', 'right']) {
      test('${e.key} $op', () {
        final c = setup(
          s,
          pos: ['left', 'backspace'].contains(op) ? s.length - 1 : 1,
        );
        final ops = EditorEditingOperations(c);
        if (op == 'backspace') ops.backspace();
        if (op == 'delete') ops.delete();
        if (op == 'right') ops.moveCharRight();
        if (op == 'left') ops.moveCharLeft();
        if (['left', 'right'].contains(op)) {
          expect(caret(c), op == 'left' ? 1 : s.length - 1);
        } else {
          final text = plain(c);
          expect(utf8.decode(utf8.encode(text)), text);
          expect(text.codeUnits, 'AB'.codeUnits);
        }
      });
    }
  }
  test('undo two separate pastes redo undo', () {
    final c = setup('A', pos: 1);
    final o = EditorEditingOperations(c);
    o.pasteText('B');
    o.pasteText('C');
    expect(encode(c), 'ABC');
    c.undo();
    final undo = encode(c);
    c.redo();
    final redo = encode(c);
    c.undo();
    expect([undo, redo, encode(c)], ['AB', 'ABC', 'AB']);
  });
  test('undo coalesced typing after a paste preserves the paste', () {
    final c = setup('A', pos: 1);
    final o = EditorEditingOperations(c);
    o.pasteText('B');
    o.insertCharacter('C');
    c.undo();
    expect(encode(c), 'AB');
  });
  test('undo after replace cannot resurrect previous file', () {
    final c = setup('before', pos: 6);
    c.replaceDocument(BlockMarkdownCodec.decode('after'), recordUndo: false);
    c.collapseSelection(c.document.blocks.first.id, 5);
    EditorEditingOperations(c).insertCharacter('!');
    c.undo();
    expect(encode(c), 'after');
  });
  test('replacement invalidates stale redo', () {
    final c = setup('A', pos: 1);
    EditorEditingOperations(c).pasteText('B');
    c.undo();
    c.replaceDocument(BlockMarkdownCodec.decode('next'), recordUndo: false);
    c.redo();
    expect(encode(c), 'next');
  });
  test('undo split restores valid caret', () {
    final c = setup('hello', pos: 2);
    EditorEditingOperations(c).insertNewline();
    c.undo();
    expect(encode(c), 'hello');
    expect(
      (c.selection as CollapsedSelection).point.blockId,
      c.document.blocks.first.id,
    );
    expect(caret(c), 2);
  });
  test('undo split redo split undo split', () {
    final c = setup('hello', pos: 2);
    EditorEditingOperations(c).insertNewline();
    final texts = [encode(c)];
    c.undo();
    texts.add(encode(c));
    c.redo();
    texts.add(encode(c));
    c.undo();
    texts.add(encode(c));
    expect(texts, ['he\n\nllo', 'hello', 'he\n\nllo', 'hello']);
  });
  test('delete at paragraph end preserves following table', () {
    final c = setup('A\n\n| A | B |\n| --- | --- |\n| 1 | 2 |', pos: 1);
    expect(c.document.blocks.last.type, BlockTypes.table);
    EditorEditingOperations(c).delete();
    expect(encode(c), contains('| 1 | 2 |'));
  });
  test('delete at paragraph end preserves image target', () {
    final c = setup('A\n\n![Alt](example.png)', pos: 1);
    expect(c.document.blocks.last.type, BlockTypes.image);
    EditorEditingOperations(c).delete();
    expect(encode(c), contains('example.png'));
  });
  test('delete before code preserves fenced language', () {
    final c = setup('A\n\n```dart\nreturn 1;\n```', pos: 1);
    expect(c.document.blocks.last.type, BlockTypes.code);
    EditorEditingOperations(c).delete();
    expect(encode(c), contains('```dart'));
  });
  test('edit one block leaves rest and newline alone', () {
    final c = setup('alpha\n\n# Beta\n', pos: 5);
    EditorEditingOperations(c).insertCharacter('!');
    expect(encode(c), 'alpha!\n\n# Beta\n');
  });
  test(
    'literal Markdown punctuation pasted as plain text keeps meaning on reload',
    () {
      final c = setup('abc', pos: 3);
      EditorEditingOperations(c).pasteText(' **test**');
      expect(
        BlockMarkdownCodec.decode(encode(c)).blocks.first.delta!.plainText,
        plain(c),
      );
    },
  );

  test('cancelled composition and empty batch leave the redo chain intact', () {
    final c = setup('start', pos: 5);
    final id = c.document.blocks.first.id;
    EditorEditingOperations(c).pasteText('!');
    c.undo();
    c.beginComposition(id);
    c.updateDelta(id, TextDelta.fromPlainText('startni'));
    c.updateDelta(id, TextDelta.fromPlainText('start'));
    c.endComposition();
    c.runBatch(() => c.runBatch(() {}));
    expect(c.canUndo, isFalse);
    c.redo();
    expect(encode(c), 'start!');
  });

  test(
    'reverse boundary deletion keeps protected blocks and ordinary joins undo once',
    () {
      for (final first in [
        '![alt](image.png)',
        '\x60\x60\x60dart\nx\n\x60\x60\x60',
        '| A |\n| --- |\n| C |',
      ]) {
        final source = '$first\n\nAfter';
        final c = setup(source);
        c.collapseSelection(c.document.blocks.last.id, 0);
        final ops = EditorEditingOperations(c);
        ops.backspace();
        ops.backspace();
        expect(encode(c), source);
        expect(c.canUndo, isFalse);
      }
      final c = setup('hello\n\nworld', pos: 5);
      EditorEditingOperations(c).delete();
      expect(encode(c), 'helloworld');
      c.undo();
      expect(encode(c), 'hello\n\nworld');
      expect(caret(c), 5);
      expect(c.canUndo, isFalse);
    },
  );

  test(
    'shift-selection and type-over respect a grapheme across formatting runs',
    () {
      final c = setup('Ae**\u0301**B', pos: 1);
      final ops = EditorEditingOperations(c);
      ops.extendSelectionRight();
      final selection = c.selection as ExpandedSelection;
      expect(selection.focus.offset, 3);
      ops.insertCharacter('x');
      expect(plain(c), 'AxB');
      c.undo();
      expect(plain(c), 'Ae\u0301B');
      expect(c.selection, selection);
    },
  );

  test('trailing spaces remain editable after reload', () {
    final c = setup('body  \r\n', pos: 6);
    expect(plain(c), 'body  ');
    EditorEditingOperations(c).insertCharacter('!');
    expect(encode(c), 'body  !\r\n');
  });

  test(
    'nested duplicate has distinct IDs and deleting a final child never resurrects the body',
    () {
      const source = '<details>\n<summary>Head</summary>\n\nBody\n</details>';
      final c = setup(source);
      final toggle = c.document.blocks.first;
      c.duplicate(toggle.id);
      expect(c.document.flatten().map((node) => node.id).toSet().length, 4);
      c.undo();
      c.delete(toggle.children.single.id);
      expect(encode(c), isNot(contains('Body')));
      c.undo();
      expect(encode(c), source);
    },
  );

  test('existing generated TOC changes only when headings change', () {
    const source = '<!-- vten:toc -->\r\n- [A](#a)\r\n\r\n# A\r\n';
    final c = setup(source);
    expect(encode(c), source);
    c.updateDelta(c.document.blocks.last.id, TextDelta.fromPlainText('B'));
    expect(encode(c), '<!-- vten:toc -->\r\n- [B](#b)\r\n\r\n# B\r\n');
    c.undo();
    expect(encode(c), source);
  });
}
