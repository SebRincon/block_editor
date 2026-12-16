import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

BlockController _controller(String source, {Duration? coalesce}) {
  final controller = BlockController(
    document: BlockMarkdownCodec.decode(source),
    typingCoalesceWindow: coalesce ?? const Duration(milliseconds: 500),
  );
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _mount(
  WidgetTester tester,
  BlockController controller, {
  ValueNotifier<String?>? agent,
  ScrollController? scroll,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: BlockEditorWidget(
          controller: controller,
          agentBlockId: agent,
          scrollController: scroll,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _history(WidgetTester tester, {bool redo = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  if (redo) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  if (redo) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
  await tester.pump();
}

Future<void> _compose(
  WidgetTester tester,
  String text, {
  bool commit = false,
}) async {
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
      composing: commit
          ? TextRange.empty
          : TextRange(start: 0, end: text.length),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('IME owns movement and commit and groups long pre-edits', (
    tester,
  ) async {
    final c = _controller('seed', coalesce: Duration.zero);
    await _mount(tester, c);
    await tester.tap(find.text('seed', findRichText: true));
    await tester.pump();
    final previous = c.selection;
    await _compose(tester, 'k');
    expect(c.isComposing, isTrue);
    await _compose(tester, 'ka');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(c.document.blocks.single.delta!.plainText, 'ka');
    await _compose(tester, 'か', commit: true);
    expect(c.isComposing, isFalse);
    expect(c.document.blocks.single.delta!.plainText, 'か');
    c.undo();
    await tester.pump();
    expect(c.document.blocks.single.delta!.plainText, 'seed');
    expect(c.selection, previous);
    expect(c.canUndo, isFalse);
    expect(c.revision, 4);
    c.redo();
    expect(c.document.blocks.single.delta!.plainText, 'か');
    expect(c.revision, 5);
  });

  testWidgets('IME state ends when the editor leaves the tree', (tester) async {
    final c = _controller('seed');
    await _mount(tester, c);
    await tester.tap(find.text('seed', findRichText: true));
    await tester.pump();
    await _compose(tester, 'kana');
    expect(c.isComposing, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(c.isComposing, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'focused table input uses one document history and pre-edit guard',
    (tester) async {
      const source = '| A | B |\n| --- | --- |\n| One | Two |';
      final c = _controller(source);
      await _mount(tester, c);
      await tester.tap(find.widgetWithText(TextField, 'Two'));
      await tester.pump();
      await tester.pump();
      await _compose(tester, 'n');
      expect(c.isComposing, isTrue);
      await _compose(tester, 'ni');
      await _compose(tester, '二', commit: true);
      expect(c.isComposing, isFalse);
      expect(BlockMarkdownCodec.encode(c.document), contains('二'));
      await _history(tester);
      expect(BlockMarkdownCodec.encode(c.document), source);
      expect(find.widgetWithText(TextField, 'Two'), findsOneWidget);
      expect(c.canUndo, isFalse);
      await _history(tester, redo: true);
      expect(BlockMarkdownCodec.encode(c.document), contains('二'));
      expect(find.widgetWithText(TextField, '二'), findsOneWidget);
    },
  );

  testWidgets(
    'agent marker follows IDs without editing or stealing selection',
    (tester) async {
      final c = _controller('First\n\nSecond');
      final signal = ValueNotifier<String?>(null);
      addTearDown(signal.dispose);
      c.collapseSelection(c.document.blocks.first.id, 1);
      final selection = c.selection;
      await _mount(tester, c, agent: signal);
      expect(find.text('Agent'), findsNothing);
      signal.value = c.document.blocks.last.id;
      await tester.pump();
      expect(find.text('Agent'), findsOneWidget);
      expect(c.selection, selection);
      expect(c.revision, 0);
      signal.value = null;
      await tester.pump();
      expect(find.text('Agent'), findsNothing);
    },
  );

  testWidgets(
    'reveal opens hidden descendants and live TOC follows heading edits',
    (tester) async {
      final c = _controller(
        '<!-- vten:toc -->\n\n<details>\n<summary>Summary</summary>\n\n## Hidden\n</details>',
      );
      final child = c.document.blocks.last.children.single;
      await _mount(tester, c);
      expect(find.text('Hidden', findRichText: true), findsOneWidget);
      c.revealBlock(child.id);
      await tester.pump();
      await tester.pump();
      expect(find.text('Hidden', findRichText: true), findsNWidgets(2));
      c.updateDelta(child.id, TextDelta.fromPlainText('Renamed'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Renamed', findRichText: true), findsNWidgets(2));
    },
  );

  testWidgets('later reveal wins and remounted rows display edited content', (
    tester,
  ) async {
    final source = List.generate(200, (i) => 'Line $i').join('\n\n');
    final c = _controller(source);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _mount(tester, c, scroll: scroll);
    c.updateDelta(
      c.document.blocks.first.id,
      TextDelta.fromPlainText('Updated'),
    );
    await tester.pump();
    c.revealBlock(c.document.blocks[41].id);
    c.revealBlock(c.document.blocks[177].id);
    for (var n = 0; n < 15; n++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      find.text('Line 177', findRichText: true).hitTestable(),
      findsOneWidget,
    );
    c.revealBlock(c.document.blocks.first.id);
    for (var n = 0; n < 15; n++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      find.text('Updated', findRichText: true).hitTestable(),
      findsOneWidget,
    );
    c.revealBlock(c.document.blocks[100].id);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
