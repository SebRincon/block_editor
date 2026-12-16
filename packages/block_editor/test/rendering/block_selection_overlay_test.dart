import 'package:block_editor/src/rendering/block_selection_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  return MediaQuery(
    data: const MediaQueryData(),
    child: Directionality(textDirection: TextDirection.ltr, child: child),
  );
}

Finder findHighlightPaint() {
  return find.byWidgetPredicate((widget) {
    if (widget is! CustomPaint) return false;
    return widget.painter is SelectionHighlightPainter ||
        widget.foregroundPainter is SelectionHighlightPainter;
  });
}

SelectionHighlightPainter highlightPainterOf(WidgetTester tester) {
  final customPaint = tester.widget<CustomPaint>(findHighlightPaint());
  return (customPaint.painter ?? customPaint.foregroundPainter)!
      as SelectionHighlightPainter;
}

void main() {
  group('BlockSelectionOverlay — coverage', () {
    testWidgets('keeps a stable paint layer when isCovered is false', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(
            isCovered: false,
            child: Text('block content'),
          ),
        ),
      );
      expect(findHighlightPaint(), findsOneWidget);
      expect(highlightPainterOf(tester).isCovered, isFalse);
      expect(find.text('block content'), findsOneWidget);
    });

    testWidgets('wraps child in CustomPaint when isCovered is true', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(
            isCovered: true,
            child: Text('block content'),
          ),
        ),
      );
      expect(findHighlightPaint(), findsOneWidget);
      expect(highlightPainterOf(tester).isCovered, isTrue);
      expect(find.text('block content'), findsOneWidget);
    });
  });

  group('BlockSelectionOverlay — highlight color', () {
    testWidgets('uses default highlight color when none supplied', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(isCovered: true, child: Text('content')),
        ),
      );
      final painter = highlightPainterOf(tester);
      expect(painter.color, const Color(0x383B82F6));
      expect(painter.isCovered, isTrue);
    });

    testWidgets('paints behind content by default (prose-readable)', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(isCovered: true, child: Text('content')),
        ),
      );
      final paint = tester.widget<CustomPaint>(findHighlightPaint());
      expect(paint.painter, isA<SelectionHighlightPainter>());
      expect(paint.foregroundPainter, isNull);
    });

    testWidgets('paints over content when paintOverContent is true', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(
            isCovered: true,
            paintOverContent: true,
            child: Text('content'),
          ),
        ),
      );
      final paint = tester.widget<CustomPaint>(findHighlightPaint());
      expect(paint.foregroundPainter, isA<SelectionHighlightPainter>());
      expect(paint.painter, isNull);
    });

    testWidgets('uses supplied highlight color', (tester) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(
            isCovered: true,
            highlightColor: Color(0x44FF0000),
            child: Text('content'),
          ),
        ),
      );
      final painter = highlightPainterOf(tester);
      expect(painter.color, const Color(0x44FF0000));
      expect(painter.isCovered, isTrue);
    });
  });

  group('BlockSelectionOverlay — layout stability', () {
    testWidgets('does not change child size when coverage toggles', (
      tester,
    ) async {
      const key = ValueKey<String>('stable-child');

      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(
            isCovered: false,
            child: SizedBox(key: key, width: 180, height: 48),
          ),
        ),
      );
      final sizeBefore = tester.getSize(find.byKey(key));

      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(
            isCovered: true,
            child: SizedBox(key: key, width: 180, height: 48),
          ),
        ),
      );
      final sizeAfter = tester.getSize(find.byKey(key));

      expect(sizeAfter, sizeBefore);
    });
  });

  group('BlockSelectionOverlay — child is always rendered', () {
    testWidgets('child renders when covered', (tester) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(isCovered: true, child: Text('visible')),
        ),
      );
      expect(find.text('visible'), findsOneWidget);
    });

    testWidgets('child renders when not covered', (tester) async {
      await tester.pumpWidget(
        wrap(
          const BlockSelectionOverlay(isCovered: false, child: Text('visible')),
        ),
      );
      expect(find.text('visible'), findsOneWidget);
    });
  });

  group('SelectionHighlightPainter — shouldRepaint', () {
    test('returns false when color is unchanged', () {
      const painter = SelectionHighlightPainter(
        color: Color(0x443399FF),
        isCovered: true,
      );
      expect(
        painter.shouldRepaint(
          const SelectionHighlightPainter(
            color: Color(0x443399FF),
            isCovered: true,
          ),
        ),
        isFalse,
      );
    });

    test('returns true when color changes', () {
      const painter = SelectionHighlightPainter(
        color: Color(0x443399FF),
        isCovered: true,
      );
      expect(
        painter.shouldRepaint(
          const SelectionHighlightPainter(
            color: Color(0x44FF0000),
            isCovered: true,
          ),
        ),
        isTrue,
      );
    });

    test('returns true when coverage changes', () {
      const painter = SelectionHighlightPainter(
        color: Color(0x443399FF),
        isCovered: true,
      );
      expect(
        painter.shouldRepaint(
          const SelectionHighlightPainter(
            color: Color(0x443399FF),
            isCovered: false,
          ),
        ),
        isTrue,
      );
    });
  });
}
