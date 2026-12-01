import 'package:flutter/material.dart';

import '../../core/utils/crs_helper.dart';
import '../../data/models/project_model.dart';
import '../../data/repositories/project_repository.dart';
import '../../data/sync/app_state.dart';

class OverviewScreen extends StatefulWidget {
  const OverviewScreen({super.key, required this.onOpenWorkspace});

  final VoidCallback onOpenWorkspace;

  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> {
  List<ProjectModel> _projects = <ProjectModel>[];
  bool _loading = true;
  String? _loadedUserId;
  int? _loadedProjectListRevision;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppState appState = AppScope.of(context);
    if (_loadedUserId == appState.currentUser?.id &&
        _loadedProjectListRevision == appState.projectListRevision) {
      return;
    }
    _loadedUserId = appState.currentUser?.id;
    _loadedProjectListRevision = appState.projectListRevision;
    _loadProjects();
  }

  Future<void> _loadProjects() async {
    final AppState appState = AppScope.of(context);
    final user = appState.currentUser;
    try {
      final List<ProjectModel> rows =
          await ProjectRepository.instance.listProjects(
        ownerId: user?.role == 'admin' ? null : user?.id,
      );
      if (!mounted) return;
      setState(() {
        _projects = rows;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Daftar proyek gagal dimuat: $error')),
      );
    }
  }

  Future<void> _createProjectDialog() async {
    final AppState appState = AppScope.of(context);
    final String? userId = appState.currentUser?.id;
    if (userId == null || appState.currentUser?.role != 'admin') return;

    final ({String name, String description, String mode, String crs})? res =
        await showDialog<
            ({String name, String description, String mode, String crs})>(
      context: context,
      builder: (_) => const _CreateProjectDialog(),
    );
    if (res == null) return;

    final ProjectModel created = await ProjectRepository.instance.createProject(
      name: res.name,
      description: res.description,
      mode: res.mode,
      crsCode: res.crs,
      ownerId: userId,
    );
    await appState.openProject(created);
    await _loadProjects();
    appState.notifyProjectListChanged();
  }

  Future<bool> _confirmProjectDeletion(ProjectModel project) async {
    final TextEditingController controller = TextEditingController();
    try {
      return await showDialog<bool>(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, setDialogState) => AlertDialog(
                title: const Text('Hapus Proyek'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Proyek "${project.name}" akan dipindahkan ke Recycle Bin. Ketik nama proyek untuk mengonfirmasi.',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Nama proyek',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Batal'),
                  ),
                  FilledButton(
                    onPressed: controller.text.trim() == project.name
                        ? () => Navigator.of(context).pop(true)
                        : null,
                    child: const Text('Hapus Proyek'),
                  ),
                ],
              ),
            ),
          ) ??
          false;
    } finally {
      controller.dispose();
    }
  }

  Future<void> _deleteProject(ProjectModel project) async {
    final AppState appState = AppScope.of(context);
    final user = appState.currentUser;
    if (user == null) return;
    final bool isAdmin = user.role == 'admin';
    if (!isAdmin && project.ownerId != user.id) return;
    if (!await _confirmProjectDeletion(project) || !mounted) return;

    try {
      await ProjectRepository.instance.softDeleteProject(
        projectId: project.id,
        actorUserId: user.id,
        actorIsAdmin: isAdmin,
        reason: 'Dihapus dari daftar proyek.',
      );
      final bool deletedCurrentProject =
          appState.currentProject?.id == project.id;
      final List<ProjectModel> remaining =
          await ProjectRepository.instance.listProjects(
        ownerId: isAdmin ? null : user.id,
      );
      if (deletedCurrentProject) {
        if (remaining.isEmpty) {
          await appState.clearCurrentProject();
        } else {
          await appState.openProject(remaining.first);
        }
      }
      if (!mounted) return;
      setState(() {
        _projects = remaining;
        _loading = false;
      });
      appState.notifyProjectListChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"${project.name}" dipindahkan ke Recycle Bin.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Proyek gagal dihapus: $error')),
      );
    }
  }

  Future<void> _changeProjectCrs() async {
    final AppState appState = AppScope.of(context);
    final ProjectModel? project = appState.currentProject;
    final String? userId = appState.currentUser?.id;
    if (project == null || userId == null) return;

    final String? chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: CrsHelper.supportedCrs
            .map(
              (c) => ListTile(
                title: Text(c.code),
                subtitle: Text(c.name),
                trailing: project.crsCode == c.code
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () => Navigator.of(ctx).pop(c.code),
              ),
            )
            .toList(),
      ),
    );
    if (chosen == null || chosen == project.crsCode) return;

    await ProjectRepository.instance.updateProjectCrs(
      projectId: project.id,
      newCrsCode: chosen,
      actorUserId: userId,
    );
    final List<ProjectModel> refreshed =
        await ProjectRepository.instance.listProjects();
    final ProjectModel? updated =
        refreshed.where((p) => p.id == project.id).firstOrNull;
    if (updated != null) {
      await appState.openProject(updated);
    }
    await _loadProjects();
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final ProjectModel? project = appState.currentProject;
    final user = appState.currentUser;
    final bool isAdmin = user?.role == 'admin';
    final bool showProjectList = isAdmin || _projects.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ringkasan Proyek'),
        actions: isAdmin
            ? <Widget>[
          IconButton(
            tooltip: 'Buat Proyek Baru',
            icon: const Icon(Icons.add_box_outlined),
            onPressed: _createProjectDialog,
          ),
        ]
            : const <Widget>[],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                if (project != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            project.name,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(project.description.isEmpty
                              ? 'Proyek pemetaan lapangan GeoMap Mobile'
                              : project.description),
                          const SizedBox(height: 8),
                          Text('Mode: ${project.mode} • CRS: ${project.crsCode}'),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              FilledButton.icon(
                                onPressed: widget.onOpenWorkspace,
                                icon: const Icon(Icons.map_outlined),
                                label: const Text('Buka Peta Kerja'),
                              ),
                              if (isAdmin)
                                OutlinedButton.icon(
                                  onPressed: _changeProjectCrs,
                                  icon: const Icon(Icons.public),
                                  label: const Text('Ubah CRS Proyek'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                if (showProjectList) ...<Widget>[
                  const Text(
                    'Daftar Proyek Tersimpan',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  ..._projects.map((p) {
                    final bool canDelete =
                        isAdmin || p.ownerId == user?.id;
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          p.id == project?.id
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          color: p.id == project?.id ? Colors.green : null,
                        ),
                        title: Text(p.name),
                        subtitle: Text('${p.crsCode} • Mode ${p.mode}'),
                        trailing: canDelete
                            ? PopupMenuButton<String>(
                                tooltip: 'Aksi proyek',
                                onSelected: (action) {
                                  if (action == 'delete') _deleteProject(p);
                                },
                                itemBuilder: (_) => const <PopupMenuEntry<String>>[
                                  PopupMenuItem<String>(
                                    value: 'delete',
                                    child: Text('Hapus Proyek'),
                                  ),
                                ],
                              )
                            : null,
                        onTap: () async {
                          await appState.openProject(p);
                          if (mounted) setState(() {});
                        },
                      ),
                    );
                  }),
                ],
              ],
            ),
    );
  }
}

class _CreateProjectDialog extends StatefulWidget {
  const _CreateProjectDialog();

  @override
  State<_CreateProjectDialog> createState() => _CreateProjectDialogState();
}

class _CreateProjectDialogState extends State<_CreateProjectDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  String _mode = 'personal';
  String _crs = 'EPSG:4326';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Proyek Baru'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Nama Proyek'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _descCtrl,
              decoration: const InputDecoration(labelText: 'Deskripsi'),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'personal', label: Text('Personal')),
                ButtonSegment<String>(
                  value: 'collaborative',
                  label: Text('Kolaboratif'),
                ),
              ],
              selected: <String>{_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('CRS Proyek'),
              subtitle: Text(_crs),
              trailing: const Icon(Icons.arrow_drop_down),
              onTap: () async {
                final String? picked = await showModalBottomSheet<String>(
                  context: context,
                  builder: (ctx) => ListView(
                    shrinkWrap: true,
                    children: CrsHelper.supportedCrs
                        .map(
                          (c) => ListTile(
                            title: Text(c.code),
                            subtitle: Text(c.name),
                            onTap: () => Navigator.of(ctx).pop(c.code),
                          ),
                        )
                        .toList(),
                  ),
                );
                if (picked != null) setState(() => _crs = picked);
              },
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () {
            if (_nameCtrl.text.trim().isEmpty) return;
            Navigator.of(context).pop((
              name: _nameCtrl.text.trim(),
              description: _descCtrl.text.trim(),
              mode: _mode,
              crs: _crs,
            ));
          },
          child: const Text('Buat'),
        ),
      ],
    );
  }
}
