import 'dart:io';

import 'package:block_editor/block_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [100, 1000, 5000]) {
    test('encode after editing one of $size blocks', () {
      final raw = List.generate(
        size,
        (n) =>
            'Paragraph $n with **strong** text, [a link](example.md) and a little more prose.',
      ).join('\n\n');
      final document = BlockMarkdownCodec.decode(raw);
      expect(document.blocks, hasLength(size));
      final c = BlockController(document: document);
      addTearDown(c.dispose);
      final field = document.blocks[size ~/ 2];
      final start =
          field.attributes[BlockMarkdownCodec.sourceStartOffsetAttribute]
              as int;
      final end =
          field.attributes[BlockMarkdownCodec.sourceEndOffsetAttribute] as int;
      final samples = <int>[];
      for (var i = 0; i < 35; i++) {
        final value = 'Updated paragraph number $i.';
        c.updateDelta(field.id, TextDelta.fromPlainText(value));
        final watch = Stopwatch()..start();
        final output = BlockMarkdownCodec.encode(c.document);
        watch.stop();
        expect(output, raw.replaceRange(start, end, value));
        if (i >= 5) samples.add(watch.elapsedMicroseconds);
      }
      samples.sort();
      final median = (samples[14] + samples[15]) / 2;
      final p95 = samples[28];
      stdout.writeln('BENCH blocks=$size medianUs=$median p95Us=$p95');
    });
  }
}
