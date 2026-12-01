import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../../data/db/app_database.dart';
import '../../data/models/feature_model.dart';
import '../../data/sync/sync_engine.dart';

class _CatalogConflict {
  const _CatalogConflict({
    required this.table,
    required this.id,
    required this.name,
    required this.updatedAt,
    required this.serverUpdatedAt,
  });

  final String table;
  final String id;
  final String name;
  final String updatedAt;
  final String? serverUpdatedAt;
}

class SyncConflictScreen extends StatefulWidget {
  const SyncConflictScreen({
    super.key,
    required this.projectId,
    required this.userId,
    required this.syncEngine,
  });

  final String projectId;
  final String userId;
  final SyncEngine syncEngine;

  @override
  State<SyncConflictScreen> createState() => _SyncConflictScreenState();
}

class _SyncConflictScreenState extends State<SyncConflictScreen> {
  List<FeatureModel> _conflicts = <FeatureModel>[];
  List<_CatalogConflict> _catalogConflicts = <_CatalogConflict>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'features',
      where: "project_id = ? AND sync_status = 'conflict_detected'",
      whereArgs: <Object?>[widget.projectId],
      orderBy: 'updated_at DESC',
    );
    final List<_CatalogConflict> catalogConflicts = <_CatalogConflict>[];
    for (final String table in <String>['projects', 'folders', 'layers']) {
      final List<Map<String, Object?>> catalogRows = await db.query(
        table,
        where: table == 'projects'
            ? "id = ? AND sync_status = 'conflict_detected'"
            : "project_id = ? AND sync_status = 'conflict_detected'",
        whereArgs: <Object?>[widget.projectId],
        orderBy: 'updated_at DESC',
      );
      catalogConflicts.addAll(
        catalogRows.map(
          (row) {
            final String? conflictJson =
                row['server_conflict_json'] as String?;
            final Map<String, dynamic> remote = conflictJson == null
                ? <String, dynamic>{}
                : jsonDecode(conflictJson) as Map<String, dynamic>;
            return _CatalogConflict(
              table: table,
              id: row['id'] as String,
              name: row['name'] as String? ?? row['id'] as String,
              updatedAt: row['updated_at'] as String,
              serverUpdatedAt: remote['updated_at'] as String?,
            );
          },
        ),
      );
    }
    if (!mounted) return;
    setState(() {
      _conflicts = rows.map(FeatureModel.fromMap).toList();
      _catalogConflicts = catalogConflicts;
      _loading = false;
    });
  }

  Future<void> _resolveCatalog(
    _CatalogConflict conflict,
    String strategy,
  ) async {
    try {
      await widget.syncEngine.resolveCatalogConflict(
        projectId: widget.projectId,
        table: conflict.table,
        entityId: conflict.id,
        strategy: strategy,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Konflik ${conflict.table} "${conflict.name}" diselesaikan ($strategy).',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Resolusi konflik gagal: $error')),
      );
    }
  }

  Future<void> _resolve(
    FeatureModel feature,
    String strategy, {
    Map<String, dynamic>? mergedAttributes,
  }) async {
    await widget.syncEngine.resolveConflict(
      projectId: widget.projectId,
      featureId: feature.id,
      userId: widget.userId,
      strategy: strategy,
      mergedAttributes: mergedAttributes,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Konflik "${feature.name}" diselesaikan ($strategy).')),
    );
    await _load();
  }

  Future<void> _mergeAttributesDialog(FeatureModel feature) async {
    Map<String, dynamic> localAttrs = <String, dynamic>{};
    Map<String, dynamic> serverAttrs = <String, dynamic>{};
    try {
      localAttrs =
          jsonDecode(feature.attributesJson) as Map<String, dynamic>;
    } catch (_) {}
    try {
      if (feature.serverConflictJson != null) {
        final Map<String, dynamic> server =
            jsonDecode(feature.serverConflictJson!) as Map<String, dynamic>;
        final dynamic rawAttr = server['attributes_json'];
        serverAttrs = rawAttr is String
            ? jsonDecode(rawAttr) as Map<String, dynamic>
            : Map<String, dynamic>.from(
                (rawAttr as Map?) ?? <String, dynamic>{},
              );
      }
    } catch (_) {}

    final Map<String, dynamic> merged = <String, dynamic>{
      ...serverAttrs,
      ...localAttrs,
    };

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gabungkan Atribut Lokal + Server?'),
        content: Text(
          'Atribut gabungan berisi ${merged.length} kolom (nilai lokal menimpa kolom yang sama, kolom baru dari server dipertahankan).',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Terapkan Gabungan'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _resolve(feature, 'merge', mergedAttributes: merged);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Resolusi Konflik Sinkronisasi')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _conflicts.isEmpty && _catalogConflicts.isEmpty
              ? const Center(
                  child: Text('Tidak ada konflik sinkronisasi yang tertunda.'),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _conflicts.length + _catalogConflicts.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    if (i >= _conflicts.length) {
                      final _CatalogConflict conflict =
                          _catalogConflicts[i - _conflicts.length];
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${conflict.table}: ${conflict.name}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Perubahan lokal terakhir: ${conflict.updatedAt}',
                              ),
                              Text(
                                'Perubahan server terakhir: ${conflict.serverUpdatedAt ?? '-'}',
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                children: <Widget>[
                                  FilledButton(
                                    onPressed: () =>
                                        _resolveCatalog(conflict, 'local'),
                                    child: const Text('Pakai Lokal'),
                                  ),
                                  OutlinedButton(
                                    onPressed: () =>
                                        _resolveCatalog(conflict, 'server'),
                                    child: const Text('Pakai Server'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    final FeatureModel f = _conflicts[i];
                    Map<String, dynamic> server = <String, dynamic>{};
                    try {
                      if (f.serverConflictJson != null) {
                        server = jsonDecode(f.serverConflictJson!)
                            as Map<String, dynamic>;
                      }
                    } catch (_) {}

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              f.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text('Lokal: v${f.version} (${f.updatedAt})'),
                            Text(
                              'Server: v${server['version'] ?? '?'} (${server['updated_at'] ?? '-'})',
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                FilledButton(
                                  onPressed: () => _resolve(f, 'local'),
                                  child: const Text('Pakai Lokal'),
                                ),
                                OutlinedButton(
                                  onPressed: () => _resolve(f, 'server'),
                                  child: const Text('Pakai Server'),
                                ),
                                OutlinedButton(
                                  onPressed: () => _mergeAttributesDialog(f),
                                  child: const Text('Gabung Atribut'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
