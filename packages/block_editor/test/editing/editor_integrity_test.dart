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
}
