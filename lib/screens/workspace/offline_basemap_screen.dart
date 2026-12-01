import 'package:flutter/material.dart';

import '../../data/models/offline_tile_package_model.dart';
import '../../data/repositories/offline_basemap_repository.dart';
import '../../data/sync/app_state.dart';

class OfflineBasemapScreen extends StatefulWidget {
  const OfflineBasemapScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<OfflineBasemapScreen> createState() => _OfflineBasemapScreenState();
}

class _OfflineBasemapScreenState extends State<OfflineBasemapScreen> {
  List<OfflineTilePackageModel> _packages = <OfflineTilePackageModel>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadPackages();
  }

  Future<void> _loadPackages() async {
    final List<OfflineTilePackageModel> packages =
        await OfflineBasemapRepository.instance.listPackages(widget.projectId);
    if (!mounted) return;
    setState(() {
      _packages = packages;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context).workspaceController;

    return Scaffold(
      appBar: AppBar(title: const Text('Peta offline')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Batas penggunaan peta offline',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Unduhan tile dari aplikasi dinonaktifkan. Server tile OpenStreetMap tidak mengizinkan pengunduhan massal, sedangkan penyimpanan offline Esri bergantung pada lisensi dan hak akses akun. Gunakan hanya paket MBTiles dari sumber yang secara eksplisit mengizinkan penggunaan offline. Sumber Sentinel-2 belum diverifikasi; Esri World Imagery tersedia sebagai alternatif online.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => controller.setActiveMbtilesPath(null),
            child: const Text('Gunakan peta online'),
          ),
          const SizedBox(height: 12),
          Text(
            'Paket MBTiles tersimpan',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_packages.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('Belum ada paket MBTiles tersimpan.'),
            )
          else
            ..._packages.map((package) {
              final bool active =
                  controller.activeMbtilesPath == package.filePath;
              return Card(
                child: ListTile(
                  minTileHeight: 64,
                  leading: Icon(
                    active ? Icons.check_circle : Icons.map_outlined,
                  ),
                  title: Text(package.name),
                  subtitle: Text(
                    'Zoom ${package.minZoom}-${package.maxZoom} • ${package.tileCount} tile • ${(package.sizeBytes / 1024).toStringAsFixed(0)} KB',
                  ),
                  trailing: active ? const Icon(Icons.check) : null,
                  onTap: () =>
                      controller.setActiveMbtilesPath(package.filePath),
                ),
              );
            }),
        ],
      ),
    );
  }
}
