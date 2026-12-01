import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:path/path.dart' as p;
import 'package:proj4dart/proj4dart.dart' as proj4;
import 'package:sqflite/sqflite.dart';
import 'package:xml/xml.dart';

import '../../core/utils/geo_math.dart';
import '../db/app_database.dart';
import 'shapefile_codec.dart';

enum ImportFileFormat {
  geojson,
  kml,
  kmz,
  csv,
  gpx,
  shapefileZip,
  geopackage,
  geotiff,
}

enum ExportFileFormat {
  geojson,
  kml,
  gpx,
  csv,
  shapefileZip,
  geopackage,
}

enum DuplicateResolutionMode {
  skipDuplicates,
  keepAll,
  updateExisting,
}

enum DuplicateKind {
  none,
  existingDb,
  intraFile,
}

class ImportProgressUpdate {
  const ImportProgressUpdate({
    required this.stageLabel,
    required this.fraction,
    required this.processed,
    required this.total,
  });

  final String stageLabel;
  final double fraction;
  final int processed;
  final int total;
}

class ParsedImportItem {
  const ParsedImportItem({
    required this.name,
    required this.geometryType,
    required this.geometryJsonMap,
    required this.attributes,
    required this.duplicateKind,
    this.matchedExistingFeatureId,
    this.validationError,
  });

  final String name;
  final String geometryType;
  final Map<String, dynamic> geometryJsonMap;
  final Map<String, dynamic> attributes;
  final DuplicateKind duplicateKind;
  final String? matchedExistingFeatureId;
  final String? validationError;

  bool get isValid => validationError == null;
}

class ImportPreviewSummary {
  const ImportPreviewSummary({
    required this.format,
    required this.sourceFileName,
    required this.effectiveSourceCrs,
    required this.totalRawFeatures,
    required this.validItems,
    required this.invalidReasons,
    required this.existingDuplicateCount,
    required this.intraFileDuplicateCount,
    this.detectedPrjInfo,
  });

  final ImportFileFormat format;
  final String sourceFileName;
  final String effectiveSourceCrs;
  final int totalRawFeatures;
  final List<ParsedImportItem> validItems;
  final List<String> invalidReasons;
  final int existingDuplicateCount;
  final int intraFileDuplicateCount;
  final String? detectedPrjInfo;

  int get invalidCount => invalidReasons.length;
  int get totalDuplicates => existingDuplicateCount + intraFileDuplicateCount;
}

class ImportCommitResult {
  const ImportCommitResult({
    required this.insertedCount,
    required this.updatedCount,
    required this.skippedDuplicateCount,
    required this.invalidCount,
    required this.targetLayerId,
    required this.targetLayerName,
  });

  final int insertedCount;
  final int updatedCount;
  final int skippedDuplicateCount;
  final int invalidCount;
  final String targetLayerId;
  final String targetLayerName;
}

class _ExistingFeatureSeed {
  const _ExistingFeatureSeed({
    required this.id,
    required this.geometryType,
    required this.geometryJson,
  });

  final String id;
  final String geometryType;
  final String geometryJson;
}

class _RawImportedRecord {
  const _RawImportedRecord({
    required this.name,
    required this.geometryType,
    required this.geometryJsonMap,
    required this.attributes,
  });

  final String name;
  final String geometryType;
  final Map<String, dynamic> geometryJsonMap;
  final Map<String, dynamic> attributes;
}

class _SpatialGridIndex {
  _SpatialGridIndex() : cellSizeDeg = 0.0005;

  final double cellSizeDeg;
  final Map<String, List<_IndexedGeometry>> _cells =
      <String, List<_IndexedGeometry>>{};

  void insert(_IndexedGeometry geom) {
    final int gx = (geom.centroidLat / cellSizeDeg).floor();
    final int gy = (geom.centroidLon / cellSizeDeg).floor();
    final String key = '$gx:$gy';
    _cells.putIfAbsent(key, () => <_IndexedGeometry>[]).add(geom);
  }

  _IndexedGeometry? findDuplicate(_IndexedGeometry candidate) {
    const double tolDeg = 0.000015;
    final int cx = (candidate.centroidLat / cellSizeDeg).floor();
    final int cy = (candidate.centroidLon / cellSizeDeg).floor();

    for (int dx = -1; dx <= 1; dx++) {
      for (int dy = -1; dy <= 1; dy++) {
        final List<_IndexedGeometry>? bucket = _cells['${cx + dx}:${cy + dy}'];
        if (bucket == null) continue;
        for (final _IndexedGeometry other in bucket) {
          if (other.geometryType != candidate.geometryType) continue;
          if ((other.centroidLat - candidate.centroidLat).abs() > tolDeg ||
              (other.centroidLon - candidate.centroidLon).abs() > tolDeg) {
            continue;
          }
          if ((other.minLat - candidate.minLat).abs() > tolDeg ||
              (other.maxLat - candidate.maxLat).abs() > tolDeg ||
              (other.minLon - candidate.minLon).abs() > tolDeg ||
              (other.maxLon - candidate.maxLon).abs() > tolDeg) {
            continue;
          }
          if (other.vertexCount != candidate.vertexCount) continue;
          if (_coordinatesMatch(other.sampleCoords, candidate.sampleCoords, tolDeg)) {
            return other;
          }
        }
      }
    }
    return null;
  }

  static bool _coordinatesMatch(
    List<List<double>> a,
    List<List<double>> b,
    double tolDeg,
  ) {
    if (a.length != b.length) return false;
    bool forwardMatch = true;
    for (int i = 0; i < a.length; i++) {
      if ((a[i][0] - b[i][0]).abs() > tolDeg ||
          (a[i][1] - b[i][1]).abs() > tolDeg) {
        forwardMatch = false;
        break;
      }
    }
    if (forwardMatch) return true;

    bool reverseMatch = true;
    final int n = a.length;
    for (int i = 0; i < n; i++) {
      if ((a[i][0] - b[n - 1 - i][0]).abs() > tolDeg ||
          (a[i][1] - b[n - 1 - i][1]).abs() > tolDeg) {
        reverseMatch = false;
        break;
      }
    }
    return reverseMatch;
  }
}

class _IndexedGeometry {
  const _IndexedGeometry({
    required this.id,
    required this.isExistingDb,
    required this.geometryType,
    required this.centroidLat,
    required this.centroidLon,
    required this.minLat,
    required this.minLon,
    required this.maxLat,
    required this.maxLon,
    required this.vertexCount,
    required this.sampleCoords,
  });

  final String id;
  final bool isExistingDb;
  final String geometryType;
  final double centroidLat;
  final double centroidLon;
  final double minLat;
  final double minLon;
  final double maxLat;
  final double maxLon;
  final int vertexCount;
  final List<List<double>> sampleCoords;

  static _IndexedGeometry? fromGeoJson({
    required String id,
    required bool isExistingDb,
    required String geometryType,
    required Map<String, dynamic> geoJson,
  }) {
    final List<List<double>> pts = <List<double>>[];
    _collectFlatLonLat(geoJson['coordinates'], pts);
    if (pts.isEmpty) return null;

    double minLon = double.infinity;
    double maxLon = double.negativeInfinity;
    double minLat = double.infinity;
    double maxLat = double.negativeInfinity;
    double sumLon = 0;
    double sumLat = 0;

    for (final List<double> pt in pts) {
      final double lon = pt[0];
      final double lat = pt[1];
      if (lon < minLon) minLon = lon;
      if (lon > maxLon) maxLon = lon;
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
      sumLon += lon;
      sumLat += lat;
    }

    final List<List<double>> samples = <List<double>>[];
    if (pts.length <= 24) {
      samples.addAll(pts);
    } else {
      final double step = (pts.length - 1) / 23.0;
      for (int i = 0; i < 24; i++) {
        samples.add(pts[(i * step).round().clamp(0, pts.length - 1)]);
      }
    }

    return _IndexedGeometry(
      id: id,
      isExistingDb: isExistingDb,
      geometryType: geometryType,
      centroidLat: sumLat / pts.length,
      centroidLon: sumLon / pts.length,
      minLat: minLat,
      minLon: minLon,
      maxLat: maxLat,
      maxLon: maxLon,
      vertexCount: pts.length,
      sampleCoords: samples,
    );
  }
}

void _collectFlatLonLat(dynamic node, List<List<double>> out) {
  if (node is! List || node.isEmpty) return;
  if (node.first is num && node.length >= 2) {
    out.add(<double>[
      (node[0] as num).toDouble(),
      (node[1] as num).toDouble(),
    ]);
    return;
  }
  for (final dynamic child in node) {
    _collectFlatLonLat(child, out);
  }
}

class ImportExportService {
  ImportExportService._();

  static const int commitBatchSize = 500;
  static const Duration _progressThrottle = Duration(milliseconds: 120);

  static ImportFileFormat? detectFormatFromPath(String filePath) {
    final String lower = filePath.toLowerCase();
    if (lower.endsWith('.geojson') || lower.endsWith('.json')) {
      return ImportFileFormat.geojson;
    }
    if (lower.endsWith('.kml')) return ImportFileFormat.kml;
    if (lower.endsWith('.kmz')) return ImportFileFormat.kmz;
    if (lower.endsWith('.csv')) return ImportFileFormat.csv;
    if (lower.endsWith('.gpx')) return ImportFileFormat.gpx;
    if (lower.endsWith('.zip')) return ImportFileFormat.shapefileZip;
    if (lower.endsWith('.gpkg')) return ImportFileFormat.geopackage;
    if (lower.endsWith('.tif') || lower.endsWith('.tiff')) {
      return ImportFileFormat.geotiff;
    }
    return null;
  }

  static Future<ImportPreviewSummary> prepareImportPreview({
    required String filePath,
    required ImportFileFormat format,
    required String projectId,
    required String sourceCrsCode,
    String? targetLayerId,
    void Function(ImportProgressUpdate)? onProgress,
  }) async {
    onProgress?.call(
      const ImportProgressUpdate(
        stageLabel: 'Membaca data indeks proyek...',
        fraction: 0.1,
        processed: 0,
        total: 100,
      ),
    );

    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> existingRows = await db.query(
      'features',
      columns: <String>['id', 'geometry_type', 'geometry_json'],
      where: targetLayerId != null
          ? 'project_id = ? AND layer_id = ? AND deleted_at IS NULL'
          : 'project_id = ? AND deleted_at IS NULL',
      whereArgs: targetLayerId != null
          ? <Object?>[projectId, targetLayerId]
          : <Object?>[projectId],
    );

    final List<_ExistingFeatureSeed> existingSeeds = existingRows
        .map(
          (r) => _ExistingFeatureSeed(
            id: r['id'] as String,
            geometryType: r['geometry_type'] as String,
            geometryJson: r['geometry_json'] as String,
          ),
        )
        .toList();

    List<_RawImportedRecord>? preReadGpkgRows;
    String? detectedGpkgSrid;
    if (format == ImportFileFormat.geopackage) {
      final ({List<_RawImportedRecord> records, String? detectedCrs}) gpkg =
          await _readGeoPackageRaw(filePath);
      preReadGpkgRows = gpkg.records;
      detectedGpkgSrid = gpkg.detectedCrs;
    }

    onProgress?.call(
      const ImportProgressUpdate(
        stageLabel: 'Memproses & memvalidasi geometri di latar belakang...',
        fraction: 0.35,
        processed: 35,
        total: 100,
      ),
    );

    final ImportPreviewSummary summary = await Isolate.run(
      () => _processImportInIsolate(
        filePath: filePath,
        format: format,
        sourceCrsCode: sourceCrsCode,
        existingSeeds: existingSeeds,
        preReadGpkgRows: preReadGpkgRows,
        detectedGpkgCrs: detectedGpkgSrid,
      ),
    );

    onProgress?.call(
      const ImportProgressUpdate(
        stageLabel: 'Pratinjau impor siap.',
        fraction: 1.0,
        processed: 100,
        total: 100,
      ),
    );

    return summary;
  }

  static Future<ImportCommitResult> commitImport({
    required ImportPreviewSummary preview,
    required String projectId,
    required String userId,
    required DuplicateResolutionMode duplicateMode,
    String? existingLayerId,
    String? newLayerName,
    String? folderId,
    void Function(ImportProgressUpdate)? onProgress,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    String layerId = existingLayerId ?? '';
    String layerName = newLayerName ?? p.basenameWithoutExtension(preview.sourceFileName);

    if (layerId.isEmpty) {
      final String dominantType = preview.validItems.isNotEmpty
          ? _normalizeLayerType(preview.validItems.first.geometryType)
          : 'Polygon';
      layerId = 'lyr_${DateTime.now().microsecondsSinceEpoch}';
      final List<Map<String, Object?>> countRows = await db.rawQuery(
        'SELECT COALESCE(MAX(sort_order), -1) + 1 AS next_order FROM layers WHERE project_id = ? AND deleted_at IS NULL',
        <Object?>[projectId],
      );
      final int nextOrder = (countRows.first['next_order'] as num?)?.toInt() ?? 0;

      await db.insert('layers', <String, Object?>{
        'id': layerId,
        'project_id': projectId,
        'folder_id': folderId,
        'name': layerName,
        'geometry_type': dominantType,
        'color_hex': '#2E7D32',
        'opacity': 0.85,
        'is_visible': 1,
        'sort_order': nextOrder,
        'created_by': userId,
        'created_at': nowUtc,
        'updated_at': nowUtc,
      });
    } else {
      final List<Map<String, Object?>> layerRows = await db.query(
        'layers',
        columns: <String>['name'],
        where: 'id = ?',
        whereArgs: <Object?>[layerId],
        limit: 1,
      );
      if (layerRows.isNotEmpty) {
        layerName = (layerRows.first['name'] as String?) ?? layerName;
      }
    }

    int inserted = 0;
    int updated = 0;
    int skippedDuplicates = 0;

    final List<ParsedImportItem> items = preview.validItems;
    final int total = items.length;
    DateTime lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

    for (int start = 0; start < total; start += commitBatchSize) {
      final int end = math.min(start + commitBatchSize, total);
      final List<ParsedImportItem> chunk = items.sublist(start, end);

      await db.transaction((txn) async {
        final Batch batch = txn.batch();
        for (int i = 0; i < chunk.length; i++) {
          final ParsedImportItem item = chunk[i];
          final bool isDup = item.duplicateKind != DuplicateKind.none;

          if (isDup && duplicateMode == DuplicateResolutionMode.skipDuplicates) {
            skippedDuplicates++;
            continue;
          }

          if (item.duplicateKind == DuplicateKind.intraFile &&
              duplicateMode == DuplicateResolutionMode.updateExisting) {
            skippedDuplicates++;
            continue;
          }

          if (item.duplicateKind == DuplicateKind.existingDb &&
              duplicateMode == DuplicateResolutionMode.updateExisting &&
              item.matchedExistingFeatureId != null) {
            batch.rawUpdate(
              '''
              UPDATE features
              SET name = ?, geometry_type = ?, geometry_json = ?, attributes_json = ?,
                  updated_by = ?, updated_at = ?, sync_status = ?, version = version + 1
              WHERE id = ?
              ''',
              <Object?>[
                item.name,
                item.geometryType,
                jsonEncode(item.geometryJsonMap),
                jsonEncode(item.attributes),
                userId,
                nowUtc,
                'pending_sync',
                item.matchedExistingFeatureId,
              ],
            );
            updated++;
            continue;
          }

          final String fid =
              'ftr_${DateTime.now().microsecondsSinceEpoch}_${start + i}';
          batch.insert('features', <String, Object?>{
            'id': fid,
            'project_id': projectId,
            'layer_id': layerId,
            'folder_id': folderId,
            'name': item.name,
            'geometry_type': item.geometryType,
            'geometry_json': jsonEncode(item.geometryJsonMap),
            'attributes_json': jsonEncode(item.attributes),
            'sync_status': 'pending_sync',
            'version': 1,
            'created_by': userId,
            'updated_by': userId,
            'created_at': nowUtc,
            'updated_at': nowUtc,
          });
          inserted++;
        }
        await batch.commit(noResult: true);
      });

      final DateTime now = DateTime.now();
      if (onProgress != null &&
          (end == total || now.difference(lastEmit) >= _progressThrottle)) {
        lastEmit = now;
        onProgress(
          ImportProgressUpdate(
            stageLabel: 'Menyimpan batch $end dari $total fitur...',
            fraction: total == 0 ? 1.0 : end / total,
            processed: end,
            total: total,
          ),
        );
      }

      await Future<void>.delayed(Duration.zero);
    }

    await db.insert('import_history', <String, Object?>{
      'id': 'imp_${DateTime.now().microsecondsSinceEpoch}',
      'project_id': projectId,
      'layer_id': layerId,
      'file_name': preview.sourceFileName,
      'format': preview.format.name,
      'source_crs': preview.effectiveSourceCrs,
      'total_features': preview.totalRawFeatures,
      'imported_count': inserted + updated,
      'skipped_count': skippedDuplicates + preview.invalidCount,
      'created_by': userId,
      'created_at': nowUtc,
    });

    await db.insert('activity_logs', <String, Object?>{
      'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
      'project_id': projectId,
      'user_id': userId,
      'action_type': 'import_data',
      'target_type': 'layer',
      'target_id': layerId,
      'description':
          'Impor ${preview.sourceFileName} ($layerName): +$inserted baru, $updated diperbarui, $skippedDuplicates duplikat dilewati, ${preview.invalidCount} tidak valid.',
      'created_at': nowUtc,
    });

    onProgress?.call(
      ImportProgressUpdate(
        stageLabel: 'Impor selesai.',
        fraction: 1.0,
        processed: total,
        total: total,
      ),
    );

    return ImportCommitResult(
      insertedCount: inserted,
      updatedCount: updated,
      skippedDuplicateCount: skippedDuplicates,
      invalidCount: preview.invalidCount,
      targetLayerId: layerId,
      targetLayerName: layerName,
    );
  }

  static Future<String> exportFeatures({
    required String projectId,
    required String projectName,
    required List<String> layerIds,
    List<String>? featureIds,
    required ExportFileFormat format,
    required String targetCrsCode,
    required String outputDirectory,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = <Map<String, Object?>>[];

    final List<String> ids = featureIds ?? layerIds;
    for (int i = 0; i < ids.length; i += 500) {
      final List<String> chunk = ids.sublist(i, math.min(i + 500, ids.length));
      final String placeholders = List.filled(chunk.length, '?').join(',');
      final String idColumn = featureIds == null ? 'layer_id' : 'id';
      final List<Map<String, Object?>> partRows = await db.rawQuery(
        '''
        SELECT id, layer_id, name, geometry_type, geometry_json, attributes_json
        FROM features
        WHERE project_id = ? AND deleted_at IS NULL AND $idColumn IN ($placeholders)
        ORDER BY updated_at ASC
        ''',
        <Object?>[projectId, ...chunk],
      );
      rows.addAll(partRows);
    }

    final List<Map<String, dynamic>> exportItems = <Map<String, dynamic>>[];
    final proj4.Projection wgs84 = _resolveProjection('EPSG:4326');
    final proj4.Projection dstProj = _resolveProjection(targetCrsCode);
    final bool needsTransform = targetCrsCode != 'EPSG:4326';

    for (final Map<String, Object?> r in rows) {
      final Map<String, dynamic> rawGeo =
          jsonDecode(r['geometry_json'] as String) as Map<String, dynamic>;
      final Map<String, dynamic> transformedGeo = needsTransform
          ? _transformGeoJsonGeometry(rawGeo, wgs84, dstProj)
          : rawGeo;

      final Map<String, dynamic> attrs =
          (jsonDecode((r['attributes_json'] as String?) ?? '{}')
              as Map<String, dynamic>);

      exportItems.add(<String, dynamic>{
        'id': r['id'] as String,
        'layer_id': r['layer_id'] as String,
        'name': (r['name'] as String?) ?? 'Fitur',
        'geometry_type': r['geometry_type'] as String,
        'geometry': transformedGeo,
        'wgs84_geometry': rawGeo,
        'attributes': attrs,
      });
    }

    final String safeProject =
        projectName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final String stamp = DateTime.now().toUtc().millisecondsSinceEpoch.toString();

    switch (format) {
      case ExportFileFormat.geojson:
        final Map<String, dynamic> fc = <String, dynamic>{
          'type': 'FeatureCollection',
          'name': projectName,
          'crs': <String, dynamic>{
            'type': 'name',
            'properties': <String, String>{'name': targetCrsCode},
          },
          'features': exportItems
              .map(
                (item) => <String, dynamic>{
                  'type': 'Feature',
                  'id': item['id'],
                  'geometry': item['geometry'],
                  'properties': <String, dynamic>{
                    'name': item['name'],
                    'layer_id': item['layer_id'],
                    ...(item['attributes'] as Map<String, dynamic>),
                  },
                },
              )
              .toList(),
        };
        final String outPath = p.join(outputDirectory, '${safeProject}_$stamp.geojson');
        await File(outPath).writeAsString(const JsonEncoder.withIndent('  ').convert(fc));
        return outPath;

      case ExportFileFormat.csv:
        final Set<String> attrKeys = <String>{};
        for (final item in exportItems) {
          attrKeys.addAll((item['attributes'] as Map<String, dynamic>).keys);
        }
        final List<String> sortedAttrKeys = attrKeys.toList()..sort();

        final List<List<dynamic>> csvRows = <List<dynamic>>[
          <String>[
            'id',
            'layer_id',
            'name',
            'geometry_type',
            'wkt',
            'latitude',
            'longitude',
            'crs',
            ...sortedAttrKeys,
          ],
        ];

        for (final item in exportItems) {
          final Map<String, dynamic> geo =
              item['geometry'] as Map<String, dynamic>;
          final Map<String, dynamic> wgsGeo =
              item['wgs84_geometry'] as Map<String, dynamic>;
          final ({double lat, double lon}) center = _representativeLatLon(wgsGeo);
          final String wkt = _geoJsonToWkt(geo);
          final Map<String, dynamic> attrs =
              item['attributes'] as Map<String, dynamic>;

          csvRows.add(<dynamic>[
            item['id'],
            item['layer_id'],
            item['name'],
            item['geometry_type'],
            wkt,
            center.lat.toStringAsFixed(7),
            center.lon.toStringAsFixed(7),
            targetCrsCode,
            ...sortedAttrKeys.map((k) => attrs[k]?.toString() ?? ''),
          ]);
        }

        final String outPath = p.join(outputDirectory, '${safeProject}_$stamp.csv');
        await File(outPath).writeAsString(const ListToCsvConverter().convert(csvRows));
        return outPath;

      case ExportFileFormat.kml:
        final XmlBuilder builder = XmlBuilder();
        builder.processing('xml', 'version="1.0" encoding="UTF-8"');
        builder.element(
          'kml',
          attributes: <String, String>{
            'xmlns': 'http://www.opengis.net/kml/2.2',
          },
          nest: () {
            builder.element('Document', nest: () {
              builder.element('name', nest: projectName);
              for (final item in exportItems) {
                final Map<String, dynamic> wgsGeo =
                    item['wgs84_geometry'] as Map<String, dynamic>;
                final Map<String, dynamic> attrs =
                    item['attributes'] as Map<String, dynamic>;
                builder.element('Placemark', nest: () {
                  builder.element('name', nest: item['name'].toString());
                  if (attrs.isNotEmpty) {
                    builder.element('ExtendedData', nest: () {
                      for (final e in attrs.entries) {
                        builder.element(
                          'Data',
                          attributes: <String, String>{'name': e.key},
                          nest: () {
                            builder.element('value', nest: '${e.value ?? ''}');
                          },
                        );
                      }
                    });
                  }
                  _writeKmlGeometry(builder, wgsGeo);
                });
              }
            });
          },
        );
        final String outPath = p.join(outputDirectory, '${safeProject}_$stamp.kml');
        await File(outPath).writeAsString(
          builder.buildDocument().toXmlString(pretty: true),
        );
        return outPath;

      case ExportFileFormat.gpx:
        final XmlBuilder builder = XmlBuilder();
        builder.processing('xml', 'version="1.0" encoding="UTF-8"');
        builder.element(
          'gpx',
          attributes: <String, String>{
            'version': '1.1',
            'creator': 'GeoMap Mobile',
            'xmlns': 'http://www.topografix.com/GPX/1/1',
          },
          nest: () {
            builder.element('metadata', nest: () {
              builder.element('name', nest: projectName);
            });
            for (final item in exportItems) {
              final Map<String, dynamic> wgsGeo =
                  item['wgs84_geometry'] as Map<String, dynamic>;
              _writeGpxFeature(
                builder,
                name: item['name'].toString(),
                attributes: item['attributes'] as Map<String, dynamic>,
                geoJson: wgsGeo,
              );
            }
          },
        );
        final String outPath = p.join(outputDirectory, '${safeProject}_$stamp.gpx');
        await File(outPath).writeAsString(
          builder.buildDocument().toXmlString(pretty: true),
        );
        return outPath;

      case ExportFileFormat.shapefileZip:
        final String dominantShapeType = exportItems.isNotEmpty
            ? (exportItems.first['geometry_type'] as String)
            : 'Point';
        final List<Map<String, dynamic>> compatibleItems = exportItems
            .where((item) =>
                _normalizeLayerType(item['geometry_type'] as String) ==
                _normalizeLayerType(dominantShapeType))
            .toList();
        final Uint8List zipBytes = ShapefileCodec.encodeToZipBytes(
          layerName: projectName,
          shapeGeometryType: dominantShapeType,
          items: compatibleItems,
        );
        final String outPath = p.join(outputDirectory, '${safeProject}_$stamp.zip');
        await File(outPath).writeAsBytes(zipBytes);
        return outPath;

      case ExportFileFormat.geopackage:
        final String outPath = p.join(outputDirectory, '${safeProject}_$stamp.gpkg');
        await _writeGeoPackageFile(
          outPath: outPath,
          tableName: safeProject.toLowerCase(),
          srsId: _epsgNumber(targetCrsCode),
          items: exportItems,
        );
        return outPath;
    }
  }

  static Future<ImportPreviewSummary> _processImportInIsolate({
    required String filePath,
    required ImportFileFormat format,
    required String sourceCrsCode,
    required List<_ExistingFeatureSeed> existingSeeds,
    List<_RawImportedRecord>? preReadGpkgRows,
    String? detectedGpkgCrs,
  }) async {
    String effectiveSourceCrs = sourceCrsCode;
    String? prjInfo = detectedGpkgCrs;
    final List<_RawImportedRecord> rawRecords = <_RawImportedRecord>[];

    switch (format) {
      case ImportFileFormat.geojson:
        final String raw = await File(filePath).readAsString();
        final dynamic decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final String? detected = _detectGeoJsonCrs(decoded);
          if (detected != null) {
            prjInfo = detected;
            if (sourceCrsCode == 'auto') effectiveSourceCrs = detected;
          }
          final List<dynamic> features =
              (decoded['features'] as List<dynamic>?) ?? <dynamic>[];
          for (int i = 0; i < features.length; i++) {
            final Map<String, dynamic>? f = features[i] as Map<String, dynamic>?;
            if (f == null) continue;
            final Map<String, dynamic>? geom =
                f['geometry'] as Map<String, dynamic>?;
            if (geom == null) continue;
            final Map<String, dynamic> props =
                (f['properties'] as Map<String, dynamic>?) ?? <String, dynamic>{};
            rawRecords.add(
              _RawImportedRecord(
                name: props['name']?.toString() ?? 'Fitur ${i + 1}',
                geometryType: (geom['type'] as String?) ?? 'Point',
                geometryJsonMap: geom,
                attributes: props,
              ),
            );
          }
        }
        break;

      case ImportFileFormat.kml:
        final String xmlStr = await File(filePath).readAsString();
        rawRecords.addAll(_parseKmlXml(xmlStr));
        break;

      case ImportFileFormat.kmz:
        final Map<String, Uint8List> entries =
            await ArchiveSafetyLimits.readSafeZipFile(
          filePath,
          allowedExtensions: <String>{'.kml'},
        );
        for (final MapEntry<String, Uint8List> entry in entries.entries) {
          final String xmlStr = utf8.decode(entry.value, allowMalformed: true);
          rawRecords.addAll(_parseKmlXml(xmlStr));
        }
        break;

      case ImportFileFormat.gpx:
        final String xmlStr = await File(filePath).readAsString();
        rawRecords.addAll(_parseGpxXml(xmlStr));
        break;

      case ImportFileFormat.csv:
        final String csvStr = await File(filePath).readAsString();
        rawRecords.addAll(_parseCsvText(csvStr));
        break;

      case ImportFileFormat.shapefileZip:
        final ShapefileReadResult shp = await ShapefileCodec.readZipFile(filePath);
        prjInfo = shp.detectedPrjText;
        if (sourceCrsCode == 'auto' && shp.detectedPrjText != null) {
          effectiveSourceCrs = _detectCrsFromPrj(shp.detectedPrjText!) ?? 'EPSG:4326';
        }
        for (int i = 0; i < shp.records.length; i++) {
          final ShapefileRecord rec = shp.records[i];
          rawRecords.add(
            _RawImportedRecord(
              name: rec.attributes['name']?.toString() ?? 'SHP ${i + 1}',
              geometryType: rec.geometryType,
              geometryJsonMap: rec.geometryJsonMap,
              attributes: rec.attributes,
            ),
          );
        }
        break;

      case ImportFileFormat.geopackage:
        if (sourceCrsCode == 'auto' && detectedGpkgCrs != null) {
          effectiveSourceCrs = detectedGpkgCrs;
        }
        if (preReadGpkgRows != null) {
          rawRecords.addAll(preReadGpkgRows);
        }
        break;

      case ImportFileFormat.geotiff:
        final _RawImportedRecord? tiffFootprint =
            await _readGeoTiffMetadataFootprint(filePath);
        if (tiffFootprint != null) {
          rawRecords.add(tiffFootprint);
        }
        break;
    }

    if (effectiveSourceCrs == 'auto') {
      effectiveSourceCrs = 'EPSG:4326';
    }

    final _SpatialGridIndex gridIndex = _SpatialGridIndex();
    for (final _ExistingFeatureSeed seed in existingSeeds) {
      try {
        final Map<String, dynamic> geo =
            jsonDecode(seed.geometryJson) as Map<String, dynamic>;
        final _IndexedGeometry? indexed = _IndexedGeometry.fromGeoJson(
          id: seed.id,
          isExistingDb: true,
          geometryType: seed.geometryType,
          geoJson: geo,
        );
        if (indexed != null) {
          gridIndex.insert(indexed);
        }
      } catch (_) {}
    }

    final proj4.Projection srcProj = _resolveProjection(effectiveSourceCrs);
    final proj4.Projection wgs84 = _resolveProjection('EPSG:4326');
    final bool needsTransform = effectiveSourceCrs != 'EPSG:4326';

    final List<ParsedImportItem> validItems = <ParsedImportItem>[];
    final List<String> invalidReasons = <String>[];
    int existingDupCount = 0;
    int intraFileDupCount = 0;

    for (int i = 0; i < rawRecords.length; i++) {
      final _RawImportedRecord raw = rawRecords[i];

      Map<String, dynamic> transformedGeo;
      try {
        transformedGeo = needsTransform
            ? _transformGeoJsonGeometry(raw.geometryJsonMap, srcProj, wgs84)
            : raw.geometryJsonMap;
      } catch (e) {
        invalidReasons.add('Baris ${i + 1} (${raw.name}): gagal transformasi CRS ($e)');
        continue;
      }

      final String? validationError = _validateWgs84GeoJson(transformedGeo);
      if (validationError != null) {
        invalidReasons.add('Baris ${i + 1} (${raw.name}): $validationError');
        continue;
      }

      final String geomType = (transformedGeo['type'] as String?) ?? raw.geometryType;
      final _IndexedGeometry? candidate = _IndexedGeometry.fromGeoJson(
        id: 'incoming_$i',
        isExistingDb: false,
        geometryType: geomType,
        geoJson: transformedGeo,
      );

      DuplicateKind dupKind = DuplicateKind.none;
      String? matchedExistingId;
      if (candidate != null) {
        final _IndexedGeometry? match = gridIndex.findDuplicate(candidate);
        if (match != null) {
          if (match.isExistingDb) {
            dupKind = DuplicateKind.existingDb;
            matchedExistingId = match.id;
            existingDupCount++;
          } else {
            dupKind = DuplicateKind.intraFile;
            intraFileDupCount++;
          }
        } else {
          gridIndex.insert(candidate);
        }
      }

      validItems.add(
        ParsedImportItem(
          name: raw.name,
          geometryType: geomType,
          geometryJsonMap: transformedGeo,
          attributes: raw.attributes,
          duplicateKind: dupKind,
          matchedExistingFeatureId: matchedExistingId,
        ),
      );
    }

    return ImportPreviewSummary(
      format: format,
      sourceFileName: p.basename(filePath),
      effectiveSourceCrs: effectiveSourceCrs,
      totalRawFeatures: rawRecords.length,
      validItems: validItems,
      invalidReasons: invalidReasons,
      existingDuplicateCount: existingDupCount,
      intraFileDuplicateCount: intraFileDupCount,
      detectedPrjInfo: prjInfo,
    );
  }

  static proj4.Projection _resolveProjection(String epsgCode) {
    final String normalized = epsgCode.toUpperCase().trim();
    final proj4.Projection? existing = proj4.Projection.get(normalized);
    if (existing != null) return existing;

    if (normalized == 'EPSG:3857') {
      return proj4.Projection.add(
        'EPSG:3857',
        '+proj=merc +a=6378137 +b=6378137 +lat_ts=0 +lon_0=0 +x_0=0 +y_0=0 +k=1 +units=m +nadgrids=@null +wktext +no_defs',
      );
    }

    if (normalized.startsWith('EPSG:327')) {
      final int? zone = int.tryParse(normalized.substring(8));
      if (zone != null && zone >= 1 && zone <= 60) {
        return proj4.Projection.add(
          normalized,
          '+proj=utm +zone=$zone +south +datum=WGS84 +units=m +no_defs',
        );
      }
    }

    if (normalized.startsWith('EPSG:326')) {
      final int? zone = int.tryParse(normalized.substring(8));
      if (zone != null && zone >= 1 && zone <= 60) {
        return proj4.Projection.add(
          normalized,
          '+proj=utm +zone=$zone +datum=WGS84 +units=m +no_defs',
        );
      }
    }

    return proj4.Projection.WGS84;
  }

  static Map<String, dynamic> _transformGeoJsonGeometry(
    Map<String, dynamic> geoJson,
    proj4.Projection src,
    proj4.Projection dst,
  ) {
    final String type = geoJson['type'] as String;
    final dynamic coords = geoJson['coordinates'];
    return <String, dynamic>{
      'type': type,
      'coordinates': _transformCoordTree(coords, src, dst),
    };
  }

  static dynamic _transformCoordTree(
    dynamic node,
    proj4.Projection src,
    proj4.Projection dst,
  ) {
    if (node is! List) return node;
    if (node.isNotEmpty && node.first is num) {
      final double x = (node[0] as num).toDouble();
      final double y = (node[1] as num).toDouble();
      final proj4.Point out = src.transform(dst, proj4.Point(x: x, y: y));
      if (!out.x.isFinite || !out.y.isFinite) {
        throw const FormatException('Koordinat hasil transformasi bukan angka valid.');
      }
      return <double>[out.x, out.y];
    }
    return node.map((child) => _transformCoordTree(child, src, dst)).toList();
  }

  static String? _validateWgs84GeoJson(Map<String, dynamic> geoJson) {
    final String? type = geoJson['type'] as String?;
    final dynamic coords = geoJson['coordinates'];
    if (type == null || coords == null) {
      return 'Struktur GeoJSON tidak lengkap.';
    }

    final List<List<double>> flat = <List<double>>[];
    _collectFlatLonLat(coords, flat);
    if (flat.isEmpty) return 'Geometri tidak memiliki titik koordinat.';

    for (final List<double> pt in flat) {
      final double lon = pt[0];
      final double lat = pt[1];
      if (!lon.isFinite || !lat.isFinite) {
        return 'Terdapat koordinat NaN/Tak Hingga.';
      }
      if (lon < -180.0 || lon > 180.0 || lat < -90.0 || lat > 90.0) {
        return 'Koordinat ($lat, $lon) di luar rentang WGS84. Periksa pilihan CRS sumber.';
      }
    }

    if (type == 'LineString') {
      final List<dynamic> list = coords as List<dynamic>;
      if (list.length < 2) return 'Garis harus memiliki minimal 2 vertex.';
    } else if (type == 'Polygon') {
      final List<dynamic> rings = coords as List<dynamic>;
      if (rings.isEmpty) return 'Poligon tidak memiliki cincin koordinat.';
      final List<dynamic> outer = rings.first as List<dynamic>;
      if (outer.length < 4) return 'Cincin poligon minimal memiliki 4 titik tertutup.';
      _ensureRingClosed(outer);
    } else if (type == 'MultiPolygon') {
      final List<dynamic> polys = coords as List<dynamic>;
      if (polys.isEmpty) return 'MultiPolygon kosong.';
      for (final dynamic poly in polys) {
        final List<dynamic> rings = poly as List<dynamic>;
        if (rings.isEmpty || (rings.first as List<dynamic>).length < 4) {
          return 'Salah satu bagian MultiPolygon memiliki kurang dari 4 titik.';
        }
        _ensureRingClosed(rings.first as List<dynamic>);
      }
    }
    return null;
  }

  static void _ensureRingClosed(List<dynamic> ring) {
    if (ring.length < 3) return;
    final List<dynamic> first = ring.first as List<dynamic>;
    final List<dynamic> last = ring.last as List<dynamic>;
    if ((first[0] as num).toDouble() != (last[0] as num).toDouble() ||
        (first[1] as num).toDouble() != (last[1] as num).toDouble()) {
      ring.add(<double>[
        (first[0] as num).toDouble(),
        (first[1] as num).toDouble(),
      ]);
    }
  }

  static String? _detectGeoJsonCrs(Map<String, dynamic> decoded) {
    final dynamic crs = decoded['crs'];
    if (crs is Map<String, dynamic>) {
      final dynamic props = crs['properties'];
      if (props is Map<String, dynamic>) {
        final String? name = props['name']?.toString().toUpperCase();
        if (name != null) {
          final RegExpMatch? m = RegExp(r'EPSG[:/]+(\d+)').firstMatch(name);
          if (m != null) return 'EPSG:${m.group(1)}';
        }
      }
    }
    return null;
  }

  static String? _detectCrsFromPrj(String prj) {
    final String upper = prj.toUpperCase();
    if (upper.contains('WGS_1984_UTM_ZONE_')) {
      final RegExpMatch? m =
          RegExp(r'UTM_ZONE_(\d+)([NS])').firstMatch(upper);
      if (m != null) {
        final int zone = int.parse(m.group(1)!);
        final bool south = m.group(2) == 'S';
        return south ? 'EPSG:${32700 + zone}' : 'EPSG:${32600 + zone}';
      }
    }
    if (upper.contains('WGS_1984') || upper.contains('WGS 84')) {
      return 'EPSG:4326';
    }
    return null;
  }

  static List<_RawImportedRecord> _parseKmlXml(String xmlStr) {
    final XmlDocument doc = XmlDocument.parse(xmlStr);
    final List<_RawImportedRecord> records = <_RawImportedRecord>[];
    int idx = 0;

    for (final XmlElement pm in doc.findAllElements('Placemark')) {
      idx++;
      final String name =
          pm.getElement('name')?.innerText.trim() ?? 'Placemark $idx';
      final Map<String, dynamic> attrs = <String, dynamic>{};
      final String? desc = pm.getElement('description')?.innerText.trim();
      if (desc != null && desc.isNotEmpty) attrs['description'] = desc;
      for (final XmlElement data in pm.findAllElements('Data')) {
        final String? key = data.getAttribute('name');
        final String? val = data.getElement('value')?.innerText;
        if (key != null) attrs[key] = val ?? '';
      }

      final XmlElement? multi = pm.getElement('MultiGeometry');
      if (multi != null) {
        final ({String type, Map<String, dynamic> geoJson})? parsed =
            _parseKmlMultiGeometry(multi);
        if (parsed != null) {
          records.add(
            _RawImportedRecord(
              name: name,
              geometryType: parsed.type,
              geometryJsonMap: parsed.geoJson,
              attributes: attrs,
            ),
          );
        }
        continue;
      }

      final ({String type, Map<String, dynamic> geoJson})? single =
          _parseSingleKmlGeometry(pm);
      if (single != null) {
        records.add(
          _RawImportedRecord(
            name: name,
            geometryType: single.type,
            geometryJsonMap: single.geoJson,
            attributes: attrs,
          ),
        );
      }
    }
    return records;
  }

  static ({String type, Map<String, dynamic> geoJson})? _parseKmlMultiGeometry(
    XmlElement multi,
  ) {
    final List<List<double>> pts = <List<double>>[];
    final List<List<List<double>>> lines = <List<List<double>>>[];
    final List<List<List<List<double>>>> polys = <List<List<List<double>>>>[];

    for (final XmlElement child in multi.childElements) {
      if (child.name.local == 'Point') {
        final List<List<double>> c = _parseKmlCoordsText(
          child.getElement('coordinates')?.innerText ?? '',
        );
        if (c.isNotEmpty) pts.add(c.first);
      } else if (child.name.local == 'LineString') {
        final List<List<double>> c = _parseKmlCoordsText(
          child.getElement('coordinates')?.innerText ?? '',
        );
        if (c.length >= 2) lines.add(c);
      } else if (child.name.local == 'Polygon') {
        final List<List<List<double>>>? rings = _parseKmlPolygonRings(child);
        if (rings != null) polys.add(rings);
      }
    }

    if (polys.isNotEmpty) {
      return polys.length == 1
          ? (
              type: 'Polygon',
              geoJson: <String, dynamic>{
                'type': 'Polygon',
                'coordinates': polys.first,
              },
            )
          : (
              type: 'MultiPolygon',
              geoJson: <String, dynamic>{
                'type': 'MultiPolygon',
                'coordinates': polys,
              },
            );
    }
    if (lines.isNotEmpty) {
      return lines.length == 1
          ? (
              type: 'LineString',
              geoJson: <String, dynamic>{
                'type': 'LineString',
                'coordinates': lines.first,
              },
            )
          : (
              type: 'MultiLineString',
              geoJson: <String, dynamic>{
                'type': 'MultiLineString',
                'coordinates': lines,
              },
            );
    }
    if (pts.isNotEmpty) {
      return pts.length == 1
          ? (
              type: 'Point',
              geoJson: <String, dynamic>{
                'type': 'Point',
                'coordinates': pts.first,
              },
            )
          : (
              type: 'MultiPoint',
              geoJson: <String, dynamic>{
                'type': 'MultiPoint',
                'coordinates': pts,
              },
            );
    }
    return null;
  }

  static ({String type, Map<String, dynamic> geoJson})? _parseSingleKmlGeometry(
    XmlElement parent,
  ) {
    final XmlElement? pointEl = parent.getElement('Point');
    if (pointEl != null) {
      final List<List<double>> c = _parseKmlCoordsText(
        pointEl.getElement('coordinates')?.innerText ?? '',
      );
      if (c.isNotEmpty) {
        return (
          type: 'Point',
          geoJson: <String, dynamic>{'type': 'Point', 'coordinates': c.first},
        );
      }
    }
    final XmlElement? lineEl = parent.getElement('LineString');
    if (lineEl != null) {
      final List<List<double>> c = _parseKmlCoordsText(
        lineEl.getElement('coordinates')?.innerText ?? '',
      );
      if (c.length >= 2) {
        return (
          type: 'LineString',
          geoJson: <String, dynamic>{'type': 'LineString', 'coordinates': c},
        );
      }
    }
    final XmlElement? polyEl = parent.getElement('Polygon');
    if (polyEl != null) {
      final List<List<List<double>>>? rings = _parseKmlPolygonRings(polyEl);
      if (rings != null) {
        return (
          type: 'Polygon',
          geoJson: <String, dynamic>{'type': 'Polygon', 'coordinates': rings},
        );
      }
    }
    return null;
  }

  static List<List<List<double>>>? _parseKmlPolygonRings(XmlElement polyEl) {
    final String outerText = polyEl
            .getElement('outerBoundaryIs')
            ?.getElement('LinearRing')
            ?.getElement('coordinates')
            ?.innerText ??
        '';
    final List<List<double>> outer = _parseKmlCoordsText(outerText);
    if (outer.length < 3) return null;
    final List<List<List<double>>> rings = <List<List<double>>>[outer];
    for (final XmlElement innerEl in polyEl.findElements('innerBoundaryIs')) {
      final String innerText = innerEl
              .getElement('LinearRing')
              ?.getElement('coordinates')
              ?.innerText ??
          '';
      final List<List<double>> hole = _parseKmlCoordsText(innerText);
      if (hole.length >= 3) rings.add(hole);
    }
    return rings;
  }

  static List<List<double>> _parseKmlCoordsText(String text) {
    final List<List<double>> out = <List<double>>[];
    for (final String token in text.trim().split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      final List<String> parts = token.split(',');
      if (parts.length < 2) continue;
      final double? lon = double.tryParse(parts[0]);
      final double? lat = double.tryParse(parts[1]);
      if (lon != null && lat != null) {
        out.add(<double>[lon, lat]);
      }
    }
    return out;
  }

  static List<_RawImportedRecord> _parseGpxXml(String xmlStr) {
    final XmlDocument doc = XmlDocument.parse(xmlStr);
    final List<_RawImportedRecord> records = <_RawImportedRecord>[];

    int wptIdx = 0;
    for (final XmlElement wpt in doc.findAllElements('wpt')) {
      wptIdx++;
      final double? lat = double.tryParse(wpt.getAttribute('lat') ?? '');
      final double? lon = double.tryParse(wpt.getAttribute('lon') ?? '');
      if (lat == null || lon == null) continue;
      final String name =
          wpt.getElement('name')?.innerText.trim() ?? 'Waypoint $wptIdx';
      records.add(
        _RawImportedRecord(
          name: name,
          geometryType: 'Point',
          geometryJsonMap: <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[lon, lat],
          },
          attributes: <String, dynamic>{
            if (wpt.getElement('desc') != null)
              'desc': wpt.getElement('desc')!.innerText,
          },
        ),
      );
    }

    int trkIdx = 0;
    for (final XmlElement trk in doc.findAllElements('trk')) {
      trkIdx++;
      final String name =
          trk.getElement('name')?.innerText.trim() ?? 'Track $trkIdx';
      final String trkType =
          trk.getElement('type')?.innerText.trim().toLowerCase() ?? '';
      final List<List<List<double>>> segs = <List<List<double>>>[];
      for (final XmlElement seg in trk.findElements('trkseg')) {
        final List<List<double>> pts = <List<double>>[];
        for (final XmlElement pt in seg.findElements('trkpt')) {
          final double? lat = double.tryParse(pt.getAttribute('lat') ?? '');
          final double? lon = double.tryParse(pt.getAttribute('lon') ?? '');
          if (lat != null && lon != null) pts.add(<double>[lon, lat]);
        }
        if (pts.length >= 2) segs.add(pts);
      }
      if (segs.isEmpty) continue;

      if (trkType == 'polygon' && segs.first.length >= 4) {
        records.add(
          _RawImportedRecord(
            name: name,
            geometryType: 'Polygon',
            geometryJsonMap: <String, dynamic>{
              'type': 'Polygon',
              'coordinates': segs,
            },
            attributes: const <String, dynamic>{},
          ),
        );
      } else if (segs.length == 1) {
        records.add(
          _RawImportedRecord(
            name: name,
            geometryType: 'LineString',
            geometryJsonMap: <String, dynamic>{
              'type': 'LineString',
              'coordinates': segs.first,
            },
            attributes: const <String, dynamic>{},
          ),
        );
      } else {
        records.add(
          _RawImportedRecord(
            name: name,
            geometryType: 'MultiLineString',
            geometryJsonMap: <String, dynamic>{
              'type': 'MultiLineString',
              'coordinates': segs,
            },
            attributes: const <String, dynamic>{},
          ),
        );
      }
    }
    return records;
  }

  static List<_RawImportedRecord> _parseCsvText(String csvText) {
    final List<List<dynamic>> rows = const CsvToListConverter(
      shouldParseNumbers: false,
    ).convert(csvText);
    if (rows.length < 2) return <_RawImportedRecord>[];

    final List<String> headers =
        rows.first.map((h) => h.toString().trim()).toList();
    final List<String> lowerHeaders =
        headers.map((h) => h.toLowerCase()).toList();

    final int wktCol = lowerHeaders.indexOf('wkt');
    final int latCol = _findFirstColumn(
      lowerHeaders,
      <String>['latitude', 'lat', 'y', 'northing'],
    );
    final int lonCol = _findFirstColumn(
      lowerHeaders,
      <String>['longitude', 'lon', 'lng', 'x', 'easting'],
    );
    final int nameCol = _findFirstColumn(
      lowerHeaders,
      <String>['name', 'nama', 'title', 'label'],
    );

    final List<_RawImportedRecord> out = <_RawImportedRecord>[];
    for (int r = 1; r < rows.length; r++) {
      final List<dynamic> row = rows[r];
      if (row.isEmpty) continue;

      final Map<String, dynamic> attrs = <String, dynamic>{};
      for (int c = 0; c < headers.length && c < row.length; c++) {
        if (c == wktCol || c == latCol || c == lonCol) continue;
        attrs[headers[c]] = row[c].toString();
      }

      final String name = (nameCol >= 0 && nameCol < row.length)
          ? row[nameCol].toString().trim()
          : 'CSV $r';

      if (wktCol >= 0 && wktCol < row.length) {
        final String wktVal = row[wktCol].toString().trim();
        final ({String type, Map<String, dynamic> geoJson})? parsedWkt =
            _parseWkt(wktVal);
        if (parsedWkt != null) {
          out.add(
            _RawImportedRecord(
              name: name.isEmpty ? 'CSV $r' : name,
              geometryType: parsedWkt.type,
              geometryJsonMap: parsedWkt.geoJson,
              attributes: attrs,
            ),
          );
          continue;
        }
      }

      if (latCol >= 0 &&
          lonCol >= 0 &&
          latCol < row.length &&
          lonCol < row.length) {
        final double? lat = double.tryParse(row[latCol].toString().trim());
        final double? lon = double.tryParse(row[lonCol].toString().trim());
        if (lat != null && lon != null) {
          out.add(
            _RawImportedRecord(
              name: name.isEmpty ? 'CSV $r' : name,
              geometryType: 'Point',
              geometryJsonMap: <String, dynamic>{
                'type': 'Point',
                'coordinates': <double>[lon, lat],
              },
              attributes: attrs,
            ),
          );
        }
      }
    }
    return out;
  }

  static int _findFirstColumn(List<String> lowerHeaders, List<String> aliases) {
    for (final String alias in aliases) {
      final int idx = lowerHeaders.indexOf(alias);
      if (idx >= 0) return idx;
    }
    return -1;
  }

  static ({String type, Map<String, dynamic> geoJson})? _parseWkt(String wkt) {
    final String clean = wkt.trim();
    if (clean.isEmpty) return null;
    final int open = clean.indexOf('(');
    final int close = clean.lastIndexOf(')');
    if (open <= 0 || close <= open) return null;

    final String prefix = clean.substring(0, open).trim().toUpperCase();
    final String body = clean.substring(open + 1, close).trim();

    if (prefix == 'POINT') {
      final List<double>? pt = _parseWktCoord(body);
      if (pt == null) return null;
      return (
        type: 'Point',
        geoJson: <String, dynamic>{'type': 'Point', 'coordinates': pt},
      );
    }
    if (prefix == 'MULTIPOINT') {
      final List<List<double>> pts = body
          .replaceAll('(', '')
          .replaceAll(')', '')
          .split(',')
          .map(_parseWktCoord)
          .whereType<List<double>>()
          .toList();
      if (pts.isEmpty) return null;
      return (
        type: 'MultiPoint',
        geoJson: <String, dynamic>{'type': 'MultiPoint', 'coordinates': pts},
      );
    }
    if (prefix == 'LINESTRING') {
      final List<List<double>> pts =
          body.split(',').map(_parseWktCoord).whereType<List<double>>().toList();
      if (pts.length < 2) return null;
      return (
        type: 'LineString',
        geoJson: <String, dynamic>{'type': 'LineString', 'coordinates': pts},
      );
    }
    if (prefix == 'MULTILINESTRING') {
      final List<List<List<double>>> parts = _splitParenGroups(body)
          .map((g) =>
              g.split(',').map(_parseWktCoord).whereType<List<double>>().toList())
          .where((l) => l.length >= 2)
          .toList();
      if (parts.isEmpty) return null;
      return (
        type: 'MultiLineString',
        geoJson: <String, dynamic>{
          'type': 'MultiLineString',
          'coordinates': parts,
        },
      );
    }
    if (prefix == 'POLYGON') {
      final List<List<List<double>>> rings = _splitParenGroups(body)
          .map((g) =>
              g.split(',').map(_parseWktCoord).whereType<List<double>>().toList())
          .where((l) => l.length >= 4)
          .toList();
      if (rings.isEmpty) return null;
      return (
        type: 'Polygon',
        geoJson: <String, dynamic>{'type': 'Polygon', 'coordinates': rings},
      );
    }
    if (prefix == 'MULTIPOLYGON') {
      final List<List<List<List<double>>>> polys = _splitNestedParenGroups(body)
          .map((polyStr) => _splitParenGroups(polyStr)
              .map((g) => g
                  .split(',')
                  .map(_parseWktCoord)
                  .whereType<List<double>>()
                  .toList())
              .where((r) => r.length >= 4)
              .toList())
          .where((p) => p.isNotEmpty)
          .toList();
      if (polys.isEmpty) return null;
      return (
        type: 'MultiPolygon',
        geoJson: <String, dynamic>{
          'type': 'MultiPolygon',
          'coordinates': polys,
        },
      );
    }
    return null;
  }

  static List<double>? _parseWktCoord(String token) {
    final List<String> parts = token.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return null;
    final double? x = double.tryParse(parts[0]);
    final double? y = double.tryParse(parts[1]);
    if (x == null || y == null) return null;
    return <double>[x, y];
  }

  static List<String> _splitParenGroups(String text) {
    final List<String> groups = <String>[];
    int depth = 0;
    int start = -1;
    for (int i = 0; i < text.length; i++) {
      if (text[i] == '(') {
        if (depth == 0) start = i + 1;
        depth++;
      } else if (text[i] == ')') {
        depth--;
        if (depth == 0 && start >= 0) {
          groups.add(text.substring(start, i));
          start = -1;
        }
      }
    }
    return groups;
  }

  static List<String> _splitNestedParenGroups(String text) {
    return _splitParenGroups(text);
  }

  static Future<({List<_RawImportedRecord> records, String? detectedCrs})>
      _readGeoPackageRaw(String path) async {
    final Database gpkg = await openDatabase(
      path,
      readOnly: true,
      singleInstance: false,
    );
    try {
      final List<Map<String, Object?>> metaRows = await gpkg.rawQuery(
        "SELECT table_name, srs_id FROM gpkg_contents WHERE data_type = 'features' LIMIT 1",
      );
      if (metaRows.isEmpty) {
        return (records: <_RawImportedRecord>[], detectedCrs: null);
      }
      final String tableName = metaRows.first['table_name'] as String;
      final int? srsId = (metaRows.first['srs_id'] as num?)?.toInt();

      final List<Map<String, Object?>> geomMeta = await gpkg.rawQuery(
        'SELECT column_name FROM gpkg_geometry_columns WHERE table_name = ? LIMIT 1',
        <Object?>[tableName],
      );
      final String geomCol = geomMeta.isNotEmpty
          ? (geomMeta.first['column_name'] as String)
          : 'geom';

      final List<Map<String, Object?>> rows = await gpkg.query(tableName);
      final List<_RawImportedRecord> records = <_RawImportedRecord>[];

      for (int i = 0; i < rows.length; i++) {
        final Map<String, Object?> row = rows[i];
        final Object? blob = row[geomCol];
        if (blob is! Uint8List) continue;
        final ({String type, Map<String, dynamic> geoJson})? parsed =
            _decodeGpkgBlob(blob);
        if (parsed == null) continue;

        final Map<String, dynamic> attrs = <String, dynamic>{};
        for (final entry in row.entries) {
          if (entry.key == geomCol) continue;
          attrs[entry.key] = entry.value;
        }
        records.add(
          _RawImportedRecord(
            name: attrs['name']?.toString() ?? 'GPKG ${i + 1}',
            geometryType: parsed.type,
            geometryJsonMap: parsed.geoJson,
            attributes: attrs,
          ),
        );
      }

      return (
        records: records,
        detectedCrs: srsId != null && srsId > 0 ? 'EPSG:$srsId' : null,
      );
    } finally {
      await gpkg.close();
    }
  }

  static ({String type, Map<String, dynamic> geoJson})? _decodeGpkgBlob(
    Uint8List blob,
  ) {
    if (blob.length < 8 || blob[0] != 0x47 || blob[1] != 0x50) return null;
    final int flags = blob[3];
    final int envIndicator = (flags >> 1) & 0x07;
    final int envSize = switch (envIndicator) {
      0 => 0,
      1 => 32,
      2 || 3 => 48,
      4 => 64,
      _ => 0,
    };
    final int wkbOffset = 8 + envSize;
    if (wkbOffset >= blob.length) return null;
    return _decodeWkb(blob.sublist(wkbOffset));
  }

  static ({String type, Map<String, dynamic> geoJson})? _decodeWkb(
    Uint8List wkb,
  ) {
    if (wkb.length < 5) return null;
    final ByteData bd = ByteData.sublistView(wkb);
    final ({({String type, Map<String, dynamic> geoJson})? geom, int next})
        parsed = _readWkbAt(bd, 0);
    return parsed.geom;
  }

  static ({({String type, Map<String, dynamic> geoJson})? geom, int next})
      _readWkbAt(ByteData bd, int offset) {
    final Endian endian =
        bd.getUint8(offset) == 1 ? Endian.little : Endian.big;
    final int typeCode = bd.getUint32(offset + 1, endian) & 0xFF;
    int pos = offset + 5;

    if (typeCode == 1) {
      final double x = bd.getFloat64(pos, endian);
      final double y = bd.getFloat64(pos + 8, endian);
      return (
        geom: (
          type: 'Point',
          geoJson: <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[x, y],
          },
        ),
        next: pos + 16,
      );
    }
    if (typeCode == 2) {
      final int n = bd.getUint32(pos, endian);
      pos += 4;
      final List<List<double>> pts = <List<double>>[];
      for (int i = 0; i < n; i++) {
        pts.add(<double>[
          bd.getFloat64(pos, endian),
          bd.getFloat64(pos + 8, endian),
        ]);
        pos += 16;
      }
      return (
        geom: (
          type: 'LineString',
          geoJson: <String, dynamic>{'type': 'LineString', 'coordinates': pts},
        ),
        next: pos,
      );
    }
    if (typeCode == 3) {
      final int ringCount = bd.getUint32(pos, endian);
      pos += 4;
      final List<List<List<double>>> rings = <List<List<double>>>[];
      for (int r = 0; r < ringCount; r++) {
        final int n = bd.getUint32(pos, endian);
        pos += 4;
        final List<List<double>> ring = <List<double>>[];
        for (int i = 0; i < n; i++) {
          ring.add(<double>[
            bd.getFloat64(pos, endian),
            bd.getFloat64(pos + 8, endian),
          ]);
          pos += 16;
        }
        rings.add(ring);
      }
      return (
        geom: (
          type: 'Polygon',
          geoJson: <String, dynamic>{'type': 'Polygon', 'coordinates': rings},
        ),
        next: pos,
      );
    }
    if (typeCode == 4 || typeCode == 5 || typeCode == 6) {
      final int partCount = bd.getUint32(pos, endian);
      pos += 4;
      final List<dynamic> parts = <dynamic>[];
      for (int i = 0; i < partCount; i++) {
        final ({({String type, Map<String, dynamic> geoJson})? geom, int next})
            sub = _readWkbAt(bd, pos);
        pos = sub.next;
        if (sub.geom != null) {
          parts.add(sub.geom!.geoJson['coordinates']);
        }
      }
      final String multiType = switch (typeCode) {
        4 => 'MultiPoint',
        5 => 'MultiLineString',
        _ => 'MultiPolygon',
      };
      return (
        geom: (
          type: multiType,
          geoJson: <String, dynamic>{'type': multiType, 'coordinates': parts},
        ),
        next: pos,
      );
    }
    return (geom: null, next: bd.lengthInBytes);
  }

  static Future<_RawImportedRecord?> _readGeoTiffMetadataFootprint(
    String tiffPath,
  ) async {
    final String tfwPath = p.setExtension(tiffPath, '.tfw');
    final File tfwFile = File(tfwPath);
    if (!await tfwFile.exists()) {
      throw const FormatException(
        'GeoTIFF saat ini membaca jejak batas (footprint) + metadata menggunakan file .tfw pendamping.',
      );
    }
    final List<String> lines = (await tfwFile.readAsString())
        .trim()
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.length < 6) return null;

    final double pixelX = double.parse(lines[0]);
    final double pixelY = double.parse(lines[3]);
    final double originX = double.parse(lines[4]);
    final double originY = double.parse(lines[5]);

    int width = 1024;
    int height = 1024;
    final Uint8List head = await File(tiffPath).readAsBytes();
    if (head.length >= 16) {
      final bool isLe = head[0] == 0x49 && head[1] == 0x49;
      final Endian endian = isLe ? Endian.little : Endian.big;
      final ByteData bd = ByteData.sublistView(head);
      final int ifdOffset = bd.getUint32(4, endian);
      if (ifdOffset + 2 < head.length) {
        final int count = bd.getUint16(ifdOffset, endian);
        for (int i = 0; i < count; i++) {
          final int entryOffset = ifdOffset + 2 + i * 12;
          if (entryOffset + 12 > head.length) break;
          final int tag = bd.getUint16(entryOffset, endian);
          final int fieldType = bd.getUint16(entryOffset + 2, endian);
          final int val = fieldType == 3
              ? bd.getUint16(entryOffset + 8, endian)
              : bd.getUint32(entryOffset + 8, endian);
          if (tag == 256 && val > 0) width = val;
          if (tag == 257 && val > 0) height = val;
        }
      }
    }

    final double maxX = originX + (width * pixelX);
    final double minY = originY + (height * pixelY);
    return _RawImportedRecord(
      name: '${p.basenameWithoutExtension(tiffPath)} (Jejak Raster)',
      geometryType: 'Polygon',
      geometryJsonMap: <String, dynamic>{
        'type': 'Polygon',
        'coordinates': <List<List<double>>>[
          <List<double>>[
            <double>[originX, originY],
            <double>[maxX, originY],
            <double>[maxX, minY],
            <double>[originX, minY],
            <double>[originX, originY],
          ],
        ],
      },
      attributes: <String, dynamic>{
        'sumber_raster': p.basename(tiffPath),
        'lebar_px': width,
        'tinggi_px': height,
        'catatan': 'Jejak batas & metadata GeoTIFF (tanpa dekode piksel penuh).',
      },
    );
  }

  static String _geoJsonToWkt(Map<String, dynamic> geoJson) {
    final String type = geoJson['type'] as String? ?? 'Point';
    final dynamic coords = geoJson['coordinates'];

    String fmtPt(List<dynamic> pt) =>
        '${(pt[0] as num).toDouble()} ${(pt[1] as num).toDouble()}';

    String fmtLine(List<dynamic> pts) => pts.map((p) => fmtPt(p as List)).join(', ');

    String fmtPoly(List<dynamic> rings) =>
        '(${rings.map((r) => '(${fmtLine(r as List)})').join(', ')})';

    switch (type) {
      case 'Point':
        return 'POINT (${fmtPt(coords as List)})';
      case 'MultiPoint':
        final String pts =
            (coords as List).map((p) => '(${fmtPt(p as List)})').join(', ');
        return 'MULTIPOINT ($pts)';
      case 'LineString':
        return 'LINESTRING (${fmtLine(coords as List)})';
      case 'MultiLineString':
        final String lines =
            (coords as List).map((l) => '(${fmtLine(l as List)})').join(', ');
        return 'MULTILINESTRING ($lines)';
      case 'Polygon':
        return 'POLYGON ${fmtPoly(coords as List)}';
      case 'MultiPolygon':
        final String polys =
            (coords as List).map((p) => fmtPoly(p as List)).join(', ');
        return 'MULTIPOLYGON ($polys)';
      default:
        return 'GEOMETRYCOLLECTION EMPTY';
    }
  }

  static void _writeKmlGeometry(
    XmlBuilder builder,
    Map<String, dynamic> geoJson,
  ) {
    final String type = geoJson['type'] as String? ?? 'Point';
    final dynamic coords = geoJson['coordinates'];

    void writePoint(List<dynamic> c) {
      builder.element('Point', nest: () {
        builder.element(
          'coordinates',
          nest: '${(c[0] as num).toDouble()},${(c[1] as num).toDouble()},0',
        );
      });
    }

    void writeLine(List<dynamic> pts) {
      final String joined = pts
          .map((p) => '${((p as List)[0] as num).toDouble()},${(p[1] as num).toDouble()},0')
          .join(' ');
      builder.element('LineString', nest: () {
        builder.element('coordinates', nest: joined);
      });
    }

    void writePolygon(List<dynamic> rings) {
      if (rings.isEmpty) return;
      builder.element('Polygon', nest: () {
        builder.element('outerBoundaryIs', nest: () {
          builder.element('LinearRing', nest: () {
            final String outer = (rings.first as List)
                .map((p) =>
                    '${((p as List)[0] as num).toDouble()},${(p[1] as num).toDouble()},0')
                .join(' ');
            builder.element('coordinates', nest: outer);
          });
        });
        for (int i = 1; i < rings.length; i++) {
          builder.element('innerBoundaryIs', nest: () {
            builder.element('LinearRing', nest: () {
              final String inner = (rings[i] as List)
                  .map((p) =>
                      '${((p as List)[0] as num).toDouble()},${(p[1] as num).toDouble()},0')
                  .join(' ');
              builder.element('coordinates', nest: inner);
            });
          });
        }
      });
    }

    switch (type) {
      case 'Point':
        writePoint(coords as List);
        break;
      case 'MultiPoint':
        builder.element('MultiGeometry', nest: () {
          for (final dynamic c in coords as List) {
            writePoint(c as List);
          }
        });
        break;
      case 'LineString':
        writeLine(coords as List);
        break;
      case 'MultiLineString':
        builder.element('MultiGeometry', nest: () {
          for (final dynamic line in coords as List) {
            writeLine(line as List);
          }
        });
        break;
      case 'Polygon':
        writePolygon(coords as List);
        break;
      case 'MultiPolygon':
        builder.element('MultiGeometry', nest: () {
          for (final dynamic poly in coords as List) {
            writePolygon(poly as List);
          }
        });
        break;
    }
  }

  static void _writeGpxFeature(
    XmlBuilder builder, {
    required String name,
    required Map<String, dynamic> attributes,
    required Map<String, dynamic> geoJson,
  }) {
    final String type = geoJson['type'] as String? ?? 'Point';
    final dynamic coords = geoJson['coordinates'];
    final String desc = attributes.isEmpty ? '' : jsonEncode(attributes);

    void writeWpt(List<dynamic> pt, String label) {
      builder.element(
        'wpt',
        attributes: <String, String>{
          'lat': (pt[1] as num).toDouble().toStringAsFixed(7),
          'lon': (pt[0] as num).toDouble().toStringAsFixed(7),
        },
        nest: () {
          builder.element('name', nest: label);
          if (desc.isNotEmpty) builder.element('desc', nest: desc);
        },
      );
    }

    void writeTrkSeg(List<dynamic> pts) {
      builder.element('trkseg', nest: () {
        for (final dynamic pt in pts) {
          final List<dynamic> c = pt as List<dynamic>;
          builder.element(
            'trkpt',
            attributes: <String, String>{
              'lat': (c[1] as num).toDouble().toStringAsFixed(7),
              'lon': (c[0] as num).toDouble().toStringAsFixed(7),
            },
          );
        }
      });
    }

    switch (type) {
      case 'Point':
        writeWpt(coords as List, name);
        break;
      case 'MultiPoint':
        final List<dynamic> pts = coords as List<dynamic>;
        for (int i = 0; i < pts.length; i++) {
          writeWpt(pts[i] as List, '$name (${i + 1})');
        }
        break;
      case 'LineString':
        builder.element('trk', nest: () {
          builder.element('name', nest: name);
          if (desc.isNotEmpty) builder.element('desc', nest: desc);
          writeTrkSeg(coords as List);
        });
        break;
      case 'MultiLineString':
        builder.element('trk', nest: () {
          builder.element('name', nest: name);
          if (desc.isNotEmpty) builder.element('desc', nest: desc);
          for (final dynamic line in coords as List) {
            writeTrkSeg(line as List);
          }
        });
        break;
      case 'Polygon':
        builder.element('trk', nest: () {
          builder.element('name', nest: name);
          builder.element('type', nest: 'polygon');
          if (desc.isNotEmpty) builder.element('desc', nest: desc);
          for (final dynamic ring in coords as List) {
            writeTrkSeg(ring as List);
          }
        });
        break;
      case 'MultiPolygon':
        builder.element('trk', nest: () {
          builder.element('name', nest: name);
          builder.element('type', nest: 'multipolygon');
          if (desc.isNotEmpty) builder.element('desc', nest: desc);
          for (final dynamic poly in coords as List) {
            for (final dynamic ring in poly as List) {
              writeTrkSeg(ring as List);
            }
          }
        });
        break;
    }
  }

  static Future<void> _writeGeoPackageFile({
    required String outPath,
    required String tableName,
    required int srsId,
    required List<Map<String, dynamic>> items,
  }) async {
    final String safeTable =
        tableName.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
    final File outFile = File(outPath);
    if (await outFile.exists()) await outFile.delete();

    final Database db = await openDatabase(outPath, singleInstance: false);
    try {
      await db.execute('''
        CREATE TABLE gpkg_spatial_ref_sys (
          srs_name TEXT NOT NULL,
          srs_id INTEGER NOT NULL PRIMARY KEY,
          organization TEXT NOT NULL,
          organization_coordsys_id INTEGER NOT NULL,
          definition TEXT NOT NULL,
          description TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE gpkg_contents (
          table_name TEXT NOT NULL PRIMARY KEY,
          data_type TEXT NOT NULL,
          identifier TEXT UNIQUE,
          description TEXT DEFAULT '',
          last_change DATETIME NOT NULL,
          min_x DOUBLE, min_y DOUBLE, max_x DOUBLE, max_y DOUBLE,
          srs_id INTEGER
        )
      ''');
      await db.execute('''
        CREATE TABLE gpkg_geometry_columns (
          table_name TEXT NOT NULL,
          column_name TEXT NOT NULL,
          geometry_type_name TEXT NOT NULL,
          srs_id INTEGER NOT NULL,
          z TINYINT NOT NULL,
          m TINYINT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE $safeTable (
          fid INTEGER PRIMARY KEY AUTOINCREMENT,
          geom BLOB,
          feature_id TEXT,
          name TEXT,
          attributes_json TEXT
        )
      ''');

      await db.insert('gpkg_spatial_ref_sys', <String, Object?>{
        'srs_name': 'EPSG:$srsId',
        'srs_id': srsId,
        'organization': 'EPSG',
        'organization_coordsys_id': srsId,
        'definition': 'undefined',
      });
      await db.insert('gpkg_contents', <String, Object?>{
        'table_name': safeTable,
        'data_type': 'features',
        'identifier': safeTable,
        'last_change': DateTime.now().toUtc().toIso8601String(),
        'srs_id': srsId,
      });
      await db.insert('gpkg_geometry_columns', <String, Object?>{
        'table_name': safeTable,
        'column_name': 'geom',
        'geometry_type_name': 'GEOMETRY',
        'srs_id': srsId,
        'z': 0,
        'm': 0,
      });

      await db.transaction((txn) async {
        final Batch batch = txn.batch();
        for (final item in items) {
          final Uint8List blob = _encodeGpkgBlob(
            srsId,
            item['geometry'] as Map<String, dynamic>,
          );
          batch.insert(safeTable, <String, Object?>{
            'geom': blob,
            'feature_id': item['id'],
            'name': item['name'],
            'attributes_json': jsonEncode(item['attributes']),
          });
        }
        await batch.commit(noResult: true);
      });
    } finally {
      await db.close();
    }
  }

  static Uint8List _encodeGpkgBlob(int srsId, Map<String, dynamic> geoJson) {
    final Uint8List wkb = _encodeWkb(geoJson);
    final ByteData gpHeader = ByteData(8)
      ..setUint8(0, 0x47)
      ..setUint8(1, 0x50)
      ..setUint8(2, 0)
      ..setUint8(3, 0x01)
      ..setInt32(4, srsId, Endian.little);
    return Uint8List.fromList(<int>[...gpHeader.buffer.asUint8List(), ...wkb]);
  }

  static Uint8List _encodeWkb(Map<String, dynamic> geoJson) {
    final BytesBuilder out = BytesBuilder();
    final String type = geoJson['type'] as String? ?? 'Point';
    final dynamic coords = geoJson['coordinates'];

    void writeHeader(int code) {
      out.addByte(1);
      final ByteData bd = ByteData(4)..setUint32(0, code, Endian.little);
      out.add(bd.buffer.asUint8List());
    }

    void writeU32(int v) {
      final ByteData bd = ByteData(4)..setUint32(0, v, Endian.little);
      out.add(bd.buffer.asUint8List());
    }

    void writePt(List<dynamic> pt) {
      final ByteData bd = ByteData(16)
        ..setFloat64(0, (pt[0] as num).toDouble(), Endian.little)
        ..setFloat64(8, (pt[1] as num).toDouble(), Endian.little);
      out.add(bd.buffer.asUint8List());
    }

    switch (type) {
      case 'Point':
        writeHeader(1);
        writePt(coords as List);
        break;
      case 'LineString':
        final List<dynamic> pts = coords as List;
        writeHeader(2);
        writeU32(pts.length);
        for (final dynamic pt in pts) {
          writePt(pt as List);
        }
        break;
      case 'Polygon':
        final List<dynamic> rings = coords as List;
        writeHeader(3);
        writeU32(rings.length);
        for (final dynamic ring in rings) {
          final List<dynamic> pts = ring as List;
          writeU32(pts.length);
          for (final dynamic pt in pts) {
            writePt(pt as List);
          }
        }
        break;
      case 'MultiPoint':
        final List<dynamic> pts = coords as List;
        writeHeader(4);
        writeU32(pts.length);
        for (final dynamic pt in pts) {
          out.add(_encodeWkb(<String, dynamic>{'type': 'Point', 'coordinates': pt}));
        }
        break;
      case 'MultiLineString':
        final List<dynamic> lines = coords as List;
        writeHeader(5);
        writeU32(lines.length);
        for (final dynamic line in lines) {
          out.add(_encodeWkb(<String, dynamic>{'type': 'LineString', 'coordinates': line}));
        }
        break;
      case 'MultiPolygon':
        final List<dynamic> polys = coords as List;
        writeHeader(6);
        writeU32(polys.length);
        for (final dynamic poly in polys) {
          out.add(_encodeWkb(<String, dynamic>{'type': 'Polygon', 'coordinates': poly}));
        }
        break;
    }
    return out.takeBytes();
  }

  static ({double lat, double lon}) _representativeLatLon(
    Map<String, dynamic> geoJson,
  ) {
    final List<List<double>> pts = <List<double>>[];
    _collectFlatLonLat(geoJson['coordinates'], pts);
    if (pts.isEmpty) return (lat: 0, lon: 0);
    final latLngs = pts.map((p) => GeoMath.toLatLng(p[1], p[0])).toList();
    final center = GeoMath.centroid(latLngs);
    return (lat: center.latitude, lon: center.longitude);
  }

  static int _epsgNumber(String code) {
    final RegExpMatch? m = RegExp(r'(\d+)$').firstMatch(code);
    return m != null ? int.parse(m.group(1)!) : 4326;
  }

  static String _normalizeLayerType(String geomType) {
    if (geomType.contains('Point')) return 'Point';
    if (geomType.contains('Line')) return 'LineString';
    return 'Polygon';
  }
}
