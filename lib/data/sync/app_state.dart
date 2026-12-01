import 'package:flutter/material.dart';

import '../../core/utils/geo_math.dart';
import '../models/project_model.dart';
import '../models/user_profile.dart';
import '../repositories/app_settings_repository.dart';
import '../repositories/project_repository.dart';
import '../services/p2p_sync_service.dart';
import '../services/supabase_client_service.dart';
import 'sync_engine.dart';
import 'workspace_controller.dart';

class AppState extends ChangeNotifier {
  AppState() {
    syncEngine = SyncEngine();
    workspaceController = WorkspaceController(syncEngine: syncEngine);
  }

  late final SyncEngine syncEngine;
  late final WorkspaceController workspaceController;

  UserProfile? _currentUser;
  ProjectModel? _currentProject;
  ThemeMode _themeMode = ThemeMode.system;
  bool _isIndividualMode = false;
  bool _isP2pProject = false;
  int _projectListRevision = 0;
  DistanceUnit distanceUnit = DistanceUnit.m;
  AreaUnit areaUnit = AreaUnit.ha;
  AltitudeUnit altitudeUnit = AltitudeUnit.m;

  UserProfile? get currentUser => _currentUser;
  ProjectModel? get currentProject => _currentProject;
  ThemeMode get themeMode => _themeMode;
  bool get isIndividualMode => _isIndividualMode;
  bool get isP2pProject => _isP2pProject;
  int get projectListRevision => _projectListRevision;

  void notifyProjectListChanged() {
    _projectListRevision++;
    notifyListeners();
  }

  Future<void> loadLocalSettings() async {
    final String? savedMode =
        await AppSettingsRepository.instance.getValue('theme_mode');
    _themeMode = switch (savedMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final String value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await AppSettingsRepository.instance.setValue('theme_mode', value);
    _themeMode = mode;
    notifyListeners();
  }

  Future<bool> hasAcknowledgedIndividualWarning() async {
    return await AppSettingsRepository.instance
            .getValue('individual_warning_acknowledged') ==
        'true';
  }

  Future<void> acknowledgeIndividualWarning() async {
    await AppSettingsRepository.instance
        .setValue('individual_warning_acknowledged', 'true');
  }

  Future<void> setSession({
    required UserProfile user,
    ProjectModel? activeProject,
  }) async {
    _currentUser = user;
    _isIndividualMode = false;
    syncEngine.setSyncIdentity(
      localUserId: user.id,
      authUserId: SupabaseClientService.instance.currentUser?.id,
    );
    syncEngine.setSyncEnabled(true);
    if (activeProject != null) {
      await openProject(activeProject);
    } else {
      final List<ProjectModel> projects =
          await ProjectRepository.instance.listProjects();
      if (projects.isNotEmpty) {
        await openProject(projects.first);
      }
    }
    notifyListeners();
  }

  Future<void> openProject(ProjectModel project) async {
    _currentProject = project;
    _isIndividualMode = project.mode == 'individual_local';
    final bool hasP2pPeer =
        !_isIndividualMode && await P2pSyncService.instance.hasPeer(project.id);
    _isP2pProject = hasP2pPeer;
    syncEngine.setSyncEnabled(!_isIndividualMode && !hasP2pPeer);
    if (hasP2pPeer) {
      await P2pSyncService.instance.startAutoSync(
        project.id,
        onSynced: workspaceController.reloadCurrentProject,
      );
    } else if (!_isIndividualMode) {
      await syncEngine.initialize(project.id);
    }
    if (!hasP2pPeer) {
      await P2pSyncService.instance.resumeHosting(project.id);
    }
    await workspaceController.loadProject(project.id);
    notifyListeners();
  }

  Future<void> enterIndividualMode({
    required UserProfile user,
    required ProjectModel workspace,
  }) async {
    _currentUser = user;
    _currentProject = workspace;
    _isIndividualMode = true;
    syncEngine.setSyncIdentity(localUserId: user.id, authUserId: null);
    syncEngine.setSyncEnabled(false);
    await workspaceController.loadProject(workspace.id);
    notifyListeners();
  }

  Future<void> signOutLocal() async {
    await P2pSyncService.instance.stopAutoSync();
    _currentUser = null;
    _currentProject = null;
    _isIndividualMode = false;
    _isP2pProject = false;
    syncEngine.setSyncIdentity(localUserId: '', authUserId: null);
    syncEngine.setSyncEnabled(true);
    await workspaceController.clearProject();
    notifyListeners();
  }

  Future<void> clearCurrentProject() async {
    await P2pSyncService.instance.stopAutoSync();
    _currentProject = null;
    _isP2pProject = false;
    syncEngine.setSyncEnabled(false);
    await workspaceController.clearProject();
    notifyListeners();
  }

  void updateUnits({
    DistanceUnit? dUnit,
    AreaUnit? aUnit,
    AltitudeUnit? altUnit,
  }) {
    if (dUnit != null) distanceUnit = dUnit;
    if (aUnit != null) areaUnit = aUnit;
    if (altUnit != null) altitudeUnit = altUnit;
    notifyListeners();
  }

  @override
  void dispose() {
    workspaceController.dispose();
    syncEngine.dispose();
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({
    super.key,
    required AppState notifier,
    required super.child,
  }) : super(notifier: notifier);

  static AppState of(BuildContext context) {
    final AppScope? scope =
        context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope tidak ditemukan di pohon widget.');
    return scope!.notifier!;
  }
}
