import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import '../core/utils/geo_math.dart';
import '../data/models/feature_model.dart';
import '../data/models/photo_model.dart';
import '../data/repositories/feature_repository.dart';
import '../data/repositories/photo_repository.dart';
import '../data/services/import_export_service.dart';
import '../data/sync/app_state.dart';
import 'feature_attribute_sheet.dart';

class FeatureActionSheet {
  static const List<(String, ExportFileFormat)> _formats =
      <(String, ExportFileFormat)>[
    ('GeoJSON', ExportFileFormat.geojson),
    ('KML', ExportFileFormat.kml),
    ('CSV', ExportFileFormat.csv),
    ('GPX', ExportFileFormat.gpx),
    ('Shapefile (ZIP)', ExportFileFormat.shapefileZip),
    ('GeoPackage', ExportFileFormat.geopackage),
  ];

  static Future<void> show(
    BuildContext context, {
    required FeatureModel feature,
    required Future<void> Function() onChanged,
  }) async {
    final AppState appState = AppScope.of(context);
    final String userId = appState.currentUser?.id ?? 'local';
    final String? action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            ListTile(
              title: Text(feature.name),
              subtitle: Text('Geometri: ${feature.geometryType}'),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Detail'),
              onTap: () => Navigator.pop(context, 'detail'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit atribut / folder'),
              onTap: () => Navigator.pop(context, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('Sembunyikan dari peta'),
              onTap: () => Navigator.pop(context, 'hide'),
            ),
            ListTile(
              leading: const Icon(Icons.file_download_outlined),
              title: const Text('Export as'),
              onTap: () => Navigator.pop(context, 'export'),
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Share'),
              onTap: () => Navigator.pop(context, 'share'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete ke Recycle Bin'),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;

    switch (action) {
      case 'detail':
        await _showDetails(context, feature);
      case 'edit':
        await FeatureAttributeSheet.show(
          context,
          feature: feature,
          userId: userId,
          onChanged: onChanged,
        );
      case 'hide':
        appState.workspaceController.setFeatureVisibility(feature.id, false);
      case 'delete':
        final bool confirmed = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text('Hapus "${feature.name}"?'),
                content: const Text(
                  'Fitur dipindahkan ke Recycle Bin dan masih dapat dipulihkan.',
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Batal'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Hapus'),
                  ),
                ],
              ),
            ) ??
            false;
        if (!confirmed || !context.mounted) return;
        await FeatureRepository.instance.softDeleteFeature(
          featureId: feature.id,
          userId: userId,
          reason: 'Dihapus dari menu aksi fitur',
        );
        await appState.syncEngine.refreshCounters(feature.projectId);
        await onChanged();
      case 'export':
        await _export(context, feature, share: false);
      case 'share':
        await _export(context, feature, share: true);
    }
  }

  static Future<void> _export(BuildContext context, FeatureModel feature,
      {required bool share}) async {
    final ExportFileFormat? format =
        await showModalBottomSheet<ExportFileFormat>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            const ListTile(title: Text('Pilih format ekspor')),
            ..._formats.map(
              (entry) => ListTile(
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: Text(entry.$1),
                onTap: () => Navigator.pop(context, entry.$2),
              ),
            ),
          ],
        ),
      ),
    );
    if (format == null || !context.mounted) return;

    final AppState appState = AppScope.of(context);
    final project = appState.currentProject;
    if (project == null) return;
    try {
      final Directory outputDirectory =
          await getApplicationDocumentsDirectory();
      final String filePath = await ImportExportService.exportFeatures(
        projectId: project.id,
        projectName: project.name,
        layerIds: <String>[feature.layerId],
        featureIds: <String>[feature.id],
        format: format,
        targetCrsCode: 'EPSG:4326',
        outputDirectory: outputDirectory.path,
      );
      if (!context.mounted) return;
      if (share) {
        await SharePlus.instance
            .share(ShareParams(files: <XFile>[XFile(filePath)]));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File diekspor: $filePath')),
        );
      }
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ekspor fitur gagal: $error')),
      );
    }
  }

  static Future<void> _showDetails(
    BuildContext context,
    FeatureModel feature,
  ) async {
    final Map<String, dynamic> geometry =
        jsonDecode(feature.geometryJson) as Map<String, dynamic>;
    final Map<String, dynamic> attributes =
        jsonDecode(feature.attributesJson) as Map<String, dynamic>;
    final List<LatLng> points = _coordinates(geometry['coordinates']);
    final String type = geometry['type'] as String? ?? feature.geometryType;
    final String measurement = switch (type) {
      'LineString' =>
        'Panjang: ${GeoMath.formatDistance(_lineLength(geometry['coordinates']), DistanceUnit.m)}',
      'MultiLineString' =>
        'Panjang: ${GeoMath.formatDistance(_multiLineLength(geometry['coordinates']), DistanceUnit.m)}',
      'Polygon' =>
        'Luas: ${GeoMath.formatArea(_polygonArea(geometry['coordinates']), AreaUnit.sqM)}',
      'MultiPolygon' =>
        'Luas: ${GeoMath.formatArea(_multiPolygonArea(geometry['coordinates']), AreaUnit.sqM)}',
      _ => 'Ukuran: -',
    };
    final List<PhotoModel> photos = await PhotoRepository.instance.listPhotos(
      feature.projectId,
      featureId: feature.id,
    );
    final int photoBytes = photos.fold<int>(0, (total, photo) {
      final File file = File(photo.localPath);
      return total + (file.existsSync() ? file.lengthSync() : 0);
    });
    final int vectorBytes = utf8
        .encode(
          '${feature.geometryJson}${feature.attributesJson}',
        )
        .length;
    final String dbPath = p.join(
      await getDatabasesPath(),
      'geomap_mobile.db',
    );
    final String coordinates = points.isEmpty
        ? '-'
        : points
            .map(
              (point) =>
                  '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}',
            )
            .join('\n');

    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(feature.name,
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text('Tipe: $type'),
                Text('Waktu pengambilan: ${feature.createdAt}'),
                Text(measurement),
                Text('Ukuran data fitur: $vectorBytes byte'),
                Text('Ukuran foto geotag: $photoBytes byte'),
                Text('Path penyimpanan: $dbPath'),
                Text('Elevasi: ${attributes['elevasi_m'] ?? '-'} m'),
                Text('Akurasi: ${attributes['akurasi_m'] ?? '-'} m'),
                const SizedBox(height: 8),
                const Text('Koordinat:',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                SelectableText(coordinates),
                if (photos.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  const Text('Foto geotag:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  ...photos.map(
                    (photo) => Text(
                      '${photo.createdAt} • ${photo.latitude?.toStringAsFixed(6) ?? '-'}, ${photo.longitude?.toStringAsFixed(6) ?? '-'} • elevasi ${photo.altitudeMeters?.toStringAsFixed(1) ?? '-'} m • akurasi ${photo.accuracyMeters?.toStringAsFixed(1) ?? '-'} m',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static List<LatLng> _coordinates(dynamic raw) {
    final List<LatLng> points = <LatLng>[];
    void visit(dynamic value) {
      if (value is List &&
          value.length >= 2 &&
          value[0] is num &&
          value[1] is num) {
        points.add(
          LatLng((value[1] as num).toDouble(), (value[0] as num).toDouble()),
        );
        return;
      }
      if (value is List) {
        for (final dynamic child in value) {
          visit(child);
        }
      }
    }

    visit(raw);
    return points;
  }

  static double _lineLength(dynamic raw) =>
      GeoMath.polylineLengthMeters(_coordinates(raw));

  static double _multiLineLength(dynamic raw) {
    if (raw is! List) return 0;
    return raw.fold<double>(
      0,
      (sum, line) => sum + _lineLength(line),
    );
  }

  static double _polygonArea(dynamic raw) {
    if (raw is! List || raw.isEmpty) return 0;
    final double outer = GeoMath.polygonAreaSqMeters(_coordinates(raw.first));
    final double holes = raw.skip(1).fold<double>(
          0,
          (sum, ring) => sum + GeoMath.polygonAreaSqMeters(_coordinates(ring)),
        );
    return (outer - holes).clamp(0, double.infinity).toDouble();
  }

  static double _multiPolygonArea(dynamic raw) {
    if (raw is! List) return 0;
    return raw.fold<double>(
      0,
      (sum, polygon) => sum + _polygonArea(polygon),
    );
  }
}
