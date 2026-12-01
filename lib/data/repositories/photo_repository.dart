import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/photo_model.dart';

class PhotoRepository {
  PhotoRepository._();

  static final PhotoRepository instance = PhotoRepository._();

  Future<List<PhotoModel>> listPhotos(
    String projectId, {
    String? featureId,
    String? createdBy,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<String> where = <String>['project_id = ?'];
    final List<Object?> args = <Object?>[projectId];
    if (featureId != null) {
      where.add('feature_id = ?');
      args.add(featureId);
    }
    if (createdBy != null && createdBy.isNotEmpty) {
      where.add('created_by = ?');
      args.add(createdBy);
    }

    final List<Map<String, Object?>> rows = await db.query(
      'photos',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
    return rows.map(PhotoModel.fromMap).toList();
  }

  Future<String> findCreatorName(String projectId, String userId) async {
    if (userId == 'individual-local-user') return 'Pengguna Lokal';

    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> memberRows = await db.query(
      'project_members',
      columns: <String>['full_name'],
      where: 'project_id = ? AND user_id = ?',
      whereArgs: <Object?>[projectId, userId],
      limit: 1,
    );
    if (memberRows.isNotEmpty) {
      return memberRows.first['full_name'] as String;
    }

    final List<Map<String, Object?>> userRows = await db.query(
      'users',
      columns: <String>['full_name'],
      where: 'id = ?',
      whereArgs: <Object?>[userId],
      limit: 1,
    );
    return userRows.isEmpty
        ? 'Tidak diketahui'
        : userRows.first['full_name'] as String;
  }

  Future<PhotoModel> addPhoto({
    required String projectId,
    String? featureId,
    required String localPath,
    double? latitude,
    double? longitude,
    double? accuracyMeters,
    double? altitudeMeters,
    String caption = '',
    required String userId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final PhotoModel photo = PhotoModel(
      id: 'pho_${DateTime.now().microsecondsSinceEpoch}',
      projectId: projectId,
      featureId: featureId,
      localPath: localPath,
      latitude: latitude,
      longitude: longitude,
      accuracyMeters: accuracyMeters,
      altitudeMeters: altitudeMeters,
      caption: caption.trim(),
      createdBy: userId,
      createdAt: nowUtc,
    );
    await db.insert('photos', photo.toMap());
    return photo;
  }
}
