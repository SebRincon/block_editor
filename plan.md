# VT-340 Markdown editor

Tracking the block_editor work against b83df2a for the vten.ai editor. See
[verification checkpoints](checkpoints.md) and the [host contract](docs/markdown-wysiwyg-integration.md).

- [x] Recover the editing, structure and chrome changes from a278393 while keeping host-managed images, paste hooks, slash restrictions and the standard Flutter list.
- [x] Address history, Unicode, protected joins and round-trip failures from the audit. Record a repeatable serialization measurement.
- [x] Exercise IME lifecycle, selection, reveal and agent-marker behavior together with editable tables and toggles.
- [x] Run the complete package suite and analyzer, then record the guided review.
