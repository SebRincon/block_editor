/// Index of an item after removing [from] and inserting it at [to].
/// Swapping the arguments gives the source index for a visual slot.
int movedTableIndex(int index, int from, int to) {
  if (index == from) return to;
  if (from < index && index <= to) return index - 1;
  if (to <= index && index < from) return index + 1;
  return index;
}

/// Keep custom sizes attached to the same content in the preview and model.
Map<int, double> movedTableDimensions(
  Map<int, double> sizes,
  int from,
  int to,
  int length,
) => {
  for (final entry in sizes.entries)
    if (entry.key >= 0 && entry.key < length)
      movedTableIndex(entry.key, from, to): entry.value,
};
