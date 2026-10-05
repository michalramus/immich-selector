import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/review/grid_geometry.dart';

void main() {
  // A 5-column grid of 100x100 tiles holding 23 Assets: rows 0-3 are full
  // (indices 0-19), row 4 only has indices 20, 21, 22 in columns 0-2.
  const columnCount = 5;
  const tileExtent = 100.0;
  const itemCount = 23;

  Set<int> rect(double left, double top, double right, double bottom) => indicesInRect(
    Rect.fromLTRB(left, top, right, bottom),
    columnCount: columnCount,
    tileExtent: tileExtent,
    itemCount: itemCount,
  );

  test('a rect fully inside one tile selects just that tile', () {
    expect(rect(120, 120, 180, 180), {6}); // row 1, col 1
  });

  test('a rect spanning one whole row selects every tile in it', () {
    expect(rect(0, 100, 500, 200), {5, 6, 7, 8, 9}); // row 1
  });

  test('a rect partially covering a row selects only the tiles it touches', () {
    expect(rect(50, 0, 250, 100), {0, 1, 2}); // row 0, cols 0-2 touched
  });

  test('a rect past the Review Set\'s end clamps to the last real index', () {
    expect(rect(0, 400, 500, 500), {20, 21, 22}, reason: 'row 4 has no columns 3 or 4');
  });

  test('a zero-width rect selects nothing', () {
    expect(rect(100, 0, 100, 200), isEmpty);
  });

  test('a zero-height rect selects nothing', () {
    expect(rect(0, 100, 200, 100), isEmpty);
  });

  test('an unnormalised rect (dragged up-left) behaves like its normalised form', () {
    // Rect.fromLTRB with left > right / top > bottom, as a raw drag gesture
    // might hand in before any normalisation.
    final inverted = indicesInRect(
      const Rect.fromLTRB(180, 180, 120, 120),
      columnCount: columnCount,
      tileExtent: tileExtent,
      itemCount: itemCount,
    );
    expect(inverted, {6});
  });

  test('an empty Review Set selects nothing', () {
    expect(
      indicesInRect(
        const Rect.fromLTRB(0, 0, 500, 500),
        columnCount: columnCount,
        tileExtent: tileExtent,
        itemCount: 0,
      ),
      isEmpty,
    );
  });
}
