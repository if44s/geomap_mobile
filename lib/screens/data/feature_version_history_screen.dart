import 'dart:convert';

import 'package:flutter/material.dart';

import '../../data/models/feature_version_model.dart';
import '../../data/sync/sync_engine.dart';

class FeatureVersionHistoryScreen extends StatefulWidget {
  const FeatureVersionHistoryScreen({
    super.key,
    required this.featureId,
    required this.featureName,
    required this.userId,
    required this.syncEngine,
  });

  final String featureId;
  final String featureName;
  final String userId;
  final SyncEngine syncEngine;

  @override
  State<FeatureVersionHistoryScreen> createState() =>
      _FeatureVersionHistoryScreenState();
}

class _FeatureVersionHistoryScreenState
    extends State<FeatureVersionHistoryScreen> {
  List<FeatureVersionModel> _history = <FeatureVersionModel>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<FeatureVersionModel> rows =
        await widget.syncEngine.getFeatureHistory(widget.featureId);
    if (!mounted) return;
    setState(() {
      _history = rows;
      _loading = false;
    });
  }

  Future<void> _restore(FeatureVersionModel snapshot) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Pulihkan ke Versi v${snapshot.version}?'),
        content: Text(
          'Geometri dan atribut "${snapshot.name}" akan dikembalikan ke versi v${snapshot.version} dan ditandai siap sinkronisasi.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Pulihkan'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    await widget.syncEngine.restoreFeatureVersion(
      snapshot: snapshot,
      userId: widget.userId,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Berhasil dipulihkan ke versi v${snapshot.version}.')),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Riwayat Versi: ${widget.featureName}'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _history.isEmpty
              ? const Center(
                  child: Text('Belum ada riwayat perubahan untuk fitur ini.'),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _history.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final FeatureVersionModel item = _history[i];
                    Map<String, dynamic> attrs = <String, dynamic>{};
                    try {
                      attrs = jsonDecode(item.attributesJson)
                          as Map<String, dynamic>;
                    } catch (_) {}

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Text(
                                  'Versi v${item.version}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                const Spacer(),
                                if (i > 0)
                                  OutlinedButton.icon(
                                    onPressed: () => _restore(item),
                                    icon: const Icon(Icons.restore, size: 18),
                                    label: const Text('Pulihkan'),
                                  )
                                else
                                  const Text(
                                    'Versi Saat Ini',
                                    style: TextStyle(
                                      color: Colors.green,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('Nama: ${item.name} (${item.geometryType})'),
                            if (item.changeSummary != null)
                              Text('Ringkasan: ${item.changeSummary}'),
                            Text('Diubah oleh: ${item.changedBy}'),
                            Text(
                              'Waktu UTC: ${item.createdAt}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                            if (attrs.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 6),
                              Text(
                                'Atribut: ${attrs.entries.take(4).map((e) => '${e.key}=${e.value}').join(', ')}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
