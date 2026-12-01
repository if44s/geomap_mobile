import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

enum DistanceUnit { mm, cm, m, km }

enum AreaUnit { sqM, sqKm, ha, are }

enum AltitudeUnit { m, ft }

class GeoMath {
  GeoMath._();

  static const double earthRadiusMeters = 6371008.8;

  static LatLng toLatLng(double lat, double lon) => LatLng(lat, lon);

  static double _degToRad(double deg) => deg * (math.pi / 180.0);
  static double _radToDeg(double rad) => rad * (180.0 / math.pi);

  static double haversineMeters(LatLng a, LatLng b) {
    final double dLat = _degToRad(b.latitude - a.latitude);
    final double dLon = _degToRad(b.longitude - a.longitude);
    final double lat1 = _degToRad(a.latitude);
    final double lat2 = _degToRad(b.latitude);

    final double sinDLat = math.sin(dLat / 2.0);
    final double sinDLon = math.sin(dLon / 2.0);
    final double h =
        sinDLat * sinDLat + math.cos(lat1) * math.cos(lat2) * sinDLon * sinDLon;
    return 2.0 * earthRadiusMeters * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  static double polylineLengthMeters(List<LatLng> points) {
    if (points.length < 2) return 0;
    double total = 0;
    for (int i = 0; i < points.length - 1; i++) {
      total += haversineMeters(points[i], points[i + 1]);
    }
    return total;
  }

  /// Menghitung keliling poligon dengan cincin tertutup (titik terakhir kembali ke titik awal).
  static double polygonPerimeterMeters(List<LatLng> ring) {
    if (ring.length < 2) return 0;
    double total = polylineLengthMeters(ring);
    if (ring.length >= 3 && ring.first != ring.last) {
      total += haversineMeters(ring.last, ring.first);
    }
    return total;
  }

  /// Luas geodesik poligon menggunakan formula Chamberlain-Duquette pada bola bumi.
  static double polygonAreaSqMeters(List<LatLng> ring) {
    if (ring.length < 3) return 0;
    final List<LatLng> closed = List<LatLng>.from(ring);
    if (closed.first != closed.last) closed.add(closed.first);

    double sum = 0;
    for (int i = 0; i < closed.length - 1; i++) {
      final LatLng p1 = closed[i];
      final LatLng p2 = closed[i + 1];
      sum += _degToRad(p2.longitude - p1.longitude) *
          (2.0 +
              math.sin(_degToRad(p1.latitude)) +
              math.sin(_degToRad(p2.latitude)));
    }
    return (sum.abs() * earthRadiusMeters * earthRadiusMeters) / 2.0;
  }

  static double bearingDegrees(LatLng from, LatLng to) {
    final double lat1 = _degToRad(from.latitude);
    final double lat2 = _degToRad(to.latitude);
    final double dLon = _degToRad(to.longitude - from.longitude);
    final double y = math.sin(dLon) * math.cos(lat2);
    final double x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
    return (_radToDeg(math.atan2(y, x)) + 360.0) % 360.0;
  }

  static LatLng destinationPoint(
    LatLng start,
    double distanceMeters,
    double bearingDegrees,
  ) {
    final double distRatio = distanceMeters / earthRadiusMeters;
    final double brg = _degToRad(bearingDegrees);
    final double lat1 = _degToRad(start.latitude);
    final double lon1 = _degToRad(start.longitude);

    final double lat2 = math.asin(
      math.sin(lat1) * math.cos(distRatio) +
          math.cos(lat1) * math.sin(distRatio) * math.cos(brg),
    );
    final double lon2 = lon1 +
        math.atan2(
          math.sin(brg) * math.sin(distRatio) * math.cos(lat1),
          math.cos(distRatio) - math.sin(lat1) * math.sin(lat2),
        );
    return LatLng(_radToDeg(lat2), _radToDeg(lon2));
  }

  static LatLng centroid(List<LatLng> points) {
    if (points.isEmpty) return const LatLng(0, 0);
    double sumLat = 0;
    double sumLon = 0;
    for (final LatLng p in points) {
      sumLat += p.latitude;
      sumLon += p.longitude;
    }
    return LatLng(sumLat / points.length, sumLon / points.length);
  }

  static bool pointInPolygon(LatLng point, List<LatLng> ring) {
    if (ring.length < 3) return false;
    bool inside = false;
    for (int i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final double xi = ring[i].longitude;
      final double yi = ring[i].latitude;
      final double xj = ring[j].longitude;
      final double yj = ring[j].latitude;

      final bool intersect = ((yi > point.latitude) != (yj > point.latitude)) &&
          (point.longitude <
              (xj - xi) * (point.latitude - yi) / ((yj - yi) == 0 ? 1e-12 : (yj - yi)) +
                  xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  static ({double minLat, double minLon, double maxLat, double maxLon})
      boundsFromPoints(List<LatLng> points) {
    if (points.isEmpty) {
      return (minLat: 0, minLon: 0, maxLat: 0, maxLon: 0);
    }
    double minLat = double.infinity;
    double minLon = double.infinity;
    double maxLat = double.negativeInfinity;
    double maxLon = double.negativeInfinity;
    for (final LatLng p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    return (minLat: minLat, minLon: minLon, maxLat: maxLat, maxLon: maxLon);
  }

  static String formatDistance(double meters, DistanceUnit unit) {
    return switch (unit) {
      DistanceUnit.mm => '${(meters * 1000).toStringAsFixed(0)} mm',
      DistanceUnit.cm => '${(meters * 100).toStringAsFixed(1)} cm',
      DistanceUnit.m => '${meters.toStringAsFixed(2)} m',
      DistanceUnit.km => '${(meters / 1000).toStringAsFixed(3)} km',
    };
  }

  static String formatArea(double sqMeters, AreaUnit unit) {
    return switch (unit) {
      AreaUnit.sqM => '${sqMeters.toStringAsFixed(2)} m²',
      AreaUnit.sqKm => '${(sqMeters / 1e6).toStringAsFixed(4)} km²',
      AreaUnit.ha => '${(sqMeters / 10000).toStringAsFixed(4)} ha',
      AreaUnit.are => '${(sqMeters / 100).toStringAsFixed(2)} are',
    };
  }

  static String formatAltitude(double meters, AltitudeUnit unit) {
    return switch (unit) {
      AltitudeUnit.m => '${meters.toStringAsFixed(1)} m',
      AltitudeUnit.ft => '${(meters * 3.28084).toStringAsFixed(1)} ft',
    };
  }
}
