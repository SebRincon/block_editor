import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<BlockController> open(
  WidgetTester t,
  String source, {
  bool readOnly = false,
  bool file = true,
  double width = 650,
  double scale = 1,
}) async {
  final controller = BlockController(
    document: BlockMarkdownCodec.decode(source),
  );
  addTearDown(controller.dispose);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            final editor = BlockEditorWidget(
              controller: controller,
              readOnly: readOnly,
            );
            return MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: width,
                child: file
                    ? MarkdownDocumentTheme(
                        data: MarkdownDocumentThemeData.file(
                          context,
                          density: MarkdownDocumentDensity.compact,
                        ),
                        child: editor,
                      )
                    : editor,
              ),
            );
          },
        ),
      ),
    ),
  );
  await t.pump();
  return controller;
}

void main() {
  const start = '<!-- SPECKIT START -->';
  const end = '<!-- SPECKIT END -->';
  final markers = find.byType(RawMarkdownWidget);
  final field = find.descendant(of: markers, matching: find.byType(TextField));
  for (final note in [start, '[guide]: docs/guide.md']) {
    testWidgets('keyboard opens folded $note without changing source', (
      t,
    ) async {
      final controller = await open(t, 'Before\n\n$note\n\nAfter');
      final original = BlockMarkdownCodec.encode(controller.document);
      expect(field, findsNothing);
      expect(t.getSize(markers).height, inInclusiveRange(28, 32));
      if (note != start) {
        expect(find.text('guide → docs/guide.md'), findsOneWidget);
      }
      await t.tap(find.byType(RichTextRenderer).first);
      await t.pump();
      controller.collapseSelection(controller.document.blocks.first.id, 6);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(t.widget<TextField>(field).controller!.text, note);
      expect(t.widget<TextField>(field).focusNode!.hasPrimaryFocus, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(field, findsNothing);
      expect(BlockMarkdownCodec.encode(controller.document), original);
    });
  }
  testWidgets('file comments keep the source without a code card', (t) async {
    final controller = await open(t, '$start\nRead the plan.\n$end');
    expect(markers, findsNWidgets(2));
    expect(find.text('markdown'), findsNothing);
    expect(field, findsNothing);
    expect(find.text('SPECKIT START'), findsOneWidget);
    expect(find.text('SPECKIT END'), findsOneWidget);
    expect(t.getSize(markers.first).height, inInclusiveRange(28, 32));
    expect(controller.document.blocks.first.delta!.plainText, start);
    expect(controller.document.blocks.last.delta!.plainText, end);
  });
  testWidgets('open, edit, escape, undo and redo keep delimiters and spaces', (
    t,
  ) async {
    const original = '  <!--   SPECKIT START   -->  ';
    final controller = await open(t, original);
    final height = t.getSize(markers).height;
    await t.tap(find.text('SPECKIT START'));
    await t.pumpAndSettle();
    final input = t.widget<TextField>(field);
    expect(input.focusNode!.hasFocus, isTrue);
    expect(input.controller!.text, original);
    expect(
      input.style!.fontFeatures,
      contains(const FontFeature.disable('calt')),
    );
    expect(input.minLines, 1);
    expect(t.getSize(markers).height, height);
    const changed = '  <!--   Changed   -->  ';
    await t.enterText(field, changed);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Changed'), findsOneWidget);
    expect(controller.document.blocks.first.delta!.plainText, changed);
    controller.undo();
    await t.pumpAndSettle();
    expect(controller.document.blocks.first.delta!.plainText, original);
    expect(find.text('SPECKIT START'), findsOneWidget);
    controller.redo();
    await t.pumpAndSettle();
    expect(find.text('Changed'), findsOneWidget);
  });
  testWidgets('keyboard opens literal source, incomplete edits stay visible', (
    t,
  ) async {
    await open(t, start);
    Focus.of(t.element(find.text('SPECKIT START'))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(field, findsOneWidget);
    await t.enterText(field, '<!-- unfinished');
    await t.pump();
    expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '<!-- unfinished');
  });
  testWidgets('finishing a raw comment keeps focus until blur', (t) async {
    await open(t, '<!-- unfinished');
    await t.enterText(field, start);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await t.enterText(field, '<!---->');
    await t.pump();
    t.widget<TextField>(field).focusNode!.unfocus();
    await t.pumpAndSettle();
    expect(find.text('Empty comment'), findsOneWidget);
    await t.tap(find.text('Empty comment'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '<!---->');
  });
  testWidgets(
    'read-only comments wrap at large scale without entering edit mode',
    (t) async {
      const comment = 'A long comment with a second line\nand a closing marker';
      await open(
        t,
        '<!-- $comment -->',
        readOnly: true,
        width: 280,
        scale: 1.5,
      );
      expect(find.text(comment), findsOneWidget);
      expect(t.getSize(markers).height, greaterThan(40));
      await t.tap(markers, warnIfMissed: false);
      await t.pump();
      expect(field, findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  for (final source in [
    '<!-- unfinished',
    '<!-- a --> after',
    '<!-- a --> <!-- b -->',
    '<div>test</div>',
  ]) {
    testWidgets('keep the full raw editor for $source', (t) async {
      await open(t, source);
      expect(t.widget<TextField>(field).controller!.text, source);
      expect(find.text('markdown'), findsOneWidget);
    });
  }
  testWidgets('embedded editors retain the raw editor', (t) async {
    await open(t, start, file: false);
    expect(t.widget<TextField>(field).controller!.text, start);
    expect(find.text('markdown'), findsOneWidget);
  });
}
