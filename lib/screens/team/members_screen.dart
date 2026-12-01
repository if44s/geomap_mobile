import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/models/project_member_model.dart';
import '../../data/repositories/project_member_repository.dart';
import '../../data/services/supabase_client_service.dart';
import '../../data/services/p2p_sync_service.dart';

class MembersScreen extends StatefulWidget {
  const MembersScreen({
    super.key,
    required this.projectId,
  });

  final String projectId;

  @override
  State<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends State<MembersScreen> {
  List<ProjectMemberModel> _members = <ProjectMemberModel>[];
  bool _loading = true;
  bool _serverAvailable = false;
  String? _serverMessage;

  SupabaseClientService get _supabase => SupabaseClientService.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _serverMessage = null;
    });
    try {
      if (!_supabase.isReady) {
        throw StateError(
          'Pengelolaan anggota memerlukan konfigurasi Supabase, koneksi internet, dan login admin.',
        );
      }
      if (!_supabase.isSignedIn) {
        throw StateError(
          'Sesi Supabase admin tidak aktif. Masuk kembali saat perangkat terhubung.',
        );
      }
      final dynamic response = await _supabase.manageProjectMember(
        <String, dynamic>{
          'action': 'list',
          'project_id': widget.projectId,
        },
      );
      if (response is! List) {
        throw StateError('Respons daftar anggota dari server tidak valid.');
      }
      final List<ProjectMemberModel> rows = response
          .map(
            (dynamic value) => ProjectMemberModel.fromMap(
              Map<String, Object?>.from(value as Map),
            ),
          )
          .toList();
      await ProjectMemberRepository.instance.cacheRemoteMembers(rows);
      if (!mounted) return;
      setState(() {
        _members = rows;
        _serverAvailable = true;
        _loading = false;
      });
    } catch (error) {
      final List<ProjectMemberModel> cached =
          await ProjectMemberRepository.instance.listMembers(widget.projectId);
      if (!mounted) return;
      setState(() {
        _members = cached;
        _serverAvailable = false;
        _serverMessage = _supabase.isConfigured
            ? 'Supabase belum tersedia; menampilkan cache anggota lokal. ($error)'
            : 'Mode P2P lokal aktif. Undang anggota lewat QR; admin harus tetap dapat dijangkau untuk sinkronisasi otomatis.';
        _loading = false;
      });
    }
  }

  void _showServerRequiredMessage() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Pembuatan akun anggota membutuhkan koneksi internet, server Supabase, dan sesi admin.',
        ),
      ),
    );
  }

  Future<void> _showP2pInvite() async {
    final String host = await P2pSyncService.instance
        .suggestedHostAddress()
        .catchError((Object error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Alamat jaringan tidak ditemukan: $error')),
        );
      }
      return '';
    });
    if (!mounted || host.isEmpty) return;
    final TextEditingController hostController =
        TextEditingController(text: host);
    final String? reachableHost = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Alamat perangkat admin'),
        content: TextField(
          controller: hostController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'IP/hostname yang dapat dijangkau',
            helperText:
                'Untuk jaringan berbeda, isi alamat publik dan teruskan port 48573 ke perangkat ini.',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, hostController.text.trim()),
            child: const Text('Buat QR'),
          ),
        ],
      ),
    );
    hostController.dispose();
    if (reachableHost == null || reachableHost.isEmpty || !mounted) return;

    try {
      final String invitation =
          await P2pSyncService.instance.createProjectInvite(
        projectId: widget.projectId,
        reachableHost: reachableHost,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('QR Undangan Proyek P2P'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              QrImageView(data: invitation, size: 240),
              const Text(
                'Anggota memindai QR dari layar login. Admin harus membuka aplikasi dan dapat dijangkau langsung melalui jaringan. Perubahan disinkronkan otomatis saat koneksi tersedia.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Tutup'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('QR undangan gagal dibuat: $error')),
      );
    }
  }

  Future<void> _showAddMemberDialog() async {
    if (!_serverAvailable) {
      _showServerRequiredMessage();
      return;
    }
    final ({
      String username,
      String fullName,
      String password,
      String workArea
    })? result = await showDialog<
        ({String username, String fullName, String password, String workArea})>(
      context: context,
      builder: (_) => const _AddMemberDialog(),
    );
    if (result == null) return;

    try {
      final dynamic response = await _supabase.manageProjectMember(
        <String, dynamic>{
          'action': 'create',
          'project_id': widget.projectId,
          'username': result.username,
          'full_name': result.fullName,
          'password': result.password,
          'work_area': result.workArea,
        },
      );
      if (response is! Map) {
        throw StateError('Server tidak mengembalikan data anggota.');
      }
      final ProjectMemberModel member = ProjectMemberModel.fromMap(
        Map<String, Object?>.from(response),
      );
      await ProjectMemberRepository.instance
          .cacheRemoteMembers(<ProjectMemberModel>[
        member,
      ]);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membuat akun anggota: $error')),
      );
    }
  }

  Future<void> _resetPassword(ProjectMemberModel member) async {
    if (!_serverAvailable) {
      _showServerRequiredMessage();
      return;
    }
    final String? password = await showDialog<String>(
      context: context,
      builder: (_) => const _ResetPasswordDialog(),
    );
    if (password == null) return;
    try {
      await _supabase.manageProjectMember(<String, dynamic>{
        'action': 'reset_password',
        'project_id': widget.projectId,
        'user_id': member.userId,
        'password': password,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Kata sandi @${member.username} telah direset.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Reset kata sandi gagal: $error')),
      );
    }
  }

  Future<void> _setActive(ProjectMemberModel member) async {
    if (!_serverAvailable) {
      _showServerRequiredMessage();
      return;
    }
    try {
      final dynamic response = await _supabase.manageProjectMember(
        <String, dynamic>{
          'action': 'set_active',
          'project_id': widget.projectId,
          'user_id': member.userId,
          'is_active': !member.isActive,
        },
      );
      if (response is! Map) {
        throw StateError('Server tidak mengembalikan data anggota.');
      }
      final ProjectMemberModel updated = ProjectMemberModel.fromMap(
        Map<String, Object?>.from(response),
      );
      await ProjectMemberRepository.instance
          .cacheRemoteMembers(<ProjectMemberModel>[
        updated,
      ]);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Perubahan status akun gagal: $error')),
      );
    }
  }

  Future<void> _removeAccess(ProjectMemberModel member) async {
    if (!_serverAvailable) {
      _showServerRequiredMessage();
      return;
    }
    final bool confirmed = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('Hapus Akses Anggota'),
            content: Text(
              'Hapus akses ${member.fullName} (@${member.username}) dari proyek ini?',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Hapus Akses'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;

    try {
      await _supabase.manageProjectMember(<String, dynamic>{
        'action': 'remove_access',
        'project_id': widget.projectId,
        'user_id': member.userId,
      });
      await ProjectMemberRepository.instance.removeCachedMember(member.id);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Penghapusan akses gagal: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Anggota Tim Proyek'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Undang anggota dengan QR P2P',
            icon: const Icon(Icons.qr_code_2),
            onPressed: _showP2pInvite,
          ),
          IconButton(
            tooltip: 'Muat ulang anggota',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _serverAvailable ? _showAddMemberDialog : _showP2pInvite,
        icon: Icon(
          _serverAvailable ? Icons.person_add_alt_1 : Icons.qr_code_2,
        ),
        label: Text(_serverAvailable ? 'Tambah Anggota' : 'Undang via QR'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: <Widget>[
                if (_serverMessage != null)
                  MaterialBanner(
                    content: Text(_serverMessage!),
                    leading: const Icon(Icons.cloud_off_outlined),
                    actions: <Widget>[
                      TextButton(
                        onPressed: _load,
                        child: const Text('Coba Lagi'),
                      ),
                    ],
                  ),
                Expanded(
                  child: _members.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _serverAvailable
                                  ? 'Belum ada anggota proyek.'
                                  : 'Belum ada anggota tersimpan. Hubungkan ke server Supabase untuk memuat atau membuat akun.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                          itemCount: _members.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final ProjectMemberModel member = _members[index];
                            return Card(
                              child: ListTile(
                                minTileHeight: 72,
                                leading: CircleAvatar(
                                  backgroundColor: member.isActive
                                      ? Colors.green.shade100
                                      : Colors.grey.shade300,
                                  child: Icon(
                                    member.isActive
                                        ? Icons.person_outline
                                        : Icons.person_off_outlined,
                                  ),
                                ),
                                title: Text(
                                  '${member.fullName} (@${member.username})',
                                ),
                                subtitle: Text(
                                  'Wilayah kerja: ${member.workArea.isEmpty ? '-' : member.workArea}\n'
                                  'Status: ${member.isActive ? 'Aktif' : 'Nonaktif'}',
                                ),
                                isThreeLine: true,
                                trailing: PopupMenuButton<String>(
                                  enabled: _serverAvailable,
                                  tooltip: 'Aksi anggota',
                                  onSelected: (action) {
                                    if (action == 'reset') {
                                      _resetPassword(member);
                                    } else if (action == 'toggle') {
                                      _setActive(member);
                                    } else if (action == 'remove') {
                                      _removeAccess(member);
                                    }
                                  },
                                  itemBuilder: (_) => <PopupMenuEntry<String>>[
                                    const PopupMenuItem<String>(
                                      value: 'reset',
                                      child: Text('Reset Kata Sandi'),
                                    ),
                                    PopupMenuItem<String>(
                                      value: 'toggle',
                                      child: Text(
                                        member.isActive
                                            ? 'Nonaktifkan Akun'
                                            : 'Aktifkan Akun',
                                      ),
                                    ),
                                    const PopupMenuItem<String>(
                                      value: 'remove',
                                      child: Text('Hapus Akses Proyek'),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog();

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _workAreaController = TextEditingController();

  @override
  void dispose() {
    _usernameController.dispose();
    _nameController.dispose();
    _passwordController.dispose();
    _workAreaController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tambah Surveyor'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _usernameController,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Username',
                helperText: '3–32 karakter: a-z, 0-9, titik, _ atau -',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Nama Lengkap'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Kata Sandi Awal',
                helperText: 'Minimal 8 karakter',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _workAreaController,
              decoration: const InputDecoration(
                labelText: 'Wilayah Kerja',
                hintText: 'Contoh: Kab. Majene',
              ),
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
            final String username =
                _usernameController.text.trim().toLowerCase();
            final String fullName = _nameController.text.trim();
            final String password = _passwordController.text;
            if (!RegExp(r'^[a-z0-9._-]{3,32}$').hasMatch(username) ||
                fullName.isEmpty ||
                password.length < 8) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Periksa username, nama lengkap, dan kata sandi minimal 8 karakter.',
                  ),
                ),
              );
              return;
            }
            Navigator.of(context).pop((
              username: username,
              fullName: fullName,
              password: password,
              workArea: _workAreaController.text.trim(),
            ));
          },
          child: const Text('Buat Akun'),
        ),
      ],
    );
  }
}

class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog();

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  final TextEditingController _passwordController = TextEditingController();

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Reset Kata Sandi'),
      content: TextField(
        controller: _passwordController,
        obscureText: true,
        decoration: const InputDecoration(
          labelText: 'Kata Sandi Baru',
          helperText: 'Minimal 8 karakter',
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () {
            if (_passwordController.text.length < 8) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Kata sandi baru minimal 8 karakter.'),
                ),
              );
              return;
            }
            Navigator.of(context).pop(_passwordController.text);
          },
          child: const Text('Reset'),
        ),
      ],
    );
  }
}
