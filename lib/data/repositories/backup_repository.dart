import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/backup_snapshot_model.dart';
import '../services/shapefile_codec.dart';

class BackupRepository {
  BackupRepository._();

  static final BackupRepository instance = BackupRepository._();

  Future<List<BackupSnapshotModel>> listSnapshots(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'backup_snapshots',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
      orderBy: 'created_at DESC',
    );
    return rows.map(BackupSnapshotModel.fromMap).toList();
  }

  Future<BackupSnapshotModel> createBackup({
    required String projectId,
    required String userId,
    required bool centralizedAdminBackup,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String scope = centralizedAdminBackup ? 'centralized' : 'individual';
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final String snapshotId = 'bkp_${DateTime.now().microsecondsSinceEpoch}';

    final List<Map<String, Object?>> projects = await db.query(
      'projects',
      where: 'id = ?',
      whereArgs: <Object?>[projectId],
    );
    final List<Map<String, Object?>> folders = await db.query(
      'folders',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
    );
    final List<Map<String, Object?>> layers = await db.query(
      'layers',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
    );
    final List<Map<String, Object?>> features = centralizedAdminBackup
        ? await db.query(
            'features',
            where: 'project_id = ?',
            whereArgs: <Object?>[projectId],
          )
        : await db.query(
            'features',
            where: 'project_id = ? AND created_by = ?',
            whereArgs: <Object?>[projectId, userId],
          );

    final List<Map<String, Object?>> photos = centralizedAdminBackup
        ? await db.query(
            'photos',
            where: 'project_id = ?',
            whereArgs: <Object?>[projectId],
          )
        : await db.query(
            'photos',
            where: 'project_id = ? AND created_by = ?',
            whereArgs: <Object?>[projectId, userId],
          );

    final List<Map<String, Object?>> pendingQueue = await db.query(
      'sync_queue',
      where: 'project_id = ? AND status != ?',
      whereArgs: <Object?>[projectId, 'completed'],
    );
    final List<Map<String, Object?>> versions = await db.query(
      'feature_versions',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
    );
    final List<Map<String, Object?>> logs = await db.query(
      'activity_logs',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
    );

    final Map<String, dynamic> payload = <String, dynamic>{
      'manifest': <String, dynamic>{
        'snapshot_id': snapshotId,
        'project_id': projectId,
        'scope': scope,
        'created_by': userId,
        'created_at': nowUtc,
      },
      'projects': projects,
      'folders': folders,
      'layers': layers,
      'features': features,
      'photos': photos,
      'sync_queue': pendingQueue,
      'feature_versions': versions,
      'activity_logs': logs,
    };

    final Archive archive = Archive();
    final String jsonString = const JsonEncoder.withIndent('  ').convert(payload);
    final Uint8List jsonBytes = Uint8List.fromList(utf8.encode(jsonString));
    archive.addFile(ArchiveFile('backup_data.json', jsonBytes.length, jsonBytes));

    int copiedPhotoCount = 0;
    for (final Map<String, Object?> photo in photos) {
      final String? localPath = photo['local_path'] as String?;
      final String photoId = photo['id'] as String;
      if (localPath == null || localPath.isEmpty) continue;
      final File f = File(localPath);
      if (await f.exists()) {
        final Uint8List pBytes = await f.readAsBytes();
        archive.addFile(
          ArchiveFile('photos/$photoId${p.extension(localPath)}', pBytes.length, pBytes),
        );
        copiedPhotoCount++;
      }
    }

    final Directory docsDir = await getApplicationDocumentsDirectory();
    final Directory backupDir = Directory(p.join(docsDir.path, 'backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final String zipPath = p.join(
      backupDir.path,
      'geomap_${scope}_${DateTime.now().toUtc().millisecondsSinceEpoch}.zip',
    );
    final List<int> encodedZip = ZipEncoder().encode(archive)!;
    await File(zipPath).writeAsBytes(encodedZip);

    final BackupSnapshotModel snapshot = BackupSnapshotModel(
      id: snapshotId,
      projectId: projectId,
      scope: scope,
      createdBy: userId,
      filePath: zipPath,
      fileSizeBytes: encodedZip.length,
      featureCount: features.length,
      photoCount: copiedPhotoCount,
      pendingSyncCount: pendingQueue.length,
      createdAt: nowUtc,
    );

    await db.insert('backup_snapshots', snapshot.toMap());
    await db.insert('activity_logs', <String, Object?>{
      'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
      'project_id': projectId,
      'user_id': userId,
      'action_type': 'create_backup',
      'target_type': 'project',
      'target_id': projectId,
      'description':
          'Backup $scope dibuat (${features.length} fitur, $copiedPhotoCount foto, ${pendingQueue.length} antrean sync).',
      'created_at': nowUtc,
    });

    return snapshot;
  }

  Future<({int featuresRestored, int photosRestored})> restoreFromZip({
    required String zipPath,
    required String expectedProjectId,
    required String restoredByUserId,
  }) async {
    final Map<String, Uint8List> entries =
        await ArchiveSafetyLimits.readSafeZipFile(zipPath);
    final Uint8List? jsonBytes = entries['backup_data.json'];
    if (jsonBytes == null) {
      throw const FormatException('Arsip backup tidak memiliki backup_data.json.');
    }

    final Map<String, dynamic> decoded =
        jsonDecode(utf8.decode(jsonBytes)) as Map<String, dynamic>;
    final Map<String, dynamic> manifest =
        decoded['manifest'] as Map<String, dynamic>;
    if (manifest['project_id'] != expectedProjectId) {
      throw const FormatException(
        'Backup ini berasal dari proyek berbeda dan tidak dapat dipulihkan ke proyek aktif.',
      );
    }

    final Directory docsDir = await getApplicationDocumentsDirectory();
    final Directory photoRestoreDir =
        Directory(p.join(docsDir.path, 'restored_photos', expectedProjectId));
    if (!await photoRestoreDir.exists()) {
      await photoRestoreDir.create(recursive: true);
    }

    final Map<String, String> restoredPhotoPaths = <String, String>{};
    for (final entry in entries.entries) {
      if (!entry.key.startsWith('photos/')) continue;
      final String baseName = p.basenameWithoutExtension(entry.key);
      final String dest = p.join(photoRestoreDir.path, p.basename(entry.key));
      await File(dest).writeAsBytes(entry.value);
      restoredPhotoPaths[baseName] = dest;
    }

    final Database db = await AppDatabase.instance.database;
    int fCount = 0;
    int pCount = 0;

    await db.transaction((txn) async {
      final Batch batch = txn.batch();

      for (final dynamic row in (decoded['folders'] as List<dynamic>? ?? <dynamic>[])) {
        batch.insert(
          'folders',
          Map<String, Object?>.from(row as Map<String, dynamic>),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final dynamic row in (decoded['layers'] as List<dynamic>? ?? <dynamic>[])) {
        batch.insert(
          'layers',
          Map<String, Object?>.from(row as Map<String, dynamic>),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final dynamic row in (decoded['features'] as List<dynamic>? ?? <dynamic>[])) {
        batch.insert(
          'features',
          Map<String, Object?>.from(row as Map<String, dynamic>),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        fCount++;
      }
      for (final dynamic row in (decoded['photos'] as List<dynamic>? ?? <dynamic>[])) {
        final Map<String, Object?> photoMap =
            Map<String, Object?>.from(row as Map<String, dynamic>);
        final String pid = photoMap['id'] as String;
        if (restoredPhotoPaths.containsKey(pid)) {
          photoMap['local_path'] = restoredPhotoPaths[pid];
        }
        batch.insert(
          'photos',
          photoMap,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        pCount++;
      }
      for (final dynamic row in (decoded['feature_versions'] as List<dynamic>? ?? <dynamic>[])) {
        batch.insert(
          'feature_versions',
          Map<String, Object?>.from(row as Map<String, dynamic>),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await batch.commit(noResult: true);
    });

    await db.insert('activity_logs', <String, Object?>{
      'id': 'act_${DateTime.now().microsecondsSinceEpoch}',
      'project_id': expectedProjectId,
      'user_id': restoredByUserId,
      'action_type': 'restore_backup',
      'target_type': 'project',
      'target_id': expectedProjectId,
      'description': 'Pemulihan backup selesai ($fCount fitur, $pCount foto).',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });

    return (featuresRestored: fCount, photosRestored: pCount);
  }
}
