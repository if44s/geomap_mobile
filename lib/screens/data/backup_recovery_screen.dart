import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/models/backup_snapshot_model.dart';
import '../../data/repositories/backup_repository.dart';

class BackupRecoveryScreen extends StatefulWidget {
  const BackupRecoveryScreen({
    super.key,
    required this.projectId,
    required this.currentUserId,
    required this.isAdmin,
  });

  final String projectId;
  final String currentUserId;
  final bool isAdmin;

  @override
  State<BackupRecoveryScreen> createState() => _BackupRecoveryScreenState();
}

class _BackupRecoveryScreenState extends State<BackupRecoveryScreen> {
  List<BackupSnapshotModel> _snapshots = <BackupSnapshotModel>[];
  bool _loading = true;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<BackupSnapshotModel> rows =
        await BackupRepository.instance.listSnapshots(widget.projectId);
    if (!mounted) return;
    setState(() {
      _snapshots = rows;
      _loading = false;
    });
  }

  Future<void> _createBackup({required bool centralized}) async {
    setState(() => _working = true);
    try {
      final BackupSnapshotModel snap =
          await BackupRepository.instance.createBackup(
        projectId: widget.projectId,
        userId: widget.currentUserId,
        centralizedAdminBackup: centralized,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backup ${snap.scope} dibuat (${snap.featureCount} fitur, ${snap.photoCount} foto).',
          ),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membuat backup: $e')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreFromFile() async {
    final PlatformFile? picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: <String>['zip'],
    );
    final String? path = picked?.path;
    if (path == null) return;

    setState(() => _working = true);
    try {
      final res = await BackupRepository.instance.restoreFromZip(
        zipPath: path,
        expectedProjectId: widget.projectId,
        restoredByUserId: widget.currentUserId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Pemulihan selesai: ${res.featuresRestored} fitur & ${res.photosRestored} foto dipulihkan.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memulihkan backup: $e')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Backup & Pemulihan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Text(
                    'Buat Arsip Backup (.zip)',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Mencakup data SQLite proyek, foto lapangan lokal, riwayat versi, dan antrean sinkronisasi.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed:
                        _working ? null : () => _createBackup(centralized: false),
                    icon: const Icon(Icons.backup_outlined),
                    label: const Text('Backup Data Saya (Individual)'),
                  ),
                  if (widget.isAdmin) ...<Widget>[
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: _working
                          ? null
                          : () => _createBackup(centralized: true),
                      icon: const Icon(Icons.cloud_download_outlined),
                      label: const Text('Backup Terpusat Seluruh Tim (Admin)'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _working ? null : _restoreFromFile,
                    icon: const Icon(Icons.restore_page_outlined),
                    label: const Text('Pulihkan dari File Backup (.zip)'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Riwayat Snapshot Backup',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_snapshots.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Belum ada arsip backup tersimpan.'),
              ),
            )
          else
            ..._snapshots.map(
              (s) => Card(
                child: ListTile(
                  leading: const Icon(Icons.folder_zip_outlined),
                  title: Text('Backup ${s.scope} (${s.featureCount} fitur)'),
                  subtitle: Text(
                    '${s.photoCount} foto • ${(s.fileSizeBytes / 1024).toStringAsFixed(1)} KB\n${s.createdAt}',
                  ),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'Bagikan ZIP',
                    icon: const Icon(Icons.share),
                    onPressed: () => SharePlus.instance.share(
                      ShareParams(files: <XFile>[XFile(s.filePath)]),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
