import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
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

      // Drag the row grip downward one step (~28px).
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
