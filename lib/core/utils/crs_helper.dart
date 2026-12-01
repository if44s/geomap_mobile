import 'package:proj4dart/proj4dart.dart' as proj4;

class CrsOption {
  const CrsOption({
    required this.code,
    required this.name,
    required this.isProjected,
  });

  final String code;
  final String name;
  final bool isProjected;
}

class CrsHelper {
  CrsHelper._();

  static final List<CrsOption> supportedCrs = <CrsOption>[
    const CrsOption(
      code: 'EPSG:4326',
      name: 'WGS 84 (Geografis)',
      isProjected: false,
    ),
    const CrsOption(
      code: 'EPSG:3857',
      name: 'WGS 84 / Pseudo-Mercator',
      isProjected: true,
    ),
    for (int z = 46; z <= 54; z++)
      CrsOption(
        code: 'EPSG:${32700 + z}',
        name: 'WGS 84 / UTM Zone ${z}S (Indonesia Selatan)',
        isProjected: true,
      ),
    for (int z = 46; z <= 54; z++)
      CrsOption(
        code: 'EPSG:${32600 + z}',
        name: 'WGS 84 / UTM Zone ${z}N (Indonesia Utara)',
        isProjected: true,
      ),
  ];

  static proj4.Projection getProjection(String code) {
    final String norm = code.toUpperCase().trim();
    final proj4.Projection? existing = proj4.Projection.get(norm);
    if (existing != null) return existing;

    if (norm == 'EPSG:3857') {
      return proj4.Projection.add(
        'EPSG:3857',
        '+proj=merc +a=6378137 +b=6378137 +lat_ts=0 +lon_0=0 +x_0=0 +y_0=0 +k=1 +units=m +nadgrids=@null +wktext +no_defs',
      );
    }

    if (norm.startsWith('EPSG:327')) {
      final int? zone = int.tryParse(norm.substring(8));
      if (zone != null && zone >= 1 && zone <= 60) {
        return proj4.Projection.add(
          norm,
          '+proj=utm +zone=$zone +south +datum=WGS84 +units=m +no_defs',
        );
      }
    }

    if (norm.startsWith('EPSG:326')) {
      final int? zone = int.tryParse(norm.substring(8));
      if (zone != null && zone >= 1 && zone <= 60) {
        return proj4.Projection.add(
          norm,
          '+proj=utm +zone=$zone +datum=WGS84 +units=m +no_defs',
        );
      }
    }

    return proj4.Projection.WGS84;
  }

  static ({double x, double y}) transform({
    required double x,
    required double y,
    required String fromCrs,
    required String toCrs,
  }) {
    if (fromCrs.toUpperCase() == toCrs.toUpperCase()) {
      return (x: x, y: y);
    }
    final proj4.Projection src = getProjection(fromCrs);
    final proj4.Projection dst = getProjection(toCrs);
    final proj4.Point out = src.transform(dst, proj4.Point(x: x, y: y));
    return (x: out.x, y: out.y);
  }

  static String formatCoordinate({
    required double lat,
    required double lon,
    required String targetCrs,
  }) {
    if (targetCrs == 'EPSG:4326') {
      return '${lat.toStringAsFixed(6)}°, ${lon.toStringAsFixed(6)}°';
    }
    final ({double x, double y}) p = transform(
      x: lon,
      y: lat,
      fromCrs: 'EPSG:4326',
      toCrs: targetCrs,
    );
    return 'E ${p.x.toStringAsFixed(2)} m, N ${p.y.toStringAsFixed(2)} m ($targetCrs)';
  }
}
