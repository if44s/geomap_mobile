import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/utils/crs_helper.dart';
import '../core/utils/geo_math.dart';
import '../data/services/gps_service.dart';
import '../data/sync/app_state.dart';

class GpsTelemetrySheet {
  static Future<void> show(
    BuildContext context, {
    required ValueListenable<GpsTelemetry?> gpsNotifier,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: ValueListenableBuilder<GpsTelemetry?>(
          valueListenable: gpsNotifier,
          builder: (c, gps, _) {
            final AppState appState = AppScope.of(c);
            final String crs = appState.currentProject?.crsCode ?? 'EPSG:4326';
            if (gps == null) {
              return const SizedBox(
                height: 160,
                child: Center(child: Text('Menunggu kunci sinyal GPS...')),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Telemetri GPS Lapangan',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const Divider(),
                Text(
                  'Koordinat ($crs): ${CrsHelper.formatCoordinate(lat: gps.latitude, lon: gps.longitude, targetCrs: crs)}',
                ),
                Text('Akurasi Horizontal: ±${gps.accuracyMeters.toStringAsFixed(2)} m'),
                Text(
                  'Ketinggian: ${GeoMath.formatAltitude(gps.altitudeMeters, appState.altitudeUnit)}',
                ),
                Text('Kecepatan: ${(gps.speedMps * 3.6).toStringAsFixed(1)} km/j'),
                Text('Arah (Heading): ${gps.headingDegrees.toStringAsFixed(1)}°'),
                Text('Satelit: ${gps.satellites?.toString() ?? 'Tidak tersedia'}'),
                Text('HDOP: ${gps.hdop?.toStringAsFixed(2) ?? 'Tidak tersedia'}'),
                Text('VDOP: ${gps.vdop?.toStringAsFixed(2) ?? 'Tidak tersedia'}'),
                Text('Waktu UTC: ${gps.timestampUtc.toIso8601String()}'),
              ],
            );
          },
        ),
      ),
    );
  }
}
