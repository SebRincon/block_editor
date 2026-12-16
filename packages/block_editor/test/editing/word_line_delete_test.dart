import 'package:block_editor/block_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('word and line delete', () {
    test('deleteWordBackward removes previous word', () {
      final ctrl = BlockController(
        document: BlockDocument([
          BlockNode(
            id: 'p',
            type: BlockTypes.paragraph,
            delta: TextDelta.fromPlainText('hello world'),
          ),
        ]),
      );
      final ops = EditorEditingOperations(ctrl);
      ctrl.collapseSelection('p', 11);
      ops.deleteWordBackward();
      expect(ctrl.document.blocks.single.delta!.plainText, 'hello ');
      expect((ctrl.selection as CollapsedSelection).point.offset, 6);
    });

    test('deleteWordForward removes next word', () {
      final ctrl = BlockController(
        document: BlockDocument([
          BlockNode(
            id: 'p',
            type: BlockTypes.paragraph,
            delta: TextDelta.fromPlainText('hello world'),
          ),
        ]),
      );
      final ops = EditorEditingOperations(ctrl);
      ctrl.collapseSelection('p', 0);
      ops.deleteWordForward();
      expect(ctrl.document.blocks.single.delta!.plainText, ' world');
    });

    test('deleteToLineStart clears prefix of block', () {
      final ctrl = BlockController(
        document: BlockDocument([
          BlockNode(
            id: 'p',
            type: BlockTypes.paragraph,
            delta: TextDelta.fromPlainText('hello world'),
          ),
        ]),
      );
      final ops = EditorEditingOperations(ctrl);
      ctrl.collapseSelection('p', 5);
      ops.deleteToLineStart();
      expect(ctrl.document.blocks.single.delta!.plainText, ' world');
      expect((ctrl.selection as CollapsedSelection).point.offset, 0);
    });

    test('deleteToLineEnd clears suffix of block', () {
      final ctrl = BlockController(
        document: BlockDocument([
          BlockNode(
            id: 'p',
            type: BlockTypes.paragraph,
            delta: TextDelta.fromPlainText('hello world'),
          ),
        ]),
      );
      final ops = EditorEditingOperations(ctrl);
      ctrl.collapseSelection('p', 5);
      ops.deleteToLineEnd();
      expect(ctrl.document.blocks.single.delta!.plainText, 'hello');
    });
  });
}
