import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/review/grid_geometry.dart';

void main() {
  // A 5-column grid of 100x100 tiles holding 23 Assets: rows 0-3 are full
  // (indices 0-19), row 4 only has indices 20, 21, 22 in columns 0-2.
  const columnCount = 5;
  const tileExtent = 100.0;
  const itemCount = 23;

  Set<int> rect(double left, double top, double right, double bottom) =>
      indicesInRect(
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
    expect(rect(0, 400, 500, 500), {
      20,
      21,
      22,
    }, reason: 'row 4 has no columns 3 or 4');
  });

  test('a zero-width rect selects nothing', () {
    expect(rect(100, 0, 100, 200), isEmpty);
  });

  test('a zero-height rect selects nothing', () {
    expect(rect(0, 100, 200, 100), isEmpty);
  });

  test(
    'an unnormalised rect (dragged up-left) behaves like its normalised form',
    () {
      // Rect.fromLTRB with left > right / top > bottom, as a raw drag gesture
      // might hand in before any normalisation.
      final inverted = indicesInRect(
        const Rect.fromLTRB(180, 180, 120, 120),
        columnCount: columnCount,
        tileExtent: tileExtent,
        itemCount: itemCount,
      );
      expect(inverted, {6});
    },
  );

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

  group('indexAtPoint', () {
    int index(double dx, double dy) => indexAtPoint(
      Offset(dx, dy),
      columnCount: columnCount,
      tileExtent: tileExtent,
      itemCount: itemCount,
    );

    test('a point inside a tile resolves to that tile', () {
      expect(index(150, 150), 6); // row 1, col 1
    });

    test('a point above/left of the grid clamps to row/col zero', () {
      expect(index(-50, -50), 0);
    });

    test('a point past the last full row clamps to the last row', () {
      // Row 4 only has columns 0-2 (indices 20-22); column 4 would be index
      // 24, past itemCount, so it clamps to the last real index instead.
      expect(index(450, 450), 22);
    });

    test('a point past the right edge clamps to the last column', () {
      expect(index(10000, 50), 4); // row 0, last column
    });

    test('an empty Review Set resolves to index zero rather than throwing', () {
      expect(
        indexAtPoint(
          const Offset(50, 50),
          columnCount: columnCount,
          tileExtent: tileExtent,
          itemCount: 0,
        ),
        0,
      );
    });
  });

  group('selectionGestureFor', () {
    test('meta held toggles, regardless of shift', () {
      expect(
        selectionGestureFor(isMetaPressed: true, isShiftPressed: false),
        SelectionGesture.toggle,
      );
      expect(
        selectionGestureFor(isMetaPressed: true, isShiftPressed: true),
        SelectionGesture.toggle,
      );
    });

    test('shift alone extends', () {
      expect(
        selectionGestureFor(isMetaPressed: false, isShiftPressed: true),
        SelectionGesture.extend,
      );
    });

    test('no modifier replaces', () {
      expect(
        selectionGestureFor(isMetaPressed: false, isShiftPressed: false),
        SelectionGesture.replace,
      );
    });
  });
}
