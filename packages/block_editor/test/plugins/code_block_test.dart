import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:block_editor/block_editor.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shadcn;

Widget wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Directionality(textDirection: TextDirection.ltr, child: child),
    ),
  );
}

BlockNode codeNode({String code = 'print("hello")', String language = 'dart'}) {
  return BlockNode(
    type: BlockTypes.code,
    attributes: {'code': code, 'language': language},
  );
}

Iterable<TextSpan> flattenTextSpan(TextSpan span) sync* {
  yield span;
  for (final child in span.children ?? const <InlineSpan>[]) {
    if (child is TextSpan) yield* flattenTextSpan(child);
  }
}

void main() {
  group('document mono under shadcn Theme', () {
    testWidgets('defaults use GeistMono from Typography.geist', (tester) async {
      late MarkdownDocumentThemeData markdownTheme;
      late BlockEditorThemeData editorTheme;
      await tester.pumpWidget(
        shadcn.ShadcnApp(
          theme: const shadcn.ThemeData(typography: shadcn.Typography.geist()),
          home: Builder(
            builder: (context) {
              editorTheme = BlockEditorThemeData.fromContext(context);
              markdownTheme = MarkdownDocumentThemeData.defaults(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(editorTheme.monoStyle.fontFamily, contains('Geist'));
      expect(markdownTheme.inlineCodeStyle.fontFamily, contains('Geist'));
      final metrics = resolveCodeFenceMetrics(
        editorTheme: editorTheme,
        markdownTheme: markdownTheme,
      );
      expect(metrics.baseStyle.fontFamily, contains('Geist'));
      expect(metrics.baseStyle.fontFamily, isNot('Cascadia Mono'));
      expect(metrics.baseStyle.fontFamily, isNot('JetBrainsMono'));
    });
  });

  group('resolveCodeFenceMetrics', () {
    test('line numbers share base height and generic mono family', () {
      const editor = BlockEditorThemeData(
        background: Color(0xFF000000),
        foreground: Color(0xFFFFFFFF),
        muted: Color(0xFF111111),
        mutedForeground: Color(0xFF888888),
        border: Color(0xFF333333),
        popover: Color(0xFF000000),
        popoverForeground: Color(0xFFFFFFFF),
        primary: Color(0xFF3B82F6),
        primaryForeground: Color(0xFFFFFFFF),
        accent: Color(0xFF222222),
        accentForeground: Color(0xFFFFFFFF),
        destructive: Color(0xFFEF4444),
        ring: Color(0xFF3B82F6),
        selection: Color(0x663B82F6),
        cursor: Color(0xFF3B82F6),
        inlineCodeBackground: Color(0xFF111111),
        variable: Color(0xFF3B82F6),
        tag: Color(0xFF3B82F6),
        radiusXs: 2,
        radiusSm: 4,
        radiusMd: 8,
        radiusLg: 12,
        paragraphStyle: TextStyle(fontSize: 16),
        heading1Style: TextStyle(fontSize: 32),
        heading2Style: TextStyle(fontSize: 26),
        heading3Style: TextStyle(fontSize: 22),
        smallStyle: TextStyle(fontSize: 14),
        xSmallStyle: TextStyle(fontSize: 12),
        inlineCodeStyle: TextStyle(fontFamily: 'monospace', fontSize: 14),
        monoStyle: TextStyle(
          fontFamily: 'monospace',
          fontSize: 13,
          height: 1.45,
        ),
        mutedStyle: TextStyle(fontSize: 14),
      );
      // Minimal markdown theme via a MaterialApp tree is heavy; build metrics
      // with a synthetic markdown theme through defaults would need context.
      // Exercise the pure resolver with host style instead.
      final metrics = resolveCodeFenceMetrics(
        editorTheme: editor,
        markdownTheme: const MarkdownDocumentThemeData(
          maxContentWidth: 800,
          pagePadding: EdgeInsets.zero,
          blockSpacingScale: 1,
          surfacePaddingScale: 1,
          paragraphStyle: TextStyle(fontSize: 16),
          heading1Style: TextStyle(fontSize: 32),
          heading2Style: TextStyle(fontSize: 26),
          heading3Style: TextStyle(fontSize: 22),
          heading4Style: TextStyle(fontSize: 18),
          heading5Style: TextStyle(fontSize: 16),
          heading6Style: TextStyle(fontSize: 14),
          listMarkerStyle: TextStyle(fontSize: 16),
          listIndentWidth: 28,
          listMarkerWidth: 28,
          bulletListMarkerVerticalOffset: 0,
          numberedListMarkerVerticalOffset: 0,
          todoMarkerVerticalOffset: 0,
          quoteStyle: TextStyle(fontSize: 16),
          quoteBorder: Color(0xFF333333),
          inlineCodeStyle: TextStyle(fontFamily: 'GeistMono'),
          inlineCodeBackground: Color(0xFF111111),
          inlineCodeForeground: Color(0xFFFFFFFF),
          linkColor: Color(0xFF3B82F6),
          wikiLinkColor: Color(0xFF3B82F6),
          wikiLinkBackground: Color(0x223B82F6),
          embedBackground: Color(0x223B82F6),
          highlightBackground: Color(0x22F59E0B),
          highlightForeground: Color(0xFFFFFFFF),
          footnoteColor: Color(0xFF888888),
          footnoteBackground: Color(0xFF111111),
          tableBorder: Color(0xFF333333),
          tableHeaderBackground: Color(0xFF111111),
          tableCellStyle: TextStyle(fontSize: 14),
          tableHeaderStyle: TextStyle(fontSize: 13),
          tableActiveCellBackground: Color(0xFF111111),
          tableHoverCellBackground: Color(0xFF151515),
          tableBandBackground: Color(0xFF121212),
          tableFocusRing: Color(0x883B82F6),
          codeBlockBackground: Color(0xFF111111),
          codeBlockBorder: Color(0xFF333333),
          codeBlockForeground: Color(0xFFFFFFFF),
          codeBlockMutedForeground: Color(0xFF888888),
          calloutTextStyle: TextStyle(fontSize: 15),
          calloutTitleStyle: TextStyle(fontSize: 14),
          infoCallout: MarkdownCalloutTone(
            accent: Color(0xFF3B82F6),
            background: Color(0xFF111111),
            border: Color(0xFF3B82F6),
            iconBackground: Color(0x223B82F6),
          ),
          warningCallout: MarkdownCalloutTone(
            accent: Color(0xFFF59E0B),
            background: Color(0xFF111111),
            border: Color(0xFFF59E0B),
            iconBackground: Color(0x22F59E0B),
          ),
          errorCallout: MarkdownCalloutTone(
            accent: Color(0xFFEF4444),
            background: Color(0xFF111111),
            border: Color(0xFFEF4444),
            iconBackground: Color(0x22EF4444),
          ),
          successCallout: MarkdownCalloutTone(
            accent: Color(0xFF16A34A),
            background: Color(0xFF111111),
            border: Color(0xFF16A34A),
            iconBackground: Color(0x2216A34A),
          ),
          neutralCallout: MarkdownCalloutTone(
            accent: Color(0xFF888888),
            background: Color(0xFF111111),
            border: Color(0xFF888888),
            iconBackground: Color(0x22888888),
          ),
        ),
      );
      expect(metrics.baseStyle.fontFamily, 'monospace');
      // Document Mono Ladder (14.5), not body 16 and not IDE source 13.
      expect(metrics.baseStyle.fontSize, 14.5);
      expect(metrics.baseStyle.height, 1.50);
      expect(metrics.lineNumberStyle.height, metrics.baseStyle.height);
      expect(metrics.lineNumberStyle.fontSize, metrics.baseStyle.fontSize);
      expect(metrics.baseStyle.fontFamily, isNot('Cascadia Mono'));
      expect(metrics.baseStyle.fontFamily, isNot('JetBrainsMono'));
      expect(metrics.baseStyle.fontFamilyFallback, isNot(contains('Cascadia')));
      expect(
        metrics.baseStyle.fontFamilyFallback,
        isNot(contains('JetBrains Mono')),
      );
    });

    test('host mono size is ignored in favor of Document Mono Ladder', () {
      const editor = BlockEditorThemeData(
        background: Color(0xFF000000),
        foreground: Color(0xFFFFFFFF),
        muted: Color(0xFF111111),
        mutedForeground: Color(0xFF888888),
        border: Color(0xFF333333),
        popover: Color(0xFF000000),
        popoverForeground: Color(0xFFFFFFFF),
        primary: Color(0xFF3B82F6),
        primaryForeground: Color(0xFFFFFFFF),
        accent: Color(0xFF222222),
        accentForeground: Color(0xFFFFFFFF),
        destructive: Color(0xFFEF4444),
        ring: Color(0xFF3B82F6),
        selection: Color(0x663B82F6),
        cursor: Color(0xFF3B82F6),
        inlineCodeBackground: Color(0xFF111111),
        variable: Color(0xFF3B82F6),
        tag: Color(0xFF3B82F6),
        radiusXs: 2,
        radiusSm: 4,
        radiusMd: 8,
        radiusLg: 12,
        paragraphStyle: TextStyle(fontSize: 16),
        heading1Style: TextStyle(fontSize: 32),
        heading2Style: TextStyle(fontSize: 26),
        heading3Style: TextStyle(fontSize: 22),
        smallStyle: TextStyle(fontSize: 14),
        xSmallStyle: TextStyle(fontSize: 12),
        inlineCodeStyle: TextStyle(fontFamily: 'monospace', fontSize: 14),
        monoStyle: TextStyle(
          fontFamily: 'monospace',
          fontSize: 13,
          height: 1.45,
        ),
        mutedStyle: TextStyle(fontSize: 14),
      );
      final metrics = resolveCodeFenceMetrics(
        editorTheme: editor,
        markdownTheme: const MarkdownDocumentThemeData(
          maxContentWidth: 800,
          pagePadding: EdgeInsets.zero,
          blockSpacingScale: 1,
          surfacePaddingScale: 1,
          paragraphStyle: TextStyle(fontSize: 16, height: 1.58),
          heading1Style: TextStyle(fontSize: 32),
          heading2Style: TextStyle(fontSize: 26),
          heading3Style: TextStyle(fontSize: 22),
          heading4Style: TextStyle(fontSize: 18),
          heading5Style: TextStyle(fontSize: 16),
          heading6Style: TextStyle(fontSize: 14),
          listMarkerStyle: TextStyle(fontSize: 16),
          listIndentWidth: 28,
          listMarkerWidth: 28,
          bulletListMarkerVerticalOffset: 0,
          numberedListMarkerVerticalOffset: 0,
          todoMarkerVerticalOffset: 0,
          quoteStyle: TextStyle(fontSize: 16),
          quoteBorder: Color(0xFF333333),
          inlineCodeStyle: TextStyle(fontFamily: 'GeistMono'),
          inlineCodeBackground: Color(0xFF111111),
          inlineCodeForeground: Color(0xFFFFFFFF),
          linkColor: Color(0xFF3B82F6),
          wikiLinkColor: Color(0xFF3B82F6),
          wikiLinkBackground: Color(0x223B82F6),
          embedBackground: Color(0x223B82F6),
          highlightBackground: Color(0x22F59E0B),
          highlightForeground: Color(0xFFFFFFFF),
          footnoteColor: Color(0xFF888888),
          footnoteBackground: Color(0xFF111111),
          tableBorder: Color(0xFF333333),
          tableHeaderBackground: Color(0xFF111111),
          tableCellStyle: TextStyle(fontSize: 14),
          tableHeaderStyle: TextStyle(fontSize: 13),
          tableActiveCellBackground: Color(0xFF111111),
          tableHoverCellBackground: Color(0xFF151515),
          tableBandBackground: Color(0xFF121212),
          tableFocusRing: Color(0x883B82F6),
          codeBlockBackground: Color(0xFF111111),
          codeBlockBorder: Color(0xFF333333),
          codeBlockForeground: Color(0xFFFFFFFF),
          codeBlockMutedForeground: Color(0xFF888888),
          calloutTextStyle: TextStyle(fontSize: 15),
          calloutTitleStyle: TextStyle(fontSize: 14),
          infoCallout: MarkdownCalloutTone(
            accent: Color(0xFF3B82F6),
            background: Color(0xFF111111),
            border: Color(0xFF3B82F6),
            iconBackground: Color(0x223B82F6),
          ),
          warningCallout: MarkdownCalloutTone(
            accent: Color(0xFFF59E0B),
            background: Color(0xFF111111),
            border: Color(0xFFF59E0B),
            iconBackground: Color(0x22F59E0B),
          ),
          errorCallout: MarkdownCalloutTone(
            accent: Color(0xFFEF4444),
            background: Color(0xFF111111),
            border: Color(0xFFEF4444),
            iconBackground: Color(0x22EF4444),
          ),
          successCallout: MarkdownCalloutTone(
            accent: Color(0xFF16A34A),
            background: Color(0xFF111111),
            border: Color(0xFF16A34A),
            iconBackground: Color(0x2216A34A),
          ),
          neutralCallout: MarkdownCalloutTone(
            accent: Color(0xFF888888),
            background: Color(0xFF111111),
            border: Color(0xFF888888),
            iconBackground: Color(0x22888888),
          ),
        ),
        hostStyle: const TextStyle(
          fontFamily: 'GeistMono',
          fontSize: 13,
          height: 1.45,
        ),
      );
      expect(metrics.baseStyle.fontFamily, 'GeistMono');
      expect(metrics.baseStyle.fontSize, 14.5);
      expect(metrics.baseStyle.height, 1.50);
    });
  });

  group('CodeBlock — plugin contract', () {
    test('blockType is code', () {
      expect(CodeBlock().blockType, BlockTypes.code);
    });

    test('serialize round-trips via toJson', () {
      final node = codeNode();
      final json = CodeBlock().serialize(node);
      expect(json['type'], BlockTypes.code);
    });

    test('deserialize produces correct type', () {
      final node = codeNode();
      final json = CodeBlock().serialize(node);
      final restored = CodeBlock().deserialize(json);
      expect(restored.type, BlockTypes.code);
    });

    test('slashCommandItem label is Code', () {
      expect(CodeBlock().slashCommandItem().label, 'Code');
    });

    test('slashCommandGroup is Basic', () {
      expect(CodeBlock().slashCommandGroup(), 'Basic');
    });
  });

  group('CodeBlock — rendering', () {
    testWidgets('renders code content', (tester) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'var x = 1;'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.widgetWithText(TextField, 'var x = 1;'), findsOneWidget);
    });

    testWidgets('renders Markdown-backed delta code content', (tester) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  BlockNode(
                    type: BlockTypes.code,
                    attributes: {'language': 'dart'},
                    delta: TextDelta.fromPlainText('void main() {}'),
                  ),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.widgetWithText(TextField, 'void main() {}'), findsOneWidget);
    });

    testWidgets('renders grammar-highlighted code while editing', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'final answer = 42;', language: 'dart'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );

      final highlightedText = tester.widget<Text>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.textSpan?.toPlainText() == 'final answer = 42;',
        ),
      );
      final spans = flattenTextSpan(highlightedText.textSpan! as TextSpan);

      expect(
        spans.any((span) => span.text == 'final' && span.style?.color != null),
        isTrue,
      );
      expect(
        spans.any((span) => span.text == '42' && span.style?.color != null),
        isTrue,
      );
    });

    testWidgets('uses host-provided source highlighter', (tester) async {
      BlockSourceHighlightRequest? receivedRequest;
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            sourceEditingConfig: BlockSourceEditingConfig(
              highlighter: (request) {
                receivedRequest = request;
                return TextSpan(
                  text: request.source,
                  style: request.baseStyle.copyWith(color: Colors.pink),
                );
              },
            ),
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'final answer = 42;', language: 'dart'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );

      expect(receivedRequest?.language, 'dart');
      expect(receivedRequest?.source, 'final answer = 42;');

      final highlightedText = tester.widget<Text>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.textSpan?.toPlainText() == 'final answer = 42;',
        ),
      );
      expect((highlightedText.textSpan! as TextSpan).style?.color, Colors.pink);
    });

    testWidgets('emits CodeBlockChangedEvent when edited', (tester) async {
      BlockEvent? received;
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'var x = 1;'),
                  EditorSelection.none,
                  (event) => received = event,
                );
              },
            ),
          ),
        ),
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'var x = 1;'),
        'var x = 2;',
      );
      await tester.pump();

      expect(received, isA<CodeBlockChangedEvent>());
      final event = received as CodeBlockChangedEvent;
      expect(event.text, 'var x = 2;');
    });

    testWidgets('reports embedded text input focus changes', (tester) async {
      final focusStates = <bool>[];
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            onEmbeddedInputFocusChanged: focusStates.add,
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'var x = 1;'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.widgetWithText(TextField, 'var x = 1;'));
      await tester.pump();

      expect(focusStates, contains(true));
    });

    testWidgets('renders language label when showLanguageSelector is true', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(language: 'python'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('python'), findsOneWidget);
    });

    testWidgets('hides language label when showLanguageSelector is false', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            codeConfig: const CodeBlockConfig(showLanguageSelector: false),
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(language: 'dart'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('dart'), findsNothing);
    });

    testWidgets('renders line numbers when showLineNumbers is true', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            codeConfig: const CodeBlockConfig(showLineNumbers: true),
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'line1\nline2\nline3'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('hides line numbers when showLineNumbers is false', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            codeConfig: const CodeBlockConfig(showLineNumbers: false),
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'line1\nline2'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('1'), findsNothing);
      expect(find.text('2'), findsNothing);
    });

    testWidgets('language chip opens menu and sets language', (tester) async {
      BlockEvent? received;
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(language: 'dart'),
                  EditorSelection.none,
                  (e) => received = e,
                );
              },
            ),
          ),
        ),
      );
      // Chrome is hover-revealed.
      await tester.sendEventToBinding(
        const PointerHoverEvent(
          position: Offset(40, 20),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pump();
      await tester.tap(find.text('dart'));
      await tester.pumpAndSettle();
      expect(find.text('python'), findsOneWidget);
      await tester.tap(find.text('python').last);
      await tester.pumpAndSettle();
      expect(received, isA<CustomBlockEvent>());
      final event = received as CustomBlockEvent;
      expect(event.eventType, 'code_language_set');
      expect(event.payload, 'python');
    });

    testWidgets('renders without error on empty code', (tester) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: ''),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders default language when absent', (tester) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  BlockNode(type: BlockTypes.code),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('plaintext'), findsOneWidget);
    });

    testWidgets('uses host selection and cursor colors from scope', (
      tester,
    ) async {
      const hostCursor = Color(0xFF00FF88);
      const hostSelection = Color(0x6600FF88);
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            cursorColor: hostCursor,
            selectionColor: hostSelection,
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'x = 1;'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'x = 1;'),
      );
      expect(field.cursorColor, hostCursor);
      final theme = tester.widget<TextSelectionTheme>(
        find.ancestor(
          of: find.widgetWithText(TextField, 'x = 1;'),
          matching: find.byType(TextSelectionTheme),
        ),
      );
      expect(
        theme.data.selectionColor,
        blockEditorSelectionFill(hostSelection),
      );
      expect(theme.data.cursorColor, hostCursor);
    });

    testWidgets('Escape unfocuses the embedded code field', (tester) async {
      await tester.pumpWidget(
        wrap(
          BlockEditorScope(
            child: Builder(
              builder: (context) {
                return CodeBlock().build(
                  codeNode(code: 'escape me'),
                  EditorSelection.none,
                  (_) {},
                );
              },
            ),
          ),
        ),
      );
      final field = find.widgetWithText(TextField, 'escape me');
      await tester.tap(field);
      await tester.pump();
      final fieldFocus = tester.widget<TextField>(field).focusNode!;
      expect(fieldFocus.hasFocus, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();

      expect(fieldFocus.hasFocus, isFalse);
    });
  });
}
