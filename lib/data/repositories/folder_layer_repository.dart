import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/folder_model.dart';
import '../models/layer_model.dart';

class FolderLayerRepository {
  FolderLayerRepository._();

  static final FolderLayerRepository instance = FolderLayerRepository._();

  Future<List<FolderModel>> listActiveFolders(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'folders',
      where: 'project_id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[projectId],
      orderBy: 'name ASC',
    );
    return rows.map(FolderModel.fromMap).toList();
  }

  Future<List<LayerModel>> listActiveLayers(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'layers',
      where: 'project_id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[projectId],
      orderBy: 'sort_order ASC, name ASC',
    );
    return rows.map(LayerModel.fromMap).toList();
  }

  Future<FolderModel> createFolder({
    required String projectId,
    String? parentId,
    required String name,
    required String userId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final FolderModel folder = FolderModel(
      id: 'fld_${DateTime.now().microsecondsSinceEpoch}',
      projectId: projectId,
      parentId: parentId,
      name: name.trim(),
      createdBy: userId,
      createdAt: nowUtc,
      updatedAt: nowUtc,
    );
    await db.insert('folders', folder.toMap());
    return folder;
  }

  Future<LayerModel> createLayer({
    required String projectId,
    String? folderId,
    required String name,
    required String geometryType,
    String colorHex = '#2E7D32',
    required String userId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final List<Map<String, Object?>> maxRows = await db.rawQuery(
      'SELECT COALESCE(MAX(sort_order), -1) + 1 AS next_order FROM layers WHERE project_id = ? AND deleted_at IS NULL',
      <Object?>[projectId],
    );
    final int nextOrder = (maxRows.first['next_order'] as num?)?.toInt() ?? 0;

    final LayerModel layer = LayerModel(
      id: 'lyr_${DateTime.now().microsecondsSinceEpoch}',
      projectId: projectId,
      folderId: folderId,
      name: name.trim(),
      geometryType: geometryType,
      colorHex: colorHex,
      opacity: 0.85,
      isVisible: true,
      sortOrder: nextOrder,
      createdBy: userId,
      createdAt: nowUtc,
      updatedAt: nowUtc,
    );
    await db.insert('layers', layer.toMap());
    return layer;
  }

  Future<void> updateLayerStyle({
    required String layerId,
    String? colorHex,
    double? opacity,
    bool? isVisible,
  }) async {
    final Database db = await AppDatabase.instance.database;
    await db.update(
      'layers',
      <String, Object?>{
        if (colorHex != null) 'color_hex': colorHex,
        if (opacity != null) 'opacity': opacity,
        if (isVisible != null) 'is_visible': isVisible ? 1 : 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'sync_status': 'pending_sync',
      },
      where: 'id = ?',
      whereArgs: <Object?>[layerId],
    );
  }

  /// Menomori ulang sort_order 0..n-1 secara berurutan sebelum menukar dua layer.
  Future<void> swapLayerSortOrders({
    required String projectId,
    required String layerIdA,
    required String layerIdB,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      final List<Map<String, Object?>> rows = await txn.query(
        'layers',
        columns: <String>['id'],
        where: 'project_id = ? AND deleted_at IS NULL',
        whereArgs: <Object?>[projectId],
        orderBy: 'sort_order ASC, name ASC',
      );
      final List<String> ids = rows.map((r) => r['id'] as String).toList();
      final int idxA = ids.indexOf(layerIdA);
      final int idxB = ids.indexOf(layerIdB);
      if (idxA >= 0 && idxB >= 0) {
        final String tmp = ids[idxA];
        ids[idxA] = ids[idxB];
        ids[idxB] = tmp;
      }

      final Batch batch = txn.batch();
      for (int i = 0; i < ids.length; i++) {
        batch.update(
          'layers',
          <String, Object?>{
            'sort_order': i,
            'updated_at': nowUtc,
            'sync_status': 'pending_sync',
          },
          where: 'id = ?',
          whereArgs: <Object?>[ids[i]],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> moveFolder({
    required String folderId,
    required String? newParentId,
    required String projectId,
  }) async {
    if (folderId == newParentId) return;
    final List<FolderModel> all = await listActiveFolders(projectId);
    String? cursor = newParentId;
    while (cursor != null) {
      if (cursor == folderId) {
        throw StateError('Tidak dapat memindahkan folder ke dalam subfolder-nya sendiri.');
      }
      cursor = all.where((f) => f.id == cursor).firstOrNull?.parentId;
    }

    final Database db = await AppDatabase.instance.database;
    await db.update(
      'folders',
      <String, Object?>{
        'parent_id': newParentId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'sync_status': 'pending_sync',
      },
      where: 'id = ?',
      whereArgs: <Object?>[folderId],
    );
  }

  Future<void> duplicateFolderTree({
    required String sourceFolderId,
    required String projectId,
    required String userId,
  }) async {
    final List<FolderModel> folders = await listActiveFolders(projectId);
    final FolderModel? root =
        folders.where((f) => f.id == sourceFolderId).firstOrNull;
    if (root == null) return;

    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      Future<void> cloneBranch(FolderModel src, String? destParentId, String suffix) async {
        final String newId =
            'fld_${DateTime.now().microsecondsSinceEpoch}_${src.id.hashCode.abs()}';
        await txn.insert('folders', <String, Object?>{
          'id': newId,
          'project_id': projectId,
          'parent_id': destParentId,
          'name': '${src.name}$suffix',
          'created_by': userId,
          'created_at': nowUtc,
          'updated_at': nowUtc,
        });
        for (final FolderModel child
            in folders.where((f) => f.parentId == src.id)) {
          await cloneBranch(child, newId, '');
        }
      }

      await cloneBranch(root, root.parentId, ' (Salinan)');
    });
  }

  /// Soft delete folder secara rekursif ke semua subfolder, layer, dan fitur (query IN dipecah per 500 ID).
  Future<void> softDeleteFolderRecursive({
    required String folderId,
    required String projectId,
    required String userId,
    required String reason,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final List<FolderModel> activeFolders = await listActiveFolders(projectId);

    final Set<String> targetFolderIds = <String>{folderId};
    bool added = true;
    while (added) {
      added = false;
      for (final FolderModel f in activeFolders) {
        if (f.parentId != null &&
            targetFolderIds.contains(f.parentId) &&
            !targetFolderIds.contains(f.id)) {
          targetFolderIds.add(f.id);
          added = true;
        }
      }
    }

    await db.transaction((txn) async {
      final List<String> folderList = targetFolderIds.toList();
      for (int i = 0; i < folderList.length; i += 500) {
        final List<String> chunk =
            folderList.sublist(i, math.min(i + 500, folderList.length));
        final String ph = List.filled(chunk.length, '?').join(',');
        await txn.rawUpdate(
          "UPDATE folders SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_at = ?, sync_status = 'pending_sync' WHERE id IN ($ph) AND deleted_at IS NULL",
          <Object?>[nowUtc, userId, reason, nowUtc, ...chunk],
        );
        await txn.rawUpdate(
          "UPDATE layers SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_at = ?, sync_status = 'pending_sync' WHERE folder_id IN ($ph) AND deleted_at IS NULL",
          <Object?>[nowUtc, userId, reason, nowUtc, ...chunk],
        );
        await txn.rawUpdate(
          "UPDATE features SET deleted_at = ?, deleted_by = ?, delete_reason = ?, updated_by = ?, updated_at = ?, version = version + 1, sync_status = 'pending_sync' WHERE folder_id IN ($ph) AND deleted_at IS NULL",
          <Object?>[nowUtc, userId, reason, userId, nowUtc, ...chunk],
        );
      }

      await txn.insert('activity_logs', <String, Object?>{
        'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': projectId,
        'user_id': userId,
        'action_type': 'soft_delete_folder',
        'target_type': 'folder',
        'target_id': folderId,
        'description':
            'Hapus folder (${folderList.length} folder) ke Recycle Bin: $reason',
        'created_at': nowUtc,
      });
    });
  }

  Future<void> softDeleteLayer({
    required String layerId,
    required String projectId,
    required String userId,
    required String reason,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await txn.update(
        'layers',
        <String, Object?>{
          'deleted_at': nowUtc,
          'deleted_by': userId,
          'delete_reason': reason,
          'updated_at': nowUtc,
          'sync_status': 'pending_sync',
        },
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: <Object?>[layerId],
      );
      await txn.rawUpdate(
        '''
        UPDATE features
        SET deleted_at = ?, deleted_by = ?, delete_reason = ?,
            updated_by = ?, updated_at = ?, version = version + 1,
            sync_status = 'pending_sync'
        WHERE layer_id = ? AND deleted_at IS NULL
        ''',
        <Object?>[nowUtc, userId, reason, userId, nowUtc, layerId],
      );
    });
  }
}
