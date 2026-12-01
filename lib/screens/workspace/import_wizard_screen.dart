import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/utils/crs_helper.dart';
import '../../data/services/import_export_service.dart';

class ImportWizardScreen extends StatefulWidget {
  const ImportWizardScreen({
    super.key,
    required this.projectId,
    required this.userId,
    required this.onImported,
  });

  final String projectId;
  final String userId;
  final Future<void> Function() onImported;

  @override
  State<ImportWizardScreen> createState() => _ImportWizardScreenState();
}

class _ImportWizardScreenState extends State<ImportWizardScreen> {
  String? _filePath;
  ImportFileFormat? _format;
  String _sourceCrsCode = 'EPSG:4326';
  DuplicateResolutionMode _duplicateMode =
      DuplicateResolutionMode.skipDuplicates;
  final TextEditingController _layerNameCtrl = TextEditingController();
  ImportPreviewSummary? _preview;
  ImportProgressUpdate? _progress;
  bool _busy = false;

  @override
  void dispose() {
    _layerNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final PlatformFile? picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: <String>[
        'geojson',
        'json',
        'kml',
        'kmz',
        'csv',
        'gpx',
        'zip',
        'gpkg',
        'tif',
        'tiff',
      ],
    );
    final String? path = picked?.path;
    if (path == null) return;

    final ImportFileFormat? detected =
        ImportExportService.detectFormatFromPath(path);
    if (detected == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Format berkas tidak didukung.')),
      );
      return;
    }

    setState(() {
      _filePath = path;
      _format = detected;
      _preview = null;
      _progress = null;
    });
    await _runPreview();
  }

  Future<void> _runPreview() async {
    if (_filePath == null || _format == null) return;
    setState(() {
      _busy = true;
      _preview = null;
    });
    try {
      final ImportPreviewSummary summary =
          await ImportExportService.prepareImportPreview(
        filePath: _filePath!,
        format: _format!,
        projectId: widget.projectId,
        sourceCrsCode: _sourceCrsCode,
        onProgress: (u) {
          if (mounted) setState(() => _progress = u);
        },
      );
      if (!mounted) return;
      setState(() => _preview = summary);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memproses file: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commit() async {
    final ImportPreviewSummary? preview = _preview;
    if (preview == null || preview.validItems.isEmpty) return;

    setState(() => _busy = true);
    try {
      final ImportCommitResult res = await ImportExportService.commitImport(
        preview: preview,
        projectId: widget.projectId,
        userId: widget.userId,
        duplicateMode: _duplicateMode,
        newLayerName: _layerNameCtrl.text.trim().isEmpty
            ? null
            : _layerNameCtrl.text.trim(),
        onProgress: (u) {
          if (mounted) setState(() => _progress = u);
        },
      );
      await widget.onImported();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impor ke "${res.targetLayerName}": +${res.insertedCount} baru, ${res.updatedCount} diperbarui, ${res.skippedDuplicateCount} duplikat dilewati.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan impor: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSourceCrs() async {
    final String? chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: CrsHelper.supportedCrs
            .map(
              (c) => ListTile(
                title: Text(c.code),
                subtitle: Text(c.name),
                trailing: _sourceCrsCode == c.code
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () => Navigator.of(ctx).pop(c.code),
              ),
            )
            .toList(),
      ),
    );
    if (chosen == null || chosen == _sourceCrsCode) return;
    setState(() => _sourceCrsCode = chosen);
    if (_filePath != null) await _runPreview();
  }

  @override
  Widget build(BuildContext context) {
    final ImportPreviewSummary? preview = _preview;

    return Scaffold(
      appBar: AppBar(title: const Text('Impor Data Spasial')),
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
                    '1. Pilih Berkas & CRS Sumber',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _filePath ?? 'Belum ada berkas dipilih',
                    style: const TextStyle(fontSize: 13, color: Colors.black54),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('CRS Sumber File'),
                    subtitle: Text(_sourceCrsCode),
                    trailing: const Icon(Icons.arrow_drop_down),
                    onTap: _busy ? null : _pickSourceCrs,
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _pickFile,
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Pilih File Spasial'),
                  ),
                ],
              ),
            ),
          ),
          if (_progress != null) ...<Widget>[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress!.fraction),
            const SizedBox(height: 4),
            Text(_progress!.stageLabel),
          ],
          if (preview != null) ...<Widget>[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      '2. Pratinjau & Penanganan Duplikat',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 8),
                    Text('Format: ${preview.format.name.toUpperCase()}'),
                    Text('CRS Efektif: ${preview.effectiveSourceCrs}'),
                    if (preview.detectedPrjInfo != null)
                      Text('Info .PRJ: ${preview.detectedPrjInfo}'),
                    Text('Total Mentah: ${preview.totalRawFeatures}'),
                    Text('Valid: ${preview.validItems.length}'),
                    Text('Tidak Valid: ${preview.invalidCount}'),
                    Text(
                      'Duplikat Database: ${preview.existingDuplicateCount} • Duplikat Internal File: ${preview.intraFileDuplicateCount}',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _layerNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nama Layer Baru (opsional)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('Mode Penanganan Duplikat'),
                    const SizedBox(height: 6),
                    SegmentedButton<DuplicateResolutionMode>(
                      segments: const <ButtonSegment<DuplicateResolutionMode>>[
                        ButtonSegment<DuplicateResolutionMode>(
                          value: DuplicateResolutionMode.skipDuplicates,
                          label: Text('Lewati'),
                        ),
                        ButtonSegment<DuplicateResolutionMode>(
                          value: DuplicateResolutionMode.updateExisting,
                          label: Text('Perbarui'),
                        ),
                        ButtonSegment<DuplicateResolutionMode>(
                          value: DuplicateResolutionMode.keepAll,
                          label: Text('Simpan Semua'),
                        ),
                      ],
                      selected: <DuplicateResolutionMode>{_duplicateMode},
                      onSelectionChanged: (s) =>
                          setState(() => _duplicateMode = s.first),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed:
                            (_busy || preview.validItems.isEmpty) ? null : _commit,
                        icon: const Icon(Icons.check_circle_outline),
                        label: Text(
                          _busy ? 'Menyimpan...' : 'Konfirmasi & Simpan ke Layer',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
