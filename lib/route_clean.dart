import 'dart:math' as math;

/// "Clean up line": straight parts straightened (Douglas-Peucker), then
/// curves rounded (Chaikin). Works on screen-ish x/y points.
List<math.Point<double>> cleanUpLine(List<math.Point<double>> pts, {double tolerance = 10, int rounds = 4}) {
  if (pts.length < 3) return [...pts];
  var simple = _rdp(_average(_resample(pts, 6), 4), tolerance);
  for (var r = 0; r < rounds; r++) {
    if (simple.length < 3) break;
    final out = <math.Point<double>>[simple.first];
    for (var i = 0; i < simple.length - 1; i++) {
      final a = simple[i], b = simple[i + 1];
      out.add(math.Point(a.x * 0.75 + b.x * 0.25, a.y * 0.75 + b.y * 0.25));
      out.add(math.Point(a.x * 0.25 + b.x * 0.75, a.y * 0.25 + b.y * 0.75));
    }
    out.add(simple.last);
    simple = out;
  }
  return simple;
}

List<math.Point<double>> _rdp(List<math.Point<double>> pts, double eps) {
  if (pts.length < 3) return [...pts];
  var maxD = 0.0;
  var idx = 0;
  final a = pts.first, b = pts.last;
  for (var i = 1; i < pts.length - 1; i++) {
    final d = _segDist(pts[i], a, b);
    if (d > maxD) {
      maxD = d;
      idx = i;
    }
  }
  if (maxD <= eps) return [a, b];
  final left = _rdp(pts.sublist(0, idx + 1), eps);
  final right = _rdp(pts.sublist(idx), eps);
  return [...left.sublist(0, left.length - 1), ...right];
}

double _segDist(math.Point<double> p, math.Point<double> a, math.Point<double> b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final len2 = dx * dx + dy * dy;
  if (len2 == 0) return p.distanceTo(a);
  var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2;
  t = t.clamp(0.0, 1.0);
  return p.distanceTo(math.Point(a.x + t * dx, a.y + t * dy));
}

/// Evenly spaced points (every [step] px) so finger speed doesn't matter.
List<math.Point<double>> _resample(List<math.Point<double>> pts, double step) {
  final out = <math.Point<double>>[pts.first];
  var carry = 0.0;
  for (var i = 1; i < pts.length; i++) {
    var a = pts[i - 1];
    final b = pts[i];
    var seg = a.distanceTo(b);
    while (carry + seg >= step && seg > 0) {
      final t = (step - carry) / seg;
      final p = math.Point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
      out.add(p);
      a = p;
      seg = a.distanceTo(b);
      carry = 0;
    }
    carry += seg;
  }
  if (out.last != pts.last) out.add(pts.last);
  return out;
}

/// Moving average (finger wobble out), ends kept where they were drawn.
List<math.Point<double>> _average(List<math.Point<double>> pts, int half) {
  if (pts.length < 3) return [...pts];
  final out = <math.Point<double>>[];
  for (var i = 0; i < pts.length; i++) {
    final h = math.min(half, math.min(i, pts.length - 1 - i));
    var x = 0.0, y = 0.0;
    for (var j = i - h; j <= i + h; j++) {
      x += pts[j].x;
      y += pts[j].y;
    }
    out.add(math.Point(x / (2 * h + 1), y / (2 * h + 1)));
  }
  return out;
}
