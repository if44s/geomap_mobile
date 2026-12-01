import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/project_model.dart';

class ProjectRepository {
  ProjectRepository._();

  static final ProjectRepository instance = ProjectRepository._();

  Future<List<ProjectModel>> listProjects({String? ownerId}) async {
    final Database db = await AppDatabase.instance.database;
    final List<String> where = <String>[
      "mode != 'individual_local'",
      'deleted_at IS NULL',
    ];
    final List<Object?> whereArgs = <Object?>[];
    if (ownerId != null) {
      where.add('owner_id = ?');
      whereArgs.add(ownerId);
    }
    final List<Map<String, Object?>> rows = await db.query(
      'projects',
      where: where.join(' AND '),
      whereArgs: whereArgs,
      orderBy: 'updated_at DESC',
    );
    return rows.map(ProjectModel.fromMap).toList();
  }

  Future<List<ProjectModel>> listDeletedProjects({
    required String userId,
    required bool isAdmin,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'projects',
      where: isAdmin
          ? "deleted_at IS NOT NULL AND mode != 'individual_local'"
          : "deleted_at IS NOT NULL AND mode != 'individual_local' AND owner_id = ?",
      whereArgs: isAdmin ? null : <Object?>[userId],
      orderBy: 'deleted_at DESC',
    );
    return rows.map(ProjectModel.fromMap).toList();
  }

  Future<ProjectModel?> getProjectById(
    String projectId, {
    bool includeIndividualWorkspace = false,
    bool includeDeleted = false,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<String> where = <String>['id = ?'];
    if (!includeIndividualWorkspace) {
      where.add("mode != 'individual_local'");
    }
    if (!includeDeleted) where.add('deleted_at IS NULL');
    final List<Map<String, Object?>> rows = await db.query(
      'projects',
      where: where.join(' AND '),
      whereArgs: <Object?>[projectId],
      limit: 1,
    );
    return rows.isEmpty ? null : ProjectModel.fromMap(rows.first);
  }

  Future<ProjectModel> cacheRemoteProjectWorkspace({
    required Map<String, Object?> project,
    required List<Map<String, Object?>> folders,
    required List<Map<String, Object?>> layers,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String projectId = project['id'] as String;
    await db.transaction((txn) async {
      await txn.insert(
        'projects',
        <String, Object?>{
          'id': projectId,
          'name': project['name'],
          'description': project['description'] ?? '',
          'mode': project['mode'] ?? 'collaborative',
          'crs_code': project['crs_code'] ?? 'EPSG:4326',
          'owner_id': project['owner_id'],
          'created_at': project['created_at'],
          'updated_at': project['updated_at'],
          'deleted_at': project['deleted_at'],
          'deleted_by': project['deleted_by'],
          'delete_reason': project['delete_reason'],
          'sync_status': 'synced',
          'server_updated_at': project['updated_at'],
          'server_conflict_json': null,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      for (final Map<String, Object?> folder in folders) {
        await txn.insert(
          'folders',
          <String, Object?>{
            'id': folder['id'],
            'project_id': folder['project_id'],
            'parent_id': folder['parent_id'],
            'name': folder['name'],
            'created_by': folder['created_by'] ?? 'server',
            'created_at': folder['created_at'],
            'updated_at': folder['updated_at'],
            'deleted_at': folder['deleted_at'],
            'deleted_by': folder['deleted_by'],
            'delete_reason': folder['delete_reason'],
            'sync_status': 'synced',
            'server_updated_at': folder['updated_at'],
            'server_conflict_json': null,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final Map<String, Object?> layer in layers) {
        final Object? visible = layer['is_visible'];
        await txn.insert(
          'layers',
          <String, Object?>{
            'id': layer['id'],
            'project_id': layer['project_id'],
            'folder_id': layer['folder_id'],
            'name': layer['name'],
            'geometry_type': layer['geometry_type'],
            'color_hex': layer['color_hex'] ?? '#2E7D32',
            'opacity': layer['opacity'] ?? 0.85,
            'is_visible': visible is bool ? (visible ? 1 : 0) : visible ?? 1,
            'sort_order': layer['sort_order'] ?? 0,
            'created_by': layer['created_by'] ?? 'server',
            'created_at': layer['created_at'],
            'updated_at': layer['updated_at'],
            'deleted_at': layer['deleted_at'],
            'deleted_by': layer['deleted_by'],
            'delete_reason': layer['delete_reason'],
            'sync_status': 'synced',
            'server_updated_at': layer['updated_at'],
            'server_conflict_json': null,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });

    final ProjectModel? cached = await getProjectById(projectId);
    if (cached == null) {
      throw StateError('Proyek server gagal disimpan di perangkat.');
    }
    return cached;
  }

  Future<ProjectModel?> getMemberProject({
    required String projectId,
    required String userId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> memberRows = await db.query(
      'project_members',
      columns: <String>['id'],
      where: 'project_id = ? AND user_id = ? AND is_active = 1',
      whereArgs: <Object?>[projectId, userId],
      limit: 1,
    );
    if (memberRows.isEmpty) return null;
    return getProjectById(projectId);
  }

  Future<ProjectModel> getOrCreateIndividualWorkspace({
    required String ownerId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'projects',
      where: 'owner_id = ? AND mode = ?',
      whereArgs: <Object?>[ownerId, 'individual_local'],
      orderBy: 'created_at ASC',
      limit: 1,
    );
    if (rows.isNotEmpty) return ProjectModel.fromMap(rows.first);

    return createProject(
      name: 'Ruang Kerja Lokal',
      description: 'Ruang kerja pribadi yang hanya tersimpan di perangkat ini.',
      mode: 'individual_local',
      crsCode: 'EPSG:4326',
      ownerId: ownerId,
    );
  }

  Future<ProjectModel> createProject({
    required String name,
    required String description,
    required String mode,
    required String crsCode,
    required String ownerId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final String projId = 'prj_${DateTime.now().microsecondsSinceEpoch}';
    final String folderId = 'fld_${DateTime.now().microsecondsSinceEpoch}';

    final ProjectModel project = ProjectModel(
      id: projId,
      name: name.trim(),
      description: description.trim(),
      mode: mode,
      crsCode: crsCode,
      ownerId: ownerId,
      createdAt: nowUtc,
      updatedAt: nowUtc,
    );

    await db.transaction((txn) async {
      await txn.insert('projects', project.toMap());
      await txn.insert('folders', <String, Object?>{
        'id': folderId,
        'project_id': projId,
        'parent_id': null,
        'name': 'Data Lapangan',
        'created_by': ownerId,
        'created_at': nowUtc,
        'updated_at': nowUtc,
      });

      final List<({String name, String geomType, String color})> defaults =
          <({String name, String geomType, String color})>[
        (name: 'Titik Survei', geomType: 'Point', color: '#2E7D32'),
        (name: 'Jalur & Garis', geomType: 'LineString', color: '#1565C0'),
        (name: 'Area & Persil', geomType: 'Polygon', color: '#EF6C00'),
      ];

      for (int i = 0; i < defaults.length; i++) {
        await txn.insert('layers', <String, Object?>{
          'id': 'lyr_${DateTime.now().microsecondsSinceEpoch}_$i',
          'project_id': projId,
          'folder_id': folderId,
          'name': defaults[i].name,
          'geometry_type': defaults[i].geomType,
          'color_hex': defaults[i].color,
          'opacity': 0.85,
          'is_visible': 1,
          'sort_order': i,
          'created_by': ownerId,
          'created_at': nowUtc,
          'updated_at': nowUtc,
        });
      }
    });

    return project;
  }

  Future<void> softDeleteProject({
    required String projectId,
    required String actorUserId,
    required bool actorIsAdmin,
    required String reason,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'projects',
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[projectId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Proyek aktif tidak ditemukan.');
    final ProjectModel project = ProjectModel.fromMap(rows.first);
    if (project.mode == 'individual_local') {
      throw StateError('Ruang kerja Survei Perorangan tidak dapat dihapus.');
    }
    if (!actorIsAdmin && project.ownerId != actorUserId) {
      throw StateError('Hanya admin atau pemilik proyek yang dapat menghapus.');
    }

    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final int changed = await txn.update(
        'projects',
        <String, Object?>{
          'deleted_at': nowUtc,
          'deleted_by': actorUserId,
          'delete_reason': reason,
          'updated_at': nowUtc,
          'sync_status': 'pending_sync',
        },
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: <Object?>[projectId],
      );
      if (changed != 1) {
        throw StateError('Proyek sudah dihapus atau berubah.');
      }
      await txn.insert('activity_logs', <String, Object?>{
        'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': projectId,
        'user_id': actorUserId,
        'action_type': 'soft_delete_project',
        'target_type': 'project',
        'target_id': projectId,
        'description': 'Memindahkan proyek "${project.name}" ke Recycle Bin.',
        'created_at': nowUtc,
      });
    });
  }

  Future<void> restoreProject({
    required String projectId,
    required String actorUserId,
    required bool actorIsAdmin,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'projects',
      where: 'id = ? AND deleted_at IS NOT NULL',
      whereArgs: <Object?>[projectId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Proyek di Recycle Bin tidak ditemukan.');
    }
    final ProjectModel project = ProjectModel.fromMap(rows.first);
    if (project.mode == 'individual_local') {
      throw StateError('Ruang kerja Survei Perorangan tidak dapat dipulihkan.');
    }
    if (!actorIsAdmin && project.ownerId != actorUserId) {
      throw StateError(
          'Hanya admin atau pemilik proyek yang dapat memulihkan.');
    }

    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final int changed = await txn.update(
        'projects',
        <String, Object?>{
          'deleted_at': null,
          'deleted_by': null,
          'delete_reason': null,
          'updated_at': nowUtc,
          'sync_status': 'pending_sync',
        },
        where: 'id = ? AND deleted_at IS NOT NULL',
        whereArgs: <Object?>[projectId],
      );
      if (changed != 1) {
        throw StateError('Status Recycle Bin proyek berubah.');
      }
      await txn.insert('activity_logs', <String, Object?>{
        'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': projectId,
        'user_id': actorUserId,
        'action_type': 'restore_project',
        'target_type': 'project',
        'target_id': projectId,
        'description': 'Memulihkan proyek "${project.name}" dari Recycle Bin.',
        'created_at': nowUtc,
      });
    });
  }

  Future<void> permanentlyDeleteProject({
    required ProjectModel project,
    required String adminUserId,
    required bool actorIsAdmin,
  }) async {
    if (!actorIsAdmin) {
      throw StateError('Hanya admin yang dapat menghapus proyek permanen.');
    }
    if (project.deletedAt == null) {
      throw StateError('Proyek harus berada di Recycle Bin sebelum dihapus.');
    }
    if (project.mode == 'individual_local') {
      throw StateError('Ruang kerja Survei Perorangan tidak dapat dihapus.');
    }

    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final List<Map<String, Object?>> rows = await txn.query(
        'projects',
        where: 'id = ? AND deleted_at IS NOT NULL',
        whereArgs: <Object?>[project.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Proyek tidak lagi berada di Recycle Bin.');
      }
      final List<String> projectScopedTables = <String>[
        'feature_versions',
        'photos',
        'sync_queue',
        'features',
        'layers',
        'folders',
        'regions',
        'tasks',
        'form_definitions',
        'import_history',
        'offline_tile_packages',
        'backup_snapshots',
        'project_members',
      ];
      for (final String table in projectScopedTables) {
        await txn.delete(
          table,
          where: 'project_id = ?',
          whereArgs: <Object?>[project.id],
        );
      }
      final int deletedProjects = await txn.delete(
        'projects',
        where: 'id = ? AND deleted_at IS NOT NULL',
        whereArgs: <Object?>[project.id],
      );
      if (deletedProjects != 1) {
        throw StateError('Proyek gagal dihapus dari Recycle Bin.');
      }
      await txn.insert('activity_logs', <String, Object?>{
        'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': project.id,
        'user_id': adminUserId,
        'action_type': 'permanent_delete_project',
        'target_type': 'project',
        'target_id': project.id,
        'description':
            'Admin menghapus permanen proyek "${project.name}" dari Recycle Bin.',
        'created_at': nowUtc,
      });
    });
  }

  Future<void> updateProjectCrs({
    required String projectId,
    required String newCrsCode,
    required String actorUserId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'projects',
      <String, Object?>{
        'crs_code': newCrsCode,
        'updated_at': nowUtc,
        'sync_status': 'pending_sync',
      },
      where: 'id = ?',
      whereArgs: <Object?>[projectId],
    );
    await db.insert('activity_logs', <String, Object?>{
      'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
      'project_id': projectId,
      'user_id': actorUserId,
      'action_type': 'update_project_crs',
      'target_type': 'project',
      'target_id': projectId,
      'description': 'CRS proyek diubah menjadi $newCrsCode.',
      'created_at': nowUtc,
    });
  }
}
