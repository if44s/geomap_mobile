import 'dart:convert';

import 'package:latlong2/latlong.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/utils/spatial_operations.dart';
import '../db/app_database.dart';
import '../models/feature_model.dart';

class FeatureRepository {
  FeatureRepository._();

  static final FeatureRepository instance = FeatureRepository._();

  Future<List<FeatureModel>> listActiveFeatures(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'features',
      where: 'project_id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[projectId],
      orderBy: 'updated_at ASC',
    );
    return rows.map(FeatureModel.fromMap).toList();
  }

  Future<FeatureModel> createFeature({
    required String projectId,
    required String layerId,
    String? folderId,
    required String name,
    required String geometryType,
    required String geometryJson,
    Map<String, dynamic> attributes = const <String, dynamic>{},
    required String userId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    final FeatureModel feature = FeatureModel(
      id: 'ftr_${DateTime.now().microsecondsSinceEpoch}',
      projectId: projectId,
      layerId: layerId,
      folderId: folderId,
      name: name.trim(),
      geometryType: geometryType,
      geometryJson: geometryJson,
      attributesJson: jsonEncode(attributes),
      syncStatus: 'pending_sync',
      version: 1,
      createdBy: userId,
      updatedBy: userId,
      createdAt: nowUtc,
      updatedAt: nowUtc,
    );
    await db.insert('features', feature.toMap());
    return feature;
  }

  Future<void> updateFeature({
    required String featureId,
    required String name,
    required String geometryJson,
    required String attributesJson,
    required String? folderId,
    required String userId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    await db.rawUpdate(
      '''
      UPDATE features
      SET name = ?, folder_id = ?, geometry_json = ?, attributes_json = ?,
          updated_by = ?, updated_at = ?, sync_status = 'pending_sync', version = version + 1
      WHERE id = ?
      ''',
      <Object?>[
        name.trim(),
        folderId,
        geometryJson,
        attributesJson,
        userId,
        nowUtc,
        featureId,
      ],
    );
  }

  Future<void> softDeleteFeature({
    required String featureId,
    required String userId,
    required String reason,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final List<Map<String, Object?>> rows = await db.query(
      'features',
      columns: <String>['version'],
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[featureId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Fitur aktif tidak ditemukan.');
    final int version = (rows.first['version'] as num?)?.toInt() ?? 1;
    final int changed = await db.update(
      'features',
      <String, Object?>{
        'deleted_at': nowUtc,
        'deleted_by': userId,
        'delete_reason': reason,
        'updated_by': userId,
        'updated_at': nowUtc,
        'version': version + 1,
        'sync_status': 'pending_sync',
      },
      where: 'id = ?',
      whereArgs: <Object?>[featureId],
    );
    if (changed != 1) {
      throw StateError('Fitur gagal dipindahkan ke Recycle Bin.');
    }
  }

  Future<void> splitPolygonInTransaction({
    required FeatureModel sourcePolygon,
    required List<LatLng> cutLine,
    required String userId,
  }) async {
    final Map<String, dynamic> geo =
        jsonDecode(sourcePolygon.geometryJson) as Map<String, dynamic>;
    if (geo['type'] != 'Polygon') return;
    final List<LatLng> ring =
        ((geo['coordinates'] as List<dynamic>).first as List<dynamic>)
            .map((c) => LatLng(
                ((c as List)[1] as num).toDouble(), (c[0] as num).toDouble()))
            .toList();

    final List<List<LatLng>> parts =
        SpatialOperations.splitPolygonByLine(ring, cutLine);
    if (parts.length < 2) return;

    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      await txn.update(
        'features',
        <String, Object?>{
          'deleted_at': nowUtc,
          'deleted_by': userId,
          'delete_reason': 'Dipisah menjadi 2 poligon',
          'updated_by': userId,
          'updated_at': nowUtc,
          'version': sourcePolygon.version + 1,
          'sync_status': 'pending_sync',
        },
        where: 'id = ?',
        whereArgs: <Object?>[sourcePolygon.id],
      );

      for (int i = 0; i < parts.length; i++) {
        await txn.insert('features', <String, Object?>{
          'id': 'ftr_${DateTime.now().microsecondsSinceEpoch}_split_$i',
          'project_id': sourcePolygon.projectId,
          'layer_id': sourcePolygon.layerId,
          'folder_id': sourcePolygon.folderId,
          'name': '${sourcePolygon.name} (${i + 1})',
          'geometry_type': 'Polygon',
          'geometry_json': jsonEncode(<String, dynamic>{
            'type': 'Polygon',
            'coordinates': <List<List<double>>>[
              parts[i].map((p) => <double>[p.longitude, p.latitude]).toList(),
            ],
          }),
          'attributes_json': sourcePolygon.attributesJson,
          'sync_status': 'pending_sync',
          'version': 1,
          'created_by': userId,
          'updated_by': userId,
          'deleted_at': null,
          'created_at': nowUtc,
          'updated_at': nowUtc,
        });
      }
    });
  }
}
