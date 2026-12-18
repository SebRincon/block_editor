import 'package:block_editor/block_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

BlockNode _table({
  required List<String> headers,
  required List<List<String>> rows,
  List<String>? alignments,
}) {
  return BlockNode(
    type: BlockTypes.table,
    attributes: {'headers': headers, 'rows': rows, 'alignments': ?alignments},
  );
}

void main() {
  group('Live table reorder', () {
    final events = <BlockEvent>[];
    const preview = ValueKey('table-drag-preview');
    const slot = ValueKey('table-drag-slot');
    Finder field(String text) => find.widgetWithText(TextField, text);
    Future<TestGesture> grab(WidgetTester t, String axis) async {
      events.clear();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TableWidget(
              blockId: 'sizes',
              headers: const ['A', 'B', 'C'],
              rows: const [
                ['a0', 'b0', 'c0'],
                ['a1', 'b1', 'c1'],
                ['a2', 'b2', 'c2'],
              ],
              alignments: const ['left', 'right', 'center'],
              attributes: const {
                'tableColumnWidths': {'0': 115.0, '1': 200.0, '2': 110.0},
                'tableRowHeights': {'0': 54.0, '1': 100.0, '2': 48.0},
              },
              onEvent: events.add,
            ),
          ),
        ),
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(field('a0')));
      await t.pumpAndSettle();
      final grip = t.getCenter(find.byTooltip('Drag to reorder $axis'));
      await mouse.moveTo(grip);
      await t.pump();
      await mouse.down(grip);
      return mouse;
    }

    testWidgets(
      'rows track the pointer, cross a tall neighbor and commit once',
      (t) async {
        final mouse = await grab(t, 'row');
        final grid = t.getRect(find.byType(Table));
        final first = t.getTopLeft(field('a0'));
        await mouse.moveBy(const Offset(0, 34));
        await t.pump();
        expect(find.byKey(preview), findsOneWidget);
        expect(t.getTopLeft(field('a0')), first);
        final floating = t.getRect(find.byKey(preview));
        expect(floating.width, grid.width);
        expect(floating.height, 54);
        await mouse.moveBy(const Offset(-40, 35));
        await t.pump();
        expect(t.getRect(find.byKey(preview)).top, floating.top + 35);
        expect(t.getRect(find.byKey(slot)).top, floating.top - 34 + 100);
        expect(t.getTopLeft(field('a1')), first);
        expect(t.getRect(find.byType(Table)), grid);
        expect(events.whereType<TableRowMovedEvent>(), isEmpty);
        await mouse.up();
        await t.pumpAndSettle();
        expect(find.byKey(preview), findsNothing);
        final move = events.whereType<TableRowMovedEvent>().single;
        expect([move.fromIndex, move.toIndex], [0, 1]);
        expect(t.getTopLeft(field('a1')), first);
      },
    );

    testWidgets('column preview uses actual widths and moves every row', (
      t,
    ) async {
      final mouse = await grab(t, 'column');
      final grid = t.getRect(find.byType(Table));
      await mouse.moveBy(const Offset(80, 0));
      await t.pump();
      expect(t.getSize(find.byKey(preview)), Size(115, grid.height));
      expect(t.getRect(find.byKey(slot)).left, grid.left);
      await mouse.moveBy(const Offset(60, 16));
      await t.pump();
      expect(t.getRect(find.byKey(slot)).left, grid.left + 200);
      expect(t.getCenter(field('B')).dx, lessThan(t.getCenter(field('A')).dx));
      expect(
        t.getCenter(field('b2')).dx,
        lessThan(t.getCenter(field('a2')).dx),
      );
      await mouse.moveBy(const Offset(200, 0));
      await t.pump();
      expect(t.getRect(find.byKey(slot)).right, grid.right);
      expect(events.whereType<TableColumnMovedEvent>(), isEmpty);
      await mouse.up();
      await t.pumpAndSettle();
      expect(find.byKey(slot), findsNothing);
      final move = events.whereType<TableColumnMovedEvent>().single;
      expect([move.fromIndex, move.toIndex], [0, 2]);
      expect(
        t.getCenter(field('a2')).dx,
        greaterThan(t.getCenter(field('c2')).dx),
      );
    });

    for (final axis in ['row', 'column']) {
      testWidgets(
        'real controller moves $axis sizes with content and undoes once',
        (t) async {
          final controller = BlockController(
            document: BlockDocument([
              BlockNode(
                type: BlockTypes.table,
                attributes: {
                  'headers': ['A', 'B', 'C'],
                  'rows': [
                    ['a0', 'b0', 'c0'],
                    ['a1', 'b1', 'c1'],
                    ['a2', 'b2', 'c2'],
                  ],
                  'alignments': ['left', 'right', 'center'],
                  'tableRowHeights': {'0': 48.0, '2': 72.0},
                  'tableColumnWidths': {'0': 115.0, '2': 180.0},
                },
              ),
            ]),
          );
          addTearDown(controller.dispose);
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(body: BlockEditorWidget(controller: controller)),
            ),
          );
          await t.pumpAndSettle();
          final original = BlockMarkdownCodec.encode(controller.document);
          final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer();
          addTearDown(mouse.removePointer);
          await mouse.moveTo(t.getCenter(field('c2')));
          await t.pumpAndSettle();
          final grip = t.getCenter(find.byTooltip('Drag to reorder $axis'));
          await mouse.moveTo(grip);
          await mouse.down(grip);
          final row = axis == 'row';
          await mouse.moveBy(
            row ? const Offset(0, -210) : const Offset(-450, 0),
          );
          await t.pump();
          await t.pump();
          expect(find.byKey(preview), findsOneWidget);
          expect(BlockMarkdownCodec.encode(controller.document), original);
          await mouse.up();
          await t.pumpAndSettle();
          final attrs = controller.document.blocks.single.attributes;
          if (row) {
            expect(attrs['tableRowHeights'], {'0': 72.0, '1': 48.0});
            expect((attrs['rows'] as List).first, ['a2', 'b2', 'c2']);
            expect(attrs['headers'], ['A', 'B', 'C']);
          } else {
            expect(attrs['tableColumnWidths'], {'0': 180.0, '1': 115.0});
            expect(attrs['headers'], ['C', 'A', 'B']);
            expect(attrs['alignments'], ['center', 'left', 'right']);
            expect((attrs['rows'] as List).last, ['c2', 'a2', 'b2']);
          }
          controller.undo();
          await t.pumpAndSettle();
          expect(BlockMarkdownCodec.encode(controller.document), original);
        },
      );
    }

    for (final finish in ['cancel', 'escape', 'return']) {
      testWidgets(
        '$finish restores the original order without a document edit',
        (t) async {
          final mouse = await grab(t, 'row');
          final first = t.getTopLeft(field('a0'));
          await mouse.moveBy(const Offset(0, 95));
          await t.pump();
          expect(t.getTopLeft(field('a1')), first);
          if (finish == 'cancel') {
            await mouse.cancel();
          } else {
            if (finish == 'escape') {
              await t.sendKeyEvent(LogicalKeyboardKey.escape);
              await t.pump();
              expect(find.byKey(preview), findsNothing);
            } else {
              await mouse.moveBy(const Offset(0, -95));
              await t.pump();
            }
            await mouse.up();
          }
          await t.pumpAndSettle();
          expect(find.byKey(slot), findsNothing);
          expect(t.getTopLeft(field('a0')), first);
          expect(events.whereType<TableRowMovedEvent>(), isEmpty);
        },
      );
    }
  });

  group('Table reorder (Spec 081 Wave C)', () {
    testWidgets('row move updates encode order and is undoable', (
      tester,
    ) async {
      final controller = BlockController(
        document: BlockDocument([
          _table(
            headers: const ['H1', 'H2'],
            rows: const [
              ['r0c0', 'r0c1'],
              ['r1c0', 'r1c1'],
              ['r2c0', 'r2c1'],
            ],
          ),
        ]),
      );
      final tableId = controller.document.blocks.single.id;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TableWidget(
              blockId: tableId,
              headers: const ['H1', 'H2'],
              rows: const [
                ['r0c0', 'r0c1'],
                ['r1c0', 'r1c1'],
                ['r2c0', 'r2c1'],
              ],
              alignments: const ['', ''],
              onEvent: (event) {
                if (event is! TableRowMovedEvent) return;
                final node = controller.document.findById(event.blockId)!;
                final headers = List<String>.from(
                  node.attributes['headers'] as List,
                );
                final rows = (node.attributes['rows'] as List)
                    .map((r) => List<String>.from(r as List))
                    .toList();
                final row = rows.removeAt(event.fromIndex);
                rows.insert(event.toIndex, row);
                controller.updateAttributes(event.blockId, {
                  'headers': headers,
                  'rows': rows,
                });
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextField, 'r0c0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      // Drag the row grip past the next row's midpoint.
      final grip = find.byTooltip('Drag to reorder row');
      expect(grip, findsOneWidget);
      await tester.drag(grip, const Offset(0, 40));
      await tester.pumpAndSettle();

      final rows =
          (controller.document.blocks.single.attributes['rows'] as List)
              .map((r) => (r as List).map((c) => '$c').toList())
              .toList();
      expect(rows[0][0], 'r1c0');
      expect(rows[1][0], 'r0c0');

      final md = BlockMarkdownCodec.encode(controller.document);
      final lines = md.trim().split('\n');
      expect(lines[2], contains('r1c0'));
      expect(lines[3], contains('r0c0'));

      controller.undo();
      final undone =
          (controller.document.blocks.single.attributes['rows'] as List)
              .map((r) => (r as List).map((c) => '$c').toList())
              .toList();
      expect(undone[0][0], 'r0c0');

      controller.dispose();
    });

    testWidgets('column move permutes headers, cells, and alignments', (
      tester,
    ) async {
      final controller = BlockController(
        document: BlockDocument([
          _table(
            headers: const ['A', 'B', 'C'],
            rows: const [
              ['a0', 'b0', 'c0'],
              ['a1', 'b1', 'c1'],
            ],
            alignments: const ['left', 'center', 'right'],
          ),
        ]),
      );
      final tableId = controller.document.blocks.single.id;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TableWidget(
              blockId: tableId,
              headers: const ['A', 'B', 'C'],
              rows: const [
                ['a0', 'b0', 'c0'],
                ['a1', 'b1', 'c1'],
              ],
              alignments: const ['left', 'center', 'right'],
              onEvent: (event) {
                if (event is! TableColumnMovedEvent) return;
                final node = controller.document.findById(event.blockId)!;
                final headers = List<String>.from(
                  node.attributes['headers'] as List,
                );
                final rows = (node.attributes['rows'] as List)
                    .map((r) => List<String>.from(r as List))
                    .toList();
                final alignments = List<String>.from(
                  node.attributes['alignments'] as List,
                );
                final from = event.fromIndex;
                final to = event.toIndex;
                final h = headers.removeAt(from);
                headers.insert(to, h);
                for (final row in rows) {
                  final c = row.removeAt(from);
                  row.insert(to, c);
                }
                final a = alignments.removeAt(from);
                alignments.insert(to, a);
                controller.updateAttributes(event.blockId, {
                  'headers': headers,
                  'rows': rows,
                  'alignments': alignments,
                });
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextField, 'b0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      final moveLeft = find.byTooltip('Move column left');
      expect(moveLeft, findsOneWidget);
      await tester.tap(moveLeft);
      await tester.pumpAndSettle();

      final node = controller.document.blocks.single;
      expect(node.attributes['headers'], ['B', 'A', 'C']);
      expect((node.attributes['rows'] as List).first, ['b0', 'a0', 'c0']);
      expect(node.attributes['alignments'], ['center', 'left', 'right']);

      final md = BlockMarkdownCodec.encode(controller.document);
      expect(md, contains('| B | A | C |'));

      controller.dispose();
    });

    test('TableRowMovedEvent / TableColumnMovedEvent carry indices', () {
      const row = TableRowMovedEvent(blockId: 't', fromIndex: 2, toIndex: 0);
      expect(row.fromIndex, 2);
      expect(row.toIndex, 0);
      const col = TableColumnMovedEvent(blockId: 't', fromIndex: 1, toIndex: 2);
      expect(col.fromIndex, 1);
      expect(col.toIndex, 2);
    });
  });
}
