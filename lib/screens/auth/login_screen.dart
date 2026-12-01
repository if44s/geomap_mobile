import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/models/project_model.dart';
import '../../data/models/project_member_model.dart';
import '../../data/models/user_profile.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/project_member_repository.dart';
import '../../data/repositories/project_repository.dart';
import '../../data/services/supabase_client_service.dart';
import '../../data/sync/app_state.dart';
import '../shell/home_shell_screen.dart';
import '../team/p2p_join_screen.dart';
import 'forgot_password_screen.dart';
import 'register_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _identifierController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _projectIdController = TextEditingController();
  bool _isMemberMode = false;
  bool _obscurePassword = true;
  bool _loading = false;

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    _projectIdController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final String identifier = _identifierController.text.trim();
    final String password = _passwordController.text;
    if (identifier.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Masukkan identitas akun dan kata sandi.')),
      );
      return;
    }

    setState(() => _loading = true);
    try {
      String lookupEmail = identifier.toLowerCase();
      String localMemberEmail = '';
      if (_isMemberMode) {
        final String pid = _projectIdController.text.trim();
        if (pid.isEmpty) {
          throw StateError(
              'ID Proyek wajib diisi untuk mode Anggota Lapangan.');
        }
        localMemberEmail = '${identifier.toLowerCase()}@$pid.local.geomap';
        lookupEmail = SupabaseClientService.buildSyntheticEmail(
          username: identifier,
          projectId: pid,
        );
      }

      final AppState appState = AppScope.of(context);
      final SupabaseClientService sb = SupabaseClientService.instance;
      UserProfile user;
      ProjectModel? remoteMemberProject;
      if (_isMemberMode &&
          await AuthRepository.instance.hasLocalAccount(localMemberEmail)) {
        user = await AuthRepository.instance.signInLocal(
          emailOrSynthetic: localMemberEmail,
          password: password,
        );
        remoteMemberProject = await ProjectRepository.instance.getMemberProject(
          projectId: _projectIdController.text.trim(),
          userId: user.id,
        );
      } else if (_isMemberMode && sb.isReady) {
        final AuthResponse response = await sb.signInMemberByUsername(
          username: identifier,
          projectId: _projectIdController.text.trim(),
          password: password,
        );
        final User? authUser = response.user;
        if (authUser == null) {
          throw StateError('Server tidak mengembalikan akun surveyor.');
        }
        final dynamic contextResponse = await sb.manageProjectMember(
          <String, dynamic>{
            'action': 'member_context',
            'project_id': _projectIdController.text.trim(),
          },
        );
        if (contextResponse is! Map) {
          throw StateError('Data workspace surveyor dari server tidak valid.');
        }
        final Map<String, Object?> memberMap =
            Map<String, Object?>.from(contextResponse['member'] as Map);
        final Map<String, Object?> projectMap =
            Map<String, Object?>.from(contextResponse['project'] as Map);
        final List<Map<String, Object?>> remoteFolders =
            (contextResponse['folders'] as List<dynamic>)
                .map(
                  (dynamic row) => Map<String, Object?>.from(row as Map),
                )
                .toList();
        final List<Map<String, Object?>> remoteLayers =
            (contextResponse['layers'] as List<dynamic>)
                .map(
                  (dynamic row) => Map<String, Object?>.from(row as Map),
                )
                .toList();
        final ProjectMemberModel member = ProjectMemberModel.fromMap(memberMap);
        await ProjectMemberRepository.instance
            .cacheRemoteMembers(<ProjectMemberModel>[member]);
        remoteMemberProject =
            await ProjectRepository.instance.cacheRemoteProjectWorkspace(
          project: projectMap,
          folders: remoteFolders,
          layers: remoteLayers,
        );
        final String nowUtc = DateTime.now().toUtc().toIso8601String();
        user = UserProfile(
          id: authUser.id,
          email: authUser.email ?? lookupEmail,
          fullName:
              authUser.userMetadata?['full_name'] as String? ?? member.fullName,
          role: 'member',
          createdAt: authUser.createdAt,
          updatedAt: nowUtc,
        );
      } else if (_isMemberMode) {
        throw StateError(
          'Akun anggota lokal tidak ditemukan dan server Supabase tidak tersedia. Gabung melalui QR terlebih dahulu.',
        );
      } else {
        if (sb.isReady) {
          try {
            await sb.signInWithEmail(email: lookupEmail, password: password);
          } catch (_) {
            await sb.signOut();
          }
        }
        user = await AuthRepository.instance.signInLocal(
          emailOrSynthetic: lookupEmail,
          password: password,
        );
      }

      if (!mounted) return;
      if (_isMemberMode) {
        final ProjectModel? memberProject = remoteMemberProject ??
            await ProjectRepository.instance.getMemberProject(
              projectId: _projectIdController.text.trim(),
              userId: user.id,
            );
        if (memberProject == null) {
          throw StateError(
            'Proyek tidak tersedia di server. Hubungi admin proyek untuk menyiapkan workspace.',
          );
        }
        await appState.setSession(user: user, activeProject: memberProject);
        await appState.syncEngine.syncProject(memberProject.id);
        await appState.workspaceController.reloadCurrentProject();
      } else {
        await appState.setSession(user: user);
      }
      if (appState.currentProject == null) {
        final ProjectModel defaultProj =
            await ProjectRepository.instance.createProject(
          name: 'Proyek Survei Lapangan',
          description: 'Proyek default GeoMap Mobile (offline-first)',
          mode: _isMemberMode ? 'collaborative' : 'personal',
          crsCode: 'EPSG:4326',
          ownerId: user.id,
        );
        await appState.openProject(defaultProj);
      }

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeShellScreen()),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal masuk: $e')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _enterIndividualMode() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final AppState appState = AppScope.of(context);
      final bool warningAcknowledged =
          await appState.hasAcknowledgedIndividualWarning();
      if (!mounted) return;
      if (!warningAcknowledged) {
        final bool? accepted = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Survei Perorangan'),
            content: const Text(
              'Data hanya tersimpan di perangkat ini dan tidak dicadangkan. Jika aplikasi dihapus atau datanya dibersihkan, data hilang. Gunakan Ekspor Keseluruhan untuk menyimpan salinan.',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Saya Mengerti'),
              ),
            ],
          ),
        );
        if (accepted != true || !mounted) return;
      }

      final String nowUtc = DateTime.now().toUtc().toIso8601String();
      const String localUserId = 'individual-local-user';
      final UserProfile user = UserProfile(
        id: localUserId,
        email: '',
        fullName: 'Pengguna Lokal',
        role: 'local',
        createdAt: nowUtc,
        updatedAt: nowUtc,
      );
      final ProjectModel workspace =
          await ProjectRepository.instance.getOrCreateIndividualWorkspace(
        ownerId: localUserId,
      );
      if (!mounted) return;
      await appState.enterIndividualMode(user: user, workspace: workspace);
      await appState.acknowledgeIndividualWarning();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeShellScreen()),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ruang kerja lokal gagal dibuka: $error')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool cloudReady = SupabaseClientService.instance.isConfigured;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Icon(
                    Icons.map_outlined,
                    size: 56,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'GeoMap Mobile',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Aplikasi Survei & Pemetaan GIS Offline-First',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SegmentedButton<bool>(
                    segments: const <ButtonSegment<bool>>[
                      ButtonSegment<bool>(
                        value: false,
                        label: Text('Akun Personal / Admin'),
                      ),
                      ButtonSegment<bool>(
                        value: true,
                        label: Text('Anggota Kolaboratif'),
                      ),
                    ],
                    selected: <bool>{_isMemberMode},
                    onSelectionChanged: (s) =>
                        setState(() => _isMemberMode = s.first),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _identifierController,
                    keyboardType: _isMemberMode
                        ? TextInputType.text
                        : TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: _isMemberMode ? 'Username Anggota' : 'Email',
                      prefixIcon: Icon(
                        _isMemberMode
                            ? Icons.badge_outlined
                            : Icons.email_outlined,
                      ),
                    ),
                  ),
                  if (_isMemberMode) ...<Widget>[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _projectIdController,
                      decoration: const InputDecoration(
                        labelText: 'ID Proyek Kolaboratif',
                        prefixIcon: Icon(Icons.workspaces_outline),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Kata Sandi',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _loading ? null : _login,
                    child: Text(_loading ? 'Memproses...' : 'Masuk'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _enterIndividualMode,
                    icon: const Icon(Icons.offline_pin_outlined),
                    label: const Text(
                      'Masuk Tanpa Login (Survei Perorangan)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _loading
                        ? null
                        : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const P2pJoinScreen(),
                              ),
                            ),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Gabung Proyek lewat QR P2P'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      TextButton(
                        onPressed: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const RegisterScreen(),
                            ),
                          );
                        },
                        child: const Text('Daftar Akun'),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const ForgotPasswordScreen(),
                            ),
                          );
                        },
                        child: const Text('Lupa Kata Sandi?'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    cloudReady
                        ? 'Server sinkronisasi Supabase terkonfigurasi.'
                        : 'Mode SQLite lokal aktif (konfigurasi Supabase opsional via --dart-define).',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
