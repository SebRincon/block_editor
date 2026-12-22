# VT-114 Markdown file typography

- [x] VT-385 · Preserve table values, list markers, inline styles and fence boundaries after an edit. Test keyboard access to compact source, cell visibility and focus transfers across editors.

- [x] Show standalone HTML comments in compact rows, preserve source editing and verify inline code backgrounds after wrapping.

- [x] Match the file toolbar and action menu to Markdown persistence. Verify selection popups, both color resets, heading identity and narrow or short panes.
- [x] Check code, diagram, math, table, outline, disclosure, callout and reference presentation against the native app.

- [x] Keep insert and edit popups compact, preserve their anchor in a narrow pane and check optional text with keyboard navigation.

- [x] Collect destinations before confirming Link, Image, Video, File and YouTube. Preserve editable cards across Markdown reloads and focus the first body cell of a new table.

- [x] Make the slash menu easier to scan, anchor it beside the typed slash and verify insertion, conversion and keyboard selection in a split editor.

- [x] Preview row and column moves in the grid and commit once on drop. Exercise unequal dimensions, cancellation and undo.

- [x] Keep hover distinct from cell focus, protect neighboring text and align the tooltip surface with the editor toolbar.

- [x] Review wrapped selection and link contrast in the actual host color schemes.

- [x] Separate standalone file layout from embedded document defaults.
- [x] Align lists, space adjacent blocks and tune table, quote and fence surfaces.
- [x] Share tab advances across syntax, editing and read-only selection.
- [x] Check package tests, real-font host geometry and the [verification record](checkpoints.md).

# VT-340 Markdown editor

Tracking the block_editor work against b83df2a for the vten.ai editor. See
[verification checkpoints](checkpoints.md) and the [host contract](docs/markdown-wysiwyg-integration.md).

- [x] Recover the editing, structure and chrome changes from a278393 while keeping host-managed images, paste hooks, slash restrictions and the standard Flutter list.
- [x] Address history, Unicode, protected joins and round-trip failures from the audit. Record a repeatable serialization measurement.
- [x] Exercise IME lifecycle, selection, reveal and agent-marker behavior together with editable tables and toggles.
- [x] Run the complete package suite and analyzer, then record the guided review.
