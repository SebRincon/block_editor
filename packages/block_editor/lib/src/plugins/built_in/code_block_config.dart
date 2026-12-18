library;

import 'package:meta/meta.dart';

/// Configuration for CodeBlock.
///
/// Supply an instance via BlockEditorScope to customise code block
/// rendering behaviour. All fields are optional — when null the block uses
/// its own internal defaults.
@immutable
final class CodeBlockConfig {
  /// Creates a [CodeBlockConfig].
  const CodeBlockConfig({
    this.theme,
    this.fontFamily,
    this.fontFamilyFallback,
    this.fontSize,
    this.showLineNumbers = false,
    this.showLanguageSelector = true,
    this.tabSize = 2,
  });

  /// The syntax highlighting theme name.
  ///
  /// When null the block uses its default theme.
  final String? theme;

  /// Preferred font family for code text.
  ///
  /// When null, the block resolves mono from host
  /// `BlockSourceEditingConfig.textStyle` or `BlockEditorThemeData.monoStyle`.
  final String? fontFamily;

  /// Fallback font families used when [fontFamily] is unavailable.
  ///
  /// When null, theme mono fallbacks are used.
  final List<String>? fontFamilyFallback;

  /// The font size used for code text.
  ///
  /// When null, the resolved mono style size (default 13) is used.
  final double? fontSize;

  /// Whether line numbers are shown to the left of the code.
  final bool showLineNumbers;

  /// Whether the language selector dropdown is shown above the code.
  final bool showLanguageSelector;

  /// Visual width of tab stops in file layouts. A literal tab stays one character.
  final int tabSize;

  /// Returns a copy of this config with the given fields replaced.
  CodeBlockConfig copyWith({
    Object? theme = _sentinel,
    Object? fontFamily = _sentinel,
    Object? fontFamilyFallback = _sentinel,
    Object? fontSize = _sentinel,
    bool? showLineNumbers,
    bool? showLanguageSelector,
    int? tabSize,
  }) {
    return CodeBlockConfig(
      theme: theme == _sentinel ? this.theme : theme as String?,
      fontFamily: fontFamily == _sentinel
          ? this.fontFamily
          : fontFamily as String?,
      fontFamilyFallback: fontFamilyFallback == _sentinel
          ? this.fontFamilyFallback
          : fontFamilyFallback as List<String>?,
      fontSize: fontSize == _sentinel ? this.fontSize : fontSize as double?,
      showLineNumbers: showLineNumbers ?? this.showLineNumbers,
      showLanguageSelector: showLanguageSelector ?? this.showLanguageSelector,
      tabSize: tabSize ?? this.tabSize,
    );
  }
}

const Object _sentinel = Object();
