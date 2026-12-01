import 'package:latlong2/latlong.dart';

class GeometryValidator {
  GeometryValidator._();

  static String? validatePolygonRing(List<LatLng> ring) {
    if (ring.length < 3) {
      return 'Poligon membutuhkan minimal 3 titik.';
    }
    if (hasSelfIntersection(ring)) {
      return 'Poligon berpotongan sendiri (self-intersection).';
    }
    return null;
  }

  static bool hasSelfIntersection(List<LatLng> ring) {
    final List<LatLng> pts = List<LatLng>.from(ring);
    if (pts.length > 1 && pts.first == pts.last) pts.removeLast();
    if (pts.length < 4) return false;

    for (int i = 0; i < pts.length; i++) {
      final LatLng a1 = pts[i];
      final LatLng a2 = pts[(i + 1) % pts.length];
      for (int j = i + 2; j < pts.length; j++) {
        if (i == 0 && j == pts.length - 1) continue;
        final LatLng b1 = pts[j];
        final LatLng b2 = pts[(j + 1) % pts.length];
        if (_segmentsIntersect(a1, a2, b1, b2)) return true;
      }
    }
    return false;
  }

  static bool _segmentsIntersect(LatLng p1, LatLng p2, LatLng q1, LatLng q2) {
    double orient(LatLng a, LatLng b, LatLng c) =>
        (b.longitude - a.longitude) * (c.latitude - a.latitude) -
        (b.latitude - a.latitude) * (c.longitude - a.longitude);

    final double o1 = orient(p1, p2, q1);
    final double o2 = orient(p1, p2, q2);
    final double o3 = orient(q1, q2, p1);
    final double o4 = orient(q1, q2, p2);
    return (o1 * o2 < 0) && (o3 * o4 < 0);
  }
}
