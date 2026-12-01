import 'package:flutter/material.dart';

import '../../data/models/activity_log_model.dart';
import '../../data/models/feature_model.dart';
import '../../data/models/project_member_model.dart';
import '../../data/repositories/activity_log_repository.dart';
import '../../data/repositories/feature_repository.dart';
import '../../data/repositories/project_member_repository.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({
    super.key,
    required this.projectId,
    required this.projectName,
  });

  final String projectId;
  final String projectName;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  bool _loading = true;
  int _featureCount = 0;
  int _pendingSyncCount = 0;
  int _conflictCount = 0;
  int _memberCount = 0;
  List<ActivityLogModel> _recentLogs = <ActivityLogModel>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<FeatureModel> features =
        await FeatureRepository.instance.listActiveFeatures(widget.projectId);
    final List<ProjectMemberModel> members =
        await ProjectMemberRepository.instance.listMembers(widget.projectId);
    final List<ActivityLogModel> logs =
        await ActivityLogRepository.instance.listLogs(widget.projectId);

    if (!mounted) return;
    setState(() {
      _featureCount = features.length;
      _pendingSyncCount =
          features.where((f) => f.syncStatus == 'pending_sync').length;
      _conflictCount =
          features.where((f) => f.syncStatus == 'conflict_detected').length;
      _memberCount = members.where((m) => m.isActive).length;
      _recentLogs = logs.take(8).toList();
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Dasbor Admin: ${widget.projectName}'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Segarkan',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: <Widget>[
                    _StatCard(
                      label: 'Total Fitur Aktif',
                      value: '$_featureCount',
                      icon: Icons.layers,
                    ),
                    _StatCard(
                      label: 'Menunggu Sync',
                      value: '$_pendingSyncCount',
                      icon: Icons.cloud_upload_outlined,
                    ),
                    _StatCard(
                      label: 'Konflik Data',
                      value: '$_conflictCount',
                      icon: Icons.warning_amber_rounded,
                    ),
                    _StatCard(
                      label: 'Anggota Aktif',
                      value: '$_memberCount',
                      icon: Icons.group,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text(
                  'Aktivitas Tim Terbaru',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (_recentLogs.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Belum ada aktivitas tercatat.'),
                    ),
                  )
                else
                  ..._recentLogs.map(
                    (l) => Card(
                      child: ListTile(
                        leading: const Icon(Icons.bolt_outlined),
                        title: Text(l.description),
                        subtitle: Text('${l.userId} • ${l.createdAt}'),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 165,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 8),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(label, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }
}
