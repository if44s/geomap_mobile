import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';

class RecycleBinItem {
  const RecycleBinItem({
    required this.id,
    required this.kind,
    required this.name,
    required this.createdBy,
    required this.deletedBy,
    required this.deletedAt,
    required this.deleteReason,
    this.folderName,
    this.folderId,
    this.layerId,
  });

  final String id;
  final String kind; // 'folder' | 'layer' | 'feature'
  final String name;
  final String createdBy;
  final String deletedBy;
  final String deletedAt;
  final String deleteReason;
  final String? folderName;
  final String? folderId;
  final String? layerId;
}

class RecycleBinRepository {
  RecycleBinRepository._();

  static final RecycleBinRepository instance = RecycleBinRepository._();

  Future<List<RecycleBinItem>> listDeletedItems(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> folderRows = await db.query(
      'folders',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
    );
    final Map<String, String> folderNames = <String, String>{
      for (final r in folderRows) r['id'] as String: r['name'] as String,
    };

    final List<RecycleBinItem> out = <RecycleBinItem>[];

    for (final r in folderRows.where((f) => f['deleted_at'] != null)) {
      final String? parentId = r['parent_id'] as String?;
      out.add(
        RecycleBinItem(
          id: r['id'] as String,
          kind: 'folder',
          name: r['name'] as String,
          createdBy: (r['created_by'] as String?) ?? '-',
          deletedBy: (r['deleted_by'] as String?) ?? '-',
          deletedAt: r['deleted_at'] as String,
          deleteReason: (r['delete_reason'] as String?) ?? '-',
          folderName: parentId != null ? folderNames[parentId] : 'Root',
          folderId: parentId,
        ),
      );
    }

    final List<Map<String, Object?>> layerRows = await db.query(
      'layers',
      where: 'project_id = ? AND deleted_at IS NOT NULL',
      whereArgs: <Object?>[projectId],
    );
    for (final r in layerRows) {
      final String? fId = r['folder_id'] as String?;
      out.add(
        RecycleBinItem(
          id: r['id'] as String,
          kind: 'layer',
          name: r['name'] as String,
          createdBy: (r['created_by'] as String?) ?? '-',
          deletedBy: (r['deleted_by'] as String?) ?? '-',
          deletedAt: r['deleted_at'] as String,
          deleteReason: (r['delete_reason'] as String?) ?? '-',
          folderName: fId != null ? folderNames[fId] : 'Tanpa Folder',
          folderId: fId,
        ),
      );
    }

    final List<Map<String, Object?>> featureRows = await db.query(
      'features',
      where: 'project_id = ? AND deleted_at IS NOT NULL',
      whereArgs: <Object?>[projectId],
    );
    for (final r in featureRows) {
      final String? fId = r['folder_id'] as String?;
      out.add(
        RecycleBinItem(
          id: r['id'] as String,
          kind: 'feature',
          name: r['name'] as String,
          createdBy: (r['created_by'] as String?) ?? '-',
          deletedBy: (r['deleted_by'] as String?) ?? '-',
          deletedAt: r['deleted_at'] as String,
          deleteReason: (r['delete_reason'] as String?) ?? '-',
          folderName: fId != null ? folderNames[fId] : 'Tanpa Folder',
          folderId: fId,
          layerId: r['layer_id'] as String?,
        ),
      );
    }

    out.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return out;
  }

  /// Memulihkan item beserta rantai induk dalam satu transaksi;
  /// untuk folder hanya memulihkan anak dengan deleted_at yang sama.
  Future<void> restoreItem({
    required RecycleBinItem item,
    required String projectId,
    required String actorUserId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      Future<void> restoreFolderChain(String? fId) async {
        String? cur = fId;
        while (cur != null) {
          final rows = await txn.query(
            'folders',
            where: 'id = ?',
            whereArgs: <Object?>[cur],
            limit: 1,
          );
          if (rows.isEmpty) break;
          await txn.update(
            'folders',
            <String, Object?>{
              'deleted_at': null,
              'deleted_by': null,
              'delete_reason': null,
              'updated_at': nowUtc,
              'sync_status': 'pending_sync',
            },
            where: 'id = ?',
            whereArgs: <Object?>[cur],
          );
          cur = rows.first['parent_id'] as String?;
        }
      }

      if (item.kind == 'feature') {
        final List<Map<String, Object?>> featureRows = await txn.query(
          'features',
          columns: <String>['version'],
          where: 'id = ?',
          whereArgs: <Object?>[item.id],
          limit: 1,
        );
        final int version = featureRows.isEmpty
            ? 1
            : ((featureRows.first['version'] as num?)?.toInt() ?? 1);
        if (item.layerId != null) {
          final lRows = await txn.query(
            'layers',
            columns: <String>['folder_id'],
            where: 'id = ?',
            whereArgs: <Object?>[item.layerId],
            limit: 1,
          );
          await txn.update(
            'layers',
            <String, Object?>{
              'deleted_at': null,
              'deleted_by': null,
              'delete_reason': null,
              'updated_at': nowUtc,
              'sync_status': 'pending_sync',
            },
            where: 'id = ?',
            whereArgs: <Object?>[item.layerId],
          );
          if (lRows.isNotEmpty) {
            await restoreFolderChain(lRows.first['folder_id'] as String?);
          }
        }
        await restoreFolderChain(item.folderId);
        await txn.update(
          'features',
          <String, Object?>{
            'deleted_at': null,
            'deleted_by': null,
            'delete_reason': null,
            'restore_status': 'restored',
            'updated_at': nowUtc,
            'updated_by': actorUserId,
            'version': version + 1,
            'sync_status': 'pending_sync',
          },
          where: 'id = ?',
          whereArgs: <Object?>[item.id],
        );
      } else if (item.kind == 'layer') {
        await restoreFolderChain(item.folderId);
        await txn.update(
          'layers',
          <String, Object?>{
            'deleted_at': null,
            'deleted_by': null,
            'delete_reason': null,
            'updated_at': nowUtc,
            'sync_status': 'pending_sync',
          },
          where: 'id = ?',
          whereArgs: <Object?>[item.id],
        );
        await txn.rawUpdate(
          '''
          UPDATE features
          SET deleted_at = NULL, deleted_by = NULL, delete_reason = NULL,
              restore_status = 'restored', updated_at = ?, updated_by = ?,
              version = version + 1, sync_status = 'pending_sync'
          WHERE layer_id = ? AND deleted_at = ?
          ''',
          <Object?>[nowUtc, actorUserId, item.id, item.deletedAt],
        );
      } else {
        await restoreFolderChain(item.id);
        final allFolders = await txn.query(
          'folders',
          where: 'project_id = ? AND deleted_at = ?',
          whereArgs: <Object?>[projectId, item.deletedAt],
        );
        final Set<String> batchFolderIds = <String>{item.id};
        bool added = true;
        while (added) {
          added = false;
          for (final r in allFolders) {
            final String fid = r['id'] as String;
            final String? pid = r['parent_id'] as String?;
            if (pid != null &&
                batchFolderIds.contains(pid) &&
                !batchFolderIds.contains(fid)) {
              batchFolderIds.add(fid);
              added = true;
            }
          }
        }
        for (final String fid in batchFolderIds) {
          await txn.update(
            'folders',
            <String, Object?>{
              'deleted_at': null,
              'deleted_by': null,
              'delete_reason': null,
              'updated_at': nowUtc,
              'sync_status': 'pending_sync',
            },
            where: 'id = ? AND deleted_at = ?',
            whereArgs: <Object?>[fid, item.deletedAt],
          );
          await txn.update(
            'layers',
            <String, Object?>{
              'deleted_at': null,
              'deleted_by': null,
              'delete_reason': null,
              'updated_at': nowUtc,
              'sync_status': 'pending_sync',
            },
            where: 'folder_id = ? AND deleted_at = ?',
            whereArgs: <Object?>[fid, item.deletedAt],
          );
          await txn.rawUpdate(
            '''
            UPDATE features
            SET deleted_at = NULL, deleted_by = NULL, delete_reason = NULL,
                restore_status = 'restored', updated_at = ?, updated_by = ?,
                version = version + 1, sync_status = 'pending_sync'
            WHERE folder_id = ? AND deleted_at = ?
            ''',
            <Object?>[nowUtc, actorUserId, fid, item.deletedAt],
          );
        }
      }

      await txn.insert('activity_logs', <String, Object?>{
        'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': projectId,
        'user_id': actorUserId,
        'action_type': 'restore_recycle_bin',
        'target_type': item.kind,
        'target_id': item.id,
        'description': 'Memulihkan ${item.kind} "${item.name}" dari Recycle Bin.',
        'created_at': nowUtc,
      });
    });
  }

  Future<void> permanentDeleteAdminOnly({
    required RecycleBinItem item,
    required String projectId,
    required String adminUserId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      if (item.kind == 'feature') {
        await txn.delete('features', where: 'id = ?', whereArgs: <Object?>[item.id]);
      } else if (item.kind == 'layer') {
        await txn.delete('features', where: 'layer_id = ?', whereArgs: <Object?>[item.id]);
        await txn.delete('layers', where: 'id = ?', whereArgs: <Object?>[item.id]);
      } else {
        await txn.delete('features', where: 'folder_id = ?', whereArgs: <Object?>[item.id]);
        await txn.delete('layers', where: 'folder_id = ?', whereArgs: <Object?>[item.id]);
        await txn.delete('folders', where: 'id = ?', whereArgs: <Object?>[item.id]);
      }

      await txn.insert('activity_logs', <String, Object?>{
        'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': projectId,
        'user_id': adminUserId,
        'action_type': 'permanent_delete',
        'target_type': item.kind,
        'target_id': item.id,
        'description': 'Hapus permanen ${item.kind} "${item.name}" oleh admin.',
        'created_at': nowUtc,
      });
    });
  }
}
