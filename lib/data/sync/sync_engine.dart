import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/feature_model.dart';
import '../models/feature_version_model.dart';
import '../models/sync_queue_model.dart';
import '../services/supabase_client_service.dart';

enum SyncConnectionState {
  offline,
  onlineIdle,
  syncing,
  hasConflicts,
  error,
}

class SyncEngine extends ChangeNotifier {
  SyncEngine();

  static const int _pageSize = 1000;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  bool _isOnline = false;
  bool _isSyncing = false;
  bool _syncEnabled = true;
  int _pendingCount = 0;
  int _conflictCount = 0;
  String? _lastSyncUtc;
  String? _lastError;
  String? _localUserId;
  String? _authUserId;

  bool get isOnline => _isOnline;
  bool get isSyncing => _isSyncing;
  bool get isSyncEnabled => _syncEnabled;
  int get pendingCount => _pendingCount;
  int get conflictCount => _conflictCount;
  String? get lastSyncUtc => _lastSyncUtc;
  String? get lastError => _lastError;

  void setSyncIdentity({
    required String localUserId,
    required String? authUserId,
  }) {
    _localUserId = localUserId;
    _authUserId = authUserId;
    _lastError = null;
    notifyListeners();
  }

  SyncConnectionState get connectionState {
    if (_isSyncing) return SyncConnectionState.syncing;
    if (_conflictCount > 0) return SyncConnectionState.hasConflicts;
    if (!_isOnline) return SyncConnectionState.offline;
    if (_lastError != null) return SyncConnectionState.error;
    return SyncConnectionState.onlineIdle;
  }

  void setSyncEnabled(bool enabled) {
    _syncEnabled = enabled;
    notifyListeners();
  }

  Future<void> initialize(String projectId) async {
    final List<ConnectivityResult> initial =
        await Connectivity().checkConnectivity();
    _isOnline = initial.any((r) => r != ConnectivityResult.none);
    await refreshCounters(projectId);

    await _connSub?.cancel();
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      final bool nowOnline = results.any((r) => r != ConnectivityResult.none);
      if (nowOnline != _isOnline) {
        _isOnline = nowOnline;
        notifyListeners();
      }
    });
  }

  Future<void> refreshCounters(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> pRows = await db.rawQuery(
      """
      SELECT
        (SELECT COUNT(*) FROM sync_queue
          WHERE project_id = ? AND status IN ('pending', 'failed')) +
        (SELECT COUNT(*) FROM projects
          WHERE id = ? AND sync_status IN ('pending_sync', 'failed')) +
        (SELECT COUNT(*) FROM folders
          WHERE project_id = ? AND sync_status IN ('pending_sync', 'failed')) +
        (SELECT COUNT(*) FROM layers
          WHERE project_id = ? AND sync_status IN ('pending_sync', 'failed')) +
        (SELECT COUNT(*) FROM features f
          WHERE f.project_id = ? AND f.sync_status = 'pending_sync'
            AND NOT EXISTS (
              SELECT 1 FROM sync_queue q
              WHERE q.entity_type = 'feature' AND q.entity_id = f.id
                AND q.status IN ('pending', 'failed', 'conflict')
            )) AS c
      """,
      <Object?>[projectId, projectId, projectId, projectId, projectId],
    );
    final List<Map<String, Object?>> cRows = await db.rawQuery(
      """
      SELECT
        (SELECT COUNT(*) FROM features
          WHERE project_id = ? AND deleted_at IS NULL
            AND sync_status = 'conflict_detected') +
        (SELECT COUNT(*) FROM projects
          WHERE id = ? AND sync_status = 'conflict_detected') +
        (SELECT COUNT(*) FROM folders
          WHERE project_id = ? AND sync_status = 'conflict_detected') +
        (SELECT COUNT(*) FROM layers
          WHERE project_id = ? AND sync_status = 'conflict_detected') AS c
      """,
      <Object?>[projectId, projectId, projectId, projectId],
    );
    _pendingCount = (pRows.first['c'] as num?)?.toInt() ?? 0;
    _conflictCount = (cRows.first['c'] as num?)?.toInt() ?? 0;
    notifyListeners();
  }

  Future<void> recordFeatureMutation({
    required FeatureModel feature,
    required String operation,
    required String userId,
    required String summary,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      await txn.insert('feature_versions', <String, Object?>{
        'id': 'ver_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': feature.projectId,
        'feature_id': feature.id,
        'version': feature.version,
        'name': feature.name,
        'geometry_type': feature.geometryType,
        'geometry_json': feature.geometryJson,
        'attributes_json': feature.attributesJson,
        'changed_by': userId,
        'change_summary': summary,
        'created_at': nowUtc,
      });

      await txn.insert('sync_queue', <String, Object?>{
        'id': 'sq_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': feature.projectId,
        'entity_type': 'feature',
        'entity_id': feature.id,
        'operation': operation,
        'payload_json': jsonEncode(<String, dynamic>{
          'id': feature.id,
          'project_id': feature.projectId,
          'layer_id': feature.layerId,
          'folder_id': feature.folderId,
          'name': feature.name,
          'geometry_type': feature.geometryType,
          'geometry_json': jsonDecode(feature.geometryJson),
          'attributes_json': jsonDecode(feature.attributesJson),
          'version': feature.version,
          'created_by': feature.createdBy,
          'created_at': feature.createdAt,
          'deleted_at': feature.deletedAt,
          'deleted_by': feature.deletedBy,
          'delete_reason': feature.deleteReason,
          'updated_by': userId,
          'updated_at': nowUtc,
        }),
        'base_version': feature.version > 1 ? feature.version - 1 : 0,
        'retry_count': 0,
        'status': 'pending',
        'created_at': nowUtc,
        'updated_at': nowUtc,
      });
    });

    await refreshCounters(feature.projectId);
  }

  Future<({int pushed, int pulled, int conflicts})> syncProject(
    String projectId,
  ) async {
    if (!_syncEnabled || _isSyncing) {
      return (pushed: 0, pulled: 0, conflicts: _conflictCount);
    }
    final SupabaseClientService sb = SupabaseClientService.instance;
    if (!_isOnline || !sb.isReady || !sb.isSignedIn) {
      return (pushed: 0, pulled: 0, conflicts: _conflictCount);
    }
    if (_authUserId == null || sb.currentUser?.id != _authUserId) {
      _lastError =
          'Sesi Supabase tidak cocok dengan pengguna aplikasi. Masuk kembali sebelum sinkronisasi.';
      notifyListeners();
      return (pushed: 0, pulled: 0, conflicts: _conflictCount);
    }

    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    int pushed = 0;
    int pulled = 0;
    int newConflicts = 0;

    try {
      final Database db = await AppDatabase.instance.database;
      await _queuePendingFeatures(db, projectId);

      await _syncCatalogTable(
        db: db,
        client: sb,
        projectId: projectId,
        table: 'projects',
      );
      await _syncCatalogTable(
        db: db,
        client: sb,
        projectId: projectId,
        table: 'folders',
      );
      await _syncCatalogTable(
        db: db,
        client: sb,
        projectId: projectId,
        table: 'layers',
      );

      final List<Map<String, Object?>> queueRows = await db.query(
        'sync_queue',
        where: "project_id = ? AND status IN ('pending', 'failed')",
        whereArgs: <Object?>[projectId],
        orderBy: 'created_at ASC',
      );

      for (final Map<String, Object?> row in queueRows) {
        SyncQueueModel? item;
        try {
          item = SyncQueueModel.fromMap(row);
          if (item.entityType != 'feature') {
            throw StateError(
              'Jenis antrean sinkronisasi tidak didukung: ${item.entityType}.',
            );
          }

          final Map<String, dynamic>? remote = await sb.client
              .from('features')
              .select()
              .eq('id', item.entityId)
              .maybeSingle();
          final Map<String, dynamic> payload =
              jsonDecode(item.payloadJson) as Map<String, dynamic>;
          final int? remoteVersion = (remote?['version'] as num?)?.toInt();
          final bool alreadyApplied = remote != null &&
              remoteVersion == (payload['version'] as num?)?.toInt() &&
              _featurePayloadMatches(payload, remote);
          if (alreadyApplied) {
            await db.update(
              'features',
              <String, Object?>{
                'version': remoteVersion,
                'sync_status': 'synced',
                'server_conflict_json': null,
                'updated_at': remote['updated_at'],
              },
              where: 'id = ?',
              whereArgs: <Object?>[item.entityId],
            );
            await db.update(
              'sync_queue',
              <String, Object?>{
                'status': 'completed',
                'last_error': null,
                'updated_at': DateTime.now().toUtc().toIso8601String(),
              },
              where: 'id = ?',
              whereArgs: <Object?>[item.id],
            );
            continue;
          }
          final bool hasConflict = remote != null &&
              (item.baseVersion == 0 ||
                  remoteVersion == null ||
                  remoteVersion != item.baseVersion);

          if (hasConflict) {
            await db.update(
              'features',
              <String, Object?>{
                'sync_status': 'conflict_detected',
                'server_conflict_json': jsonEncode(remote),
              },
              where: 'id = ?',
              whereArgs: <Object?>[item.entityId],
            );
            await db.update(
              'sync_queue',
              <String, Object?>{
                'status': 'conflict',
                'last_error':
                    'Konflik versi: lokal basis v${item.baseVersion} vs server v$remoteVersion.',
                'updated_at': DateTime.now().toUtc().toIso8601String(),
              },
              where: 'id = ?',
              whereArgs: <Object?>[item.id],
            );
            newConflicts++;
            continue;
          }

          for (final String column in <String>[
            'created_by',
            'updated_by',
            'deleted_by',
          ]) {
            payload[column] = _remoteUserId(payload[column]);
          }
          final int nextVersion =
              remoteVersion == null ? item.baseVersion + 1 : remoteVersion + 1;
          payload['version'] = nextVersion;
          final dynamic upserted = await sb.client
              .from('features')
              .upsert(payload)
              .select()
              .single();
          await db.update(
            'features',
            <String, Object?>{
              'version': nextVersion,
              'sync_status': 'synced',
              'server_conflict_json': null,
              'updated_at': upserted['updated_at'] ??
                  DateTime.now().toUtc().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: <Object?>[item.entityId],
          );
          await db.update(
            'sync_queue',
            <String, Object?>{
              'status': 'completed',
              'last_error': null,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: <Object?>[item.id],
          );
          pushed++;
        } catch (error) {
          final String queueId = item?.id ?? row['id'] as String;
          final int retryCount = item?.retryCount ?? 0;
          await db.update(
            'sync_queue',
            <String, Object?>{
              'status': 'failed',
              'retry_count': retryCount + 1,
              'last_error': error.toString(),
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: <Object?>[queueId],
          );
          _lastError =
              _lastError == null ? error.toString() : '$_lastError\n$error';
        }
      }

      final List<Map<String, dynamic>> remoteFeatures =
          await _fetchProjectRows(sb, 'features', projectId);
      for (final Map<String, dynamic> remote in remoteFeatures) {
        try {
          final String featureId = remote['id'] as String;
          final String layerId = remote['layer_id'] as String;
          final List<Map<String, Object?>> layers = await db.query(
            'layers',
            columns: <String>['id'],
            where: 'id = ? AND project_id = ?',
            whereArgs: <Object?>[layerId, projectId],
            limit: 1,
          );
          if (layers.isEmpty) {
            throw StateError(
              'Fitur $featureId dilewati karena layer induk $layerId tidak tersedia.',
            );
          }

          final List<Map<String, Object?>> localRows = await db.query(
            'features',
            where: 'id = ?',
            whereArgs: <Object?>[featureId],
            limit: 1,
          );
          if (localRows.isEmpty) {
            await db.insert('features', _featureFromRemote(remote));
            pulled++;
            continue;
          }

          final Map<String, Object?> local = localRows.first;
          final int localVersion = (local['version'] as num?)?.toInt() ?? 1;
          final int remoteVersion = (remote['version'] as num?)?.toInt() ?? 1;
          final String localStatus =
              (local['sync_status'] as String?) ?? 'synced';
          if (localStatus == 'conflict_detected') continue;

          final bool featureMatches = _featureMatches(local, remote);
          if (localStatus != 'synced' && !featureMatches) {
            await db.update(
              'features',
              <String, Object?>{
                'sync_status': 'conflict_detected',
                'server_conflict_json': jsonEncode(remote),
              },
              where: 'id = ?',
              whereArgs: <Object?>[featureId],
            );
            newConflicts++;
          } else if (localStatus == 'synced' &&
              remoteVersion == localVersion &&
              !featureMatches &&
              remote['updated_at'] != local['updated_at']) {
            await db.update(
              'features',
              <String, Object?>{
                'sync_status': 'conflict_detected',
                'server_conflict_json': jsonEncode(remote),
              },
              where: 'id = ?',
              whereArgs: <Object?>[featureId],
            );
            newConflicts++;
          } else if (remoteVersion > localVersion) {
            await db.update(
              'features',
              _featureFromRemote(remote),
              where: 'id = ?',
              whereArgs: <Object?>[featureId],
            );
            pulled++;
          }
        } catch (error) {
          _lastError =
              _lastError == null ? error.toString() : '$_lastError\n$error';
        }
      }

      _lastSyncUtc = DateTime.now().toUtc().toIso8601String();
    } catch (error) {
      _lastError =
          _lastError == null ? error.toString() : '$_lastError\n$error';
    } finally {
      _isSyncing = false;
      await refreshCounters(projectId);
    }

    return (pushed: pushed, pulled: pulled, conflicts: newConflicts);
  }

  Future<void> _queuePendingFeatures(Database db, String projectId) async {
    final List<Map<String, Object?>> pending = await db.query(
      'features',
      where: "project_id = ? AND sync_status = 'pending_sync'",
      whereArgs: <Object?>[projectId],
    );
    for (final Map<String, Object?> feature in pending) {
      final List<Map<String, Object?>> queued = await db.query(
        'sync_queue',
        columns: <String>['id'],
        where:
            "entity_type = 'feature' AND entity_id = ? AND status IN ('pending', 'failed', 'conflict')",
        whereArgs: <Object?>[feature['id']],
        limit: 1,
      );
      if (queued.isNotEmpty) continue;

      final String nowUtc = DateTime.now().toUtc().toIso8601String();
      final int version = (feature['version'] as num?)?.toInt() ?? 1;
      final int baseVersion =
          feature['created_at'] == feature['updated_at'] ? 0 : version - 1;
      try {
        await db.insert('sync_queue', <String, Object?>{
          'id': 'sq_${DateTime.now().microsecondsSinceEpoch}',
          'project_id': projectId,
          'entity_type': 'feature',
          'entity_id': feature['id'],
          'operation': 'upsert',
          'payload_json': jsonEncode(<String, Object?>{
            'id': feature['id'],
            'project_id': feature['project_id'],
            'layer_id': feature['layer_id'],
            'folder_id': feature['folder_id'],
            'name': feature['name'],
            'geometry_type': feature['geometry_type'],
            'geometry_json': jsonDecode(feature['geometry_json'] as String),
            'attributes_json': jsonDecode(feature['attributes_json'] as String),
            'version': version,
            'created_by': feature['created_by'],
            'created_at': feature['created_at'],
            'updated_by': feature['updated_by'],
            'updated_at': feature['updated_at'],
            'deleted_at': feature['deleted_at'],
            'deleted_by': feature['deleted_by'],
            'delete_reason': feature['delete_reason'],
          }),
          'base_version': baseVersion,
          'retry_count': 0,
          'status': 'pending',
          'created_at': nowUtc,
          'updated_at': nowUtc,
        });
      } catch (error) {
        await db.insert('sync_queue', <String, Object?>{
          'id': 'sq_${DateTime.now().microsecondsSinceEpoch}',
          'project_id': projectId,
          'entity_type': 'feature',
          'entity_id': feature['id'],
          'operation': 'upsert',
          'payload_json': '{}',
          'base_version': baseVersion,
          'retry_count': 0,
          'status': 'failed',
          'last_error': error.toString(),
          'created_at': nowUtc,
          'updated_at': nowUtc,
        });
      }
    }
  }

  Future<List<Map<String, dynamic>>> _fetchProjectRows(
    SupabaseClientService client,
    String table,
    String projectId,
  ) async {
    final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
    var offset = 0;
    final String projectColumn = table == 'projects' ? 'id' : 'project_id';
    while (true) {
      final List<dynamic> page = await client.client
          .from(table)
          .select()
          .eq(projectColumn, projectId)
          .order('id')
          .range(offset, offset + _pageSize - 1);
      rows.addAll(
        page.map(
          (dynamic row) => Map<String, dynamic>.from(row as Map),
        ),
      );
      if (page.length < _pageSize) break;
      offset += _pageSize;
    }
    return rows;
  }

  Future<void> _syncCatalogTable({
    required Database db,
    required SupabaseClientService client,
    required String projectId,
    required String table,
  }) async {
    final List<Map<String, dynamic>> remoteRows =
        await _fetchProjectRows(client, table, projectId);
    final Map<String, Map<String, dynamic>> remoteById =
        <String, Map<String, dynamic>>{
      for (final Map<String, dynamic> row in remoteRows)
        row['id'] as String: row,
    };
    final List<Map<String, Object?>> localRows = await db.query(
      table,
      where: table == 'projects' ? 'id = ?' : 'project_id = ?',
      whereArgs: <Object?>[projectId],
    );
    final Set<String> localIds = <String>{};

    for (final Map<String, Object?> local in localRows) {
      final String id = local['id'] as String;
      localIds.add(id);
      final Map<String, dynamic>? remote = remoteById[id];
      final String status = local['sync_status'] as String? ?? 'pending_sync';
      if (status == 'conflict_detected') continue;

      if (status == 'synced') {
        if (remote != null &&
            remote['updated_at'] != local['server_updated_at']) {
          await db.update(
            table,
            _catalogLocalRow(table, remote),
            where: 'id = ?',
            whereArgs: <Object?>[id],
          );
        }
        continue;
      }

      if (remote != null) {
        final String? baseline = local['server_updated_at'] as String?;
        final String remoteUpdated = remote['updated_at'] as String;
        if (baseline == null && _catalogRowsMatch(table, local, remote)) {
          await db.update(
            table,
            <String, Object?>{
              'sync_status': 'synced',
              'server_updated_at': remoteUpdated,
              'server_conflict_json': null,
            },
            where: 'id = ?',
            whereArgs: <Object?>[id],
          );
          continue;
        }
        if (baseline != null && baseline != remoteUpdated) {
          await _markCatalogConflict(db, table, id, remote);
          continue;
        }
      }

      try {
        final Map<String, dynamic> payload =
            _catalogRemotePayload(table, local);
        final dynamic saved =
            await client.client.from(table).upsert(payload).select().single();
        await db.update(
          table,
          <String, Object?>{
            'sync_status': 'synced',
            'server_updated_at': saved['updated_at'],
            'server_conflict_json': null,
          },
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
      } catch (error) {
        await db.update(
          table,
          <String, Object?>{'sync_status': 'failed'},
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
        _lastError =
            _lastError == null ? error.toString() : '$_lastError\n$error';
      }
    }

    for (final Map<String, dynamic> remote in remoteRows) {
      final String id = remote['id'] as String;
      if (localIds.contains(id)) continue;
      await db.insert(table, _catalogLocalRow(table, remote));
    }
  }

  Future<void> _markCatalogConflict(
    Database db,
    String table,
    String id,
    Map<String, dynamic> remote,
  ) async {
    await db.update(
      table,
      <String, Object?>{
        'sync_status': 'conflict_detected',
        'server_conflict_json': jsonEncode(remote),
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  Map<String, dynamic> _catalogRemotePayload(
    String table,
    Map<String, Object?> local,
  ) {
    final List<String> columns = table == 'projects'
        ? <String>[
            'id',
            'name',
            'description',
            'mode',
            'crs_code',
            'owner_id',
            'created_at',
            'updated_at',
            'deleted_at',
            'deleted_by',
            'delete_reason',
          ]
        : table == 'folders'
            ? <String>[
                'id',
                'project_id',
                'parent_id',
                'name',
                'created_by',
                'created_at',
                'updated_at',
                'deleted_at',
                'deleted_by',
                'delete_reason',
              ]
            : <String>[
                'id',
                'project_id',
                'folder_id',
                'name',
                'geometry_type',
                'color_hex',
                'opacity',
                'is_visible',
                'sort_order',
                'created_by',
                'created_at',
                'updated_at',
                'deleted_at',
                'deleted_by',
                'delete_reason',
              ];
    final Map<String, dynamic> payload = <String, dynamic>{
      for (final String column in columns) column: local[column],
    };
    if (table == 'layers') {
      payload['is_visible'] = (local['is_visible'] as num?)?.toInt() == 1;
    }
    for (final String column in <String>[
      'owner_id',
      'created_by',
      'deleted_by',
    ]) {
      if (payload.containsKey(column)) {
        payload[column] = _remoteUserId(payload[column]);
      }
    }
    return payload;
  }

  Map<String, Object?> _catalogLocalRow(
    String table,
    Map<String, dynamic> remote,
  ) {
    final Map<String, Object?> local = Map<String, Object?>.from(remote);
    if (table == 'layers') {
      local['is_visible'] = remote['is_visible'] == true ? 1 : 0;
    }
    for (final String column in <String>[
      'owner_id',
      'created_by',
      'deleted_by',
    ]) {
      if (local.containsKey(column)) {
        local[column] = _localUserIdFor(local[column]);
      }
    }
    local['sync_status'] = 'synced';
    local['server_updated_at'] = remote['updated_at'];
    local['server_conflict_json'] = null;
    return local;
  }

  bool _catalogRowsMatch(
    String table,
    Map<String, Object?> local,
    Map<String, dynamic> remote,
  ) {
    final Map<String, dynamic> localPayload =
        _catalogRemotePayload(table, local);
    for (final MapEntry<String, dynamic> entry in localPayload.entries) {
      dynamic value = remote[entry.key];
      if (entry.key == 'is_visible') {
        value = value == true ? 1 : 0;
      }
      if (entry.key == 'opacity' && value is num) {
        value = value.toDouble();
      }
      dynamic localValue = entry.value;
      if (entry.key == 'opacity' && localValue is num) {
        localValue = localValue.toDouble();
      }
      if (value != localValue) return false;
    }
    return true;
  }

  Map<String, Object?> _featureFromRemote(Map<String, dynamic> remote) {
    return <String, Object?>{
      'id': remote['id'],
      'project_id': remote['project_id'],
      'layer_id': remote['layer_id'],
      'folder_id': remote['folder_id'],
      'name': remote['name'] ?? 'Fitur',
      'geometry_type': remote['geometry_type'],
      'geometry_json': remote['geometry_json'] is String
          ? remote['geometry_json']
          : jsonEncode(remote['geometry_json']),
      'attributes_json': remote['attributes_json'] is String
          ? remote['attributes_json']
          : jsonEncode(remote['attributes_json'] ?? <String, dynamic>{}),
      'sync_status': 'synced',
      'version': (remote['version'] as num?)?.toInt() ?? 1,
      'created_by': _localUserIdFor(remote['created_by'] ?? 'server'),
      'updated_by': _localUserIdFor(remote['updated_by'] ?? 'server'),
      'created_at':
          remote['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
      'updated_at':
          remote['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
      'deleted_at': remote['deleted_at'],
      'deleted_by': _localUserIdFor(remote['deleted_by']),
      'delete_reason': remote['delete_reason'],
      'restore_status': null,
      'server_conflict_json': null,
    };
  }

  bool _featureMatches(
    Map<String, Object?> local,
    Map<String, dynamic> remote,
  ) {
    final String localGeometry = local['geometry_json'] as String;
    final String remoteGeometry = remote['geometry_json'] is String
        ? remote['geometry_json'] as String
        : jsonEncode(remote['geometry_json']);
    final String localAttributes = local['attributes_json'] as String;
    final String remoteAttributes = remote['attributes_json'] is String
        ? remote['attributes_json'] as String
        : jsonEncode(remote['attributes_json'] ?? <String, dynamic>{});
    return local['name'] == remote['name'] &&
        local['geometry_type'] == remote['geometry_type'] &&
        localGeometry == remoteGeometry &&
        localAttributes == remoteAttributes &&
        local['deleted_at'] == remote['deleted_at'];
  }

  bool _featurePayloadMatches(
    Map<String, dynamic> payload,
    Map<String, dynamic> remote,
  ) {
    final Map<String, Object?> local = <String, Object?>{
      ...payload,
      'geometry_json': payload['geometry_json'] is String
          ? payload['geometry_json']
          : jsonEncode(payload['geometry_json']),
      'attributes_json': payload['attributes_json'] is String
          ? payload['attributes_json']
          : jsonEncode(payload['attributes_json'] ?? <String, dynamic>{}),
    };
    return _featureMatches(local, remote);
  }

  Object? _remoteUserId(Object? value) {
    if (value is String && value == _localUserId && _authUserId != null) {
      return _authUserId;
    }
    return value;
  }

  Object? _localUserIdFor(Object? value) {
    if (value is String &&
        value == _authUserId &&
        _localUserId != null &&
        _localUserId!.isNotEmpty) {
      return _localUserId;
    }
    return value;
  }

  Future<void> resolveCatalogConflict({
    required String projectId,
    required String table,
    required String entityId,
    required String strategy,
  }) async {
    if (!<String>{'projects', 'folders', 'layers'}.contains(table)) {
      throw ArgumentError.value(table, 'table', 'Tabel katalog tidak valid.');
    }
    if (strategy != 'local' && strategy != 'server') {
      throw ArgumentError.value(
        strategy,
        'strategy',
        'Strategi resolusi tidak valid.',
      );
    }

    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      table,
      where: table == 'projects' ? 'id = ?' : 'id = ? AND project_id = ?',
      whereArgs: table == 'projects'
          ? <Object?>[entityId]
          : <Object?>[entityId, projectId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Data konflik tidak ditemukan.');
    final Map<String, Object?> local = rows.first;
    final String? rawConflict = local['server_conflict_json'] as String?;
    if (rawConflict == null) {
      throw StateError('Salinan server untuk konflik tidak tersedia.');
    }
    final Map<String, dynamic> remote =
        jsonDecode(rawConflict) as Map<String, dynamic>;
    if (strategy == 'server') {
      await db.update(
        table,
        _catalogLocalRow(table, remote),
        where: 'id = ?',
        whereArgs: <Object?>[entityId],
      );
    } else {
      await db.update(
        table,
        <String, Object?>{
          'sync_status': 'pending_sync',
          'server_updated_at': remote['updated_at'],
          'server_conflict_json': null,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: <Object?>[entityId],
      );
    }
    await refreshCounters(projectId);
  }

  Future<void> resolveConflict({
    required String projectId,
    required String featureId,
    required String userId,
    required String strategy,
    Map<String, dynamic>? mergedAttributes,
  }) async {
    if (!<String>{'local', 'server', 'merge'}.contains(strategy)) {
      throw ArgumentError.value(
        strategy,
        'strategy',
        'Strategi resolusi tidak valid.',
      );
    }
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'features',
      where: 'id = ?',
      whereArgs: <Object?>[featureId],
      limit: 1,
    );
    if (rows.isEmpty) return;

    final Map<String, Object?> local = rows.first;
    final String? conflictRaw = local['server_conflict_json'] as String?;
    if (conflictRaw == null) {
      throw StateError('Salinan server untuk konflik tidak tersedia.');
    }
    final Map<String, dynamic> serverData =
        jsonDecode(conflictRaw) as Map<String, dynamic>;

    final int serverVersion = (serverData['version'] as num?)?.toInt() ??
        ((local['version'] as num?)?.toInt() ?? 1);
    final int nextVersion =
        strategy == 'server' ? serverVersion : serverVersion + 1;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final String nextUpdatedAt = strategy == 'server'
        ? (serverData['updated_at'] as String? ?? nowUtc)
        : nowUtc;
    final String nextUpdatedBy = strategy == 'server'
        ? (_localUserIdFor(serverData['updated_by']) as String? ?? userId)
        : userId;

    String nextName = local['name'] as String;
    String nextGeomType = local['geometry_type'] as String;
    String nextGeomJson = local['geometry_json'] as String;
    String nextAttrJson = local['attributes_json'] as String;
    Object? nextDeletedAt = local['deleted_at'];
    Object? nextDeletedBy = local['deleted_by'];
    Object? nextDeleteReason = local['delete_reason'];

    if (strategy == 'server' && serverData.isNotEmpty) {
      nextName = (serverData['name'] as String?) ?? nextName;
      nextGeomType = (serverData['geometry_type'] as String?) ?? nextGeomType;
      nextGeomJson = serverData['geometry_json'] is String
          ? serverData['geometry_json'] as String
          : jsonEncode(serverData['geometry_json']);
      nextAttrJson = serverData['attributes_json'] is String
          ? serverData['attributes_json'] as String
          : jsonEncode(serverData['attributes_json'] ?? <String, dynamic>{});
      nextDeletedAt = serverData['deleted_at'];
      nextDeletedBy = _localUserIdFor(serverData['deleted_by']);
      nextDeleteReason = serverData['delete_reason'];
    } else if (strategy == 'merge' && mergedAttributes != null) {
      nextAttrJson = jsonEncode(mergedAttributes);
    }

    await db.transaction((txn) async {
      await txn.update(
        'features',
        <String, Object?>{
          'name': nextName,
          'geometry_type': nextGeomType,
          'geometry_json': nextGeomJson,
          'attributes_json': nextAttrJson,
          'deleted_at': nextDeletedAt,
          'deleted_by': nextDeletedBy,
          'delete_reason': nextDeleteReason,
          'version': nextVersion,
          'sync_status': strategy == 'server' ? 'synced' : 'pending_sync',
          'server_conflict_json': null,
          'updated_by': nextUpdatedBy,
          'updated_at': nextUpdatedAt,
        },
        where: 'id = ?',
        whereArgs: <Object?>[featureId],
      );

      await txn.update(
        'sync_queue',
        <String, Object?>{
          'status': 'completed',
          'last_error': null,
          'updated_at': nowUtc,
        },
        where: "entity_id = ? AND status = 'conflict'",
        whereArgs: <Object?>[featureId],
      );
      if (strategy != 'server') {
        await txn.insert('sync_queue', <String, Object?>{
          'id': 'sq_${DateTime.now().microsecondsSinceEpoch}',
          'project_id': projectId,
          'entity_type': 'feature',
          'entity_id': featureId,
          'operation': 'upsert',
          'payload_json': jsonEncode(<String, Object?>{
            'id': featureId,
            'project_id': projectId,
            'layer_id': local['layer_id'],
            'folder_id': local['folder_id'],
            'name': nextName,
            'geometry_type': nextGeomType,
            'geometry_json': jsonDecode(nextGeomJson),
            'attributes_json': jsonDecode(nextAttrJson),
            'version': nextVersion,
            'created_by': local['created_by'],
            'created_at': local['created_at'],
            'updated_by': userId,
            'updated_at': nowUtc,
            'deleted_at': nextDeletedAt,
            'deleted_by': nextDeletedBy,
            'delete_reason': nextDeleteReason,
          }),
          'base_version': serverVersion,
          'retry_count': 0,
          'status': 'pending',
          'created_at': nowUtc,
          'updated_at': nowUtc,
        });
      }

      if (strategy != 'server') {
        await txn.insert('feature_versions', <String, Object?>{
          'id': 'ver_${DateTime.now().microsecondsSinceEpoch}',
          'project_id': projectId,
          'feature_id': featureId,
          'version': nextVersion,
          'name': nextName,
          'geometry_type': nextGeomType,
          'geometry_json': nextGeomJson,
          'attributes_json': nextAttrJson,
          'changed_by': userId,
          'change_summary': 'Resolusi konflik ($strategy)',
          'created_at': nowUtc,
        });
      }
    });

    await refreshCounters(projectId);
  }

  Future<List<FeatureVersionModel>> getFeatureHistory(String featureId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'feature_versions',
      where: 'feature_id = ?',
      whereArgs: <Object?>[featureId],
      orderBy: 'version DESC, created_at DESC',
    );
    return rows.map(FeatureVersionModel.fromMap).toList();
  }

  Future<void> restoreFeatureVersion({
    required FeatureVersionModel snapshot,
    required String userId,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final List<Map<String, Object?>> currentRows = await db.query(
      'features',
      columns: <String>['version'],
      where: 'id = ?',
      whereArgs: <Object?>[snapshot.featureId],
      limit: 1,
    );
    final int curVer = currentRows.isNotEmpty
        ? ((currentRows.first['version'] as num?)?.toInt() ?? 1)
        : snapshot.version;
    final int nextVer = curVer + 1;

    await db.transaction((txn) async {
      await txn.update(
        'features',
        <String, Object?>{
          'name': snapshot.name,
          'geometry_type': snapshot.geometryType,
          'geometry_json': snapshot.geometryJson,
          'attributes_json': snapshot.attributesJson,
          'version': nextVer,
          'sync_status': 'pending_sync',
          'updated_by': userId,
          'updated_at': nowUtc,
        },
        where: 'id = ?',
        whereArgs: <Object?>[snapshot.featureId],
      );

      await txn.insert('feature_versions', <String, Object?>{
        'id': 'ver_${DateTime.now().microsecondsSinceEpoch}',
        'project_id': snapshot.projectId,
        'feature_id': snapshot.featureId,
        'version': nextVer,
        'name': snapshot.name,
        'geometry_type': snapshot.geometryType,
        'geometry_json': snapshot.geometryJson,
        'attributes_json': snapshot.attributesJson,
        'changed_by': userId,
        'change_summary': 'Dipulihkan ke versi v${snapshot.version}',
        'created_at': nowUtc,
      });
    });

    await refreshCounters(snapshot.projectId);
  }

  @override
  void dispose() {
    _connSub?.cancel();
    super.dispose();
  }
}
