import 'package:block_editor/block_editor.dart';
import 'package:block_editor/src/plugins/built_in/code_tab_stops.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Iterable<TextSpan> _tabs(TextSpan span) sync* {
  if (span.text == '\t') yield span;
  for (final child in span.children?.whereType<TextSpan>() ?? <TextSpan>[]) {
    yield* _tabs(child);
  }
}

void main() {
  test(
    'syntax boundaries, consecutive stops and graphemes preserve offsets',
    () {
      const input = TextSpan(
        text: 'a',
        children: [
          TextSpan(
            text: 'b',
            style: TextStyle(color: Colors.blue),
          ),
          TextSpan(text: '\t\tz\n1234\t'),
          TextSpan(
            text: 'abc\ne\u0301\t',
            style: TextStyle(fontStyle: FontStyle.italic),
          ),
        ],
      );
      final output = withTabStops(input, 4, 8.25);
      expect(output.toPlainText(), input.toPlainText());
      expect(output.children!.first, same(input.children!.first));
      expect(output.children!.last.style!.fontStyle, FontStyle.italic);
      expect(_tabs(output).map((t) => t.style!.letterSpacing), [
        8.25,
        24.75,
        24.75,
        16.5,
      ]);
      expect(withTabStops(input, 1, 10), same(input));
    },
  );

  for (final readOnly in [true, false]) {
    testWidgets('file fence fits narrow pane, readOnly $readOnly', (t) async {
      const code = 'a\tb\nc\td\n1234567890';
      final controller = BlockController(
        document: BlockDocument([
          BlockNode(
            type: BlockTypes.code,
            delta: TextDelta.fromPlainText(code),
            attributes: const {'language': 'long-language-id'},
          ),
        ]),
      );
      addTearDown(controller.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                expect(
                  MarkdownDocumentThemeData.defaults(context).fileLayout,
                  isFalse,
                );
                final theme = MarkdownDocumentThemeData.file(
                  context,
                  density: MarkdownDocumentDensity.compact,
                );
                return MarkdownDocumentTheme(
                  data: theme.copyWith(),
                  child: SizedBox(
                    // Six 14 px test glyphs would fit in the padded
                    // area, but the caret must also fit on the line.
                    width: 116,
                    child: BlockEditorWidget(
                      controller: controller,
                      padding: EdgeInsets.zero,
                      readOnly: readOnly,
                      codeConfig: const CodeBlockConfig(tabSize: 3),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      final editable = t.widget<EditableText>(find.byType(EditableText));
      expect(editable.controller.text, code);
      final rendered = editable.controller.buildTextSpan(
        context: t.element(find.byType(EditableText)),
        style: editable.style,
        withComposing: false,
      );
      expect(rendered.toPlainText(), code);
      expect(_tabs(rendered).map((t) => t.style!.letterSpacing), [14, 14]);
      if (!readOnly) {
        final ink = t.allRenderObjects.whereType<RenderParagraph>().firstWhere(
          (p) => p.hasSize && p.text.toPlainText() == code,
        );
        final field = t.allRenderObjects.whereType<RenderEditable>().single;
        final index = code.indexOf('6');
        final glyph = ink
            .getBoxesForSelection(
              TextSelection(baseOffset: index, extentOffset: index + 1),
            )
            .first;
        final caret = field.getLocalRectForCaret(TextPosition(offset: index));
        expect(glyph.left, closeTo(caret.left, 1));
        expect(caret.center.dy, inInclusiveRange(glyph.top, glyph.bottom));
      }
      expect(find.byIcon(Icons.copy_outlined), findsOneWidget);
    });
  }
}
