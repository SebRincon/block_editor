import 'package:block_editor/block_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [150.0, 112.0, 80.0]) {
    for (final readOnly in [true, false]) {
      testWidgets(
        'code and callout fit pane width $width, readOnly $readOnly',
        (tester) async {
          final document = BlockDocument([
            BlockNode(
              type: BlockTypes.code,
              delta: TextDelta.fromPlainText('text'),
              attributes: const {'language': 'long-language-id'},
            ),
            BlockNode(
              type: BlockTypes.callout,
              delta: TextDelta.fromPlainText('body'),
              attributes: const {'title': 'Note'},
            ),
          ]);
          final controller = BlockController(document: document);
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  child: BlockEditorWidget(
                    controller: controller,
                    readOnly: readOnly,
                    padding: EdgeInsets.zero,
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.byType(BlockRenderer), findsNWidgets(2));
        },
      );
    }
  }
}
