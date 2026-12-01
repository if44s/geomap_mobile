import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

typedef MigrationStep = Future<void> Function(Database db);

/// Helper migrasi SQLite bertahap dengan cadangan file otomatis sebelum upgrade.
class SqliteMigrationHelper {
  SqliteMigrationHelper._();

  static const int currentVersion = 13;
  static const int maxBackupFiles = 5;

  static final Map<int, MigrationStep> _steps = <int, MigrationStep>{
    2: _migrateV1ToV2,
    3: _migrateV2ToV3,
    4: _migrateV3ToV4,
    5: _migrateV4ToV5,
    7: _migrateV6ToV7,
    8: _migrateV7ToV8,
    9: _migrateV8ToV9,
    10: _migrateV9ToV10,
    11: _migrateV10ToV11,
    12: _migrateV11ToV12,
    13: _migrateV12ToV13,
  };

  static Future<void> backupBeforeUpgradeIfNeeded(String dbPath) async {
    final File dbFile = File(dbPath);
    if (!await dbFile.exists()) return;

    int existingVersion = 0;
    Database? probeDb;
    try {
      probeDb = await openDatabase(
        dbPath,
        readOnly: true,
        singleInstance: false,
      );
      final List<Map<String, Object?>> rows =
          await probeDb.rawQuery('PRAGMA user_version');
      if (rows.isNotEmpty) {
        existingVersion = (rows.first.values.first as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      existingVersion = 0;
    } finally {
      await probeDb?.close();
    }

    if (existingVersion <= 0 || existingVersion >= currentVersion) return;

    final String dirPath = p.dirname(dbPath);
    final String baseName = p.basenameWithoutExtension(dbPath);
    final String ext = p.extension(dbPath);
    final String stamp =
        DateTime.now().toUtc().millisecondsSinceEpoch.toString();
    final String backupPath = p.join(
      dirPath,
      '${baseName}_backup_v${existingVersion}_$stamp$ext',
    );

    await dbFile.copy(backupPath);
    await _pruneOldBackups(dirPath, baseName);
  }

  static Future<void> _pruneOldBackups(String dirPath, String baseName) async {
    final Directory dir = Directory(dirPath);
    if (!await dir.exists()) return;

    final List<({File file, DateTime modified})> backups =
        <({File file, DateTime modified})>[];
    await for (final FileSystemEntity entity in dir.list()) {
      if (entity is File &&
          p.basename(entity.path).startsWith('${baseName}_backup_v')) {
        final FileStat stat = await entity.stat();
        backups.add((file: entity, modified: stat.modified));
      }
    }

    backups.sort((a, b) => b.modified.compareTo(a.modified));
    if (backups.length > maxBackupFiles) {
      for (final item in backups.skip(maxBackupFiles)) {
        await item.file.delete();
      }
    }
  }

  static Future<void> runStagedUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    for (int target = oldVersion + 1; target <= newVersion; target++) {
      final MigrationStep? step = _steps[target];
      if (step != null) {
        await step(db);
      }
    }
  }

  static Future<void> _migrateV1ToV2(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS offline_tile_packages (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        name TEXT NOT NULL,
        file_path TEXT NOT NULL,
        min_lat REAL NOT NULL,
        min_lon REAL NOT NULL,
        max_lat REAL NOT NULL,
        max_lon REAL NOT NULL,
        min_zoom INTEGER NOT NULL,
        max_zoom INTEGER NOT NULL,
        tile_count INTEGER NOT NULL DEFAULT 0,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _migrateV2ToV3(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS import_history (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        layer_id TEXT NOT NULL,
        file_name TEXT NOT NULL,
        format TEXT NOT NULL,
        source_crs TEXT NOT NULL,
        total_features INTEGER NOT NULL DEFAULT 0,
        imported_count INTEGER NOT NULL DEFAULT 0,
        skipped_count INTEGER NOT NULL DEFAULT 0,
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _migrateV3ToV4(Database db) async {
    final List<Map<String, Object?>> cols =
        await db.rawQuery('PRAGMA table_info(features)');
    if (!cols.any((c) => c['name'] == 'server_conflict_json')) {
      await db.execute(
        'ALTER TABLE features ADD COLUMN server_conflict_json TEXT',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        base_version INTEGER NOT NULL DEFAULT 1,
        retry_count INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'pending',
        last_error TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_status ON sync_queue(project_id, status, created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_entity ON sync_queue(entity_type, entity_id)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS feature_versions (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        feature_id TEXT NOT NULL,
        version INTEGER NOT NULL,
        name TEXT NOT NULL,
        geometry_type TEXT NOT NULL,
        geometry_json TEXT NOT NULL,
        attributes_json TEXT NOT NULL,
        changed_by TEXT NOT NULL,
        change_summary TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_feature_versions_fid ON feature_versions(feature_id, version DESC)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_snapshots (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        scope TEXT NOT NULL,
        created_by TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_size_bytes INTEGER NOT NULL DEFAULT 0,
        feature_count INTEGER NOT NULL DEFAULT 0,
        photo_count INTEGER NOT NULL DEFAULT 0,
        pending_sync_count INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_backup_snapshots_proj ON backup_snapshots(project_id, created_at DESC)',
    );
  }

  static Future<void> _migrateV4ToV5(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS project_members (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        username TEXT NOT NULL,
        full_name TEXT NOT NULL,
        synthetic_email TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'member',
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(project_id, username)
      )
    ''');
  }

  static Future<void> _migrateV6ToV7(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_features_reporting ON features(project_id, created_by, deleted_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_features_updated_at ON features(project_id, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_photos_proj_feature ON photos(project_id, feature_id)',
    );
  }

  static Future<void> _migrateV7ToV8(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _migrateV8ToV9(Database db) async {
    final List<Map<String, Object?>> columns =
        await db.rawQuery('PRAGMA table_info(projects)');
    if (!columns.any((column) => column['name'] == 'deleted_at')) {
      await db.execute('ALTER TABLE projects ADD COLUMN deleted_at TEXT');
    }
    if (!columns.any((column) => column['name'] == 'deleted_by')) {
      await db.execute('ALTER TABLE projects ADD COLUMN deleted_by TEXT');
    }
    if (!columns.any((column) => column['name'] == 'delete_reason')) {
      await db.execute('ALTER TABLE projects ADD COLUMN delete_reason TEXT');
    }
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_projects_recycle_bin ON projects(deleted_at, owner_id)',
    );
  }

  static Future<void> _migrateV9ToV10(Database db) async {
    final List<Map<String, Object?>> columns =
        await db.rawQuery('PRAGMA table_info(project_members)');
    if (!columns.any((column) => column['name'] == 'work_area')) {
      await db.execute(
        "ALTER TABLE project_members ADD COLUMN work_area TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  static Future<void> _migrateV10ToV11(Database db) async {
    for (final String table in <String>['projects', 'folders', 'layers']) {
      final List<Map<String, Object?>> columns =
          await db.rawQuery('PRAGMA table_info($table)');
      if (!columns.any((column) => column['name'] == 'sync_status')) {
        await db.execute(
          "ALTER TABLE $table ADD COLUMN sync_status TEXT NOT NULL DEFAULT 'pending_sync'",
        );
      }
      if (!columns.any((column) => column['name'] == 'server_updated_at')) {
        await db.execute(
          'ALTER TABLE $table ADD COLUMN server_updated_at TEXT',
        );
      }
      if (!columns.any((column) => column['name'] == 'server_conflict_json')) {
        await db.execute(
          'ALTER TABLE $table ADD COLUMN server_conflict_json TEXT',
        );
      }
    }
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_project_sync ON projects(sync_status, updated_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_folder_sync ON folders(project_id, sync_status, updated_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_layer_sync ON layers(project_id, sync_status, updated_at)',
    );
  }

  static Future<void> _migrateV11ToV12(Database db) async {
    for (final String table in <String>[
      'regions',
      'tasks',
      'form_definitions',
    ]) {
      final List<Map<String, Object?>> liveTable = await db.rawQuery(
        'SELECT name FROM sqlite_master WHERE type = ? AND name = ?',
        <Object?>['table', table],
      );
      if (liveTable.isEmpty) continue;

      final String archivedName = 'archived_$table';
      final List<Map<String, Object?>> archivedTable = await db.rawQuery(
        'SELECT name FROM sqlite_master WHERE type = ? AND name = ?',
        <Object?>['table', archivedName],
      );
      if (archivedTable.isNotEmpty) {
        throw StateError(
          'Migrasi dibatalkan: tabel $table dan $archivedName sama-sama ada.',
        );
      }

      await db.execute('ALTER TABLE $table RENAME TO $archivedName');
    }

    await db.execute('DROP INDEX IF EXISTS idx_features_reporting');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_features_reporting ON features(project_id, created_by, deleted_at)',
    );
  }

  static Future<void> _migrateV12ToV13(Database db) async {
    final List<Map<String, Object?>> columns =
        await db.rawQuery('PRAGMA table_info(photos)');
    if (!columns.any((column) => column['name'] == 'altitude_meters')) {
      await db.execute('ALTER TABLE photos ADD COLUMN altitude_meters REAL');
    }
  }
}
