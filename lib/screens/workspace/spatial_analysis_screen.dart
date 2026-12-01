import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/utils/geo_math.dart';
import '../../data/models/feature_model.dart';
import '../../data/repositories/feature_repository.dart';
import '../../data/sync/app_state.dart';

class SpatialAnalysisScreen extends StatefulWidget {
  const SpatialAnalysisScreen({super.key});

  @override
  State<SpatialAnalysisScreen> createState() => _SpatialAnalysisScreenState();
}

class _SpatialAnalysisScreenState extends State<SpatialAnalysisScreen> {
  final TextEditingController _bufferMetersCtrl =
      TextEditingController(text: '50');
  String? _selectedFeatureId;
  String _analysisResult =
      'Pilih fitur untuk menjalankan buffer atau kueri spasial.';

  @override
  void dispose() {
    _bufferMetersCtrl.dispose();
    super.dispose();
  }

  Future<void> _createBufferPolygon() async {
    final AppState appState = AppScope.of(context);
    final controller = appState.workspaceController;
    final project = appState.currentProject;
    final user = appState.currentUser;
    if (project == null || user == null) return;

    final FeatureModel? target = controller.visibleFeatures
        .where((f) => f.id == _selectedFeatureId)
        .firstOrNull;
    final double radius = double.tryParse(_bufferMetersCtrl.text.trim()) ?? 50;
    if (target == null || radius <= 0) return;

    final List<LatLng> pts = _extractPoints(target.geometryJson);
    if (pts.isEmpty) return;
    final LatLng center = GeoMath.centroid(pts);

    final List<List<double>> circleRing = <List<double>>[];
    const int steps = 24;
    for (int i = 0; i <= steps; i++) {
      final double bearing = (360.0 / steps) * i;
      final LatLng dest = GeoMath.destinationPoint(center, radius, bearing);
      circleRing.add(<double>[dest.longitude, dest.latitude]);
    }

    final String layerId = controller.layers
            .where((l) => l.geometryType == 'Polygon')
            .firstOrNull
            ?.id ??
        (controller.layers.isNotEmpty ? controller.layers.first.id : '');
    if (layerId.isEmpty) return;

    final FeatureModel created = await FeatureRepository.instance.createFeature(
      projectId: project.id,
      layerId: layerId,
      name: 'Buffer ${radius.toStringAsFixed(0)}m (${target.name})',
      geometryType: 'Polygon',
      geometryJson: jsonEncode(<String, dynamic>{
        'type': 'Polygon',
        'coordinates': <List<List<double>>>[circleRing],
      }),
      attributes: <String, dynamic>{
        'sumber_buffer': target.id,
        'radius_meter': radius,
      },
      userId: user.id,
    );

    await appState.syncEngine.recordFeatureMutation(
      feature: created,
      operation: 'upsert',
      userId: user.id,
      summary: 'Buffer spasial ${radius.toStringAsFixed(0)} m',
    );
    await controller.reloadCurrentProject();
    if (!mounted) return;
    setState(() {
      _analysisResult =
          'Poligon buffer ${radius.toStringAsFixed(0)} m dibuat untuk "${target.name}".';
    });
  }

  void _runDistanceSummary() {
    final controller = AppScope.of(context).workspaceController;
    final FeatureModel? target = controller.visibleFeatures
        .where((f) => f.id == _selectedFeatureId)
        .firstOrNull;
    if (target == null) return;
    final List<LatLng> pts = _extractPoints(target.geometryJson);
    if (pts.isEmpty) return;
    final LatLng c = GeoMath.centroid(pts);
    final double radius = double.tryParse(_bufferMetersCtrl.text.trim()) ?? 50;

    int withinCount = 0;
    double nearestDist = double.infinity;
    String nearestName = '-';

    for (final FeatureModel f in controller.visibleFeatures) {
      if (f.id == target.id) continue;
      final List<LatLng> fPts = _extractPoints(f.geometryJson);
      if (fPts.isEmpty) continue;
      final double d = GeoMath.haversineMeters(c, GeoMath.centroid(fPts));
      if (d <= radius) withinCount++;
      if (d < nearestDist) {
        nearestDist = d;
        nearestName = f.name;
      }
    }

    setState(() {
      _analysisResult =
          'Fitur dalam radius ${radius.toStringAsFixed(0)} m: $withinCount fitur.\n'
          'Fitur terdekat: $nearestName (${nearestDist.isFinite ? '${nearestDist.toStringAsFixed(1)} m' : '-'}).';
    });
  }

  static List<LatLng> _extractPoints(String geometryJson) {
    final List<LatLng> out = <LatLng>[];
    try {
      final Map<String, dynamic> geo =
          jsonDecode(geometryJson) as Map<String, dynamic>;
      void walk(dynamic node) {
        if (node is! List || node.isEmpty) return;
        if (node.first is num && node.length >= 2) {
          out.add(
            LatLng((node[1] as num).toDouble(), (node[0] as num).toDouble()),
          );
          return;
        }
        for (final dynamic child in node) {
          walk(child);
        }
      }

      walk(geo['coordinates']);
    } catch (_) {}
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context).workspaceController;
    final List<FeatureModel> features = controller.visibleFeatures;

    return Scaffold(
      appBar: AppBar(title: const Text('Analisis Spasial')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Text(
                    'Buffer & Kueri Kedekatan',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Fitur Utama'),
                    subtitle: Text(
                      features
                              .where((f) => f.id == _selectedFeatureId)
                              .firstOrNull
                              ?.name ??
                          'Ketuk untuk memilih fitur',
                    ),
                    trailing: const Icon(Icons.arrow_drop_down),
                    onTap: () async {
                      final String? picked = await showModalBottomSheet<String>(
                        context: context,
                        builder: (ctx) => ListView(
                          children: features
                              .map(
                                (f) => ListTile(
                                  title: Text(f.name),
                                  subtitle: Text(f.geometryType),
                                  onTap: () => Navigator.of(ctx).pop(f.id),
                                ),
                              )
                              .toList(),
                        ),
                      );
                      if (picked != null) {
                        setState(() => _selectedFeatureId = picked);
                      }
                    },
                  ),
                  TextField(
                    controller: _bufferMetersCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Radius Buffer / Pencarian (meter)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      FilledButton(
                        onPressed: _createBufferPolygon,
                        child: const Text('Buat Poligon Buffer'),
                      ),
                      OutlinedButton(
                        onPressed: _runDistanceSummary,
                        child: const Text('Hitung Fitur Terdekat'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const SizedBox(height: 12),
          Card(
            color: Colors.green.shade50,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_analysisResult),
            ),
          ),
          SizedBox(height: math.max(12, 0).toDouble()),
        ],
      ),
    );
  }
}
