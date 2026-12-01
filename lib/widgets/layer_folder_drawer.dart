import 'dart:io';

import 'package:flutter/material.dart';

import '../data/models/folder_model.dart';
import '../data/models/feature_model.dart';
import '../data/models/layer_model.dart';
import '../data/models/photo_model.dart';
import '../data/repositories/folder_layer_repository.dart';
import '../data/sync/app_state.dart';
import '../data/sync/workspace_controller.dart';
import 'feature_action_sheet.dart';
import 'feature_attribute_sheet.dart';

class LayerFolderDrawer extends StatefulWidget {
  const LayerFolderDrawer({
    super.key,
    required this.controller,
  });

  final WorkspaceController controller;

  @override
  State<LayerFolderDrawer> createState() => _LayerFolderDrawerState();
}

class _LayerFolderDrawerState extends State<LayerFolderDrawer> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _geometryFilter = 'Semua';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _showCreateFolderDialog({String? parentId}) async {
    final AppState appState = AppScope.of(context);
    final String? projectId = appState.currentProject?.id;
    final String? userId = appState.currentUser?.id;
    if (projectId == null || userId == null) return;

    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => _TextInputDialog(
        title: parentId == null ? 'Buat Folder Baru' : 'Buat Subfolder Baru',
        label: 'Nama Folder',
      ),
    );
    if (name == null || name.trim().isEmpty) return;

    await FolderLayerRepository.instance.createFolder(
      projectId: projectId,
      parentId: parentId,
      name: name.trim(),
      userId: userId,
    );
    await widget.controller.reloadCurrentProject();
  }

  Future<void> _showCreateLayerDialog({String? folderId}) async {
    final AppState appState = AppScope.of(context);
    final String? projectId = appState.currentProject?.id;
    final String? userId = appState.currentUser?.id;
    if (projectId == null || userId == null) return;

    final ({String name, String geometryType, String colorHex})? result =
        await showDialog<({String name, String geometryType, String colorHex})>(
      context: context,
      builder: (_) => const _CreateLayerDialog(),
    );
    if (result == null) return;

    await FolderLayerRepository.instance.createLayer(
      projectId: projectId,
      folderId: folderId,
      name: result.name,
      geometryType: result.geometryType,
      colorHex: result.colorHex,
      userId: userId,
    );
    await widget.controller.reloadCurrentProject();
  }

  Future<void> _showMoveFolderDialog(FolderModel folder) async {
    final List<FolderModel> all = widget.controller.folders;
    final String? pickedParent = await showModalBottomSheet<String?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            const ListTile(
              title: Text(
                'Pindahkan Folder Ke...',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: const Text('Root Proyek (Tanpa Induk)'),
              onTap: () => Navigator.of(ctx).pop('__ROOT__'),
            ),
            ...all.where((f) => f.id != folder.id).map(
                  (f) => ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(f.name),
                    onTap: () => Navigator.of(ctx).pop(f.id),
                  ),
                ),
          ],
        ),
      ),
    );
    if (pickedParent == null) return;

    try {
      await widget.controller.moveFolder(
        folder.id,
        pickedParent == '__ROOT__' ? null : pickedParent,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  Future<void> _softDeleteFolder(FolderModel folder) async {
    final AppState appState = AppScope.of(context);
    final String? projectId = appState.currentProject?.id;
    final String? userId = appState.currentUser?.id;
    if (projectId == null || userId == null) return;

    final String? reason = await showDialog<String>(
      context: context,
      builder: (_) => _TextInputDialog(
        title: 'Hapus Folder "${folder.name}"?',
        label: 'Alasan penghapusan (wajib untuk Recycle Bin)',
        initialValue: 'Penataan ulang data survei',
      ),
    );
    if (reason == null || reason.trim().isEmpty) return;

    await FolderLayerRepository.instance.softDeleteFolderRecursive(
      folderId: folder.id,
      projectId: projectId,
      userId: userId,
      reason: reason.trim(),
    );
    await widget.controller.reloadCurrentProject();
  }

  Future<void> _softDeleteLayer(LayerModel layer) async {
    final AppState appState = AppScope.of(context);
    final String? projectId = appState.currentProject?.id;
    final String? userId = appState.currentUser?.id;
    if (projectId == null || userId == null) return;

    final String? reason = await showDialog<String>(
      context: context,
      builder: (_) => _TextInputDialog(
        title: 'Hapus Layer "${layer.name}"?',
        label: 'Alasan penghapusan',
        initialValue: 'Layer tidak digunakan',
      ),
    );
    if (reason == null || reason.trim().isEmpty) return;

    await FolderLayerRepository.instance.softDeleteLayer(
      layerId: layer.id,
      projectId: projectId,
      userId: userId,
      reason: reason.trim(),
    );
    await widget.controller.reloadCurrentProject();
  }

  void _openLayerProperties(LayerModel layer) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => _LayerPropertiesSheet(
        layer: layer,
        controller: widget.controller,
        onDelete: () => _softDeleteLayer(layer),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final String userId = appState.currentUser?.id ?? 'local';
    final bool isFiltering =
        _searchQuery.trim().isNotEmpty || _geometryFilter != 'Semua';

    return Drawer(
      width: 320,
      child: SafeArea(
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (ctx, _) {
            final List<FolderModel> folders = widget.controller.folders;
            final List<LayerModel> layers = widget.controller.layers.where((l) {
              final bool matchQuery = _searchQuery.trim().isEmpty ||
                  l.name
                      .toLowerCase()
                      .contains(_searchQuery.trim().toLowerCase());
              final bool matchGeom = _geometryFilter == 'Semua' ||
                  l.geometryType == _geometryFilter;
              return matchQuery && matchGeom;
            }).toList();

            final List<FolderModel> rootFolders =
                folders.where((f) => f.parentId == null).toList();
            final List<LayerModel> orphanLayers =
                layers.where((l) => l.folderId == null).toList();

            return Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                  child: Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'Folder & Layer Peta',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Folder Baru',
                        icon: const Icon(Icons.create_new_folder_outlined),
                        onPressed: () => _showCreateFolderDialog(),
                      ),
                      IconButton(
                        tooltip: 'Layer Baru',
                        icon: const Icon(Icons.layers_outlined),
                        onPressed: () => _showCreateLayerDialog(
                          folderId: widget.controller.selectedFolderId,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Cari layer...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _searchQuery = v),
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children:
                        <String>['Semua', 'Point', 'LineString', 'Polygon']
                            .map(
                              (g) => Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(g),
                                  selected: _geometryFilter == g,
                                  onSelected: (_) =>
                                      setState(() => _geometryFilter = g),
                                ),
                              ),
                            )
                            .toList(),
                  ),
                ),
                if (isFiltering)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Text(
                      'Urutkan ulang layer dinonaktifkan saat pencarian/filter aktif.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
                const Divider(),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: <Widget>[
                      if (widget.controller.photos.isNotEmpty)
                        ListTile(
                          leading: const Icon(Icons.photo_camera_outlined),
                          title: Text(
                            'Hasil Geotagging (${widget.controller.photos.length})',
                          ),
                          subtitle: const Text('Lihat foto dan detail lokasi'),
                          onTap: _showGeotagPhotos,
                        ),
                      if (orphanLayers.isNotEmpty) ...<Widget>[
                        const Padding(
                          padding:
                              EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                          child: Text(
                            'Tanpa Folder',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.black54,
                            ),
                          ),
                        ),
                        ...orphanLayers.map(
                          (l) => _buildLayerTile(l, isFiltering),
                        ),
                      ],
                      ...rootFolders.map(
                        (f) => _buildFolderBranch(
                          folder: f,
                          allFolders: folders,
                          filteredLayers: layers,
                          userId: userId,
                          isFiltering: isFiltering,
                          depth: 0,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildFolderBranch({
    required FolderModel folder,
    required List<FolderModel> allFolders,
    required List<LayerModel> filteredLayers,
    required String userId,
    required bool isFiltering,
    required int depth,
  }) {
    final List<FolderModel> subFolders =
        allFolders.where((f) => f.parentId == folder.id).toList();
    final List<LayerModel> folderLayers =
        filteredLayers.where((l) => l.folderId == folder.id).toList();

    return ExpansionTile(
      initiallyExpanded: true,
      tilePadding: EdgeInsets.only(left: 12.0 + depth * 12.0, right: 8),
      leading: const Icon(Icons.folder, color: Colors.amber),
      title: Text(
        folder.name,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      trailing: PopupMenuButton<String>(
        onSelected: (action) async {
          switch (action) {
            case 'add_layer':
              await _showCreateLayerDialog(folderId: folder.id);
            case 'add_subfolder':
              await _showCreateFolderDialog(parentId: folder.id);
            case 'duplicate':
              await widget.controller.duplicateFolder(folder.id, userId);
            case 'move':
              await _showMoveFolderDialog(folder);
            case 'delete':
              await _softDeleteFolder(folder);
          }
        },
        itemBuilder: (_) => const <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
            value: 'add_layer',
            child: Text('Tambah Layer di Sini'),
          ),
          PopupMenuItem<String>(
            value: 'add_subfolder',
            child: Text('Tambah Subfolder'),
          ),
          PopupMenuItem<String>(
            value: 'duplicate',
            child: Text('Duplikat Struktur Folder'),
          ),
          PopupMenuItem<String>(
            value: 'move',
            child: Text('Pindahkan Folder'),
          ),
          PopupMenuItem<String>(
            value: 'delete',
            child: Text('Hapus ke Recycle Bin'),
          ),
        ],
      ),
      children: <Widget>[
        ...folderLayers.map((l) => _buildLayerTile(l, isFiltering)),
        ...subFolders.map(
          (sub) => _buildFolderBranch(
            folder: sub,
            allFolders: allFolders,
            filteredLayers: filteredLayers,
            userId: userId,
            isFiltering: isFiltering,
            depth: depth + 1,
          ),
        ),
      ],
    );
  }

  Widget _buildLayerTile(LayerModel layer, bool isFiltering) {
    final bool isActive = widget.controller.activeLayerId == layer.id;
    final Color layerColor = _parseHexColor(layer.colorHex);

    return ListTile(
      selected: isActive,
      leading: Container(
        width: 16,
        height: 16,
        decoration: BoxDecoration(
          color: layerColor.withValues(alpha: layer.opacity),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.black26),
        ),
      ),
      title: Text(layer.name),
      subtitle: Text(
          '${layer.geometryType} • Opasitas ${(layer.opacity * 100).round()}%'),
      onLongPress: () => _showLayerFeatures(layer),
      onTap: () {
        widget.controller.setActiveLayer(layer.id);
        _openLayerProperties(layer);
      },
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          IconButton(
            tooltip: layer.isVisible ? 'Sembunyikan' : 'Tampilkan',
            icon: Icon(
              layer.isVisible ? Icons.visibility : Icons.visibility_off,
            ),
            onPressed: () => widget.controller
                .toggleLayerVisibility(layer.id, !layer.isVisible),
          ),
          if (!isFiltering)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (v) async {
                if (v == 'up') {
                  await widget.controller.moveLayerOrder(layer.id, -1);
                } else if (v == 'down') {
                  await widget.controller.moveLayerOrder(layer.id, 1);
                } else if (v == 'props') {
                  _openLayerProperties(layer);
                }
              },
              itemBuilder: (_) => const <PopupMenuEntry<String>>[
                PopupMenuItem<String>(value: 'up', child: Text('Geser Naik')),
                PopupMenuItem<String>(
                  value: 'down',
                  child: Text('Geser Turun'),
                ),
                PopupMenuItem<String>(
                  value: 'props',
                  child: Text('Properti Layer'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  static Color _parseHexColor(String hex) {
    final String clean = hex.replaceAll('#', '');
    if (clean.length == 6) {
      return Color(int.parse('FF$clean', radix: 16));
    }
    return const Color(0xFF2E7D32);
  }

  Future<void> _showLayerFeatures(LayerModel layer) async {
    final List<FeatureModel> features = widget.controller.visibleFeatures
        .where((feature) => feature.layerId == layer.id)
        .toList();
    if (features.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Layer ini belum memiliki fitur.')),
      );
      return;
    }

    final String userId = AppScope.of(context).currentUser?.id ?? 'local';
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            ListTile(
              title: Text(layer.name),
              subtitle: const Text('Tekan lama pada fitur untuk membuka aksi'),
            ),
            ...features.map(
              (feature) => ListTile(
                leading: const Icon(Icons.pentagon_outlined),
                title: Text(feature.name),
                subtitle: Text(feature.geometryType),
                onTap: () {
                  Navigator.pop(context);
                  FeatureAttributeSheet.show(
                    this.context,
                    feature: feature,
                    userId: userId,
                    onChanged: widget.controller.reloadCurrentProject,
                  );
                },
                onLongPress: () {
                  Navigator.pop(context);
                  FeatureActionSheet.show(
                    this.context,
                    feature: feature,
                    onChanged: widget.controller.reloadCurrentProject,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showGeotagPhotos() async {
    final List<PhotoModel> photos = widget.controller.photos;
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            const ListTile(title: Text('Hasil Geotagging')),
            ...photos.map(
              (photo) => ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text(
                  photo.caption.isEmpty ? 'Foto geotag' : photo.caption,
                ),
                subtitle: Text(
                  '${photo.createdAt}\n${photo.latitude?.toStringAsFixed(6) ?? '-'}, ${photo.longitude?.toStringAsFixed(6) ?? '-'} • Akurasi ${photo.accuracyMeters?.toStringAsFixed(1) ?? '-'} m',
                ),
                isThreeLine: true,
                onLongPress: () {
                  Navigator.pop(context);
                  _showPhotoDetails(photo);
                },
                onTap: () {
                  Navigator.pop(context);
                  _showPhotoDetails(photo);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPhotoDetails(PhotoModel photo) async {
    if (!mounted) return;
    final File image = File(photo.localPath);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (image.existsSync())
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    image,
                    width: double.infinity,
                    height: 260,
                    fit: BoxFit.cover,
                  ),
                )
              else
                const Text('File foto tidak ditemukan.'),
              const SizedBox(height: 12),
              Text(photo.caption.isEmpty ? 'Foto geotag' : photo.caption),
              Text('Waktu: ${photo.createdAt}'),
              Text(
                'Koordinat: ${photo.latitude?.toStringAsFixed(6) ?? '-'}, ${photo.longitude?.toStringAsFixed(6) ?? '-'}',
              ),
              Text(
                'Elevasi: ${photo.altitudeMeters?.toStringAsFixed(1) ?? '-'} m • Akurasi: ${photo.accuracyMeters?.toStringAsFixed(1) ?? '-'} m',
              ),
              Text('Path: ${photo.localPath}'),
            ],
          ),
        ),
      ),
    );
  }
}

class _LayerPropertiesSheet extends StatefulWidget {
  const _LayerPropertiesSheet({
    required this.layer,
    required this.controller,
    required this.onDelete,
  });

  final LayerModel layer;
  final WorkspaceController controller;
  final VoidCallback onDelete;

  @override
  State<_LayerPropertiesSheet> createState() => _LayerPropertiesSheetState();
}

class _LayerPropertiesSheetState extends State<_LayerPropertiesSheet> {
  late double _opacity;
  late String _colorHex;

  static const List<String> _palette = <String>[
    '#2E7D32',
    '#1565C0',
    '#EF6C00',
    '#C62828',
    '#6A1B9A',
    '#00838F',
  ];

  @override
  void initState() {
    super.initState();
    _opacity = widget.layer.opacity;
    _colorHex = widget.layer.colorHex;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Properti Layer: ${widget.layer.name}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text('Opasitas: ${(_opacity * 100).round()}%'),
            Slider(
              value: _opacity,
              min: 0.1,
              max: 1.0,
              divisions: 9,
              onChanged: (val) {
                setState(() => _opacity = val);
                widget.controller.previewLayerOpacity(widget.layer.id, val);
              },
              onChangeEnd: (val) {
                widget.controller.persistLayerOpacity(widget.layer.id, val);
              },
            ),
            const SizedBox(height: 8),
            const Text('Warna Simbologi'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: _palette.map((hex) {
                final Color c = Color(
                  int.parse('FF${hex.replaceAll('#', '')}', radix: 16),
                );
                final bool selected = _colorHex.toUpperCase() == hex;
                return InkWell(
                  onTap: () async {
                    setState(() => _colorHex = hex);
                    await FolderLayerRepository.instance.updateLayerStyle(
                      layerId: widget.layer.id,
                      colorHex: hex,
                    );
                    await widget.controller.reloadCurrentProject();
                  },
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? Colors.black : Colors.white,
                        width: selected ? 3 : 1,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onDelete();
                },
                icon: const Icon(Icons.delete_outline, color: Colors.red),
                label: const Text(
                  'Hapus Layer ke Recycle Bin',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.label,
    this.initialValue = '',
  });

  final String title;
  final String label;
  final String initialValue;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.label,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}

class _CreateLayerDialog extends StatefulWidget {
  const _CreateLayerDialog();

  @override
  State<_CreateLayerDialog> createState() => _CreateLayerDialogState();
}

class _CreateLayerDialogState extends State<_CreateLayerDialog> {
  final TextEditingController _nameController = TextEditingController();
  String _geometryType = 'Point';
  final String _colorHex = '#2E7D32';

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Buat Layer Baru'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Nama Layer',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            const Text('Tipe Geometri'),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'Point', label: Text('Titik')),
                ButtonSegment<String>(
                    value: 'LineString', label: Text('Garis')),
                ButtonSegment<String>(value: 'Polygon', label: Text('Poligon')),
              ],
              selected: <String>{_geometryType},
              onSelectionChanged: (s) =>
                  setState(() => _geometryType = s.first),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () {
            final String name = _nameController.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop((
              name: name,
              geometryType: _geometryType,
              colorHex: _colorHex,
            ));
          },
          child: const Text('Buat'),
        ),
      ],
    );
  }
}
