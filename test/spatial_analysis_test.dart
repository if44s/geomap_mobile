import 'package:flutter_test/flutter_test.dart';
import 'package:geomap_mobile/core/utils/geometry_validator.dart';
import 'package:geomap_mobile/core/utils/spatial_operations.dart';
import 'package:latlong2/latlong.dart';

void main() {
  group('Spatial Operations & Geometry Validator Tests', () {
    test('Split polygon memotong kotak menjadi dua poligon valid', () {
      const List<LatLng> square = <LatLng>[
        LatLng(-2.70, 118.80),
        LatLng(-2.70, 118.90),
        LatLng(-2.60, 118.90),
        LatLng(-2.60, 118.80),
      ];
      const List<LatLng> cutLine = <LatLng>[
        LatLng(-2.72, 118.85),
        LatLng(-2.58, 118.85),
      ];

      final List<List<LatLng>> parts =
          SpatialOperations.splitPolygonByLine(square, cutLine);
      expect(parts.length, 2);
      expect(GeometryValidator.validatePolygonRing(parts[0]), isNull);
      expect(GeometryValidator.validatePolygonRing(parts[1]), isNull);
    });

    test('Validator mendeteksi poligon berpotongan sendiri (hourglass)', () {
      const List<LatLng> bowtie = <LatLng>[
        LatLng(0.0, 0.0),
        LatLng(0.0, 1.0),
        LatLng(1.0, 0.0),
        LatLng(1.0, 1.0),
      ];
      expect(GeometryValidator.hasSelfIntersection(bowtie), isTrue);
      expect(GeometryValidator.validatePolygonRing(bowtie), isNotNull);
    });
  });
}
