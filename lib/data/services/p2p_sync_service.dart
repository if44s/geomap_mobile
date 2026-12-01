import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/project_member_model.dart';
import '../models/project_model.dart';
import '../models/user_profile.dart';
import '../repositories/app_settings_repository.dart';
import '../repositories/auth_repository.dart';
import '../repositories/project_member_repository.dart';
import '../repositories/project_repository.dart';

class P2pSyncService {
  P2pSyncService._();

  static final P2pSyncService instance = P2pSyncService._();
  static const int _port = 48573;
  static const int _maxMessageBytes = 20 * 1024 * 1024;
  static const int _maxSnapshotBytes = 12 * 1024 * 1024;
  static const String _photoDataKey = 'p2p_photo_base64';

  ServerSocket? _server;
  String? _hostingProjectId;
  String? _hostToken;
  Timer? _syncTimer;
  bool _syncing = false;
  final ValueNotifier<String?> syncStatus = ValueNotifier<String?>(
    'Menunggu koneksi peer.',
  );

  Future<String> createProjectInvite({
    required String projectId,
    String? reachableHost,
  }) async {
    final String? savedToken =
        await AppSettingsRepository.instance.getValue('p2p_host_$projectId');
    _hostToken = savedToken ?? _newToken();
    await AppSettingsRepository.instance.setValue(
      'p2p_host_$projectId',
      _hostToken!,
    );
    await _ensureServer(projectId);

    final String host = reachableHost?.trim().isNotEmpty == true
        ? reachableHost!.trim()
        : await _localIpv4Address();
    return jsonEncode(<String, Object?>{
      'type': 'geomap-p2p-invite',
      'version': 1,
      'project_id': projectId,
      'host': host,
      'port': _port,
      'token': _hostToken,
    });
  }

  Future<String> suggestedHostAddress() => _localIpv4Address();

  Future<void> resumeHosting(String projectId) async {
    final String? token =
        await AppSettingsRepository.instance.getValue('p2p_host_$projectId');
    if (token == null) return;
    _hostToken = token;
    await _ensureServer(projectId);
  }

  Future<void> _ensureServer(String projectId) async {
    if (_server != null && _hostingProjectId == projectId) return;
    await _server?.close();
    _server = await ServerSocket.bind(
      InternetAddress.anyIPv4,
      _port,
      shared: true,
    );
    _hostingProjectId = projectId;
    _server!.listen(_handleSocket);
  }

  Future<(UserProfile, ProjectModel)> joinProject({
    required String invitationJson,
    required String username,
    required String fullName,
    required String password,
    String workArea = '',
  }) async {
    final Map<String, dynamic> invite =
        jsonDecode(invitationJson) as Map<String, dynamic>;
    if (invite['type'] != 'geomap-p2p-invite' ||
        invite['version'] != 1 ||
        invite['host'] is! String ||
        invite['port'] is! int ||
        invite['token'] is! String ||
        invite['project_id'] is! String) {
      throw const FormatException(
          'QR bukan undangan proyek GeoMap yang valid.');
    }

    final String projectId = invite['project_id'] as String;
    final String cleanUsername = username.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9._-]{3,32}$').hasMatch(cleanUsername) ||
        fullName.trim().isEmpty ||
        password.length < 8) {
      throw ArgumentError(
          'Periksa username, nama, dan kata sandi minimal 8 karakter.');
    }

    final String userId = 'usr_${DateTime.now().microsecondsSinceEpoch}';
    final Socket socket = await Socket.connect(
      invite['host'] as String,
      invite['port'] as int,
      timeout: const Duration(seconds: 10),
    );
    try {
      await _writeSocketPayload(
          socket,
          await _encryptEnvelope(<String, Object?>{
            'action': 'join',
            'project_id': projectId,
            'user_id': userId,
            'username': cleanUsername,
            'full_name': fullName.trim(),
            'work_area': workArea.trim(),
          }, invite['token'] as String));
      final Map<String, dynamic> body = await _readSocketPayload(
        socket,
        invite['token'] as String,
      );
      if (body['ok'] != true) {
        throw StateError(
            body['error']?.toString() ?? 'Undangan ditolak admin.');
      }

      await _applySnapshot(body['snapshot'] as Map<String, dynamic>);
      final String email = '$cleanUsername@$projectId.local.geomap';
      final UserProfile user = await AuthRepository.instance.registerLocal(
        id: userId,
        email: email,
        fullName: fullName.trim(),
        password: password,
        role: 'member',
      );
      final ProjectMemberModel member = ProjectMemberModel(
        id: 'mem_$userId',
        projectId: projectId,
        userId: userId,
        username: cleanUsername,
        fullName: fullName.trim(),
        syntheticEmail: email,
        role: 'member',
        isActive: true,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        updatedAt: DateTime.now().toUtc().toIso8601String(),
        workArea: workArea.trim(),
      );
      await ProjectMemberRepository.instance.cacheRemoteMembers(
        <ProjectMemberModel>[member],
      );
      await AppSettingsRepository.instance.setValue(
        'p2p_peer_$projectId',
        jsonEncode(<String, Object?>{
          'host': invite['host'],
          'port': invite['port'],
          'token': invite['token'],
          'user_id': userId,
        }),
      );
      final ProjectModel? project =
          await ProjectRepository.instance.getProjectById(projectId);
      if (project == null) {
        throw StateError('Proyek tidak tersalin ke perangkat.');
      }
      return (user, project);
    } finally {
      socket.destroy();
    }
  }

  Future<bool> hasPeer(String projectId) async =>
      await AppSettingsRepository.instance.getValue('p2p_peer_$projectId') !=
      null;

  Future<void> startAutoSync(
    String projectId, {
    required Future<void> Function() onSynced,
  }) async {
    final String? saved =
        await AppSettingsRepository.instance.getValue('p2p_peer_$projectId');
    if (saved == null) return;
    _syncTimer?.cancel();
    syncStatus.value = 'Menghubungkan peer...';
    await _syncPeer(
      jsonDecode(saved) as Map<String, dynamic>,
      projectId,
      onSynced: onSynced,
    );
    _syncTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _syncPeer(
        jsonDecode(saved) as Map<String, dynamic>,
        projectId,
        onSynced: onSynced,
      ),
    );
  }

  Future<void> stopAutoSync() async {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Future<void> syncNow(
    String projectId, {
    required Future<void> Function() onSynced,
  }) async {
    final String? saved =
        await AppSettingsRepository.instance.getValue('p2p_peer_$projectId');
    if (saved == null) {
      throw StateError('Konfigurasi peer proyek tidak ditemukan.');
    }
    await _syncPeer(
      jsonDecode(saved) as Map<String, dynamic>,
      projectId,
      onSynced: onSynced,
    );
  }

  Future<void> _syncPeer(Map<String, dynamic> peer, String projectId,
      {required Future<void> Function() onSynced}) async {
    if (_syncing) return;
    _syncing = true;
    Socket? socket;
    try {
      socket = await Socket.connect(
        peer['host'] as String,
        peer['port'] as int,
        timeout: const Duration(seconds: 8),
      );
      final String? lastSync = await AppSettingsRepository.instance
          .getValue('p2p_last_sync_$projectId');
      await _writeSocketPayload(
          socket,
          await _encryptEnvelope(<String, Object?>{
            'action': 'sync',
            'project_id': projectId,
            'user_id': peer['user_id'],
            'last_sync_at': lastSync,
            'snapshot': await _snapshot(projectId, photosAfterUtc: lastSync),
          }, peer['token'] as String));
      final Map<String, dynamic> body = await _readSocketPayload(
        socket,
        peer['token'] as String,
      );
      if (body['ok'] == true) {
        await _applySnapshot(body['snapshot'] as Map<String, dynamic>);
        await AppSettingsRepository.instance.setValue(
          'p2p_last_sync_$projectId',
          DateTime.now().toUtc().toIso8601String(),
        );
        await onSynced();
        await AppSettingsRepository.instance.setValue(
          'p2p_last_sync_error_$projectId',
          '',
        );
        syncStatus.value =
            'P2P tersinkron ${DateTime.now().toLocal().toString().substring(0, 16)}';
      } else {
        throw StateError(
            body['error']?.toString() ?? 'Peer menolak sinkronisasi.');
      }
    } catch (error) {
      syncStatus.value = 'Sinkronisasi tertunda: $error';
      await AppSettingsRepository.instance.setValue(
        'p2p_last_sync_error_$projectId',
        'Sinkronisasi tertunda: $error',
      );
    } finally {
      socket?.destroy();
      _syncing = false;
    }
  }

  Future<void> _handleSocket(Socket socket) async {
    final String? token = _hostToken;
    bool authenticated = false;
    try {
      if (token == null) throw StateError('Host P2P belum siap.');
      final Map<String, dynamic> envelope = await _readSocketEnvelope(socket);
      final Map<String, dynamic> body = await _decryptEnvelope(envelope, token);
      authenticated = true;
      final String projectId = body['project_id'] as String? ?? '';
      if (projectId != _hostingProjectId) {
        throw StateError(
            'Undangan tidak valid atau proyek tidak sedang dibagikan.');
      }
      late final Map<String, Object?> snapshot;
      if (body['action'] == 'join') {
        snapshot = await _snapshot(projectId);
        await _addMember(projectId, body);
      } else if (body['action'] == 'sync') {
        final String userId = body['user_id'] as String? ?? '';
        final List<ProjectMemberModel> memberRows =
            await ProjectMemberRepository.instance.listMembers(projectId);
        if (!memberRows.any(
          (member) => member.userId == userId && member.isActive,
        )) {
          throw StateError(
              'Akun ini tidak terdaftar sebagai anggota aktif proyek.');
        }
        await _applySnapshot(body['snapshot'] as Map<String, dynamic>);
        snapshot = await _snapshot(
          projectId,
          photosAfterUtc: body['last_sync_at'] as String?,
        );
      } else {
        throw const FormatException('Jenis permintaan P2P tidak dikenal.');
      }
      await _writeSocketPayload(
          socket,
          await _encryptEnvelope(<String, Object?>{
            'ok': true,
            'snapshot': snapshot,
          }, token));
    } catch (error) {
      debugPrint('Permintaan P2P gagal: $error');
      if (authenticated && token != null) {
        try {
          await _writeSocketPayload(
            socket,
            await _encryptEnvelope(
              <String, Object?>{'ok': false, 'error': error.toString()},
              token,
            ),
          );
        } on SocketException catch (writeError) {
          debugPrint('Balasan P2P gagal dikirim: $writeError');
        }
      }
    } finally {
      await socket.close();
    }
  }

  Future<void> _addMember(
    String projectId,
    Map<String, dynamic> body,
  ) async {
    final String userId = body['user_id'] as String? ?? '';
    final String username =
        (body['username'] as String? ?? '').trim().toLowerCase();
    final String fullName = (body['full_name'] as String? ?? '').trim();
    if (userId.isEmpty ||
        !RegExp(r'^[a-z0-9._-]{3,32}$').hasMatch(username) ||
        fullName.isEmpty) {
      throw const FormatException('Identitas anggota tidak valid.');
    }
    final Database db = await AppDatabase.instance.database;
    final String now = DateTime.now().toUtc().toIso8601String();
    final String email = '$username@$projectId.local.geomap';
    await db.transaction((transaction) async {
      await transaction.insert(
        'project_members',
        <String, Object?>{
          'id': 'mem_$userId',
          'project_id': projectId,
          'user_id': userId,
          'username': username,
          'full_name': fullName,
          'synthetic_email': email,
          'role': 'member',
          'is_active': 1,
          'created_at': now,
          'updated_at': now,
          'work_area': (body['work_area'] as String? ?? '').trim(),
        },
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      await transaction.insert(
        'users',
        <String, Object?>{
          'id': userId,
          'email': email,
          'full_name': fullName,
          'password_hash': '',
          'role': 'member',
          'created_at': now,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    });
  }

  Future<Map<String, Object?>> _snapshot(
    String projectId, {
    String? photosAfterUtc,
  }) async {
    final Database db = await AppDatabase.instance.database;
    final Map<String, Object?> snapshot = <String, Object?>{
      'project': (await db.query(
        'projects',
        where: 'id = ?',
        whereArgs: <Object?>[projectId],
        limit: 1,
      ))
          .firstOrNull,
      'folders': await db.query(
        'folders',
        where: 'project_id = ?',
        whereArgs: <Object?>[projectId],
      ),
      'layers': await db.query(
        'layers',
        where: 'project_id = ?',
        whereArgs: <Object?>[projectId],
      ),
      'features': await db.query(
        'features',
        where: 'project_id = ?',
        whereArgs: <Object?>[projectId],
      ),
      'photos': await _photoSnapshot(
        db,
        projectId,
        createdAfterUtc: photosAfterUtc,
      ),
    };
    if (snapshot['project'] == null) {
      throw StateError('Proyek tidak ditemukan pada perangkat admin.');
    }
    if (utf8.encode(jsonEncode(snapshot)).length > _maxSnapshotBytes) {
      throw StateError(
          'Snapshot proyek melebihi batas P2P 12 MB per sinkronisasi.');
    }
    return snapshot;
  }

  Future<List<Map<String, Object?>>> _photoSnapshot(
    Database db,
    String projectId, {
    String? createdAfterUtc,
  }) async {
    final List<String> clauses = <String>['project_id = ?'];
    final List<Object?> args = <Object?>[projectId];
    if (createdAfterUtc != null) {
      clauses.add('created_at > ?');
      args.add(createdAfterUtc);
    }
    final List<Map<String, Object?>> rows = await db.query(
      'photos',
      where: clauses.join(' AND '),
      whereArgs: args,
    );
    final List<Map<String, Object?>> photos = <Map<String, Object?>>[];
    int totalPhotoBytes = 0;
    for (final Map<String, Object?> row in rows) {
      final Map<String, Object?> copy = Map<String, Object?>.from(row);
      final File file = File(row['local_path'] as String);
      if (!await file.exists()) {
        throw StateError('File foto geotag tidak ditemukan: ${file.path}');
      }
      final int fileSize = await file.length();
      totalPhotoBytes += fileSize;
      if (totalPhotoBytes > 8 * 1024 * 1024) {
        throw StateError(
          'Foto geotag melebihi batas transfer 8 MB; sinkronkan pada subset data yang lebih kecil.',
        );
      }
      copy[_photoDataKey] = base64Encode(await file.readAsBytes());
      copy['file_name'] = p.basename(file.path);
      photos.add(copy);
    }
    return photos;
  }

  Future<void> _applySnapshot(Map<String, dynamic> snapshot) async {
    final Database db = await AppDatabase.instance.database;
    final String projectId = (snapshot['project'] as Map)['id'] as String;
    await db.transaction((transaction) async {
      await _mergeRows(transaction, 'projects', <Map<String, Object?>>[
        Map<String, Object?>.from(snapshot['project'] as Map),
      ]);
      for (final String table in <String>['folders', 'layers', 'features']) {
        final List<Map<String, Object?>> rows =
            (snapshot[table] as List<dynamic>)
                .map((row) => Map<String, Object?>.from(row as Map))
                .toList();
        await _mergeRows(transaction, table, rows);
      }
      final Directory photoDirectory = Directory(
        p.join((await getApplicationDocumentsDirectory()).path, 'p2p_photos',
            projectId),
      );
      await photoDirectory.create(recursive: true);
      for (final dynamic raw in snapshot['photos'] as List<dynamic>) {
        final Map<String, Object?> photo =
            Map<String, Object?>.from(raw as Map);
        final String? encoded = photo.remove(_photoDataKey) as String?;
        final String? fileName = photo.remove('file_name') as String?;
        if (encoded != null && fileName != null) {
          final File file =
              File(p.join(photoDirectory.path, p.basename(fileName)));
          await file.writeAsBytes(base64Decode(encoded), flush: true);
          photo['local_path'] = file.path;
        }
        await transaction.insert(
          'photos',
          photo,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  Future<void> _mergeRows(
    Transaction transaction,
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    for (final Map<String, Object?> row in rows) {
      final String id = row['id'] as String;
      final List<Map<String, Object?>> current = await transaction.query(
        table,
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (current.isNotEmpty) {
        final String existingUpdated =
            current.first['updated_at'] as String? ?? '';
        final String incomingUpdated = row['updated_at'] as String? ?? '';
        if (existingUpdated.compareTo(incomingUpdated) >= 0) continue;
      }
      await transaction.insert(
        table,
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<Map<String, dynamic>> _readSocketEnvelope(Socket socket) async {
    final List<int> bytes = <int>[];
    await for (final List<int> chunk
        in socket.timeout(const Duration(seconds: 60))) {
      for (final int byte in chunk) {
        if (byte == 10) {
          return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        }
        bytes.add(byte);
        if (bytes.length > _maxMessageBytes) {
          throw const FormatException('Data permintaan melebihi 20 MB.');
        }
      }
    }
    throw const FormatException('Koneksi ditutup sebelum data diterima.');
  }

  Future<Map<String, dynamic>> _readSocketPayload(
    Socket socket,
    String token,
  ) async {
    return _decryptEnvelope(await _readSocketEnvelope(socket), token);
  }

  Future<void> _writeSocketPayload(
    Socket socket,
    Map<String, Object?> envelope,
  ) async {
    final List<int> bytes = utf8.encode(jsonEncode(envelope));
    if (bytes.length > _maxMessageBytes) {
      throw StateError('Data P2P melebihi batas transfer 20 MB.');
    }
    socket
      ..add(bytes)
      ..add(<int>[10]);
    await socket.flush();
  }

  Future<Map<String, Object?>> _encryptEnvelope(
    Map<String, Object?> data,
    String token,
  ) async {
    final AesGcm cipher = AesGcm.with256bits();
    final SecretBox box = await cipher.encrypt(
      utf8.encode(jsonEncode(data)),
      secretKey: SecretKey(_keyFromToken(token)),
    );
    final Map<String, Object?> envelope = <String, Object?>{
      'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
    if (utf8.encode(jsonEncode(envelope)).length > _maxMessageBytes) {
      throw StateError('Data terenkripsi melebihi batas transfer P2P 20 MB.');
    }
    return envelope;
  }

  Future<Map<String, dynamic>> _decryptEnvelope(
    Map<String, dynamic> envelope,
    String token,
  ) async {
    final AesGcm cipher = AesGcm.with256bits();
    final List<int> clearText = await cipher.decrypt(
      SecretBox(
        base64Decode(envelope['ciphertext'] as String),
        nonce: base64Decode(envelope['nonce'] as String),
        mac: Mac(base64Decode(envelope['mac'] as String)),
      ),
      secretKey: SecretKey(_keyFromToken(token)),
    );
    return jsonDecode(utf8.decode(clearText)) as Map<String, dynamic>;
  }

  List<int> _keyFromToken(String token) =>
      sha256.convert(utf8.encode(token)).bytes;

  Future<String> _localIpv4Address() async {
    final List<NetworkInterface> interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final NetworkInterface interface in interfaces) {
      for (final InternetAddress address in interface.addresses) {
        if (address.type == InternetAddressType.IPv4) return address.address;
      }
    }
    throw StateError('Alamat jaringan IPv4 tidak ditemukan.');
  }

  String _newToken() {
    final Random random = Random.secure();
    return List<int>.generate(24, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}
