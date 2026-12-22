library;

import 'dart:convert';

import 'package:block_editor/block_editor.dart';

/// Converts between Markdown text and the block_editor document model.
///
/// The codec intentionally targets the Markdown forms that map cleanly to the
/// built-in block types. Unsupported block constructs are preserved as raw
/// Markdown blocks instead of being degraded or dropped.
abstract final class BlockMarkdownCodec {
  /// One-based source start line attached to blocks decoded from Markdown.
  static const String sourceStartLineAttribute = 'sourceStartLine';

  /// One-based inclusive source end line attached to decoded Markdown blocks.
  static const String sourceEndLineAttribute = 'sourceEndLine';

  /// Zero-based source start offset attached to decoded Markdown blocks.
  static const String sourceStartOffsetAttribute = 'sourceStartOffset';

  /// Zero-based exclusive source end offset attached to decoded Markdown blocks.
  static const String sourceEndOffsetAttribute = 'sourceEndOffset';

  /// Exact original Markdown slice for a decoded block.
  static const String sourceMarkdownAttribute = 'sourceMarkdown';

  /// Semantic fingerprint recorded at decode time for change detection.
  static const String sourceFingerprintAttribute = 'sourceFingerprint';

  static const String _sourceLeadingWhitespaceAttribute =
      'sourceLeadingWhitespace';

  static const _sourceToc = 'sourceToc';
  static const Set<String> _sourceAttributeKeys = {
    _sourceToc,
    sourceStartLineAttribute,
    sourceEndLineAttribute,
    sourceStartOffsetAttribute,
    sourceEndOffsetAttribute,
    sourceMarkdownAttribute,
    sourceFingerprintAttribute,
    _sourceLeadingWhitespaceAttribute,
  };

  static const Set<String> _transientAttributeKeys = {
    'number',
    'textAlign',
    'tableColumnWidths',
    'tableRowHeights',
  };

  static final RegExp _headingPattern = RegExp(r'^(#{1,6})\s+(.*)$');
  static final RegExp _todoPattern = RegExp(
    r'^([ \t]*)[-*+]\s+\[([ xX])\]\s+(.*)$',
  );
  static final RegExp _bulletPattern = RegExp(r'^([ \t]*)[-*+]\s+(.*)$');
  static final RegExp _numberedPattern = RegExp(r'^([ \t]*)(\d+[.)])\s+(.*)$');
  static final RegExp _dividerPattern = RegExp(r'^\s{0,3}(([-*_])\s*){3,}$');
  static final RegExp _imagePattern = RegExp(
    r'^!\[((?:\\.|[^\]\\])*)\]\(([^)]*)\)\s*$',
  );
  // Only marked, standalone links are cards. Other links remain editable prose.
  static final _referencePattern = RegExp(
    r'^\[((?:\\.|[^\]\\])*)\]\(([^\s)]+)\) <!-- vten:(link|file|video|youtube) -->$',
  );
  static String _readLabel(String label) =>
      label.replaceAllMapped(RegExp(r'\\([\\\[\]])'), (m) => m[1]!);
  static String _writeLabel(String label) =>
      label.replaceAllMapped(RegExp(r'[\\\[\]]'), (m) => '\\${m[0]!}');
  static BlockNode? _reference(String line) {
    if (!line.endsWith('-->')) return null;
    final match = _referencePattern.firstMatch(line);
    if (match == null) return null;
    try {
      return BlockReference.parse(
        match[3]!,
        match[2]!,
        _readLabel(match[1]!),
      ).toNode();
    } on FormatException {
      return null;
    }
  }

  static final RegExp _calloutPattern = RegExp(
    r'^\s*>\s*\[!([A-Za-z][\w-]*)\]([+-])?(?:\s+(.*))?\s*$',
  );
  static final RegExp _tableSeparatorCellPattern = RegExp(r'^:?-{3,}:?$');
  static final RegExp _htmlBlockStartPattern = RegExp(
    r'^\s{0,3}<([A-Za-z][\w:-]*)(?:\s|>|/>)',
  );
  static final RegExp _footnoteDefinitionPattern = RegExp(
    r'^\s{0,3}\[\^[^\]]+\]:',
  );
  static final RegExp _referenceDefinitionPattern = RegExp(
    r'^\s{0,3}\[[^\]^][^\]]*\]:\s+\S+',
  );
  static final RegExp _blockIdPattern = RegExp(r'^\s{0,3}\^[A-Za-z0-9_-]+\s*$');
  static final RegExp _detailsOpenPattern = RegExp(
    r'^\s*<details\b[^>]*>\s*$',
    caseSensitive: false,
  );
  static final RegExp _detailsClosePattern = RegExp(
    r'^\s*</details>\s*$',
    caseSensitive: false,
  );
  static final RegExp _summaryPattern = RegExp(
    r'^\s*<summary\b[^>]*>(.*?)</summary>\s*$',
    caseSensitive: false,
  );
  static final RegExp _tocMarkerPattern = RegExp(
    r'^\s*<!--\s*vten:toc\b[^>]*-->\s*$',
    caseSensitive: false,
  );

  /// Inspects [markdown] for source-fidelity behavior without mutating it.
  ///
  /// This is intended for host diagnostics, fixture tests, and future source
  /// preservation work. It answers the most important trust question for a
  /// Markdown editor: "will this document come back as the same Markdown?"
  static BlockMarkdownFidelityReport inspect(String markdown) {
    final document = decode(markdown);
    final encoded = encode(document);
    final normalizedEncoded = encodeNormalized(document);
    final issues = <BlockMarkdownFidelityIssue>[];
    final rawKinds = <String, int>{};

    for (final block in document.flatten()) {
      if (block.type != BlockTypes.rawMarkdown) continue;
      final kind = (block.attributes['rawKind'] as String?) ?? 'rawMarkdown';
      rawKinds[kind] = (rawKinds[kind] ?? 0) + 1;
      issues.add(
        BlockMarkdownFidelityIssue(
          kind: BlockMarkdownFidelityIssueKind.rawPreserved,
          severity: BlockMarkdownFidelitySeverity.info,
          message: 'Preserved unsupported Markdown as a raw block.',
          rawKind: kind,
          startLine: block.attributes[sourceStartLineAttribute] as int?,
          endLine: block.attributes[sourceEndLineAttribute] as int?,
        ),
      );
    }

    final roundTripsExactly = encoded == markdown;
    if (!roundTripsExactly) {
      issues.add(
        const BlockMarkdownFidelityIssue(
          kind: BlockMarkdownFidelityIssueKind.normalizedSource,
          severity: BlockMarkdownFidelitySeverity.warning,
          message: 'Markdown output differs from the original input source.',
        ),
      );
    } else if (normalizedEncoded != markdown) {
      issues.add(
        const BlockMarkdownFidelityIssue(
          kind: BlockMarkdownFidelityIssueKind.sourcePreserved,
          severity: BlockMarkdownFidelitySeverity.info,
          message:
              'Source-preserving encode keeps the original Markdown, but a normalized encode would differ.',
        ),
      );
    }

    final flattened = document.flatten();
    return BlockMarkdownFidelityReport(
      originalMarkdown: markdown,
      encodedMarkdown: encoded,
      normalizedMarkdown: normalizedEncoded,
      roundTripsExactly: roundTripsExactly,
      normalizedRoundTripsExactly: normalizedEncoded == markdown,
      blockCount: flattened.length,
      sourceBackedBlockCount: flattened.where(_hasSourceMetadata).length,
      preservedSourceBlockCount: flattened.where(_usesOriginalSource).length,
      changedSourceBlockCount: flattened
          .where(
            (block) => _hasSourceMetadata(block) && _isSourceChanged(block),
          )
          .length,
      rawMarkdownBlockCount: rawKinds.values.fold(
        0,
        (sum, count) => sum + count,
      ),
      rawMarkdownKinds: Map.unmodifiable(rawKinds),
      issues: List.unmodifiable(issues),
    );
  }

  /// Parses [markdown] into a [BlockDocument].
  static BlockDocument decode(String markdown) => _decode(markdown, 0, 0);

  static final _lineBreak = RegExp(r'\r\n?|\n');

  // Parse normalized lines, but cut spans from the original string. Nested
  // slices carry an absolute base so host offsets are always UTF-16 positions
  // in the same file, including CRLF and supplementary characters.
  static BlockDocument _decode(String markdown, int offsetBase, int lineBase) {
    final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    final lines = normalized.split('\n');
    final lineStarts = <int>[
      0,
      for (final m in _lineBreak.allMatches(markdown)) m.end,
    ];
    final lineEnding = _lineBreak.firstMatch(markdown)?.group(0) ?? '\n';
    final blocks = <BlockNode>[];
    var previousSourceEndOffset = 0;
    var index = 0;

    void addBlock(BlockNode block, int startLineIndex, int endLineIndex) {
      final blockWithSource = _attachSourceMetadata(
        block,
        markdown,
        lines,
        lineStarts,
        startLineIndex,
        endLineIndex,
        previousSourceEndOffset,
        offsetBase,
        lineBase,
      );
      blocks.add(blockWithSource);
      previousSourceEndOffset =
          (blockWithSource.attributes[sourceEndOffsetAttribute] as int) -
          offsetBase;
    }

    while (index < lines.length) {
      final line = lines[index];
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        index++;
        continue;
      }

      if (index == 0 && trimmed == '---') {
        final start = index;
        final parsed = _tryParseFrontmatter(lines, index);
        if (parsed != null) {
          addBlock(parsed.block, start, parsed.nextIndex);
          index = parsed.nextIndex;
          continue;
        }
      }

      final opening = _fence.firstMatch(trimmed);
      if (opening != null) {
        final start = index;
        final delimiter = opening[0]!;
        final language = trimmed.substring(delimiter.length).trim();
        final code = <String>[];
        index++;
        while (index < lines.length && !_closesFence(lines[index], delimiter)) {
          code.add(lines[index]);
          index++;
        }
        if (index < lines.length) index++;
        addBlock(
          BlockNode(
            type: language.toLowerCase() == 'mermaid'
                ? BlockTypes.mermaid
                : BlockTypes.code,
            attributes: {if (language.isNotEmpty) 'language': language},
            delta: TextDelta.fromPlainText(code.join('\n')),
          ),
          start,
          index,
        );
        continue;
      }

      final mathStart = index;
      final mathBlock = _tryParseMathBlock(lines, index);
      if (mathBlock != null) {
        addBlock(mathBlock.block, mathStart, mathBlock.nextIndex);
        index = mathBlock.nextIndex;
        continue;
      }

      // Spec 081: TOC marker and <details> toggles before generic HTML raw.
      if (_tocMarkerPattern.hasMatch(line)) {
        final start = index;
        index++;
        while (index < lines.length) {
          final next = lines[index];
          if (next.trim().isEmpty) break;
          if (RegExp(r'^\s*[-*+]\s+\[').hasMatch(next) ||
              RegExp(r'^\s*\d+[.)]\s+\[').hasMatch(next)) {
            index++;
            continue;
          }
          break;
        }
        addBlock(
          BlockNode(type: BlockTypes.toc, attributes: const {'maxLevel': 6}),
          start,
          index,
        );
        continue;
      }

      if (_detailsOpenPattern.hasMatch(line)) {
        final start = index;
        index++;
        var summary = 'Toggle';
        if (index < lines.length) {
          final match = _summaryPattern.firstMatch(lines[index]);
          if (match != null) {
            final label = match.group(1)?.trim();
            if (label != null && label.isNotEmpty) summary = label;
            index++;
          }
        }
        while (index < lines.length && lines[index].trim().isEmpty) {
          index++;
        }
        final bodyStart = index;
        var depth = 1;
        String? nestedFence;
        while (index < lines.length) {
          final current = lines[index];
          if (nestedFence == null) {
            nestedFence = _fence.firstMatch(current.trimLeft())?[0];
          } else if (_closesFence(current, nestedFence)) {
            nestedFence = null;
          }
          if (nestedFence == null) {
            if (_detailsOpenPattern.hasMatch(current)) depth++;
            if (_detailsClosePattern.hasMatch(current) && --depth == 0) break;
          }
          index++;
        }
        var bodyEnd = index;
        if (index < lines.length) index++;
        while (bodyEnd > bodyStart && lines[bodyEnd - 1].trim().isEmpty) {
          bodyEnd--;
        }
        final startOffset = bodyStart < lines.length
            ? lineStarts[bodyStart]
            : markdown.length;
        final bodyMarkdown = bodyEnd <= bodyStart
            ? ''
            : markdown.substring(
                startOffset,
                _sourceEndOffset(lineStarts, lines, bodyEnd, markdown.length),
              );
        addBlock(
          BlockNode(
            type: BlockTypes.toggle,
            attributes: {'body': bodyMarkdown},
            delta: TextDelta.fromPlainText(summary),
            children: bodyMarkdown.trim().isEmpty
                ? const []
                : _decode(
                    bodyMarkdown,
                    offsetBase + startOffset,
                    lineBase + bodyStart,
                  ).blocks,
          ),
          start,
          index,
        );
        continue;
      }

      final rawStart = index;
      final rawMarkdown = _tryParseRawMarkdownBlock(lines, index);
      if (rawMarkdown != null) {
        addBlock(rawMarkdown.block, rawStart, rawMarkdown.nextIndex);
        index = rawMarkdown.nextIndex;
        continue;
      }

      if (_isTableStart(lines, index)) {
        final start = index;
        final parsed = _parseTable(lines, index);
        addBlock(parsed.block, start, parsed.nextIndex);
        index = parsed.nextIndex;
        continue;
      }

      final heading = _headingPattern.firstMatch(line);
      if (heading != null) {
        final start = index;
        final level = heading.group(1)!.length;
        addBlock(
          BlockNode(
            type: switch (level) {
              1 => BlockTypes.heading1,
              2 => BlockTypes.heading2,
              3 => BlockTypes.heading3,
              4 => BlockTypes.heading4,
              5 => BlockTypes.heading5,
              _ => BlockTypes.heading6,
            },
            delta: _parseInline(heading.group(2) ?? ''),
          ),
          start,
          start + 1,
        );
        index++;
        continue;
      }

      if (_dividerPattern.hasMatch(line)) {
        addBlock(BlockNode(type: BlockTypes.divider), index, index + 1);
        index++;
        continue;
      }

      final todo = _todoPattern.firstMatch(line);
      final bullet = _bulletPattern.firstMatch(line);
      final numbered = _numberedPattern.firstMatch(line);
      final item = todo ?? bullet ?? numbered;
      if (item != null) {
        final start = index++;
        final indent = _indentLevel(item[1] ?? '');
        final itemLines = [item[item.groupCount] ?? ''];
        // Leave new blocks, including sublists and paragraphs after blank
        // lines, independent of an indented continuation.
        while (index < lines.length) {
          final next = lines[index];
          final padding = next.length - next.trimLeft().length;
          if (padding == 0 ||
              _indentLevel(next.substring(0, padding)) <= indent ||
              _startsBlock(next)) {
            break;
          }
          itemLines.add(lines[index++]);
        }
        addBlock(
          BlockNode(
            type: todo != null
                ? BlockTypes.todo
                : numbered != null
                ? BlockTypes.numberedList
                : BlockTypes.bulletList,
            attributes: {
              if (todo != null) 'checked': todo[2]!.toLowerCase() == 'x',
              if (numbered != null) 'listMarker': numbered[2],
              if (indent > 0) 'indent': indent,
            },
            delta: _parseInline(_normalizeParagraphText(itemLines)),
          ),
          start,
          index,
        );
        continue;
      }

      final callout = _calloutPattern.firstMatch(line);
      if (callout != null) {
        final start = index;
        final parsed = _parseCallout(lines, index, callout);
        addBlock(parsed.block, start, parsed.nextIndex);
        index = parsed.nextIndex;
        continue;
      }

      if (trimmed.startsWith('>')) {
        final start = index;
        final quote = StringBuffer();
        while (index < lines.length &&
            lines[index].trimLeft().startsWith('>')) {
          if (quote.isNotEmpty) quote.write('\n');
          quote.write(
            lines[index].trimLeft().replaceFirst(RegExp(r'^>\s?'), ''),
          );
          index++;
        }
        addBlock(
          BlockNode(
            type: BlockTypes.quote,
            delta: _parseInline(quote.toString()),
          ),
          start,
          index,
        );
        continue;
      }

      final reference = _reference(trimmed);
      if (reference != null) {
        addBlock(reference, index, index + 1);
        index++;
        continue;
      }
      final image = _imagePattern.firstMatch(trimmed);
      if (image != null) {
        final start = index;
        final alt = _readLabel(image.group(1) ?? '');
        final target = image.group(2) ?? '';
        addBlock(
          BlockNode(
            type: BlockTypes.image,
            attributes: {'alt': alt, 'url': target},
          ),
          start,
          start + 1,
        );
        index++;
        continue;
      }

      // Bare-line `[label](url)` stays a normal paragraph with an inline
      // link — not a structural link *card*. Cards remain available via
      // slash (`/link`) or explicit host construction.
      final start = index;
      final paragraphLines = <String>[line];
      index++;
      while (index < lines.length && !_startsBlock(lines[index])) {
        if (lines[index].trim().isEmpty) break;
        paragraphLines.add(lines[index]);
        index++;
      }
      addBlock(
        BlockNode(
          type: BlockTypes.paragraph,
          delta: _parseInline(_normalizeParagraphText(paragraphLines)),
        ),
        start,
        index,
      );
    }

    if (blocks.isEmpty) {
      // Even a whitespace-only file has a real editable, addressable span.
      addBlock(
        BlockNode(type: BlockTypes.paragraph, delta: TextDelta.empty()),
        0,
        lines.length,
      );
    }
    // A generated TOC depends on headings outside its own block. Keep the
    // original marker/list byte-for-byte until that heading projection moves.
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (block.type != BlockTypes.toc) continue;
      blocks[i] = block.copyWith(
        attributes: {
          ...block.attributes,
          _sourceToc: _encodeTocBlock(block, BlockDocument(blocks)),
        },
      );
    }
    return BlockDocument(
      List.unmodifiable(blocks),
      leadingWhitespace:
          blocks.first.attributes[_sourceLeadingWhitespaceAttribute] as String,
      trailingWhitespace: markdown.substring(previousSourceEndOffset),
      lineEnding: lineEnding,
    );
  }

  /// Serializes [document] into Markdown.
  ///
  /// When [document] was created by [decode], unchanged blocks reuse their
  /// original Markdown slices. This keeps valid source details such as table
  /// separator spacing, ordered-list starting numbers, raw HTML, and blank-line
  /// rhythm intact while still re-encoding blocks that were actually changed.
  ///
  /// [onBlockEncoded] receives each root block's half-open UTF-16 span
  /// in this output. Inter-block whitespace belongs to neither neighbour.
  static String encode(
    BlockDocument document, {
    void Function(BlockNode block, int start, int end)? onBlockEncoded,
  }) {
    final buffer = StringBuffer(document.leadingWhitespace);
    BlockNode? previous;
    int? previousEnd;
    for (final block in document.blocks) {
      final source =
          _usesOriginalSource(block) &&
          (block.type != BlockTypes.toc ||
              block.attributes[_sourceToc] == _encodeTocBlock(block, document));
      final line = source
          ? block.attributes[sourceMarkdownAttribute] as String
          : _encodeBlock(block, document: document);
      if (line == null) continue;
      if (previous != null) {
        final gap = _sourceGapBeforeBlock(block, previousEnd);
        buffer.write(
          gap ??
              _defaultGapBefore(previous).replaceAll('\n', document.lineEnding),
        );
      }
      final start = buffer.length;
      buffer.write(
        source || document.lineEnding == '\n'
            ? line
            : line.replaceAll(_lineBreak, document.lineEnding),
      );
      onBlockEncoded?.call(block, start, buffer.length);
      previous = block;
      previousEnd = block.attributes[sourceEndOffsetAttribute] as int?;
    }
    buffer.write(document.trailingWhitespace);
    return buffer.toString();
  }

  /// Serializes [document] into normalized Markdown without source preservation.
  ///
  /// This is useful for diagnostics and tests that need to compare the semantic
  /// Markdown shape independently from the source-preserving save path.
  static String encodeNormalized(BlockDocument document) {
    final buffer = StringBuffer();
    // Root blocks only: container blocks (toggle) encode their own children,
    // so walking flatten() here would emit those bodies twice.
    final blocks = document.blocks;

    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final line = _encodeBlock(block, document: document);
      if (line == null) continue;
      if (buffer.isNotEmpty) buffer.writeln();
      buffer.write(line);
      if (_separatesFromNext(block.type) && i < blocks.length - 1) {
        buffer.writeln();
      }
    }

    return buffer.toString();
  }

  static String _defaultGapBefore(BlockNode? previousBlock) {
    if (previousBlock == null) return '';
    return _separatesFromNext(previousBlock.type) ? '\n\n' : '\n';
  }

  static String? _sourceGapBeforeBlock(
    BlockNode block,
    int? previousSourceEndOffset,
  ) {
    if (previousSourceEndOffset == null || !_hasSourceMetadata(block)) {
      return null;
    }
    final sourceStart = block.attributes[sourceStartOffsetAttribute] as int?;
    final sourceGap =
        block.attributes[_sourceLeadingWhitespaceAttribute] as String?;
    if (sourceStart == null || sourceGap == null) return null;
    if (sourceStart < previousSourceEndOffset) return null;
    return sourceGap;
  }

  static BlockNode _attachSourceMetadata(
    BlockNode block,
    String source,
    List<String> lines,
    List<int> lineStarts,
    int startLineIndex,
    int endLineIndex,
    int previousSourceEndOffset,
    int offsetBase,
    int lineBase,
  ) {
    final startOffset = _sourceStartOffset(
      lineStarts,
      startLineIndex,
      source.length,
    );
    final endOffset = _sourceEndOffset(
      lineStarts,
      lines,
      endLineIndex,
      source.length,
    );
    final safeStart = startOffset.clamp(0, source.length).toInt();
    final safeEnd = endOffset.clamp(safeStart, source.length).toInt();
    final safeGapStart = previousSourceEndOffset.clamp(0, safeStart).toInt();
    final attributes = <String, dynamic>{
      ...block.attributes,
      sourceStartLineAttribute: lineBase + startLineIndex + 1,
      sourceEndLineAttribute: lineBase + endLineIndex,
      sourceStartOffsetAttribute: offsetBase + safeStart,
      sourceEndOffsetAttribute: offsetBase + safeEnd,
      sourceMarkdownAttribute: source.substring(safeStart, safeEnd),
      _sourceLeadingWhitespaceAttribute: source.substring(
        safeGapStart,
        safeStart,
      ),
    };
    attributes[sourceFingerprintAttribute] = _semanticFingerprint(block);
    final result = block.copyWith(attributes: attributes);
    if (_cacheable(result)) _sourceMatches[result] = true;
    return result;
  }

  static int _sourceStartOffset(
    List<int> lineStarts,
    int startLineIndex,
    int sourceLength,
  ) {
    if (startLineIndex < 0) return 0;
    if (startLineIndex >= lineStarts.length) return sourceLength;
    return lineStarts[startLineIndex];
  }

  static int _sourceEndOffset(
    List<int> lineStarts,
    List<String> lines,
    int endLineIndex,
    int sourceLength,
  ) {
    if (endLineIndex <= 0) return 0;
    if (endLineIndex >= lines.length) return sourceLength;
    final last = endLineIndex - 1;
    return lineStarts[last] + lines[last].length;
  }

  static bool _hasSourceMetadata(BlockNode block) {
    return block.attributes[sourceMarkdownAttribute] is String &&
        block.attributes[sourceFingerprintAttribute] is String &&
        block.attributes[sourceStartOffsetAttribute] is int &&
        block.attributes[sourceEndOffsetAttribute] is int;
  }

  // Expando keys are weak and identity based. A copyWith edit gets a fresh
  // key. Attribute values may be mutable collections on tables or plugins,
  // so restrict memoization to immutable leaves with scalar attributes.
  static final _sourceMatches = Expando<bool>('Markdown source match');
  static bool _cacheable(BlockNode block) =>
      block.children.isEmpty &&
      block.attributes.values.every(
        (value) =>
            value == null || value is String || value is bool || value is num,
      );

  static bool _usesOriginalSource(BlockNode block) {
    final cached = _sourceMatches[block];
    if (cached != null) return cached;
    final matches =
        _hasSourceMetadata(block) &&
        block.attributes[sourceFingerprintAttribute] ==
            _semanticFingerprint(block);
    if (_cacheable(block)) _sourceMatches[block] = matches;
    return matches;
  }

  static bool _isSourceChanged(BlockNode block) => !_usesOriginalSource(block);

  static String _semanticFingerprint(BlockNode block) {
    return jsonEncode(_stableJson(_semanticBlockJson(block)));
  }

  static Map<String, Object?> _semanticBlockJson(BlockNode block) {
    final attributes = _semanticAttributes(block.attributes);
    return {
      'type': block.type,
      if (attributes.isNotEmpty) 'attributes': attributes,
      if (block.delta != null) 'delta': block.delta!.toJson(),
      if (block.children.isNotEmpty)
        'children': block.children.map(_semanticBlockJson).toList(),
    };
  }

  static Map<String, Object?> _semanticAttributes(
    Map<String, dynamic> attributes,
  ) {
    final result = <String, Object?>{};
    final keys =
        attributes.keys
            .where(
              (key) =>
                  !_sourceAttributeKeys.contains(key) &&
                  !_transientAttributeKeys.contains(key),
            )
            .toList()
          ..sort();
    for (final key in keys) {
      result[key] = _stableJson(attributes[key]);
    }
    return result;
  }

  static Object? _stableJson(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys)
          key: _stableJson(
            value.entries
                .firstWhere((entry) => entry.key.toString() == key)
                .value,
          ),
      };
    }
    if (value is Iterable) {
      return value.map(_stableJson).toList();
    }
    return value;
  }

  static bool _startsBlock(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return true;
    return _fence.hasMatch(trimmed) ||
        _startsRawMarkdownBlock(line) ||
        trimmed.startsWith('>') ||
        _headingPattern.hasMatch(line) ||
        _todoPattern.hasMatch(line) ||
        _bulletPattern.hasMatch(line) ||
        _numberedPattern.hasMatch(line) ||
        _dividerPattern.hasMatch(line) ||
        _imagePattern.hasMatch(trimmed) ||
        _reference(trimmed) != null ||
        _isTableRow(line);
  }

  static String _normalizeParagraphText(List<String> lines) {
    if (lines.isEmpty) return '';

    final buffer = StringBuffer();
    var previousWasHardBreak = false;

    for (var i = 0; i < lines.length; i++) {
      final isLast = i == lines.length - 1;
      final line = lines[i];
      final currentHasHardBreak = !isLast && _hasMarkdownHardLineBreak(line);
      final text = currentHasHardBreak
          ? _stripMarkdownHardLineBreak(line)
          : line;

      if (i == 0) {
        buffer.write(isLast ? text : text.trimRight());
      } else {
        buffer.write(previousWasHardBreak ? '\n' : ' ');
        buffer.write(isLast ? text.trimLeft() : text.trim());
      }

      previousWasHardBreak = currentHasHardBreak;
    }

    return buffer.toString();
  }

  static bool _hasMarkdownHardLineBreak(String line) {
    if (line.endsWith(r'\') && !_isEscapedAt(line, line.length - 1)) {
      return true;
    }
    return RegExp(r' {2,}$').hasMatch(line);
  }

  static String _stripMarkdownHardLineBreak(String line) {
    if (line.endsWith(r'\')) {
      return line.substring(0, line.length - 1).trimRight();
    }
    return line.trimRight();
  }

  static String? _encodeBlock(BlockNode block, {BlockDocument? document}) {
    var text = block.delta == null ? '' : _encodeDelta(block.delta!);
    if (text.contains('\n') &&
        (block.type == BlockTypes.todo ||
            block.type == BlockTypes.numberedList ||
            block.type == BlockTypes.bulletList)) {
      text = text.replaceAll('\n', '\\\n${_listIndent(block)}  ');
    }
    return switch (block.type) {
      // Inner newlines are hard breaks; bare `\n` would decode as a
      // soft-wrap continuation and join with a space.
      BlockTypes.paragraph => text.replaceAll('\n', '\\\n'),
      BlockTypes.heading1 => '# $text',
      BlockTypes.heading2 => '## $text',
      BlockTypes.heading3 => '### $text',
      BlockTypes.heading4 => '#### $text',
      BlockTypes.heading5 => '##### $text',
      BlockTypes.heading6 => '###### $text',
      BlockTypes.bulletList => '${_listIndent(block)}- $text',
      BlockTypes.numberedList =>
        '${_listIndent(block)}${block.attributes["listMarker"] ?? "1."} $text',
      BlockTypes.todo =>
        '${_listIndent(block)}- [${block.attributes['checked'] == true ? 'x' : ' '}] $text',
      BlockTypes.quote =>
        text
            .split('\n')
            .map((line) => line.isEmpty ? '>' : '> $line')
            .join('\n'),
      BlockTypes.code => _encodeCodeBlock(block),
      BlockTypes.math => _encodeMathBlock(block),
      BlockTypes.mermaid => _encodeMermaidBlock(block),
      BlockTypes.rawMarkdown => block.delta?.plainText ?? '',
      BlockTypes.table => _encodeTableBlock(block),
      BlockTypes.callout => _encodeCalloutBlock(block),
      BlockTypes.divider => '---',
      BlockTypes.toggle => _encodeToggleBlock(block),
      BlockTypes.toc => _encodeTocBlock(block, document),
      BlockTypes.image => _encodeImageBlock(block),
      BlockTypes.video => _encodeReferenceBlock('Video', block),
      BlockTypes.youtube => _encodeReferenceBlock('YouTube', block),
      BlockTypes.file => _encodeReferenceBlock(
        block.attributes['name'] as String? ?? 'File',
        block,
      ),
      BlockTypes.link => _encodeReferenceBlock(
        block.attributes['title'] as String? ?? text,
        block,
      ),
      _ => text,
    };
  }

  static String _encodeDelta(TextDelta delta) {
    final buffer = StringBuffer();
    for (final op in delta.ops) {
      switch (op) {
        case TextOp():
          buffer.write(_encodeTextOp(op));
        case VariableOp():
          buffer.write('{{${op.variableName}}}');
        case TagOp():
          buffer.write('#${op.tag}');
      }
    }
    return buffer.toString();
  }

  static final _literalMarker = RegExp(
    r'[\\*\x60\[{#]|~(?=~)|=(?==)|(?<![\p{L}\p{N}])_(?=[^\n]*_)',
    unicode: true,
  );
  static final _escapable = RegExp(r'[!-/:-@\[-\x60{-~]');

  static String _encodeTextOp(TextOp op) {
    var text = op.text;
    final attrs = op.attributes;
    if (attrs == const InlineAttributes()) {
      // A literal run must decode as text again even if it looks like a
      // link, emphasis, variable, tag, or code delimiter.
      return text.replaceAllMapped(_literalMarker, (m) => '\\${m[0]}');
    }

    if (attrs.footnote != null && attrs.footnote!.isNotEmpty) {
      return '[^${attrs.footnote}]';
    }
    if (attrs.wikiLink != null && attrs.wikiLink!.isNotEmpty) {
      final target = attrs.wikiLink!;
      final alias = text == target || text.isEmpty ? '' : '|$text';
      return '${attrs.embed == true ? '!' : ''}[[$target$alias]]';
    }
    if (attrs.inlineCode == true) {
      final fence = _delimiterFor(text, 1);
      final pad =
          text.startsWith('`') ||
          text.endsWith('`') ||
          (text.startsWith(' ') &&
              text.endsWith(' ') &&
              text.trim().isNotEmpty);
      text = pad ? '$fence $text $fence' : '$fence$text$fence';
    } else {
      text = text.replaceAllMapped(_literalMarker, (m) => '\\${m[0]}');
      if (attrs.link != null) text = text.replaceAll(']', r'\]');
    }
    if (attrs.bold == true && attrs.italic == true) {
      text = '***$text***';
    } else if (attrs.bold == true) {
      text = '**$text**';
    } else if (attrs.italic == true) {
      text = '*$text*';
    }
    if (attrs.strikethrough == true) {
      text = '~~$text~~';
    }
    if (attrs.highlight == true) {
      text = '==$text==';
    }

    // Keep the link outside the code span so the destination remains active.
    if (attrs.link != null) text = '[$text](${attrs.link})';
    return text;
  }

  static final _fence = RegExp(r'^(?:`{3,}|~{3,})');
  static final _backticks = RegExp(r'`+');

  static bool _closesFence(String line, String delimiter) {
    final text = line.trim();
    return text.startsWith(delimiter) &&
        text.codeUnits.every((unit) => unit == delimiter.codeUnitAt(0));
  }

  static String _delimiterFor(String text, int minimum) {
    var size = minimum;
    for (final run in _backticks.allMatches(text)) {
      if (run.end - run.start >= size) size = run.end - run.start + 1;
    }
    return '`' * size;
  }

  static String _fenced(String text, String language) {
    final fence = _delimiterFor(text, 3);
    return '$fence$language\n$text\n$fence';
  }

  static String _encodeCodeBlock(BlockNode block) {
    final language = block.attributes['language'] as String? ?? '';
    final text = block.delta?.plainText ?? '';
    if (block.attributes['frontmatter'] == true) {
      return '---\n$text\n---';
    }
    return _fenced(text, language);
  }

  static String _encodeMathBlock(BlockNode block) {
    final text = block.delta?.plainText ?? '';
    return '\$\$\n$text\n\$\$';
  }

  static String _encodeToggleBlock(BlockNode block) {
    final summary = (block.delta?.plainText ?? '').trim();
    final title = summary.isEmpty ? 'Toggle' : summary;
    // Children are the source of truth; fall back to the legacy body string
    // for nodes built programmatically without children.
    final body = block.children.isNotEmpty
        ? encode(BlockDocument(block.children))
        : block.attributes['body'] as String? ?? '';
    final buffer = StringBuffer()
      ..writeln('<details>')
      ..writeln('<summary>$title</summary>');
    if (body.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(body);
    }
    buffer.write('</details>');
    return buffer.toString();
  }

  static String _encodeTocBlock(BlockNode block, BlockDocument? document) {
    final maxLevel = (block.attributes['maxLevel'] as int?) ?? 6;
    final buffer = StringBuffer('<!-- vten:toc -->');
    if (document == null) return buffer.toString();
    for (final candidate in document.flatten()) {
      final level = switch (candidate.type) {
        BlockTypes.heading1 => 1,
        BlockTypes.heading2 => 2,
        BlockTypes.heading3 => 3,
        BlockTypes.heading4 => 4,
        BlockTypes.heading5 => 5,
        BlockTypes.heading6 => 6,
        _ => 0,
      };
      if (level == 0 || level > maxLevel) continue;
      final title = candidate.delta?.plainText.trim() ?? '';
      if (title.isEmpty) continue;
      final slug = headingSlug(title);
      buffer
        ..writeln()
        ..write('${'  ' * (level - 1)}- [$title](#$slug)');
    }
    return buffer.toString();
  }

  /// Portable heading fragment. Duplicate headings require disambiguation
  /// before a caller offers the user a permanent link.
  static String headingSlug(String text) {
    final slug = text
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}_\s-]', unicode: true), '')
        .replaceAll(RegExp(r'\s+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    return slug.isEmpty ? 'section' : slug;
  }

  static String _encodeMermaidBlock(BlockNode block) {
    final text = block.delta?.plainText ?? '';
    return _fenced(text, 'mermaid');
  }

  static String _encodeImageBlock(BlockNode block) {
    final alt = block.attributes['alt'] as String? ?? 'image';
    final url = (block.attributes['url'] as String?)?.trim() ?? '';
    final path = (block.attributes['path'] as String?)?.trim() ?? '';
    // Prefer original markdown target (`url`) so relative paths round-trip.
    final target = url.isNotEmpty ? url : path;
    return '![${_writeLabel(alt)}]($target)';
  }

  static String _encodeCalloutBlock(BlockNode block) {
    final variant = block.attributes['variant'] as String? ?? 'note';
    final title = (block.attributes['title'] as String?)?.trim();
    final expanded = block.attributes['expanded'];
    final marker = expanded == true
        ? '+'
        : expanded == false
        ? '-'
        : '';
    final header =
        '> [!$variant]$marker${title == null || title.isEmpty ? '' : ' $title'}';
    final text = block.delta == null ? '' : _encodeDelta(block.delta!);
    if (text.isEmpty) return header;
    final body = text
        .split('\n')
        .map((line) => line.isEmpty ? '>' : '> $line')
        .join('\n');
    return '$header\n$body';
  }

  static String _encodeReferenceBlock(String label, BlockNode block) {
    final url = block.attributes['url'] as String? ?? '';
    if (url.isEmpty) return label;
    if (block.attributes['reference'] == true) {
      final title = _writeLabel(block.attributes['title'] as String? ?? label);
      return '[$title]($url) <!-- vten:${block.type} -->';
    }
    return '[$label]($url)';
  }

  static bool _separatesFromNext(String type) {
    // Paragraphs need a blank line or the next line decodes as a soft-wrap
    // continuation; callouts need one or a following quote's `>` lines are
    // swallowed into the callout body.
    return type == BlockTypes.heading1 ||
        type == BlockTypes.heading2 ||
        type == BlockTypes.heading3 ||
        type == BlockTypes.heading4 ||
        type == BlockTypes.heading5 ||
        type == BlockTypes.heading6 ||
        type == BlockTypes.paragraph ||
        type == BlockTypes.callout ||
        type == BlockTypes.code ||
        type == BlockTypes.math ||
        type == BlockTypes.mermaid ||
        type == BlockTypes.rawMarkdown ||
        type == BlockTypes.divider ||
        type == BlockTypes.table ||
        type == BlockTypes.quote ||
        type == BlockTypes.toggle ||
        BlockReference.names.containsKey(type) ||
        type == BlockTypes.toc;
  }

  static int _indentLevel(String leadingWhitespace) {
    final spaces = leadingWhitespace.runes.fold<int>(
      0,
      (total, rune) => total + (rune == 0x09 ? 2 : 1),
    );
    return (spaces ~/ 2).clamp(0, 8).toInt();
  }

  static String _listIndent(BlockNode block) {
    final indent = (block.attributes['indent'] as int? ?? 0).clamp(0, 8);
    return '  ' * indent.toInt();
  }

  /// Parses inline Markdown supported by the block editor into a [TextDelta].
  static TextDelta parseInline(String input) => _parseInline(input);

  static TextDelta _parseInline(String input, [int depth = 0]) {
    // Bound recursion for malformed or deeply nested input.
    if (depth >= 16) return TextDelta.fromPlainText(input);

    final ops = <DeltaOp>[];
    var index = 0;

    while (index < input.length) {
      if (input.codeUnitAt(index) == 0x5C &&
          index + 1 < input.length &&
          _escapable.hasMatch(input[index + 1])) {
        ops.add(TextOp(input[index + 1]));
        index += 2;
        continue;
      }
      final variableEnd = input.startsWith('{{', index)
          ? input.indexOf('}}', index + 2)
          : -1;
      if (variableEnd > index + 2) {
        ops.add(VariableOp(input.substring(index + 2, variableEnd).trim()));
        index = variableEnd + 2;
        continue;
      }

      final embed = _tryParseWikiLink(input, index, embed: true);
      if (embed != null) {
        ops.add(embed.op);
        index = embed.end;
        continue;
      }

      final wikiLink = _tryParseWikiLink(input, index, embed: false);
      if (wikiLink != null) {
        ops.add(wikiLink.op);
        index = wikiLink.end;
        continue;
      }

      final footnote = _tryParseFootnote(input, index);
      if (footnote != null) {
        ops.add(footnote.op);
        index = footnote.end;
        continue;
      }

      final link = _tryParseLink(input, index);
      if (link != null) {
        ops.addAll(
          _styled(link.label, InlineAttributes(link: link.url), depth),
        );
        index = link.end;
        continue;
      }

      final tag = _tryParseTag(input, index);
      if (tag != null) {
        ops.add(tag.op);
        index = tag.end;
        continue;
      }

      final formatted = _tryParseDelimited(input, index, depth);
      if (formatted != null) {
        ops.addAll(formatted.ops);
        index = formatted.end;
        continue;
      }

      final next = _nextInlineMarker(input, index + 1);
      ops.add(TextOp(input.substring(index, next)));
      index = next;
    }

    return TextDelta(ops);
  }

  static const Set<String> _htmlVoidTags = {
    'area',
    'base',
    'br',
    'col',
    'embed',
    'hr',
    'img',
    'input',
    'link',
    'meta',
    'param',
    'source',
    'track',
    'wbr',
  };

  static bool _startsRawMarkdownBlock(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return false;
    return trimmed.startsWith(r'$$') ||
        trimmed.startsWith('%%') ||
        trimmed.startsWith('<!--') ||
        trimmed.startsWith('<!') ||
        trimmed.startsWith('<?') ||
        trimmed.startsWith('</') ||
        _footnoteDefinitionPattern.hasMatch(line) ||
        _referenceDefinitionPattern.hasMatch(line) ||
        _blockIdPattern.hasMatch(line) ||
        _htmlBlockStartPattern.hasMatch(line);
  }

  static ({BlockNode block, int nextIndex})? _tryParseMathBlock(
    List<String> lines,
    int index,
  ) {
    final trimmed = lines[index].trim();
    if (!trimmed.startsWith(r'$$')) return null;

    if (trimmed.length > 2 && trimmed.endsWith(r'$$')) {
      return _mathBlockFromSource(
        trimmed.substring(2, trimmed.length - 2).trim(),
        index + 1,
      );
    }

    final body = StringBuffer();
    var cursor = index + 1;
    while (cursor < lines.length) {
      if (lines[cursor].trim().endsWith(r'$$')) {
        return _mathBlockFromSource(body.toString(), cursor + 1);
      }
      if (body.isNotEmpty) body.write('\n');
      body.write(lines[cursor]);
      cursor++;
    }

    return null;
  }

  static ({BlockNode block, int nextIndex}) _mathBlockFromSource(
    String source,
    int nextIndex,
  ) {
    return (
      block: BlockNode(
        type: BlockTypes.math,
        delta: TextDelta.fromPlainText(source),
      ),
      nextIndex: nextIndex,
    );
  }

  static ({BlockNode block, int nextIndex})? _tryParseRawMarkdownBlock(
    List<String> lines,
    int index,
  ) {
    final line = lines[index];
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith(r'$$')) {
      if (trimmed.length > 2 && trimmed.endsWith(r'$$')) {
        return _rawMarkdownBlockFromLines(
          lines,
          index,
          index + 1,
          rawKind: 'math',
        );
      }
      return _collectDelimitedRawMarkdown(
        lines,
        index,
        rawKind: 'math',
        isClosingLine: (candidate, cursor) =>
            cursor > index && candidate.trim().endsWith(r'$$'),
      );
    }

    if (trimmed.startsWith('%%')) {
      if (trimmed.length > 2 && trimmed.endsWith('%%')) {
        return _rawMarkdownBlockFromLines(
          lines,
          index,
          index + 1,
          rawKind: 'obsidianComment',
        );
      }
      return _collectDelimitedRawMarkdown(
        lines,
        index,
        rawKind: 'obsidianComment',
        isClosingLine: (candidate, cursor) =>
            cursor > index && candidate.trimRight().endsWith('%%'),
      );
    }

    if (trimmed.startsWith('<!--')) {
      if (trimmed.contains('-->')) {
        return _rawMarkdownBlockFromLines(
          lines,
          index,
          index + 1,
          rawKind: 'htmlComment',
        );
      }
      return _collectDelimitedRawMarkdown(
        lines,
        index,
        rawKind: 'htmlComment',
        isClosingLine: (candidate, _) => candidate.contains('-->'),
      );
    }

    if (_footnoteDefinitionPattern.hasMatch(line)) {
      return _collectDefinitionRawMarkdown(
        lines,
        index,
        rawKind: 'footnoteDefinition',
      );
    }

    if (_referenceDefinitionPattern.hasMatch(line)) {
      return _collectDefinitionRawMarkdown(
        lines,
        index,
        rawKind: 'referenceDefinition',
      );
    }

    if (_blockIdPattern.hasMatch(line)) {
      return _rawMarkdownBlockFromLines(
        lines,
        index,
        index + 1,
        rawKind: 'blockId',
      );
    }

    if (trimmed.startsWith('<!') || trimmed.startsWith('<?')) {
      return _rawMarkdownBlockFromLines(
        lines,
        index,
        index + 1,
        rawKind: 'htmlDeclaration',
      );
    }

    if (trimmed.startsWith('</')) {
      return _rawMarkdownBlockFromLines(
        lines,
        index,
        index + 1,
        rawKind: 'html',
      );
    }

    final htmlStart = _htmlBlockStartPattern.firstMatch(line);
    if (htmlStart == null) return null;

    final tag = htmlStart.group(1)!;
    final tagLower = tag.toLowerCase();
    if (_htmlVoidTags.contains(tagLower) ||
        trimmed.endsWith('/>') ||
        _hasClosingHtmlTag(line, tag)) {
      return _rawMarkdownBlockFromLines(
        lines,
        index,
        index + 1,
        rawKind: 'html',
      );
    }

    return _collectDelimitedRawMarkdown(
      lines,
      index,
      rawKind: 'html',
      isClosingLine: (candidate, _) => _hasClosingHtmlTag(candidate, tag),
    );
  }

  static ({BlockNode block, int nextIndex}) _collectDelimitedRawMarkdown(
    List<String> lines,
    int index, {
    required String rawKind,
    required bool Function(String line, int cursor) isClosingLine,
  }) {
    var cursor = index + 1;
    while (cursor < lines.length) {
      if (isClosingLine(lines[cursor], cursor)) {
        return _rawMarkdownBlockFromLines(
          lines,
          index,
          cursor + 1,
          rawKind: rawKind,
        );
      }
      cursor++;
    }
    return _rawMarkdownBlockFromLines(
      lines,
      index,
      index + 1,
      rawKind: rawKind,
    );
  }

  static ({BlockNode block, int nextIndex}) _collectDefinitionRawMarkdown(
    List<String> lines,
    int index, {
    required String rawKind,
  }) {
    var cursor = index + 1;
    while (cursor < lines.length) {
      final line = lines[cursor];
      if (line.trim().isEmpty) {
        final next = cursor + 1;
        if (next < lines.length && _isIndentedContinuation(lines[next])) {
          cursor++;
          continue;
        }
        break;
      }
      if (!_isIndentedContinuation(line)) break;
      cursor++;
    }
    return _rawMarkdownBlockFromLines(lines, index, cursor, rawKind: rawKind);
  }

  static bool _isIndentedContinuation(String line) {
    return line.startsWith('\t') || line.startsWith('  ');
  }

  static bool _hasClosingHtmlTag(String line, String tag) {
    return RegExp(
      '</\\s*${RegExp.escape(tag)}\\s*>',
      caseSensitive: false,
    ).hasMatch(line);
  }

  static ({BlockNode block, int nextIndex}) _rawMarkdownBlockFromLines(
    List<String> lines,
    int start,
    int end, {
    required String rawKind,
  }) {
    return (
      block: BlockNode(
        type: BlockTypes.rawMarkdown,
        attributes: {
          'rawKind': rawKind,
          sourceStartLineAttribute: start + 1,
          sourceEndLineAttribute: end,
        },
        delta: TextDelta.fromPlainText(lines.sublist(start, end).join('\n')),
      ),
      nextIndex: end,
    );
  }

  static ({BlockNode block, int nextIndex})? _tryParseFrontmatter(
    List<String> lines,
    int index,
  ) {
    if (lines[index].trim() != '---') return null;
    final body = StringBuffer();
    var cursor = index + 1;
    while (cursor < lines.length) {
      if (lines[cursor].trim() == '---') {
        return (
          block: BlockNode(
            type: BlockTypes.code,
            attributes: const {'language': 'yaml', 'frontmatter': true},
            delta: TextDelta.fromPlainText(body.toString()),
          ),
          nextIndex: cursor + 1,
        );
      }
      if (body.isNotEmpty) body.write('\n');
      body.write(lines[cursor]);
      cursor++;
    }
    return null;
  }

  static bool _isTableStart(List<String> lines, int index) {
    if (index + 1 >= lines.length) return false;
    return _isTableRow(lines[index]) && _isTableSeparator(lines[index + 1]);
  }

  static ({BlockNode block, int nextIndex}) _parseTable(
    List<String> lines,
    int index,
  ) {
    final headers = _splitTableRow(lines[index]);
    final alignments = _splitTableRow(
      lines[index + 1],
    ).map(_parseAlignment).toList();
    final rows = <List<String>>[];
    index += 2;
    while (index < lines.length && _isTableRow(lines[index])) {
      final row = _splitTableRow(lines[index]);
      // Do not throw away surplus source cells when a different row is edited.
      while (headers.length < row.length) {
        headers.add('');
      }
      rows.add(row);
      index++;
    }
    return (
      block: BlockNode(
        type: BlockTypes.table,
        attributes: {
          'headers': headers,
          'rows': [
            for (final row in rows) _normalizeTableRow(row, headers.length),
          ],
          if (alignments.any((value) => value != null))
            'alignments': alignments,
        },
      ),
      nextIndex: index,
    );
  }

  static ({BlockNode block, int nextIndex}) _parseCallout(
    List<String> lines,
    int index,
    RegExpMatch match,
  ) {
    final variant = (match.group(1) ?? 'note').toLowerCase();
    final fold = match.group(2);
    final title = match.group(3)?.trim();
    final body = StringBuffer();
    index++;

    while (index < lines.length && lines[index].trimLeft().startsWith('>')) {
      if (body.isNotEmpty) body.write('\n');
      body.write(lines[index].trimLeft().replaceFirst(RegExp(r'^>\s?'), ''));
      index++;
    }

    return (
      block: BlockNode(
        type: BlockTypes.callout,
        attributes: {
          'variant': variant,
          if (title != null && title.isNotEmpty) 'title': title,
          if (fold != null) 'expanded': fold == '+',
        },
        delta: body.isEmpty ? TextDelta.empty() : _parseInline(body.toString()),
      ),
      nextIndex: index,
    );
  }

  static bool _isTableRow(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || !trimmed.contains('|')) return false;
    // Removing the penultimate column still produces a valid table.
    return _splitTableRow(trimmed).length >= 2 ||
        (trimmed.length > 1 &&
            trimmed.startsWith('|') &&
            trimmed.endsWith('|'));
  }

  static bool _isTableSeparator(String line) {
    final cells = _splitTableRow(line);
    if (cells.isEmpty || (cells.length == 1 && !_isTableRow(line))) {
      return false;
    }
    return cells.every((cell) => _tableSeparatorCellPattern.hasMatch(cell));
  }

  static List<String> _splitTableRow(String line) {
    var trimmed = line.trim();
    if (trimmed.startsWith('|')) trimmed = trimmed.substring(1);
    if (trimmed.endsWith('|') && !_isEscapedAt(trimmed, trimmed.length - 1)) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return _splitUnescapedPipes(trimmed)
        .map(
          (cell) => cell
              .trim()
              .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
              .replaceAll('&#60;', '<')
              .replaceAll('&#96;', '`')
              .replaceAll('&#91;', '[')
              .replaceAll('&#9;', '\t')
              .replaceAll('&#32;', ' ')
              .replaceAll('&#38;', '&'),
        )
        .toList();
  }

  // A literal pipe is escaped on disk. A run of n backslashes immediately
  // before it needs 2n+1 backslashes so the separator stays unambiguous.
  static final _cellPipe = RegExp(r'\\*\|');
  static final _cellEdgeSpace = RegExp(r'^[ \t]+|[ \t]+$');
  static final _breakStart = RegExp(r'<(?=br\s*/?>)', caseSensitive: false);

  static String _encodeCell(String value) => value
      .replaceAll('&#', '&#38;#')
      .replaceAll(_breakStart, '&#60;')
      .replaceAllMapped(
        _cellEdgeSpace,
        (m) => m[0]!.replaceAll(' ', '&#32;').replaceAll('\t', '&#9;'),
      )
      .replaceAll('\n', '<br>')
      .replaceAllMapped(_cellPipe, (m) => r'\' * (m[0]!.length * 2 - 1) + '|');

  static List<String> _splitUnescapedPipes(String input) {
    final cells = <String>[];
    final buffer = StringBuffer();
    var protectedUntil = 0;
    var start = 0;
    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      // Only complete code spans and links can own an unescaped pipe.
      // A half-typed '[' or '`' must not absorb the rest of the row.
      if (i >= protectedUntil &&
          (char == '`' || char == '[') &&
          !_isEscapedAt(input, i)) {
        if (char == '`') {
          final end = _codeSpanEnd(input, i);
          if (end != null) protectedUntil = end;
          while (i + 1 < input.length && input[i + 1] == '`') {
            i++;
          }
        } else if (input.startsWith('[[', i)) {
          final close = input.indexOf(']]', i + 2);
          if (close >= 0) protectedUntil = close + 2;
        } else {
          final link = _tryParseLink(input, i);
          if (link != null) protectedUntil = link.end;
        }
      }
      if (char != '|') continue;
      var j = i;
      while (j > start && input[j - 1] == r'\') {
        j--;
      }
      if ((i - j).isOdd) {
        buffer
          ..write(input.substring(start, j))
          ..write(r'\' * ((i - j) ~/ 2))
          ..write('|');
        start = i + 1;
      } else if (i >= protectedUntil) {
        buffer.write(input.substring(start, i));
        cells.add(buffer.toString());
        buffer.clear();
        start = i + 1;
      }
    }
    cells.add((buffer..write(input.substring(start))).toString());
    return cells;
  }

  static bool _isEscapedAt(String input, int index) {
    var slashCount = 0;
    for (var i = index - 1; i >= 0 && input[i] == '\\'; i--) {
      slashCount++;
    }
    return slashCount.isOdd;
  }

  static String? _parseAlignment(String separatorCell) {
    final starts = separatorCell.startsWith(':');
    final ends = separatorCell.endsWith(':');
    if (starts && ends) return 'center';
    if (ends) return 'right';
    if (starts) return 'left';
    return null;
  }

  static List<String> _normalizeTableRow(List<String> row, int columns) {
    if (row.length == columns) return row;
    if (row.length > columns) return row;
    return [...row, ...List.filled(columns - row.length, '')];
  }

  static String _encodeTableBlock(BlockNode block) {
    final headers = _stringList(block.attributes['headers']);
    final rows = _rowsList(block.attributes['rows']);
    if (headers.isEmpty) return '';
    final alignments = _stringList(block.attributes['alignments']);
    final buffer = StringBuffer()
      ..writeln(_encodeTableRow(headers))
      ..writeln(_encodeTableRow(_separatorCells(headers.length, alignments)));
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) buffer.writeln();
      buffer.write(
        _encodeTableRow(_normalizeTableRow(rows[i], headers.length)),
      );
    }
    return buffer.toString();
  }

  static List<String> _stringList(Object? value) {
    if (value is! Iterable<Object?>) return const [];
    return value.map((item) => item?.toString() ?? '').toList();
  }

  static List<List<String>> _rowsList(Object? value) {
    if (value is! Iterable<Object?>) return const [];
    return value
        .whereType<Iterable<Object?>>()
        .map((row) => row.map((item) => item?.toString() ?? '').toList())
        .toList();
  }

  static List<String> _separatorCells(int count, List<String> alignments) {
    return List.generate(count, (index) {
      final alignment = index < alignments.length ? alignments[index] : null;
      return switch (alignment) {
        'left' => ':---',
        'right' => '---:',
        'center' => ':---:',
        _ => '---',
      };
    });
  }

  static String _encodeTableRow(List<String> cells) {
    final row = cells.map(_encodeCell).join(' | ');
    // Two unfinished spans in different cells can look like one complete
    // span. Disambiguate only such rows, leaving normal markup readable.
    if ((row.contains('`') || row.contains('[')) &&
        _splitUnescapedPipes(row).length != cells.length) {
      final literal = row.replaceAll('`', '&#96;').replaceAll('[', '&#91;');
      return '| $literal |';
    }
    return '| $row |';
  }

  static _LinkToken? _tryParseLink(String input, int index) {
    if (!input.startsWith('[', index) || input.indexOf('](', index + 1) < 0) {
      return null;
    }
    final closeLabel = _balancedClose(input, index, '[', ']');
    if (closeLabel < 0 || !input.startsWith('(', closeLabel + 1)) return null;
    final closeUrl = _balancedClose(input, closeLabel + 1, '(', ')');
    if (closeUrl < 0) return null;
    return _LinkToken(
      label: input.substring(index + 1, closeLabel),
      url: input.substring(closeLabel + 2, closeUrl),
      end: closeUrl + 1,
    );
  }

  static _FormattedToken? _tryParseWikiLink(
    String input,
    int index, {
    required bool embed,
  }) {
    final prefix = embed ? '![[' : '[[';
    if (!input.startsWith(prefix, index)) return null;
    final close = input.indexOf(']]', index + prefix.length);
    if (close < 0) return null;
    final raw = input.substring(index + prefix.length, close);
    if (raw.trim().isEmpty) return null;
    final separator = raw.indexOf('|');
    final target = separator >= 0
        ? raw.substring(0, separator).trim()
        : raw.trim();
    final label = separator >= 0 ? raw.substring(separator + 1).trim() : target;
    if (target.isEmpty) return null;
    return _FormattedToken(
      op: TextOp(
        label.isEmpty ? target : label,
        attributes: InlineAttributes(
          wikiLink: target,
          embed: embed ? true : null,
        ),
      ),
      end: close + 2,
    );
  }

  static _FormattedToken? _tryParseFootnote(String input, int index) {
    if (!input.startsWith('[^', index)) return null;
    final close = input.indexOf(']', index + 2);
    if (close < 0) return null;
    final id = input.substring(index + 2, close).trim();
    if (id.isEmpty || id.contains('\n')) return null;
    return _FormattedToken(
      op: TextOp('[^$id]', attributes: InlineAttributes(footnote: id)),
      end: close + 1,
    );
  }

  static _FormattedToken? _tryParseTag(String input, int index) {
    if (!input.startsWith('#', index)) return null;
    if (index > 0 && _isTagBodyRune(input.codeUnitAt(index - 1))) {
      return null;
    }
    final start = index + 1;
    if (start >= input.length || !_isTagBodyRune(input.codeUnitAt(start))) {
      return null;
    }
    var end = start;
    while (end < input.length && _isTagBodyRune(input.codeUnitAt(end))) {
      end++;
    }
    final tag = input.substring(start, end);
    if (!tag.contains(RegExp(r'[A-Za-z_]'))) return null;
    return _FormattedToken(op: TagOp(tag), end: end);
  }

  static bool _isTagBodyRune(int codeUnit) {
    return (codeUnit >= 0x30 && codeUnit <= 0x39) ||
        (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
        (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
        codeUnit == 0x2D ||
        codeUnit == 0x2F ||
        codeUnit == 0x5F;
  }

  static int _balancedClose(String text, int start, String open, String close) {
    var depth = 1;
    for (var i = start + 1; i < text.length; i++) {
      if (text[i] == r'\') {
        i++;
        continue;
      }
      if (text[i] == open) depth++;
      if (text[i] == close && --depth == 0) return i;
    }
    return -1;
  }

  static int? _codeSpanEnd(String input, int start) {
    final opener = _backticks.matchAsPrefix(input, start)!;
    final width = opener.end - start;
    for (final run in _backticks.allMatches(input, opener.end)) {
      if (run.end - run.start == width) return run.end;
    }
    return null;
  }

  static Iterable<DeltaOp> _styled(
    String inner,
    InlineAttributes style,
    int depth,
  ) {
    final runs = _parseInline(inner, depth + 1);
    if (runs.ops.any((op) => op is! TextOp)) {
      return [TextOp(inner, attributes: style)];
    }
    return runs.ops.whereType<TextOp>().map((op) {
      return TextOp(
        op.text,
        attributes: op.attributes.copyWith(
          bold: style.bold,
          italic: style.italic,
          strikethrough: style.strikethrough,
          highlight: style.highlight,
          link: style.link,
        ),
      );
    });
  }

  static const _styles = {
    '***': InlineAttributes(bold: true, italic: true),
    '**': InlineAttributes(bold: true),
    '__': InlineAttributes(bold: true),
    '~~': InlineAttributes(strikethrough: true),
    '==': InlineAttributes(highlight: true),
    '*': InlineAttributes(italic: true),
    '_': InlineAttributes(italic: true),
  };
  static final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static ({Iterable<DeltaOp> ops, int end})? _tryParseDelimited(
    String input,
    int index,
    int depth,
  ) {
    if (input[index] == '`') {
      final end = _codeSpanEnd(input, index);
      final width = _backticks.matchAsPrefix(input, index)!.end - index;
      if (end == null) {
        return (
          ops: [TextOp(input.substring(index, index + width))],
          end: index + width,
        );
      }
      var text = input.substring(index + width, end - width);
      if (text.startsWith(' ') &&
          text.endsWith(' ') &&
          text.trim().isNotEmpty) {
        text = text.substring(1, text.length - 1);
      }
      return (
        ops: [
          TextOp(text, attributes: const InlineAttributes(inlineCode: true)),
        ],
        end: end,
      );
    }
    if (input[index] == '_' && index > 0 && _word.hasMatch(input[index - 1])) {
      return null;
    }
    for (final entry in _styles.entries) {
      final marker = entry.key;
      if (!input.startsWith(marker, index)) continue;
      final start = index + marker.length;
      var close = -1;
      for (var i = start; i < input.length; i++) {
        if (input[i] == r'\') {
          i++;
          continue;
        }
        if (input[i] == '`') {
          final end =
              _codeSpanEnd(input, i) ?? _backticks.matchAsPrefix(input, i)!.end;
          i = end - 1;
          continue;
        }
        if (input[i] == '[') {
          final link = _tryParseLink(input, i);
          if (link != null) {
            i = link.end - 1;
            continue;
          }
        }
        if (!input.startsWith(marker, i)) continue;
        if (marker.startsWith('_') &&
            i + marker.length < input.length &&
            _word.hasMatch(input[i + marker.length])) {
          continue;
        }
        close = i;
        break;
      }
      if (close <= start) return null;
      // In **bold *italic*** the first closing star belongs to the inner run.
      if (marker.length == 2 &&
          input.startsWith(marker + marker[0], close) &&
          input.substring(start, close).contains(marker[0])) {
        close++;
      }
      return (
        ops: _styled(input.substring(start, close), entry.value, depth),
        end: close + marker.length,
      );
    }
    return null;
  }

  static int _nextInlineMarker(String input, int start) {
    var next = input.length;
    for (final marker in const [
      '\\',
      '{{',
      '![[',
      '[[',
      '[^',
      '[',
      '#',
      '***',
      '**',
      '~~',
      '==',
      '`',
      '_',
      '*',
    ]) {
      final found = input.indexOf(marker, start);
      if (found >= 0 && found < next) next = found;
    }
    return next;
  }
}

/// Severity for Markdown source-fidelity diagnostics.
enum BlockMarkdownFidelitySeverity {
  /// Informational note. The source is still preserved.
  info,

  /// Source output changed during decode/encode and should be reviewed.
  warning,
}

/// Category for a Markdown source-fidelity diagnostic.
enum BlockMarkdownFidelityIssueKind {
  /// Unsupported Markdown was preserved as an explicit raw Markdown block.
  rawPreserved,

  /// Source preservation kept Markdown that normalized encoding would rewrite.
  sourcePreserved,

  /// Re-encoding changed the Markdown string compared with normalized input.
  normalizedSource,
}

/// One source-fidelity diagnostic produced by [BlockMarkdownCodec.inspect].
final class BlockMarkdownFidelityIssue {
  /// Creates a Markdown source-fidelity diagnostic.
  const BlockMarkdownFidelityIssue({
    required this.kind,
    required this.severity,
    required this.message,
    this.rawKind,
    this.startLine,
    this.endLine,
  });

  /// The issue category.
  final BlockMarkdownFidelityIssueKind kind;

  /// The issue severity.
  final BlockMarkdownFidelitySeverity severity;

  /// Human-readable diagnostic message.
  final String message;

  /// Raw Markdown subtype when this issue describes raw preservation.
  final String? rawKind;

  /// One-based source start line when the diagnostic maps to a source span.
  final int? startLine;

  /// One-based inclusive source end line when the diagnostic maps to a source
  /// span.
  final int? endLine;
}

/// Source-fidelity summary for a Markdown decode/encode cycle.
final class BlockMarkdownFidelityReport {
  /// Creates a Markdown source-fidelity summary.
  const BlockMarkdownFidelityReport({
    required this.originalMarkdown,
    required this.encodedMarkdown,
    required this.normalizedMarkdown,
    required this.roundTripsExactly,
    required this.normalizedRoundTripsExactly,
    required this.blockCount,
    required this.sourceBackedBlockCount,
    required this.preservedSourceBlockCount,
    required this.changedSourceBlockCount,
    required this.rawMarkdownBlockCount,
    required this.rawMarkdownKinds,
    required this.issues,
  });

  /// Original input including all whitespace and physical line endings.
  final String originalMarkdown;

  /// Markdown produced after decode/encode.
  ///
  /// This is the source-preserving output used by [BlockMarkdownCodec.encode].
  final String encodedMarkdown;

  /// Markdown produced by normalized semantic encoding without source reuse.
  final String normalizedMarkdown;

  /// Whether [encodedMarkdown] exactly matches [originalMarkdown].
  final bool roundTripsExactly;

  /// Whether [normalizedMarkdown] exactly matches [originalMarkdown].
  final bool normalizedRoundTripsExactly;

  /// Number of flattened document blocks produced by decoding.
  final int blockCount;

  /// Number of blocks that carry original source metadata.
  final int sourceBackedBlockCount;

  /// Number of source-backed blocks currently emitted from original source.
  final int preservedSourceBlockCount;

  /// Number of source-backed blocks whose semantic content changed since
  /// decode.
  final int changedSourceBlockCount;

  /// Number of preserved raw Markdown blocks.
  final int rawMarkdownBlockCount;

  /// Preserved raw Markdown counts by raw kind.
  final Map<String, int> rawMarkdownKinds;

  /// Diagnostics from the inspection pass.
  final List<BlockMarkdownFidelityIssue> issues;

  /// Whether the report contains any warning.
  bool get hasWarnings => issues.any(
    (issue) => issue.severity == BlockMarkdownFidelitySeverity.warning,
  );
}

final class _FormattedToken {
  const _FormattedToken({required this.op, required this.end});

  final DeltaOp op;
  final int end;
}

final class _LinkToken {
  const _LinkToken({required this.label, required this.url, required this.end});

  final String label;
  final String url;
  final int end;
}
