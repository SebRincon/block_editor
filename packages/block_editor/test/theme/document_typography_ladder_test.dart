import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shadcn;

void main() {
  group('DocumentTypographyLadder', () {
    test('comfortable defaults match Spec 080', () {
      const ladder = DocumentTypographyLadder.comfortable;
      expect(ladder.bodySize, 16);
      expect(ladder.bodyHeight, 1.58);
      expect(ladder.monoSize, 14.5);
      expect(ladder.monoHeight, 1.50);
      expect(ladder.inlineCodeSize, 14.5);
      expect(ladder.monoSize, lessThan(ladder.bodySize));
      expect(
        (ladder.inlineCodeSize - ladder.monoSize).abs(),
        lessThanOrEqualTo(0.5),
      );
    });
  });

  group('MarkdownDocumentThemeData.defaults', () {
    testWidgets('inline code uses ladder size and shadcn mono family', (
      tester,
    ) async {
      late MarkdownDocumentThemeData theme;
      await tester.pumpWidget(
        shadcn.ShadcnApp(
          theme: const shadcn.ThemeData(typography: shadcn.Typography.geist()),
          home: Builder(
            builder: (context) {
              theme = MarkdownDocumentThemeData.defaults(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(theme.inlineCodeStyle.fontSize, 14.5);
      expect(theme.inlineCodeStyle.height, 1.50);
      expect(theme.paragraphStyle.fontSize, 16);
      expect(theme.inlineCodeStyle.fontFamily, isNot('Cascadia Mono'));
      expect(theme.inlineCodeStyle.fontFamily, isNot('JetBrainsMono'));
    });
  });
}
