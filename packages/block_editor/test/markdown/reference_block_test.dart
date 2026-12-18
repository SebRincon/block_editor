import 'package:block_editor/block_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final kind in ['link', 'file', 'image', 'video', 'youtube']) {
    test(
      '$kind keeps its type, destination and label across Markdown edits',
      () {
        final input = kind == 'youtube'
            ? 'https://youtu.be/abcdefghijk?t=45'
            : 'assets/field notes (1).png';
        final ref = BlockReference.parse(kind, input, 'Review [draft]');
        final block = ref.toNode();
        final source = BlockMarkdownCodec.encode(BlockDocument([block]));
        expect(
          source,
          contains(
            kind == 'youtube'
                ? 'youtu.be/abcdefghijk?t=45'
                : 'assets/field%20notes%20%281%29.png',
          ),
        );
        final doc = BlockMarkdownCodec.decode('Hello\n$source\nNext');
        expect(doc.blocks.map((b) => b.type), ['paragraph', kind, 'paragraph']);
        final loaded = doc.blocks[1];
        expect(loaded.attributes['url'], ref.target);
        expect(
          loaded.attributes[kind == 'image' ? 'alt' : 'title'],
          'Review [draft]',
        );
        expect(
          BlockMarkdownCodec.encodeNormalized(BlockDocument([loaded])),
          source,
        );
        expect(BlockMarkdownCodec.encode(doc), 'Hello\n$source\nNext');
      },
    );
  }
  test('URL validation accepts YouTube IDs, watch URLs, shorts and embeds', () {
    for (final input in [
      'abcdefghijk',
      'https://www.youtube.com/watch?v=abcdefghijk',
      'https://youtube.com/shorts/abcdefghijk',
      'https://www.youtube-nocookie.com/embed/abcdefghijk',
    ]) {
      expect(
        BlockReference.parse(
          'youtube',
          input,
          '',
        ).toNode().attributes['videoId'],
        'abcdefghijk',
      );
    }
  });
  test(
    'bad targets stay out of the document and ordinary links stay inline',
    () {
      for (final input in [
        '',
        'https://',
        'javascript:alert(1)',
        'data:text/plain,hello',
        '//example.test',
        'one\ntwo',
        'file://server/share',
        'http://hello world',
        'https://x@y.test',
      ]) {
        expect(
          () => BlockReference.parse('link', input, ''),
          throwsFormatException,
          reason: input,
        );
      }
      for (final input in [
        'https://notyoutube.com/watch?v=abcdefghijk',
        'https://youtube.com/watch?v=xyz',
        'https://youtube.com/playlist?list=abcdefghijk',
      ]) {
        expect(
          () => BlockReference.parse('youtube', input, ''),
          throwsFormatException,
        );
      }
      for (final line in [
        '[doc](note.md)',
        '[link](https://example.org)',
        '[x](javascript:abc) <!-- vten:file -->',
      ]) {
        final doc = BlockMarkdownCodec.decode(line);
        expect(doc.blocks.single.type, 'paragraph');
        expect(BlockMarkdownCodec.encode(doc), line);
      }
    },
  );
}
