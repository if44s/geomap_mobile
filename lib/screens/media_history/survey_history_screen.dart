import 'package:flutter/material.dart';

import '../../data/models/activity_log_model.dart';
import '../../data/repositories/activity_log_repository.dart';
import '../../data/sync/app_state.dart';

class SurveyHistoryScreen extends StatefulWidget {
  const SurveyHistoryScreen({super.key});

  @override
  State<SurveyHistoryScreen> createState() => _SurveyHistoryScreenState();
}

class _SurveyHistoryScreenState extends State<SurveyHistoryScreen> {
  List<ActivityLogModel> _logs = <ActivityLogModel>[];
  bool _loading = true;
  String? _loadedProjectId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final String? pid = AppScope.of(context).currentProject?.id;
    if (pid != null && pid != _loadedProjectId) {
      _loadedProjectId = pid;
      _load(pid);
    }
  }

  Future<void> _load(String projectId) async {
    setState(() => _loading = true);
    final List<ActivityLogModel> rows =
        await ActivityLogRepository.instance.listLogs(projectId);
    if (!mounted) return;
    setState(() {
      _logs = rows;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final String? pid = AppScope.of(context).currentProject?.id;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Riwayat Aktivitas Survei'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Muat Ulang',
            icon: const Icon(Icons.refresh),
            onPressed: pid == null ? null : () => _load(pid),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _logs.isEmpty
              ? const Center(child: Text('Belum ada catatan aktivitas proyek.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _logs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (ctx, i) {
                    final ActivityLogModel log = _logs[i];
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.history),
                        title: Text(log.description),
                        subtitle: Text(
                          '${log.actionType} • Oleh: ${log.userId}\n${log.createdAt}',
                        ),
                        isThreeLine: true,
                      ),
                    );
                  },
                ),
    );
  }
}
