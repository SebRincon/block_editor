import 'dart:async';

import 'package:block_editor/block_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Bridges an embedded field to the document's history and pre-edit lifecycle.
/// The field still owns its native cursor, selection, and input connection.
final class EmbeddedDocumentEditing {
  EmbeddedDocumentEditing(this.input, this.focus, this.blockId) {
    input.addListener(_compositionChanged);
    focus.addListener(_compositionChanged);
  }

  final TextEditingController input;
  final FocusNode focus;
  final String Function() blockId;
  BlockController? _controller;
  bool _wasComposing = false;

  void bind(BlockController? controller) {
    if (controller == _controller) return;
    _finish();
    _controller = controller;
    _compositionChanged();
  }

  bool get _composing =>
      focus.hasFocus &&
      input.value.isComposingRangeValid &&
      !input.value.composing.isCollapsed;

  void _compositionChanged() {
    if (_composing) {
      _wasComposing = true;
      _controller?.beginComposition(blockId());
    } else if (_wasComposing) {
      // The controller listener runs before TextField.onChanged. Keep the
      // final committed text in the same undo group as its pre-edit.
      scheduleMicrotask(() {
        if (_wasComposing && !_composing) _finish();
      });
    }
  }

  void _finish() {
    if (_wasComposing) _controller?.endComposition();
    _wasComposing = false;
  }

  void sync(String text) {
    if (text == input.text) return;
    final offset = input.selection.extentOffset;
    input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: offset < 0 ? text.length : offset.clamp(0, text.length),
      ),
    );
  }

  KeyEventResult? historyKey(KeyEvent event) {
    if (_composing) return KeyEventResult.ignored;
    final controller = _controller;
    if (controller == null || event is! KeyDownEvent) return null;
    final keys = HardwareKeyboard.instance;
    if (keys.isAltPressed || !(keys.isMetaPressed || keys.isControlPressed)) {
      return null;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyZ && !keys.isShiftPressed) {
      controller.undo();
    } else if (key == LogicalKeyboardKey.keyZ ||
        key == LogicalKeyboardKey.keyY) {
      controller.redo();
    } else {
      return null;
    }
    return KeyEventResult.handled;
  }

  void dispose() {
    _finish();
    input.removeListener(_compositionChanged);
    focus.removeListener(_compositionChanged);
  }
}
