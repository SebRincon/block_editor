import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Toggle + TOC (Spec 081 Wave D)', () {
    test('codec round-trips details toggle', () {
      const source = '''
<details>
<summary>Notes</summary>

Hello body

</details>
''';
      final doc = BlockMarkdownCodec.decode(source);
      expect(doc.blocks.single.type, BlockTypes.toggle);
      expect(doc.blocks.single.delta!.plainText, 'Notes');
      expect(doc.blocks.single.attributes['body'], 'Hello body');

      final encoded = BlockMarkdownCodec.encode(doc);
      expect(encoded, contains('<details>'));
      expect(encoded, contains('<summary>Notes</summary>'));
      expect(encoded, contains('Hello body'));
      expect(encoded, contains('</details>'));
    });

    test('codec round-trips toc marker and regenerates list', () {
      final doc = BlockDocument([
        BlockNode(type: BlockTypes.toc, attributes: const {'maxLevel': 3}),
        BlockNode(
          type: BlockTypes.heading1,
          delta: TextDelta.fromPlainText('Intro'),
        ),
        BlockNode(
          type: BlockTypes.heading2,
          delta: TextDelta.fromPlainText('Details'),
        ),
      ]);
      final encoded = BlockMarkdownCodec.encode(doc);
      expect(encoded, contains('<!-- vten:toc -->'));
      expect(encoded, contains('[Intro](#intro)'));
      expect(encoded, contains('[Details](#details)'));

      final decoded = BlockMarkdownCodec.decode(encoded);
      expect(decoded.blocks.where((b) => b.type == BlockTypes.toc).length, 1);
      expect(
        decoded.blocks.where((b) => b.type == BlockTypes.heading1).length,
        1,
      );
    });

    testWidgets('toggle collapses body without losing content', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ToggleBlockWidget(
              blockId: 't1',
              delta: TextDelta.fromPlainText('Title'),
              body: 'Secret',
              onEvent: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Notion-like: collapsed by default, body not built until expanded.
      expect(find.text('Secret'), findsNothing);

      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Secret'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Secret'), findsNothing);
    });

    testWidgets('toggle body renders nested markdown blocks', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ToggleBlockWidget(
              blockId: 't2',
              delta: TextDelta.fromPlainText('Nested'),
              body: '- item a\n- item b\n\n```js\nconsole.log(1)\n```',
              onEvent: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Collapsed by default — expand to build the nested body.
      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();
      expect(find.textContaining('item a'), findsWidgets);
      expect(find.textContaining('item b'), findsWidgets);
      // Nested code fence should appear as a code block, not raw backticks.
      expect(find.textContaining('console.log'), findsWidgets);
      expect(find.textContaining('```js'), findsNothing);
    });

    testWidgets('toc lists headings and selects on tap', (tester) async {
      final controller = BlockController(
        document: BlockDocument([
          BlockNode(type: BlockTypes.toc),
          BlockNode(
            type: BlockTypes.heading1,
            delta: TextDelta.fromPlainText('Alpha'),
          ),
          BlockNode(
            type: BlockTypes.heading2,
            delta: TextDelta.fromPlainText('Beta'),
          ),
        ]),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Table of contents'), findsOneWidget);
      expect(find.text('Alpha'), findsWidgets);
      expect(find.text('Beta'), findsWidgets);

      await tester.tap(find.text('Beta').first);
      await tester.pumpAndSettle();
      final sel = controller.selection;
      expect(sel, isA<ExpandedSelection>());
      final expanded = sel as ExpandedSelection;
      expect(expanded.anchor.blockId, controller.document.blocks[2].id);
      // Caret/selection should land on the heading block itself.
      expect(expanded.focus.blockId, controller.document.blocks[2].id);

      controller.dispose();
    });

    testWidgets('toc reveal scrolls distant heading into view', (tester) async {
      tester.view.physicalSize = const Size(800, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      final blocks = <BlockNode>[
        BlockNode(type: BlockTypes.toc),
        for (var i = 0; i < 40; i++)
          BlockNode(
            type: BlockTypes.paragraph,
            delta: TextDelta.fromPlainText(
              'Spacer paragraph $i — enough text to force scroll height.',
            ),
          ),
        BlockNode(
          type: BlockTypes.heading2,
          delta: TextDelta.fromPlainText('Far Away Target'),
        ),
      ];
      final controller = BlockController(document: BlockDocument(blocks));
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlockEditorWidget(
              controller: controller,
              scrollController: scrollController,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(scrollController.offset, 0);

      await tester.tap(find.text('Far Away Target').first);
      // Allow reveal animation + ensureVisible retries.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(scrollController.offset, greaterThan(50));
      final sel = controller.selection;
      expect(sel, isA<ExpandedSelection>());
      expect(
        (sel as ExpandedSelection).anchor.blockId,
        controller.document.blocks.last.id,
      );
    });
  });

  group('Math + Mermaid preview (Spec 081 Wave E)', () {
    testWidgets('math preview paints for valid latex', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MathBlockWidget(
              blockId: 'm1',
              delta: TextDelta.fromPlainText(r'x^2'),
              onEvent: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Read-only path shows preview (no focus). Math uses flutter_math_fork.
      expect(find.byType(MathBlockWidget), findsOneWidget);
      expect(find.textContaining('Empty math'), findsNothing);
    });

    testWidgets('mermaid preview paints for valid flowchart', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MermaidBlockWidget(
              blockId: 'd1',
              delta: TextDelta.fromPlainText('graph TD\n  A-->B'),
              onEvent: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MermaidBlockWidget), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('toggle summary is an editor line: tap places the caret', (
      tester,
    ) async {
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Summary text'),
        attributes: const {'body': 'hidden'},
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );

      // No nested TextField for the summary — it renders as editor rich text.
      expect(find.byType(RichTextRenderer), findsWidgets);
      expect(find.byType(TextField), findsNothing);

      await tester.tapAt(
        tester.getCenter(find.byType(ToggleBlockWidget)) + const Offset(-40, 0),
      );
      await tester.pump();

      final sel = controller.selection;
      expect(sel, isA<CollapsedSelection>());
      expect((sel as CollapsedSelection).point.blockId, toggle.id);
    });

    testWidgets('typing in a toggle summary edits the block delta', (
      tester,
    ) async {
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Title'),
        attributes: const {'body': 'body text'},
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      final ops = EditorEditingOperations(controller);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );

      controller.collapseSelection(toggle.id, 5);
      ops.insertCharacter('!');
      await tester.pump();

      final updated = controller.document.findById(toggle.id)!;
      expect(updated.delta?.plainText, 'Title!');
      // Body survives summary edits.
      expect(updated.attributes['body'], 'body text');
    });

    test('codec round-trips a toggle body as real child blocks', () {
      const source = '''
<details>
<summary>Notes</summary>

First para

- item one
- item two

</details>
''';
      final doc = BlockMarkdownCodec.decode(source);
      final toggle = doc.blocks.single;
      expect(toggle.type, BlockTypes.toggle);
      // Body is real blocks, not just a markdown string.
      expect(toggle.children.length, 3);
      expect(toggle.children.first.type, BlockTypes.paragraph);
      expect(toggle.children[1].type, BlockTypes.bulletList);

      final encoded = BlockMarkdownCodec.encode(doc);
      expect(encoded, contains('<summary>Notes</summary>'));
      expect(encoded, contains('First para'));
      expect(encoded, contains('- item one'));
      final again = BlockMarkdownCodec.decode(encoded);
      expect(again.blocks.single.children.length, 3);
    });

    testWidgets('Enter inside a toggle child creates a sibling child, not a '
        'root block', (tester) async {
      final child = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('inside'),
      );
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Title'),
        children: [child],
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      final ops = EditorEditingOperations(controller);

      controller.collapseSelection(child.id, 6);
      ops.insertNewline();

      // Still one root block; the toggle gained a child.
      expect(controller.document.blocks.length, 1);
      final updated = controller.document.blocks.single;
      expect(updated.type, BlockTypes.toggle);
      expect(updated.children.length, 2);
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, updated.children[1].id);
    });

    testWidgets('expanded toggle renders children as real blocks', (
      tester,
    ) async {
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Title'),
        children: [
          BlockNode(
            type: BlockTypes.paragraph,
            delta: TextDelta.fromPlainText('child text'),
          ),
        ],
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );

      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();

      expect(find.textContaining('child text'), findsWidgets);
      // No nested source TextField: the body is real blocks now.
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('empty toggle offers to add a child block', (tester) async {
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Empty toggle'),
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );

      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('click to add content'));
      await tester.pumpAndSettle();

      final updated = controller.document.blocks.single;
      expect(updated.children.length, 1);
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, updated.children.single.id);
    });

    testWidgets('clicking the toggle open space puts the caret in the body, '
        'not the summary', (tester) async {
      final child = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('body line'),
      );
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Title'),
        children: [child],
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );
      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();

      // Caret starts on the summary, as if the title had been clicked.
      controller.collapseSelection(toggle.id, 0);
      await tester.pump();

      // Tap empty space to the right of the child's text.
      final childRect = tester.getRect(find.textContaining('body line').first);
      await tester.tapAt(Offset(childRect.right + 120, childRect.center.dy));
      await tester.pumpAndSettle();

      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, child.id);
      expect(sel.point.offset, 'body line'.length);
    });

    test(
      'Enter from a toggle summary starts its body, not a second toggle',
      () {
        final toggle = BlockNode(
          type: BlockTypes.toggle,
          delta: TextDelta.fromPlainText('Title'),
        );
        final controller = BlockController(document: BlockDocument([toggle]));
        addTearDown(controller.dispose);
        final ops = EditorEditingOperations(controller);

        controller.collapseSelection(toggle.id, 5);
        ops.insertNewline();

        // One root block still — the toggle gained a body block.
        expect(controller.document.blocks.length, 1);
        final updated = controller.document.blocks.single;
        expect(updated.type, BlockTypes.toggle);
        expect(updated.children.length, 1);
        expect(updated.children.single.type, BlockTypes.paragraph);
        final sel = controller.selection as CollapsedSelection;
        expect(sel.point.blockId, updated.children.single.id);
      },
    );

    test('Enter from a summary with existing body moves into the body', () {
      final child = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('existing'),
      );
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Title'),
        children: [child],
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      final ops = EditorEditingOperations(controller);

      controller.collapseSelection(toggle.id, 5);
      ops.insertNewline();

      expect(controller.document.blocks.length, 1);
      final sel = controller.selection as CollapsedSelection;
      expect(sel.point.blockId, child.id);
      expect(sel.point.offset, 'existing'.length);
    });

    testWidgets('typing in a toggle child repaints the toggle', (tester) async {
      final child = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('abc'),
      );
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Title'),
        children: [child],
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      final ops = EditorEditingOperations(controller);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );
      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();
      expect(find.textContaining('abc'), findsWidgets);

      controller.collapseSelection(child.id, 3);
      ops.insertCharacter('X');
      await tester.pump();
      await tester.pump();

      // Document updated…
      expect(
        controller.document.blocks.single.children.single.delta?.plainText,
        'abcX',
      );
      // …and the toggle repainted: only root blocks have list-item
      // subscriptions, so a nested edit must notify ancestors too.
      expect(find.textContaining('abcX'), findsWidgets);
    });

    testWidgets('caret renders inside a toggle child', (tester) async {
      final child = BlockNode(
        type: BlockTypes.paragraph,
        delta: TextDelta.fromPlainText('inside text'),
      );
      final toggle = BlockNode(
        type: BlockTypes.toggle,
        delta: TextDelta.fromPlainText('Title'),
        children: [child],
      );
      final controller = BlockController(document: BlockDocument([toggle]));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BlockEditorWidget(controller: controller)),
        ),
      );
      await tester.tap(find.byIcon(Icons.arrow_right_rounded));
      await tester.pumpAndSettle();

      // Children render through the editor's chrome, so each child owns a
      // BlockSelectionOverlay + BlockCursor like any root block.
      final overlays = find.descendant(
        of: find.byType(ToggleBlockWidget),
        matching: find.byType(BlockCursor),
      );
      expect(overlays, findsWidgets);

      controller.collapseSelection(child.id, 5);
      await tester.pump();
      await tester.pump();

      // The child's cursor widget must see the caret selection for its block.
      final cursors = tester
          .widgetList<BlockCursor>(overlays)
          .where((c) => c.blockId == child.id)
          .toList();
      expect(cursors, isNotEmpty);
      final sel = cursors.first.selection;
      expect(sel, isA<CollapsedSelection>());
      expect((sel as CollapsedSelection).point.blockId, child.id);
    });

    test('flowchart subgraphs: keywords are not nodes, chains keep hops', () {
      final parsed = debugParseMermaidFlow(
        'flowchart LR\n'
        '  subgraph Input\n'
        '    MD[Markdown]\n'
        '  end\n'
        '  subgraph Engine\n'
        '    Blocks[BlockDocument]\n'
        '    UI[Block widgets]\n'
        '  end\n'
        '  MD --> Blocks --> UI\n',
      );
      expect(parsed, isNotNull);
      final (labels, edgeCount, height) = parsed!;
      // No "subgraph"/"end" boxes; declared nodes all survive.
      expect(labels, ['Markdown', 'BlockDocument', 'Block widgets']);
      // Chained edge contributes BOTH hops (MD→Blocks, Blocks→UI).
      expect(edgeCount, 2);
      expect(height, greaterThanOrEqualTo(158.0));
    });

    test('LR canvas height fits the tallest stacked column', () {
      // Four roots feed one sink: level 0 stacks four 42px nodes + gaps.
      final parsed = debugParseMermaidFlow(
        'flowchart LR\n'
        '  A --> E\n'
        '  B --> E\n'
        '  C --> E\n'
        '  D --> E\n',
      );
      expect(parsed, isNotNull);
      final (_, _, height) = parsed!;
      // 4 nodes × 42 + 3 gaps × 16 + padding — must not be sized by column
      // count (the old formula clipped the bottom node).
      expect(height, greaterThanOrEqualTo(36.0 + 4 * 42.0 + 3 * 16.0));
    });
  });
}
