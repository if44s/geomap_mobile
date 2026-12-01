import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

class GpsTelemetry {
  const GpsTelemetry({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.altitudeMeters,
    required this.speedMps,
    required this.headingDegrees,
    required this.timestampUtc,
    this.satellites,
    this.hdop,
    this.vdop,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final double altitudeMeters;
  final double speedMps;
  final double headingDegrees;
  final DateTime timestampUtc;
  final int? satellites;
  final double? hdop;
  final double? vdop;
}

class GpsService {
  GpsService._();

  static final GpsService instance = GpsService._();

  StreamSubscription<Position>? _sub;
  static const MethodChannel _channel = MethodChannel('geomap_mobile/gps');

  Future<bool> ensurePermission() async {
    final bool enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) return false;

    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    return perm == LocationPermission.whileInUse ||
        perm == LocationPermission.always;
  }

  Future<GpsTelemetry?> getCurrentPosition() async {
    if (!await ensurePermission()) return null;
    final Position pos = await Geolocator.getCurrentPosition(
      locationSettings: _buildSettings(),
    );
    int? satellites;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      satellites = await _channel.invokeMethod<int>('satelliteCount');
    }
    return _fromPosition(pos, satellites: satellites);
  }

  Future<void> startListening(ValueChanged<GpsTelemetry> onData) async {
    if (!await ensurePermission()) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await _channel.invokeMethod<bool>('startGnssStatus');
    }
    await _sub?.cancel();
    _sub = Geolocator.getPositionStream(locationSettings: _buildSettings())
        .listen((pos) async {
      int? satellites;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        satellites = await _channel.invokeMethod<int>('satelliteCount');
      }
      onData(_fromPosition(pos, satellites: satellites));
    });
  }

  Future<void> stopListening() async {
    await _sub?.cancel();
    _sub = null;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await _channel.invokeMethod<bool>('stopGnssStatus');
    }
  }

  LocationSettings _buildSettings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 2),
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 0,
    );
  }

  GpsTelemetry _fromPosition(Position pos, {int? satellites}) {
    return GpsTelemetry(
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracyMeters: pos.accuracy,
      altitudeMeters: pos.altitude,
      speedMps: pos.speed,
      headingDegrees: pos.heading,
      timestampUtc: pos.timestamp.toUtc(),
      satellites: satellites,
      hdop: null,
      vdop: null,
    );
  }
}
