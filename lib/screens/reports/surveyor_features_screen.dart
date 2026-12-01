import 'package:flutter/material.dart';

import '../../data/services/report_export_service.dart';

class SurveyorFeaturesScreen extends StatefulWidget {
  const SurveyorFeaturesScreen({
    super.key,
    required this.projectId,
    required this.projectName,
    required this.surveyorName,
    required this.userId,
    required this.dateFromUtc,
    required this.dateToUtc,
  });

  final String projectId;
  final String projectName;
  final String surveyorName;
  final String userId;
  final String? dateFromUtc;
  final String? dateToUtc;

  @override
  State<SurveyorFeaturesScreen> createState() => _SurveyorFeaturesScreenState();
}

class _SurveyorFeaturesScreenState extends State<SurveyorFeaturesScreen> {
  List<Map<String, Object?>> _features = <Map<String, Object?>>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<Map<String, Object?>> features =
          await ReportExportService.queryFilteredFeatures(
        ReportFilterCriteria(
          projectId: widget.projectId,
          projectName: widget.projectName,
          createdBy: widget.userId,
          dateFromUtc: widget.dateFromUtc,
          dateToUtc: widget.dateToUtc,
        ),
      );
      if (!mounted) return;
      setState(() {
        _features = features;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Daftar fitur gagal dimuat: $error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Fitur • ${widget.surveyorName}')),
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
                          onPressed: _load,
                          child: const Text('Coba Lagi'),
                        ),
                      ],
                    ),
                  ),
                )
              : _features.isEmpty
                  ? const Center(
                      child: Text('Belum ada fitur pada filter ini.'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: _features.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 4),
                      itemBuilder: (context, index) {
                        final Map<String, Object?> feature = _features[index];
                        return Card(
                          child: ListTile(
                            minTileHeight: 64,
                            leading: const Icon(Icons.place_outlined),
                            title: Text(feature['name'] as String? ?? 'Fitur'),
                            subtitle: Text(
                              '${feature['geometry_type']} • ${feature['created_at']}',
                            ),
                          ),
                        );
                      },
                    ),
    );
  }
}
