import 'package:flutter/material.dart';

import '../../data/models/project_model.dart';
import '../../data/repositories/project_repository.dart';
import '../../data/sync/app_state.dart';

class ProjectRecycleBinScreen extends StatefulWidget {
  const ProjectRecycleBinScreen({
    super.key,
    required this.currentUserId,
    required this.isAdmin,
  });

  final String currentUserId;
  final bool isAdmin;

  @override
  State<ProjectRecycleBinScreen> createState() =>
      _ProjectRecycleBinScreenState();
}

class _ProjectRecycleBinScreenState extends State<ProjectRecycleBinScreen> {
  List<ProjectModel> _projects = <ProjectModel>[];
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
      final List<ProjectModel> projects =
          await ProjectRepository.instance.listDeletedProjects(
        userId: widget.currentUserId,
        isAdmin: widget.isAdmin,
      );
      if (!mounted) return;
      setState(() {
        _projects = projects;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Recycle Bin proyek gagal dimuat: $error';
        _loading = false;
      });
    }
  }

  Future<void> _restore(ProjectModel project) async {
    final appState = AppScope.of(context);
    try {
      await ProjectRepository.instance.restoreProject(
        projectId: project.id,
        actorUserId: widget.currentUserId,
        actorIsAdmin: widget.isAdmin,
      );
      if (!mounted) return;
      appState.notifyProjectListChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"${project.name}" dipulihkan.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Proyek gagal dipulihkan: $error')),
      );
    }
  }

  Future<bool> _confirmPermanentDelete(ProjectModel project) async {
    final TextEditingController controller = TextEditingController();
    try {
      return await showDialog<bool>(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, setDialogState) => AlertDialog(
                title: const Text('Hapus Proyek Permanen'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Data proyek "${project.name}" beserta fitur dan lampirannya akan dihapus dari database. Tindakan ini tidak dapat dibatalkan.',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Ketik nama proyek untuk mengonfirmasi',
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
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: controller.text.trim() == project.name
                        ? () => Navigator.of(context).pop(true)
                        : null,
                    child: const Text('Hapus Permanen'),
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

  Future<void> _permanentlyDelete(ProjectModel project) async {
    if (!widget.isAdmin) return;
    if (!await _confirmPermanentDelete(project) || !mounted) return;

    final appState = AppScope.of(context);
    try {
      await ProjectRepository.instance.permanentlyDeleteProject(
        project: project,
        adminUserId: widget.currentUserId,
        actorIsAdmin: widget.isAdmin,
      );
      if (!mounted) return;
      appState.notifyProjectListChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"${project.name}" dihapus permanen.')),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Proyek gagal dihapus permanen: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Recycle Bin Proyek')),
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
              : _projects.isEmpty
                  ? const Center(child: Text('Recycle Bin proyek kosong.'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: _projects.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final ProjectModel project = _projects[index];
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  project.name,
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Dihapus: ${project.deletedAt ?? '-'}\nPemilik: ${project.ownerId}\nAlasan: ${project.deleteReason ?? '-'}',
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  children: <Widget>[
                                    FilledButton.icon(
                                      onPressed: () => _restore(project),
                                      icon: const Icon(Icons.restore),
                                      label: const Text('Pulihkan'),
                                    ),
                                    if (widget.isAdmin)
                                      OutlinedButton.icon(
                                        onPressed: () =>
                                            _permanentlyDelete(project),
                                        icon: const Icon(Icons.delete_forever),
                                        label:
                                            const Text('Hapus Permanen'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
    );
  }
}
