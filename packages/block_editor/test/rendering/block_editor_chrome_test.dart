import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shadcn;

Widget materialHost(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

// shadcn routes menus to a bottom sheet on mobile platforms; tests default to
// Android while the IDE hosts run desktop, so pin desktop to cover the popover
// path the product actually uses.
Widget shadcnHost(Widget child) => shadcn.ShadcnApp(
  theme: const shadcn.ThemeData(
    typography: shadcn.Typography.geist(),
    platform: TargetPlatform.macOS,
  ),
  home: Center(child: child),
);

void main() {
  group('host detection', () {
    testWidgets('false under MaterialApp, true under ShadcnApp', (
      tester,
    ) async {
      late bool underMaterial;
      await tester.pumpWidget(
        materialHost(
          Builder(
            builder: (context) {
              underMaterial = blockEditorUsesShadcn(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(underMaterial, isFalse);

      late bool underShadcn;
      await tester.pumpWidget(
        shadcnHost(
          Builder(
            builder: (context) {
              underShadcn = blockEditorUsesShadcn(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(underShadcn, isTrue);
    });
  });

  group('BlockEditorTooltip', () {
    testWidgets('uses the shadcn tooltip in shadcn hosts', (tester) async {
      await tester.pumpWidget(
        shadcnHost(
          const BlockEditorTooltip(
            message: 'Copy',
            child: SizedBox(width: 20, height: 20),
          ),
        ),
      );
      expect(find.byType(shadcn.Tooltip), findsOneWidget);
      expect(find.byType(material.Tooltip), findsNothing);
    });

    testWidgets('falls back to a Material tooltip without shadcn', (
      tester,
    ) async {
      await tester.pumpWidget(
        materialHost(
          const BlockEditorTooltip(
            message: 'Copy',
            child: SizedBox(width: 20, height: 20),
          ),
        ),
      );
      expect(find.byType(material.Tooltip), findsOneWidget);
    });
  });

  group('showBlockEditorDropdown', () {
    testWidgets('opens a shadcn MenuPopup and returns the chosen value', (
      tester,
    ) async {
      String? chosen;
      late BuildContext hostContext;
      await tester.pumpWidget(
        shadcnHost(
          Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox(width: 40, height: 40);
            },
          ),
        ),
      );

      final future = showBlockEditorDropdown<String>(
        context: hostContext,
        globalPosition: const Offset(100, 100),
        options: const [
          BlockEditorMenuOption(value: 'dart', label: 'dart', selected: true),
          BlockEditorMenuOption(value: 'python', label: 'python'),
        ],
      ).then((value) => chosen = value);
      await tester.pumpAndSettle();

      // Real shadcn menu chrome — not a Material popup.
      expect(find.byType(shadcn.MenuPopup), findsOneWidget);
      expect(find.byType(shadcn.MenuButton), findsNWidgets(2));
      expect(find.byType(material.PopupMenuItem<String>), findsNothing);

      await tester.tap(find.text('python'));
      await tester.pumpAndSettle();
      await future;
      expect(chosen, 'python');
    });

    testWidgets('falls back to a Material menu without shadcn', (tester) async {
      String? chosen;
      late BuildContext hostContext;
      await tester.pumpWidget(
        materialHost(
          Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox(width: 40, height: 40);
            },
          ),
        ),
      );

      final future = showBlockEditorDropdown<String>(
        context: hostContext,
        globalPosition: const Offset(100, 100),
        options: const [
          BlockEditorMenuOption(value: 'a', label: 'Alpha'),
          BlockEditorMenuOption(value: 'b', label: 'Beta'),
        ],
      ).then((value) => chosen = value);
      await tester.pumpAndSettle();

      expect(find.byType(material.PopupMenuItem<String>), findsNWidgets(2));
      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();
      await future;
      expect(chosen, 'b');
    });
  });

  group('BlockEditorIconButton', () {
    testWidgets('is ink-free and fires its callback', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        materialHost(
          BlockEditorIconButton(
            icon: Icons.edit_outlined,
            tooltip: 'Edit',
            onPressed: () => taps++,
          ),
        ),
      );
      // Host chrome is flat: no Material ripple surfaces.
      expect(find.byType(InkWell), findsNothing);
      expect(find.byType(material.IconButton), findsNothing);

      await tester.tap(find.byType(BlockEditorIconButton));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('disabled button ignores taps', (tester) async {
      await tester.pumpWidget(
        materialHost(
          const BlockEditorIconButton(
            icon: Icons.edit_outlined,
            onPressed: null,
          ),
        ),
      );
      await tester.tap(find.byType(BlockEditorIconButton));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
