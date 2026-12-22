# VT-114 checkpoints

## 2026-12-21 · VT-385 · Markdown save and focus

### Scope

Keep split-pane typing in the active editor, keep tabbed cells visible and expose folded comments and simple link definitions to the keyboard. Preserve table contents and Markdown formatting after reopening.

### Measured

The first 22 codec cases reproduced 18 failures. Two unfinished markup delimiters in neighboring cells also merged values into one column. The writer now disambiguates those rows, keeps extra columns and distinguishes line breaks from a literal break tag.

### Verification

All 991 package tests passed and package analysis reported no issues. The host tested both directions between panes, forward and reverse Tab in a 240 px editor and balanced destinations in the source map. The 95-file replay kept unchanged files byte-identical and retained text, attributes and block types in 9,097 individual edits. Full reference-style links in prose remain literal.

## 2026-12-21 · File comments and inline code

### Scope

Use the existing raw Markdown controller and document history when opening a comment. Restrict the compact label and rounded inline code to the file layout. Leave other raw blocks and embedded rich text unchanged.

### Measured result

A SPECKIT marker in a 744 px file view uses 30 logical pixels at rest and during editing, down from 113. A long label wraps at 280 px and 150% text size. Unfinished or mixed source stays visible. Completing a delimiter in the full source field keeps keyboard focus until blur.

### Verification

All 963 package tests passed and package analysis was clean. Coverage includes opening comments by pointer and keyboard, editing, undo, redo, read-only wrapping and the raw fallback. The paint test checks each fragment of a wrapped inline code run following a variable and a tag against the paragraph’s own selection boxes. The desktop suite passed 265 visual and interaction tests in both themes.

## 2026-12-18 · Markdown editor controls and block presentation

### Scope

CodeForge opts into Markdown-only controls. A file toolbar offers bold, italic, strike, inline code, highlight and inline links. The overflow menu exposes remaining tools in narrow panes. Rich-text clients retain underline, color and alignment. Default color clears the attribute. The inline form owns its text controller until unmount, follows the selection and returns focus to the document. Unique heading fragments replace ephemeral paragraph IDs in the file menu. The block menu scrolls and uses a Back row where submenus cannot fit.

### Measured result

A 280 px pane keeps the grip in the page inset and table controls inside the split. At 320 and 383 px tall the action menu opens without an invalid clamp. An empty diagram has one message. A one-line formula in the narrow Mac window occupied about 140 px while editing, down from 388 px. Callouts span the column and titles wrap without introducing extra Markdown lines.

### Verification

952 package tests passed and package analysis was clean. Coverage includes foreground and background reset across undo and redo, ambiguous and multilingual headings, narrow conversion menus and the updated diagram baseline. The host visual suite measures table bounds and tests Apply, Cancel, Enter and Escape at 280 and 520 px. See the desktop VT-114 review in specs/108-markdown-block-editor for macOS window captures.

## 2026-12-18 · Compact destination popup

### Scope

Keep Link, Image, File, Video and YouTube attached to the slash. Remove the repeating heading, move file selection inside the address field and keep optional labels available on demand.

### Measured result

The initial popup shrank from 348 × 191 to 312 × 86 logical pixels at the standard desktop scale. The list and address popup now share the same width. The expanded fields use the same text inset. Editing opens both fields.

### Verification

All 946 package tests and 251 desktop visual and interaction tests passed. The host checks alignment, the upper and lower placement, large text, keyboard label entry and both themes. Picker behavior used a substitute. The macOS file sheet and physical input remain untested.

## 2026-12-18 · Reference commands and table input

### Scope

The command audit found five unusable reference blocks and a table that swallowed typing before the first click. Collect and validate the target before touching the document. Let the host pick and open files. Keep the restricted host and existing inline links unchanged.

### Measured result

The desktop audit exercised 25 insertions from both an empty line and a sentence, 10 conversions, Duplicate and Delete. A fresh file editor reopened all five new reference types with their original destinations. A second pass restored the pre-command Markdown and then the confirmed result in all 62 scenarios. In both insertion contexts, immediate table typing appeared in the first body cell and the saved Markdown.

### Verification

All 946 package tests passed, including seven new reference codec checks. Package analysis passed. The host supplies light and dark checks covering validation, picker cancellation, edit, reopen, open callbacks and typing after table insertion. The host picker tests use a substitute platform implementation. No external players were launched.

## 2026-12-18 · Slash menu

### Scope

Use the editor popup and host colors for compact rows. Preserve the registry, the restricted host allowlist and the existing document transaction. Separate insertions from conversion and destructive actions.

### Measured result

The macOS profile app in a 1360 × 935 window showed 11 full commands in the first view, up from six. In the split editor, the inline menu moved from the paragraph margin to the typed slash, 160 px to the right. Filtering above a lower line to `/h2` reduced the gap from roughly 150 px to 6 px. Typing `/todo` after prose now offers a new task first and keeps conversion available below it.

### Verification

All 939 package tests passed, including 31 slash tests. The new checks cover ordering, hints, filtering, Tab, undo, explicit conversion, restricted hosts, stationary mouse behavior, Home and End, and edits before a pending scroll completes. Package analysis passed. The host checks cover packaged fonts, pane boundaries and a resize at 150% text scale. The macOS window captures use disposable notes and synthetic input. Physical keyboard and VoiceOver testing remain open.

## 2026-12-18 · Live table reordering

### Scope

The old grip accumulated 28 px steps without showing a destination. During a native pointer cancellation, Flutter delivered a pan end and the editor tried to remove a value from a fixed-length dimensions list. This could leave an apparent reorder on screen without updating the document.

### Measured result

Five new tests failed on the original implementation. All five now pass. The moving band follows the pointer and adjacent cells change places at the measured midpoint of each neighbor. The editor keeps its original document until release. The saved dimensions and the visual order use the same index mapping.

### Verification

All 930 package tests and analysis passed. Two of the new tests use the real editor controller to move unequal rows or columns in reverse, verify sparse dimensions and alignment, then undo. Four host tests cover the serialized file before, during and after a move and after undo, in both themes. Pointer cancellation, Escape and returning to the start produce no move.

## 2026-12-18 · Table hover and tooltips

### Scope

Review header and body hover, focus while moving between cells, row and column controls, and the action tooltip in both workbench themes.

### Measured result

The old hover was fully opaque. The new foreground overlay uses 6.5% opacity and keeps the header visible. A 32 px gap accommodates the 26 px column toolbar and 24 px append button. The host previously measured the add-column button 22 px inside the heading. It now clears the heading in both themes.

### Verification

923 package tests and package analysis passed. The host passes the dark and light pointer sequences, including focus retention in the package, delete tint, tooltip surface and pointer exit. The rest of the host matrix passed 353 CodeForge tests, 98 visual and layout checks and 219 IDE tests with one skip.

## 2026-12-18 · Visual regression review

### Scope

Exercise wrapping at fractional font advances and check inline link contrast in the host themes. The initial sample had short lines and did not expose a wrap at the caret margin.

### Measured result

On Flutter 3.41.6 the syntax overlay could fit an extra glyph. Matching the editor's 2 px cursor plus 1 px gap reduced cases with selection drift from 31 of 84 to zero. The host dark link contrast changed from 3.88 to 4.96 against the page. Light stayed at 5.39.

### Verification

All 921 package tests passed with a six-glyph wrap boundary in the narrow fence test. Package analysis was clean. The host replay passed ten image comparisons and 84 wrap checks. The old selection and dark link images failed the comparison as expected.

## 2026-12-18 · File typography

### Scope

Start from 46548da, the merge of the previous editor work. Opt in through the file theme. Keep embedded defaults, the codec, document history and keyboard bindings intact.

### Measured result

At normal scale the previous Compact layout placed three second-column labels at 16.2, 32.4 and 24.3 px. The new 14 px Geist Mono sample puts each at 33.6 px, with the third column at 100.8 px. The editable caret rounded to 34 and 101 px. A click on the second row selected the expected UTF-16 offset. The host checked both densities at 446 and 624 px, at normal and 125% scaling.

### Verification

From packages/block_editor, `flutter test --no-pub -r expanded` passed 921 tests including the existing document golden, both modes of a narrow fence and split syntax spans. `flutter analyze --no-pub` reported no issues. The host visual review used real Geist assets. No font aliases are required by the new layout tests.

# VT-340 checkpoints

## 2026-12-16 · Document integrity and authoring

### Scope

Start at b83df2a. Recover the block features from the parked a278393 work, keeping the released host callbacks and image renderer. Retain Flutter ListView, omit the experimental sliver, deferred table/code swap, trace tooling and agent transport. Keep the library independent of CodeForge.

### Measured result

- The original editing probe passed 35/35 cases. The 20 fidelity fixtures and 95 Markdown files from the host audit survived two passes exactly. No false positives from inspect.
- Editing the middle paragraph then encoding took 0.217, 0.639 and 4.115 ms median at 100, 1,000 and 5,000 blocks. The same audit workload previously took 0.819, 5.021 and 21.072 ms. These are local Flutter test timings for encoding alone, five warmups and thirty samples per size. Every result matched a direct source splice.
- The released plan surface already had a four-pixel difference on this machine. The recovered document typography and chrome changed 239,205 pixels (22.15%). Inspected both renders at 900 × 1,200 before refreshing the single plan image. Code now uses a 14.5 mono size, hides line numbers by default and reveals controls on hover. Tables have quieter borders and bands. Headings, the list and diagram remain visible without overlap.

### Verification and next checkpoint

From packages/block_editor run `flutter test --no-pub`, `flutter analyze --no-pub` and `flutter test --no-pub -r expanded tool/markdown_performance_test.dart`. The first integration run passed 872 tests with only the intended golden change outstanding. The separate source-integrity suite then passed 25 tests and the refreshed golden passed. Re-run the complete suite after input, reveal and marker checks.

## 2026-12-16 · Narrow panes and output spans

### Scope

A native host smoke exposed inverted width bounds when a split pane was narrower than its code or callout minimum. Bound preferred content widths by the incoming constraints. Expose onBlockEncoded so a host can track the exact current root ranges during normalization and structural edits.

### Measured result

The narrow cases passed at widths 80, 112 and 150 in both modes. Changed and inserted root slices matched their raw UTF-16 offsets including CRLF. The refreshed plan golden remained unchanged.

### Verification and next checkpoint

The targeted run of narrow_content_test.dart, source_integrity_test.dart and markdown_document_surface_golden_test.dart passed 33 tests. Follow up with the host profile run.

## 2026-12-16 · Input lifecycle and table layout

### Scope

Keep focus and IME pre-edits with the active field, route embedded undo through the document, and open collapsed parents during navigation. Move table controls to a follower overlay with fallback placement at the screen edge. Keep live headings and recycled rows current.

### Measured result

The flush-grid test measures a one-pixel border, identical grid bounds on hover and focus, and reachable controls at the window edge. Widget tests exercise delayed platform composition, table undo and redo, marker dismissal, collapsed heading reveal, rapid navigation and disposal. The host retains responsibility for native input and save checks.

### Verification and next checkpoint

The complete packages/block_editor suite passed 912 tests with the single refreshed golden, and flutter analyze --no-pub reported no issues. Recheck cancellation, source changes and cross-package use before handoff.

## 2026-12-16 · Final library checks

### Scope

Delay recording IME history until commit, retain literal trailing spaces across reload, preserve one-column tables, update generated contents links on heading changes and move action-menu items within their actual sibling list. The table overlay leaves the grid in normal flow. Document undo handles embedded field edits and the host can observe active pre-edits.

### Measured result

The full package run passed 918 tests. The 35 original editing probes and the 20-fixture, 95-file Markdown audit passed separately. The refreshed plan golden passed at its existing comparison tolerance. No upstream application-specific files or native transport are included.

### Verification and handoff

Ran flutter test --no-pub -r expanded and flutter analyze --no-pub in packages/block_editor. Analyzer clean. Host integration and physical input-method checks belong in the consuming desktop app. The integration guide describes callback spans, composition, replacement and immutable source caching.
