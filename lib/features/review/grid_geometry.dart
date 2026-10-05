import 'dart:ui';

/// The linear Review Set indices whose tile intersects [rect], for a grid of
/// [columnCount] columns of square [tileExtent] tiles laid out row-major —
/// the same layout `GridView`'s `SliverGridDelegateWithFixedCrossAxisCount`
/// uses, which is what makes this exact rather than approximate.
///
/// [rect] needn't be normalised — a rubber-band drag that moved up or left
/// of its start point is handled the same as one that didn't. The result is
/// always clamped to `0..itemCount-1`, so a band dragged past a short last
/// row, or past the Review Set's end entirely, never returns a dangling
/// index.
Set<int> indicesInRect(
  Rect rect, {
  required int columnCount,
  required double tileExtent,
  required int itemCount,
}) {
  if (itemCount <= 0) return const {};

  final left = rect.left < rect.right ? rect.left : rect.right;
  final right = rect.left < rect.right ? rect.right : rect.left;
  final top = rect.top < rect.bottom ? rect.top : rect.bottom;
  final bottom = rect.top < rect.bottom ? rect.bottom : rect.top;
  if (right <= left || bottom <= top) return const {};

  final lastIndex = itemCount - 1;
  final lastRow = lastIndex ~/ columnCount;

  final firstRow = (top / tileExtent).floor().clamp(0, lastRow);
  final endRow = (bottom / tileExtent).ceil() - 1;
  final clampedEndRow = endRow.clamp(0, lastRow);
  if (clampedEndRow < firstRow) return const {};

  final firstCol = (left / tileExtent).floor().clamp(0, columnCount - 1);
  final endCol = (right / tileExtent).ceil() - 1;
  final clampedEndCol = endCol.clamp(0, columnCount - 1);
  if (clampedEndCol < firstCol) return const {};

  final indices = <int>{};
  for (var row = firstRow; row <= clampedEndRow; row++) {
    for (var col = firstCol; col <= clampedEndCol; col++) {
      final index = row * columnCount + col;
      if (index <= lastIndex) indices.add(index);
    }
  }
  return indices;
}
