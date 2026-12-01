import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../data/services/p2p_sync_service.dart';
import '../../data/sync/app_state.dart';
import '../shell/home_shell_screen.dart';

class P2pJoinScreen extends StatefulWidget {
  const P2pJoinScreen({super.key});

  @override
  State<P2pJoinScreen> createState() => _P2pJoinScreenState();
}

class _P2pJoinScreenState extends State<P2pJoinScreen> {
  final MobileScannerController _scannerController = MobileScannerController();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _workAreaController = TextEditingController();
  String? _invitation;
  bool _joining = false;

  @override
  void dispose() {
    _scannerController.dispose();
    _usernameController.dispose();
    _nameController.dispose();
    _passwordController.dispose();
    _workAreaController.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_invitation != null || _joining) return;
    for (final Barcode barcode in capture.barcodes) {
      final String? value = barcode.rawValue;
      if (value == null) continue;
      setState(() => _invitation = value);
      _scannerController.stop();
      return;
    }
  }

  Future<void> _join() async {
    if (_joining) return;
    setState(() => _joining = true);
    try {
      final (user, project) = await P2pSyncService.instance.joinProject(
        invitationJson: _invitation!,
        username: _usernameController.text,
        fullName: _nameController.text,
        password: _passwordController.text,
        workArea: _workAreaController.text,
      );
      if (!mounted) return;
      final AppState appState = AppScope.of(context);
      await appState.setSession(user: user, activeProject: project);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const HomeShellScreen()),
        (_) => false,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal bergabung dengan proyek: $error')),
      );
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Gabung lewat QR P2P')),
      body: _invitation == null
          ? MobileScanner(
              controller: _scannerController,
              onDetect: _onDetect,
              errorBuilder: (context, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                      'Kamera pemindai tidak tersedia: ${error.errorCode}'),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: <Widget>[
                const Text(
                  'Buat identitas anggota lokal untuk proyek ini. Kata sandi hanya disimpan pada perangkat ini.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _usernameController,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                    helperText: '3–32 karakter: a-z, 0-9, titik, _ atau -',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(labelText: 'Nama lengkap'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _workAreaController,
                  decoration: const InputDecoration(labelText: 'Wilayah kerja'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Kata sandi lokal',
                    helperText: 'Minimal 8 karakter',
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _joining ? null : _join,
                  icon: const Icon(Icons.group_add_outlined),
                  label: Text(_joining ? 'Menghubungkan...' : 'Gabung Proyek'),
                ),
                TextButton(
                  onPressed: _joining
                      ? null
                      : () {
                          setState(() => _invitation = null);
                          _scannerController.start();
                        },
                  child: const Text('Pindai ulang'),
                ),
              ],
            ),
    );
  }
}
