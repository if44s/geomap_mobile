import 'package:flutter/material.dart';

import '../../core/utils/crs_helper.dart';
import '../../core/utils/geo_math.dart';
import '../../data/repositories/project_repository.dart';
import '../../data/services/supabase_client_service.dart';
import '../../data/sync/app_state.dart';
import '../auth/login_screen.dart';
import '../data/backup_recovery_screen.dart';
import '../data/project_recycle_bin_screen.dart';
import '../data/recycle_bin_screen.dart';
import '../workspace/export_wizard_screen.dart';

const String individualDataWarning =
    'Data hanya tersimpan di perangkat ini dan tidak dicadangkan. Jika aplikasi dihapus atau datanya dibersihkan, data hilang. Gunakan Ekspor Keseluruhan untuk menyimpan salinan.';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Future<void> _selectCrs(BuildContext context, AppState appState) async {
    final project = appState.currentProject;
    final user = appState.currentUser;
    final bool canChangeCrs =
        appState.isIndividualMode || user?.role == 'admin';
    if (project == null || user == null || !canChangeCrs) return;

    final String? chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: CrsHelper.supportedCrs
              .map(
                (crs) => ListTile(
                  minTileHeight: 56,
                  title: Text(crs.code),
                  subtitle: Text(crs.name),
                  trailing: crs.code == project.crsCode
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.of(context).pop(crs.code),
                ),
              )
              .toList(),
        ),
      ),
    );
    if (chosen == null || chosen == project.crsCode || !context.mounted) return;

    try {
      await ProjectRepository.instance.updateProjectCrs(
        projectId: project.id,
        newCrsCode: chosen,
        actorUserId: user.id,
      );
      final updated = await ProjectRepository.instance.getProjectById(
        project.id,
        includeIndividualWorkspace: true,
      );
      if (updated != null) await appState.openProject(updated);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CRS gagal diperbarui: $error')),
      );
    }
  }

  Future<void> _setTheme(
    BuildContext context,
    AppState appState,
    ThemeMode mode,
  ) async {
    try {
      await appState.setThemeMode(mode);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Mode tampilan gagal disimpan: $error')),
      );
    }
  }

  Future<void> _syncProject(BuildContext context, AppState appState) async {
    final project = appState.currentProject;
    if (project == null || appState.isIndividualMode) return;
    try {
      final result = await appState.syncEngine.syncProject(project.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sinkronisasi: ${result.pushed} dikirim, ${result.pulled} diterima, ${result.conflicts} konflik.',
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sinkronisasi gagal: $error')),
      );
    }
  }

  Future<void> _signOut(BuildContext context, AppState appState) async {
    try {
      await SupabaseClientService.instance.signOut();
      await appState.signOutLocal();
      if (!context.mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal keluar dari sesi: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final user = appState.currentUser;
    final project = appState.currentProject;
    final bool isAdmin = user?.role == 'admin' && !appState.isIndividualMode;
    final bool canChangeCrs = appState.isIndividualMode || isAdmin;

    return Scaffold(
      appBar: AppBar(title: const Text('Setelan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          if (appState.isIndividualMode)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  individualDataWarning,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ),
          if (!appState.isIndividualMode && user != null)
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: const CircleAvatar(child: Icon(Icons.person)),
                title: Text(user.fullName),
                subtitle: Text(
                  user.email.isEmpty
                      ? 'Peran: ${user.role}'
                      : '${user.email}\nPeran: ${user.role}',
                ),
                isThreeLine: user.email.isNotEmpty,
              ),
            ),
          const SizedBox(height: 16),
          Text('Mode Tampilan', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<ThemeMode>(
            segments: const <ButtonSegment<ThemeMode>>[
              ButtonSegment<ThemeMode>(
                value: ThemeMode.light,
                label: Text('Terang'),
                icon: Icon(Icons.light_mode_outlined),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.dark,
                label: Text('Gelap'),
                icon: Icon(Icons.dark_mode_outlined),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.system,
                label: Text('Ikuti Sistem'),
                icon: Icon(Icons.settings_brightness_outlined),
              ),
            ],
            selected: <ThemeMode>{appState.themeMode},
            onSelectionChanged: (selection) =>
                _setTheme(context, appState, selection.first),
          ),
          const SizedBox(height: 20),
          Text(
            'Satuan Pengukuran',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Jarak'),
                  const SizedBox(height: 6),
                  SegmentedButton<DistanceUnit>(
                    segments: const <ButtonSegment<DistanceUnit>>[
                      ButtonSegment<DistanceUnit>(
                        value: DistanceUnit.cm,
                        label: Text('cm'),
                      ),
                      ButtonSegment<DistanceUnit>(
                        value: DistanceUnit.m,
                        label: Text('Meter'),
                      ),
                      ButtonSegment<DistanceUnit>(
                        value: DistanceUnit.km,
                        label: Text('Kilometer'),
                      ),
                    ],
                    selected: <DistanceUnit>{appState.distanceUnit},
                    onSelectionChanged: (selection) =>
                        appState.updateUnits(dUnit: selection.first),
                  ),
                  const SizedBox(height: 14),
                  const Text('Luas'),
                  const SizedBox(height: 6),
                  SegmentedButton<AreaUnit>(
                    segments: const <ButtonSegment<AreaUnit>>[
                      ButtonSegment<AreaUnit>(
                        value: AreaUnit.sqM,
                        label: Text('m²'),
                      ),
                      ButtonSegment<AreaUnit>(
                        value: AreaUnit.ha,
                        label: Text('Hektar'),
                      ),
                      ButtonSegment<AreaUnit>(
                        value: AreaUnit.sqKm,
                        label: Text('km²'),
                      ),
                    ],
                    selected: <AreaUnit>{appState.areaUnit},
                    onSelectionChanged: (selection) =>
                        appState.updateUnits(aUnit: selection.first),
                  ),
                  const SizedBox(height: 14),
                  const Text('Elevasi'),
                  const SizedBox(height: 6),
                  SegmentedButton<AltitudeUnit>(
                    segments: const <ButtonSegment<AltitudeUnit>>[
                      ButtonSegment<AltitudeUnit>(
                        value: AltitudeUnit.m,
                        label: Text('Meter (mdpl)'),
                      ),
                      ButtonSegment<AltitudeUnit>(
                        value: AltitudeUnit.ft,
                        label: Text('Feet'),
                      ),
                    ],
                    selected: <AltitudeUnit>{appState.altitudeUnit},
                    onSelectionChanged: (selection) =>
                        appState.updateUnits(altUnit: selection.first),
                  ),
                ],
              ),
            ),
          ),
          if (project != null) ...<Widget>[
            const SizedBox(height: 16),
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: const Icon(Icons.public),
                title: const Text('Sistem Koordinat (CRS)'),
                subtitle: Text(
                  canChangeCrs
                      ? project.crsCode
                      : '${project.crsCode} • Dikunci untuk surveyor',
                ),
                trailing: canChangeCrs ? const Icon(Icons.chevron_right) : null,
                onTap:
                    canChangeCrs ? () => _selectCrs(context, appState) : null,
              ),
            ),
          ],
          if (project != null && user != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              'Lainnya',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: const Icon(Icons.backup_outlined),
                title: const Text('Backup Data'),
                subtitle: Text(
                  appState.isIndividualMode
                      ? 'Salinan manual perangkat tanpa jaminan cloud'
                      : 'Buat atau pulihkan backup ZIP',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => BackupRecoveryScreen(
                      projectId: project.id,
                      currentUserId: user.id,
                      isAdmin: isAdmin,
                    ),
                  ),
                ),
              ),
            ),
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: const Icon(Icons.delete_outline),
                title: const Text('Recycle Bin'),
                subtitle: const Text('Pulihkan fitur, folder, dan layer'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RecycleBinScreen(
                      projectId: project.id,
                      currentUserId: user.id,
                      isAdmin: isAdmin,
                    ),
                  ),
                ),
              ),
            ),
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: const Icon(Icons.file_download_outlined),
                title: const Text('Ekspor Keseluruhan'),
                subtitle: const Text(
                  'GeoJSON, KML, CSV, GPX, Shapefile, GeoPackage, atau ZIP',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ExportWizardScreen(
                      projectId: project.id,
                      projectName: project.name,
                      projectCrsCode: project.crsCode,
                      layers: appState.workspaceController.layers,
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (!appState.isIndividualMode && user != null) ...<Widget>[
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: const Icon(Icons.delete_sweep_outlined),
                title: const Text('Recycle Bin Proyek'),
                subtitle: const Text('Pulihkan proyek yang dihapus'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProjectRecycleBinScreen(
                      currentUserId: user.id,
                      isAdmin: isAdmin,
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (project != null && !appState.isIndividualMode) ...<Widget>[
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: const Icon(Icons.sync),
                title: const Text('Sinkronisasi Proyek'),
                subtitle: Text(
                  appState.syncEngine.lastSyncUtc != null
                      ? 'Terakhir: ${appState.syncEngine.lastSyncUtc}'
                      : 'Antrean tertunda: ${appState.syncEngine.pendingCount}',
                ),
                onTap: () => _syncProject(context, appState),
              ),
            ),
          ],
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () => _signOut(context, appState),
            icon: const Icon(Icons.logout),
            label: Text(
              appState.isIndividualMode ? 'Kembali ke Layar Masuk' : 'Keluar',
            ),
          ),
        ],
      ),
    );
  }
}
