import 'package:flutter/material.dart';

import '../../data/sync/app_state.dart';
import '../data/data_management_screen.dart';
import '../overview/overview_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_screen.dart';
import '../team/members_screen.dart';
import '../workspace/workspace_screen.dart';

class HomeShellScreen extends StatefulWidget {
  const HomeShellScreen({super.key});

  @override
  State<HomeShellScreen> createState() => _HomeShellScreenState();
}

class _HomeShellScreenState extends State<HomeShellScreen> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final bool isIndividual = appState.isIndividualMode;
    final bool isAdmin = appState.currentUser?.role == 'admin';
    final project = appState.currentProject;
    final List<Widget> pages;
    final List<NavigationDestination> destinations;

    if (isIndividual) {
      pages = <Widget>[
        const WorkspaceScreen(),
        const DataManagementScreen(),
        const SettingsScreen(),
      ];
      destinations = const <NavigationDestination>[
        NavigationDestination(
          icon: Icon(Icons.map_outlined),
          selectedIcon: Icon(Icons.map),
          label: 'Peta',
        ),
        NavigationDestination(
          icon: Icon(Icons.folder_copy_outlined),
          selectedIcon: Icon(Icons.folder_copy),
          label: 'Data',
        ),
        NavigationDestination(
          icon: Icon(Icons.settings_outlined),
          selectedIcon: Icon(Icons.settings),
          label: 'Setelan',
        ),
      ];
    } else if (isAdmin) {
      pages = <Widget>[
        OverviewScreen(onOpenWorkspace: () => setState(() => _index = 1)),
        const WorkspaceScreen(),
        const DataManagementScreen(),
        _reportsPage(
          project?.id,
          project?.name,
          createdBy: null,
          isAdmin: true,
        ),
        const _MoreScreen(),
      ];
      destinations = const <NavigationDestination>[
        NavigationDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home),
          label: 'Ringkasan',
        ),
        NavigationDestination(
          icon: Icon(Icons.map_outlined),
          selectedIcon: Icon(Icons.map),
          label: 'Peta',
        ),
        NavigationDestination(
          icon: Icon(Icons.folder_copy_outlined),
          selectedIcon: Icon(Icons.folder_copy),
          label: 'Data',
        ),
        NavigationDestination(
          icon: Icon(Icons.assessment_outlined),
          selectedIcon: Icon(Icons.assessment),
          label: 'Rekap',
        ),
        NavigationDestination(
          icon: Icon(Icons.more_horiz),
          selectedIcon: Icon(Icons.more_horiz),
          label: 'Lainnya',
        ),
      ];
    } else {
      pages = <Widget>[
        OverviewScreen(onOpenWorkspace: () => setState(() => _index = 1)),
        const WorkspaceScreen(),
        const DataManagementScreen(),
        _reportsPage(
          project?.id,
          project?.name,
          createdBy: appState.currentUser?.id,
          isAdmin: false,
        ),
        const SettingsScreen(),
      ];
      destinations = const <NavigationDestination>[
        NavigationDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home),
          label: 'Ringkasan',
        ),
        NavigationDestination(
          icon: Icon(Icons.map_outlined),
          selectedIcon: Icon(Icons.map),
          label: 'Peta',
        ),
        NavigationDestination(
          icon: Icon(Icons.folder_copy_outlined),
          selectedIcon: Icon(Icons.folder_copy),
          label: 'Data',
        ),
        NavigationDestination(
          icon: Icon(Icons.assessment_outlined),
          selectedIcon: Icon(Icons.assessment),
          label: 'Rekap',
        ),
        NavigationDestination(
          icon: Icon(Icons.settings_outlined),
          selectedIcon: Icon(Icons.settings),
          label: 'Setelan',
        ),
      ];
    }

    final int selectedIndex = _index.clamp(0, pages.length - 1).toInt();
    return Scaffold(
      body: IndexedStack(index: selectedIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: (index) => setState(() => _index = index),
        destinations: destinations,
      ),
    );
  }

  Widget _reportsPage(
    String? projectId,
    String? projectName, {
    required String? createdBy,
    required bool isAdmin,
  }) {
    if (projectId == null || projectName == null) {
      return const Scaffold(
        body: Center(child: Text('Pilih proyek untuk melihat rekap.')),
      );
    }
    if (!isAdmin && createdBy == null) {
      return const Scaffold(
        body: Center(child: Text('Akun surveyor tidak tersedia.')),
      );
    }
    return ReportsScreen(
      projectId: projectId,
      projectName: projectName,
      createdBy: createdBy,
    );
  }
}

class _MoreScreen extends StatelessWidget {
  const _MoreScreen();

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final project = appState.currentProject;
    final user = appState.currentUser;

    return Scaffold(
      appBar: AppBar(title: const Text('Lainnya')),
      body: ListView(
        children: <Widget>[
          if (project != null && user != null)
            ListTile(
              minTileHeight: 56,
              leading: const Icon(Icons.group_outlined),
              title: const Text('Anggota Tim'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MembersScreen(
                    projectId: project.id,
                  ),
                ),
              ),
            ),
          ListTile(
            minTileHeight: 56,
            leading: const Icon(Icons.settings_outlined),
            title: const Text('Setelan'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SettingsScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
