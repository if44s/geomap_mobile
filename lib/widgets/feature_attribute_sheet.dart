import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../core/utils/geo_math.dart';
import '../data/models/feature_model.dart';
import '../data/models/folder_model.dart';
import '../data/models/photo_model.dart';
import '../data/repositories/feature_repository.dart';
import '../data/repositories/folder_layer_repository.dart';
import '../data/repositories/photo_repository.dart';
import '../data/sync/app_state.dart';
import '../screens/data/feature_version_history_screen.dart';

class FeatureAttributeSheet {
  static Future<void> show(
    BuildContext context, {
    required FeatureModel feature,
    required String userId,
    required Future<void> Function() onChanged,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FeatureAttributeBody(
        feature: feature,
        userId: userId,
        onChanged: onChanged,
      ),
    );
  }
}

class _FeatureAttributeBody extends StatefulWidget {
  const _FeatureAttributeBody({
    required this.feature,
    required this.userId,
    required this.onChanged,
  });

  final FeatureModel feature;
  final String userId;
  final Future<void> Function() onChanged;

  @override
  State<_FeatureAttributeBody> createState() => _FeatureAttributeBodyState();
}

class _FeatureAttributeBodyState extends State<_FeatureAttributeBody> {
  late final TextEditingController _nameController;
  late final TextEditingController _categoryController;
  late final TextEditingController _conditionController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _notesController;
  late Map<String, dynamic> _attributes;
  List<PhotoModel> _photos = <PhotoModel>[];
  List<FolderModel> _folders = <FolderModel>[];
  String? _folderId;
  String _surveyorName = 'Tidak diketahui';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.feature.name);
    Map<String, dynamic> parsed = <String, dynamic>{};
    try {
      parsed =
          jsonDecode(widget.feature.attributesJson) as Map<String, dynamic>;
    } catch (_) {}
    _attributes = parsed;
    _categoryController = TextEditingController(
      text: _attributes['kategori']?.toString() ?? '',
    );
    _conditionController = TextEditingController(
      text: _attributes['kondisi']?.toString() ?? '',
    );
    _descriptionController = TextEditingController(
      text: _attributes['deskripsi']?.toString() ?? '',
    );
    _notesController = TextEditingController(
      text: _attributes['catatan']?.toString() ?? '',
    );
    _folderId = widget.feature.folderId;
    _loadDetails();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _categoryController.dispose();
    _conditionController.dispose();
    _descriptionController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _loadDetails() async {
    final List<PhotoModel> photos = await PhotoRepository.instance.listPhotos(
      widget.feature.projectId,
      featureId: widget.feature.id,
    );
    final List<FolderModel> folders =
        await FolderLayerRepository.instance.listActiveFolders(
      widget.feature.projectId,
    );
    final String surveyorName = await PhotoRepository.instance.findCreatorName(
      widget.feature.projectId,
      widget.feature.createdBy,
    );
    if (!mounted) return;
    setState(() {
      _photos = photos;
      _folders = folders;
      _surveyorName = surveyorName;
    });
  }

  Future<void> _capturePhoto() async {
    final XFile? file = await ImagePicker()
        .pickImage(source: ImageSource.camera, imageQuality: 85);
    if (file == null) return;
    if (!mounted) return;
    final AppState appState = AppScope.of(context);
    final gps = appState.workspaceController.gpsNotifier.value;

    await PhotoRepository.instance.addPhoto(
      projectId: widget.feature.projectId,
      featureId: widget.feature.id,
      localPath: file.path,
      latitude: gps?.latitude,
      longitude: gps?.longitude,
      accuracyMeters: gps?.accuracyMeters,
      caption: 'Foto fitur ${widget.feature.name}',
      userId: widget.userId,
    );
    if (!mounted) return;
    await _loadDetails();
  }

  Future<void> _save() async {
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nama fitur wajib diisi.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final AppState appState = AppScope.of(context);
      final Map<String, dynamic> updatedAttrs = <String, dynamic>{
        ..._attributes,
        'kategori': _categoryController.text.trim(),
        'kondisi': _conditionController.text.trim(),
        'deskripsi': _descriptionController.text.trim(),
        'catatan': _notesController.text.trim(),
      };
      final String encodedAttrs = jsonEncode(updatedAttrs);
      final String nextName = _nameController.text.trim();

      await FeatureRepository.instance.updateFeature(
        featureId: widget.feature.id,
        name: nextName,
        geometryJson: widget.feature.geometryJson,
        attributesJson: encodedAttrs,
        folderId: _folderId,
        userId: widget.userId,
      );

      final FeatureModel mutated = FeatureModel(
        id: widget.feature.id,
        projectId: widget.feature.projectId,
        layerId: widget.feature.layerId,
        folderId: _folderId,
        name: nextName,
        geometryType: widget.feature.geometryType,
        geometryJson: widget.feature.geometryJson,
        attributesJson: encodedAttrs,
        syncStatus: 'pending_sync',
        version: widget.feature.version + 1,
        createdBy: widget.feature.createdBy,
        updatedBy: widget.userId,
        createdAt: widget.feature.createdAt,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      );

      await appState.syncEngine.recordFeatureMutation(
        feature: mutated,
        operation: 'upsert',
        userId: widget.userId,
        summary: 'Perbarui atribut fitur',
      );
      await widget.onChanged();
      if (!mounted) return;
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _splitPolygonQuick() async {
    if (widget.feature.geometryType != 'Polygon') return;
    final Map<String, dynamic> geo =
        jsonDecode(widget.feature.geometryJson) as Map<String, dynamic>;
    final List<dynamic> ringRaw =
        (geo['coordinates'] as List<dynamic>).first as List<dynamic>;
    final List<LatLng> ring = ringRaw
        .map(
          (c) => LatLng(
              ((c as List)[1] as num).toDouble(), (c[0] as num).toDouble()),
        )
        .toList();
    if (ring.length < 4) return;
    final LatLng p0 = ring.first;
    final LatLng pMid = ring[ring.length ~/ 2];

    await FeatureRepository.instance.splitPolygonInTransaction(
      sourcePolygon: widget.feature,
      cutLine: <LatLng>[p0, pMid],
      userId: widget.userId,
    );
    await widget.onChanged();
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Poligon berhasil dibagi dua.')),
    );
  }

  Future<void> _softDelete() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Hapus "${widget.feature.name}"?'),
        content: const Text(
          'Fitur akan dipindahkan ke Recycle Bin dan masih dapat dipulihkan.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    if (!mounted) return;
    final AppState appState = AppScope.of(context);

    await FeatureRepository.instance.softDeleteFeature(
      featureId: widget.feature.id,
      userId: widget.userId,
      reason: 'Dihapus dari panel atribut peta',
    );
    await appState.syncEngine.refreshCounters(widget.feature.projectId);
    await widget.onChanged();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  String _geometrySummary(AppState appState) {
    try {
      final Map<String, dynamic> geo =
          jsonDecode(widget.feature.geometryJson) as Map<String, dynamic>;
      final String t = geo['type'] as String? ?? widget.feature.geometryType;
      if (t == 'LineString') {
        final List<LatLng> pts = (geo['coordinates'] as List<dynamic>)
            .map(
              (c) => LatLng(
                ((c as List)[1] as num).toDouble(),
                (c[0] as num).toDouble(),
              ),
            )
            .toList();
        return 'Panjang: ${GeoMath.formatDistance(GeoMath.polylineLengthMeters(pts), appState.distanceUnit)}';
      }
      if (t == 'Polygon') {
        final List<LatLng> ring =
            ((geo['coordinates'] as List<dynamic>).first as List<dynamic>)
                .map(
                  (c) => LatLng(
                    ((c as List)[1] as num).toDouble(),
                    (c[0] as num).toDouble(),
                  ),
                )
                .toList();
        return 'Luas: ${GeoMath.formatArea(GeoMath.polygonAreaSqMeters(ring), appState.areaUnit)}';
      }
      if (t == 'Point') {
        final List<dynamic> coordinates = geo['coordinates'] as List<dynamic>;
        return 'Koordinat: ${(coordinates[1] as num).toDouble().toStringAsFixed(6)}, ${(coordinates[0] as num).toDouble().toStringAsFixed(6)}';
      }
    } catch (_) {}
    return 'Tipe: ${widget.feature.geometryType}';
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final String folderName =
        _folders.where((folder) => folder.id == _folderId).firstOrNull?.name ??
            'Tanpa Folder';
    final String category = _attributes['kategori']?.toString().trim() ?? '';

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Detail Fitur (v${widget.feature.version})',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => FeatureVersionHistoryScreen(
                          featureId: widget.feature.id,
                          featureName: widget.feature.name,
                          userId: widget.userId,
                          syncEngine: appState.syncEngine,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.history, size: 18),
                  label: const Text('Riwayat Versi'),
                ),
              ],
            ),
            Text(
              'Geometri: ${widget.feature.geometryType} • ${_geometrySummary(appState)}',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            Text('Folder: $folderName'),
            Text('Kategori: ${category.isEmpty ? '-' : category}'),
            Text('Surveyor: $_surveyorName'),
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Nama fitur *',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Folder tujuan',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            Wrap(
              spacing: 8,
              children: <Widget>[
                ChoiceChip(
                  label: const Text('Tanpa Folder'),
                  selected: _folderId == null,
                  onSelected: (_) => setState(() => _folderId = null),
                ),
                ..._folders.map(
                  (folder) => ChoiceChip(
                    label: Text(folder.name),
                    selected: _folderId == folder.id,
                    onSelected: (_) => setState(() => _folderId = folder.id),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _categoryController,
              decoration: const InputDecoration(
                labelText: 'Kategori',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _conditionController,
              decoration: const InputDecoration(
                labelText: 'Kondisi',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _descriptionController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Deskripsi',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notesController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Catatan',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Foto Geotag (${_photos.length})',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _capturePhoto,
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Ambil Foto'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                if (widget.feature.geometryType == 'Polygon')
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: OutlinedButton(
                      onPressed: _splitPolygonQuick,
                      child: const Text('Split'),
                    ),
                  ),
                OutlinedButton(
                  onPressed: _softDelete,
                  child: const Text(
                    'Hapus',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Menyimpan...' : 'Simpan'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
