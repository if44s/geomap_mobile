import 'package:latlong2/latlong.dart';

class SpatialOperations {
  SpatialOperations._();

  /// Memotong poligon sederhana dengan garis pemotong 2+ titik menjadi 2 bagian poligon.
  static List<List<LatLng>> splitPolygonByLine(
    List<LatLng> polygonRing,
    List<LatLng> cutLine,
  ) {
    if (polygonRing.length < 3 || cutLine.length < 2) return <List<LatLng>>[];
    final List<LatLng> clean = List<LatLng>.from(polygonRing);
    if (clean.length > 1 && clean.first == clean.last) clean.removeLast();

    final LatLng lineA = cutLine.first;
    final LatLng lineB = cutLine.last;

    final List<LatLng> sidePos = <LatLng>[];
    final List<LatLng> sideNeg = <LatLng>[];

    double sideOf(LatLng p) =>
        (lineB.longitude - lineA.longitude) * (p.latitude - lineA.latitude) -
        (lineB.latitude - lineA.latitude) * (p.longitude - lineA.longitude);

    LatLng? intersectSeg(LatLng p1, LatLng p2) {
      final double a1 = p2.latitude - p1.latitude;
      final double b1 = p1.longitude - p2.longitude;
      final double c1 = a1 * p1.longitude + b1 * p1.latitude;

      final double a2 = lineB.latitude - lineA.latitude;
      final double b2 = lineA.longitude - lineB.longitude;
      final double c2 = a2 * lineA.longitude + b2 * lineA.latitude;

      final double det = a1 * b2 - a2 * b1;
      if (det.abs() < 1e-12) return null;
      return LatLng((a1 * c2 - a2 * c1) / det, (b2 * c1 - b1 * c2) / det);
    }

    for (int i = 0; i < clean.length; i++) {
      final LatLng curr = clean[i];
      final LatLng next = clean[(i + 1) % clean.length];
      final double s1 = sideOf(curr);
      final double s2 = sideOf(next);

      if (s1 >= 0) {
        sidePos.add(curr);
      } else {
        sideNeg.add(curr);
      }

      if ((s1 > 0 && s2 < 0) || (s1 < 0 && s2 > 0)) {
        final LatLng? hit = intersectSeg(curr, next);
        if (hit != null) {
          sidePos.add(hit);
          sideNeg.add(hit);
        }
      }
    }

    if (sidePos.length < 3 || sideNeg.length < 3) return <List<LatLng>>[];
    sidePos.add(sidePos.first);
    sideNeg.add(sideNeg.first);
    return <List<LatLng>>[sidePos, sideNeg];
  }
}
