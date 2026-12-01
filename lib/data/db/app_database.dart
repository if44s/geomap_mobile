import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'sqlite_migration_helper.dart';

class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  Database? _db;
  Future<Database>? _openingFuture;

  Future<Database> get database {
    if (_db != null && _db!.isOpen) return Future<Database>.value(_db!);
    _openingFuture ??= _openInternal().catchError((Object e) {
      _openingFuture = null;
      throw e;
    });
    return _openingFuture!;
  }

  Future<Database> _openInternal() async {
    final String databasesPath = await getDatabasesPath();
    final String dbPath = p.join(databasesPath, 'geomap_mobile.db');

    await SqliteMigrationHelper.backupBeforeUpgradeIfNeeded(dbPath);

    final Database db = await openDatabase(
      dbPath,
      version: SqliteMigrationHelper.currentVersion,
      onConfigure: (Database db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (Database db, int version) async {
        await _createV1Schema(db);
        if (version > 1) {
          await SqliteMigrationHelper.runStagedUpgrade(db, 1, version);
        }
      },
      onUpgrade: (Database db, int oldVersion, int newVersion) async {
        await SqliteMigrationHelper.runStagedUpgrade(
            db, oldVersion, newVersion);
      },
    );
    _db = db;
    return db;
  }

  Future<void> _createV1Schema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY,
        email TEXT NOT NULL UNIQUE,
        full_name TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'user',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS projects (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT DEFAULT '',
        mode TEXT NOT NULL DEFAULT 'personal',
        crs_code TEXT NOT NULL DEFAULT 'EPSG:4326',
        owner_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        deleted_by TEXT,
        delete_reason TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending_sync',
        server_updated_at TEXT,
        server_conflict_json TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS folders (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        parent_id TEXT,
        name TEXT NOT NULL,
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        deleted_by TEXT,
        delete_reason TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending_sync',
        server_updated_at TEXT,
        server_conflict_json TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS layers (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        folder_id TEXT,
        name TEXT NOT NULL,
        geometry_type TEXT NOT NULL,
        color_hex TEXT NOT NULL DEFAULT '#2E7D32',
        opacity REAL NOT NULL DEFAULT 0.85,
        is_visible INTEGER NOT NULL DEFAULT 1,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_by TEXT NOT NULL DEFAULT 'local',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        deleted_by TEXT,
        delete_reason TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending_sync',
        server_updated_at TEXT,
        server_conflict_json TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS features (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        layer_id TEXT NOT NULL,
        folder_id TEXT,
        name TEXT NOT NULL,
        geometry_type TEXT NOT NULL,
        geometry_json TEXT NOT NULL,
        attributes_json TEXT NOT NULL DEFAULT '{}',
        sync_status TEXT NOT NULL DEFAULT 'pending_sync',
        version INTEGER NOT NULL DEFAULT 1,
        created_by TEXT NOT NULL,
        updated_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        deleted_by TEXT,
        delete_reason TEXT,
        restore_status TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS photos (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        feature_id TEXT,
        local_path TEXT NOT NULL,
        remote_path TEXT,
        latitude REAL,
        longitude REAL,
        accuracy_meters REAL,
        altitude_meters REAL,
        caption TEXT DEFAULT '',
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS activity_logs (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        action_type TEXT NOT NULL,
        target_type TEXT NOT NULL,
        target_id TEXT NOT NULL,
        description TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
  }
}
