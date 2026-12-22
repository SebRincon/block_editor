import 'package:block_editor/block_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const header = '| Item | Status | Owner |\n| --- | --- | --- |\n';
  for (final value in [
    r'x\|y',
    r'left\\|right',
    '[unfinished',
    '[[open',
    '`open',
    '<br>',
    ' space ',
    'one\ntwo',
    r'C:\temp',
    '[A | B](doc)',
  ]) {
    test('two saves preserve cell boundaries for $value', () {
      var doc = BlockMarkdownCodec.decode(
        '$header| Old | Ready | Sam |\n| Two | Open | Lee |',
      );
      for (final second in [false, true]) {
        final table = doc.blocks.single;
        final rows = (table.attributes['rows'] as List)
            .map((r) => List<String>.from(r as List))
            .toList();
        if (second) {
          rows[1][0] = 'Changed';
        } else {
          rows[0][0] = value;
        }
        doc = BlockMarkdownCodec.decode(
          BlockMarkdownCodec.encode(
            BlockDocument([
              table.copyWith(attributes: {...table.attributes, 'rows': rows}),
            ]),
          ),
        );
        expect((doc.blocks.single.attributes['rows'] as List).first, [
          value,
          'Ready',
          'Sam',
        ]);
      }
    });
  }
  test('partial markup in different cells cannot join across a separator', () {
    final doc = BlockMarkdownCodec.decode('$header| One | Two | Three |');
    final rows = [
      ['`started', '`another', 'Sam'],
      ['[started', 'end](url)', 'Lee'],
      ['[[started', 'end]]', 'Jo'],
      ['\tspace\t', '&#96;', '&#91;'],
    ];
    final table = doc.blocks.single;
    final edited = table.copyWith(
      attributes: {...table.attributes, 'rows': rows},
    );
    final source = BlockMarkdownCodec.encode(BlockDocument([edited]));
    expect(
      BlockMarkdownCodec.decode(source).blocks.single.attributes['rows'],
      rows,
    );
  });
  test('extra columns survive a subsequent edit', () {
    final doc = BlockMarkdownCodec.decode(
      '$header| One | Two | Three | Four |',
    );
    final block = doc.blocks.single;
    expect((block.attributes['rows'] as List).first, [
      'One',
      'Two',
      'Three',
      'Four',
    ]);
    expect(BlockMarkdownCodec.encodeNormalized(doc), contains('Four'));
  });
  test('nested markers and balanced links decode as styled text', () {
    final delta = BlockMarkdownCodec.parseInline(
      '**bold *and italic*** _also_ [guide](docs/plan(v2).md)',
    );
    expect(delta.plainText, 'bold and italic also guide');
    final runs = delta.ops.whereType<TextOp>();
    expect(
      runs.firstWhere((r) => r.text == 'and italic').attributes,
      const InlineAttributes(bold: true, italic: true),
    );
    expect(runs.last.attributes.link, 'docs/plan(v2).md');
    expect(
      BlockMarkdownCodec.parseInline('file_name_part').plainText,
      'file_name_part',
    );
  });
  for (final style in const [
    InlineAttributes(bold: true),
    InlineAttributes(italic: true),
    InlineAttributes(strikethrough: true),
    InlineAttributes(inlineCode: true),
    InlineAttributes(highlight: true),
  ]) {
    test('link plus ${style.toJson()} survives reopening', () {
      final delta = TextDelta([
        const TextOp('See '),
        TextOp('sample', attributes: style.copyWith(link: 'docs/plan(v2).md')),
      ]);
      final source = BlockMarkdownCodec.encode(
        BlockDocument([BlockNode(type: BlockTypes.paragraph, delta: delta)]),
      );
      expect(
        BlockMarkdownCodec.decode(source).blocks.single.delta!.toJson(),
        delta.toJson(),
      );
    });
  }
  for (final text in ['**bold**', 'a ** b']) {
    test('markers inside styled code stay literal: $text', () {
      final run =
          BlockMarkdownCodec.parseInline('**`$text`**').ops.single as TextOp;
      expect(run.text, text);
      expect(
        run.attributes,
        const InlineAttributes(inlineCode: true, bold: true),
      );
    });
  }
  test('literal underscores stay literal in reopened prose', () {
    const raw = 'A _literal_ and file_name_part';
    final source = BlockMarkdownCodec.encode(
      BlockDocument([
        BlockNode(
          type: BlockTypes.paragraph,
          delta: TextDelta.fromPlainText(raw),
        ),
      ]),
    );
    expect(source, contains('file_name_part'));
    expect(
      BlockMarkdownCodec.decode(source).blocks.single.delta!.plainText,
      raw,
    );
  });
  test('code spans containing backticks remain literal', () {
    final text = BlockMarkdownCodec.parseInline('Use ``call(`name`)`` here');
    expect(text.plainText, 'Use call(`name`) here');
    final md = BlockMarkdownCodec.encodeNormalized(
      BlockDocument([BlockNode(type: BlockTypes.paragraph, delta: text)]),
    );
    expect(BlockMarkdownCodec.parseInline(md).toJson(), text.toJson());
  });
  for (final fence in ['````', '~~~']) {
    test('nested fence in $fence stays separate from following prose', () {
      const inside = '## Sample\n```dart\nhello\n```';
      final doc = BlockMarkdownCodec.decode(
        '${fence}markdown\n$inside\n$fence\n\nAfter',
      );
      expect(doc.blocks.map((b) => b.type), ['code', 'paragraph']);
      expect(doc.blocks.first.delta!.plainText, inside);
      final loaded = BlockMarkdownCodec.decode(
        BlockMarkdownCodec.encodeNormalized(doc),
      );
      expect(loaded.blocks.map((b) => b.delta!.plainText), [inside, 'After']);
    });
  }
  test('editing a numbered item retains its original marker', () {
    final d = BlockMarkdownCodec.decode('7) seven\n8) eight');
    final edited = d.copyWith(
      blocks: [
        d.blocks.first.copyWith(delta: TextDelta.fromPlainText('new')),
        d.blocks.last,
      ],
    );
    expect(BlockMarkdownCodec.encode(edited), '7) new\n8) eight');
  });
  test('continuation belongs to list item and blank line starts prose', () {
    final d = BlockMarkdownCodec.decode(
      '- First\n  continued\n- Next\n\n  Paragraph',
    );
    expect(d.blocks.map((n) => n.delta!.plainText), [
      'First continued',
      'Next',
      '  Paragraph',
    ]);
  });
}
