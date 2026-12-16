import 'package:block_editor/block_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const examples = <String, String>{
    'final newline': 'hello\n',
    'leading gap': '\n\nTitle',
    'trailing hard break': 'a  \n',
    'CRLF': 'one\r\n\r\ntwo\r\n',
    'intentional spaces': 'two  ',
    'empty': '',
    'tabs': '\t\n',
    'no newline': 'Hello',
    'middle whitespace': 'a\n \n\nb',
    'table': '| A | B |\n| --- | --- |\n| 1 | 2 |',
    'frontmatter': '---\nid: 42\n---\n\n# Hello',
    'H5': '##### Heading',
    'Obsidian': '> [!NOTE] Test\n> Body',
    'link': '[[note|title]]',
    'footnote': 'a[^a]\n\n[^a]: note',
    'fenced': '~~~ts\nconsole.log(1)\n~~~',
    'HTML': '<details>\n<summary>Hi</summary>\n\nbody\n</details>',
    'multiline': 'a  \nb',
    'escaped': 'a \\*literal\\* word',
    'emoji': '👩🏽‍💻 line',

    'mixed endings': '\r\nA\r\r\nB\n',
    'only whitespace': ' \t \r\n  \n\t',
    'nested toggle':
        '\n👩🏻‍💻\r\n\r\n<details>\r\n<summary>Hi</summary>\r\n\r\n<details>\r\n<summary>More</summary>\r\nA\r\n</details>\r\nB\r\n</details>\r\n',
  };

  for (final entry in examples.entries) {
    test('preserves exact source and raw UTF-16 spans for ${entry.key}', () {
      final source = entry.value;
      final report = BlockMarkdownCodec.inspect(source);
      expect(report.originalMarkdown, source);
      expect(report.encodedMarkdown, source);
      expect(report.roundTripsExactly, isTrue);
      final decoded = BlockMarkdownCodec.decode(report.encodedMarkdown);
      expect(BlockMarkdownCodec.encode(decoded), source);
      expect(
        BlockMarkdownCodec.encode(BlockDocument.fromJson(decoded.toJson())),
        source,
      );
      for (final block in decoded.flatten()) {
        final attributes = block.attributes;
        final start =
            attributes[BlockMarkdownCodec.sourceStartOffsetAttribute] as int;
        final end =
            attributes[BlockMarkdownCodec.sourceEndOffsetAttribute] as int;
        expect(
          source.substring(start, end),
          attributes[BlockMarkdownCodec.sourceMarkdownAttribute],
        );
      }
    });
  }

  test('source line and offsets of nested children are document-relative', () {
    final source = examples['nested toggle']!;
    final doc = BlockMarkdownCodec.decode(source);
    final outer = doc.blocks.last;
    final child = outer.children.first.children.single;
    expect(child.attributes['sourceStartLine'], 9);
    expect(child.attributes['sourceStartOffset'], source.indexOf('A'));
    expect(outer.children.last.delta!.plainText, 'B');
  });

  test(
    'one edit preserves unrelated whitespace across save, reload, undo and redo',
    () {
      const source = '\r\n\r\n# 👋\r\n \r\nBody\r\n\r\nlast  \r\n';
      final controller = BlockController(
        document: BlockMarkdownCodec.decode(source),
      );
      addTearDown(controller.dispose);
      final body = controller.document.blocks[1];
      controller.updateDelta(body.id, TextDelta.fromPlainText('Changed'));
      final expected = source.replaceFirst('Body', 'Changed');
      expect(BlockMarkdownCodec.encode(controller.document), expected);
      expect(
        BlockMarkdownCodec.encode(BlockMarkdownCodec.decode(expected)),
        expected,
      );
      controller.undo();
      expect(BlockMarkdownCodec.encode(controller.document), source);
      controller.redo();
      expect(BlockMarkdownCodec.encode(controller.document), expected);
    },
  );

  test(
    'encoded spans follow changed and newly inserted roots in CRLF output',
    () {
      final doc = BlockMarkdownCodec.decode('\r\n# 👋\r\n \r\nA\r\n');
      final changed = doc.copyWith(
        blocks: [
          doc.blocks[0].copyWith(delta: TextDelta.fromPlainText('New 😀')),
          doc.blocks[1],
          BlockNode(
            type: BlockTypes.code,
            delta: TextDelta.fromPlainText('code'),
          ),
        ],
      );
      final spans = <String, (int, int)>{};
      final result = BlockMarkdownCodec.encode(
        changed,
        onBlockEncoded: (block, start, end) => spans[block.id] = (start, end),
      );
      expect(spans.keys, changed.blocks.map((node) => node.id));
      expect(spans.values.map((span) => result.substring(span.$1, span.$2)), [
        '# New 😀',
        'A',
        '\x60\x60\x60\r\ncode\r\n\x60\x60\x60',
      ]);
    },
  );
}
