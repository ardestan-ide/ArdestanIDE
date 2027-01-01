/// Polyline geometry for bent patch cords and the jump
/// (circuit-diagram hop) symbol, shared by the canvas painter
/// and the PDF exporter so both draw the same wire.
///
/// Pure patch-coordinate maths on [ArWirePoint]; no Flutter
/// types, so the core package (and its tests) can use it.
/// Coordinates are patch units with y growing downwards.
library;

import 'dart:math' as math;

import 'model.dart';

/// Radius of the jump-symbol semicircle, in patch units.
const double jumpSymbolRadius = 6;

/// Unit normal the jump semicircle bulges towards for a segment
/// with unit direction ([ux], [uy]), in y-down patch
/// coordinates. The side is chosen by the wire's orientation,
/// never by its direction of travel, so reversing a cord (or
/// drawing it right-to-left / bottom-to-top) cannot flip the
/// hop to the other side: the normal always points up
/// (negative y) when it can, so a horizontal cord always hops
/// upward; for an exactly vertical cord, where neither normal
/// points up, it points left (negative x). Diagonal cords hop
/// to their upward side. Canvas, PDF export, and the Java
/// version all use this same convention.
ArWirePoint wireJumpNormal(double ux, double uy) {
  var nx = uy;
  var ny = -ux;
  if (ny > 0 || (ny == 0 && nx > 0)) {
    nx = -nx;
    ny = -ny;
  }
  return ArWirePoint(nx, ny);
}

/// The full polyline of a cord from outlet centre [a] to inlet
/// centre [b]: the endpoints with the bend points between them.
/// The bend points are the connection's own objects (not
/// copies), so a drag mutating one shows up here at once.
List<ArWirePoint> wirePolyline(
  ArConnection connection,
  ArWirePoint a,
  ArWirePoint b,
) =>
    <ArWirePoint>[a, ...connection.points, b];

/// Length of the vertical stub a cord keeps at each port
/// when routed orthogonally, in patch units: it always
/// leaves the outlet straight downwards for at least this
/// far, and always enters the inlet straight downwards
/// from at least this far above -- never sideways or
/// diagonally, and never upwards out of the outlet or
/// from below into the inlet, even when the destination
/// box sits above or level with the source.
const double orthogonalWireStub = 16;

/// Bend points that route a cord orthogonally from outlet
/// centre [a] to inlet centre [b], honouring
/// [orthogonalWireStub] at both ends. With enough vertical
/// room this is the simple down-across-down route at the
/// mid height. When the inlet is too close above (or
/// level with / above) the outlet for that, the cord drops
/// its stub, crosses to a vertical channel between the
/// ports (offset to the right when the ports are nearly
/// aligned, so it does not retrace itself), runs up the
/// channel, and approaches the inlet from above. Empty
/// only when the ports share an x and the inlet is far
/// enough below (the straight cord already satisfies the
/// stubs).
List<ArWirePoint> orthogonalWirePoints(ArWirePoint a, ArWirePoint b) {
  if ((a.x - b.x).abs() < 0.5 && b.y - a.y >= orthogonalWireStub * 2) {
    return <ArWirePoint>[];
  }
  if (b.y - a.y >= orthogonalWireStub * 2) {
    final midY = (a.y + b.y) / 2;
    return <ArWirePoint>[ArWirePoint(a.x, midY), ArWirePoint(b.x, midY)];
  }
  final outY = a.y + orthogonalWireStub;
  final inY = b.y - orthogonalWireStub;
  final channelX = (a.x - b.x).abs() >= 32
      ? (a.x + b.x) / 2
      : (a.x > b.x ? a.x : b.x) + 24;
  return <ArWirePoint>[
    ArWirePoint(a.x, outY),
    ArWirePoint(channelX, outY),
    ArWirePoint(channelX, inY),
    ArWirePoint(b.x, inY),
  ];
}

/// Distance from [p] to segment [a]-[b].
double wireDistanceToSegment(ArWirePoint p, ArWirePoint a, ArWirePoint b) {
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  final len2 = dx * dx + dy * dy;
  if (len2 == 0) return _distance(p, a);
  var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2;
  t = t.clamp(0.0, 1.0);
  return _distance(p, ArWirePoint(a.x + dx * t, a.y + dy * t));
}

/// Distance from [p] to the nearest segment of [polyline]
/// (infinity for fewer than two points).
double wireDistanceToPolyline(ArWirePoint p, List<ArWirePoint> polyline) {
  var best = double.infinity;
  for (var i = 0; i + 1 < polyline.length; i++) {
    final d = wireDistanceToSegment(p, polyline[i], polyline[i + 1]);
    if (d < best) best = d;
  }
  return best;
}

/// The point on [polyline] nearest [p], and the index of the
/// segment it lies on. Inserting a bend point at that position
/// goes into `ArConnection.points` at index `segment` (segment
/// 0 starts at the outlet, so its bend becomes the first bend
/// point, and so on). Null for fewer than two points.
({ArWirePoint point, int segment})? wireProjection(
  ArWirePoint p,
  List<ArWirePoint> polyline,
) {
  ArWirePoint? bestPoint;
  var bestSegment = 0;
  var bestDistance = double.infinity;
  for (var i = 0; i + 1 < polyline.length; i++) {
    final a = polyline[i];
    final b = polyline[i + 1];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len2 = dx * dx + dy * dy;
    var t = len2 == 0 ? 0.0 : ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2;
    t = t.clamp(0.0, 1.0);
    final q = ArWirePoint(a.x + dx * t, a.y + dy * t);
    final d = _distance(p, q);
    if (d < bestDistance) {
      bestDistance = d;
      bestPoint = q;
      bestSegment = i;
    }
  }
  if (bestPoint == null) return null;
  return (point: bestPoint, segment: bestSegment);
}

/// One place where a jump-symbol cord crosses another cord:
/// [center] on segment [segment] of its polyline, [radius] the
/// semicircle radius to draw there (shrunk from
/// [jumpSymbolRadius] when the crossing is near a bend or an
/// endpoint, so the hop stays on its own segment).
class WireJumpCrossing {
  WireJumpCrossing(this.segment, this.center, this.radius);

  final int segment;
  final ArWirePoint center;
  final double radius;
}

/// Crossings of [polyline] with every polyline in [others]
/// where a jump symbol should be drawn, in order along the
/// cord. Only proper intersections count: the crossing must
/// lie strictly inside both segments, so shared endpoints
/// (cords meeting at a port or a bend point) and collinear
/// overlaps never hop. Crossings too close to a segment end
/// for even a small hop, and crossings whose hop would overlap
/// the previous hop, are dropped.
List<WireJumpCrossing> wireJumpCrossings(
  List<ArWirePoint> polyline,
  Iterable<List<ArWirePoint>> others,
) {
  // Cumulative length at each vertex, for ordering crossings
  // along the cord and spacing the hops.
  final cumulative = <double>[0];
  for (var i = 0; i + 1 < polyline.length; i++) {
    cumulative.add(cumulative.last + _distance(polyline[i], polyline[i + 1]));
  }

  final found = <(double, WireJumpCrossing)>[]; // (distance along, crossing)
  for (var i = 0; i + 1 < polyline.length; i++) {
    final a = polyline[i];
    final b = polyline[i + 1];
    final segmentLength = cumulative[i + 1] - cumulative[i];
    if (segmentLength == 0) continue;
    for (final other in others) {
      for (var j = 0; j + 1 < other.length; j++) {
        final hit = _properIntersection(a, b, other[j], other[j + 1]);
        if (hit == null) continue;
        final along = segmentLength * hit.$1;
        // The hop must fit between the segment's ends.
        final room = math.min(along, segmentLength - along);
        final radius = math.min(jumpSymbolRadius, room);
        if (radius < 2) continue;
        found.add((
          cumulative[i] + along,
          WireJumpCrossing(i, hit.$2, radius),
        ));
      }
    }
  }
  found.sort((x, y) => x.$1.compareTo(y.$1));

  final crossings = <WireJumpCrossing>[];
  var lastEnd = double.negativeInfinity;
  for (final (along, crossing) in found) {
    if (along - crossing.radius < lastEnd) continue;
    crossings.add(crossing);
    lastEnd = along + crossing.radius;
  }
  return crossings;
}

/// Proper intersection of segments [a]-[b] and [c]-[d]: the
/// parameter along [a]-[b] and the point, or null when the
/// segments are parallel/collinear or meet only at an endpoint
/// of either segment.
(double, ArWirePoint)? _properIntersection(
  ArWirePoint a,
  ArWirePoint b,
  ArWirePoint c,
  ArWirePoint d,
) {
  final r = (x: b.x - a.x, y: b.y - a.y);
  final s = (x: d.x - c.x, y: d.y - c.y);
  final denom = r.x * s.y - r.y * s.x;
  if (denom == 0) return null;
  final t = ((c.x - a.x) * s.y - (c.y - a.y) * s.x) / denom;
  final u = ((c.x - a.x) * r.y - (c.y - a.y) * r.x) / denom;
  // Strictly inside both segments; the epsilon keeps a
  // crossing a hair from a port/bend from hopping there.
  const eps = 1e-9;
  if (t <= eps || t >= 1 - eps || u <= eps || u >= 1 - eps) return null;
  return (t, ArWirePoint(a.x + r.x * t, a.y + r.y * t));
}

double _distance(ArWirePoint a, ArWirePoint b) {
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  return math.sqrt(dx * dx + dy * dy);
}
