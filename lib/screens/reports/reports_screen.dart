import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/utils/geo_math.dart';
import '../../data/services/report_export_service.dart';
import '../../data/services/import_export_service.dart';
import '../../data/sync/app_state.dart';
import 'surveyor_features_screen.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({
    super.key,
    required this.projectId,
    required this.projectName,
    this.createdBy,
  });

  final String projectId;
  final String projectName;
  final String? createdBy;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  SurveyReportData? _report;
  String? _selectedUserId;
  DateTimeRange? _dateRange;
  bool _loading = true;
  bool _exporting = false;
  String? _error;

  ReportFilterCriteria _buildFilter() {
    final DateTime? start = _dateRange?.start;
    final DateTime? end = _dateRange?.end;
    final DateTime? endOfDay = end == null
        ? null
        : DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    return ReportFilterCriteria(
      projectId: widget.projectId,
      projectName: widget.projectName,
      createdBy: widget.createdBy ?? _selectedUserId,
      dateFromUtc: start?.toUtc().toIso8601String(),
      dateToUtc: endOfDay?.toUtc().toIso8601String(),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final SurveyReportData report =
          await ReportExportService.loadSurveyReport(_buildFilter());
      if (!mounted) return;
      setState(() {
        _report = report;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Rekap gagal dimuat: $error';
        _loading = false;
      });
    }
  }

  Future<void> _chooseDateRange() async {
    final DateTime now = DateTime.now();
    final DateTimeRange? selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1),
      initialDateRange: _dateRange,
      helpText: 'Pilih rentang tanggal survei',
      cancelText: 'Batal',
      confirmText: 'Terapkan',
    );
    if (selected == null || !mounted) return;
    setState(() => _dateRange = selected);
    await _loadReport();
  }

  Future<void> _export(bool asPdf) async {
    setState(() => _exporting = true);
    try {
      final ReportFilterCriteria filter = _buildFilter();
      final String path = asPdf
          ? await ReportExportService.exportPdf(filter)
          : await ReportExportService.exportExcel(filter);
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(files: <XFile>[XFile(path)]));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ekspor rekap gagal: $error')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportGeotagPng() async {
    setState(() => _exporting = true);
    try {
      final String path =
          await ReportExportService.exportGeotagPng(_buildFilter());
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(files: <XFile>[XFile(path)]),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ekspor PNG geotag gagal: $error')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _chooseSpatialExport() async {
    const List<(String, ExportFileFormat)> formats =
        <(String, ExportFileFormat)>[
      ('GeoJSON', ExportFileFormat.geojson),
      ('KML', ExportFileFormat.kml),
      ('Shapefile (ZIP)', ExportFileFormat.shapefileZip),
      ('GeoPackage', ExportFileFormat.geopackage),
    ];
    final ExportFileFormat? format =
        await showModalBottomSheet<ExportFileFormat>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            const ListTile(title: Text('Format ekspor fitur')),
            ...formats.map(
              (entry) => ListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: Text(entry.$1),
                onTap: () => Navigator.pop(context, entry.$2),
              ),
            ),
          ],
        ),
      ),
    );
    if (format == null || !mounted) return;

    setState(() => _exporting = true);
    try {
      final ReportFilterCriteria filter = _buildFilter();
      final List<Map<String, Object?>> rows =
          await ReportExportService.queryFilteredFeatures(filter);
      if (rows.isEmpty) throw StateError('Tidak ada fitur pada filter ini.');
      final String path = await ImportExportService.exportFeatures(
        projectId: filter.projectId,
        projectName: filter.projectName,
        layerIds: rows.map((row) => row['layer_id'] as String).toSet().toList(),
        featureIds: rows.map((row) => row['id'] as String).toList(),
        format: format,
        targetCrsCode: 'EPSG:4326',
        outputDirectory: (await getApplicationDocumentsDirectory()).path,
      );
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(files: <XFile>[XFile(path)]),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ekspor fitur gagal: $error')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _openSurveyorFeatures(SurveyorReportSummary surveyor) {
    final ReportFilterCriteria filter = _buildFilter();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SurveyorFeaturesScreen(
          projectId: widget.projectId,
          projectName: widget.projectName,
          surveyorName: surveyor.fullName,
          userId: surveyor.userId,
          dateFromUtc: filter.dateFromUtc,
          dateToUtc: filter.dateToUtc,
        ),
      ),
    );
  }

  String _dateRangeLabel() {
    if (_dateRange == null) return 'Semua tanggal';
    return '${_formatDate(_dateRange!.start)} – ${_formatDate(_dateRange!.end)}';
  }

  static String _formatDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  @override
  Widget build(BuildContext context) {
    final bool canFilterUsers = widget.createdBy == null;
    final AppState appState = AppScope.of(context);
    final SurveyReportData? report = _report;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Rekap Hasil Survei'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Muat ulang rekap',
            onPressed: _loading ? null : _loadReport,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _loadReport,
                          child: const Text('Coba Lagi'),
                        ),
                      ],
                    ),
                  ),
                )
              : report == null
                  ? const Center(child: Text('Rekap belum tersedia.'))
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: <Widget>[
                        Card(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              ListTile(
                                leading: const Icon(Icons.date_range),
                                title: const Text('Rentang Tanggal'),
                                subtitle: Text(_dateRangeLabel()),
                                trailing: _dateRange == null
                                    ? null
                                    : IconButton(
                                        tooltip: 'Hapus filter tanggal',
                                        onPressed: () async {
                                          setState(() => _dateRange = null);
                                          await _loadReport();
                                        },
                                        icon: const Icon(Icons.close),
                                      ),
                                onTap: _chooseDateRange,
                              ),
                              if (canFilterUsers &&
                                  report.surveyors.isNotEmpty) ...<Widget>[
                                const Divider(height: 1),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      const Text('Filter Username'),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        children: <Widget>[
                                          ChoiceChip(
                                            label: const Text('Semua'),
                                            selected: _selectedUserId == null,
                                            onSelected: (_) async {
                                              setState(
                                                () => _selectedUserId = null,
                                              );
                                              await _loadReport();
                                            },
                                          ),
                                          ...report.surveyors.map(
                                            (surveyor) => ChoiceChip(
                                              label: Text(
                                                '@${surveyor.username}',
                                              ),
                                              selected: _selectedUserId ==
                                                  surveyor.userId,
                                              onSelected: (_) async {
                                                setState(
                                                  () => _selectedUserId =
                                                      surveyor.userId,
                                                );
                                                await _loadReport();
                                              },
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          widget.projectName,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: <Widget>[
                            _SummaryCard(
                              label: 'Total Fitur',
                              value: report.featureCount.toString(),
                              icon: Icons.place_outlined,
                            ),
                            _SummaryCard(
                              label: 'Poligon • ${report.polygonCount}',
                              value: GeoMath.formatArea(
                                report.polygonAreaSqMeters,
                                appState.areaUnit,
                              ),
                              icon: Icons.pentagon_outlined,
                            ),
                            _SummaryCard(
                              label: 'Garis • ${report.lineCount}',
                              value: GeoMath.formatDistance(
                                report.lineLengthMeters,
                                appState.distanceUnit,
                              ),
                              icon: Icons.show_chart,
                            ),
                            _SummaryCard(
                              label: 'Titik',
                              value: report.pointCount.toString(),
                              icon: Icons.location_on_outlined,
                            ),
                            _SummaryCard(
                              label: 'Foto Geotag',
                              value: report.photoCount.toString(),
                              icon: Icons.photo_camera_outlined,
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'Rekap per Username',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        if (report.surveyors.isEmpty)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child:
                                  Text('Belum ada aktivitas pada filter ini.'),
                            ),
                          )
                        else
                          Card(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                columns: const <DataColumn>[
                                  DataColumn(label: Text('Nama / Username')),
                                  DataColumn(label: Text('Wilayah Kerja')),
                                  DataColumn(label: Text('Titik')),
                                  DataColumn(label: Text('Garis')),
                                  DataColumn(label: Text('Poligon')),
                                  DataColumn(label: Text('Luas')),
                                  DataColumn(label: Text('Panjang')),
                                  DataColumn(label: Text('Foto')),
                                  DataColumn(label: Text('Aktivitas Terakhir')),
                                ],
                                rows: report.surveyors
                                    .map(
                                      (surveyor) => DataRow(
                                        onSelectChanged: (_) =>
                                            _openSurveyorFeatures(surveyor),
                                        cells: <DataCell>[
                                          DataCell(
                                            Text(
                                              '${surveyor.fullName}\n@${surveyor.username}',
                                            ),
                                          ),
                                          DataCell(Text(surveyor.workArea)),
                                          DataCell(
                                            Text(
                                              surveyor.pointCount.toString(),
                                            ),
                                          ),
                                          DataCell(
                                            Text(surveyor.lineCount.toString()),
                                          ),
                                          DataCell(
                                            Text(
                                              surveyor.polygonCount.toString(),
                                            ),
                                          ),
                                          DataCell(
                                            Text(
                                              GeoMath.formatArea(
                                                surveyor.polygonAreaSqMeters,
                                                appState.areaUnit,
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            Text(
                                              GeoMath.formatDistance(
                                                surveyor.lineLengthMeters,
                                                appState.distanceUnit,
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            Text(
                                                surveyor.photoCount.toString()),
                                          ),
                                          DataCell(
                                            Text(
                                              surveyor.lastActivityUtc ?? '-',
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _exporting ? null : () => _export(true),
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('Ekspor Rekap PDF'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _exporting ? null : () => _export(false),
                          icon: const Icon(Icons.table_view_outlined),
                          label: const Text(
                              'Ekspor Rekap + Atribut Poligon (Excel)'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _exporting ? null : _chooseSpatialExport,
                          icon: const Icon(Icons.map_outlined),
                          label:
                              const Text('Ekspor Fitur (KML / GeoJSON / SHP)'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _exporting ? null : _exportGeotagPng,
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('Ekspor Hasil Geotag (PNG)'),
                        ),
                        if (_exporting)
                          const Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: LinearProgressIndicator(),
                          ),
                      ],
                    ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final double width = (MediaQuery.sizeOf(context).width - 40) / 2;
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 8),
              Text(label, style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 4),
              Text(value, style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
        ),
      ),
    );
  }
}
