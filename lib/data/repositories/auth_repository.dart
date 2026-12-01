import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/user_profile.dart';

class AuthRepository {
  AuthRepository._();

  static final AuthRepository instance = AuthRepository._();

  Future<UserProfile?> getAnyLocalUser() async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows =
        await db.query('users', orderBy: 'created_at ASC', limit: 1);
    if (rows.isEmpty) return null;
    return UserProfile.fromMap(rows.first);
  }

  Future<bool> hasLocalAccount(String email) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'users',
      columns: <String>['id'],
      where: 'email = ?',
      whereArgs: <Object?>[email.trim().toLowerCase()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<UserProfile> registerLocal({
    required String email,
    required String fullName,
    required String password,
    String role = 'admin',
    String? id,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String cleanEmail = email.trim().toLowerCase();
    final List<Map<String, Object?>> exists = await db.query(
      'users',
      where: 'email = ?',
      whereArgs: <Object?>[cleanEmail],
      limit: 1,
    );
    if (exists.isNotEmpty) {
      throw StateError('Email sudah terdaftar secara lokal.');
    }

    final String nowUtc = DateTime.now().toUtc().toIso8601String();
    final String userId = id ?? 'usr_${DateTime.now().microsecondsSinceEpoch}';
    final String hash = _hashWithRandomSalt(password);

    await db.insert('users', <String, Object?>{
      'id': userId,
      'email': cleanEmail,
      'full_name': fullName.trim(),
      'password_hash': hash,
      'role': role,
      'created_at': nowUtc,
      'updated_at': nowUtc,
    });

    return UserProfile(
      id: userId,
      email: cleanEmail,
      fullName: fullName.trim(),
      role: role,
      createdAt: nowUtc,
      updatedAt: nowUtc,
    );
  }

  Future<UserProfile> signInLocal({
    required String emailOrSynthetic,
    required String password,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final String clean = emailOrSynthetic.trim().toLowerCase();
    final List<Map<String, Object?>> rows = await db.query(
      'users',
      where: 'email = ?',
      whereArgs: <Object?>[clean],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Akun tidak ditemukan.');
    }
    final Map<String, Object?> row = rows.first;
    final String storedHash = row['password_hash'] as String;
    if (!_verifySaltedHash(password, storedHash)) {
      throw StateError('Kata sandi salah.');
    }
    return UserProfile.fromMap(row);
  }

  static String _hashWithRandomSalt(String password) {
    final Random rng = Random.secure();
    final List<int> salt = List<int>.generate(16, (_) => rng.nextInt(256));
    final String saltHex =
        salt.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final String digest =
        sha256.convert(utf8.encode('$saltHex:$password')).toString();
    return '$saltHex:$digest';
  }

  static bool _verifySaltedHash(String password, String stored) {
    final List<String> parts = stored.split(':');
    if (parts.length != 2) return false;
    final String expected =
        sha256.convert(utf8.encode('${parts[0]}:$password')).toString();
    return expected == parts[1];
  }
}
