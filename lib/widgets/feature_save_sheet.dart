import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/services/gps_service.dart';
import '../data/models/folder_model.dart';

class FeatureSaveDetails {
  const FeatureSaveDetails({
    required this.name,
    required this.folderId,
    required this.attributes,
    this.photoPath,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.altitudeMeters,
  });

  final String name;
  final String? folderId;
  final Map<String, String> attributes;
  final String? photoPath;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final double? altitudeMeters;
}

Future<FeatureSaveDetails?> showFeatureSaveSheet(
  BuildContext context, {
  required List<FolderModel> folders,
}) {
  return showModalBottomSheet<FeatureSaveDetails>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _FeatureSaveSheet(folders: folders),
  );
}

class _FeatureSaveSheet extends StatefulWidget {
  const _FeatureSaveSheet({required this.folders});

  final List<FolderModel> folders;

  @override
  State<_FeatureSaveSheet> createState() => _FeatureSaveSheetState();
}

class _FeatureSaveSheetState extends State<_FeatureSaveSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _categoryController = TextEditingController();
  final TextEditingController _conditionController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  XFile? _photo;
  GpsTelemetry? _gps;
  String? _folderId;

  @override
  void dispose() {
    _nameController.dispose();
    _categoryController.dispose();
    _conditionController.dispose();
    _descriptionController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _save() {
    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nama fitur wajib diisi.')),
      );
      return;
    }

    Navigator.of(context).pop(
      FeatureSaveDetails(
        name: name,
        folderId: _folderId,
        attributes: <String, String>{
          'kategori': _categoryController.text.trim(),
          'kondisi': _conditionController.text.trim(),
          'deskripsi': _descriptionController.text.trim(),
          'catatan': _notesController.text.trim(),
        },
        photoPath: _photo?.path,
        latitude: _gps?.latitude,
        longitude: _gps?.longitude,
        accuracyMeters: _gps?.accuracyMeters,
        altitudeMeters: _gps?.altitudeMeters,
      ),
    );
  }

  Future<void> _capturePhoto() async {
    try {
      final GpsTelemetry? gps = await GpsService.instance.getCurrentPosition();
      if (gps == null) {
        throw StateError('Lokasi GPS tidak tersedia untuk geotag.');
      }
      final XFile? photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (photo == null || !mounted) return;
      setState(() {
        _photo = photo;
        _gps = gps;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Foto geotag gagal diambil: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'Simpan Fitur',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameController,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Nama fitur *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _capturePhoto,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: Text(
                  _photo == null
                      ? 'Ambil Foto Geotag'
                      : 'Foto Geotag siap • akurasi ${_gps!.accuracyMeters.toStringAsFixed(1)} m',
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Folder tujuan',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  ChoiceChip(
                    label: const Text('Tanpa Folder'),
                    selected: _folderId == null,
                    onSelected: (_) => setState(() => _folderId = null),
                  ),
                  ...widget.folders.map(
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
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Kategori',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _conditionController,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Kondisi',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descriptionController,
                maxLines: 2,
                textInputAction: TextInputAction.next,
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
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _save,
                child: const Text('Simpan Fitur'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
