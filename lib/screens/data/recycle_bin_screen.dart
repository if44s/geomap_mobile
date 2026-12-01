import 'package:flutter/material.dart';

import '../../data/repositories/recycle_bin_repository.dart';

class RecycleBinScreen extends StatefulWidget {
  const RecycleBinScreen({
    super.key,
    required this.projectId,
    required this.currentUserId,
    required this.isAdmin,
  });

  final String projectId;
  final String currentUserId;
  final bool isAdmin;

  @override
  State<RecycleBinScreen> createState() => _RecycleBinScreenState();
}

class _RecycleBinScreenState extends State<RecycleBinScreen> {
  List<RecycleBinItem> _items = <RecycleBinItem>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<RecycleBinItem> rows =
        await RecycleBinRepository.instance.listDeletedItems(widget.projectId);
    if (!mounted) return;
    setState(() {
      _items = rows;
      _loading = false;
    });
  }

  Future<void> _restore(RecycleBinItem item) async {
    await RecycleBinRepository.instance.restoreItem(
      item: item,
      projectId: widget.projectId,
      actorUserId: widget.currentUserId,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('"${item.name}" dipulihkan dari Recycle Bin.')),
    );
    await _load();
  }

  Future<void> _permanentDelete(RecycleBinItem item) async {
    if (!widget.isAdmin) return;
    final bool? step1 = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Permanen? (Langkah 1/2)'),
        content: Text(
          'Item "${item.name}" (${item.kind}) akan dihapus permanen dari database lokal dan tidak dapat dikembalikan.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Lanjutkan'),
          ),
        ],
      ),
    );
    if (step1 != true || !mounted) return;

    final bool? step2 = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Konfirmasi Akhir (Langkah 2/2)'),
        content: Text(
          'Yakin hapus permanen "${item.name}"? Aksi ini tercatat di log audit.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus Permanen'),
          ),
        ],
      ),
    );
    if (step2 != true) return;

    await RecycleBinRepository.instance.permanentDeleteAdminOnly(
      item: item,
      projectId: widget.projectId,
      adminUserId: widget.currentUserId,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('"${item.name}" dihapus permanen.')),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Recycle Bin')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const Center(child: Text('Recycle Bin kosong.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final RecycleBinItem item = _items[i];
                    final IconData icon = switch (item.kind) {
                      'folder' => Icons.folder_outlined,
                      'layer' => Icons.layers_outlined,
                      _ => Icons.place_outlined,
                    };

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Icon(icon),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${item.name} (${item.kind})',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text('Lokasi/Folder: ${item.folderName ?? '-'}'),
                            Text('Dibuat oleh: ${item.createdBy}'),
                            Text('Dihapus oleh: ${item.deletedBy}'),
                            Text('Alasan: ${item.deleteReason}'),
                            Text(
                              'Dihapus (UTC): ${item.deletedAt}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: <Widget>[
                                FilledButton.icon(
                                  onPressed: () => _restore(item),
                                  icon: const Icon(Icons.restore, size: 18),
                                  label: const Text('Pulihkan'),
                                ),
                                const SizedBox(width: 8),
                                if (widget.isAdmin)
                                  OutlinedButton.icon(
                                    onPressed: () => _permanentDelete(item),
                                    icon: const Icon(
                                      Icons.delete_forever,
                                      color: Colors.red,
                                      size: 18,
                                    ),
                                    label: const Text(
                                      'Hapus Permanen',
                                      style: TextStyle(color: Colors.red),
                                    ),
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
