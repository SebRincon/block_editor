import 'package:block_editor/block_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  return Directionality(textDirection: TextDirection.ltr, child: child);
}

TextSpan firstSpanFrom(WidgetTester tester) {
  final text = tester.widget<Text>(find.byType(Text));
  final root = text.textSpan! as TextSpan;
  return root.children!.first as TextSpan;
}

({TextStyle baseStyle, double cursorWidth, TextDirection textDirection})
cursorPainterDebugValues(CustomPainter painter) {
  // ignore: avoid_dynamic_calls
  final baseStyle = (painter as dynamic).baseStyle as TextStyle;
  // ignore: avoid_dynamic_calls
  final cursorWidth = (painter as dynamic).cursorWidth as double;
  // ignore: avoid_dynamic_calls
  final textDirection = (painter as dynamic).textDirection as TextDirection;
  return (
    baseStyle: baseStyle,
    cursorWidth: cursorWidth,
    textDirection: textDirection,
  );
}

void main() {
  group('RichTextRenderer — plain text', () {
    testWidgets('renders plain text content', (tester) async {
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: TextDelta.fromPlainText('hello world'),
            blockId: 'b1',
          ),
        ),
      );
      expect(find.text('hello world', findRichText: true), findsOneWidget);
    });

    testWidgets('renders empty delta without error', (tester) async {
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(delta: TextDelta.fromPlainText(''), blockId: 'b1'),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('RichTextRenderer — inline attributes', () {
    testWidgets('inline code follows wrapped glyphs after variables and tags', (
      t,
    ) async {
      const prefix = '{{name}}#tag ';
      const code = 'feature/markdown/with-a-long-name';
      const fill = Color(0x1a808080);
      final delta = TextDelta(const [
        VariableOp('name'),
        TagOp('tag'),
        TextOp(' '),
        TextOp(code, attributes: InlineAttributes(inlineCode: true)),
      ]);
      await t.pumpWidget(
        wrap(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 140,
              child: Builder(
                builder: (context) => MarkdownDocumentTheme(
                  data: MarkdownDocumentThemeData.file(
                    context,
                    density: MarkdownDocumentDensity.compact,
                  ),
                  child: RichTextRenderer(
                    delta: delta,
                    blockId: 'b1',
                    inlineCodeColor: fill,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final paragraph = t.renderObject<RenderParagraph>(find.byType(RichText));
      expect(paragraph.text.toPlainText(), prefix + code);
      final fragments = paragraph.getBoxesForSelection(
        const TextSelection(
          baseOffset: prefix.length,
          extentOffset: prefix.length + code.length,
        ),
      );
      expect(fragments.length, greaterThan(1));
      final pattern = paints;
      for (final box in fragments) {
        pattern.rrect(
          color: fill,
          rrect: RRect.fromRectAndRadius(
            box.toRect().inflate(1),
            const Radius.circular(3),
          ),
        );
      }
      expect(find.byType(RichTextRenderer), pattern);
    });

    testWidgets('bold op produces bold TextSpan', (tester) async {
      final delta = TextDelta.fromPlainText(
        'bold text',
      ).applyAttributes(0, 9, const InlineAttributes(bold: true));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      expect(firstSpanFrom(tester).style!.fontWeight, FontWeight.bold);
    });

    testWidgets('italic op produces italic TextSpan', (tester) async {
      final delta = TextDelta.fromPlainText(
        'italic',
      ).applyAttributes(0, 6, const InlineAttributes(italic: true));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      expect(firstSpanFrom(tester).style!.fontStyle, FontStyle.italic);
    });

    testWidgets('underline op produces underline decoration', (tester) async {
      final delta = TextDelta.fromPlainText(
        'underlined',
      ).applyAttributes(0, 10, const InlineAttributes(underline: true));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      expect(
        firstSpanFrom(
          tester,
        ).style!.decoration!.contains(TextDecoration.underline),
        isTrue,
      );
    });

    testWidgets('strikethrough op produces lineThrough decoration', (
      tester,
    ) async {
      final delta = TextDelta.fromPlainText(
        'struck',
      ).applyAttributes(0, 6, const InlineAttributes(strikethrough: true));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      expect(
        firstSpanFrom(
          tester,
        ).style!.decoration!.contains(TextDecoration.lineThrough),
        isTrue,
      );
    });

    testWidgets('inline code op uses themed code font and background', (
      tester,
    ) async {
      final delta = TextDelta.fromPlainText(
        'code',
      ).applyAttributes(0, 4, const InlineAttributes(inlineCode: true));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      final span = firstSpanFrom(tester);
      // Material fallback mono (no shadcn Theme in this harness).
      expect(span.style!.fontFamily, 'monospace');
      expect(span.style!.backgroundColor, isNotNull);
    });

    testWidgets('wiki and url link spans attach tap recognizers', (
      tester,
    ) async {
      final activations = <InlineLinkActivation>[];
      final wikiDelta = TextDelta([
        const TextOp(
          'open-me',
          attributes: InlineAttributes(wikiLink: 'docs/plan'),
        ),
      ]);
      final urlDelta = TextDelta([
        const TextOp(
          'open-me',
          attributes: InlineAttributes(link: 'https://example.com'),
        ),
      ]);
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            onInlineLinkActivated: activations.add,
            child: Column(
              children: [
                RichTextRenderer(delta: wikiDelta, blockId: 'b1'),
                RichTextRenderer(delta: urlDelta, blockId: 'b2'),
              ],
            ),
          ),
        ),
      );

      TextSpan leafWithText(TextSpan root, String text) {
        TextSpan? found;
        void visit(TextSpan span) {
          if (found != null) return;
          if (span.text == text) {
            found = span;
            return;
          }
          for (final child in span.children ?? const <InlineSpan>[]) {
            if (child is TextSpan) visit(child);
          }
        }

        visit(root);
        return found!;
      }

      final wikiRich = tester.widget<RichText>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is RichTextRenderer && w.blockId == 'b1',
          ),
          matching: find.byType(RichText),
        ),
      );
      final urlRich = tester.widget<RichText>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is RichTextRenderer && w.blockId == 'b2',
          ),
          matching: find.byType(RichText),
        ),
      );
      final wikiSpan = leafWithText(wikiRich.text as TextSpan, 'open-me');
      final urlSpan = leafWithText(urlRich.text as TextSpan, 'open-me');
      expect(wikiSpan.recognizer, isA<TapGestureRecognizer>());
      expect(urlSpan.recognizer, isA<TapGestureRecognizer>());

      // Fire recognizers directly (widget tester hit-testing can miss thin
      // rich-text spans depending on layout).
      (wikiSpan.recognizer! as TapGestureRecognizer).onTap!();
      (urlSpan.recognizer! as TapGestureRecognizer).onTap!();
      expect(activations.map((a) => a.kind), [
        InlineLinkKind.wiki,
        InlineLinkKind.url,
      ]);
      expect(activations.map((a) => a.target), [
        'docs/plan',
        'https://example.com',
      ]);
    });

    testWidgets('link op uses link color', (tester) async {
      final delta = TextDelta.fromPlainText('click').applyAttributes(
        0,
        5,
        const InlineAttributes(link: 'https://example.com'),
      );
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      expect(firstSpanFrom(tester).style!.color, const Color(0xFF0070F3));
    });

    testWidgets('highlight op uses Markdown highlight colors', (tester) async {
      final delta = TextDelta.fromPlainText(
        'marked',
      ).applyAttributes(0, 6, const InlineAttributes(highlight: true));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      final span = firstSpanFrom(tester);
      expect(span.style!.backgroundColor, isNotNull);
      expect(span.style!.color, const Color(0xFF222222));
    });

    testWidgets('wiki link op uses Markdown wiki-link colors', (tester) async {
      final delta = TextDelta.fromPlainText(
        'Daily Note',
      ).applyAttributes(0, 10, const InlineAttributes(wikiLink: 'Daily Note'));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      final span = firstSpanFrom(tester);
      expect(span.style!.color, const Color(0xFF0070F3));
      expect(span.style!.backgroundColor, isNotNull);
    });

    testWidgets('embedded wiki link uses embed background', (tester) async {
      final delta = TextDelta.fromPlainText('diagram.png').applyAttributes(
        0,
        11,
        const InlineAttributes(wikiLink: 'diagram.png', embed: true),
      );
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      final span = firstSpanFrom(tester);
      expect(span.style!.color, const Color(0xFF0070F3));
      expect(span.style!.backgroundColor, isNotNull);
    });

    testWidgets('footnote op uses subdued Markdown chip colors', (
      tester,
    ) async {
      final delta = TextDelta.fromPlainText(
        '[^ref]',
      ).applyAttributes(0, 6, const InlineAttributes(footnote: 'ref'));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      final span = firstSpanFrom(tester);
      expect(span.style!.color, const Color(0xFF888888));
      expect(span.style!.backgroundColor, isNotNull);
    });

    testWidgets('underline and strikethrough combine correctly', (
      tester,
    ) async {
      final delta = TextDelta.fromPlainText('both').applyAttributes(
        0,
        4,
        const InlineAttributes(underline: true, strikethrough: true),
      );
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      final span = firstSpanFrom(tester);
      expect(
        span.style!.decoration!.contains(TextDecoration.underline),
        isTrue,
      );
      expect(
        span.style!.decoration!.contains(TextDecoration.lineThrough),
        isTrue,
      );
    });

    testWidgets('text color is applied from hex string', (tester) async {
      final delta = TextDelta.fromPlainText(
        'colored',
      ).applyAttributes(0, 7, const InlineAttributes(color: '#FF0000'));
      await tester.pumpWidget(
        wrap(RichTextRenderer(delta: delta, blockId: 'b1')),
      );
      expect(firstSpanFrom(tester).style!.color, const Color(0xFFFF0000));
    });
  });

  group('RichTextRenderer — selection highlight', () {
    testWidgets('no highlight for NoSelection', (tester) async {
      final delta = TextDelta.fromPlainText('hello');
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: delta,
            blockId: 'b1',
            selection: EditorSelection.none,
          ),
        ),
      );
      final span = firstSpanFrom(tester);
      expect(span.style?.backgroundColor, isNot(const Color(0x383B82F6)));
    });

    testWidgets('no highlight for CollapsedSelection', (tester) async {
      final delta = TextDelta.fromPlainText('hello');
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: delta,
            blockId: 'b1',
            selection: const CollapsedSelection(
              SelectionPoint(blockId: 'b1', offset: 2),
            ),
          ),
        ),
      );
      final span = firstSpanFrom(tester);
      expect(span.style?.backgroundColor, isNot(const Color(0x383B82F6)));
    });

    testWidgets('highlight applied to op within selection range', (
      tester,
    ) async {
      final delta = TextDelta.fromPlainText('hello');
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: delta,
            blockId: 'b1',
            selection: const ExpandedSelection(
              anchor: SelectionPoint(blockId: 'b1', offset: 0),
              focus: SelectionPoint(blockId: 'b1', offset: 5),
            ),
          ),
        ),
      );
      final span = firstSpanFrom(tester);
      expect(span.style!.backgroundColor, const Color(0x383B82F6));
    });

    testWidgets('op outside selection range has no highlight', (tester) async {
      final delta = TextDelta.fromPlainText('hello world');
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: delta,
            blockId: 'b1',
            selection: const ExpandedSelection(
              anchor: SelectionPoint(blockId: 'b1', offset: 6),
              focus: SelectionPoint(blockId: 'b1', offset: 11),
            ),
          ),
        ),
      );
      final span = firstSpanFrom(tester);
      expect(span.style?.backgroundColor, isNot(const Color(0x383B82F6)));
    });
  });

  group('RichTextRenderer — base style', () {
    testWidgets('baseStyle is applied to root TextSpan', (tester) async {
      const base = TextStyle(fontSize: 24, fontWeight: FontWeight.w700);
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: TextDelta.fromPlainText('heading'),
            blockId: 'b1',
            baseStyle: base,
          ),
        ),
      );
      final text = tester.widget<Text>(find.byType(Text));
      expect(text.textSpan!.style!.fontSize, 24);
      expect(text.textSpan!.style!.fontWeight, FontWeight.w700);
    });
  });

  group('RichTextRenderer — cursor measurement', () {
    testWidgets('uses inherited text style for cursor measurement', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Ahem', fontSize: 20),
            child: SizedBox(
              width: 320,
              child: RichTextRenderer(
                delta: TextDelta.fromPlainText('cursor text'),
                blockId: 'b1',
                selection: const CollapsedSelection(
                  SelectionPoint(blockId: 'b1', offset: 6),
                ),
                cursorColor: const Color(0xFF000000),
              ),
            ),
          ),
        ),
      );

      final customPaint = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .singleWhere(
            (widget) =>
                widget.painter != null || widget.foregroundPainter != null,
          );
      final painter = customPaint.foregroundPainter ?? customPaint.painter!;
      final values = cursorPainterDebugValues(painter);
      expect(values.baseStyle.fontFamily, 'Ahem');
      expect(values.baseStyle.fontSize, 16);
      expect(values.cursorWidth, 2.0);
      expect(values.textDirection, TextDirection.ltr);
    });
  });

  group('RichTextRenderer — text alignment', () {
    testWidgets('textAlign is forwarded to Text.rich', (tester) async {
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: TextDelta.fromPlainText('centered'),
            blockId: 'b1',
            textAlign: TextAlign.center,
          ),
        ),
      );
      final richText = tester.widget<RichText>(find.byType(RichText));
      expect(richText.textAlign, TextAlign.center);
    });
  });

  group('RichTextRenderer — composing range', () {
    testWidgets('null composingRange renders without error', (tester) async {
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: TextDelta.fromPlainText('hello'),
            blockId: 'b1',
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('composingRange applies underline to composing span', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: TextDelta.fromPlainText('hello'),
            blockId: 'b1',
            composingRange: const TextRange(start: 1, end: 3),
          ),
        ),
      );
      final text = tester.widget<Text>(find.byType(Text));
      final root = text.textSpan! as TextSpan;
      final composingSpan = root.children!.whereType<TextSpan>().firstWhere(
        (s) => s.text == 'el',
      );
      expect(
        composingSpan.style!.decoration!.contains(TextDecoration.underline),
        isTrue,
      );
    });

    testWidgets(
      'characters outside composingRange have no composing underline',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            RichTextRenderer(
              delta: TextDelta.fromPlainText('hello'),
              blockId: 'b1',
              composingRange: const TextRange(start: 1, end: 3),
            ),
          ),
        );
        final text = tester.widget<Text>(find.byType(Text));
        final root = text.textSpan! as TextSpan;
        final beforeSpan = root.children!.whereType<TextSpan>().firstWhere(
          (s) => s.text == 'h',
        );
        expect(beforeSpan.style?.decoration, isNull);
      },
    );

    testWidgets('empty composingRange renders without underline', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: TextDelta.fromPlainText('hello'),
            blockId: 'b1',
            composingRange: TextRange.empty,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final span = firstSpanFrom(tester);
      expect(span.style?.decoration, isNull);
    });

    testWidgets('composingRange combines with existing bold formatting', (
      tester,
    ) async {
      final delta = TextDelta.fromPlainText(
        'hello',
      ).applyAttributes(0, 5, const InlineAttributes(bold: true));
      await tester.pumpWidget(
        wrap(
          RichTextRenderer(
            delta: delta,
            blockId: 'b1',
            composingRange: const TextRange(start: 0, end: 3),
          ),
        ),
      );
      final text = tester.widget<Text>(find.byType(Text));
      final root = text.textSpan! as TextSpan;
      final composingSpan = root.children!.whereType<TextSpan>().firstWhere(
        (s) => s.text == 'hel',
      );
      expect(composingSpan.style!.fontWeight, FontWeight.bold);
      expect(
        composingSpan.style!.decoration!.contains(TextDecoration.underline),
        isTrue,
      );
    });
  });
}
