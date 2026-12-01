import 'package:flutter_test/flutter_test.dart';
import 'package:geomap_mobile/core/utils/crs_helper.dart';
import 'package:geomap_mobile/core/utils/geo_math.dart';
import 'package:latlong2/latlong.dart';

void main() {
  group('GeoMath & CRS Tests', () {
    test('Haversine menghitung jarak antar dua titik di Sulawesi Barat', () {
      const LatLng mamuju = LatLng(-2.677, 118.887);
      final LatLng shifted = GeoMath.destinationPoint(mamuju, 1000.0, 90.0);
      final double dist = GeoMath.haversineMeters(mamuju, shifted);
      expect(dist, closeTo(1000.0, 3.0));
    });

    test('Luas dan keliling poligon bujur sangkar mendekati nilai geodesik', () {
      const LatLng p1 = LatLng(-2.680, 118.880);
      final LatLng p2 = GeoMath.destinationPoint(p1, 100.0, 90.0);
      final LatLng p3 = GeoMath.destinationPoint(p2, 100.0, 180.0);
      final LatLng p4 = GeoMath.destinationPoint(p1, 100.0, 180.0);
      final List<LatLng> square = <LatLng>[p1, p2, p3, p4];

      final double area = GeoMath.polygonAreaSqMeters(square);
      final double perim = GeoMath.polygonPerimeterMeters(square);
      expect(area, closeTo(10000.0, 100.0));
      expect(perim, closeTo(400.0, 3.0));
    });

    test('Point in polygon mendeteksi titik di dalam dan di luar', () {
      const List<LatLng> box = <LatLng>[
        LatLng(-2.7, 118.8),
        LatLng(-2.7, 118.9),
        LatLng(-2.6, 118.9),
        LatLng(-2.6, 118.8),
      ];
      expect(GeoMath.pointInPolygon(const LatLng(-2.65, 118.85), box), isTrue);
      expect(GeoMath.pointInPolygon(const LatLng(-2.80, 118.85), box), isFalse);
    });

    test('Transformasi bolak-balik WGS84 <-> UTM Zone 50S (EPSG:32750)', () {
      const double lon = 118.887;
      const double lat = -2.677;
      final utm = CrsHelper.transform(
        x: lon,
        y: lat,
        fromCrs: 'EPSG:4326',
        toCrs: 'EPSG:32750',
      );
      expect(utm.x, greaterThan(600000));
      expect(utm.y, greaterThan(9000000));

      final wgs = CrsHelper.transform(
        x: utm.x,
        y: utm.y,
        fromCrs: 'EPSG:32750',
        toCrs: 'EPSG:4326',
      );
      expect(wgs.x, closeTo(lon, 1e-5));
      expect(wgs.y, closeTo(lat, 1e-5));
    });
  });
}
