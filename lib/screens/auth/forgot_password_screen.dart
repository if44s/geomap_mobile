import 'package:flutter/material.dart';

import '../../data/services/supabase_client_service.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final TextEditingController _emailController = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _sendReset() async {
    final String email = _emailController.text.trim();
    if (email.isEmpty) return;

    final SupabaseClientService sb = SupabaseClientService.instance;
    if (!sb.isReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Mode offline aktif: reset kata sandi cloud membutuhkan koneksi Supabase yang terkonfigurasi.',
          ),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      await sb.sendPasswordReset(email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tautan reset kata sandi telah dikirim ke email Anda.'),
        ),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim reset: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reset Kata Sandi')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text(
              'Untuk akun personal yang terhubung ke Supabase, masukkan email Anda untuk menerima tautan pemulihan. Untuk akun anggota proyek kolaboratif, hubungi Admin proyek.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email Terdaftar'),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _sending ? null : _sendReset,
              child: Text(_sending ? 'Mengirim...' : 'Kirim Tautan Reset'),
            ),
          ],
        ),
      ),
    );
  }
}
