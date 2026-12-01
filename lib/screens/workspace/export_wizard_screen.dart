import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/utils/crs_helper.dart';
import '../../data/models/layer_model.dart';
import '../../data/services/import_export_service.dart';
import '../../data/repositories/backup_repository.dart';
import '../../data/sync/app_state.dart';

class ExportWizardScreen extends StatefulWidget {
  const ExportWizardScreen({
    super.key,
    required this.projectId,
    required this.projectName,
    required this.projectCrsCode,
    required this.layers,
  });

  final String projectId;
  final String projectName;
  final String projectCrsCode;
  final List<LayerModel> layers;

  @override
  State<ExportWizardScreen> createState() => _ExportWizardScreenState();
}

class _ExportWizardScreenState extends State<ExportWizardScreen> {
  late String _targetCrsCode;
  ExportFileFormat _format = ExportFileFormat.geojson;
  final Set<String> _selectedLayerIds = <String>{};
  bool _exporting = false;
  String? _lastExportedPath;

  Future<void> _runZipPackage() async {
    final AppState appState = AppScope.of(context);
    final user = appState.currentUser;
    if (user == null) return;
    setState(() => _exporting = true);
    try {
      final snapshot = await BackupRepository.instance.createBackup(
        projectId: widget.projectId,
        userId: user.id,
        centralizedAdminBackup: false,
      );
      if (!mounted) return;
      setState(() => _lastExportedPath = snapshot.filePath);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Paket ZIP dibuat: ${snapshot.featureCount} fitur dan ${snapshot.photoCount} foto.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Paket ZIP gagal dibuat: $error')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _targetCrsCode = widget.projectCrsCode;
    for (final LayerModel l in widget.layers) {
      if (l.isVisible) {
        _selectedLayerIds.add(l.id);
      }
    }
    if (_selectedLayerIds.isEmpty) {
      for (final LayerModel l in widget.layers) {
        _selectedLayerIds.add(l.id);
      }
    }
  }

  Future<void> _pickTargetCrs() async {
    final String? chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: CrsHelper.supportedCrs
            .map(
              (c) => ListTile(
                title: Text(c.code),
                subtitle: Text(c.name),
                trailing: _targetCrsCode == c.code
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () => Navigator.of(ctx).pop(c.code),
              ),
            )
            .toList(),
      ),
    );
    if (chosen != null) setState(() => _targetCrsCode = chosen);
  }

  Future<void> _runExport() async {
    if (_selectedLayerIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Pilih minimal satu layer untuk diekspor.')),
      );
      return;
    }

    setState(() => _exporting = true);
    try {
      final dir = await getApplicationDocumentsDirectory();
      final String outPath = await ImportExportService.exportFeatures(
        projectId: widget.projectId,
        projectName: widget.projectName,
        layerIds: _selectedLayerIds.toList(),
        format: _format,
        targetCrsCode: _targetCrsCode,
        outputDirectory: dir.path,
      );
      if (!mounted) return;
      setState(() => _lastExportedPath = outPath);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Berhasil diekspor: $outPath')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal ekspor: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ekspor Data Spasial')),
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
                    '1. Pilih Format Ekspor',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ExportFileFormat.values.map((f) {
                      return ChoiceChip(
                        label: Text(f.name.toUpperCase()),
                        selected: _format == f,
                        onSelected: (_) => setState(() => _format = f),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('CRS Tujuan Ekspor'),
                    subtitle: Text(_targetCrsCode),
                    trailing: const Icon(Icons.arrow_drop_down),
                    onTap: _pickTargetCrs,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    '2. Pilih Layer yang Diekspor',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 8),
                  ...widget.layers.map(
                    (l) => CheckboxListTile(
                      value: _selectedLayerIds.contains(l.id),
                      title: Text(l.name),
                      subtitle: Text(l.geometryType),
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            _selectedLayerIds.add(l.id);
                          } else {
                            _selectedLayerIds.remove(l.id);
                          }
                        });
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _exporting ? null : _runExport,
            icon: const Icon(Icons.file_download),
            label: Text(_exporting ? 'Mengekspor...' : 'Ekspor Sekarang'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _exporting ? null : _runZipPackage,
            icon: const Icon(Icons.folder_zip_outlined),
            label: const Text('Ekspor Paket ZIP'),
          ),
          if (_lastExportedPath != null) ...<Widget>[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => SharePlus.instance.share(
                ShareParams(files: <XFile>[XFile(_lastExportedPath!)]),
              ),
              icon: const Icon(Icons.share),
              label: const Text('Bagikan Berkas Hasil Ekspor'),
            ),
          ],
        ],
      ),
    );
  }
}
