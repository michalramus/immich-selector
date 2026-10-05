import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/review/review_screen.dart';

void main() {
  const viewport = Size(400, 200);

  test('scale 1 is the identity, regardless of viewport', () {
    expect(centeredZoomMatrix(1, viewport), Matrix4.identity());
  });

  test('the viewport centre maps to itself at any scale', () {
    final matrix = centeredZoomMatrix(4, viewport);
    expect(
      MatrixUtils.transformPoint(matrix, const Offset(200, 100)),
      const Offset(200, 100),
    );
  });

  test('a corner moves away from centre, proportional to scale', () {
    final matrix = centeredZoomMatrix(2, viewport);
    // Distance from centre (200, 100) doubles: new point is centre minus
    // twice the old offset, i.e. (200 - 400, 100 - 200).
    expect(
      MatrixUtils.transformPoint(matrix, Offset.zero),
      const Offset(-200, -100),
    );
  });

  test('falls back to a plain scale when the viewport is not yet known', () {
    expect(
      centeredZoomMatrix(2, null),
      Matrix4.identity()..scaleByDouble(2, 2, 2, 1),
    );
  });

  test('falls back to a plain scale for a degenerate (zero-size) viewport', () {
    expect(
      centeredZoomMatrix(2, Size.zero),
      Matrix4.identity()..scaleByDouble(2, 2, 2, 1),
    );
  });
}
