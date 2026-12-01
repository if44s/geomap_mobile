import 'dart:io';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/constants/app_constants.dart';

class SupabaseClientService {
  SupabaseClientService._();

  static final SupabaseClientService instance = SupabaseClientService._();

  bool _initialized = false;

  bool get isConfigured =>
      AppConstants.supabaseUrl.trim().isNotEmpty &&
      AppConstants.supabaseAnonKey.trim().isNotEmpty;

  bool get isReady => _initialized && isConfigured;

  SupabaseClient get client => Supabase.instance.client;

  User? get currentUser => isReady ? client.auth.currentUser : null;

  bool get isSignedIn => currentUser != null;

  Future<void> initializeIfConfigured() async {
    if (_initialized || !isConfigured) return;
    await Supabase.initialize(
      url: AppConstants.supabaseUrl.trim(),
      publishableKey: AppConstants.supabaseAnonKey.trim(),
    );
    _initialized = true;
  }

  static String buildSyntheticEmail({
    required String username,
    required String projectId,
  }) {
    final String cleanUser =
        username.toLowerCase().trim().replaceAll(RegExp(r'[^a-z0-9._-]'), '');
    final String cleanProj =
        projectId.toLowerCase().trim().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final String suffix =
        cleanProj.length > 10 ? cleanProj.substring(0, 10) : cleanProj;
    return '$cleanUser.$suffix@${AppConstants.syntheticEmailDomain}';
  }

  Future<AuthResponse> signInWithEmail({
    required String email,
    required String password,
  }) async {
    _ensureReady();
    return client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<AuthResponse> signInMemberByUsername({
    required String username,
    required String projectId,
    required String password,
  }) async {
    return signInWithEmail(
      email: buildSyntheticEmail(username: username, projectId: projectId),
      password: password,
    );
  }

  Future<dynamic> manageProjectMember(Map<String, dynamic> request) async {
    _ensureReady();
    if (!isSignedIn) {
      throw StateError(
        'Masuk ke akun Supabase admin terlebih dahulu untuk mengelola anggota.',
      );
    }
    final FunctionResponse response = await client.functions.invoke(
      'manage-project-member',
      body: request,
    );
    if (response.status < 200 || response.status >= 300) {
      throw StateError('Server gagal memproses pengelolaan anggota.');
    }
    return response.data;
  }

  Future<AuthResponse> registerPersonalWithEmail({
    required String email,
    required String password,
    required String fullName,
  }) async {
    _ensureReady();
    return client.auth.signUp(
      email: email.trim(),
      password: password,
      data: <String, dynamic>{'full_name': fullName.trim()},
    );
  }

  Future<void> resendEmailVerification(String email) async {
    _ensureReady();
    await client.auth.resend(type: OtpType.signup, email: email.trim());
  }

  Future<void> sendPasswordReset(String email) async {
    _ensureReady();
    await client.auth.resetPasswordForEmail(email.trim());
  }

  Future<void> signOut() async {
    if (!isReady) return;
    await client.auth.signOut();
  }

  Future<String> uploadPhotoFile({
    required String projectId,
    required String featureId,
    required String photoId,
    required String localPath,
  }) async {
    _ensureReady();
    final File file = File(localPath);
    if (!await file.exists()) {
      throw const FileSystemException('File foto lokal tidak ditemukan.');
    }
    final String storagePath = '$projectId/$featureId/$photoId.jpg';
    await client.storage.from('survey-photos').upload(
          storagePath,
          file,
          fileOptions: const FileOptions(upsert: true),
        );
    return storagePath;
  }

  Future<Uint8List> downloadPhotoBytes(String storagePath) async {
    _ensureReady();
    return client.storage.from('survey-photos').download(storagePath);
  }

  void _ensureReady() {
    if (!isReady) {
      throw StateError(
        'Konfigurasi Supabase belum disetel (--dart-define=SUPABASE_URL & SUPABASE_ANON_KEY).',
      );
    }
  }
}
