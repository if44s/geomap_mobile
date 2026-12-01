import 'package:flutter/material.dart';

import '../data/sync/sync_engine.dart';

class SyncStatusBadge extends StatelessWidget {
  const SyncStatusBadge({
    super.key,
    required this.syncEngine,
    required this.onTap,
  });

  final SyncEngine syncEngine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: syncEngine,
      builder: (ctx, _) {
        final SyncConnectionState state = syncEngine.connectionState;
        final ({Color bg, Color fg, IconData icon, String label}) style =
            switch (state) {
          SyncConnectionState.syncing => (
              bg: Colors.blue.shade50,
              fg: Colors.blue.shade800,
              icon: Icons.sync,
              label: 'Sinkronisasi...',
            ),
          SyncConnectionState.hasConflicts => (
              bg: Colors.red.shade50,
              fg: Colors.red.shade800,
              icon: Icons.warning_amber_rounded,
              label: '${syncEngine.conflictCount} Konflik',
            ),
          SyncConnectionState.offline => (
              bg: Colors.grey.shade200,
              fg: Colors.grey.shade800,
              icon: Icons.cloud_off,
              label: syncEngine.pendingCount > 0
                  ? 'Offline (${syncEngine.pendingCount} antrean)'
                  : 'Offline',
            ),
          SyncConnectionState.error => (
              bg: Colors.orange.shade50,
              fg: Colors.orange.shade900,
              icon: Icons.error_outline,
              label: 'Gagal Sync',
            ),
          SyncConnectionState.onlineIdle => (
              bg: Colors.green.shade50,
              fg: Colors.green.shade800,
              icon: Icons.cloud_done_outlined,
              label: syncEngine.pendingCount > 0
                  ? 'Upload (${syncEngine.pendingCount})'
                  : 'Tersinkron',
            ),
        };

        return InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: style.bg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: style.fg.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(style.icon, size: 16, color: style.fg),
                const SizedBox(width: 6),
                Text(
                  style.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: style.fg,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
