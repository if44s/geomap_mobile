import 'package:flutter/material.dart';

import '../data/sync/app_state.dart';
import '../data/sync/workspace_controller.dart';
import '../data/services/p2p_sync_service.dart';
import '../screens/data/sync_conflict_screen.dart';
import 'sync_status_badge.dart';

class BottomStatusBar extends StatelessWidget {
  const BottomStatusBar({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final project = appState.currentProject;
    final user = appState.currentUser;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(color: Colors.grey.shade300),
        ),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              'CRS: ${project?.crsCode ?? 'EPSG:4326'} • ${controller.visibleFeatures.length} fitur',
              style: const TextStyle(fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (appState.isP2pProject && project != null)
            ValueListenableBuilder<String?>(
              valueListenable: P2pSyncService.instance.syncStatus,
              builder: (context, status, _) => IconButton(
                tooltip: status ?? 'Sinkronkan peer sekarang',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  status?.startsWith('P2P tersinkron') == true
                      ? Icons.sync
                      : Icons.sync_problem_outlined,
                ),
                onPressed: () async {
                  try {
                    await P2pSyncService.instance.syncNow(
                      project.id,
                      onSynced: controller.reloadCurrentProject,
                    );
                  } catch (error) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Sinkronisasi P2P gagal: $error')),
                    );
                  }
                },
              ),
            )
          else if (!appState.isIndividualMode && project != null)
            SyncStatusBadge(
              syncEngine: appState.syncEngine,
              onTap: () {
                if (user == null) return;
                if (appState.syncEngine.conflictCount > 0) {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SyncConflictScreen(
                        projectId: project.id,
                        userId: user.id,
                        syncEngine: appState.syncEngine,
                      ),
                    ),
                  );
                } else {
                  appState.syncEngine.syncProject(project.id);
                }
              },
            ),
        ],
      ),
    );
  }
}
