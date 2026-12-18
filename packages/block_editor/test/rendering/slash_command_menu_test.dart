import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:block_editor/block_editor.dart';

BlockController _ctrl(List<BlockNode> blocks) =>
    BlockController(document: BlockDocument(blocks));

BlockNode _emptyPara(String id) =>
    BlockNode(id: id, type: BlockTypes.paragraph);

BlockNode _para(String id, String text) => BlockNode(
  id: id,
  type: BlockTypes.paragraph,
  delta: TextDelta([TextOp(text)]),
);

final GlobalKey<SlashCommandMenuState> _testSlashMenuKey =
    GlobalKey<SlashCommandMenuState>();

Widget _menuWidget({
  required BlockController ctrl,
  required VoidCallback onDismiss,
  String triggerBlockId = 'a',
  int triggerOffset = 1,
  Set<String>? allowedBlockTypes,
}) {
  final ops = EditorEditingOperations(ctrl);
  final editorKey = GlobalKey();
  final editorFocusNode = FocusNode();
  return MaterialApp(
    home: Scaffold(
      body: Focus(
        autofocus: true,
        focusNode: editorFocusNode,
        // Tests route keys into the menu (mutateDocument: true) without the
        // menu stealing focus — mirrors the live editor contract.
        onKeyEvent: (node, event) {
          final state = _testSlashMenuKey.currentState;
          if (state == null) return KeyEventResult.ignored;
          return state.handleKey(event, mutateDocument: true);
        },
        child: SizedBox(
          key: editorKey,
          width: 600,
          height: 400,
          child: SlashCommandMenu(
            key: _testSlashMenuKey,
            controller: ctrl,
            ops: ops,
            anchorKey: null,
            editorKey: editorKey,
            editorFocusNode: editorFocusNode,
            triggerBlockId: triggerBlockId,
            triggerOffset: triggerOffset,
            onDismiss: onDismiss,
            allowedBlockTypes: allowedBlockTypes,
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('Slash menu choices', () {
    Future<BlockController> show(
      WidgetTester t,
      String text, {
      Set<String>? allowed,
    }) async {
      final ctrl = _ctrl([_para('a', text)]);
      ctrl.collapseSelection('a', text.length);
      await t.pumpWidget(
        _menuWidget(
          ctrl: ctrl,
          triggerOffset: text.indexOf('/') + 1,
          onDismiss: () {},
          allowedBlockTypes: allowed,
        ),
      );
      await t.pumpAndSettle();
      return ctrl;
    }

    testWidgets('common commands are compact with separate syntax hints', (
      t,
    ) async {
      await show(t, '/');
      expect(find.text('Basic blocks'), findsOneWidget);
      expect(find.text('h1, #, large section title'), findsNothing);
      final labels = [
        'Text',
        'To-do',
        'Heading 1',
        'Heading 2',
        'Heading 3',
        'Table',
      ];
      final points = labels.map((s) => t.getCenter(find.text(s))).toList();
      for (var i = 1; i < points.length; i++) {
        expect(points[i].dy - points[i - 1].dy, inInclusiveRange(30, 38));
        expect(
          points[i].dx - t.getSize(find.text(labels[i])).width / 2,
          closeTo(t.getTopLeft(find.text('Text')).dx, 1),
        );
      }
      expect(t.getCenter(find.text('##')).dy, closeTo(points[3].dy, 1));
    });

    testWidgets('todo inserts below prose before offering conversion', (
      t,
    ) async {
      final ctrl = await show(t, 'Keep this /todo');
      expect(find.text('To-do'), findsOneWidget);
      expect(find.text('Turn into To-do'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      final blocks = ctrl.document.blocks;
      expect(blocks.map((b) => b.type), [
        BlockTypes.paragraph,
        BlockTypes.todo,
      ]);
      expect(blocks.first.delta!.plainText, 'Keep this ');
      ctrl.undo();
      expect(ctrl.document.blocks.single.delta!.plainText, 'Keep this /todo');
    });

    testWidgets('a stationary pointer does not undo keyboard scrolling', (
      t,
    ) async {
      await show(t, '/');
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.text('Heading 2')));
      await t.pump();
      Finder selected(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected == true,
        ),
      );
      expect(selected('Heading 2'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pumpAndSettle();
      expect(selected('Delete block'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.keyH);
      await t.sendKeyEvent(LogicalKeyboardKey.digit2);
      await t.pumpAndSettle();
      expect(selected('Heading 2'), findsOneWidget);
      expect(
        t
            .getRect(find.byType(Scrollable))
            .contains(t.getCenter(find.text('Heading 2'))),
        isTrue,
      );
    });

    testWidgets(
      'filtering after a rapid keyboard jump cannot reuse stale row keys',
      (t) async {
        await show(t, '/');
        await t.sendKeyEvent(LogicalKeyboardKey.end);
        await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await t.pumpAndSettle();
        expect(find.text('No results'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets('an explicit conversion keeps the paragraph text', (t) async {
      final ctrl = await show(t, 'Keep this /h2');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(ctrl.document.blocks.single.type, BlockTypes.heading2);
      expect(ctrl.document.blocks.single.delta!.plainText, 'Keep this ');
    });

    testWidgets('End reveals the last row and Home restores the first one', (
      t,
    ) async {
      await show(t, '/');
      final viewport = t.getRect(find.byType(Scrollable));
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pumpAndSettle();
      expect(viewport.contains(t.getCenter(find.text('Delete block'))), isTrue);
      final last = find.ancestor(
        of: find.text('Delete block'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected == true,
        ),
      );
      final popup = t.getRect(find.byType(BlockEditorPopupSurface));
      expect(popup.bottom - t.getBottomLeft(last).dy, inInclusiveRange(4, 8));
      await t.sendKeyEvent(LogicalKeyboardKey.home);
      await t.pumpAndSettle();
      expect(viewport.contains(t.getCenter(find.text('Text'))), isTrue);
    });

    testWidgets('strings containing a short alias do not suggest an action', (
      t,
    ) async {
      await show(t, '/pineapple');
      expect(find.text('No results'), findsOneWidget);
    });

    testWidgets('exact Markdown aliases take priority over shorter prefixes', (
      t,
    ) async {
      final ctrl = await show(t, '/##');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(ctrl.document.blocks.single.type, BlockTypes.heading2);
    });

    testWidgets('constrained hosts filter by todo without syntax or actions', (
      t,
    ) async {
      await show(t, '/todo', allowed: {BlockTypes.todo, BlockTypes.paragraph});
      expect(find.text('To-do'), findsOneWidget);
      expect(find.text('- [ ]'), findsNothing);
      expect(find.textContaining('Turn into'), findsNothing);
    });
  });

  group('SlashCommandMenu — renders', () {
    testWidgets('menu renders with entries from registry', (tester) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);

      await tester.pumpWidget(_menuWidget(ctrl: ctrl, onDismiss: () {}));
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(SlashCommandMenu), findsOneWidget);
    });

    testWidgets('no results text shown when filter yields nothing', (
      tester,
    ) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);

      await tester.pumpWidget(_menuWidget(ctrl: ctrl, onDismiss: () {}));
      await tester.pump(const Duration(milliseconds: 50));

      await tester.sendKeyEvent(LogicalKeyboardKey.keyX, character: 'x');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX, character: 'x');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX, character: 'x');
      await tester.pump();

      expect(find.text('No results'), findsOneWidget);
    });

    testWidgets('allowlist hides youtube, math, and markdown notation', (
      tester,
    ) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);

      await tester.pumpWidget(
        _menuWidget(
          ctrl: ctrl,
          onDismiss: () {},
          allowedBlockTypes: <String>{
            BlockTypes.paragraph,
            BlockTypes.heading1,
            BlockTypes.image,
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Text'), findsOneWidget);
      expect(find.text('Heading 1'), findsOneWidget);
      expect(find.text('YouTube'), findsNothing);
      expect(find.text('Math'), findsNothing);
      expect(find.text('h1, #, large section title'), findsNothing);
    });
  });

  group('SlashCommandMenu — keyboard dismissal', () {
    testWidgets('Escape calls onDismiss', (tester) async {
      var dismissed = false;
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);

      await tester.pumpWidget(
        _menuWidget(ctrl: ctrl, onDismiss: () => dismissed = true),
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(dismissed, isTrue);
    });

    testWidgets('backspace when filter is empty calls onDismiss', (
      tester,
    ) async {
      var dismissed = false;
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);

      await tester.pumpWidget(
        _menuWidget(ctrl: ctrl, onDismiss: () => dismissed = true),
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();

      expect(dismissed, isTrue);
    });
  });

  group('SlashCommandMenu — keyboard navigation', () {
    testWidgets('arrow down moves highlight and Enter selects', (tester) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);
      ctrl.updateDelta('a', TextDelta([const TextOp('/')]));

      await tester.pumpWidget(
        _menuWidget(ctrl: ctrl, onDismiss: () {}, triggerOffset: 1),
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(ctrl.document.blocks.isNotEmpty, isTrue);
    });

    testWidgets('arrow navigation scrolls highlighted entries into view', (
      tester,
    ) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);
      ctrl.updateDelta('a', TextDelta([const TextOp('/')]));

      await tester.pumpWidget(
        _menuWidget(ctrl: ctrl, onDismiss: () {}, triggerOffset: 1),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final scrollableFinder = find.descendant(
        of: find.byType(SlashCommandMenu),
        matching: find.byType(Scrollable),
      );
      final initialScrollable = tester.state<ScrollableState>(
        scrollableFinder.first,
      );
      expect(initialScrollable.position.pixels, 0);

      for (var i = 0; i < 20; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 100));
      }

      final movedScrollable = tester.state<ScrollableState>(
        scrollableFinder.first,
      );
      expect(movedScrollable.position.pixels, greaterThan(0));
    });
  });

  group('SlashCommandMenu — tap to select', () {
    testWidgets('tapping an entry calls onDismiss', (tester) async {
      var dismissed = false;
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);
      ctrl.updateDelta('a', TextDelta([const TextOp('/')]));

      await tester.pumpWidget(
        _menuWidget(
          ctrl: ctrl,
          onDismiss: () => dismissed = true,
          triggerOffset: 1,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Prefer a visible insert entry (ListView is lazy; Actions group is last).
      final heading = find.text('Heading 1');
      await tester.ensureVisible(heading);
      await tester.pumpAndSettle();
      await tester.tap(heading);
      await tester.pump();
      expect(dismissed, isTrue);
    });

    testWidgets('table command creates an editable default table', (
      tester,
    ) async {
      var dismissed = false;
      final ctrl = _ctrl([_para('a', '/')]);
      ctrl.collapseSelection('a', 1);

      await tester.pumpWidget(
        _menuWidget(
          ctrl: ctrl,
          onDismiss: () => dismissed = true,
          triggerOffset: 1,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      for (final character in ['t', 'a', 'b', 'l', 'e']) {
        await tester.sendKeyEvent(
          LogicalKeyboardKey.keyT,
          character: character,
        );
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      final table = ctrl.document.findById('a')!;
      expect(dismissed, isTrue);
      expect(table.type, BlockTypes.table);
      expect(table.attributes['headers'], ['Column 1', 'Column 2']);
      expect(table.attributes['rows'], [
        ['', ''],
        ['', ''],
      ]);
    });
  });

  group('SlashCommandMenu — block transformation unit tests', () {
    test('transforms empty block to target type', () {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);

      final ops = EditorEditingOperations(ctrl);
      ops.insertCharacter('/');

      final node = ctrl.document.findById('a')!;
      final slashPos = 0;
      final trimmed = (node.delta ?? TextDelta.empty()).slice(0, slashPos);
      ctrl.updateDelta('a', trimmed);

      final updated = ctrl.document.findById('a')!;
      final isEmpty = updated.delta == null || updated.delta!.plainText.isEmpty;
      expect(isEmpty, isTrue);

      ctrl.transformType('a', BlockTypes.heading1);
      ctrl.collapseSelection('a', 0);

      expect(ctrl.document.findById('a')!.type, BlockTypes.heading1);
    });

    test('inserts new block below when current block has content', () {
      final ctrl = _ctrl([_para('a', 'some text ')]);
      ctrl.collapseSelection('a', 10);

      final ops = EditorEditingOperations(ctrl);
      ops.insertCharacter('/');

      final blocks = ctrl.document.blocks;
      final index = blocks.indexWhere((b) => b.id == 'a');
      final newNode = BlockNode(type: BlockTypes.heading2);
      ctrl.insertAt(index + 1, newNode);
      ctrl.collapseSelection(newNode.id, 0);

      expect(ctrl.document.blocks.length, 2);
      expect(ctrl.document.blocks[1].type, BlockTypes.heading2);
    });

    test('filter reduces visible entries', () {
      final ctrl = _ctrl([_emptyPara('a')]);
      final ops = EditorEditingOperations(ctrl);
      final editorKey = GlobalKey();
      final editorFocusNode = FocusNode();

      final menu = _SlashMenuEntryCounter(
        controller: ctrl,
        ops: ops,
        editorKey: editorKey,
        editorFocusNode: editorFocusNode,
      );

      final allCount = menu.allEntries.length;
      menu.applyFilter('heading');
      final filteredCount = menu.filteredEntries.length;

      expect(filteredCount, lessThan(allCount));
      expect(filteredCount, greaterThan(0));
    });

    test('filter matches command descriptions for Markdown aliases', () {
      final ctrl = _ctrl([_emptyPara('a')]);
      final ops = EditorEditingOperations(ctrl);
      final editorKey = GlobalKey();
      final editorFocusNode = FocusNode();

      final menu = _SlashMenuEntryCounter(
        controller: ctrl,
        ops: ops,
        editorKey: editorKey,
        editorFocusNode: editorFocusNode,
      );

      menu.applyFilter('h1');

      expect(
        menu.filteredEntries.map((entry) => entry.blockType),
        contains(BlockTypes.heading1),
      );
    });

    test('registered commands include Mermaid and math blocks', () {
      final ctrl = _ctrl([_emptyPara('a')]);
      final ops = EditorEditingOperations(ctrl);
      final editorKey = GlobalKey();
      final editorFocusNode = FocusNode();

      final menu = _SlashMenuEntryCounter(
        controller: ctrl,
        ops: ops,
        editorKey: editorKey,
        editorFocusNode: editorFocusNode,
      );

      expect(
        menu.allEntries.map((entry) => entry.blockType),
        containsAll([BlockTypes.math, BlockTypes.mermaid]),
      );
    });
  });

  group('SlashCommandMenu — Spec 081 actions', () {
    testWidgets('empty filter hides turn-into flood', (tester) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);
      ctrl.updateDelta('a', TextDelta([const TextOp('/')]));

      await tester.pumpWidget(
        _menuWidget(ctrl: ctrl, onDismiss: () {}, triggerOffset: 1),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Turn-into flood stays out of the default list (type "h2"/"turn" later).
      expect(find.textContaining('Turn into'), findsNothing);
      // Insert types still surface (short Notion-style default list).
      expect(find.text('Code'), findsWidgets);
      expect(find.text('Heading 1'), findsWidgets);
    });

    testWidgets('filter h2 surfaces Turn into Heading 2', (tester) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);
      ctrl.updateDelta('a', TextDelta([const TextOp('/')]));

      await tester.pumpWidget(
        _menuWidget(ctrl: ctrl, onDismiss: () {}, triggerOffset: 1),
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();

      expect(find.text('Turn into Heading 2'), findsOneWidget);
    });

    testWidgets('filter del shows Delete block action', (tester) async {
      final ctrl = _ctrl([_emptyPara('a')]);
      ctrl.collapseSelection('a', 0);
      ctrl.updateDelta('a', TextDelta([const TextOp('/')]));

      await tester.pumpWidget(
        _menuWidget(ctrl: ctrl, onDismiss: () {}, triggerOffset: 1),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Type filter through menu keyboard path: send characters.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();

      expect(find.text('Delete block'), findsWidgets);
    });

    test('delete action removes the focused block via ops', () {
      final ctrl = _ctrl([_para('a', 'keep'), _para('b', 'gone')]);
      final ops = EditorEditingOperations(ctrl);
      ctrl.collapseSelection('b', 0);
      expect(ops.deleteFocusedOrSelectedBlocks(), isTrue);
      expect(ctrl.document.blocks.map((b) => b.id), ['a']);
    });
  });

  group('SlashCommandMenu — trigger condition logic', () {
    test('slash at offset 1 is a valid trigger', () {
      expect(_isValidTrigger('/', 1), isTrue);
    });

    test('slash after space is a valid trigger', () {
      expect(_isValidTrigger('hello /', 7), isTrue);
    });

    test('slash mid-word is not a valid trigger', () {
      expect(_isValidTrigger('hel/', 4), isFalse);
    });

    test('slash at offset 0 is not a valid trigger', () {
      expect(_isValidTrigger('', 0), isFalse);
    });
  });
}

bool _isValidTrigger(String text, int offset) {
  if (offset == 1) return true;
  if (offset >= 2 && text.length >= 2 && text[offset - 2] == ' ') return true;
  return false;
}

class _SlashMenuEntryCounter {
  _SlashMenuEntryCounter({
    required this.controller,
    required this.ops,
    required this.editorKey,
    required this.editorFocusNode,
  }) {
    _all = _build();
    _filtered = List.of(_all);
  }

  final BlockController controller;
  final EditorEditingOperations ops;
  final GlobalKey editorKey;
  final FocusNode editorFocusNode;

  late List<_TestEntry> _all;
  late List<_TestEntry> _filtered;

  List<_TestEntry> get allEntries => _all;
  List<_TestEntry> get filteredEntries => _filtered;

  List<_TestEntry> _build() {
    final entries = <_TestEntry>[];
    final seen = <String>{};
    for (final plugin in BlockRegistry.instance.plugins) {
      final config = plugin.slashCommandItem();
      if (config == null || config.trigger != '/') continue;
      if (seen.contains(plugin.blockType)) continue;
      seen.add(plugin.blockType);
      entries.add(
        _TestEntry(
          blockType: plugin.blockType,
          label: config.label,
          description: config.description,
        ),
      );
    }
    return entries;
  }

  void applyFilter(String query) {
    final lower = query.toLowerCase();
    _filtered = _all.where((e) {
      return e.label.toLowerCase().contains(lower) ||
          (e.description?.toLowerCase().contains(lower) ?? false);
    }).toList();
  }
}

class _TestEntry {
  const _TestEntry({
    required this.blockType,
    required this.label,
    this.description,
  });
  final String blockType;
  final String label;
  final String? description;
}
