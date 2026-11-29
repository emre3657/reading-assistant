import 'dart:math' as math;
import 'dart:ui';

class CropQuad {
  const CropQuad(
    this.topLeft,
    this.topRight,
    this.bottomRight,
    this.bottomLeft,
  );

  const CropQuad.full()
    : this(
        Offset.zero,
        const Offset(1, 0),
        const Offset(1, 1),
        const Offset(0, 1),
      );

  factory CropQuad.fromRect(Rect rect) =>
      CropQuad(rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft);

  final Offset topLeft;
  final Offset topRight;
  final Offset bottomRight;
  final Offset bottomLeft;

  List<Offset> get points => [topLeft, topRight, bottomRight, bottomLeft];

  CropQuad withPoint(int index, Offset point) {
    final p = points..[index] = point;
    return CropQuad(p[0], p[1], p[2], p[3]);
  }

  bool get isValid {
    final p = points;
    if (p.any(
      (v) =>
          !v.dx.isFinite ||
          !v.dy.isFinite ||
          v.dx < 0 ||
          v.dx > 1 ||
          v.dy < 0 ||
          v.dy > 1,
    )) {
      return false;
    }
    if (topLeft.dx >= topRight.dx ||
        bottomLeft.dx >= bottomRight.dx ||
        topLeft.dy >= bottomLeft.dy ||
        topRight.dy >= bottomRight.dy) {
      return false;
    }
    for (var i = 0; i < 4; i++) {
      final a = p[(i + 1) % 4] - p[i];
      final b = p[(i + 2) % 4] - p[(i + 1) % 4];
      if (a.dx * b.dy - a.dy * b.dx <= 0.0001) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is CropQuad &&
      topLeft == other.topLeft &&
      topRight == other.topRight &&
      bottomRight == other.bottomRight &&
      bottomLeft == other.bottomLeft;

  @override
  int get hashCode => Object.hash(topLeft, topRight, bottomRight, bottomLeft);
}

/// Maps the unit output rectangle to the source quadrilateral.
class CropHomography {
  CropHomography(CropQuad quad) {
    if (!quad.isValid) throw ArgumentError.value(quad, 'quad');
    final p0 = quad.topLeft;
    final p1 = quad.topRight;
    final p2 = quad.bottomRight;
    final p3 = quad.bottomLeft;
    final dx1 = p1.dx - p2.dx;
    final dx2 = p3.dx - p2.dx;
    final dx3 = p0.dx - p1.dx + p2.dx - p3.dx;
    final dy1 = p1.dy - p2.dy;
    final dy2 = p3.dy - p2.dy;
    final dy3 = p0.dy - p1.dy + p2.dy - p3.dy;
    final determinant = dx1 * dy2 - dx2 * dy1;
    if (determinant.abs() < 1e-12) {
      throw ArgumentError.value(quad, 'quad', 'Singular quadrilateral');
    }
    _g = (dx3 * dy2 - dx2 * dy3) / determinant;
    _h = (dx1 * dy3 - dx3 * dy1) / determinant;
    _a = p1.dx - p0.dx + _g * p1.dx;
    _b = p3.dx - p0.dx + _h * p3.dx;
    _c = p0.dx;
    _d = p1.dy - p0.dy + _g * p1.dy;
    _e = p3.dy - p0.dy + _h * p3.dy;
    _f = p0.dy;
  }

  late final double _a, _b, _c, _d, _e, _f, _g, _h;

  Offset map(double u, double v) {
    final divisor = _g * u + _h * v + 1;
    return Offset(
      (_a * u + _b * v + _c) / divisor,
      (_d * u + _e * v + _f) / divisor,
    );
  }
}

Size cropOutputSize(CropQuad quad, int width, int height) {
  double length(Offset a, Offset b) => math.sqrt(
    math.pow((a.dx - b.dx) * width, 2) + math.pow((a.dy - b.dy) * height, 2),
  );
  final w =
      ((length(quad.topLeft, quad.topRight) +
                  length(quad.bottomLeft, quad.bottomRight)) /
              2)
          .round();
  final h =
      ((length(quad.topLeft, quad.bottomLeft) +
                  length(quad.topRight, quad.bottomRight)) /
              2)
          .round();
  if (w < 2 || h < 2) throw ArgumentError('Crop is too small');
  return Size(w.toDouble(), h.toDouble());
}
