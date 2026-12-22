library;

import 'package:flutter/material.dart' as material;
import 'package:meta/meta.dart';

import 'block_editor_theme.dart';

/// Layout density for Markdown reader/editor surfaces.
enum MarkdownDocumentDensity {
  /// Default document rhythm with generous spacing for active editing.
  comfortable,

  /// Tighter document rhythm for reading dense Markdown notes.
  compact,
}

/// Normative size ladder for document prose vs mono (Spec 080).
///
/// Body stays note-readable; fence/inline mono share one slightly smaller
/// size so code does not dominate prose. IDE source density (13/1.45) is
/// intentionally separate (source mode / code tabs only).
@immutable
final class DocumentTypographyLadder {
  /// Creates a ladder snapshot.
  const DocumentTypographyLadder({
    required this.bodySize,
    required this.bodyHeight,
    required this.monoSize,
    required this.monoHeight,
    required this.inlineCodeSize,
  });

  /// Comfortable product defaults (body 16, mono 14.5).
  static const comfortable = DocumentTypographyLadder(
    bodySize: 16,
    bodyHeight: 1.58,
    monoSize: 14.5,
    monoHeight: 1.50,
    inlineCodeSize: 14.5,
  );

  /// Tighter reading density.
  static const compact = DocumentTypographyLadder(
    bodySize: 15,
    bodyHeight: 1.45,
    monoSize: 13.5,
    monoHeight: 1.40,
    inlineCodeSize: 13.5,
  );

  /// Resolves the ladder for [density].
  static DocumentTypographyLadder forDensity(MarkdownDocumentDensity density) {
    return switch (density) {
      MarkdownDocumentDensity.comfortable => comfortable,
      MarkdownDocumentDensity.compact => compact,
    };
  }

  final double bodySize;
  final double bodyHeight;
  final double monoSize;
  final double monoHeight;
  final double inlineCodeSize;
}

/// Horizontal placement of the Markdown document inside its host viewport.
enum MarkdownDocumentContentAlignment {
  /// Keep the document anchored to the leading edge.
  leading,

  /// Center the document within the available reader viewport.
  centered,
}

/// Document-specific styling tokens for Markdown editing and preview surfaces.
///
/// These tokens are derived from the shared shadcn-backed
/// [BlockEditorThemeData] so Markdown documents feel like part of the app while
/// still using a calmer, readable note layout instead of code-editor styling.
final class MarkdownDocumentThemeData {
  const MarkdownDocumentThemeData({
    this.fileLayout = false,
    this.density = MarkdownDocumentDensity.comfortable,
    this.contentAlignment = MarkdownDocumentContentAlignment.centered,
    required this.maxContentWidth,
    required this.pagePadding,
    required this.blockSpacingScale,
    required this.surfacePaddingScale,
    required this.paragraphStyle,
    required this.heading1Style,
    required this.heading2Style,
    required this.heading3Style,
    required this.heading4Style,
    required this.heading5Style,
    required this.heading6Style,
    required this.listMarkerStyle,
    required this.listIndentWidth,
    required this.listMarkerWidth,
    required this.bulletListMarkerVerticalOffset,
    required this.numberedListMarkerVerticalOffset,
    required this.todoMarkerVerticalOffset,
    required this.quoteStyle,
    required this.quoteBorder,
    required this.inlineCodeStyle,
    required this.inlineCodeBackground,
    required this.inlineCodeForeground,
    required this.linkColor,
    required this.wikiLinkColor,
    required this.wikiLinkBackground,
    required this.embedBackground,
    required this.highlightBackground,
    required this.highlightForeground,
    required this.footnoteColor,
    required this.footnoteBackground,
    required this.tableBorder,
    required this.tableHeaderBackground,
    required this.tableCellStyle,
    required this.tableHeaderStyle,
    required this.tableActiveCellBackground,
    this.tableHoverCellBackground = const material.Color(0x0d808080),
    this.tableBandBackground = const material.Color(0x15808080),
    this.tableFocusRing = const material.Color(0xff477dda),
    required this.codeBlockBackground,
    required this.codeBlockBorder,
    required this.codeBlockForeground,
    required this.codeBlockMutedForeground,
    required this.calloutTextStyle,
    required this.calloutTitleStyle,
    required this.infoCallout,
    required this.warningCallout,
    required this.errorCallout,
    required this.successCallout,
    required this.neutralCallout,
  });

  /// File tabs use a shared marker column and one gap between adjacent blocks.
  /// Embedded editors keep their existing layout unless they opt in.
  final bool fileLayout;
  final MarkdownDocumentDensity density;
  final MarkdownDocumentContentAlignment contentAlignment;
  final double maxContentWidth;
  final material.EdgeInsets pagePadding;
  final double blockSpacingScale;
  final double surfacePaddingScale;
  final material.TextStyle paragraphStyle;
  final material.TextStyle heading1Style;
  final material.TextStyle heading2Style;
  final material.TextStyle heading3Style;
  final material.TextStyle heading4Style;
  final material.TextStyle heading5Style;
  final material.TextStyle heading6Style;
  final material.TextStyle listMarkerStyle;
  final double listIndentWidth;
  final double listMarkerWidth;
  final double bulletListMarkerVerticalOffset;
  final double numberedListMarkerVerticalOffset;
  final double todoMarkerVerticalOffset;
  final material.TextStyle quoteStyle;
  final material.Color quoteBorder;
  final material.TextStyle inlineCodeStyle;
  final material.Color inlineCodeBackground;
  final material.Color inlineCodeForeground;
  final material.Color linkColor;
  final material.Color wikiLinkColor;
  final material.Color wikiLinkBackground;
  final material.Color embedBackground;
  final material.Color highlightBackground;
  final material.Color highlightForeground;
  final material.Color footnoteColor;
  final material.Color footnoteBackground;
  final material.Color tableBorder;
  final material.Color tableHeaderBackground;
  final material.TextStyle tableCellStyle;
  final material.TextStyle tableHeaderStyle;
  final material.Color tableActiveCellBackground;

  /// Soft wash on cell pointer-hover (Notion-like).
  final material.Color tableHoverCellBackground;

  /// Cross-highlight for the active row/column band.
  final material.Color tableBandBackground;

  /// Focus ring around the active/editing cell.
  final material.Color tableFocusRing;
  final material.Color codeBlockBackground;
  final material.Color codeBlockBorder;
  final material.Color codeBlockForeground;
  final material.Color codeBlockMutedForeground;
  final material.TextStyle calloutTextStyle;
  final material.TextStyle calloutTitleStyle;
  final MarkdownCalloutTone infoCallout;
  final MarkdownCalloutTone warningCallout;
  final MarkdownCalloutTone errorCallout;
  final MarkdownCalloutTone successCallout;
  final MarkdownCalloutTone neutralCallout;

  factory MarkdownDocumentThemeData.fromContext(material.BuildContext context) {
    final inherited = MarkdownDocumentTheme.maybeOf(context);
    if (inherited != null) return inherited;

    return MarkdownDocumentThemeData.defaults(context);
  }

  /// Resolves density-aware Markdown document tokens from the shared editor theme.
  ///
  /// [density] selects type ladder, page padding, block spacing, and the
  /// centered note-column max width (compact ≈ 720, comfortable ≈ 1248).
  factory MarkdownDocumentThemeData.defaults(
    material.BuildContext context, {
    MarkdownDocumentDensity density = MarkdownDocumentDensity.comfortable,
  }) {
    final editor = BlockEditorThemeData.fromContext(context);
    final inherited = material.DefaultTextStyle.of(context).style;
    final foreground = editor.foreground;
    final mutedForeground = editor.mutedForeground;
    final bodyFamily = inherited.fontFamily;
    final isCompact = density == MarkdownDocumentDensity.compact;
    // Prefer shadcn mono / inlineCode tokens so document mono matches the host
    // IDE (GeistMono in vten). Never hardcode unregistered families like
    // 'JetBrainsMono' (missing space) or product-default Cascadia.
    final monoBase = editor.monoStyle;
    final codeFamily =
        monoBase.fontFamily ?? editor.inlineCodeStyle.fontFamily ?? 'monospace';
    final codeFamilyFallback =
        monoBase.fontFamilyFallback ??
        editor.inlineCodeStyle.fontFamilyFallback ??
        const ['monospace'];
    final tableHeaderSurface = material.Color.alphaBlend(
      foreground.withValues(alpha: 0.045),
      editor.background,
    );
    final codeSurface = material.Color.alphaBlend(
      foreground.withValues(alpha: 0.045),
      editor.background,
    );
    // Notion-like: active cell uses a soft primary tint, not a lit-up frame.
    // Keep bands/rings hairline so chrome never reads as a thick highlight.
    final activeCellSurface = material.Color.alphaBlend(
      editor.primary.withValues(alpha: 0.05),
      editor.background,
    );
    final hoverCellSurface = material.Color.alphaBlend(
      editor.primary.withValues(alpha: 0.022),
      editor.background,
    );
    final bandSurface = material.Color.alphaBlend(
      editor.primary.withValues(alpha: 0.016),
      editor.background,
    );
    // Soft focus wash — 1px ring is applied by cells; keep color low-alpha.
    final focusRing = editor.primary.withValues(alpha: 0.18);
    final footnoteSurface = material.Color.alphaBlend(
      foreground.withValues(alpha: 0.065),
      editor.background,
    );

    final ladder = DocumentTypographyLadder.forDensity(density);
    final paragraph = inherited.merge(
      editor.paragraphStyle.copyWith(
        fontFamily: bodyFamily,
        fontSize: ladder.bodySize,
        height: ladder.bodyHeight,
        letterSpacing: 0,
        color: foreground,
      ),
    );
    final headingScale = isCompact ? 0.92 : 1.0;
    // Inline code shares the Document Mono Ladder with fenced code (not IDE
    // source density 13 and not body 16).
    final codeStyle = editor.inlineCodeStyle.copyWith(
      fontFamily: codeFamily,
      fontFamilyFallback: codeFamilyFallback,
      fontSize: ladder.inlineCodeSize,
      height: ladder.monoHeight,
      letterSpacing: 0,
      color: foreground,
      backgroundColor: editor.muted.withValues(alpha: 0.76),
    );

    final info = editor.primary;
    const warning = material.Color(0xFFF59E0B);
    const success = material.Color(0xFF16A34A);

    return MarkdownDocumentThemeData(
      // Compact = centered ~720 note column; comfortable = full ~1248.
      maxContentWidth: isCompact ? 720 : 1248,
      density: density,
      contentAlignment: MarkdownDocumentContentAlignment.centered,
      pagePadding: isCompact
          ? const material.EdgeInsets.symmetric(horizontal: 20, vertical: 12)
          : const material.EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      // Compact reader: tighter rhythm so more prose fits without feeling cramped.
      blockSpacingScale: isCompact ? 0.55 : 1,
      surfacePaddingScale: isCompact ? 0.72 : 1,
      paragraphStyle: paragraph,
      heading1Style: paragraph.copyWith(
        fontSize: 31 * headingScale,
        height: 1.14,
        fontWeight: material.FontWeight.w700,
        letterSpacing: 0,
      ),
      heading2Style: paragraph.copyWith(
        fontSize: 25 * headingScale,
        height: 1.18,
        fontWeight: material.FontWeight.w700,
        letterSpacing: 0,
      ),
      heading3Style: paragraph.copyWith(
        fontSize: 20 * headingScale,
        height: 1.25,
        fontWeight: material.FontWeight.w600,
        letterSpacing: 0,
      ),
      heading4Style: paragraph.copyWith(
        fontSize: 18 * headingScale,
        height: 1.28,
        fontWeight: material.FontWeight.w600,
        letterSpacing: 0,
      ),
      heading5Style: paragraph.copyWith(
        fontSize: isCompact ? 15.0 : 16.0,
        height: 1.34,
        fontWeight: material.FontWeight.w600,
        letterSpacing: 0,
      ),
      heading6Style: paragraph.copyWith(
        fontSize: isCompact ? 13.5 : 14.5,
        height: 1.35,
        fontWeight: material.FontWeight.w700,
        letterSpacing: 0,
        color: mutedForeground,
      ),
      listMarkerStyle: paragraph.copyWith(color: mutedForeground),
      listIndentWidth: isCompact ? 22 : 28,
      listMarkerWidth: isCompact ? 22 : 28,
      bulletListMarkerVerticalOffset: -1.5,
      numberedListMarkerVerticalOffset: -2.0,
      todoMarkerVerticalOffset: 2,
      quoteStyle: paragraph.copyWith(
        color: mutedForeground,
        fontStyle: material.FontStyle.italic,
      ),
      quoteBorder: editor.border.withValues(alpha: 0.92),
      inlineCodeStyle: codeStyle,
      inlineCodeBackground: editor.muted.withValues(alpha: 0.78),
      inlineCodeForeground: foreground,
      linkColor: editor.primary,
      wikiLinkColor: editor.primary,
      wikiLinkBackground: editor.primary.withValues(alpha: 0.08),
      embedBackground: editor.primary.withValues(alpha: 0.12),
      highlightBackground: warning.withValues(alpha: 0.16),
      highlightForeground: foreground,
      footnoteColor: mutedForeground,
      footnoteBackground: footnoteSurface,
      tableBorder: editor.border.withValues(alpha: 0.55),
      tableHeaderBackground: tableHeaderSurface,
      tableCellStyle: paragraph.copyWith(
        fontSize: ladder.monoSize,
        height: 1.42,
      ),
      tableHeaderStyle: paragraph.copyWith(
        fontSize: ladder.monoSize - 1,
        height: 1.35,
        fontWeight: material.FontWeight.w700,
        color: foreground,
      ),
      tableActiveCellBackground: activeCellSurface,
      tableHoverCellBackground: hoverCellSurface,
      tableBandBackground: bandSurface,
      tableFocusRing: focusRing,
      codeBlockBackground: codeSurface,
      codeBlockBorder: editor.border.withValues(alpha: 0.78),
      codeBlockForeground: foreground,
      codeBlockMutedForeground: mutedForeground,
      calloutTextStyle: paragraph.copyWith(
        fontSize: isCompact ? 14.5 : 15.5,
        height: isCompact ? 1.42 : 1.5,
      ),
      calloutTitleStyle: paragraph.copyWith(
        fontSize: isCompact ? 13.5 : 14.5,
        height: 1.35,
        fontWeight: material.FontWeight.w700,
      ),
      infoCallout: _tone(info, editor.background),
      warningCallout: _tone(warning, editor.background),
      errorCallout: _tone(editor.destructive, editor.background),
      successCallout: _tone(success, editor.background),
      neutralCallout: _tone(mutedForeground, editor.background),
    );
  }

  /// Reading and editing a standalone Markdown file. Compact limits the
  /// measure without shrinking the body type or crowding adjacent paragraphs.
  factory MarkdownDocumentThemeData.file(
    material.BuildContext context, {
    required MarkdownDocumentDensity density,
  }) {
    final base = MarkdownDocumentThemeData.defaults(context, density: density);
    final editor = BlockEditorThemeData.fromContext(context);
    final inherited = material.DefaultTextStyle.of(context).style;
    final compact = density == MarkdownDocumentDensity.compact;
    final foreground = editor.foreground;
    material.Color tone(double alpha) => material.Color.alphaBlend(
      foreground.withValues(alpha: alpha),
      editor.background,
    );

    // Flutter's fontFamily getter already includes the package prefix. Start
    // fresh so merging into another package-backed style cannot add it twice.
    final body = material.TextStyle(
      inherit: false,
      textBaseline: material.TextBaseline.alphabetic,
      fontFamily: inherited.fontFamily ?? editor.paragraphStyle.fontFamily,
      fontFamilyFallback: inherited.fontFamilyFallback,
      fontWeight: material.FontWeight.w400,
      fontSize: 16,
      height: 1.5,
      letterSpacing: 0,
      color: tone(0.90),
    );
    material.TextStyle heading(double size, double line, double tracking) =>
        body.copyWith(
          fontSize: size,
          height: line / size,
          letterSpacing: tracking,
          fontWeight: material.FontWeight.w600,
          color: foreground,
        );
    final mono = material.TextStyle(
      inherit: false,
      textBaseline: material.TextBaseline.alphabetic,
      fontFamily: editor.monoStyle.fontFamily ?? 'monospace',
      fontFamilyFallback: editor.monoStyle.fontFamilyFallback,
      fontSize: compact ? 14 : 14.5,
      fontWeight: material.FontWeight.w400,
      height: 1.5,
      letterSpacing: 0,
      color: body.color,
      backgroundColor: tone(0.055),
    );
    // A theme's primary button fill can be too dark for inline text.
    // Preserve its hue and move toward the document foreground only as needed.
    final surfaceLuminance = editor.background.computeLuminance() + 0.05;
    var link = base.linkColor;
    for (var step = 1; step <= 8; step++) {
      final ratio = (link.computeLuminance() + 0.05) / surfaceLuminance;
      if (ratio >= 4.5 || ratio <= 1 / 4.5) break;
      link = material.Color.lerp(base.linkColor, foreground, step / 8)!;
    }
    final cell = body.copyWith(fontSize: 15, height: 22 / 15);
    return base.copyWith(
      fileLayout: true,
      pagePadding: compact
          ? const material.EdgeInsets.symmetric(horizontal: 22, vertical: 12)
          : base.pagePadding,
      blockSpacingScale: compact ? 1 : 1.15,
      surfacePaddingScale: 1,
      paragraphStyle: body,
      heading1Style: heading(28, 35, -0.55),
      heading2Style: heading(20, 27, -0.2),
      heading3Style: heading(18, 25, -0.1),
      heading4Style: heading(17, 24, 0),
      heading5Style: heading(16, 24, 0),
      heading6Style: heading(15, 22, 0).copyWith(color: tone(0.75)),
      listMarkerStyle: body.copyWith(
        fontSize: 15,
        height: 24 / 15,
        color: tone(0.66),
        fontWeight: material.FontWeight.w500,
      ),
      listIndentWidth: 26,
      listMarkerWidth: 26,
      bulletListMarkerVerticalOffset: 0,
      numberedListMarkerVerticalOffset: 0,
      todoMarkerVerticalOffset: 0,
      quoteStyle: body.copyWith(color: tone(0.74)),
      quoteBorder: tone(0.27),
      linkColor: link,
      tableBorder: tone(0.15),
      // Paint over the grid and header in place. A wash pre-blended against
      // the page erases the header tint and the table's outside rule.
      tableHeaderBackground: foreground.withValues(alpha: 0.055),
      tableHoverCellBackground: foreground.withValues(alpha: 0.065),
      tableActiveCellBackground: link.withValues(alpha: 0.10),
      tableFocusRing: link.withValues(alpha: 0.90),
      tableCellStyle: cell,
      tableHeaderStyle: cell.copyWith(fontWeight: material.FontWeight.w600),
      inlineCodeStyle: mono,
      inlineCodeBackground: mono.backgroundColor,
      inlineCodeForeground: body.color,
      codeBlockBackground: tone(0.038),
      codeBlockBorder: tone(0.14),
      codeBlockForeground: body.color,
    );
  }

  /// Returns a copy with selected Markdown document tokens replaced.
  MarkdownDocumentThemeData copyWith({
    bool? fileLayout,
    MarkdownDocumentDensity? density,
    MarkdownDocumentContentAlignment? contentAlignment,
    double? maxContentWidth,
    material.EdgeInsets? pagePadding,
    double? blockSpacingScale,
    double? surfacePaddingScale,
    material.TextStyle? paragraphStyle,
    material.TextStyle? heading1Style,
    material.TextStyle? heading2Style,
    material.TextStyle? heading3Style,
    material.TextStyle? heading4Style,
    material.TextStyle? heading5Style,
    material.TextStyle? heading6Style,
    material.TextStyle? listMarkerStyle,
    double? listIndentWidth,
    double? listMarkerWidth,
    double? bulletListMarkerVerticalOffset,
    double? numberedListMarkerVerticalOffset,
    double? todoMarkerVerticalOffset,
    material.TextStyle? quoteStyle,
    material.Color? quoteBorder,
    material.TextStyle? inlineCodeStyle,
    material.Color? inlineCodeBackground,
    material.Color? inlineCodeForeground,
    material.Color? linkColor,
    material.Color? wikiLinkColor,
    material.Color? wikiLinkBackground,
    material.Color? embedBackground,
    material.Color? highlightBackground,
    material.Color? highlightForeground,
    material.Color? footnoteColor,
    material.Color? footnoteBackground,
    material.Color? tableBorder,
    material.Color? tableHeaderBackground,
    material.TextStyle? tableCellStyle,
    material.TextStyle? tableHeaderStyle,
    material.Color? tableActiveCellBackground,
    material.Color? tableHoverCellBackground,
    material.Color? tableBandBackground,
    material.Color? tableFocusRing,
    material.Color? codeBlockBackground,
    material.Color? codeBlockBorder,
    material.Color? codeBlockForeground,
    material.Color? codeBlockMutedForeground,
    material.TextStyle? calloutTextStyle,
    material.TextStyle? calloutTitleStyle,
    MarkdownCalloutTone? infoCallout,
    MarkdownCalloutTone? warningCallout,
    MarkdownCalloutTone? errorCallout,
    MarkdownCalloutTone? successCallout,
    MarkdownCalloutTone? neutralCallout,
  }) {
    return MarkdownDocumentThemeData(
      fileLayout: fileLayout ?? this.fileLayout,
      density: density ?? this.density,
      contentAlignment: contentAlignment ?? this.contentAlignment,
      maxContentWidth: maxContentWidth ?? this.maxContentWidth,
      pagePadding: pagePadding ?? this.pagePadding,
      blockSpacingScale: blockSpacingScale ?? this.blockSpacingScale,
      surfacePaddingScale: surfacePaddingScale ?? this.surfacePaddingScale,
      paragraphStyle: paragraphStyle ?? this.paragraphStyle,
      heading1Style: heading1Style ?? this.heading1Style,
      heading2Style: heading2Style ?? this.heading2Style,
      heading3Style: heading3Style ?? this.heading3Style,
      heading4Style: heading4Style ?? this.heading4Style,
      heading5Style: heading5Style ?? this.heading5Style,
      heading6Style: heading6Style ?? this.heading6Style,
      listMarkerStyle: listMarkerStyle ?? this.listMarkerStyle,
      listIndentWidth: listIndentWidth ?? this.listIndentWidth,
      listMarkerWidth: listMarkerWidth ?? this.listMarkerWidth,
      bulletListMarkerVerticalOffset:
          bulletListMarkerVerticalOffset ?? this.bulletListMarkerVerticalOffset,
      numberedListMarkerVerticalOffset:
          numberedListMarkerVerticalOffset ??
          this.numberedListMarkerVerticalOffset,
      todoMarkerVerticalOffset:
          todoMarkerVerticalOffset ?? this.todoMarkerVerticalOffset,
      quoteStyle: quoteStyle ?? this.quoteStyle,
      quoteBorder: quoteBorder ?? this.quoteBorder,
      inlineCodeStyle: inlineCodeStyle ?? this.inlineCodeStyle,
      inlineCodeBackground: inlineCodeBackground ?? this.inlineCodeBackground,
      inlineCodeForeground: inlineCodeForeground ?? this.inlineCodeForeground,
      linkColor: linkColor ?? this.linkColor,
      wikiLinkColor: wikiLinkColor ?? this.wikiLinkColor,
      wikiLinkBackground: wikiLinkBackground ?? this.wikiLinkBackground,
      embedBackground: embedBackground ?? this.embedBackground,
      highlightBackground: highlightBackground ?? this.highlightBackground,
      highlightForeground: highlightForeground ?? this.highlightForeground,
      footnoteColor: footnoteColor ?? this.footnoteColor,
      footnoteBackground: footnoteBackground ?? this.footnoteBackground,
      tableBorder: tableBorder ?? this.tableBorder,
      tableHeaderBackground:
          tableHeaderBackground ?? this.tableHeaderBackground,
      tableCellStyle: tableCellStyle ?? this.tableCellStyle,
      tableHeaderStyle: tableHeaderStyle ?? this.tableHeaderStyle,
      tableActiveCellBackground:
          tableActiveCellBackground ?? this.tableActiveCellBackground,
      tableHoverCellBackground:
          tableHoverCellBackground ?? this.tableHoverCellBackground,
      tableBandBackground: tableBandBackground ?? this.tableBandBackground,
      tableFocusRing: tableFocusRing ?? this.tableFocusRing,
      codeBlockBackground: codeBlockBackground ?? this.codeBlockBackground,
      codeBlockBorder: codeBlockBorder ?? this.codeBlockBorder,
      codeBlockForeground: codeBlockForeground ?? this.codeBlockForeground,
      codeBlockMutedForeground:
          codeBlockMutedForeground ?? this.codeBlockMutedForeground,
      calloutTextStyle: calloutTextStyle ?? this.calloutTextStyle,
      calloutTitleStyle: calloutTitleStyle ?? this.calloutTitleStyle,
      infoCallout: infoCallout ?? this.infoCallout,
      warningCallout: warningCallout ?? this.warningCallout,
      errorCallout: errorCallout ?? this.errorCallout,
      successCallout: successCallout ?? this.successCallout,
      neutralCallout: neutralCallout ?? this.neutralCallout,
    );
  }

  /// Scales component padding by [surfacePaddingScale].
  material.EdgeInsets scaleSurfaceInsets(material.EdgeInsets insets) {
    final scale = surfacePaddingScale;
    if (scale == 1) return insets;
    return material.EdgeInsets.fromLTRB(
      insets.left * scale,
      insets.top * scale,
      insets.right * scale,
      insets.bottom * scale,
    );
  }

  /// Scales component dimensions by [surfacePaddingScale].
  double scaleSurfaceDimension(double value) => value * surfacePaddingScale;

  MarkdownCalloutTone calloutTone(String variant) {
    switch (variant.trim().toLowerCase()) {
      case 'warning':
      case 'warn':
      case 'caution':
      case 'attention':
        return warningCallout;
      case 'error':
      case 'danger':
      case 'failure':
      case 'fail':
      case 'missing':
      case 'bug':
        return errorCallout;
      case 'success':
      case 'check':
      case 'done':
      case 'question':
      case 'help':
      case 'faq':
        return successCallout;
      case 'note':
      case 'abstract':
      case 'summary':
      case 'tldr':
      case 'info':
      case 'todo':
      case 'tip':
      case 'hint':
      case 'important':
        return infoCallout;
      default:
        return neutralCallout;
    }
  }

  static MarkdownCalloutTone _tone(
    material.Color accent,
    material.Color surface,
  ) {
    return MarkdownCalloutTone(
      accent: accent,
      background: material.Color.alphaBlend(
        accent.withValues(alpha: 0.10),
        surface,
      ),
      border: accent.withValues(alpha: 0.58),
      iconBackground: accent.withValues(alpha: 0.14),
    );
  }
}

/// Overrides Markdown document rendering tokens for a subtree.
class MarkdownDocumentTheme extends material.InheritedWidget {
  /// Creates a Markdown document theme override.
  const MarkdownDocumentTheme({
    super.key,
    required this.data,
    required super.child,
  });

  /// The Markdown document tokens exposed to descendant block widgets.
  final MarkdownDocumentThemeData data;

  /// Returns the nearest Markdown document theme override, if any.
  static MarkdownDocumentThemeData? maybeOf(material.BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<MarkdownDocumentTheme>()
        ?.data;
  }

  /// Returns the nearest Markdown document theme or derived defaults.
  static MarkdownDocumentThemeData of(material.BuildContext context) {
    return MarkdownDocumentThemeData.fromContext(context);
  }

  @override
  bool updateShouldNotify(MarkdownDocumentTheme oldWidget) {
    return data != oldWidget.data;
  }
}

final class MarkdownCalloutTone {
  const MarkdownCalloutTone({
    required this.accent,
    required this.background,
    required this.border,
    required this.iconBackground,
  });

  final material.Color accent;
  final material.Color background;
  final material.Color border;
  final material.Color iconBackground;
}
